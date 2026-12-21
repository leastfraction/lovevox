# Bellhop · The Clockwork Choir

> **In the lovevox repository:** `examples/bellhop/`. From the repo root, run `love examples/bellhop/game` (checks: `love examples/bellhop/game --check` and `--live`). Bellhop is built on lovevox v1.3 (the `main` snapshot at `f8967c9`, through R6) and keeps that vendored copy of `sunvox.lua` and `sunvox/`. This folder does not include its own copy of the native SunVox libraries. Its copy of `sunvox.lua` also looks for the repository's `libs/` two or three folders above the game, so it runs straight from a checkout. `build.py` copies the five desktop libraries from the repository's `libs/` into the packages it builds.

A 400 × 224 side-scroller with a live SunVox band. Pip's handbell changes the physical route, the lighting and the harmony in one gesture. The graphics, glyphs, tracks and effects are built at runtime. There are no sample libraries, external assets or network calls.

## Play

Run `love game` from this folder with LÖVE 11.5. The player guide is in [PLAY.txt](game/PLAY.txt). Press Enter, move with the arrows, hold Z to jump and use X to ring. Try Tab for the input demo. All six routes are available to audition with F2 and N at the title.

**A quick sound experiment**  
Open F5 while running. Stop and start again to hear the reed and low-pass filter respond. Dash in midair. Listen for the ring, then count to the next beat as the backing changes. Rescue a bird and listen for its answer during the second half of a bar. Press F2, then L. Try soloing Choir and drawing different steps. F8 records the complete sound, while F7 saves editable score data. F9 opens the results folder.

## lovevox implementation

