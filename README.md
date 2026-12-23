<img width="621" height="574" alt="Neon Pixel Lovevox Badge_export" src="https://github.com/user-attachments/assets/632cb595-6b3e-425f-ae57-088284c5a945" />

A Lua library of SunVox bindings for LÖVE 11.5 (LuaJIT FFI). The core bindings live in `sunvox.lua`, with optional helper modules under `sunvox/`. The current version is **1.4.0** (`sunvox.VERSION`), which adds the v1.4 modules (E1–E7, P3) and the review repairs (R7, R8, R9). lovevox is an independent project for LÖVE 11.5.

`sunvox.lua` binds the official **SunVox Library 2.1.4d** (all 96 `sv_*` functions) and adds a small, game-oriented
layer on top: projects as objects, modules and controllers **by name**, notes with automatic track allocation,
**controller ramps** (a click can swell instead of jump), a tiny **event registry**, and a **graph builder** so a
whole synth patch can live as a plain Lua table (or mod data) with no `.sunvox` file.

**No MIDI, no OSC.** The engine runs inside your game's process; the game talks to it with function calls (`sv_send_event`,
`sv_set_module_ctl_value`): no ports, no drivers, direct C calls into the engine.

**Latency.** Calling the engine directly adds no delay of its own, but sound still reaches the speakers later. In real-time mode, SunVox's own output buffer sets that delay; set its size with `config = "buffer=..."` in `sunvox.init`. `sunvox/clock.lua` can compensate for a known output latency with `opts.latency` (seconds) when it schedules quantized events through `sv_set_event_t`. If a game pulls audio offline and feeds it to LÖVE's own output queue (using the optional `sunvox/output.lua` helper), the queue depth adds its own buffer latency on top.

