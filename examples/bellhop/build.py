"""Build the portable game and source. To also fuse Windows, supply the unmodified
love-11.5-win64.zip or put it at rt/love-win.zip. Python 3.9+, standard library only.
"""
from pathlib import Path
import hashlib
import sys
import zipfile

root=Path(__file__).resolve().parent
# The repository keeps one copy of the native SunVox libraries in libs/ at the repo root.
repo_libs=root.parents[1]/"libs"
DESKTOP_BINARIES=("linux/x64/sunvox.so","linux/arm64/sunvox.so","windows/x64/sunvox.dll","macos/x64/sunvox.dylib","macos/arm64/sunvox.dylib")
dest=root/"dist"
dest.mkdir(exist_ok=True)
runtime=Path(sys.argv[1]) if len(sys.argv)>1 else root/"rt"/"love-win.zip"
game=root/"game"
files=[p for p in sorted(game.rglob('*')) if p.is_file() and not p.name.startswith('.')]
native=[(repo_libs/rel, Path("libs")/rel) for rel in DESKTOP_BINARIES]
for src,_ in native: assert src.is_file(), f"Missing native binary: {src}"
portable=dest/"Bellhop.love"
def add(z,name,data):
    info=zipfile.ZipInfo(str(name).replace(chr(92),"/"),date_time=(2026,12,20,12,0,0))
    info.external_attr=0o100644 << 16
    z.writestr(info,data,zipfile.ZIP_DEFLATED,compresslevel=9)
def build(path,folders):
    with zipfile.ZipFile(path,"w") as z:
        for p,name in folders: add(z,name,p.read_bytes())
    print(path.name,path.stat().st_size)

game_license=[(root/"LICENSE","LICENSE")] if (root/"LICENSE").is_file() else []  # CC BY-NC-SA 4.0 for the game itself
build(portable,[(p,p.relative_to(game)) for p in files]+native+game_license)
sources=files+[root/"build.py",root/"README.md",root/"tools"/"film.py",root/"tools"/"studio.py"]+[p for p,_ in game_license]
build(dest/"Bellhop-Source.zip",[(p,"Bellhop/"+p.relative_to(root).as_posix()) for p in sources])
if not runtime.is_file():
    print("The optional Windows runtime ZIP was not supplied.")
    sys.exit()
sha="ba6e56be2685e53c817749c4a5007f51137136fe5a3ab64920508babc2e74369"
if hashlib.sha256(runtime.read_bytes()).hexdigest()!=sha: raise SystemExit("Expected LÖVE 11.5 Windows x64 release ZIP")
win=dest/"Bellhop-Windows-x64.zip"
with zipfile.ZipFile(runtime) as love,zipfile.ZipFile(win,"w") as z:
    for member in sorted(love.namelist()):
        name=Path(member).name
        if name=="love.exe": add(z,"Bellhop/Bellhop.exe",love.read(member)+portable.read_bytes())
        if name.lower().endswith(".dll"): add(z,"Bellhop/"+name,love.read(member))
        if name=="license.txt": add(z,"Bellhop/LOVE-LICENSE.txt",love.read(member))
    for p in files:
        if "licenses" in p.parts or p.name=="PLAY.txt": add(z,"Bellhop/"+p.relative_to(game).as_posix(),p.read_bytes())
    for p,_ in game_license: add(z,"Bellhop/LICENSE",p.read_bytes())
with zipfile.ZipFile(win) as z:
    assert z.read("Bellhop/Bellhop.exe").endswith(portable.read_bytes())
print(win.name,win.stat().st_size)
