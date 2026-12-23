# Contributing to lovevox

lovevox is a Lua library of SunVox bindings for LÖVE 11.5 (LuaJIT FFI), plus a later workbench app. The aim is SunVox and LÖVE tools that non-coders can use. They are tuned for a dream-like point-and-click game and kept general.

lovevox is an independent library for LÖVE 11.5; it is not affiliated with or endorsed by the LÖVE project.

Jason owns the project and approves merges. Beckett reviews pull requests. If this document and the code disagree, Beckett reconciles them before the convention changes.

Developed with Grok Bot and Cursor/Grok Build agents.

## 1. Purpose and licence

- The library code is MIT. The root `LICENSE` covers `sunvox.lua`, `main.lua`, the tests and the tools. The moonvox (megagrump) MIT notice is in `licenses/moonvox-MIT.txt` and is reproduced in the header of `sunvox.lua`.
- The demo games (`examples/Skipjack src/`, `examples/skipjack_v13/`, `examples/upbeat/`, `examples/phasewing/`, `examples/bellhop/`) are CC BY-NC-SA 4.0, not MIT; see each folder's `LICENSE`. Vendored lovevox copies inside them stay MIT.
- The bundled SunVox binaries in `libs/` are not covered by that `LICENSE`. They are under SunVox's own licence (`licenses/LICENSE.txt`), which allows free use, including commercial use, on condition that a product shows the "Powered by SunVox (modular synth & tracker) Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru" credit and ships that licence's text files. Component notices are in `licenses/`.
- `licenses/lib_sunvox-MIT.txt` is the verbatim source-tree MIT from `lib_sunvox/LICENSE` in the official SunVox library download: "SunVox library is distributed under the MIT license: Copyright (c) 2007 - 2025, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru".
- `licenses/` also holds `sundog.txt`, `libflac.txt`, `tremor.txt`, and the verbatim component notices `devrgn.txt` (region clipping), `libogg.txt`, `libvorbis.txt`, and `dr_mp3.txt`. See `licenses/README.txt`.
- Licence files change only by agreement between Jason and Beckett.
- A binary update also updates `libs/SHA256SUMS.txt` and `LIB_VERSION` in `sunvox.lua`.

## 2. Module layout

```
sunvox.lua               the whole library, one file, require("sunvox") -> lib; lib.Project is the project object
  1  C declarations (all 96 sv_* functions of 2.1.4d)     7  controllers: ctl/getCtl/ctlRamp/ctlPulse/setBase
  2  platform table + library loading                    8  notes, tracks
  3  init / deinit / render / update                     9  events: define / on / trigger
  4  pitch / note / frequency helpers                   10  inspector: getModules / getCtls / dump
  5  Project: slots, load, transport                    11  graph builder: addModule / connect / buildGraph
  6  module + controller lookup by name
libs/<platform>/<arch>/  13 unmodified 2.1.4d binaries            licenses/  SunVox licence texts + moonvox MIT
tests/selftest.lua       headless suite, love . --test            tools/run_tests.sh  runner; build_demo_sunvox.py
sunvox/music.lua         F2 music: scales, chords, ratios, microtonal (require("sunvox.music"))
sunvox/rhythm.lua        F3 rhythm: Euclidean patterns, steps, swing, chance (require("sunvox.rhythm"))
sunvox/units.lua         F5 units: pct, Hz, dB, semitones (require("sunvox.units"))
sunvox/snapshot.lua      F6 snapshots: capture / restore / blend (require("sunvox.snapshot"))
sunvox/rng.lua           F4 seeded streams and walks (require("sunvox.rng"))
examples/metronome_garden/ P1 Metronome garden (v1.2 proof of concept)
sunvox/signals.lua       v1.4 E1 scope and signals: taps, levels, FFT bands, onsets (require("sunvox.signals"))
examples/signal_bench/   v1.4 E1 Signal bench
sunvox/space.lua         v1.4 E2 + E3 space model, zones and emitters: graph and plane spaces, Aseprite slices, scatter, budget (require("sunvox.space"))
examples/space_bench/    v1.4 E2 + E3 Space bench
sunvox/voices.lua        v1.4 E4 voice manager: polyphony caps, steal policies, stale-safe voice handles (require("sunvox.voices"))
sunvox/roaming.lua       v1.4 E4 roaming characters, carried emitters and the carried radio, on sunvox/space.lua (require("sunvox.roaming"))
examples/roaming_bench/  v1.4 E4 Roaming bench
sunvox/adaptive.lua      v1.4 E5 adaptive music: states, layers, quantized switching, stingers, key/radio following (require("sunvox.adaptive"))
sunvox/mutate.lua        v1.4 E6 crossfaded sub-graph swaps, seeded bounded mutation, drift macro (require("sunvox.mutate"))
examples/adaptive_bench/ v1.4 E5 + E6 Adaptive & Mutate bench
sunvox/mixer.lua         v1.4 E7 slot mixer: per-slot gain, fades, mute/solo, crossfades via sv_volume (require("sunvox.mixer"))
examples/three_rooms/    v1.4 P3 Three rooms proof of concept
examples/generative_poc/ interactive example                      main.lua + conf.lua  clickable demo
assets/                  demo.sunvox, the radio MetaModule         reference/  sunvox.h, changelog
```

