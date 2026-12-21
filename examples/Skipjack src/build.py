"""Build the portable game and, optionally, a self-contained Windows x64 folder.

    python build.py
    python build.py --windows /path/to/love-11.5-win64

Uses only Python's standard library. Run with the project root as cwd.
The Windows option accepts the extracted official LÖVE runtime directory.
"""
from argparse import ArgumentParser
from pathlib import Path
from io import BytesIO
from zipfile import ZipFile, ZIP_DEFLATED
from hashlib import sha256

parser = ArgumentParser(description=__doc__)
parser.add_argument("--windows", type=Path)
args = parser.parse_args()
game, out = Path("game"), Path("dist")
game_license = Path("LICENSE")  # CC BY-NC-SA 4.0 for the game itself
out.mkdir(exist_ok=True)
assert (game / "main.lua").is_file(), "Start in the directory containing game/"
assets = [p for p in sorted(game.rglob("*"))
          if p.is_file() and not p.name.startswith(".") and
          p.name != "reel.lua" and p.suffix in (".lua", ".md", ".txt", ".dll", ".so", ".dylib")]

def archive(include_native):
    data = BytesIO()
    with ZipFile(data, "w", ZIP_DEFLATED, compresslevel=9) as z:
        for p in assets:
            if include_native or "libs" not in p.parts:
                z.write(p, p.relative_to(game).as_posix())
        if game_license.is_file():
            z.write(game_license, "LICENSE")
    return data.getvalue()

def report(dest):
    print(dest, dest.stat().st_size, "bytes", sha256(dest.read_bytes()).hexdigest())

love = out / "Skipjack.love"
love.write_bytes(archive(True))
report(love)
if args.windows:
    runtime = args.windows
    win = out / "Skipjack-Windows-x64.zip"
    # Standard LÖVE fusion. Keep the native SunVox DLL beside the game
    # in its platform directory. No extraction to AppData is needed.
    with ZipFile(win, "w", ZIP_DEFLATED, compresslevel=9) as z:
        z.writestr("Skipjack/Skipjack.exe", (runtime / "love.exe").read_bytes() + archive(False))
        for p in sorted(runtime.glob("*.dll")):
            z.write(p, "Skipjack/" + p.name)
        z.write(runtime / "license.txt", "Skipjack/LOVE-LICENSE.txt")
        if game_license.is_file():
            z.write(game_license, "Skipjack/LICENSE")
        native = "libs/windows/x64/sunvox.dll"
        z.write(game / native, "Skipjack/" + native)
        for p in assets:
            if p.suffix in (".md", ".txt"):
                z.write(p, "Skipjack/" + p.relative_to(game).as_posix())
        for p in sorted(Path("98.4-FM").glob("*")):
            if p.is_file():
                z.write(p, "Skipjack/" + p.as_posix())
    report(win)
