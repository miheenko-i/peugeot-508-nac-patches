"""Build the four independent ZIPs from the verified package directories."""
import argparse
from pathlib import Path
import zipfile

if __package__:
    from .start import MANIFESTS, load_package, sha
else:
    from start import MANIFESTS, load_package, sha

ROOT = Path(__file__).resolve().parents[1]


def build(out):
    out.mkdir(parents=True, exist_ok=True)
    client = (ROOT / 'tools/start.py').read_bytes()
    sums = []
    for name in MANIFESTS:
        folder = ROOT / 'patches' / name
        module, files = load_package(folder, name)
        files['start.py'] = client
        prefix = '508-' + module
        archive = out / (prefix + '.zip')
        with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED) as z:
            for member in sorted(files):
                item = zipfile.ZipInfo(prefix + '/' + member, (2026, 12, 17, 12, 0, 0))
                item.create_system = 3
                executable = member in ('run.sh', 'package/feature-apply.sh', 'package/map508')
                item.external_attr = (0o100755 if executable else 0o100644) << 16
                z.writestr(item, files[member], compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        with zipfile.ZipFile(archive) as z:
            if z.testzip() or len(z.namelist()) != len(files):
                raise ValueError(archive.name)
            for path, content in files.items():
                if z.read(prefix + '/' + path) != content:
                    raise ValueError(path)
        sums.append(sha(archive.read_bytes()) + '  ' + archive.name)
        print(archive.name, len(files), 'OK')
    (out / 'SHA256SUMS.txt').write_bytes(('\n'.join(sums) + '\n').encode('ascii'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    build(parser.parse_args().output)