The unmodified [upstream main snapshot](https://github.com/leastfraction/lovevox/tree/f8967c90145665570114cf389e0c4e443aeb415c) is vendored here. This is the v1.3 design layer through R6. The core still reports 1.2.0. SunVox Library 2.1.4d is included for Windows x64, Linux x64 and arm64, macOS x64 and arm64. The project uses LÖVE's LuaJIT FFI.

| Source | Why it is useful as an example |
| --- | --- |
| game/orchestra.lua | A single v1 data pack. The graph has 28 named modules plus Output. Seven buses cover the rhythm section, harmony, melody, birds, physical effects and bells. |
| game/audio.lua | D0 streaming output with a limiter and WAV tap, an offline path for repeatable recording, queue latency estimates, a four-bar automation loop and a D5 overlay. |
| game/score.lua | The D0b clock schedules notes with everyAhead and durationBeats. Independent RNG streams control the kit, ornaments, bird trills and answer walk. Routes use Euclidean percussion and scale-degree harmony. |
| game/sky.glsl | Six D1 shader targets. The data pack binds each dial to a uniform and to real SunVox controllers. |
| game/tape.lua | D0b pattern API for a new project slot cloned from the live graph. The application code makes no raw SunVox API calls. The MIDI writer produces a conductor, eight instrument tracks and a dial track. |
| game/ui.lua | Music Box runs on the same project and clock as the game. It reads controller values, bus levels, ducking and module scopes. |
| game/map.lua and game/routes.lua | Hand-arranged routes assembled from authored sections. All three birds on a route have specific placements. A new run changes the musical seed. |
| game/play.lua and game/pilot.lua | Fixed 120 Hz physics, variable jump, input buffering, coyote time, moving supports, stomps and dash. The demonstration feeds the same controls to the simulation. |
| game/ink.lua, cast.lua, world.lua and scenery.lua | Original pixel glyphs, sprite construction, foreground geometry, cached scrolling planes and animated landmarks. |

### The six dials

| MIDI CC on channel 16 | Dial | Sound | Picture |
| --- | --- | --- | --- |
| 20 | Eclipse | Glass FM index, echo feedback and pad pan. The bell also queues a change of mode and progression. | Sun to moon palette, star field and bridge phase |
| 21 | Rush | Movement opens the chord filter from 620 to 8,100 Hz and adds reed bass. | Saturation and speed lines |
| 22 | Lift | Height widens the hall mix and moves the bird part. | Sky lighting and sun height |
| 23 | Bloom | A triggered envelope adds bell reverb and brightens the tines. | Warm sky pulse and cue rings |
| 24 | Peril | Low health increases filter Q, thins the pad and changes harmony. | Red edges |
| 25 | Tide | A one-bar sine LFO moves hat pan and echo wet level. | Sky shimmer and motion of scenic details |

The handbell switches collision state immediately. Eclipse slews, and the score chooses its new scale on the next beat within the short scheduling lookahead. The playfield follows the estimated audible beat. Recordings and the pilot use a repeatable simulation timeline. The eight sliders under the route show the raw melody. A downbeat can be nudged towards a nearby chord tone, an answer can enter on an offbeat, and the end of a phrase can leave space for a fill.

The clock owns tracks 0–15. Clocked D2 cues have automatic tracks 16–31. The pack includes a round-robin step, pitch and pan variation, voice budgets, nested and delayed events, quantized cues, and visual emits. D3 follows the drum bus to dip bass and chords. Bell activity dips the chords and melody while carving the middle of the melody EQ. F3 shows the actual bus state and F4 reduces the overlay.

### Edit the orchestra while playing

Run the unpacked source. Press F6, edit the trusted local file `game/orchestra.lua`, then save. One useful experiment is changing the upper cutoff of Rush from 8100 to 1600. Run from a standstill again. The pack watcher waits for a stable edit. A validation failure displays a banner and retains the previous pack. Watch the console for paths and warnings. The graph and bus topology require a restart.

Keep the six named dials, shader names, bus names, cue names and score instruments in place. They are the game's interface. The exporter's automation columns are bound from the initial pack, so restart after changing which controllers are mapped. Use your own trusted files. A Lua data file can still run Lua code. The loader is not a security boundary.

### Recording details

The normal queue is 7 blocks of 480 stereo frames at 48 kHz. Software rendering with llvmpipe gets 11. `love game --buffers=10` overrides it, from 3 to 16. The queue size is only part of device latency. WAV recording taps post-limiter audio before the local listening volume. Offline film and album sessions use the same game callbacks and limiter curve. The score clock drives 16-sample render slices.

The L loop replays up to 64 stored sixteenths of the five movement and event controls. Tide stays live. F7 retains 128 sixteenths including the most recently scheduled step. Its SunVox track includes sampled controller motion. The MIDI CCs represent the dials themselves. Both are arrangements of the musical notes. The live WAV includes game cues, continuous DSP and mix dynamics. Stop recording before closing the game if you want to inspect the finished WAV immediately.

## Build and test

Python's standard library is enough for the game packages. Run `python build.py` for the portable and source archives. Supply the official [LÖVE 11.5 Windows x64 release](https://github.com/love2d/love/releases/download/11.5/love-11.5-win64.zip) as an additional argument for Windows.

```text
python build.py love-11.5-win64.zip
love game --check
love game --live
love dist/Bellhop.love --check
```

The two checks use the separate BellhopChecks identity. The first runs 72 input simulations, 18 local bird-approach searches, assist and air-dash tests, checkpoint and save checks, mix and pack checks, an export/reload, and a held-track regression inspired by Upbeat. The second exercises LÖVE's live queue, overlay, pause/resume and tap. It reports blocks, underruns, estimated playback seconds and depth. The manual checks use the actual SunVox engine and can run with a null audio device.

### Rebuild the optional extras

Run these in order. `SAVE` means the game's LÖVE save folder, opened with F9. The movie needs roughly 730 MB of temporary space. Performance commands overwrite their own prior render files inside film and album. Python tools for the extras need FFmpeg. The studio tool also uses NumPy and mido.

```text
love game --movie
python tools/film.py SAVE/film dist/Bellhop-Gameplay.mp4
love game --album
love game --stems
python tools/studio.py SAVE/album dist
```

## Licence

This game (its code, music, SunVox patches, art and text) is licensed under [Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International (CC BY-NC-SA 4.0)](https://creativecommons.org/licenses/by-nc-sa/4.0/). See [LICENSE](LICENSE). Commercial use is not permitted. The platformer, pack, MIDI writer and game tools are separate from the vendored upstream code. The vendored lovevox copy stays MIT; its MIT terms and all required notices are included in [licenses](game/licenses/). `build.py` puts this `LICENSE` into the packages it builds.

Powered by SunVox (modular synth & tracker)  
Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru  
lovevox by Jason Donnelly, leastfraction.
