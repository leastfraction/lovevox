"""Build the portable game and, optionally, a self-contained Windows x64 folder.

    python build.py
    python build.py --windows /path/to/love-11.5-win64

Uses only Python's standard library. Paths are relative to this file, so it
can be run from any directory. The native SunVox libraries are taken from the
repository's libs/ (this folder does not vendor its own copy).
The Windows option accepts the extracted official LÖVE runtime directory.
"""
from argparse import ArgumentParser
from pathlib import Path
from io import BytesIO
from zipfile import ZipFile, ZIP_DEFLATED
from hashlib import sha256

# The repository keeps one copy of the native SunVox libraries in libs/ at the repo root.
REPO_LIBS = Path(__file__).resolve().parents[2] / "libs"
DESKTOP_BINARIES = (
    "linux/x64/sunvox.so",
    "linux/arm64/sunvox.so",
    "windows/x64/sunvox.dll",
    "macos/x64/sunvox.dylib",
    "macos/arm64/sunvox.dylib",
)

parser = ArgumentParser(description=__doc__)
parser.add_argument("--windows", type=Path)
args = parser.parse_args()
here = Path(__file__).resolve().parent
game_license = here / "LICENSE"  # CC BY-NC-SA 4.0 for the game itself
game, out = here / "game", here / "dist"
out.mkdir(exist_ok=True)
assert (game / "main.lua").is_file(), "Start in the directory containing game/"
assets = [p for p in sorted(game.rglob("*"))
          if p.is_file() and not p.name.startswith(".") and
          p.name != "reel.lua" and p.suffix in (".lua", ".md", ".txt", ".glsl")]

def archive(include_native):
    data = BytesIO()
    with ZipFile(data, "w", ZIP_DEFLATED, compresslevel=9) as z:
        for p in assets:
            z.write(p, p.relative_to(game).as_posix())
        if game_license.is_file():
            z.write(game_license, "LICENSE")
        if include_native:
            for rel in DESKTOP_BINARIES:
                src = REPO_LIBS / rel
                assert src.is_file(), f"Missing native binary: {src}"
                z.write(src, "libs/" + rel)
    return data.getvalue()

def report(dest):
    print(dest, dest.stat().st_size, "bytes", sha256(dest.read_bytes()).hexdigest())

love = out / "Phasewing.love"
love.write_bytes(archive(True))
report(love)
if args.windows:
    runtime = args.windows
    win = out / "Phasewing-Windows-x64.zip"
    # Standard LÖVE fusion. Keep the native SunVox DLL beside the game
    # in its platform directory. No extraction to AppData is needed.
    with ZipFile(win, "w", ZIP_DEFLATED, compresslevel=9) as z:
        z.writestr("Phasewing/Phasewing.exe", (runtime / "love.exe").read_bytes() + archive(False))
        for p in sorted(runtime.glob("*.dll")):
            z.write(p, "Phasewing/" + p.name)
        z.write(runtime / "license.txt", "Phasewing/LOVE-LICENSE.txt")
        if game_license.is_file():
            z.write(game_license, "Phasewing/LICENSE")
        native = "libs/windows/x64/sunvox.dll"
        z.write(REPO_LIBS / native[len("libs/"):], "Phasewing/" + native)
        for p in assets:
            if p.suffix in (".md", ".txt"):
                z.write(p, "Phasewing/" + p.relative_to(game).as_posix())
        for p in sorted((here / "Studio").glob("*")):
            if p.is_file():
                z.write(p, "Phasewing/" + p.as_posix())
    report(win)
