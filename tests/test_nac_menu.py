"""Run the POSIX menu against synthetic packages in a temporary directory.

No NAC binaries, network, system services or actual restart commands are used.
"""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from tools.start import MANIFESTS, load_package

ROOT = Path(__file__).resolve().parents[1]


def digest(data):
    return hashlib.sha256(data).hexdigest()


PACKAGE = r"""set -eu
cd "$(dirname "$0")"
n=$(cat number)
flag="$BOX/$n.active"
if [ "$1" = check ]; then
    if [ -e "$BOX/blocked-$n" ]; then echo STOP; exit 1; fi
    if [ -e "$flag" ]; then echo "INSTALLED $n"; else echo "READY $n"; fi
    if [ -e "$BOX/no-backup" ]; then echo NO_LOCAL_BACKUP; fi
    exit 0
fi
echo "$n $1" >> "$BOX/actions"
[ ! -e "$BOX/failure" ] || exit 1
if [ ! -e "$BOX/stale" ]; then
    if [ "$1" = undo ]; then rm "$flag"; else touch "$flag"; fi
fi
case "$n/$1" in
    1/*) echo "OK $1 06" ;;
    2/install) echo "OK mini-map" ;;
    2/undo) echo "OK undo /archive" ;;
    *) echo "OK $1 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ;;
esac
if [ -e "$BOX/late" ]; then touch "$BOX/lock"; fi
if [ -e "$BOX/warning" ]; then echo '!! incomplete'; fi
"""


@unittest.skipUnless(os.name == 'posix' and (shutil.which('sha256sum') or shutil.which('shasum')),
                     'POSIX with SHA-256 needed')
