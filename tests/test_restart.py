"""Exercise the decision logic only. Replace all device calls and all system paths."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from tools.start import AUTO, MANIFESTS, GUARD, stage_script


@unittest.skipUnless(os.name == 'posix', 'POSIX shell tests')
class RestartTest(unittest.TestCase):
    def test_shell_syntax(self):
        for name in MANIFESTS:
            for op in ['install', 'check', 'undo']:
                subprocess.run(['/bin/sh', '-n'], input=GUARD + stage_script(name, op),
                               text=True, check=True)

    def simulate(self, op='install', result=None, state=None, error=False, busy=False,
                 mounted=False, projection=False, lock=False, stopped=False, disabled=False,
                 missing_restart=False):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            # No system tools in PATH except local links for text processing.
            for command in ('grep', 'sed'):
                (root / command).symlink_to(shutil.which(command))
            after = 'INSTALLED' if op == 'install' else 'READY'
            (root / 'mounts').write_text('ubi0_51 / ubifs ro,relatime 0 0\n'
                + '/dev/mmcblk1p2 /mnt/mmc_ovip ext4 ' + ('rw' if mounted else 'ro') + ',x 0 0\n')
            if busy:
                (root / 'busy').mkdir()
            if projection:
                (root / 'view').write_text('avr-hd\n')
            if lock:
                (root / 'lock').touch()
            if disabled:
                (root / 'inhibit').touch()
            script = AUTO.replace('{op}', op).replace('{state}', after)
            script = script.replace('/usr/bin/dbus-send', 'simulate_usb')
            script = script.replace('/proc/mounts', 'mounts').replace('/sys/class/net/usb1', 'busy')
            script = script.replace('/run/prohibit_service_start', 'inhibit')
            script = script.replace('/run/framerate-reduction.txt', 'view')
            script = script.replace('/tmp/p508-package.lock', 'lock')
            script = script.replace('/sbin/reboot', './simulate_restart').replace('sync\n', ':\n')
            script = script.replace('sh ./run.sh ', 'simulate_package ')
            self.assertNotRegex(script, r'\b(reboot|sync|mount|shutdown|sh)\b|/usr/|/sys/|/proc/|/tmp/|/run/')
            if not missing_restart:
                (root/'simulate_restart').write_text('#!/bin/sh\necho requested >> log\n')
                (root/'simulate_restart').chmod(0o700)
            fake = r'''set -eu
command(){ return 127; }
simulate_package(){
    if [ "$1" = check ]; then echo "$POST"; return; fi
    echo ran > package-called
    echo "$RESULT"
    return "$RC"
}
simulate_usb(){
    echo "int32 0"
    echo "uint16 0"
    if [ "$CONNECTED" = yes ]; then echo "string device"; fi
}
'''
            env = dict(PATH=str(root), POST=state or after+' 06', RESULT=result or 'OK '+op+' 06',
                       RC='1' if error else '0', CONNECTED='yes' if stopped else 'no')
            rc = subprocess.run(['/bin/sh'], input=fake+script, env=env, cwd=root, text=True,
                                capture_output=True)
            if missing_restart:
                self.assertEqual(rc.returncode, 30)
                self.assertFalse((root/'package-called').exists())
            if (root/'log').exists():
                self.assertEqual((root/'log').read_text(),'requested\n')
                self.assertEqual(rc.returncode, 0, rc.stderr)
                self.assertIn('P508_REBOOT_ACCEPTED', rc.stdout)
                return True
            self.assertNotIn('P508_REBOOT_ACCEPTED', rc.stdout)
            return False

    def test_exact_success(self):
        for op in ('install','undo'):
            for end in ('06','a'*64):
                self.assertTrue(self.simulate(op, result='OK '+op+' '+end))

    def test_never_request_for_uncertain_state(self):
        for flags in (dict(missing_restart=True), dict(error=True), dict(busy=True), dict(mounted=True), dict(projection=True),
                      dict(lock=True), dict(stopped=True), dict(disabled=True),
                      dict(result='INSTALLED 06'), dict(result='READY 06'), dict(result='OK undo 06'),
                      dict(result='!! warning\nOK install 06'), dict(state='READY 06'),
                      dict(result='OK install broken')):
            with self.subTest(flags=flags):
                self.assertFalse(self.simulate(**flags))
