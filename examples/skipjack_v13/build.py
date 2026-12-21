"""Build the portable game and, optionally, a self-contained Windows x64 folder.

    python build.py
    python build.py --windows /path/to/love-11.5-win64
    python build.py --out /tmp/skipjack_dist

Uses only Python's standard library. Stages root sunvox.lua, sunvox/, native
desktop binaries from libs/, and current license notices so Skipjack.love is
completely self-contained outside the checkout.
"""
from argparse import ArgumentParser
from pathlib import Path
from io import BytesIO
from zipfile import ZipFile, ZIP_DEFLATED
from hashlib import sha256

DESKTOP_BINARIES = (
    "libs/linux/x64/sunvox.so",
    "libs/linux/arm64/sunvox.so",
    "libs/windows/x64/sunvox.dll",
    "libs/macos/x64/sunvox.dylib",
    "libs/macos/arm64/sunvox.dylib",
)

script_dir = Path(__file__).resolve().parent
game_license = script_dir / "LICENSE"  # CC BY-NC-SA 4.0 for the game itself
repo = script_dir.parents[1]

parser = ArgumentParser(description=__doc__)
parser.add_argument("--windows", type=Path)
parser.add_argument("--out", type=Path, default=None)
args = parser.parse_args()

game = script_dir / "game"
out = args.out if args.out is not None else (Path("dist") if (Path("game") / "main.lua").is_file() else script_dir / "dist")
out.mkdir(parents=True, exist_ok=True)
assert (game / "main.lua").is_file(), "Could not find game/main.lua next to build.py"
assert (repo / "sunvox.lua").is_file(), "Could not find root sunvox.lua"

game_assets = [
    p for p in sorted(game.rglob("*"))
    if p.is_file() and not p.name.startswith(".")
    and p.name != "reel.lua"
    and p.suffix in (".lua", ".md", ".txt")
    and p.relative_to(game).as_posix() != "LOVEVOX-LICENSE.txt"
    and "licenses" not in p.relative_to(game).parts
]
sunvox_helpers = [p for p in sorted((repo / "sunvox").glob("*.lua")) if p.is_file()]
root_licenses = [p for p in sorted((repo / "licenses").rglob("*")) if p.is_file() and not p.name.startswith(".")]


def archive(include_native: bool) -> bytes:
    data = BytesIO()
    with ZipFile(data, "w", ZIP_DEFLATED, compresslevel=9) as z:
        for p in game_assets:
            z.write(p, p.relative_to(game).as_posix())
        z.write(repo / "sunvox.lua", "sunvox.lua")
        for p in sunvox_helpers:
            z.write(p, "sunvox/" + p.name)
        if (repo / "LICENSE").is_file():
            z.write(repo / "LICENSE", "LOVEVOX-LICENSE.txt")
        for p in root_licenses:
            z.write(p, "licenses/" + p.relative_to(repo / "licenses").as_posix())
        if game_license.is_file():
            z.write(game_license, "LICENSE")
        if include_native:
            for rel in DESKTOP_BINARIES:
                src = repo / rel
                assert src.is_file(), f"Missing native binary: {src}"
                z.write(src, rel)
    return data.getvalue()


def report(dest: Path) -> None:
    print(dest, dest.stat().st_size, "bytes", sha256(dest.read_bytes()).hexdigest())


love_file = out / "Skipjack.love"
love_file.write_bytes(archive(True))
report(love_file)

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
        z.write(repo / native, "Skipjack/" + native)
        if (repo / "LICENSE").is_file():
            z.write(repo / "LICENSE", "Skipjack/LOVEVOX-LICENSE.txt")
        for p in root_licenses:
            z.write(p, "Skipjack/licenses/" + p.relative_to(repo / "licenses").as_posix())
        for p in game_assets:
            if p.suffix in (".md", ".txt"):
                z.write(p, "Skipjack/" + p.relative_to(game).as_posix())
        fm_dir = script_dir / "98.4-FM"
        if fm_dir.is_dir():
            for p in sorted(fm_dir.glob("*")):
                if p.is_file():
                    z.write(p, "Skipjack/98.4-FM/" + p.name)
    report(win)
