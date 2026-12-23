<img width="621" height="574" alt="Neon Pixel Lovevox Badge_export" src="https://github.com/user-attachments/assets/632cb595-6b3e-425f-ae57-088284c5a945" />

A Lua library of SunVox bindings for LÖVE 11.5 (LuaJIT FFI). The core bindings live in `sunvox.lua`, with optional helper modules under `sunvox/`. The current version is **1.3.0** (`sunvox.VERSION`), which adds the v1.3 design layer (D0–D5, P2) and the reliability passes (R5, R6). lovevox is an independent project for LÖVE 11.5.

`sunvox.lua` binds the official **SunVox Library 2.1.4d** (all 96 `sv_*` functions) and adds a small, game-oriented
layer on top: projects as objects, modules and controllers **by name**, notes with automatic track allocation,
**controller ramps** (a click can swell instead of jump), a tiny **event registry**, and a **graph builder** so a
whole synth patch can live as a plain Lua table (or mod data) with no `.sunvox` file.

**No MIDI, no OSC.** The engine runs inside your game's process; the game talks to it with function calls (`sv_send_event`,
`sv_set_module_ctl_value`): no ports, no drivers, direct C calls into the engine.

**Latency.** Calling the engine directly adds no delay of its own, but sound still reaches the speakers later. In real-time mode, SunVox's own output buffer sets that delay; set its size with `config = "buffer=..."` in `sunvox.init`. `sunvox/clock.lua` can compensate for a known output latency with `opts.latency` (seconds) when it schedules quantized events through `sv_set_event_t`. If a game pulls audio offline and feeds it to LÖVE's own output queue (using the optional `sunvox/output.lua` helper), the queue depth adds its own buffer latency on top.

Contributor conventions are in [CONTRIBUTING.md](CONTRIBUTING.md). Planned work is listed, without dates, in [ROADMAP.md](ROADMAP.md). The test suite runs on Linux x64. The other builds in `libs/` are unmodified upstream binaries and are not executed by those tests.

## Quick start

```lua
local sunvox = require("sunvox")

function love.load()
  assert(sunvox.init())                                   -- picks libs/<platform>/<arch>/sunvox.dll|so|dylib
  song = assert(sunvox.load("assets/demo.sunvox"))
  song:playFromBeginning()

  song:define("itemClicked", {                            -- name a game event once...
    { module = "LEAD", note = "C5", vel = 0.9, duration = 0.3 },                              -- a one-off note
    { module = "DIST", ctl = "Power", to = 28000, ramp = 0.2, back = 1.5, curve = "smooth" }, -- swell up, fall back
  })
end
function love.mousepressed() song:trigger("itemClicked") end  -- ...fire it from anywhere
function love.update(dt)     sunvox.update(dt) end            -- advances ramps / timers / auto note-offs
function love.draw()         sunvox.drawCredit(8, 570, 600) end -- "Powered by SunVox" (licence requirement)
function love.quit()         sunvox.deinit() end
```

## What is in the box

```
sunvox.lua              the library (single file; require("sunvox"))
libs/<platform>/<arch>/ the official 2.1.4d binaries, 13 platform builds, 15 MB   (libs/README.md)
licenses/               SunVox Library licence + SunDog/FLAC/Tremor texts (must ship with games) + devrgn.txt, libogg.txt, libvorbis.txt, dr_mp3.txt + lib_sunvox MIT + moonvox MIT
main.lua, conf.lua      demo: clickable regions (note, distortion swell, filter drag, and the radio's Tuning dial)
examples/generative_poc/  interactive generative example (no .sunvox file; built with proj:buildGraph)
assets/demo.sunvox      tiny project the demo/tests use (built by tools/build_demo_sunvox.py with sv.py)
assets/radio/wireless_set13_am.sunvox   the 13-station AM radio MetaModule (slot 1 in the demo)
assets/organ.sunsynth   tiny official instrument, used by loadModule tests
tests/selftest.lua      the self-test suite;  tools/run_tests.sh runs it (folder, zipped .love, real-time smoke test)
screens/demo_screenshot.png
```

Run the demo: `love .` (add `--offline` if you have no audio device: everything still works, silently).
Keys: click/drag on the regions; `space` toggles the radio power; `d` dumps the project's modules.

The generative example (a mouse-steered hostile, clickable beacons, a 16th-note sequencer, all driving a
Lua-built synth graph): from this folder, `love examples/generative_poc`.

## Installing in your game

**Core only** (just the FFI binding and `Project` API): copy `sunvox.lua`, `libs/` (only the platforms you ship), the root `LICENSE`, and `licenses/` into your game.

**Full helpers** (clock, music, rhythm, rng, units, snapshot, output, macros, cues, buses, pack, overlay, signals, space, voices, roaming, adaptive, mutate, mixer): copy `sunvox.lua`, the `sunvox/` folder, `libs/` (only the platforms you ship), the root `LICENSE`, and `licenses/` into your game.

`require("sunvox")` finds `libs/` next to it (also when vendored in a subfolder: `require("lib.sunvox")` looks in `lib/libs/`, then `libs/`, and helpers load as `require("lib.sunvox.clock")` etc.). In `conf.lua`, nothing is required. Set `t.modules.audio = false` if you do not use `love.audio` (not required; keep `love.audio` enabled if you use `sunvox/output.lua`).

Zipped `.love` / fused exe: a DLL cannot be loaded from inside a zip, so the matching binary is copied to the save
directory (`sunvox_lib/2.1.4d-<platform>-<arch>/`) and loaded from there. The copy is compared by SHA-256 content,
not size, written to a `.part` file and renamed into place, and checked after writing; a copy that fails is never
loaded. Any loaded library must export every function lovevox needs, and `init` refuses a runtime older than 2.1.

The LÖVE save identity is `lovevox` (`t.identity` in `conf.lua`). The generative example uses `lovevox_generative_poc`. The save directory follows that identity, so a binary copied for an older identity is left behind and the next launch copies it again under the new one. Builds from before the rename used the identity `love_sunvox`: its save folder (for example `%APPDATA%\LOVE\love_sunvox` on Windows, `~/.local/share/love/love_sunvox` on Linux, `~/Library/Application Support/LOVE/love_sunvox` on macOS) only holds that old copy of the binary and can be deleted.

## API overview

Everything lives on the module table (`sunvox.*`) or on a **Project** object (`proj:*`, one engine slot each).
Errors for *programmer mistakes* (unknown module/controller, bad note name, bad arguments) are Lua errors with a message
that lists the valid choices; *runtime failures* (init, load) return `nil, message`.

### Engine