An earlier proof of concept (Fail Better, not in this repository) uses the same `sunvox.lua`. It also has Lua data packs, sandboxed mods in `mods/<name>/mod.lua`, and a SplitMix64 named-child RNG, which was the starting point for F4.

**Where new modules go:** each new module gets its own file beside `sunvox.lua` (for example `sunvox/clock.lua`, loaded with `require("sunvox.clock")`). The same pattern is `sunvox/music.lua`, `sunvox/rhythm.lua`, `sunvox/rng.lua`, `sunvox/units.lua`, and `sunvox/snapshot.lua`. `sunvox.lua` stays backwards compatible: add to it, don't rename or remove. `sunvox/music.lua` takes the shared argument checks from the internal table `lib._args` (`finiteArg`, `rangeArg`, `positiveArg`, `intArg`, `trackArg`) and calls them directly from its public functions, so errors blame the caller.

F1 is that clock (`sv_set_event_t`). It requires the SunVox module it was loaded under, so a vendored `lib/sunvox.lua` with `lib/sunvox/clock.lua` is `require("lib.sunvox.clock")`. Offline, a running clock installs `sunvox.setAudioTimeSource` and `sunvox.render` pulls `sunvox.AUDIO_SLICE` (16) frames at a time. That source is global: all running offline clocks share one timeline. The first to start installs it, later ones join it with a sample offset, and the last to stop clears it, and only if it is still the one the clocks installed (`sunvox.getAudioTimeSource()` returns the current source). With no clock running, render behaves as before.

