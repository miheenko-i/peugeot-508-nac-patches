"""Local shell compatibility checks. Never run a payload or connect to a NAC."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from tools import start

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.name == 'posix', 'requires a POSIX shell')
class Wave4Test(unittest.TestCase):
    def test_no_unavailable_utilities(self):
        scripts = [ROOT / 'install-all.sh', ROOT / 'uninstall-all.sh',
                   *ROOT.glob('patches/*/run.sh')]
        for script in scripts:
            subprocess.run(['/bin/sh', '-n', script], check=True)
        for source in [p.read_text() for p in scripts] + [start.AUTO, start.STAGE]:
            lines = [line for line in source.splitlines() if not line.lstrip().startswith('#')]
            self.assertNotRegex('\n'.join(lines), r'\bcommand\s+-v\b|\bstat\s+-c\b')

    def test_gesture_file_attributes(self):
        # Only evaluate the metadata reader and the pre-commit comparison.
        for package in ['drag', 'pinch']:
            s = (ROOT / 'patches' / package / 'run.sh').read_text()
            helper = s[s.index('file_attrs(){'):s.index('\n}', s.index('file_attrs(){'))+2]
            compare = s[s.index('current_attrs='):s.index('\nsync\n', s.index('current_attrs='))]
            self.assertNotRegex(helper + compare, r'\b(mount|mv|dd|sync|reboot)\b')
            script = r'''
set -eu
die(){ exit 1; }
ls(){
    [ "$1" = -ldn ] || return 2
    case "$2" in
        source) echo "-rwxr-xr-x 1 0 0 12 Dec 15 19:11 source" ;;
        copy) printf '%s\n' "$CANDIDATE"; exit "$FAIL" ;;
        *) return 2 ;;
    esac
}
file=source
next=copy
''' + helper + '\noriginal_attrs=$(file_attrs "$file")\n' + compare
            for candidate, fail, success in [
                    ('-rwxr-xr-x 2 0 0 12 Dec 15 19:11 copy', 0, True),
                    ('-rwxr-xr-x 2 0 0 12 Dec 15 19:11 copy', 1, False),
                    ('-rwxr-xr-x 2 1 0', 0, False), ('-rwxr-xr-x 2 0 1', 0, False),
                    ('-rwsr-xr-x 2 0 0', 0, False), ('-rw-r--r-- 2 0 0', 0, False),
                    ('lrwxr-xr-x 2 0 0', 0, False), ('', 0, False), ('invalid', 0, False)]:
                with self.subTest(package=package, candidate=candidate, fail=fail):
                    result = subprocess.run(['/bin/sh'], input=script, text=True, capture_output=True,
                                            env=dict(os.environ, CANDIDATE=candidate, FAIL=str(fail)))
                    self.assertEqual(result.returncode == 0, success, result.stderr)

    @unittest.skipUnless(shutil.which('sha256sum'), 'requires sha256sum')
    def test_desktop_pinned_manifest(self):
        for name in start.MANIFESTS:
            files = start.load_package(ROOT/'patches'/name, name)[1]
            stage = start.stage_script(name, 'check')
            self.assertTrue(stage.endswith('sh ./run.sh check\n'))
            checks = stage[stage.index('actual=$(sha256sum'):stage.index('sh ./run.sh check')]
            self.assertNotIn('run.sh', checks)
            with tempfile.TemporaryDirectory() as work:
                root = Path(work)
                for member, data in files.items():
                    path = root/member
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(data)
                for modified in (None, 'run.sh', 'SHA256SUMS'):
                    if modified:
                        (root/modified).write_bytes(files[modified] + b'\n')
                    result = subprocess.run(['/bin/sh', '-ec', checks], cwd=root, capture_output=True)
                    self.assertEqual(result.returncode == 0, modified is None, result.stderr)
                    if modified:
                        (root/modified).write_bytes(files[modified])
