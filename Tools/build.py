"""Copy the shared Mod Menu into every mod, then rebuild and check every ZIP.

    python Tools/build.py          build everything
    python Tools/build.py --check  only check that the copies and the ZIPs are up to date
"""
import json
import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
SHARED = ROOT / 'Tools' / 'shared'
MODS = {
    'Destructible World': 'DestructibleWorld.zip',
    'Tornado Pursuit': 'tornado_pursuit_davideo7.zip',
    'Speed Multiplier': 'speed_multiplier.zip',
    'Vehicle Size': 'vehicle_size.zip',
    'Fillable Trunk': 'fillable_trunk.zip',
}
STAMP = (2026, 12, 25, 0, 0, 0)  # fixed, so the same files always give the same ZIP


def files(folder):
    return {p.relative_to(folder).as_posix(): p.read_bytes() for p in sorted(folder.rglob('*')) if p.is_file()}


def main():
    check = '--check' in sys.argv
    problems = []
    shared = files(SHARED)
    for name, archive_name in MODS.items():
        mod, output = ROOT / name / 'mod', ROOT / name / archive_name
        for path, data in shared.items():
            target = mod / path
            if target.is_file() and target.read_bytes() == data:
                continue
            if check:
                problems.append(f'{name}: {path} differs from Tools/shared')
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
        content = files(mod)
        for path, data in content.items():
            if path.endswith('.json'):
                try:
                    json.loads(data)
                except ValueError as error:
                    problems.append(f'{name}: {path}: {error}')
        if not check:
            with ZipFile(output, 'w', ZIP_DEFLATED, compresslevel=9) as archive:
                for path, data in content.items():
                    archive.writestr(ZipInfo(path, STAMP), data, compress_type=ZIP_DEFLATED, compresslevel=9)
        with ZipFile(output) as archive:
            if archive.testzip() is not None:
                problems.append(f'{name}: {archive_name} is damaged')
            packed = {info.filename: archive.read(info) for info in archive.infolist()}
        if packed != content:
            problems.append(f'{name}: {archive_name} does not match mod/')
        print(f'{name}: {archive_name}, {len(content)} files, {output.stat().st_size:,} bytes')
    if problems:
        sys.exit('\n'.join(problems))


if __name__ == '__main__':
    main()
