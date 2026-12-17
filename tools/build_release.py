"""Build four desktop ZIPs and a single Python-free NAC terminal menu."""
import argparse
from pathlib import Path
import zipfile

if __package__:
    from .start import MANIFESTS, load_package, sha
else:
    from start import MANIFESTS, load_package, sha

ROOT = Path(__file__).resolve().parents[1]


def archive(out, prefix, files):
    path = out / (prefix + '.zip')
    with zipfile.ZipFile(path, 'w', compression=zipfile.ZIP_DEFLATED) as z:
        for member in sorted(files):
            item = zipfile.ZipInfo(prefix + '/' + member, (2026, 12, 17, 12, 0, 0))
            item.create_system = 3
            leaf = member.split('/', 2)[-1] if member.startswith('patches/') else member
            executable = leaf in ('install-all.sh', 'uninstall-all.sh', 'run.sh',
                                  'package/feature-apply.sh', 'package/map508')
            item.external_attr = (0o100755 if executable else 0o100644) << 16
            z.writestr(item, files[member], compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(path) as z:
        if z.testzip() or len(z.namelist()) != len(files):
            raise ValueError(path.name)
        for member, content in files.items():
            if z.read(prefix + '/' + member) != content:
                raise ValueError(member)
    print(path.name, len(files), 'OK')
    return sha(path.read_bytes()) + '  ' + path.name


def build(out):
    out.mkdir(parents=True, exist_ok=True)
    client = (ROOT / 'tools/start.py').read_bytes()
    native = {
        'install-all.sh': (ROOT / 'install-all.sh').read_bytes(),
        'uninstall-all.sh': (ROOT / 'uninstall-all.sh').read_bytes(),
        'NAC-Unchained-LICENSE.md': (ROOT / 'NAC-Unchained-LICENSE.md').read_bytes(),
        'README.md': (ROOT / 'docs/nac.md').read_bytes(),
    }
    sums = []
    for name, pin in MANIFESTS.items():
        if ('pin=' + pin).encode() not in native['install-all.sh']:
            raise ValueError('Check NAC manifest pin for ' + name)
        module, files = load_package(ROOT / 'patches' / name, name)
        native.update({'patches/' + module + '/' + k: v for k, v in files.items()})
        sums.append(archive(out, '508-' + module, {**files, 'start.py': client}))
    sums.append(archive(out, 'NAC_508', native))
    (out / 'SHA256SUMS.txt').write_bytes(('\n'.join(sums) + '\n').encode('ascii'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    build(parser.parse_args().output)