class TestNative(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.box = Path(tmp.name).resolve()
        self.cwd = self.box / 'NAC_508'
        self.cwd.mkdir()
        self.bin = self.box / 'bin'
        self.bin.mkdir()
        for cmd in ['sh', 'dirname', 'cat', 'find', 'tail', 'mkdir', 'mktemp', 'grep', 'sed',
                    'awk', 'rm', 'cp', 'touch', 'readlink']:
            (self.bin/cmd).symlink_to(shutil.which(cmd))
        if shutil.which('sha256sum'):
            (self.bin/'sha256sum').symlink_to(shutil.which('sha256sum'))
        else:
            self.stub('sha256sum', 'exec /usr/bin/shasum -a 256 "$@"')
        self.stub('uname', 'echo armv7l')
        self.stub('id', 'echo 0')
        self.stub('ls', '''[ "$1" = "-ldn" ] && [ -d "$2" ] || exit 1
if [ -f "$BOX/ls-output" ]; then cat "$BOX/ls-output"; else echo 'drwx------ 2 0 0 304 Dec 15 19:11 backups'; fi''')
        self.stub('df', 'echo "test 111111 222 88888 1%"')
        self.stub('sync', 'exit 0')
        self.stub('simulate_restart', 'echo restart >> "$BOX/actions"')
        self.stub('simulate_usb', 'echo "int32 0"; echo "uint16 0"')
        (self.box/'os-release').write_text('BUILD_ID="NAC_SOC_SYS_44.07.33.32_NAC#1-230821"\nWAVE_W4_NAC\n')
        (self.box/'mounts').write_text(
            'ubi0_51 / ubifs ro,x\n/dev/mmcblk1p2 /mnt/mmc_ovip ext4 ro,x\n'
            'tmpfs /tmp tmpfs rw,x\n/dev/ubi0_60 /opt ubifs rw,x\n')
        self.opt = self.box/'opt'
        self.opt.mkdir()
        self.backups = self.opt/'peugeot-508-backups'
        s = (ROOT/'install-all.sh').read_text()
        for i,(name,pin) in enumerate(MANIFESTS.items(),1):
            self.assertIn('pin='+pin,s)
            load_package(ROOT/'patches'/name,name)
            d = self.cwd/'patches'/name
            d.mkdir(parents=True)
            (d/'run.sh').write_text(PACKAGE)
            (d/'number').write_text(str(i))
            if i in (1,2):
                (d/'required.sha256').write_bytes((ROOT/'patches'/name/'required.sha256').read_bytes())
                for line in (d/'required.sha256').read_text().splitlines():
                    self.fake_file(line[66:])
            sums = ''.join(digest(f.read_bytes())+'  '+f.name+'\n' for f in d.iterdir())
            (d/'SHA256SUMS').write_text(sums)
            s = s.replace('pin='+pin,'pin='+digest(sums.encode()))
        self.fake_file('usr/lib/ovip/Conn/libCarPlayAL.so.1.0.0')
        self.fake_file('usr/bin/conn_DigitalIPodOut')
        # Wave 4 has sha256sum, but lacks the command builtin and stat.
        s = 'command(){ echo "command: not found" >&2; return 127; }\n' + s
        s = s.replace('/sbin/reboot', '"$BOX/bin/simulate_restart"').replace('/usr/bin/dbus-send', 'simulate_usb')
        s = s.replace('    cd /\n','    cd "$BOX"\n')
        for original, stub in [
            ('/etc/os-release','os-release'),('/proc/mounts','mounts'),('/opt/peugeot-508-backups','opt/peugeot-508-backups'),
            ('/tmp/p508menu.','p508menu.'),('/opt/nac-unchained/features','opt/nac-unchained/features'),
            ('/run/prohibit_service_start','prohibit'),('/sys/class/net/usb1','usb1'),
            ('/run/framerate-reduction.txt','view'),('/tmp/p508-package.lock','lock')]:
            s = s.replace(original,str(self.box/stub))
        self.assertNotRegex(s, r'\breboot\b|/usr/bin/dbus-send|/proc/mounts|^\s*cd /\n')
        (self.cwd/'install-all.sh').write_text(s)
        shutil.copyfile(ROOT/'uninstall-all.sh',self.cwd/'uninstall-all.sh')

    def fake_file(self, path):
        f = self.box / path
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(path)

    def stub(self,name,body):
        f=self.bin/name
        f.write_text('#!/bin/sh\n'+body+'\n')
        f.chmod(0o700)

    def run_menu(self, inputs='', args=(), undo=False, fail=False):
        cmd=['/bin/sh','uninstall-all.sh' if undo else 'install-all.sh',*args]
        result=subprocess.run(cmd,cwd=self.cwd,input=inputs,text=True,capture_output=True,
                              env={'PATH':str(self.bin),'BOX':str(self.box)},timeout=15)
        self.assertEqual(result.returncode != 0,fail,result.stdout+result.stderr)
        self.assertFalse(list(self.box.glob('p508menu.*')))
        return result.stdout+result.stderr

    def actions(self):
        p=self.box/'actions'
        return p.read_text().splitlines() if p.exists() else []

    def test_read_only_and_cancel(self):
        self.assertIn('ПРОВЕРКА',self.run_menu(args=['--check']))
        self.assertIn('ОТКАТ',self.run_menu('R\n0\n'))
        for line in ['0\n','\n','1\nP\n','4\nP\n','2\n\n','3\n']:
            self.run_menu(line)
        for bad in ['all\n','1 2\n','5\n']:
            self.run_menu(bad,fail=True)
        self.assertFalse(self.backups.exists())
        self.assertFalse(self.actions())

    def test_verify_on_reduced_shell(self):
        output = self.run_menu(args=['--verify'])
        self.assertIn('все четыре пакета проверены', output)
        self.assertNotIn('not found', output)
        self.assertFalse(self.actions())
        self.assertFalse(self.backups.exists())

    def test_firmware_stop_precedes_actions(self):
        metadata = self.box/'os-release'
        line = b'BUILD_ID="NAC_SOC_SYS_44.07.33.32_NAC#1-230821"\n'
        metadata.write_bytes(line)
        self.assertIn('все четыре пакета проверены', self.run_menu(args=['--verify']))
        for args in [[], ['--check'], ['--undo']]:
            output = self.run_menu('3\nP\n', args=args, fail=True)
            self.assertIn('STOP FW_ONE', output)
            self.assertNotIn('Выберите один', output)
        self.assertEqual(metadata.read_bytes(), line)
        self.assertFalse(self.actions())
        self.assertFalse(self.backups.exists())

    def test_alternate_format_still_checks_each_package(self):
        (self.box/'os-release').write_bytes(
            b'NAME="WAVE_W4_NAC Linux"\r\n BUILD_ID = NAC_SOC_SYS_44.07.33.32_NAC#1-230821 \r\n')
        (self.box/'blocked-3').touch()
        self.assertIn('недоступен', self.run_menu(args=['--check']))
        self.run_menu('3\nP\n', fail=True)
        self.assertFalse(self.actions())
        self.assertFalse(self.backups.exists())

    def test_sha256_missing_broken_and_manifest_replaced(self):
        path = self.bin/'sha256sum'
        path.rename(self.bin/'real_sha')
        self.assertIn('sha256sum', self.run_menu('3\nP\n', fail=True))
        self.stub('sha256sum', 'echo broken')
        self.assertIn('самопроверки', self.run_menu('3\nP\n', fail=True))
        (self.bin/'real_sha').replace(path)
        d = self.cwd/'patches/drag'
        (d/'run.sh').write_text('exit 0')
        (d/'SHA256SUMS').write_text(digest(b'exit 0') + '  run.sh\n')
        self.assertIn('Не совпали', self.run_menu('3\nP\n', fail=True))
        self.assertFalse(self.actions())
        self.assertFalse(self.backups.exists())

    def test_backup_requires_private_root_directory(self):
        for listing in ('drwxr-xr-x 2 0 0', 'drwx------ 2 42 0', 'lrwx------ 2 0 0',
                        '', 'drwx------ 2 0 0\nextra'):
            with self.subTest(listing=listing):
                (self.box/'ls-output').write_text(listing)
                self.assertIn('права папки копий', self.run_menu('3\nP\n', fail=True))
                self.assertFalse(self.actions())

    def test_no_restart_binary_stops_before_write(self):
        (self.bin/'simulate_restart').chmod(0o600)
        self.assertIn('команды перезапуска', self.run_menu('3\nP\n', fail=True))
        self.assertFalse(self.actions())
        self.assertFalse(self.backups.exists())

    def test_all_four_install_once_and_undo(self):
        events=[]
        for i,answer in enumerate(['P CIROCCO','P CIROCCO','P','P 1920'],1):
            self.run_menu(str(i)+'\r\n'+answer+'\r\n')
            events.append(str(i)+' install')
            if i!=2:
                events.append('restart')
            self.run_menu(str(i)+'\n')
            self.assertEqual(self.actions(),events)
        self.assertEqual(len(list(self.backups.glob('*/SHA256SUMS'))),4)
        self.make_mini()
        self.run_menu('1\nP\n',undo=True,fail=True)
        self.run_menu('3\nP\n',undo=True,fail=True)
        self.assertEqual(self.actions(),events)
        for i in (4,3,2,1):
            self.run_menu(str(i)+'\nP\n',undo=True)
            if i==2:
                (self.opt/'nac-unchained/features/508-personal-map').rmdir()
            events.append(str(i)+' undo')
            if i!=2:
                events.append('restart')
            self.assertEqual(self.actions(),events)

    def make_mini(self):
        (self.opt/'nac-unchained/features/508-personal-map').mkdir(parents=True)

    def test_no_write_on_conflict_or_tampering(self):
        for path in ['blocked-3','prohibit','lock']:
            (self.box/path).touch()
            self.run_menu('3\nP\n',fail=True)
            (self.box/path).unlink()
        (self.box/'usb1').mkdir()
        self.run_menu('3\nP\n',fail=True)
        (self.box/'usb1').rmdir()
        (self.box/'3.active').touch()
        (self.box/'no-backup').touch()
        self.run_menu('3\nP\n',undo=True,fail=True)
        (self.cwd/'patches/drag/run.sh').write_text('tamper')
        self.run_menu('1\nP CIROCCO\n',fail=True)
        self.assertFalse(self.backups.exists())
        self.assertFalse(self.actions())

    def test_backup_required(self):
        self.stub('df','echo "test 222 222 1 99%"')
        self.run_menu('3\nP\n',fail=True)
        self.assertFalse(self.actions())
        self.stub('df','echo "test 111111 222 88888 1%"')
        (self.box/'usr/lib/ovip/Conn/libCarPlayAL.so.1.0.0').unlink()
        self.run_menu('3\nP\n',fail=True)
        self.assertFalse(self.actions())

    def test_no_restart_on_write_failure_or_postcheck(self):
        for i,flag,code in [(1,'failure','P CIROCCO'),(3,'stale','P'),(4,'warning','P 1920'),(1,'late','P CIROCCO')]:
            (self.box/flag).touch()
            self.run_menu(str(i)+'\n'+code+'\n',fail=True)
            (self.box/flag).unlink()
        self.assertNotIn('restart',self.actions())
