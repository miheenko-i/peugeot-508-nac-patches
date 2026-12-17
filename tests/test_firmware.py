"""Offline tests of the metadata gate. No SSH, payloads or device files."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from tools.start import FIRMWARE, GUARD, MANIFESTS

ROOT = Path(__file__).resolve().parents[1]
BUILD = 'NAC_SOC_SYS_44.07.33.32_NAC#1-230821'
KEY = f'BUILD_ID="{BUILD}"\n'
WAVE = 'NAME="WAVE_W4_NAC Linux"\n'


class FirmwareTest(unittest.TestCase):
    def test_same_gate_in_standalone_packages(self):
        files = [ROOT/'install-all.sh', *(ROOT/'patches'/name/'run.sh' for name in MANIFESTS)]
        for path in files:
            self.assertIn(FIRMWARE + '\ncheck_firmware || exit 1', path.read_text())
        boot = (ROOT/'patches/mini-map/package/feature-apply.sh').read_text()
        self.assertIn(FIRMWARE + '\ncheck_firmware 2>/dev/null || exit 0', boot)
        self.assertLess(boot.index('check_firmware 2>'), boot.index('/bin/nice'))
        self.assertIn(FIRMWARE + '\ncheck_firmware || exit 10', GUARD)
        for s in [GUARD, boot, *(p.read_text() for p in files)]:
            self.assertNotIn('/etc/os-release', s.replace(FIRMWARE, ''))

    def check_sample(self, data, reason=None):
        with tempfile.TemporaryDirectory() as td:
            path = Path(td)/'os-release'
            if data is not None:
                path.write_bytes(data.encode())
            script = FIRMWARE.replace('/etc/os-release', './os-release') + '\ncheck_firmware'
            result = subprocess.run(['/bin/sh', '-ec', script], cwd=td, capture_output=True,
                                    text=True, timeout=5)
            self.assertEqual(set(Path(td).iterdir()), {path} if data is not None else set())
            if data is not None:
                self.assertEqual(path.read_bytes(), data.encode())
            self.assertFalse(result.stdout)
            if reason:
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('STOP ' + reason + ' ', result.stderr)
                self.assertNotIn('PRIVATE_VALUE', result.stderr)
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse(result.stderr)

    @unittest.skipUnless(os.name == 'posix', 'requires a POSIX shell')
    def test_supported_formatting(self):
        for sample in [WAVE + KEY, KEY + 'WAVE_W4_NAC\n',
                       'WAVE_W4_NAC Linux"\nWAVE_W4_NAC NAC_SOC_SYS_44.07.33.32_NAC"\n' + KEY,
                       WAVE + f"  BUILD_ID\t=  '{BUILD}'  \t\n", WAVE + 'BUILD_ID=' + BUILD,
                       (f'BUILD_ID = "{BUILD}"  \n' + WAVE).replace('\n', '\r\n'),
                       '# ' + KEY + WAVE + KEY]:
            with self.subTest(sample=sample):
                self.check_sample(sample)

    @unittest.skipUnless(os.name == 'posix', 'requires a POSIX shell')
    def test_ambiguous_damaged_or_incompatible(self):
        for sample, reason in [
            (None, 'FW_READ'), ('', 'FW_READ'), (WAVE, 'FW_ID'), (KEY, 'FW_ONE'),
            (WAVE + '# ' + KEY, 'FW_ID'), (WAVE + KEY + KEY, 'FW_DUP'),
            (WAVE + KEY + '  BUILD_ID = PRIVATE_VALUE\n', 'FW_DUP'),
            (WAVE + KEY.replace('#1-', '#2-'), 'FW_BUILD'),
            (WAVE + KEY.replace('230821', '230822'), 'FW_BUILD'),
            (WAVE + KEY.replace('33.32', '33.31'), 'FW_BUILD'),
            (WAVE + KEY.replace('NAC_SOC', 'NAC SOC'), 'FW_BUILD'),
            (WAVE + KEY.replace('#1-230821', '-r0'), 'FW_BUILD'),
            (WAVE + KEY.replace('"', '', 1), 'FW_BUILD'),
            (WAVE + 'BUILD_ID="$(touch sentinel)PRIVATE_VALUE"', 'FW_BUILD'),
            (KEY + 'NAME="Linux"\n# WAVE_W4_NAC\n', 'FW_WAVE'),
            (KEY + 'NAME="Linux" # WAVE_W4_NAC\n', 'FW_WAVE'),
            (KEY + 'NAME="WAVE_W4_NAC_OTHER"\n', 'FW_WAVE'),
            (KEY + 'OTHER="WAVE_W4_NAC"\n', 'FW_WAVE'),
            (KEY + 'NAME="WAVE_W3_NAC"\n', 'FW_MODEL'),
            (KEY + WAVE + 'ID=WAVE_W3_NAC\n', 'FW_MODEL'),
        ]:
            with self.subTest(sample=sample):
                self.check_sample(sample, reason)

    @unittest.skipUnless(os.name == 'posix' and shutil.which('sha256sum'), 'needs sha256sum')
    def test_existing_mini_map_pair(self):
        # Only the installed branch. Restrict commands and all state to an isolated
        # directory. The payload and the service launcher are never executed.
        folder = ROOT/'patches/mini-map'
        s = (folder/'run.sh').read_text()
        checks = s[s.index('verify_pair(){'):s.index('if absent "$target"; then')]
        branch = s[s.index('    [ -d "$target" ] && [ ! -L'):].rstrip()
        self.assertTrue(branch.endswith('\nfi'))
        branch = branch[:-3].replace('/opt/nac-unchained/.map508-off.', './.map508-off.')
        self.assertNotRegex(checks + branch, r'/opt/|/usr/|/tmp/|\b(rm|mount|reboot|sh)\s')
        functions = '\n'.join(line for line in s.splitlines() if line.startswith(
            ('die(){', 'absent(){', 'ok(){')))
        stub = ('set -eu\ndir=$1\ntarget=$2\nop=$3\n'
                'begin(){ [ "$op" = undo ]; }\nsync(){ :; }\n'
                'pidof(){ [ ! -e "$target/DISABLED" ]; }\n')
        script = stub + functions + '\n' + checks
        launchers = {'current': (folder/'package/feature-apply.sh').read_bytes()}
        if (ROOT/'.git').exists() and shutil.which('git'):
            old = subprocess.run(['git', 'show', 'v1.2.1:patches/mini-map/package/feature-apply.sh'],
                                 cwd=ROOT, capture_output=True)
            if old.returncode == 0:
                launchers['legacy'] = old.stdout
        for version, launcher in launchers.items():
            with self.subTest(version=version), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                target = root/'installed'
                target.mkdir()
                for cmd in ('sha256sum', 'mktemp', 'mv'):
                    (root/cmd).symlink_to(shutil.which(cmd))

                def run(op, code=branch, expect=True):
                    rc = subprocess.run(['/bin/sh', '-c', script + code, 'verify', str(folder),
                                         str(target), op], cwd=root, env={'PATH': temp},
                                        capture_output=True, text=True, timeout=5)
                    self.assertEqual(rc.returncode == 0, expect, rc.stderr)
                    return rc.stdout

                (target/'feature-apply.sh').write_bytes(launcher)
                (target/'map508').write_bytes(b'wrong map')
                run('undo', expect=False)
                self.assertFalse((target/'DISABLED').exists())
                shutil.copyfile(folder/'package/map508', target/'map508')
                run('check', 'verify_pair "$target"', expect=version == 'current')
                self.assertIn('INSTALLED mini-map', run('check'))
                self.assertIn('OK undo ', run('undo'))
                self.assertFalse(target.exists())
                archived, = root.glob('.map508-off.*/508-personal-map')
                self.assertEqual((archived/'feature-apply.sh').read_bytes(), launcher)
                self.assertTrue((archived/'DISABLED').is_file())
