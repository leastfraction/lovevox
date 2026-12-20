# libs/ — SunVox Library binaries

`sunvox.lua` looks for the binary at `libs/<platform>/<arch>/<file>` (inside the game folder, a zipped `.love`, or
beside a fused exe) and loads the one matching the machine it runs on. The layout is moonvox's `svlibs/` layout, renamed.

| folder | file | origin in the official `sunvox_lib-2.1.4d.zip` | tested here |
|---|---|---|---|
| `windows/x64`   | `sunvox.dll`   | `windows/lib_x86_64/sunvox.dll` | not run (only linux/x64 is exercised in CI); byte-identical to the DLL `love_radio` shipped |
| `windows/x86`   | `sunvox.dll`   | `windows/lib_x86/sunvox.dll`    | no (the cdef uses `__stdcall` there) |
| `linux/x64`     | `sunvox.so`    | `linux/lib_x86_64/sunvox.so`    | **yes**, full test suite |
| `linux/x86`     | `sunvox.so`    | `linux/lib_x86/sunvox.so`       | no |
| `linux/armhf`   | `sunvox.so`    | `linux/lib_arm/sunvox.so` (ARMv6 hard-float, glibc 2.28+)   | no |
| `linux/armel`   | `sunvox.so`    | `linux/lib_arm/sunvox_armel.so` (old soft-float devices)    | no |
| `linux/arm64`   | `sunvox.so`    | `linux/lib_arm64/sunvox.so` (glibc 2.36+)                   | no |
| `macos/x64`     | `sunvox.dylib` | `macos/lib_x86_64/sunvox.dylib` | no |
| `macos/arm64`   | `sunvox.dylib` | `macos/lib_arm64/sunvox.dylib`  | no |
| `android/x64`, `x86`, `armv7`, `arm64` | `libsunvox.so` | `android/.../jniLibs/{x86_64,x86,armeabi-v7a,arm64-v8a}/libsunvox.so` | no |

All of them are the unmodified 2.1.4d binaries (December 2025) from <https://warmplace.ru/soft/sunvox/sunvox_lib-2.1.4d.zip>.
`SHA256SUMS.txt` lists their hashes. To update: unzip a newer official SunVox Library, drop the files into the same
folders (keep the file names), bump `LIB_VERSION` in `sunvox.lua` so the save-directory copy is refreshed.

Ship only the platforms you release for if size matters (each is about 1 MB; the lot is 15 MB).

Not supported: iOS (static `.a` only), Windows ARM64, 32-bit macOS.

What the loader does (see `lib.libraryPath()` to find out which path won):

1. `opts.libpath` if you passed one to `sunvox.init`;
2. `libs/<platform>/<arch>/<file>` through `love.filesystem`: loaded in place when the game runs from a folder; when it
   runs from a `.love` or a fused exe (a DLL cannot be loaded from inside a zip), it is copied once into the save
   directory as `sunvox_lib/2.1.4d-<platform>-<arch>/<file>` (compared by SHA-256 content when `love.data.hash` is available, falling back to size, written via a `.part` file and verified before loading) and loaded from there;
3. `<folder of the .love/exe>/libs/<platform>/<arch>/<file>` and `<folder>/<file>`;
4. the bare file name (system search path).