The detailed function descriptions are in the [guide](GUIDE.md). Contributor conventions are in [CONTRIBUTING.md](CONTRIBUTING.md). Planned work is listed, without dates, in [ROADMAP.md](ROADMAP.md). The test suite runs on Linux x64. The other builds in `libs/` are unmodified upstream binaries and are not executed by those tests.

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
screens/demo_screenshot.png, and the title screens of the four demo games
GUIDE.md                detailed descriptions of the functions, modules, examples and gotchas
```

Run the demo: `love .` (add `--offline` if you have no audio device: everything still works, silently).
Keys: click/drag on the regions; `space` toggles the radio power; `d` dumps the project's modules.

The generative example (a mouse-steered hostile, clickable beacons, a 16th-note sequencer, all driving a
Lua-built synth graph): from this folder, `love examples/generative_poc`.

## Installing in your game

**Core only** (just the FFI binding and `Project` API): copy `sunvox.lua`, `libs/` (only the platforms you ship), the root `LICENSE`, and `licenses/` into your game.

**Full helpers** (clock, music, rhythm, rng, units, snapshot, output, macros, cues, buses, pack, overlay, signals, space, voices, roaming, adaptive, mutate, mixer): copy `sunvox.lua`, the `sunvox/` folder, `libs/` (only the platforms you ship), the root `LICENSE`, and `licenses/` into your game.

`require("sunvox")` finds `libs/` next to it. Zipped `.love` files and fused executables work too: the binary is copied to the save directory and loaded from there. The details, including the save identity, are in [Installing in your game](GUIDE.md#installing-in-your-game) in the guide.

## Modules

Everything lives on the module table (`sunvox.*`) or on a **Project** object (`proj:*`, one engine slot each). Each line links to the full description in the guide.

- **Engine and projects.** Load or build a project, play, stop and seek, and pull audio offline. [Engine](GUIDE.md#engine), [Project](GUIDE.md#project-transport-and-info).
- **Modules and controllers by name.** Find modules and controllers by name, read and write them, with normalised, real or display scaling. [Modules and controllers](GUIDE.md#modules-and-controllers-by-name).
- **Notes.** Play notes with automatic track allocation, durations and note-offs. [Notes](GUIDE.md#notes).
- **Ramps, pulses and timers.** Controller changes that swell instead of jumping. [Ramps, pulses, timers](GUIDE.md#ramps-pulses-timers).
- **Graph builder.** A whole synth patch as a plain Lua table, with no `.sunvox` file. [Graph builder](GUIDE.md#graph-builder).
- **Patterns and scope (D0b).** Read and write pattern events, and read the output scope. [Patterns](GUIDE.md#patterns-d0b), [Scope](GUIDE.md#scope-d0b).
- **Events.** Name a game event once and trigger it from anywhere. [Events](GUIDE.md#events).
- **Pitch, note helpers and inspector.** Note names, frequencies and a project dump. [Pitch and note helpers](GUIDE.md#pitch-and-note-helpers), [Inspector](GUIDE.md#inspector).
- **Lookahead clock.** Sample-accurate musical timing despite uneven frame rates. [Lookahead clock](GUIDE.md#lookahead-clock).
- **Music.** Scales, chords and tunings. [Music](GUIDE.md#music-scales-chords-tunings).
- **Rhythm.** Euclidean patterns, steps, swing and chance. [Rhythm](GUIDE.md#rhythm-euclidean-patterns-steps-swing-chance).
- **Seeded streams.** Repeatable randomness. [Seeded streams](GUIDE.md#seeded-streams).
- **Units and snapshots.** Human units for controllers, and capturing and restoring them. [Units](GUIDE.md#units-human-units-for-controllers), [Snapshots](GUIDE.md#snapshots-capture-and-restore-controllers).
- **LÖVE output (D0).** Feed SunVox audio to LÖVE's own output queue. [LÖVE output](GUIDE.md#löve-output-d0).
- **Macros (D1).** One world dial driving several controllers. [Macros](GUIDE.md#macros-d1).
- **Cues and elements (D2).** Sound effects and musical cues built from data. [Cues and elements](GUIDE.md#cues-and-elements-d2).
- **Buses and ducking (D3).** Group sounds into buses, with mute, solo and ducking. [Buses and ducking](GUIDE.md#buses-and-ducking-d3).
- **Data packs (D4).** Load the audio setup from a data file and reload it live. [Data packs](GUIDE.md#data-packs-d4).
- **Debug overlay (D5).** A read-only overlay of clocks, buses, macros and more. [Debug overlay](GUIDE.md#debug-overlay-d5).
- **Scope and signals (E1).** Oscilloscopes, meters, bands, spectrum and onsets. [Scope and signals](GUIDE.md#scope-and-signals-v14-e1).
- **Space, zones and emitters (E2, E3).** Rooms, corridors, zones, emitters and a moving listener. [Space model](GUIDE.md#space-model-zones-and-emitters-v14-e2--e3).
- **Voices, roaming and radio (E4).** A voice manager, roaming characters, carried emitters and a carried radio. [Voice manager](GUIDE.md#voice-manager-v14-e4), [Roaming](GUIDE.md#roaming-carried-emitters-and-the-radio-v14-e4).
- **Adaptive music (E5).** Named states, crossfaded layers and quantized switching. [Adaptive music](GUIDE.md#adaptive-music-v14-e5).
- **Swaps and mutation (E6).** Crossfaded sub-graph swaps and bounded parameter mutation. [Swaps and bounded mutation](GUIDE.md#swaps-and-bounded-mutation-v14-e6).
- **Slot mixer (E7).** Mix several SunVox slots with gain, mute, solo and fades. [Slot mixer](GUIDE.md#slot-mixer-v14-e7).

The guide also describes the small examples and benches, from [Metronome garden](GUIDE.md#metronome-garden-p1-v12-proof-of-concept) to [Three rooms](GUIDE.md#three-rooms-v14-p3-proof-of-concept), and has the [controller and timing table](GUIDE.md#controllers-and-timing).

## Example games

Four small games built on lovevox live under `examples/`, each with its own README and player guide.

### Skipjack / Pirate Radio

![Skipjack title screen](screens/skipjack_title.png)

A small arcade game built on v1.2. From the repo root: `love "examples/Skipjack src/game"`. Its packaged `.love`, source zip and gameplay video are attached to the [v1.2.0 release](https://github.com/leastfraction/lovevox/releases/tag/v1.2.0).

### Upbeat / Rooftop Rave

![Upbeat title screen](screens/upbeat_title.png)

A headphone-wearing cat climbs 96 fire escapes and builds a rave by jumping, built on v1.2. From the repo root: `love examples/upbeat/game`.

### Phasewing / Arcade Theremin

![Phasewing title screen](screens/phasewing_title.png)

Fly a mechanical luna moth through a piece of music: altitude is a note, and your path becomes a second player one bar later. Built on v1.2. From the repo root: `love examples/phasewing/game`.

### Bellhop / The Clockwork Choir

![Bellhop title screen](screens/bellhop_title.png)

A 400 × 224 side-scroller with a live SunVox band, where Pip's handbell changes the route, the lighting and the harmony. Built on v1.3, and the demo game of the v1.3.0 release. From the repo root: `love examples/bellhop/game`.

The v1.4.0 demo game, Aurelia, is attached to the [v1.4.0 release](https://github.com/leastfraction/lovevox/releases/tag/v1.4.0). It was made before the R7–R9 reliability repairs and vendors its own copy of the library from before those repairs.

More about the four games, including their checks and how they vendor the library, is in [Demo games](GUIDE.md#demo-games) in the guide. `examples/skipjack_v13/` is Skipjack ported to the v1.3 modules ([Skipjack v1.3](GUIDE.md#skipjack-v13-p2-real-use-port)), and `examples/three_rooms/` is the v1.4 proof of concept.

The demo games, including `examples/skipjack_v13/`, are licensed under [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/); each game folder has its own `LICENSE`. The lovevox library itself and the small API examples stay MIT (see [Licence](#licence)).

## Gotchas

The short list. The [guide](GUIDE.md#gotchas) has each of these in full.

1. **Notes and controllers are different things.** A note starts a sound on a generator. Effects such as filters and distortion are driven with controllers.
2. **Notes you send do not end by themselves.** Give `proj:note` a `duration`, or call `noteOff`. Stopping the song does not release them.
3. **Tracks belong to the whole project.** Two modules cannot sound on the same track. Automatic notes use tracks 8..31.
4. **Controller values are scaled and quantized.** By default controllers use 0..32768, and a read-back can differ from the value you set by up to one step. By name, you do not need the numbers.
5. **Writes are not instant.** A controller write or note takes effect at the next audio block, so reading straight after a write can return the old value.
6. **Lock the project for structural edits.** Adding, connecting or removing modules must happen between `proj:lock()` and `proj:unlock()`. The high-level builders do this for you.
7. **Call `sunvox.deinit()` in `love.quit`.**
8. **Call exactly one of `proj:update(dt)` and `sunvox.update(dt)`.**
9. **Show the SunVox credit and ship `licenses/`.** The SunVox licence requires it.

## Tests

From the repository root:

```bash
bash tools/run_tests.sh
```

The suite runs from the game folder and from a zipped `.love`, then runs a real-time smoke test. A passing run prints `ALL TESTS PASSED`. Details are in [Tests](GUIDE.md#tests) in the guide.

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
