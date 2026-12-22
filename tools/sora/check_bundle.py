"""Reject local paths or personal artifacts in the packaged macOS application."""
from pathlib import Path
import sys

def check(bundle):
    if not (bundle / 'Contents/MacOS/SORA').is_file():
        raise SystemExit('Missing SORA executable')
    paths = {b'/Users/', b'/private/var/folders/', b'/var/folders/',
             bytes(Path.home()), bytes(Path.cwd())}
    excluded = {'.cst', '.3ds', '.cia', '.cci', '.sav', '.p12', '.mobileprovision',
                '.log', '.key', '.pem', '.3dsx', '.env'}
    for item in bundle.rglob('*'):
        if item.is_symlink() and not item.resolve().is_relative_to(bundle.resolve()):
            raise SystemExit('External symlink in bundle')
        if not item.is_file():
            continue
        if item.suffix.lower() in excluded or item.name in {'.DS_Store', '.env'}:
            raise SystemExit('Unexpected private or generated file in bundle')
        data = item.read_bytes()
        if any(p in data or p.decode().encode('utf-16le') in data for p in paths if len(p) > 1):
            raise SystemExit(f'Local path in {item.relative_to(bundle)}')

if __name__ == '__main__':
    check(Path(sys.argv[1]))
