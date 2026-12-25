"""Build the installable ZIP with BeamNG's directory layout at its root."""
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

root = Path(__file__).resolve().parents[1]
mod = root / 'mod'
output = root / 'DestructibleWorld.zip'

with ZipFile(output, 'w', ZIP_DEFLATED, compresslevel=9) as archive:
    for path in sorted(mod.rglob('*')):
        if path.is_file():
            entry = ZipInfo(path.relative_to(mod).as_posix(), (2026, 11, 30, 0, 0, 0))
            archive.writestr(entry, path.read_bytes(), compress_type=ZIP_DEFLATED, compresslevel=9)

with ZipFile(output) as archive:
    if archive.testzip() is not None:
        raise SystemExit('The mod archive failed its CRC check.')
    names = archive.namelist()
    for required in ('scripts/destructibleWorld/modScript.lua', 'lua/ge/extensions/destructibleWorld.lua'):
        assert required in names, required

print(f'{output} ({output.stat().st_size:,} bytes)')