F2 is music (scales, chords, ratios, microtonal): `sunvox/music.lua`, done (PR #9). F3 is rhythm (Euclidean patterns, step sequences, swing, chance): `sunvox/rhythm.lua`, done (PR #10). F4 is seeded streams: `sunvox/rng.lua`, done (PR #11). F5 is human units: `sunvox/units.lua`, done (PR #12). F6 is snapshots from last-written values: `sunvox/snapshot.lua`, done (PR #12). Behaviour of each one is settled in that item's brief, not in this file. Names and the fact that they are planned are in [ROADMAP.md](ROADMAP.md). This file does not commit to details or dates.

## 3. Naming and formatting

- **Public functions are lowerCamelCase**, with the verb first: `pitchToFreq`, `ctlRamp`, `ctlCancelAll`, `playFromBeginning`, `getCtl`, `isRamping`, `buildGraph`.
- Engine-level functions are `lib.xxx()`; per-slot methods are `Project:xxx()`. The object is `Project` (not `Song`).
- `lib.` holds public module constants in UPPER_SNAKE: `VERSION`, `LIB_VERSION`, `MAX_SLOTS`, `MAX_TRACKS`, `FLAGS`, `MODULE_TYPES`, `curves`.
- File-level private constants are `local UPPER_SNAKE` (`BASEFREQ`, `SCALED`, `ACTION_KEYS`, `CDEF_TYPES`).
- **Private helpers are `local function name`**: `openSlot`, `live`, `scaledArg`, `curveFn`, `listNames`.
- **Internal methods and fields start with `_`**: `Project:_write`, `Project:_current`, `self._ramps`, `self._h`.
- Options go in an `opts` table at the end (`opts.scaled`, `opts.force`, `opts.offline`), sometimes with shorthand aliases (`proj:ctl(..., {base=true})` = `setBase`). Modules and controllers are addressed **by name or number**. Names match exactly first, then case-insensitively; controller names also match a unique prefix.
- Lua data tables describe behaviour: event actions (`{module=, note=, ctl=, to=, ramp=, curve=}`) and `buildGraph` specs. Follow this style for designers' data.
- Formatting: 2-space indent, no tabs. Public API gets a `---` doc comment above it, often with a usage example.
- **No globals.** The suite loads `sunvox.lua` in a strict environment, so any global read or write fails the tests. Keep every top-level name `local` and return the module table.

## 4. Error reporting

The code uses both `error()` and `return nil, err`, and each has a pattern:

- **`return nil, err` for failures outside the programmer's control**: engine or OS failures, files, setup order.
  - Examples: `sunvox.init()` (library not found, `sv_init` failed), `sunvox.load()` (not initialised, unreadable, no `SVOX` header, engine load failed), `new()` (all 16 slots busy).
  - Users write `assert(sunvox.init())`.
  - Calls that talk to the engine report a refusal with `nil, err` and leave Lua state unchanged, so a retry is safe: `noteOff` (notes whose off failed stay tracked), `allNotesOff`, `silence`, `bend`, `close` (the project stays open), `noteFreq` (`nil, err, track`: the note is playing at the nearest semitone) and a failed controller write inside `buildGraph` (which rolls back first).
- **`error(msg, level)` for bad arguments or programmer mistakes**: unknown module or controller name, wrong type, unknown curve or flag, track out of range, a non-finite or out-of-range number (NaN, inf, a fractional frame count or track, Hz <= 0), unknown event-action key, a closed project. Use the `finiteArg`, `rangeArg`, `positiveArg`, `intArg` and `trackArg` helpers in `sunvox.lua` for every number that reaches native code.
  - Pass a level so the message points at the caller (usually 2, 3 from deeper helpers).
- **Messages help the user fix the problem.** They name the function, quote the bad value, and list the valid options:
  `"controller 'Cutof' not found on module 'FILTER'. Controllers (index 'name'; SunVox's app shows index+1): ..."`
  Engine error codes and `lib.getLog()` are added when useful.
- There are no silent clamps except where documented: normalised values clamp to 0..32768; a NaN or negative `dt` becomes 0; a positive `dt` is never clamped.
- Validate Lua tables early, as `define()` does: reject unknown keys and list the valid ones.

## 5. Tests

The framework is home-made and lives in `tests/selftest.lua`: `check(name, ok, detail)`, `section(s)`, `near(a,b,tol)`, `errmsg(fn,...)`. There are no test libraries.

It is deterministic because SunVox runs **offline**. The tests pull audio with `sunvox.render()` and measure it: RMS for "makes sound", zero-crossings for pitch.

From the repository root:

```bash
bash tools/run_tests.sh
```

It needs LÖVE 11.5, `xvfb-run` and python3.

A passing run prints `ALL TESTS PASSED` and exits 0. It runs (1) the game folder with **0 failed**; (2) a zipped `.love` in an isolated temporary `XDG_DATA_HOME` with **0 failed**, verifying the binary is copied to the save directory; (3) a real-time smoke test, which passes when an audio device is available and prints `SKIP` (still exit 0 unless `SUNVOX_REQUIRE_RT=1`) when `sv_init` cannot open one.

The Fail Better proof of concept has its own runner, and its README reports 59/59 autoplay checks. That suite is not part of this repository.

**Every item ships with tests** (a new `section(...)` in `tests/selftest.lua`, or a new test file that the runner calls) **and a small example** (under `examples/`, or a few lines in the README). Keep the existing 815 checks green, and document new API in [GUIDE.md](GUIDE.md), and add a line for a new module to the README's module list.

## 6. Workflow

1. The plan changes only by agreement between Jason and Beckett. Roadmap: [ROADMAP.md](ROADMAP.md), and the live board at <https://cursor.com/canvas/store-f5f9aecd-aae3-400b-b9fd-d83b328feca1/afa3b90e-75a6-4503-a627-667723d5d34c>.
2. For each item, Beckett writes a brief. The work lands as a pull request on <https://github.com/leastfraction/lovevox>.
3. Beckett reviews the pull request for consistency with these conventions. Jason approves the merge.
4. An item is **Done** only when the tests pass and, where sound matters, Jason has heard it on Windows. The test script and CI run on Linux, so Windows audio is not verified by them.
5. At first, one item per pull request. Later, a phase at a time, with testing and review. Jason may use Gemini for outside code review.
6. In the pull request description, list: what changed, new tests and the pass count, anything unverified (Windows/macOS, real-time audio), and any licence-file change.

## 7. Gotchas

- **Loading the binary:** `ffi.load` needs a real file. From a zipped `.love` or a fused exe, the binary is copied to the save directory (`sunvox_lib/<LIB_VERSION>-<platform>-<arch>/`). `sunvox.libraryPath()` lists every path tried. The loader looks for `libs/` next to the module, so `require("lib.sunvox")` finds `lib/libs/`. Each extracted copy is compared by SHA-256 content, written to a `.part` file, renamed into place (the old file is removed first, because Windows will not rename over an existing file), and verified after writing; a copy that fails or does not match is never loaded. Any loaded library must export every function in `REQUIRED_SYMBOLS`, and `init` refuses a runtime older than 2.1.
- **Platforms:** the layout is `libs/<platform>/<arch>/sunvox.dll|so|dylib` (`libsunvox.so` on Android). Only linux/x64 is tested here. The cdef uses `__stdcall` on 32-bit Windows. On Windows, path separators are converted to `\`.
- **Asynchronous writes:** `ctl`/`note` are applied by the audio thread at the next block. `getCtl` straight after `ctl` may return the old value. The ramp engine therefore starts from the value it last wrote (`self._last`). Respect this for F6 snapshots.
- **Time sources:** `sv_get_ticks()`, the `ticks` argument of `sv_audio_callback`, `sv_set_event_t` (declared but not yet wrapped), and `sv_get_time_map`. F1 must say which one it uses, and behave the same offline and in real time.
- **Threads:** in real-time mode SunVox has its own audio thread. Controller and event calls are safe from the main thread. Structural changes need `proj:lock()`/`unlock()` or `withLock(fn)`, then `proj:refresh()`. `sunvox.update` and the helpers are main-thread only. Offline mode implies `ONE_THREAD`.
- **Notes:** a note stays on until a note-off, so the call passes `duration`. Tracks are shared across the project: auto-notes use 8..31, and tracks ≥32 are silent. There are 16 slots.
- **Units:** `ctl` defaults to normalised 0..32768, which is quantised. `{scaled=0}` gives the real value. The SunVox app numbers controllers from 1, the API from 0. `volume` and `vel` are 0..1.
- **SunVox accepts any bytes as a project**, so `load` checks the `SVOX` header itself.
- **Shutdown:** call `sunvox.deinit()` in `love.quit`. GC finalizers use a generation counter, so a stale finalizer from an earlier init/deinit cycle does nothing.
- **Time:** call exactly one of `sunvox.update(dt)` and `proj:update(dt)` per frame.
- The Fail Better README notes timing jitter of about ±1 frame when notes are scheduled from `love.update`. That is the problem F1 exists to solve.