| call | notes |
|---|---|
| `sunvox.init(opts)` → `true` \| `nil, err` | `opts`: `freq`=44100, `channels`=2 (any other value is an error), `config` (sv_init string, e.g. `"buffer=1024"`), `flags` (list of `"NO_DEBUG_OUTPUT"`, `"OFFLINE"`, `"AUDIO_INT16"`, `"AUDIO_FLOAT32"`, `"ONE_THREAD"` or a number; default `NO_DEBUG_OUTPUT`), `debug=true` (keep the engine's console output), `offline=true` (= OFFLINE + AUDIO_FLOAT32 + ONE_THREAD: no audio device, you pull the audio; add `flags = {"AUDIO_INT16"}` for 16-bit samples instead). Passing both `AUDIO_INT16` and `AUDIO_FLOAT32` is an error, `libpath` / `libdir` (where the binary is) |
| `sunvox.deinit()` | closes every project and the engine. Call it in `love.quit`. Idempotent; `init` may follow. Returns `nil, err` if a close failed. Every project of the ended session is invalidated afterwards: using one raises an error, and closing one never touches a slot that a new session gave to another project. A GC sentinel also calls it when the Lua state closes |
| `sunvox.update(dt)` → `true` \| `nil, err` | once per frame: advances all projects' ramps, timers and auto note-offs. Returns `nil, err` when a retried note-off or ramp write gave up (see Retries); errors thrown by your callbacks propagate unchanged |
| `sunvox.load(source [, {force=true}])` → `proj` \| `nil, err` | `source`: a path (LÖVE filesystem first, so it works inside a `.love`; otherwise an OS path), the bytes of a `.sunvox` as a string, or a LÖVE `Data`/`FileData`. The engine "loads" any junk without complaint, so the `SVOX` header is checked first (`force` skips that) |
| `sunvox.new([opts])` | empty project, for `proj:buildGraph` / `addModule` or the raw `sv_*` API. `opts.trackFirst` / `opts.trackLast` set the auto-note track range (default 8..31; pass `0, 31` to use every track) |
| `sunvox.render(frames)` → `buffer, notSilent` | offline mode: pull `frames` of audio (interleaved stereo `float[]`, or `int16_t[]` with `AUDIO_INT16`); the buffer is reused within a session (a new `init` always gets a new one). Needs an initialised offline engine. `frames` must be an integer 0..`sunvox.MAX_RENDER_FRAMES` (2^22). `sunvox.audioCallback(buf, frames, latency, ticks)` is the raw form (`nil, err` if the engine is not initialised) |
| `sunvox.raw()` | the ffi namespace with every `sv_*` function (`sunvox.raw().sv_get_time_map(...)`); slot = `proj.slot` |
| `sunvox.getVersion()` `getSampleRate()` `getLog(n)` `getTicks()` `isInitialized()` `libraryPath()` | `libraryPath()` → path, how it was found, list of everything tried |
| `sunvox.platform()` | `{platform, arch, file, rel}` e.g. `linux/x64/sunvox.so` |
| `sunvox.credit()` / `sunvox.drawCredit(x, y, width, align)` | the "Powered by SunVox" text / draw it with `love.graphics.printf` |
| `sunvox.MAX_SLOTS` (16), `MAX_TRACKS` (32), constants `NOTE_OFF`, `ALL_NOTES_OFF`, `CLEAN_SYNTHS`, `SET_PITCH`... | |

### Project: transport and info

`proj:play()`, `playFromBeginning()` (alias `play_from_beginning`), `stop()` (1st call stops, 2nd resets the engine to
standby), `pause()`, `resume()`, `rewind(line)`, `isPlaying()`, `endOfSong()`, `setAutostop(bool)` / `getAutostop()`,
`volume([v])` (0..1 where 1 = 100 %; returns the previous value; no argument just reads),
`currentLine([fine])`, `signalLevel([channel])` (0..1), `name()`, `setName(s)`, `bpm()`, `tpl()`, `lengthLines()`,
`lengthFrames()`, `lengthSeconds()`, `save(path)`, `saveToString()`, `close()` (→ `true`, or `nil, err` if the engine refuses; the project then stays open), `isClosed()`.
**Locking:** `lock()` → `true` | `nil, err`; `unlock()` → `true`, `false` when nothing is locked (no engine call), `nil, err` if the engine refuses; `withLock(fn, ...)` returns all of `fn`'s results (nils included), does not run `fn` if the lock fails (`nil, err`), unlocks even if `fn` errors, and returns `nil, err` if the final unlock fails. `close()` inside `withLock` is allowed. `saveToString()` → string | `nil, err`; on Windows it goes through a temporary file in the save directory (`sunvox_tmp/`, deleted straight away; `init` also sweeps any left there by a crash) so the DLL's memory block never has to be freed across C runtimes.

### Modules and controllers by name

- `proj:module(nameOrNumber)` → module number. Exact name, then case-insensitive; numbers are validated. Cached (a miss
  rebuilds the cache once before failing; `proj:refresh()` forgets it after you add/remove modules via the raw API).
- `proj:ctlIndex(module, ctl)` → ctl index, resolved name, module number. Controller names: exact, then
  case-insensitive, then a **unique** case-insensitive prefix (`"pow"` → `Power`). Errors list what exists:
  `controller 'Cutoff' not found on module 'FILTER'. Controllers (index 'name'; SunVox's app shows index+1): 0 'Volume', 1 'Freq', ...`
- `proj:ctl(module, ctl, value, {scaled=})` → the integer sent. Sets a controller **now** (`sv_set_module_ctl_value`) and
  cancels a ramp running on it. `scaled`: `1` (default; also `"norm"`) = 0..32768 across the whole range; `0` (`"real"`)
  = the controller's own units; `2` (`"display"`) = the value the SunVox app shows. Enum controllers (Waveform, Type...) take their real number in
  every mode.
- `proj:ctlNorm(module, ctl, 0..1)`, `proj:getCtl(module, ctl [, scaled])`, `proj:ctlInfo(module, ctl)` →
  `{module, index, appNumber, name, type="normal"|"enum", min, max, displayMin, displayMax, offset, group, value, scaled, display}`.

### Notes

Notes go to **generator** modules via `sv_send_event`. A note sounds until its note-off.

- `proj:note(module, note, vel, track, duration)` → track used. `note`: `"C5"`, `"F#3"`, `"Bb4"`, tracker style `"A-4"`, or
  1..127 (**61 = C5**, 1 = C0). `vel`: 0..1 (nil = the module's default; sent as SunVox's 1..129). `track`: nil = automatic
  (round-robin over `proj.trackFirst..proj.trackLast`, default **8..31**, steals the longest-held note when all are busy;
  change with `proj:setTrackRange(first, last)` or `sunvox.new({ trackFirst = 0, trackLast = 31 })`).
  `duration`: seconds until an automatic note-off (driven by `sunvox.update`).
- `proj:activeTracks()` → how many tracks currently have a note started by `proj:note()` (sustaining or waiting for auto note-off).
  `noteOff` / `allNotesOff` / `silence` clear them, including a held note on an explicit track such as `proj:note("Drone", "C2", 0.55, 0)`.
- `proj:noteOff(module, note, track)`: `(module, note)` releases the notes you started with that name; `(module)` all of that
  module's; `()` everything `note()` has started; `(module, nil, track)` an explicit track. Returns how many it sent,
  or `nil, err` if the engine refused one (those notes stay tracked, so you can retry).
- `proj:allNotesOff()` (NOTECMD_ALL_NOTES_OFF: also stops notes started by the song's own patterns), `proj:silence()`
  (CLEAN_SYNTHS: cuts reverb/echo tails dead). Both return `true`, or `nil, err` (note records kept).
- `proj:noteFreq(module, hz, vel, track, duration)`, `proj:bend(track, hz [, module])` (NOTECMD_SET_PITCH: exact Hz on a playing note).
  `bend` returns `true` or `nil, err`; if the bend fails, `noteFreq` returns `nil, err, track` (the note is playing at the nearest semitone).
  Since D0b, `bend` only bends a note lovevox holds on that track (started by `proj:note`/`noteFreq` and not yet released).
  On any other track it sends nothing and returns `nil, "bend: no note held on track N"`, because SunVox's SET_PITCH on an
  idle track starts the module sounding with no note-off to follow (the stuck scratch found in UpBeat). To bend notes played
  by a song's own patterns, use `proj:send`.

Numbers that reach the engine are checked first: NaN, infinity, non-positive frequencies, fractional frame counts or
tracks, and tracks outside 0..31 raise an error naming the function and argument (`render`, `audioCallback`, the
pitch helpers, `note`, `noteOff`, `bend`, `noteFreq`, `send`, `after`, `ctl`, `setBase`, `ctlRamp`, `ctlPulse`,
`volume`, `rewind`, `addModule`/`loadModule` coordinates, and the clock). They also raise on negative `volume`, `ctlRamp` seconds, `ctlPulse` rise/fall/hold and `note` duration, and on a `signalLevel` channel above 1. A controller write the engine refuses is not
remembered, and a ramp only completes (and runs `onDone`) once its final value has been written.
- `proj:send(track, note, vel, module, ctl, ctlVal)`: the raw `sv_send_event` (module is 0-based here, +1 is added for you).

### Ramps, pulses, timers

- `proj:ctlRamp(module, ctl, target, seconds, curve, {scaled=, from=, onDone=})`: glide to `target`. Updated from
  `sunvox.update(dt)` (or `proj:update(dt)` if you do not use the former; never both). `curve`: `nil`/`"linear"`, `"smooth"`
  (= `"ease"`), `"smoother"`, `"in"`, `"out"`, `"inout"`, `"sine"`, or `function(t) -> 0..1`; add your own to `sunvox.curves`.
  A new ramp replaces the old one on that controller and starts from where it had got to. It also cancels a pulse
  running there, hold included, so an old pulse never comes back over it. `seconds <= 0` = immediate.
- `proj:ctlPulse(module, ctl, peak, rise, fall, curve, {scaled=, hold=, base=, fallCurve=, onDone=})`: swell up to
  `peak`, optionally hold, fall back to where it started. Re-triggering mid-swell still returns to the *original* value
  unless you change it with `setBase`. `rise` or `fall` of 0 is an instant jump (e.g. `ctlPulse("Filter", "Freq", 28000, 0, 1.5, "smooth")`
  snaps open and then closes smoothly); with both 0 the controller ends on the base at once and `onDone` runs.
- `proj:setBase(module, ctl, value, {scaled=})` (alias: `proj:ctl(..., { base = true })`): if a pulse is running on that
  controller, update its *return* target without clobbering the swell in flight (and, mid-fall, retarget the fall);
  if no pulse is running, set the controller immediately. `value` is in this call's `scaled` units and is converted to
  the pulse's own units, so the two calls may use different scales. Use this for continuous game parameters (e.g. danger)
  that must coexist with one-shot filter swells.
- `proj:ctlCancel(module, ctl)`, `ctlCancelAll()`, `isRamping([module, ctl])`.
- Retries: automatic work the engine refuses is tried again on each following update, at most 8 attempts in all (about 0.13 s at 60 fps): an automatic note-off from `duration`, a `ctlRamp` write, and a ramp whose curve returns a value that cannot be written (NaN). After the 8th refused attempt the operation stops and the next `sunvox.update` (or `proj:update`) returns `nil, err` naming it. A refused automatic note-off is retried only while the same note still owns its track.
- Timers: due timers run one at a time, so if one throws, the timers that were due after it stay queued for the next update. `sunvox.update` resets its internal in-update flag even when a callback throws, then re-raises the original error unchanged.
- `proj:after(seconds, fn)` → id, `proj:cancelTimer(id)`: timers on the project's update clock (`proj.clock`). Calling `proj:close()` from a timer, ramp `onDone` or other callback is safe: the project's remaining timers, ramps, pulses and note records are dropped and the rest of that update stops.

### Graph builder

Build a synth patch in Lua, with no `.sunvox` file. `addModule` / `connect` / `disconnect` / `removeModule` /
`loadModule` all lock the slot automatically (and are safe to nest inside `withLock` or `buildGraph`). `"Output"`
(any case) always resolves to module 0.

```lua
local proj = assert(sunvox.new())
local ids = proj:buildGraph({
  modules = {
    { name = "Drone", type = "Analog generator", x = -200, y = -100,
      ctls = { Volume = 11000, Waveform = { 2, scaled = "real" } } },
    { name = "MainFilter", type = "Filter", ctls = { Freq = 3500, Resonance = 9000 } },
    -- { name = "Pad", file = "assets/organ.sunsynth", x = 0, y = 80 },  -- or `sunsynth =`
  },
  routes = { { "Drone", "MainFilter" }, { "MainFilter", "Output" } },  -- `connections` is an alias
  ctls = { Drone = { Attack = 4000 } },   -- optional; also a list of { module=, ctl=, value= }
})
-- ids.Drone, ids.MainFilter are module numbers
proj:note("Drone", "C2", 0.55, 0)
```

- `proj:addModule(type, name, x, y, z)` → module id. Type names are case-insensitive official SunVox 2.1.4 names
  (`"Analog generator"`, `"Generator"`, `"FM"`, `"Filter"`, `"Filter Pro"`, `"Echo"`, `"Reverb"`, `"Distortion"`,
  `"Sampler"`, `"Vorbis player"`, `"MetaModule"`, `"MultiCtl"`, ... — the full list is `sunvox.MODULE_TYPES`).
  A bad type raises an error that lists them all.
- `proj:loadModule(pathOrData, x, y, z)` → module id. Path (LÖVE filesystem or OS), raw `.sunsynth` bytes, or a LÖVE `Data`.
- `proj:connect(src, dst)` / `proj:disconnect(src, dst)` — names or ids, including `"Output"` / `0`.
- `proj:removeModule(nameOrId)` — refuses to remove Output (module 0). Cancels that module's ramps, pulses, note records, auto note-offs and pulse holds, so a module created later with the same id is not touched by them. Timers you scheduled yourself with `after()` are left alone.
- `proj:buildGraph(spec)` — creates every module and wires them inside **one** `withLock`, refreshes the name cache
  once, then applies controllers. Duplicate names (including a clash with an existing module), routes to unknown
  modules, bad coordinates and unreadable files fail before anything is created; files are read before the lock.
  If construction fails later (the engine refuses a module, a link or a controller), the modules it created and the
  links it added are removed and the error is raised, so a corrected spec can be retried with the same names.
  The error message counts the modules that were actually removed (`rolled back X of Y module(s)`) and names any
  link or module the cleanup could not remove. Rollback undoes the structure it added, not controller values: a
  controller that an earlier step of the same call changed on an existing module keeps its new value.
- `buildGraph{ scaled = "real", ... }` (D0b) sets the units of controller values that don't give their own `scaled`
  (`"real"`, `"display"`, `0`, `1`, `2`, ... as in `proj:ctl`). A value's own `scaled` still wins. Without it, bare numbers
  stay 0..32768. A bad `scaled` raises an error before anything is created.

### Patterns (D0b)

Thin wrappers over SunVox's pattern calls, for building or exporting `.sunvox` songs from code. Pattern numbers are
0-based slot numbers; a slot holds a pattern when its line count is above 0. Tracks and lines inside a pattern are
0-based. Structural edits (`newPattern`, `clonePattern`, `removePattern`, `setPatternName`, `setPatternXY`,
`setPatternSize`, `mutePattern`) take the slot lock themselves and are safe inside `withLock`. Engine or lock failures
return `nil, err`; bad arguments and empty or missing patterns raise an error.

```lua
local pat = proj:newPattern{ tracks = 4, lines = 32, name = "Bass", y = 0 }   -- or proj:newPattern(4, 32, { name = "Bass" })
proj:setPatternEvent(pat, 0, 0, { note = "C3", vel = 100, module = "Bass" })  -- module: name or 0-based id
proj:setPatternEvent(pat, 0, 4, { note = "off" })
local e = proj:getPatternEvent(pat, 0, 0)   -- { note = 37, vel = 100, module = 2, ctl = 0, ctlVal = 0 }
```

- `proj:newPattern(opts)` / `proj:newPattern(tracks, lines[, opts])` → pattern number. `opts`: `tracks` (default 4),
  `lines` (default 32), `x`, `y`, `name`, `iconSeed`.
- `proj:clonePattern(pat[, x, y])` → new pattern number.
- `proj:removePattern(pat)` → `true`.
- `proj:patternCount()` → number of pattern slots, empty ones included.
- `proj:findPattern(name)` → pattern number, or `nil`.
- `proj:patternInfo(pat)` → `{ id, name, x, y, tracks, lines, muted }`.
- `proj:setPatternName(pat, name)`, `proj:setPatternXY(pat, x, y)` → `true`.
- `proj:setPatternSize(pat, tracks, lines)` → resulting tracks, lines. SunVox only grows patterns; a smaller value leaves that side as it is.
- `proj:mutePattern(pat[, mute])` → previous state (`true` = was muted). `mute` defaults to `true`.
- `proj:setPatternEvent(pat, track, line, ev)` → `true`. `ev = { note, vel, module, ctl, ctlVal }`; a field left out stays
  unchanged. `note`: a name or 1..127, `0` to clear, `128` or `"off"` for a note-off, 129..255 for a note command.
  `vel`: 0..129 (SunVox's pattern velocity, 0 = default). `module`: a name or 0-based id (`0` = Output), or `false` to clear.
  `ctl` (0xCCEE) and `ctlVal` (0xXXYY): 0..65535.
- `proj:getPatternEvent(pat, track, line)` → `{ note, vel, module, ctl, ctlVal }`; `module` is the 0-based id, or `nil` when the cell names no module.

### Scope (D0b)

- `proj:scope(module[, samples[, channel[, buf]]])` → `buf, n`. The waveform a module last produced, as int16 samples.
  `samples` defaults to 256; `channel` is 0 (left, default) or 1 (right). `buf` is an `int16_t` array of at least `samples`;
  without it a shared buffer is used, which the next `scope` call overwrites. `n` is the number of samples written, which
  can be fewer than asked, or 0. An unknown module raises an error.

### Events

```lua
proj:on("name", function(proj, ...) end)     -- free-form; returns the function
proj:off("name" [, fn])
proj:define("name", { <action>, <action>, module = "default module" })   -- declarative
proj:undefine("name")
proj:trigger("name", ...)                    -- runs the on() handlers, then the actions; returns how many ran
proj:eventNames()
```

Action keys (any value may be a `function(proj, ...triggerArgs)` that returns it):

| key | meaning |
|---|---|
| `module` | module name/number (or put `module = ...` on the list as a default) |
| `note` or `freq` (Hz), `vel`, `track`, `duration` | a note (see `proj:note` / `noteFreq`) |
| `off` | note name to release (or `true` = all of that module's) |
| `ctl`, plus `value` or `to`, `scaled` | set a controller now |
| `ramp` (seconds), `curve`, `from` | ...or glide to it |
| `back` (seconds), `hold` | ...and return to the starting value afterwards (a pulse) |
| `play` (`true` = from the beginning, `"continue"`), `stop`, `rewind`, `volume` | transport |
| `fn` | `function(proj, ...)` |
| `delay` | seconds before this action runs |

`define` validates names and keys immediately, so typos fail at load time, not at the first click.

### Pitch and note helpers

`sunvox.noteNumber("C5")` → 61, `noteName(61)` → `"C5"`, `noteToFreq(n)`, `freqToNote(hz)` (fractional), `pitchToFreq(p)`,
`freqToPitch(hz)`, `noteToPitch(n)`, `pitchToNote(p)` (SunVox pitch: 0 = highest, 30720 = C0, 256 per semitone),
`unpackXY(v)` → x, y and `unpackFinetune(v)` → finetune, relativeNote (the packed values `sv_get_module_xy` / `_finetune`
return; moonvox's versions of these returned nothing).

### Inspector

`proj:getModules()` → list of `{index, name, type, generator, effect, mute, solo, bypass, x, y, color, finetune, relnote,
ctlCount, inputs, outputs}`; `proj:getCtls(module)` → list of `ctlInfo` tables; `proj:dump([module])` → text (with a module
name it also lists every controller: index, app number, range, current values); `proj:printModules([module])`.
Press `d` in the demo, or call `print(proj:dump("FILTER"))`.

### Lookahead clock

`sunvox/clock.lua`, loaded with `require("sunvox.clock")`. It queues notes a short window ahead of time and stamps them with `sv_set_event_t`, so they stay on the grid when `love.update` jitters. `sunvox.lua` is unchanged for existing callers. Offline, a running clock (including follow mode) makes `sunvox.render` pull audio in `sunvox.AUDIO_SLICE` (16) sample blocks and drives `out_time` from the samples rendered, not from `sv_get_ticks()` (that counter is wall-clock time). `setAudioTimeSource` holds one function. Every running offline clock shares it: the first to start installs a timeline, later ones join it, and stopping a clock only removes it from that timeline; the last one to stop clears the source, and only if it is still the one the clocks installed (`sunvox.getAudioTimeSource()` returns the current one). Your own render loop should not install a source while offline clocks run. If the timeline is reset under a running clock (`sunvox.deinit`, or another source installed), that clock's next `update` returns `nil, err` and the clock stops; `start()` puts it on a fresh timeline. `sunvox.setAudioSlice(n)` sets the slice length (default 16). SunVox applies a timestamp at the start of the next slice once `out_time` reaches that tick, and the click is first audible one sample later, so the tolerance is one slice plus that sample (17 samples at the default, about 0.4 ms at 44100 Hz). A slice of 64 widens that to about 65 samples and makes fewer callbacks. On this machine, 8 seconds of a one-generator clock took 3.2–3.7 ms at slice 16 (about 0.04% of real time) and 1.3–1.6 ms at slice 64 (about 0.02%), so 16 used about 2.4× the wall time. A heavier project on a slower machine was measured at 3.5% of real time versus 2.3% (about half again as long). The ratio depends on how much work sits inside each callback; the default stays 16. One second of music is `sampleRate` samples and `sv_get_ticks_per_second()` ticks. Real-time stamps use `sv_get_ticks()` read at the same instant as the clock's musical time (pass `opts.ticks` to substitute a counter). Pass `opts.latency` (seconds) to compensate for a known output buffer. The default latency is 0.

```lua
local clock = require("sunvox.clock")
local c = clock.new(proj, { bpm = 120, lookahead = 0.1 }) -- lpb defaults to 24/tpl
c:start()
c:every("beat", { module = "Click", note = "A5", vel = 0.5, track = 0 })
function love.update(dt)
  c:update(dt)          -- dt is required; offline, then render floor(dt * sampleRate) samples
  sunvox.update(dt)     -- ramps and timers; not a substitute for c:update
end
```

`c:at(beat, action)` and `c:quantize(subdivision, action)` take an event table (`module`, `note` or `freq`, `vel`, `track`, `duration`, `ctl`, `value`, `scaled`) or a function. `scaled` matches `proj:ctl` (`0` real, `1` the default 0..32768, `2` the SunVox app's display value). Functions run on the first frame that reaches their time, as `fn(step, time)`. Sends made inside a function action are not stamped: they go out when that frame runs (offline, about one frame early or late against the grid). For stamped notes use table actions; a table action can also carry `fn`, which runs under that action's stamp, inside the lookahead window. Timestamped notes are sent once they fall inside the lookahead window. `c:every` repeats. `c:cancel(handle)` drops the event only if it has not yet been handed to SunVox; a note already stamped still sounds, and its note-off (from `duration`) is kept so it still ends. A note-off releases only the note it was armed for. When a later clock event is about to reuse or release that track, a pending note-off due at or before it is sent first, so the older note still ends on time and the newer one is untouched. A one-shot event with `off=` is a release too: `cancel` keeps it (and returns `false`), and `late = "drop"` never skips it; cancelling an `every` with `off=` stops the repeat. A controller action calls `proj:ctl` when it is dispatched, so any ramp on that controller stops then, up to one lookahead before the stamped value is applied. `c:setBpm(bpm)` retimes future beats from now, without moving what already played; pending note-offs keep their note-on time plus `duration` (seconds). A stall catches up (up to 64 events per update). `c:stop()` releases the notes this clock started and still holds: their pending note-offs are sent at once (without a timestamp), and their tracks are freed. If the engine refuses one, `stop()` returns `nil, err` and the note-off stays queued for a later `stop()` or `update()`. A voice step that was already handed to SunVox may still play, up to one lookahead (0.1 s by default) after `stop()`; that rule is unchanged. `c:cancel(handle)` only cancels a handle that belongs to that clock, so a handle from one clock cannot cancel another clock's event. A table action is shallow-copied when it is scheduled, so editing the table afterwards does not change the event. An action is never replayed once any of its side effects has gone out (its `fn`, a note, a note-off or a controller write): a one-shot event is consumed and a repeating event moves on to its next step, while `c:update` still returns `nil, err` and the events after it still fire. An event whose first step failed, before anything went out, stays queued and is tried again on the next update. A `ctl` action with neither `value=` nor `to=` is rejected when it is scheduled.

**Command order.** Offline, a clock does not hand stamped commands to SunVox when it dispatches them inside the lookahead window. It keeps them in Lua, and each render slice hands the engine only the commands that fall inside that slice, merged across every clock on the project slot and sorted by time (at the same time, note-offs go first). So a future controller write, a note inserted later, or an automatic note-off never waits behind a later command in SunVox's per-slot queue, and notes keep their length. Stopping the last offline clock releases that held timeline only once nothing recorded is still waiting, so notes played directly afterwards are heard.

Real time is different: commands go to SunVox as they are dispatched, with a lookahead kept tight (0.1 s by default). SunVox plays a slot's commands in the order it received them and waits at the first one stamped in the future, so an immediate event (a direct `proj:note`, or a send from a function action) cannot overtake future events already committed on the same slot. If you need unbuffered direct sound effects alongside scheduled music, give them a second project slot. `opts.late = "drop"` skips notes and callbacks whose time already passed before that frame, but never note-offs or `off=` actions (a stale repeating `off=` fires once, late); the default `"keep"` still fires them. `c:now()`, `c:position()` (bar and beat are 1-based, line is 0-based), `c:barProgress()`, `c:beatProgress()`. `beatsToSeconds`, `linesToSeconds`, and `secondsToBeats` are methods and plain functions (`clock.beatsToSeconds(beats, bpm)` needs no project).

D0b additions:

- `c:everyAhead(subdivision, fn)` repeats `fn(step, time, beat)` on every `subdivision`, like `c:every`, but fires it one
  lookahead window early (a step already inside the window, such as beat 0 at start, fires on the next update). Notes `fn`
  queues with `c:at(beat, ...)` for that step are stamped and sent in the same `c:update`. Returns a handle for `c:cancel`.

  ```lua
  c:everyAhead("1/16", function(step, time, beat)
    if step % 4 == 1 then c:at(beat, { module = "Bass", note = "C2", durationBeats = 0.5 }) end
  end)
  ```

- Beat durations: a clock action can use `durationBeats = n` (beats), or a subdivision name in `duration` (`"bar"`, `"beat"`,
  `"line"`, `"1/4"`, `"1/8"`, `"1/16"`). Both are turned into seconds at the tempo when the note is sent, so they follow
  `setBpm` changes made before the note starts. A numeric `duration` is still seconds. Giving both `duration` and
  `durationBeats` raises an error.
- `c:quantize(subdivision)` without an action schedules nothing and returns the next boundary beat at or after now.
- If the clock's project is closed, `c:update(dt)` returns `nil, "clock: project is closed"`. Plain function callbacks still run;
  events that would reach the engine stay queued.

Vendored layout: `lib/sunvox.lua` plus `lib/sunvox/clock.lua` is `require("lib.sunvox.clock")`. The clock requires whichever module name it was loaded under. See `examples/clock_metronome` (`love examples/clock_metronome`, or `--offline`).

### Music: scales, chords, tunings

`sunvox/music.lua`, loaded with `require("sunvox.music")` (vendored: `require("lib.sunvox.music")`). Scales, scale degrees, chords, just intonation and equal divisions of the octave, played through `NOTECMD_SET_PITCH`. Pure Lua except `playNote` and `playChord`. A note here is a SunVox note number that may be fractional (58.5 = a quarter tone above A4); inputs take a name (`"C4"`) or a number 1..127. Degrees count from 1 (the root); `size + 1` is the root one period up, and 0 or less goes below the root.

- Conversions: `music.ratioToCents(ratio)`, `music.centsToRatio(cents)`, `music.ratioToSemitones(ratio)`.
- Tables: `music.SCALES` (major, minor, harmonicMinor, melodicMinor, dorian, phrygian, lydian, mixolydian, locrian, majorPentatonic, minorPentatonic, blues, wholeTone, chromatic) and `music.CHORDS` (maj, min, dim, aug, sus2, sus4, maj7, min7, dom7, dim7, m7b5, add9, power). Add your own entries if you like.
- Scales: `music.newScale(root, kind)` (a `SCALES` name or ascending semitone steps starting at 0, fractional steps allowed), `music.newEdoScale(root, divisions[, periodRatio])` (19, 24, 31...; `periodRatio` 3 = Bohlen-Pierce tritave), `music.newRatioScale(root, ratios[, periodRatio])` (just intonation, e.g. `{1, 9/8, 5/4, 4/3, 3/2, 5/3, 15/8}`). Fields `root`, `steps`, `period`, `size`, and `ratios` for ratio scales.
- Scale methods: `getNote(degree)`, `getFreq(degree)` (ratio scales: exact `rootHz * ratio * periodRatio^k`), `getNotes(fromDegree, count)`, `getChord(degree[, size])` (stacked scale thirds; 3 = triad, 4 = seventh), `snapNote(note)` → note, degree (ties go down), `hasNote(note[, toleranceCents])` (default 1 cent). A degree whose note falls outside 1..127 raises an error.
- Chords: `music.getChord(root, quality[, inversion])` → notes, lowest first.
- Playing: `music.playNote(proj, module, note[, vel[, track[, duration]]])` → track | `nil, err[, track]`; `music.playChord(proj, module, notes[, vel[, duration]])` → tracks | `nil, err`. If the engine refuses a chord note, the notes already started are released. A chord can have at most as many notes as the auto track pool (8..31 by default, at most 24).
- Reference pitch: by default frequencies follow SunVox's own grid, where A4 is about 439.5 Hz. `music.setReference(440)` makes A4 exactly 440 Hz for `music.noteToFreq`, `getFreq` and both play functions; `music.setReference(nil)` returns to the grid; `music.getReference()` reads it. This is the module's only state. Under a reference, every played note (integer ones too) goes through `proj:noteFreq`, so whole and fractional notes agree. `sunvox.lua` and the clock are not changed by it.

With the clock, stamped chords and microtonal notes are one clock action per note:

```lua
local scale = music.newScale("C4", "major")
for _, n in ipairs(scale:getChord(1)) do clock:at(4, { module = "Pad", freq = music.noteToFreq(n), duration = 1 }) end
for d = 1, 8 do clock:at(d - 1, { module = "Pluck", freq = scale:getFreq(d), duration = 0.3 }) end   -- just or EDO degrees
```

Microtonal playback needs a module that obeys `SET_PITCH` (the Generator does); a module that ignores it plays the nearest semitone. Try `love examples/music_scales` (the Scale bench).

### Rhythm: Euclidean patterns, steps, swing, chance

`sunvox/rhythm.lua`, loaded with `require("sunvox.rhythm")` (vendored: `require("lib.sunvox.rhythm")`). It takes a clock from `sunvox.clock` and plays patterns on it. Pure Lua; no globals and no module state.

- `rhythm.euclid(pulses, steps[, rotate])` → array of booleans: `pulses` onsets spread as evenly as possible over `steps` (Bjorklund), the first on step 1. `rotate` moves the pattern left (earlier) when positive, right when negative. `rhythm.euclid(3, 8)` is `x..x..x.`, `rhythm.euclid(5, 8)` is `x.xx.xx.`.
- `rhythm.steps(list)` → normalised copy of a step list. An item is a rest (`false`, `0`, `"."`), a hit (`true`, `1`, `"x"`), or a table `{ hit, vel, chance, note, freq, duration, accent }` (`chance` defaults to 1).
- `rhythm.parseSteps(text)` → steps from text: `"x"` hit, `"X"` accent, `"."`, `"-"` or `" "` rest.
- `rhythm.newVoice(clock, spec)` → voice. `spec.pattern` is a boolean array, a steps array or a parseSteps string; it is copied, so later edits by the caller do not change the voice. `spec.module` is required for voices with hits. `spec.step` is the step length as a clock subdivision (default `"1/8"`). `spec.note` or `spec.freq` is the default pitch: a name, a number, or `function(stepIndex, loopCount)` (`stepIndex` is the 1-based pattern position, `loopCount` starts at 0), called when the step is scheduled. A step's own `note` or `freq` wins. `spec.vel` (default: the module's default velocity), `spec.accentVel` (default 1), `spec.duration` in seconds (default 90% of the step at the tempo when the step is scheduled), `spec.swing` 0..1, `spec.rotate` (integer steps), `spec.rng`, `spec.offset` (beats before the first step, relative to the next boundary), `spec.onStep(voice, stepIndex, beat, played)`, `spec.onError(voice, err)`. Unknown keys raise an error listing the valid ones.
- Voice methods: `voice:start([subdivision])` starts on the next boundary of `subdivision` (default the step length) and returns the pending handle; starting a running voice does nothing. `voice:stop()` stops scheduling; notes already sounding end at their own note-off. `voice:isPlaying()`. `voice:setSteps(pattern)`, `voice:setSwing(swing)` and `voice:setChance(chance)` take effect from the next step not yet scheduled (a voice schedules one step ahead). `setChance` multiplies every step's chance by a global 0..1 factor. `voice:getError()` returns the last error reported by the voice.

Scheduling: each step is one clock table action (`{ module, note|freq, vel, duration, fn }` for a hit, `{ fn }` for a rest or skipped step), queued one step ahead. The clock hands it over inside its lookahead window and stamps the note; the action's `fn` queues the next step. A voice uses only public clock API plus `clock:getBeat()`. A clock created with `late = "drop"` is refused by `rhythm.newVoice`, because a skipped step would end the chain. `stop()` cannot pull back a step already handed over inside the lookahead window (at most 0.1 s by default, which can be more than one step when steps are shorter than the lookahead); those steps still play and ends at its own note-off.

Timing: step k (0-based since start) falls at `startBeat + k * stepBeats`, and odd steps are delayed by `swing * stepBeats / 3` beats. Swing 0 is straight, 1 is triplet feel, about 0.66 is a classic shuffle. Swing moves the note-on only. Each note is stamped by the clock at its step and gets a clock note-off after its duration, like a clock action with `duration`.

Chance: when a step is scheduled, if `chance * globalChance < 1` the voice draws `rng()` once and plays the step if the draw is below that value. Chance 1 never draws; chance 0 never plays. The decision is made once per step, so a stall never re-rolls. `rng` is injectable and defaults to `math.random`; for replayable chance pass `stream:toFunction()` from `sunvox.rng`.

An engine refusal of a voice note is reported like every clock action, as `nil, err` from `clock:update`; the voice keeps going. `onError`, or `getError()`, receives pitch-function, rng and `onStep` failures.

```lua
local rhythm = require("sunvox.rhythm")
local v = rhythm.newVoice(clock, { module = "Pluck", pattern = rhythm.euclid(5, 8), step = "1/16", note = "C4", swing = 0.5 })
v:start("bar")
```

Try `love examples/rhythm_garden` (the Rhythm bench).

### Seeded streams

`sunvox/rng.lua`, loaded with `require("sunvox.rng")` (vendored: `require("lib.sunvox.rng")`). SplitMix64 streams ported from Fail Better. The same seed gives the same sequence on every platform. Nothing here calls `math.random`.

- `rng.newStream(seed)` → stream. `seed` is an integer 0..4294967295 or a seed string like `"A3F0-9C21"` (hex digits, separators ignored).
- `stream:child(name)` → stream. A child depends only on its parent's original seed and the name, never on draws made so far.
- `stream:float()` → [0,1); `stream:range(a, b)` → [a,b); `stream:int(a[, b])` → integer a..b (`int(n)` = 1..n); `stream:chance(p)` → boolean (always draws once, even for p 0 or 1).
- `stream:pick(list)`, `stream:shuffle(list)` (in place), `stream:weighted(list[, key])` (numeric field `key`, default `"weight"`, missing = 1; all zero → nil).
- `stream:reset()` starts again from the seed. `stream:getState()` / `stream:setState(state)` save and resume the 64-bit state as 16 hex digits. `stream:getSeed()`; a child also has `stream.name`. `stream:toFunction()` → `function() return stream:float() end`, for rhythm `spec.rng`.
- `rng.formatSeed(n)` → `"A3F0-9C21"`; `rng.parseSeed(s)` → integer or `nil, err`; `rng.freshSeed()` → a new seed from the clock, only for picking a seed.
- Walks: `rng.newWalk(stream, opts)` with `opts.min`/`opts.max` (required), `opts.start` (default 1), `opts.moves` (weights by integer step, default `{ [-2]=1, [-1]=3, [0]=1, [1]=3, [2]=1 }`), `opts.edge` `"reflect"` (default), `"clamp"` or `"wrap"`. `walk:next()` moves and returns the new value, `walk:get()`, `walk:reset()` (start value, and the stream back to its start; a stream shared with something else is rewound for it too, so give each walk its own child stream), `walk:makeNoteFunction(scale)` → `function(stepIndex, loopCount)` returning `scale:getNote(walk:next())`, for rhythm `spec.note`. `rng.pickDegree(stream, scale[, from, to])`.

Rule for replay: give each voice and each walk its own child stream, so adding a voice does not shift the others.

```lua
local rng = require("sunvox.rng")
local root = rng.newStream("A3F0-9C21")
local walk = rng.newWalk(root:child("walk"), { min = 1, max = 8 })
local v = rhythm.newVoice(clock, { module = "Pluck", pattern = rhythm.euclid(5, 16), step = "1/16",
  note = walk:makeNoteFunction(music.newScale("C4", "minorPentatonic")), rng = root:child("chance"):toFunction() })
v:setChance(0.8)
-- replay: reset the streams and the walk, then start the voice again on the next bar
```

Try `love examples/seed_garden` (the Seed bench).

### Units: human units for controllers

`sunvox/units.lua`, loaded with `require("sunvox.units")`. Controller values in percent, Hz, dB or semitones instead of raw numbers.

```lua
local units = require("sunvox.units")
units.setCtl(proj, "Filter", "Freq", 500, "hz")        -- true | nil, err
units.setCtl(proj, "Amp", "Volume", -6, "db")
units.getCtl(proj, "Amp", "Volume", "db")              -- reads the last written value when lovevox wrote it
units.rampCtl(proj, "Amp", "Volume", -12, 1, "db", "db") -- curve "db": moves evenly in dB
units.toReal(proj, m, c, value, unit); units.fromReal(proj, m, c, real, unit)
units.getUnits(proj, m, c)                             -- e.g. { "pct", "real", "display", "db" }
units.define("MyModule", "Gain", { db = 256 })         -- add a mapping: { hz = true } | { db = unityReal } | { semitones = perSemitone }
```

Units: `pct` (0..100 across the controller's whole real range; 50 is the centre of a bipolar controller such as Panning), `real`, `display`, and `hz`, `db`, `semitones` only where the table below knows the controller. Values are converted to a real integer (rounded to the nearest step) and written with `scaled = 0`. A value outside the controller's range raises an error naming the range in that unit; nothing is clamped silently. Enum controllers accept only `real` and `display`. Reads come back rounded to the real step.

The verified table (checked against lib 2.1.4d):

| Unit | Controllers |
|---|---|
| hz (real = Hz) | Filter `Freq`, Filter Pro `Freq`, Analog generator `F.freq`, Echo `F.freq`, Distortion `Freq` |
| db (0 dB = real) | Amplifier `Volume` (256), Filter Pro `Volume` (32768), EQ `Low`/`Middle`/`High` (256), Delay `Dry`/`Wet` (256), Echo `Dry` (256), Reverb `Dry` (256) |
| semitones | Pitch shifter `Pitch` (10 display units per semitone, range -60..60) |

The Pitch shifter is granular, so its tuning is approximate. Measured offline (sine, lib 2.1.4d): +5 st is 3 cents flat and +12 st is 6 cents sharp, but downward shifts run flat: -5 st is about 21 cents flat and -12 st about 44 cents flat. The scale (10 per semitone) is right; the error is the engine. For exact pitch, play the note at the pitch you want.

Not in the table: Filter `Volume` is not unity at 0 dB by the sound check (about -0.3 dB, and it depends on the filter), Echo and Reverb `Wet` are not unity gains, and LFO `Transpose` is an enum controller (enums take only real/display). `units.define` adds any of these if you want them.

dB: `real = unity * 10^(dB/20)`. Reading 0 gives `-inf`; writing `-inf` or a dB value below the smallest step gives real 0. `units.rampCtl` with curve `"db"` ramps linearly in dB (even loudness change); any other curve ramps linearly in real gain. If the start or the target is silence, the dB curve falls back to linear gain.

Two additive `Project` methods support this: `proj:getLastWritten(module, ctl)` returns `v, scaled` of the last write that landed, or `nil`; `proj:getModuleType(module)` returns the type string.

### Snapshots: capture and restore controllers

`sunvox/snapshot.lua`, loaded with `require("sunvox.snapshot")`.

```lua
local snapshot = require("sunvox.snapshot")
local s = snapshot.capture(proj)                       -- every module except Output; or capture(proj, { "Amp", "Filter" })
snapshot.restore(proj, s)                              -- true, skipped | nil, err
snapshot.restore(proj, s, { seconds = 2, curve = "smooth", modules = { "Amp" } })
local mid = snapshot.blend(a, b, 0.5)
love.filesystem.write("slot1.txt", snapshot.toString(s))
local back = snapshot.fromString(love.filesystem.read("slot1.txt"))
```

A snapshot is plain data: `{ version = 1, modules = { [moduleName] = { { index, name, type, v, scaled, min, max, offset }, ... } } }`. Each controller stores the last value lovevox wrote, exactly and in the scaled mode it was written in; a controller lovevox never wrote stores its real readback. Controllers are matched by index and name, so modules with duplicate controller names (Echo has two `Right channel offset`) restore correctly. If the project has two modules with the same name, `capture` returns `nil, err`.

`restore` writes normal controllers with `proj:ctl`, or ramps them with `proj:ctlRamp` when `opts.seconds` is above 0; enum controllers switch at the start. A missing module, or a controller whose index or name no longer matches, is listed in `skipped` (`"Module"` or `"Module/Ctl"`) and is not an error. If the engine refuses writes, restore keeps going and returns `nil, err` listing every refused controller.

`blend(a, b, t)` interpolates normal controllers in real units (using each stored min/max/offset, so mixed scaled modes blend correctly) and stores the result as real; enums take `a` below 0.5 and `b` from 0.5; controllers present in only one snapshot are kept.

Text format, for `love.filesystem.write`: a header line `lovevox-snapshot 1`, then one line per controller: module, index, name, type, v, scaled, min, max, offset, separated by tabs. `%`, tabs, newlines and other control characters in names are escaped as `%XX`. The round trip is lossless. `fromString` returns `nil, err` for text that is not a snapshot. Snapshots do not store rng stream state. `fromString` reads numbers with `tonumber` only (it never runs the text), accepts CRLF line ends and blank lines, and returns `nil, err` for a wrong header, a wrong field count, a non-finite number, a `scaled` other than 0, 1 or 2, or a negative or fractional index.

Example: `love examples/dial_bench` (Dial bench).

### LÖVE output (D0)

`sunvox/output.lua`, loaded with `require("sunvox.output")`. Optional: it renders SunVox offline and streams the audio into a LÖVE `QueueableSource`, so the sound goes through LÖVE's audio system (LÖVE volume, effects, recording taps). SunVox's own audio device stays the default. It needs `t.modules.audio = true` and `t.modules.sound = true` in `conf.lua`.

```lua
local output = require("sunvox.output")
local out = assert(output.new{ sampleRate = 48000, block = 480, buffers = 7 })   -- starts an offline engine if none runs

out:onBlock(function(dt, blockIndex)   -- before each 10 ms block: advance clocks in step with the rendered audio
  clock:update(dt)
  sunvox.update(dt)
end)
out:tap(function(samples, frames, soundData) end)   -- each finished block, int16 stereo, after gain and limiter

function love.update(dt) out:update() end          -- fills every free queue slot, starts playback, counts underruns
function love.quit() out:close(); sunvox.deinit() end
```

`output.new(opts)` returns `nil, err` if SunVox is running in real time, if `love.audio` or `love.sound` is off, or if the source cannot be created. If an offline engine is already running, its sample rate is used, and a different `opts.sampleRate` is an error. Options: `block` (frames per block, 480), `buffers` (queue slots, 7, at least 2), `gain` (1), `limiter` (false), `onBlock`, `tap`. Every block is converted to 16-bit stereo, because LÖVE cannot queue 32-bit stereo sources; float and `AUDIO_INT16` offline renders both work. Samples are multiplied by `gain`, optionally soft-clipped by the limiter (knee at 0.77), and always clamped to [-1, 1], so loud, infinite or NaN samples never wrap. `setGain`/`getGain` and `setLimiter`/`getLimiter` change them live.

Queries: `getRenderTime()` (seconds rendered), `getPlaybackTime()` (estimated time heard now), `getLatency()` (seconds queued), `getQueueDepth()`, `getFreeBuffers()`, `getUnderruns()`, `getSource()`. `pause()` and `resume()` hold and continue playback; starting, pausing and resuming never count as underruns. `close()` stops and releases the source, is safe to call twice, and does not call `sunvox.deinit()`. The clock stays separate: drive it from `onBlock`.

Example: `love examples/love_output` (LÖVE output).

### Macros (D1)

`sunvox/macros.lua`, loaded with `require("sunvox.macros")`. World dials: named macros (0..1 by default, or any `min`..`max`) that drive many targets at once: SunVox controllers, LÖVE shader uniforms, Lua callbacks, and other macros.

```lua
local macros = require("sunvox.macros")
local m = macros.new{ clock = clock }          -- clock is optional, for tempo-synced LFOs; rng = stream is optional too

m:add("tension", { smooth = 0.15 })            -- min 0, max 1, value min, smooth 0 (seconds)
m:map("tension", { proj = proj, module = "Filter", ctl = "Freq", unit = "hz", from = 250, to = 7000, curve = "exp" })
m:map("tension", { shader = shader, uniform = "tension" })
m:map("tension", function(v, name) print(name, v) end)

m:set("tension", 0.8)                         -- target; glides when smooth > 0 (set(name, v, 0) snaps)
m:set("tension", 0.2, 1.5, "smooth")          -- ramp over 1.5 s

local wobble = m:lfo("wobble", { target = "drift", sync = "bar", depth = 0.12 })
local swell = m:env("swell", { target = "tension", attack = 0.4, decay = 1.6 })
swell:trigger()

function love.update(dt)
  clock:update(dt); sunvox.update(dt)
  m:update(dt)                                -- after sunvox.update
end
```

Dials: `set(name, v)` sets the target and snaps when `smooth` is 0, otherwise the base glides toward it (exponential, time constant `smooth` seconds). `set(name, v, 0)` snaps now. `set(name, v, seconds, curve)` ramps from the current base. Values are clamped to `min`..`max`. `get(name)` is the effective value (base plus modulators aimed at the macro, clamped), `getBase(name)` the base before modulators, `getTarget(name)` the target, `getNames()` the names in add order.

Targets: `map(name, target)` returns a handle with `remove()`, `getValue()` and `refresh()`. Mapping fields: `from` (0), `to` (1), `curve` (a `sunvox.curves` name, a function, or `"exp"` for a geometric sweep, which needs `from` > 0 and `to` > 0), and `range = { low, high }` (the part of the source's 0..1 position that drives the target; outside it the value is clamped). The source position is mapped through the curve, then to `from`..`to`.

- SunVox controller: `{ proj, module, ctl, unit, via }`. `unit` defaults to `"pct"` (0..100 across the controller's range); also `real`, `display`, `hz`, `db`, `semitones` where `sunvox.units` supports them. Give `from` and `to` in that unit. The output is clamped to the controller's range before writing, so modulation never raises an out-of-range error. Writes go through `proj:setBase` by default, so a `ctlPulse` in flight keeps its swell and returns to the latest macro value; `via = "ctl"` writes with `proj:ctl` instead (and cancels ramps and pulses on that controller). A macro overrides snapshot morphs and ramps on controllers it owns.
- Shader uniform: `{ shader, uniform }`, written with `shader:send(uniform, value)`.
- Callback: a function `fn(value, name)`, or `{ fn = fn }`.
- Macro chain: `{ macro = otherName }`. It drives the other macro's target from this macro's target value. A chain that would make a cycle is an error.

A target is written only when its output changed since its last write.

Modulators: `lfo(name, opts)` and `env(name, opts)`. `target` is a macro name, or a direct target table or function (controller, shader, callback), mapped as above.

- LFO output is `offset + wave * depth`. Waves: `sine`, `triangle`, `saw`, `square`, `random` (sample-and-hold, one new value per cycle, from `opts.rng`, the `rng` of `macros.new`, or `math.random`). `rate` is in Hz (1), or `sync` gives one cycle per subdivision (`"bar"`, `"beat"`, `"line"`, `"1/4"`, `"1/8"`, `"1/16"` or beats) from the clock's beat. `bipolar` (true) gives a wave of -1..1, false gives 0..1. `phase` is in cycles. On a macro, `mode = "add"` (default) adds the output to the base; `"mul"` scales the base by 1 + output. For a direct target, the position is `(out + 1) / 2` when bipolar and `out` when unipolar. Handle: `getValue`, `setRate`, `setSync`, `setDepth`, `setEnabled`, `isEnabled`, `reset`, `remove`.
- Envelope: `attack` (0.01 s), `decay` (0), `sustain` (1 when decay is 0, else 0), `release` (0.2 s), `curve`, `depth` (1), `mode`. AR: leave out decay and sustain. AD: leave out sustain and give decay; it falls to 0 and ends by itself. ADSR: give sustain. Output is `level * depth`, used directly as the position for a direct target. Handle: `trigger`, `release`, `getValue`, `isActive`, `getStage`, `setEnabled`, `reset`, `remove`.

`update(dt)` returns `true`, or `nil, err` if a SunVox write (for example a closed project) or `shader:send` failed. `getValues()` returns `{ [name] = target }` for scenes and saves; `setValues(t [, seconds [, curve]])` restores them like `set`. An unknown name in `t` is an error and nothing changes; macros missing from `t` keep their values.

Example: `love examples/macro_bench` (Macro bench).

### Cues and elements (D2)

`sunvox/cues.lua`, loaded with `require("sunvox.cues")`. Named verbs the game calls (`cues:fire("door_open")`), built from reusable sound elements. Elements add jitter, chance, cooldown, a per-element voice limit with stealing, and variants. Cues are lists of steps: play elements, fire other cues, move macros or controllers, `emit` events for visuals and game logic, and stop other cues. Starts and stops can be immediate or quantized to a bar or beat.

```lua
local cues = require("sunvox.cues")
local c = cues.new{ proj = proj, clock = clock, macros = macros, seed = 1234 }   -- clock, macros, rng optional

c:loadData{                                   -- pure tables, as a D4 data pack will hold them
  elements = {
    footstep = { module = "Step", note = "C3", vel = 0.7, duration = 0.09,
                 jitter = { pitch = 2, vel = 0.15, pan = 0.3 }, cooldown = 0.09, voices = 3,
                 pick = "weighted", variants = { { note = "C3", weight = 3 }, { note = "G2" } } },
  },
  cues = {
    step    = { { element = "footstep" } },
    thunder = { { element = "crack" }, { emit = "flash" }, { element = "rumble", at = 0.25 } },
    night   = { steps = { { stop = "day", fade = 0.5 }, { macro = "mood", to = 1, seconds = 1.5 } }, quant = "bar" },
  },
}

c:on("flash", function(data, params, cueName) flash = 1 end)
local h, why = c:fire("thunder")              -- nil, "chance" or nil, "cooldown" when the cue's own limits skip it
c:fire("night")                               -- waits for the next bar (immediate without a running clock)
c:stop("night", { quant = "bar" })

function love.update(dt)
  clock:update(dt); sunvox.update(dt); macros:update(dt)
  c:update(dt)                                -- last
end
```

`cues.new(opts)`: `proj` is the default project. `clock` enables quantized starts and stops and `atBeats` delays. `macros` enables macro steps. `rng` is a `sunvox.rng` stream; cues draws from a child stream `"cues"` of it, so your stream is not advanced. Without `rng`, an internal stream from `seed` (a fixed default seed) is used, so the same seed gives the same jitter and picks.

Elements (`defineElement(name, def)`):

- Sound: `module`, and one of `note`, `freq` (Hz), or `degree` with `scale` (a `sunvox.music` scale). Also `vel` (0..1), `duration` (seconds, or a subdivision name such as `"1/8"`), or `durationBeats`, and `proj`.
- `jitter = { pitch = semitones, vel = , pan = }`: each play moves the pitch by up to ± that many semitones, the velocity by up to ± `vel`, and the pan by up to ± `pan` of half the pan range around the module's pan when cues first used it. Pan goes to `panCtl` (default `"Panning"`, then `"Pan"`); a module with neither is left alone.
- `chance` (1), `cooldown` (0 seconds).
- `voices`: how many notes of this element may sound at once. At the limit, `steal = "oldest"` (default) releases the oldest voice this element started and plays the new one; `steal = "none"` skips the new one. A voice is released only while its own note is still on its track, so a track taken by another note is never touched. Limits are per element only.
- `variants`: a list of sound overrides, chosen by `pick`: `"random"` (default), `"roundRobin"`, or `"weighted"` (each variant may have `weight`, default 1).
- Every voice gets a note-off: its duration, or 30 seconds (64 beats on a clock) when it has none.

Cues (`defineCue(name, def)`): `def` is an array of steps, or `{ steps = {...}, quant =, cooldown =, chance = }`. A step may have `at` (seconds after the cue starts) or `atBeats` (beats; defining it without a clock is an error). Step types:

| step | does |
|---|---|
| `{ element = name, ... }` | plays an element; `proj`, `module`, `note`, `freq`, `degree`, `vel`, `duration`, `durationBeats` override it |
| `{ cue = name, params = {...} }` | fires another cue; nesting deeper than 8 is stopped and reported by `update` |
| `{ macro = name, to = v, seconds =, curve = }` | sets or ramps a macro |
| `{ module =, ctl =, value = }` | sets a controller; with `ramp` it ramps to `to`, and with `back` it pulses (same keys as `proj:define`: `hold`, `curve`, `scaled`, `from`) |
| `{ emit = event, data = }` | calls the `c:on(event, fn)` handlers as `fn(data, params, cueName)` |
| `{ stop = name }` or `{ stop = true, quant =, fade = }` | stops a named cue, or this cue |
| `{ fn = function(c, params, cueName) end }` | anything else (not pack data) |

Timing: without a clock, delays run on `c:update(dt)` and notes play at frame time. With a running clock, every cue is anchored on a beat, and element notes are scheduled with `clock:at` as clock events, so they are stamped and land on the sample, including notes on a bar boundary. Other steps run from clock callbacks at frame time, once their beat has passed. `at` with a clock is converted to beats at the current tempo.

Quantized transitions: `quant` (`"bar"`, `"beat"`, `"line"`, `"1/4"`, `"1/8"`, `"1/16"`, or beats) on the cue, in `fire(name, { quant = })`, or in `stop` options waits for the next boundary. `quant = false` in params forces an immediate start. Without a clock, or with a stopped clock, `quant` falls back to immediate. A cue fired again before its boundary simply waits too; stop it by handle if you want only one.

`fire(name [, params])` returns a handle, or `nil, reason` when the cue's own `chance` or `cooldown` skipped it (`reason` is `"chance"` or `"cooldown"`). A handle is also returned for a cue waiting for its boundary. `params` may carry `quant` and `note`, `freq`, `degree`, `vel`, `module`, `duration`, `durationBeats`, `proj` overrides for the elements the cue plays. Handle: `h:stop([opts])`, `h:isActive()`, `h:isWaiting()` (still waiting for its boundary), `h:hasStarted()` (false until its boundary arrives), `h:getName()`.

`stop(nameOrHandle [, opts])` and `stopAll([opts])` return how many instances they stopped or scheduled to stop. They cancel steps that have not run, including notes already scheduled on the clock for a coming boundary, and release the notes the cue started (and the cues it fired). Note-offs already pending for notes that sounded are kept. `opts.quant` stops on the next boundary. `opts.fade` (seconds) fades the cue's sounding notes out on their module's `Volume`, releases them, and restores the `Volume`.

`on(event, fn)` returns an unsubscribe function; `off(event [, fn])` removes handlers. Two built-in events report element results: `"steal"` (`data = { element, track }`) and `"skip"` (`data = { element, reason }`, reason `"chance"`, `"cooldown"`, `"voices"` or `"weights"`). With `buses` attached (D3), elements with `bus` also report `"budget"` skips and steals; see Buses and ducking.

`isActive(nameOrHandle)`, `isWaiting(nameOrHandle)`, `getActive()` (names of active cues, in fire order), and `getVoices(element)` report state. `update(dt)` returns `true`, or `nil, err` for the first engine or handler error since the last update. Definitions are validated when loaded, so unknown keys, modules and controllers fail early.

Example: `love examples/cue_bench` (Cue bench).

### Buses and ducking (D3)

`sunvox/buses.lua`, loaded with `require("sunvox.buses")`. Named mix buses (`music`, `ambience`, `sfx`, `radio`, `ui`, or your own) with gain in dB, mute, solo and fades; ducking (logical, level-following, or a SunVox Compressor side-chain); band carving; priorities and voice budgets; and live state for meters.

```lua
local buses = require("sunvox.buses")
local b = buses.new{ proj = proj }             -- level = "rms" (default) or "peak"
b:loadData{                                   -- plain tables, as a D4 data pack will hold them
  buses = {
    music = { module = "MusicBus" },          -- bind a module the project already has
    sfx   = { build = "Amplifier", from = { "Shots", "Steps" }, budget = 4 },   -- or insert one
    radio = { module = "RadioBus" },
  },
  ducks = {
    { source = "radio", targets = { "music", "sfx", { bus = "music", module = "MusicEQ", ctl = "Middle" } },
      amount = -9, attack = 0.05, hold = 0.2, release = 0.4 },
  },
}
```

Buses (`defineBus(name, def)`): `module` binds an existing module; `build` (`"Amplifier"`, `"EQ"`, `"Filter Pro"`, `"Compressor"`) creates one, connects it to `to` (default `Output`), and moves each `from` source from `to` to the new module. Other fields: `gain` (dB, 0), `mute`, `solo`, `priority` (0), `budget` (voices), `ctl` (gain controller, default `Volume`). buses is the only writer of a bus's gain controller: each `update` writes one value combining the gain, mute/solo and the deepest duck, through `setBase`. A macro that should move a bus gain can use a callback target that calls `setGain`.

- `setGain(name, db [, seconds [, curve]])` fades in dB; `getGain(name)`.
- `mute(name, on [, seconds])`, `solo(name, on)`, `isMuted`, `isSolo`. While any bus is soloed, every bus that is not soloed is silent.
- Logical ducking: `defineDuck{ source, targets, amount, attack, hold, release }`. `duck(source [, target] [, opts])` returns a handle held until `h:release()`, or a pulse with `opts.duration`. Activity also engages it: while the source bus has active voices (`begin`, or cues elements with `bus`). After the duck disengages it stays down for `hold`, then returns over `release`.
- Level ducking: `mode = "level"` follows the source bus module's `proj:scope` level (RMS or peak). Above `threshold` (dBFS, -24) the duck grows to `depth`/`amount` over `knee` dB (12).
- Side-chain ducking: `mode = "sidechain"` uses a SunVox Compressor, `compressor = name` or one inserted after the first target bus. The source bus module is connected into it and `Side-chain input` is set to the source's input slot + 1. Slots follow connection order, but a disconnect leaves a hole, so buses reads the raw slots. Options: `threshold` (0..512, 128), `slope` (0..200, 150), `attack`, `release`, `peakMode`. `setDuckEnabled(duck, on)` turns any duck off or on; for a side-chain duck, off disconnects the source and raises the threshold so the target passes unchanged. `setSidechain(duck, opts)` changes its settings.
- Band carving: a target `{ bus =, module =, ctl =, amount = }` ducks a band controller, such as `Middle` of an EQ, relative to its value when the duck was defined.
- Several ducks on one target: the deepest (most negative dB) wins; they are not summed.
- Budgets and priorities: `request(bus [, priority])` returns `ok, victim` without changing anything. When the budget is full, the victim is the oldest voice of the lowest priority, if that priority is not above the new voice's; otherwise `false`. `admit(bus, voice [, priority])`, `release(bus, voice)`, `begin(bus [, priority [, info]])` (checks, steals the victim, admits) and `finish(voice)` / `v:finish()`. `v:setRelease(fn)` is called when that voice is stolen. buses never stops a sound itself.
- Telemetry: `getLevel(bus)` (linear 0..1 and dBFS), `getDuck(bus)` (dB, <= 0), `getState()` (per bus: `gain`, `effectiveDb`, `mute`, `solo`, `silenced`, `level`, `levelDb`, `duckDb`, `carve`, `voices`, `budget`, `priority`), `getDucks()`.
- `update(dt)`: call once per frame after `sunvox.update(dt)` and `cues:update(dt)`.

Cues hook: `cues.new{ buses = b }` plus `bus = "sfx"` (and optional `priority`) on an element makes the element ask the bus budget before it plays. A refused voice is skipped (`"skip"`, reason `"budget"`); a victim is released with a stale-safe note-off (`"steal"`, reason `"budget"`). The voice counts on the bus until it ends. `fire` params `bus` and `priority` override the element. Without `buses`, the `bus` field is ignored.

Example: `love examples/bus_bench` (Bus bench).

### Data packs (D4)

`sunvox/pack.lua`, loaded with `require("sunvox.pack")`. Sound design as a data file: buses, ducks, macros, LFOs, envelopes, elements, cues and snapshots in one table, loaded from Lua or JSON, checked by a validator, and reloaded live when the file is saved.

```lua
local pack = require("sunvox.pack")
local p, issues = pack.load("sound/pack.lua", { proj = proj, clock = clock })   -- or pack.fromTable / pack.fromJson
if not p then print(pack.formatIssues(issues)); return end
p:watch(0.5)                                   -- poll the file; p:update(dt) each frame
p:onReload(function(p, warnings) print("reloaded", pack.formatIssues(warnings)) end)
p:onError(function(issues) print(pack.formatIssues(issues)) end)   -- the previous pack keeps running
p.cues:fire("footstep")
```

A pack is a table with `version = 1` and any of: `meta = { name, author, description }`; `project = "file.sunvox"` or `graph = { modules, routes, ctls, scaled }` (not both; the graph is built on the first apply when `proj` is given); `buses`, `ducks` (as `buses:loadData`); `macros = { [name] = { min, max, value, smooth, targets } }`, `lfos`, `envelopes` (as `macros`); `elements`, `cues` (as `cues:loadData`); `snapshots = { [name] = snapshot table or snapshot text }`. A macro target names its controller without a project (`{ module = "Bell", ctl = "C.Volume", from =, to = }`); the pack fills the project in. An element scale is data: `scale = { root = "C5", kind = "minor" }`.

- **Safety & trust boundary.** Editable Lua packs are a **local authoring format**: they run in an empty environment (no `os`, `io`, `require` or other globals), compiled bytecode is refused, and the result is validated as plain data (no functions, userdata, metatables, cycles or nesting deeper than 32), but Lua execution itself has no instruction-count or allocation budget. For files received from untrusted sources, use **JSON** (`.json` / `pack.fromJson`) rather than Lua. Keep `trusted = true` only for packs you wrote yourself (it runs ordinary Lua and allows functions, `fn` cue steps, shader targets, and scale objects), and keep pack loading/reloading outside the audio render block.
- **Hooks.** In a pure-data pack, a cue step `fn = "name"`, or a target `{ fn = "name" }` or `{ shader = "name", uniform = }`, names a hook. Attach it with `opts.hooks = { name = fn }` or `p:attach(name, fn)` before applying. A missing hook is a warning, and that step or target is skipped.
- **JSON.** `pack.decodeJson(str)` is a built-in pure-Lua decoder (objects, arrays, strings with escapes and `\uXXXX`, numbers, booleans, `null`). Errors name the line and column. `opts.json` can supply another decoder, as a function or `{ decode = fn }`. `.json` files are detected by extension, or set `opts.format`.
- **Validator.** `pack.validate(data [, opts])` returns `ok, issues` and never throws or changes the data. `ok` is false only when an issue is an `"error"`; warnings alone keep it true. Each issue is `{ path = "cues.thunder.steps[2].element", message =, severity = "error" | "warn" }`. It rejects unknown keys and lists the valid ones, checks types and ranges, and checks references: element `bus`, cue step `element`, `cue`, `stop` and `macro`, duck `source` and targets, macro chains, LFO and envelope targets. With `opts.proj` it also checks module and controller names against the project.
- **Loading.** `pack.load(path)`, `pack.fromTable(tbl)` and `pack.fromJson(str)` return `p, issues`, or `nil, issues` when parsing or validation finds an error. If the opts name a `proj` or existing `macros`, `buses` or `cues`, the pack is applied at once; otherwise call `p:apply(ctx)`. `p.macros`, `p.buses` and `p.cues` are the objects it filled. Accessors: `p:getData()`, `p:getMeta()`, `p:getSnapshots()`, `p:getIssues()`, `p:getPath()`.
- **Hot reload.** `p:watch([interval])`, `p:unwatch()`, `p:update(dt)`, `p:reload()`, `p:onReload(fn)`, `p:onError(fn)`. A change is seen through the file's modification time, size and a checksum (times are whole seconds), and is read only once it has stayed the same for one more poll. The new file is parsed and validated before anything live changes. A broken file leaves the running pack alone, calls `onError(issues)` and returns `false, issues`. A valid file replaces definitions: elements and cues (removed ones are dropped; running cues keep their old definition), bus gain, mute, solo, budget and priority, ducks, and macros, LFOs and envelopes, keeping current macro values. The project, the graph and bus topology are never changed by a reload: if `project`, `graph`, a bus's `module`/`build`/`from`/`to`, or the set of buses changed, the reload returns a `"warn"` saying a restart is needed. Ducks that involve a side-chain Compressor are also left for a restart when they change.

### Debug overlay (D5)

`sunvox/overlay.lua` is a small, toggleable HUD for development. `require("sunvox.overlay")`, then
`overlay.new{ proj =, clock =, output =, buses =, macros =, cues =, pack =, signals =, space =, voices =, roaming =, adaptive =, mutate =, mixer =, toggleKey = "f3", visible = false, x = 12, y = 12, width = 360, compact = false, title = "lovevox" }`.
Every subsystem is optional, and only the ones you pass appear. Call `ov:update(dt)` once per frame, pass keys to `ov:keypressed(key)` (it returns `true` when it handled the toggle key, `f3` by default), and call `ov:draw()` last, on top of your game. Also `ov:toggle()`, `ov:setVisible(b)`, `ov:isVisible()`, `ov:setCompact(b)`. An optional `compactKey` toggles the compact layout, which drops the cue log and voice list.

What it shows:

- **project**: active tracks and module count.
- **clock**: BPM, bar.beat.line, running or stopped, lookahead, pending scheduled events.
- **output** (D0): queued and free buffers, latency, render cost per block (current and peak), underruns (highlighted), gain, limiter, paused.
- **buses**: per-bus level bar, duck bar, duck dB, voices and budget, mute/solo badges, EQ carve.
- **macros**: live value against target, and the LFO/envelope count.
- **cues**: active cues, voices per element, and the last few log entries (fire, skip with reason, steal, emit).
- **pack**: name, version, reload count, watch state, and the last reload error or warning.
- **signals** (v1.4 E1): per tap, dB level bar, envelope, onset pulse and count, and band levels.
- **space** (v1.4 E2 + E3): mode, location or listener position, reverb, reception and key, active / virtual / budget counts, and one line per emitter (state, position, audibility, pan, muffle).

`ov:getSnapshot()` returns the same information as plain data, so it can be checked without a window. The overlay only reads; it never changes audio, and `draw()` saves and restores the colour, font, blend mode and line width.

**Read-only telemetry getters** added for the overlay (all backward compatible):

- clock: `clock:isRunning()`, `clock:getLookahead()`, `clock:getPendingCount()`
- output: `output:getRenderCost()` returns `currentMs, peakMs` (time spent in `sunvox.render` for the last block); `output:resetPeakRenderCost()`
- macros: `macros:getModCount()` returns `total, lfos, envs` (removed modulators not counted)
- cues: `cues:getElementNames()`, `cues:getCueNames()` (sorted); opt-in event log `cues.new{ log = n }` or `cues:enableLog(n)` (`false` turns it off) and `cues:getLog()`, a ring buffer of the last `n` entries `{ seq, time, kind, cue, element, reason, bus, event, nested }`, oldest first, with `kind` `"fire"`, `"skip"`, `"steal"` or `"emit"`
- pack: `p:getReloadCount()`, `p:getLastError()` (issues of the last failed reload, or nil)

### Scope and signals (v1.4 E1)

`sunvox/signals.lua` turns audio into numbers a game can draw or react to. `require("sunvox.signals")`, then
`signals.new(proj, opts)` for module taps, or `signals.new(opts)` when you only push PCM. `opts.sampleRate` maps FFT bins to Hz (the running engine's rate, else 48000); `opts.taps = { name = spec }` adds taps at once.

- **Taps.** `sig:add(name, spec)`, `sig:remove(name)`, `sig:has(name)`, `sig:list()`. A module tap has `module` (name or 0-based id) and reads it with `proj:scope` on every update. A PCM tap has `source = "pcm"` and is fed with `sig:push(name, samples, frames, channels)`: a Lua array of floats (-1..1), a `float*` or `int16_t*` buffer, or a LÖVE `SoundData`. That connects straight to `sunvox.render` or to the D0 output tap: `output.new{ tap = function(samples, frames) sig:push("master", samples, frames, 2) end }`. `channel` is `0`, `1` or `"stereo"` (default; the average of left and right).
- **Options.** `samples` (window, 512; a power of 2 from 32 to 4096, or any integer from 1 with `fft = false`), `fft` (true), `attack` (0.01 s), `release` (0.15 s), `floorDb` (-60), `peakHold` (0.35 s), `bands` (named `{ loHz, hiHz }` ranges, default `low` 20-250, `mid` 250-2000, `high` 2000-12000), `spectrumBins` (0 = off, e.g. 16 or 32 log-spaced bins from 20 Hz to 16 kHz), and `onset = { threshold = 1.6, minFlux = 0.02, cooldown = 0.12, decay = 0.18, history = 16 }`.
- **Update.** `sig:update(dt)` analyses every tap. Buffers are made when a tap is added, so update makes no garbage.
- **Reads.** `sig:getLevel(name)` returns `{ peak, rms, db, env, peakHold }`; `sig:getWaveform(name)` returns `wave, count` (the tap's own 1-based table of -1..1 samples); `sig:getBands(name)` returns smoothed 0..1 band levels, and `sig:getBandsRaw(name)` the linear magnitudes (nil when `fft = false`); `sig:getBandNames(name)`; `sig:getSpectrum(name)` returns `bins, count`; `sig:getOnset(name)` returns `{ triggered, pulse, flux, threshold, count }`.
- **Onsets.** Positive spectral flux (or the RMS rise when `fft = false`), scaled by a slow average of the level, fires when it is above `threshold` times the mean of the recent flux history and above `minFlux`, at most once per `cooldown`. `pulse` drops from 1 with time constant `decay`. `sig:onOnset(name, fn)` returns an unsubscribe function; `fn(name, flux)` may unsubscribe itself or other listeners.
- **Other.** `sig:reset(name)` (or all taps) clears smoothing, peak hold and onset history. `sig:getTelemetry()` returns plain data for the debug overlay.

Levels: peak and RMS are linear (1 = full scale); `db` is `20*log10(rms)`, never below `floorDb`. Band and spectrum values map dB from `floorDb` to 0 dB onto 0..1.

If rendering stops (for example `output:pause()`), SunVox's `proj:scope` buffer keeps its last rendered samples until rendering resumes, so skip `sig:update(dt)` or call `sig:reset()` while the output is paused. To pause music without freezing the meters, pause the clock or beat instead and keep rendering.

### Metronome garden (P1, v1.2 proof of concept)

`examples/metronome_garden` shows clock, music, rhythm, seeded rng, units and snapshots working together. A metronome ticks the beat; around it grow up to four Euclidean "plants" (bass, melody, bells, chimes) playing a D pentatonic scale. The seed, shown on screen, fixes each plant's hits and the melody walk, so the same seed always grows the same garden. Keys: A/X plant or prune, Space grows or prunes by itself every 4 bars, Left/Right swing, Up/Down chance, T switches 12-TET and just pentatonic, ,/. filter cutoff in Hz, -/= volume in dB, [/] tempo, N new seed, R replay the seed, S store the garden, L recall it with a 2-second morph. From the repo root: `love examples/metronome_garden`.

### LÖVE output (D0)

`examples/love_output` plays a slow generative loop (bass, pad chords and a melody in D dorian) with an offline SunVox engine, `sunvox/clock.lua` and `sunvox/output.lua`. The HUD shows queue depth, latency, render and playback time, underruns, peak level and a scope. Keys: Space pause/resume, L limiter, Up/Down gain, Esc quit. From the repo root: `love examples/love_output`.

### Macro bench (D1)

`examples/macro_bench` plays a slow chord loop on a pad through Filter Pro, Distortion and Reverb. Two world dials, `tension` and `drift`, drive the filter cutoff (Hz, exponential), distortion, reverb wet and resonance, and a LÖVE shader on screen (tint and warp). A tempo-synced LFO wobbles `drift` once per bar, and Space triggers an envelope that swells `tension`. Keys: Left/Right change the selected dial, Tab selects it, Up/Down change drift, drag a slider, Space swell, 1/2 calm and storm scenes over 1.5 s (`setValues`), L toggles the LFO, Esc quit. Add `--offline` without an audio device. From the repo root: `love examples/macro_bench`.

### Cue bench (D2)

`examples/cue_bench` runs a pad and bass loop at 100 bpm under two mood cues, day and night, built from a pure data table loaded with `loadData`. F plays footsteps (hold to walk) with pitch, velocity and pan jitter, a 90 ms cooldown and a 3-voice limit that steals the oldest; 1 and 2 switch gravel (weighted variants) and stone (round-robin variants). T fires a thunder cue: a crack, a rumble 0.25 s later, an `emit` flash on screen and a reverb swell through a macro. C plays a chime on the next beat, sometimes skipped by chance. A switches mood immediately, B on the next bar, stopping the other mood with a short fade. The event log shows fired cues, skipped elements, stolen voices and emits. Add `--offline` without an audio device. From the repo root: `love examples/cue_bench`.

### Bus bench (D3)

`examples/bus_bench` plays a chord and bass loop on the `music` bus through an EQ, with an ambience pad, and adds `sfx`, `radio` and `ui` buses. F plays a footstep on the sfx bus through cues, B fires a burst of six so the sfx budget of 3 steals the oldest, and H plays a priority hit that steals a footstep. Hold R for a radio voice: in logical mode it ducks music and ambience and carves the EQ `Middle` band. L cycles how the radio ducks music: logical, level (`proj:scope` follower) and sidechain (Compressor); the active mode is shown on screen. 1-5 mute the buses, Shift+1-5 solo them, -/= change the music gain by 3 dB, U plays a ui blip. Each bus shows a level bar, a ducking bar, carve amount, mute/solo badges and voices against budget. Add `--offline` without an audio device. From the repo root: `love examples/bus_bench`.

### Data pack (D4)

`examples/data_pack` builds its synth graph, buses, a duck, a `brightness` macro, elements and cues from `examples/data_pack/pack.lua` on disk. 1, 2 and 3 fire the cues `footstep`, `chime` and `radio_burst`; Up/Down move `brightness`, whose value is kept across reloads; R reloads now; W toggles auto-watch (on by default); M starts or stops the music chords. Edit `pack.lua` in a text editor and save: the change is heard live, the reload counter goes up, and a typo or bad value is shown with its path while the previous pack keeps playing. Changing the `graph` shows a warning that a restart is needed. Add `--offline` without an audio device. From the repo root: `love examples/data_pack`.

### Pack bench (P2)

`examples/pack_bench` shows all of v1.3 together, driven by `examples/pack_bench/pack.lua` on disk and played through the D0 LÖVE output (with the limiter). 1 to 5, or the cue buttons, fire `footstep`, `chime`, `thunder`, `radio_burst` and `mood_night` (which waits for the next bar). Drag the macro sliders, or press Tab to pick a macro and Left/Right to move it: `brightness` (MusicFilt cutoff in Hz, plus Bell FM brightness), `resonance` (MusicFilt Q), `space` (reverb wet) and `tone` (chord waveform), each with a live controller readout. The bus rows show level, ducking and EQ carving, with clickable M and S buttons. The radio burst ducks music and ambience and carves the music EQ middle; footsteps duck music a little. Edit `pack.lua` and save: the bench reloads it live, R reloads now, W toggles auto-watch, and a broken save shows a red banner while the previous pack keeps playing. F3 toggles the debug overlay. Add `--offline` without an audio device. From the repo root: `love examples/pack_bench`.

### Skipjack v1.3 (P2 real-use port)

`examples/skipjack_v13` is Skipjack with its audio (`game/radio.lua`) ported to the v1.3 modules, keeping the game fully playable and its public audio API unchanged. It uses the repository's own `sunvox.lua` and `sunvox/`, not a vendored copy, and leaves `examples/Skipjack src/` untouched. The port uses D0 `sunvox.output` (limiter, and a tap for the WAV tape and meters), `clock:everyAhead` for the 16th-note score, a D1 macro for the dive filter (`Depth.Freq`), D2 cues for the sound effects, D3 buses for fx and music with underwater and menu ducking, and D4 `game/audio_pack.lua` for both project graphs, the buses, the macro, the elements and the cues. F3 toggles the D5 debug overlay. From the repo root: `love examples/skipjack_v13` (the game's own checks: `love examples/skipjack_v13 --check` and `--live-check`).

### Signal bench (v1.4 E1)

`examples/signal_bench` plays a kick, bass and arpeggio pattern on the clock through the D0 LÖVE output. It shows the master oscilloscope (a PCM tap fed by the output tap), peak, RMS and envelope meters with peak hold, low/mid/high bands, a 16-bin log spectrum, an onset ring and counter, and module taps on the kick, bass and arpeggio (`proj:scope`; the arpeggio tap has `fft = false`). Space pauses, 1, 2 and 3 hit the kick, bass and a chime, F3 toggles the debug overlay with its signals section, Esc quits. Add `--offline` without an audio device. From the repo root: `love examples/signal_bench`.

A graph edit such as `rewire` is validated before the old edge is removed, so a rejected edit leaves the working corridor in place. A carried emitter is heard relative to the listener, so its gain stays up while the listener moves between rooms. Redirecting a room transition continues from the mixture being heard. `moveTo(id, { interrupt = "snap" })` keeps the older behaviour, which snaps back to the nearer endpoint before moving on.

### Space model, zones and emitters (v1.4 E2 + E3)

`sunvox/space.lua` places sounds in a game world and works out how each is heard. `require("sunvox.space")`, then
`space.new(proj, opts)` or `space.new(opts)` when emitters only use callbacks. `opts.mode` is `"graph"` (default) or `"plane"`;
`opts.budget` is the number of emitters that may sound at once (8; `false` or `math.huge` for unlimited), `opts.smoothing` the
time constant for gain, pan and muffle changes (0.08 s), `opts.threshold` the audibility below which an emitter is not ranked (1e-4).

- **Graph spaces.** `sp:addNode(id, spec)`, `sp:setNode(id, patch)`, `sp:removeNode(id)`, `sp:getNode(id)`, `sp:listNodes()`. A node has
  `reverb` (0), `damping` (0), `reception` (1), `key` and optional `tags` / `data`. `sp:addEdge(from, to, spec)`, `sp:removeEdge(from, to [, bidirectional])`,
  `sp:getEdge`, `sp:listEdges`. An edge has `bleed` (0.35), `muffle` (0.6; 0 open, 1 heavily muffled; or `cutoffHz`), `fade` (crossfade seconds),
  `pan` (-1..1, the side of the exit) and `bidirectional` (true; the reverse edge gets the inverted pan). An emitter in the listener's node is heard fully;
  elsewhere it is heard along the strongest path of at most `maxHops` exits (default 1), with bleeds multiplied and muffles compounded.
- **Moving and dream rewiring.** `sp:setLocation(node)` jumps; `sp:moveTo(node [, { fade = seconds }])` crossfades (opts.fade, else the edge's fade, else
  `defaultFade` 0.6 s), blending acoustics and what each emitter hears between the two nodes. `sp:rewire(from, to [, spec])` adds or patches an exit live
  (`spec.replace = oldTo` moves an exit); `addEdge`, `removeEdge` and `setNode` also work live, and emitters adapt smoothly on the next updates.
- **Plane spaces.** `sp:setListener(x, y [, { facing = radians }])`, `sp:getListener()`. Emitters have `x, y`. Distance rolloff between `refDist` (80) and
  `maxDist` (600): `"linear"` (default), `"inverse"` or `"exp"`; stereo pan is the sideways offset over `panWidth` (400), turned by `facing`;
  muffle grows with distance up to `muffleMax` (0.5). Each emitter may override these.
- **Zones (plane).** `sp:addZone(id, spec)`, `sp:setZone`, `sp:removeZone`, `sp:getZone`, `sp:listZones`, `sp:getZoneWeights()`. A rectangle `{ x, y, w, h }`,
  circle `{ x, y, radius }` or polygon `{ points = { { x, y }, ... } }`, with `feather` (soft edge outside, 0), `priority` (0) and acoustics.
  Zones blend from `opts.acoustics` in ascending priority, each pulling by its weight.
- **Acoustics.** `sp:getAcoustics()` returns `{ reverb, damping, reception, key, location, transitioning, blend, from, to }` for the listener.
- **Aseprite slices.** `sp:loadAsepriteSlices(jsonOrTable [, opts])` reads `meta.slices` from an Aseprite JSON export (text is decoded with `pack.decodeJson`).
  `opts.prefix` ("snd:"; "" for all) picks slices; `slice.data` holds `key=value` pairs. `type=zone`, `opts.asZones` or prefix `zone:` makes a zone from the
  bounds; otherwise an emitter goes at the slice pivot or centre (plane) or at `node=` (graph). Returns the ids and entries; `opts.onSlice(entry)` can bind targets.
- **Seeded scatter.** `sp:scatter(target, count, spec [, rng])` places emitters with `sunvox/rng.lua` (a stream, a seed, `spec.seed`, else 1), so the same seed
  replays the same placement. Plane: a rectangle, circle, polygon or zone id, with optional `minSpacing` (bounded attempts, `spec.attempts` 30).
  Graph: a node id or list of node ids. `spec.onCreate(id, entry)` is called for each; returns the ids.
- **Emitters.** `sp:addEmitter(id, spec)`, `sp:setEmitter(id, patch)`, `sp:removeEmitter(id)`, `sp:getEmitter(id)`, `sp:listEmitters()`, `sp:hasEmitter(id)`,
  `sp:setEmitterPosition(id, x, y)`, `sp:setEmitterNode(id, node)`. spec: `node` or `x, y`, `gain` (0..1, 1), `priority` (0), `enabled` (true), `tags`, `data`.
- **Audio targets.** `targets = { gain =, pan =, muffle = }` (or the same tables as `spec.gain` / `spec.pan` / `spec.muffle`) drive SunVox controllers through
  `proj:setBase`: `gain = { module, ctl = "Volume", min, max, unit }` (amplitude; with `unit = "db"` in dB), `pan = { module, ctl = "Panning" or "Balance", min, max }`
  (maps -1..1 across the range, centre in the middle), `muffle = { module, ctl = "Freq", open, closed, unit }` (0 open to 1 muffled; logarithmic in Hz).
  Virtual or disabled emitters go to the gain minimum. Callbacks: `onUpdate(state, id)` every update, `onActivate(id, state)` and `onVirtualize(id, state)` on changes.
- **Budget.** `sp:update(dt)` ranks audible enabled emitters by priority, then audibility, then id, keeps the top `budget` active and makes the rest virtual
  (their output fades to silence). `sp:setBudget(n)` changes it live. `sp:getTelemetry()` returns plain data for the overlay and HUDs.

### Space bench (v1.4 E2 + E3)

`examples/space_bench` starts in graph mode with three rooms (Lobby, Generator Room, Rooftop), each with its own acoustics and a looping sound through Amplifier and
Filter Pro; 1, 2, 3 or Left/Right walk between rooms, R dream-rewires Lobby to Rooftop and seals the Generator Room. Tab switches to plane mode, a 2D map with zones and a
generator from Aseprite-style slices and seeded drips and birds, walked with WASD or the arrows. B cycles the voice budget (4, 1, 2), F3 toggles the debug overlay with its
space section, Esc quits. Add `--offline` without an audio device. From the repo root: `love examples/space_bench`.

### Voice manager (v1.4 E4)

`sunvox/voices.lua` plays notes on a pool of SunVox tracks with polyphony caps and hands back stale-safe handles.
`require("sunvox.voices")`, then `voices.new(proj, { maxVoices = 8, tracks = { first = 0, last = 7 }, steal = "lowest_priority", groups = { lead = { maxVoices = 2 } }, clock = clock })`.
`tracks` reserves the tracks the manager owns (default `0..maxVoices-1`), so clocks, cues and patterns can keep the others.
`vm:play{ module =, note =, vel =, priority =, group =, tag =, duration =, durationBeats =, steal =, onSteal =, onRelease = }`
returns a handle, or `nil, "voice budget full"`. When the global or group cap is full, the steal policy picks a victim:
`lowest_priority` (the default; oldest on ties; refuses if every candidate has a strictly higher priority than the new voice),
`oldest`, `quietest` (lowest velocity, oldest on ties) or `none`. A stolen voice gets a note-off, its handle goes stale and
its `onSteal` runs. `vm:update(dt)` releases voices whose `duration` elapsed; `releaseGroup`, `releaseTag`, `releaseAll`;
`vm:setGroup(name, { maxVoices =, steal = })`, `vm:setMaxVoices(n)`, `vm:getTelemetry()`.

Handles: `h:isAlive()`, `h:release()`, `h:bend(semitones)` or `h:bend{ semitones = }` / `h:bend{ hz = }`,
`h:ctl(controller, value)` (a raw 0xCCEE controller event on this voice's track; a controller name is refused with `nil, err`, because SunVox applies the event to the whole module, so use `proj:ctl` for that), `h:setPriority(p)`, `h:getInfo()`, `h:getTrack()`.
Once the voice has been released or stolen, `release`, `bend`, `ctl` and `setPriority` return `false, "stale voice"` and send
nothing, so a late release cannot cut off the note that took the track (backlog s).

### Roaming, carried emitters and the radio (v1.4 E4)

`sunvox/roaming.lua` builds on `sunvox/space.lua`. `require("sunvox.roaming")`, then
`roaming.new(space, { macros =, cues =, voices =, rng = })`. Call `space:update(dt)` and then `rm:update(dt)` each frame.

- **Characters.** `rm:addCharacter(id, { node = | x =, y =, targets =, onUpdate =, transit =, speed =, presenceSmoothing = 0.15,
  presenceMacro =, motif =, motifOn = "arrive", motifCooldown = 4, motifThreshold = 0.5, motifRadius =, onMotif = })`.
  `rm:moveCharacter(id, node, { duration = })` (graph) or `rm:moveCharacter(id, x, y, { speed = | duration = })` (plane);
  `rm:setPath(id, waypoints, { speed =, loop =, pingpong = })` walks a route (graph: a list of nodes, `speed` = seconds per move).
  `presence` (0..1) follows how loudly the space hears the character, smoothed, and can drive a macro. `motif` is a cue name,
  a note phrase (`{ module =, notes = { ... }, step =, duration = }` or a list of note specs) played through `sunvox.voices`, or a
  function `(character, reason, rm)`. It fires on `arrive` (the character is in the listener's room, or within `motifRadius`
  on a plane), on `approach` (presence rises past `motifThreshold`), `both`, or by hand with `rm:triggerMotif(id, reason, { force = })`,
  never more often than `motifCooldown`. The game owns any schedule; lovevox owns the audio response.
- **Carried emitters.** `rm:addCarried(id, { gain =, targets =, onUpdate = })` stays with the listener across room and plane moves.
- **Radio.** `rm:addRadio(id, { stations = { { id =, freq =, key =, bandwidth = }, ... }, freq =, station =, on =, bandwidth = 0.6,
  smoothing = 0.08, keyThreshold = 0.5, clarityMacro =, staticMacro =, clarityTarget =, staticTarget =, onUpdate = })` returns a
  radio: `radio:setFreq(f)`, `radio:nudge(d)`, `radio:tune(stationId)`, `radio:setPower(on)`, `radio:togglePower()`, `radio:isOn()`,
  `radio:getStations()`, `radio:getState()`. Each update, `tuningMatch` is 1 on a station and falls smoothly to 0 at its
  `bandwidth`; `signal_clarity = reception * tuningMatch` (0 when off) and `static = 1 - signal_clarity` (0 when off), smoothed.
  `getState().key` is the tuned station's key while `signal_clarity` is above `keyThreshold`, for adaptive music.
- `rm:getTelemetry()` feeds the debug overlay.

`examples/roaming_bench` has three rooms (Lobby, Basement, Rooftop) with reception 0.85, 0.2 and 1.0. Martha patrols them; her
drone follows her presence through a macro, and she plays a three-note chime through the voice manager when she arrives in your
room. You carry a radio with stations 88.5 (D), 96.0 (Am) and 104.3 (F): Left/Right or Q/E tune, 7/8/9 jump to a station, P toggles
power; the Basement smothers reception and the Rooftop clears it. 1, 2, 3 walk between rooms. Z, X, C, V hold pad notes through a
second voice manager, B cycles its polyphony cap (4, 2, 8) to hear stealing, F3 toggles the debug overlay with its space, voices
and roaming sections, Esc quits. Add `--offline` without an audio device. From the repo root: `love examples/roaming_bench`.

Key following picks one key per update: a clear station first, then the room, then the radio fallback, then the current key is held. A station supplies a key only while the radio is on, the tuning is inside that station's band, and the clarity that has settled belongs to that station. `followRadio(nil)` cancels a key change that radio had scheduled and not yet played; a key the game scheduled itself stays. When the radio is still followed but loses its signal, the committed key holds unless a room key or the fallback takes over. `am:getKey()` is the key sounding now. `am:getKeyAt(beat)` is the key that will be in force at that absolute beat, including a change already scheduled for a beat at or before it. `am:getScaleAt(beat, octave)` is the scale of that key.

### Adaptive music (v1.4 E5)

`sunvox/adaptive.lua` manages named musical states, crossfaded layers, quantized or immediate switching, stingers, and key/radio following. `require("sunvox.adaptive")`, then `adaptive.new(proj, { clock =, macros =, cues =, music =, defaultFade = 0.6, defaultQuantize =, onKeyChange =, onStateChange = })`.

- **Layers.** `am:addLayer(id, { module =, ctl =, min =, max =, units =, targets =, macro =, gain = 0, fade =, thinWithRadio = 0, onUpdate =, onKeyChange = })`. `thinWithRadio` is opt-in (`0..1`, default `0`): when `followRadio` is active, effective gain scales by `1 - thinWithRadio * signal_clarity`.
- **States.** `am:addState(name, { layers = { id = gain }, keepOthers =, macros =, stinger =, fade =, quantize =, onEnter =, onLeave = })`. `am:setState(name, { quantize = "immediate" | "beat" | "bar", fade =, stinger = })` switches immediately or on the next `sunvox/clock` boundary (replacing any pending switch cleanly).
- **Key & Radio following.** `am:setKey(key, { quantize = })` parses key strings (`"D"`, `"Am"`, `"F#m"`, `"C# dorian"`) via `sunvox/music` and deduplicates `onKeyChange`. `am:getScale(octave)` returns a `sunvox.music` Scale. `am:followRadio(radio, { keyThreshold = 0.35, quantize =, fallbackKey = })` and `am:followSpace(space, { quantize = })` track tuned station keys and radio clarity.
- `am:getTelemetry()` feeds the debug overlay.

### Swaps and bounded mutation (v1.4 E6)

`sunvox/mutate.lua` handles crossfaded sub-graph swaps and deterministic, bounded parameter mutation. `require("sunvox.mutate")`, then `mutate.new(proj, { rng =, seed = 1, macros =, driftMacro = "drift", drift = 0, defaultFade = 0.8, defaultCurve = "equal_power" })`.

- **Sub-graph swaps.** `mut:addSwap(id, { variants = { name = targetSpec }, initial =, fade =, curve = "equal_power" | "linear", onComplete = })` and `mut:swapTo(id, variantName, { fade =, curve = })` crossfade cleanly between pre-wired legs (equal-power `cos`/`sin` by default) with smooth mid-fade retargeting. Equal power here follows the same narrower rule as the mixer: the sum of squared gains stays constant when the incoming leg starts silent, not across a reversal.
- **Seeded bounded mutation & `drift`.** `mut:addParam(id, { module =, ctl =, macro =, onUpdate =, base =, min =, max =, span =, rate = 0.25, mode = "walk" | "step", tag = })`. `mut:mutate(amount, { ids =, tag =, mode = "replace" | "add" })` applies a deterministic seeded burst strictly clamped to `[min, max]`; `mut:resetParams()` restores base values. `mut:setDrift(0..1)` syncs two-way with the `drift` macro in `sunvox/macros`, scales continuous seeded walks, and notifies `mut:addDriftTarget(fn)` so audio and visuals drift in lockstep.
- `mut:getTelemetry()` feeds the debug overlay.

`examples/adaptive_bench` demonstrates states (`1`/`2`/`3`, `Q` bar-line vs. immediate), carried radio key following + opt-in pad thinning (`Left`/`Right`, `7`/`8`/`9`, `P`), equal-power A/B synth swaps (`S`), and `drift` + seeded mutation (`Up`/`Down`, `M`, `R`), with `F3` overlay. From the repo root: `love examples/adaptive_bench`.
### Slot mixer (v1.4 E7)

`sunvox/mixer.lua` mixes several SunVox slots (`Project` instances) under one mixer. `require("sunvox.mixer")`, then `mixer.new({ master = 1, curve = "equal_power" })`.

- **Levels through `sv_volume`.** Each slot's level is written with SunVox's native per-slot volume (`proj:volume`), so it works the same with SunVox's own audio device and with D0 `sunvox/output.lua`, which renders every open slot and sums them: no double rendering and no PCM copies. `effective = gain * master`, or 0 when the slot is muted or silenced by another slot's solo; the slot gets `round(effective * maxVolume)`.
- **Slots.** `mx:addSlot(id, proj, { gain = 1, db =, mute = false, solo = false, maxVolume = 256 })` (refuses a duplicate id or a project already added), `mx:removeSlot(id)`, `mx:getSlot(id)`, `mx:listSlots()`.
- **Gain and master.** `mx:setGain(id, 0..1)`, `mx:setDb(id, db)`, `mx:getGain(id)`, `mx:getEffectiveGain(id)`, `mx:setMaster(0..1)`, `mx:setMasterDb(db)`, `mx:getMaster()`. Setting a gain cancels that slot's fade.
- **Mute and solo** follow `sunvox/buses.lua`: `mx:setMute(id, on)`, `mx:setSolo(id, on)`. While any slot is soloed, slots that are not soloed are silent; a muted slot stays silent even when soloed.
- **Fades.** `mx:fadeTo(id, targetGain, secs, { curve = "linear" | "equal_power" })`, `mx:crossfade(fromId, toId, secs, { curve = "equal_power" | "linear", target = 1 })`, `mx:isFading([id])`, and `mx:update(dt)` to advance fades.
- **Equal power, narrowly.** The equal-power curve keeps the sum of the squared gains constant when the incoming side starts silent, which is the ordinary A/B crossfade from one slot at full gain to another at silence. Reversing or retargeting a fade partway does not keep that sum constant: the incoming side adds a sine-scaled remainder to the level it already has. The endpoints are still exact and the gains stay continuous. The fade law is unchanged.
- **Closed slots.** A slot whose project has been closed is ignored when deciding whether any slot is soloed, so closing the soloed project lets the other slots sound again. `addSlot` refuses a project that is already closed. The closed slot stays in the mixer and its `getSlot` entry reports `closed = true`.
- `mx:getTelemetry()` returns `{ master, curve, slotCount, anySolo, slots = {...} }` and feeds the optional read-only `mixer` section of the debug overlay (`overlay.new{ mixer = mx }`).

### Three rooms (v1.4 P3 proof of concept)

`examples/three_rooms` ties every v1.4 module together over D0 `sunvox/output.lua`: two SunVox slots mixed by `sunvox/mixer` (a `bed` slot with the room pad, pulse and muffled neighbour room sounds; a `world` slot with the carried radio and Martha), three rooms in a `sunvox/space` graph with dream rewiring (`W`), Martha roaming with `sunvox/roaming` and her chime through `sunvox/voices`, the carried radio tuning the `sunvox/adaptive` bed key and thinning the pad, the `sunvox/mutate` `drift` dial, live `sunvox/signals` meters per slot, mixer mute/solo/crossfade, and the `F3` overlay. From the repo root: `love examples/three_rooms`.

### Skipjack (example game)

Skipjack / Pirate Radio is a small arcade game built on lovevox. Its source lives in `examples/Skipjack src/` (from the repo root, `love "examples/Skipjack src/game"`). The packaged `.love`, the source zip and the gameplay video are attached to the [v1.2.0 release](https://github.com/leastfraction/lovevox/releases/tag/v1.2.0).

### Demo games

Four small games built on lovevox live under `examples/`, each with its own README and player guide:

| Game | Folder | Built on | Run from the repo root | Checks |
| --- | --- | --- | --- | --- |
| Skipjack / Pirate Radio | `examples/Skipjack src/` | v1.2 | `love "examples/Skipjack src/game"` | `--check`, `--live-check` |
| Upbeat / Rooftop Rave (2.0) | `examples/upbeat/` | v1.2 | `love examples/upbeat/game` | `--check`, `--live-check` |
| Phasewing / Arcade Theremin | `examples/phasewing/` | v1.2 | `love examples/phasewing/game` | `--check`, `--live-check` |
| Bellhop / The Clockwork Choir | `examples/bellhop/` | v1.3 | `love examples/bellhop/game` | `--check`, `--live` |

The demo games, including `examples/skipjack_v13/`, are licensed under [Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International (CC BY-NC-SA 4.0)](https://creativecommons.org/licenses/by-nc-sa/4.0/); each game folder has its own `LICENSE`. The lovevox library itself and the small API examples stay MIT (see [Licence](#licence)).

Skipjack, Upbeat and Phasewing keep their own vendored v1.2 `sunvox.lua` and `sunvox/`. Bellhop keeps its vendored v1.3 copy. Upbeat, Phasewing and Bellhop do not vendor the native SunVox libraries: their `sunvox.lua` also looks in the repository's `libs/`, and their `build.py` stages those libraries into the `.love` it builds. Skipjack's packaged `.love`, source zip and gameplay video are attached to the [v1.2.0 release](https://github.com/leastfraction/lovevox/releases/tag/v1.2.0). Bellhop is the demo game for v1.3.0.

## Controllers and timing

| Topic | What lovevox does |
| --- | --- |
| Controller numbers | Controller indices are 0-based. The SunVox app shows index + 1. A name is resolved exact, then case-insensitive, then a unique case-insensitive prefix. |
| `scaled = "norm"` | A fraction from 0 to 1 across the controller's range. `scaled = 1` (the default) is the same span as 0..32768. `scaled = 0` is the controller's own units. `scaled = 2` is the value the SunVox app displays. |
| Pattern event values | `setPatternEvent` stores `ctl` and `ctlVal` as the pattern's raw fields, integers from 0 to 65535. They are not converted through `scaled`. |
| dB | A target declared in dB treats gain 0 as silence and full gain as unity (0 dB), unless an endpoint is given. |
| `unit` and `units` | Space and roaming targets take `unit`. Adaptive layers take `units`. Both name the same human units from `sunvox/units.lua`. |
| Per module | A controller belongs to a module. A controller event sent on a track changes that module for every note on it, so a named `voice:ctl` is refused. Use `proj:ctl` for a module-wide change. |
| Default tracks | Automatic notes use tracks 8..31. A voice manager with no `tracks` uses tracks 0 upward, one per voice. Give the clock and the voice manager separate track lists when they share a project. |
| Render block and game frame | With D0 output, `onBlock(blockSeconds, blockIndex)` runs once per rendered block, and clocks and `sunvox.update` belong there so they follow the audio. Without D0, the game calls them from `love.update`, once per frame. Space, roaming, adaptive, mutate and mixer `update(dt)` run once per game frame. |

## Gotchas

1. **Notes vs controllers.** A *note* is a transient event that starts a voice on a generator. A *controller* is a stored
   value on any module, so effects (Filter, Distortion, Reverb) are driven with `ctl`/`ctlRamp`, never with notes. A one-off
   sound is `note`; "distortion goes up" is `ctl`.
2. **Notes you send never end by themselves.** Patterns inside a `.sunvox` carry their own note-offs; `proj:note` does
   not, so give it a `duration`, or call `noteOff`. (Generators with *Sustain* ring on until released; *Release* sets the tail.)
   Stopping the song does not release your notes: `allNotesOff()` or `silence()`.
3. **Tracks are shared by the whole project, not per module.** A track is one voice: two modules cannot sound on the same
   track, and a note-off on a track silences whatever plays there, including a pattern's note. Automatic notes use tracks
   8..31 so they stay clear of the low tracks song patterns use (change with `proj:setTrackRange` or `proj.trackFirst`/`trackLast`). Tracks 32 and above are silently dead.
4. **0..32768 is a *normalised* range and is quantised.** `ctl` defaults to `scaled=1`: 0..32768 spread over the
   controller's real range. A controller with 256 real steps (Distortion *Power*) has only 256 distinct values, so what you read back can differ from what you set by up to one
   real step (128 scaled units; Filter *Freq*, 14000 steps, about 2). Use `{scaled=0}` for exact real numbers (e.g. `Waveform = 5`) and `{scaled=2}` for what the app displays
   (controllers with an offset, such as *Panning*, show -128..128 while storing 0..256). The MultiCtl "Value" and MetaModule "Tuning" are genuinely 0..32768.
5. **The app numbers controllers from 1, the API from 0.** The MetaModule's *Tuning* is `ctl 5` here and `06` in the SunVox app;
   a MultiCtl's *Value* is `0` here, `01` in the app. By name you never need to care (`proj:ctl("WIRELESS SET", "Tuning", x)`);
   error messages and `dump()` show both numbers.
6. **Writes are asynchronous.** `ctl`/`note` queue an event that the audio thread applies at the next audio block, so
   `getCtl` straight after `ctl` can still return the old value (in real-time mode that is a buffer's worth, normally a few
   ms). Ramps account for this (they start from the value they last wrote). Offline mode applies them at the next `render`.
7. **Threads and locking.** In real-time mode SunVox runs its own audio thread. Setting/reading controllers and sending events
   is safe from the main thread without locking. Anything that changes structure (`sv_new_module`, `sv_connect_module`,
   `sv_remove_module`, new patterns...) must run between `proj:lock()` and `proj:unlock()` (or in `proj:withLock(fn)`), and call
   `proj:refresh()` afterwards so cached module/controller names are rebuilt. (`addModule` / `connect` / `buildGraph`
   lock and refresh for you.) `sunvox.update` and all the helpers here
   are meant for the **main thread**; do not drive one slot from LÖVE threads without locking. `ONE_THREAD` (implied by `offline=true`) means you
   pull the audio in the same thread that edits the project: then no locking is needed at all.
8. **Always `sunvox.deinit()` in `love.quit`.** It closes the slots and the audio stream cleanly. (If you forget, a GC
   sentinel does it when the Lua state closes, and a dropped `Project` closes its own slot when collected, but do not rely on
   either for timing.) After an error screen the engine keeps playing until the process ends.
9. **16 slots** is the engine's limit, not ours (moonvox capped itself at 4). `sunvox.load`/`new` forces a GC before giving up
   and says so when all are busy. Each slot is a complete engine instance with its own modules, mixed together at the output.
10. **`ffi.load` needs a real file.** Zipped games work because the binary is copied to the save directory; if you ever see
    "Could not load the SunVox library", `sunvox.libraryPath()` lists every path tried and why it failed.
    The binary must match the process: a 32-bit LÖVE needs `x86`, a 64-bit one `x64`/`arm64`.
11. **Load = any bytes succeed.** The engine returns success for junk, so `sunvox.load` checks the `SVOX` header itself.
12. Modules with duplicate names resolve to the first; use the number for the others. Names are matched exactly, then
    case-insensitively.
13. **Credit line.** The SunVox licence requires "Powered by SunVox (modular synth & tracker) Copyright (c) 2008 - 2026, Alexander
    Zolotov <nightradio@gmail.com>, WarmPlace.ru" in your documentation/credits, and the `licenses/*.txt` files. `sunvox.drawCredit()` draws it.
14. `volume` is 0..1 here (SunVox's 0..256 divided by 256). `vel` is 0..1 here (SunVox's 1..129).
15. `proj:update(dt)` and `sunvox.update(dt)` both advance time: call exactly one of them.

Real and display writes land exactly. SunVox stores a real (`scaled = 0`) or display (`scaled = 2`) controller write by converting it to 0..32768 and back with integer truncation, so on ranges that are not a power of two most values used to land one step low (Amplifier `Gain` 1 landed as 0, which is silence; Filter Pro `Freq` 1415 as 1414). `proj:ctl`, ramps and everything built on them now send the integer that lands exactly on the requested value. Some values cannot be reached at all, and those still land one step low: usually a few per controller (8 of Amplifier `Gain`'s 5001: 624, 1249, 1874, 2499, 3124, 3749, 4374, 4999), but Distortion `Freq` (0..44100) has 11332 unreachable values. For every reachable value the search sends at most one step above the target. Non-finite values never reach the engine: an internal write of NaN or inf is refused.

## Tests

From the repository root:

```bash
bash tools/run_tests.sh
```

Needs LÖVE 11.5, `xvfb-run`, and python3 (the zip step). SunVox runs offline, so the checks are deterministic. A passing run prints `ALL TESTS PASSED` with `0 failed` for both the game folder and the zipped `.love` (using an isolated temporary `XDG_DATA_HOME`). The real-time smoke test prints `SKIP` and exits 0 when `sv_init` has no audio device (set `SUNVOX_REQUIRE_RT=1` to require it). The CI job `required real-time check (virtual sink)` starts a PulseAudio null sink and runs the suite with `SUNVOX_REQUIRE_RT=1`, so a skipped device check fails that job. It then smokes Adaptive Bench and Three Rooms with D0 output and offline. [`.github/workflows/tests.yml`](.github/workflows/tests.yml) runs the same script on Ubuntu.

1. from a game folder: notes produce sound, notes release, pitch measured in Hz, controllers read back in all three
   scaled modes, controller changes change the audio, ramps/pulses reach their targets, name lookup and its errors,
   the event registry, locking, loading from path/string/Data, the radio MetaModule's Tuning, 16-slot exhaustion, GC slot
   cleanup, `deinit`/re-`init` (including a stale finalizer from the previous session), a **strict globals** pass
   (`sunvox.lua` runs in an environment that records any global read/write, and `_G` is diffed), and a second copy of the
   module loading in the same Lua state;
2. the same suite from a zipped `.love` (checks the binary was copied into the save directory);
3. a real-time `sv_init` smoke test (skipped without an audio device).

## Licence

The bindings (`sunvox.lua`, `main.lua`, the tests and the tools) are MIT. See the root `LICENSE`. That licence does not cover the binaries in `libs/`.

The demo games are an exception. Skipjack (`examples/Skipjack src/`), Skipjack v1.3 (`examples/skipjack_v13/`), Upbeat (`examples/upbeat/`), Phasewing (`examples/phasewing/`) and Bellhop (`examples/bellhop/`) are licensed under [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/): their code, music, SunVox patches, art and text may be shared and adapted for non-commercial purposes, with attribution, under the same licence. Each of those folders carries the full licence in its own `LICENSE`. Inside them, the vendored copies of lovevox (`sunvox.lua`, `sunvox/`) stay MIT, and the SunVox Library stays under its own licence (`licenses/`). The small API examples under `examples/` (such as `pack_bench`, `cue_bench` and `music_scales`) are part of the MIT library.

The binaries in `libs/` are under SunVox's own licence (`licenses/LICENSE.txt`). That licence allows free use, including commercial use, on condition that a product shows the "Powered by SunVox (modular synth & tracker) Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru" credit and ships that licence's text files. Component notices are in [`licenses/`](licenses/README.txt). `sunvox.drawCredit()` draws the credit.

## Credits

Powered by SunVox (modular synth & tracker). Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru.

That line is required in the documentation or credits of a product that uses the SunVox library. `sunvox.credit()` returns it and `sunvox.drawCredit()` draws it. Ship the texts in `licenses/` with the game (see `licenses/README.txt`).

The platform table, the copy-to-save-directory trick and the GC-based slot cleanup come from
[moonvox](https://github.com/9912/moonvox) by megagrump (MIT).

Developed with Grok Bot and Cursor/Grok Build agents.
