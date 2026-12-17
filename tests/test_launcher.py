"""Local tests. No OpenSSH session and no NAC executable is started."""
from contextlib import redirect_stdout
from pathlib import Path
import io
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from tools import start

ROOT = Path(__file__).resolve().parents[1]


def package(name):
    return start.load_package(ROOT / 'patches' / name, name)[1]


def fake_tar(files):
    rows = io.BytesIO()
    with tarfile.open(mode='w', fileobj=rows) as t:
        for n, data in files.items():
            item = tarfile.TarInfo(n)
            item.size = len(data)
            t.addfile(item, io.BytesIO(data))
    return rows.getvalue()


class TestLauncher(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        stdout = redirect_stdout(io.StringIO())
        stdout.__enter__()
        self.addCleanup(stdout.__exit__, None, None, None)
        block = patch.object(subprocess, 'run', side_effect=AssertionError('no external commands'))
        block.start()
        self.addCleanup(block.stop)

    def test_exact_nac_payloads(self):
        for name in start.MANIFESTS:
            local = package(name)
            req, optional = start.targets(name, local)
            self.assertEqual(len(req), {'06-cluster': 11, 'mini-map': 3, 'drag': 1, 'pinch': 1}[name])
            self.assertFalse(any('keys/' in x or '..' in x for x in list(req) + list(optional)))
            image = start.pack(local)
            with tarfile.open(mode='r:', fileobj=io.BytesIO(image)) as arc:
                self.assertEqual(arc.getnames(), list(local))
                self.assertNotIn('start.py', arc.getnames())
                for p in arc:
                    self.assertEqual(arc.extractfile(p).read(), local[p.name])

    def test_rejects_changed_files_and_manifest(self):
        d = self.home / 'drag'
        shutil.copytree(ROOT / 'patches/drag', d)
        (d / 'run.sh').write_bytes(b'changed')
        with self.assertRaises(ValueError):
            start.load_package(d)
        (d / 'SHA256SUMS').write_bytes(b'')
        with self.assertRaises(ValueError):
            start.load_package(d)
        with self.assertRaises(ValueError):
            start.load_package(ROOT / 'patches/drag', 'pinch')

    def test_invalid_target(self):
        for bad in ['', '-Ffoo', 'a@b', 'root@-x', 'x y', 'nac;id', 'host\n', 'x/../../y']:
            with self.assertRaises(ValueError):
                start.connection(bad)

    def test_readonly_key_check(self):
        with patch.object(Path, 'is_file', return_value=True):
            with patch.object(subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, b'')) as call:
                start.connection('my-nac')('true')
        args = call.call_args.args[0]
        for param in ['BatchMode=yes', 'StrictHostKeyChecking=yes', 'UpdateHostKeys=no', 'ForwardAgent=no']:
            self.assertIn(param, args)
        self.assertFalse(call.call_args.kwargs.get('shell'))
        self.assertEqual(args[-2], 'my-nac')

    def test_check_and_cancel_never_install(self):
        for name in start.MANIFESTS:
            files = package(name)
            for op, state in [('check', b'READY x'), ('install', b'INSTALLED x'),
                              ('install', b'READY x'), ('undo', b'')]:
                calls = []
                def send(cmd, data):
                    calls.append(cmd)
                    return state
                start.handle(name, files, op, 'nac', send, self.home, lambda _p: '')
                self.assertTrue(all(cmd.endswith('sh ./run.sh check\n') for cmd in calls))
                self.assertEqual(len(calls), int(op != 'undo'))
        self.assertFalse(list(self.home.iterdir()))

    def test_confirmation_per_module(self):
        for name in ('pinch', '06-cluster', 'mini-map'):
            def send(cmd, data):
                self.assertTrue(cmd.endswith('sh ./run.sh check\n'))
                return b'READY x'
            start.handle(name, package(name), 'install', 'nac', send, self.home, lambda _: 'P')
        self.assertFalse(list(self.home.iterdir()))

    def test_real_mini_map_backup_then_install(self):
        n = 'mini-map'
        files = package(n)
        by_sum = {start.sha(v):v for v in package('06-cluster').values()}
        data = {p: by_sum[h] for p, h in start.manifest(files['required.sha256']).items()}
        saved = fake_tar(data)
        steps = []
        def send(cmd, payload=b''):
            if cmd.endswith('sh ./run.sh check\n'):
                steps.append('check')
                return b'READY mini-map\n'
            if cmd.startswith('cd /\n'):
                steps.append('hash')
                return files['required.sha256']
            if cmd.startswith('cd / && tar '):
                steps.append('backup')
                return saved
            self.assertTrue(cmd.endswith('sh ./run.sh install\n'))
            folder = next((self.home / 'Peugeot-508-backups').iterdir())
            self.assertEqual((folder / 'before.tar').read_bytes(), saved)
            self.assertEqual(start.manifest((folder / 'SHA256SUMS').read_bytes())['before.tar'],
                             start.sha(saved))
            steps.append('install')
            return b'OK mini-map'
        start.handle(n, files, 'install', 'nac', send, self.home, lambda _: 'P CIROCCO')
        self.assertEqual(steps, ['check','hash','backup','install'])

    def test_restart_only_after_real_change(self):
        for n in start.MANIFESTS:
            for action in ['check', 'install', 'undo']:
                cmd = start.stage_script(n, action)
                auto = n != 'mini-map' and action != 'check'
                self.assertEqual('P508_REBOOT_REQUEST' in cmd, auto)
                self.assertEqual('reboot || exit' in cmd, auto)
                if auto:
                    self.assertIn('sh ./run.sh ' + action, cmd)
                    self.assertLess(cmd.index('state=$(sh ./run.sh check)'), cmd.index('P508_REBOOT_REQUEST'))
                    self.assertIn('INSTALLED' if action == 'install' else 'READY', cmd)
        with self.assertRaises(ValueError):
            start.stage_script('pinch', 'other')

    def test_missing_restart_confirmation(self):
        with self.assertRaises(ValueError):
            start.invoke(lambda *args: b'OK install 06', '06-cluster', b'package', 'install')

    def test_bad_backup_or_state_stops_install(self):
        n = 'mini-map'
        files = package(n)
        for broken in [b'', b'READY x\nINSTALLED x', b'STOP flags', b'READY mini-map']:
            def send(cmd, payload=b''):
                self.assertNotIn('sh ./run.sh install', cmd)
                if payload:
                    return broken
                if cmd.startswith('cd /\n'):
                    return files['required.sha256']
                return fake_tar({'unrelated': b'bad'})
            with self.assertRaises(ValueError):
                start.handle(n, files, 'install', 'nac', send, self.home, lambda _: 'P CIROCCO')
        self.assertFalse(list(self.home.iterdir()))

    def test_failed_write_is_not_retried(self):
        calls = []
        def send(cmd, payload):
            self.assertIn('sh ./run.sh undo', cmd)
            calls.append(cmd)
            raise RuntimeError('disconnected')
        with self.assertRaises(RuntimeError):
            start.handle('drag', package('drag'), 'undo', 'nac', send, self.home, lambda _: 'P')
        self.assertEqual(len(calls), 1)

    def test_undo_uses_original_wrapper(self):
        for name in start.MANIFESTS:
            def send(cmd, payload):
                self.assertIn('sh ./run.sh undo', cmd)
                self.assertEqual(payload, start.pack(package(name)))
                return b'OK undo x\n' if name == 'mini-map' else b'OK undo 06\nP508_REBOOT_REQUEST\nP508_REBOOT_ACCEPTED\n'
            start.handle(name, package(name), 'undo', 'nac', send, self.home, lambda _: 'P')


if __name__ == '__main__':
    unittest.main()
