# UPBEAT · Rooftop Rave

> **In the lovevox repository:** `examples/upbeat/` (Upbeat 2.0). From the repo root, run `love examples/upbeat/game` (checks: `love examples/upbeat/game --check` and `--live-check`). Upbeat was built on lovevox v1.2 and keeps its own vendored v1.2 copy of `sunvox.lua` and `sunvox/`, unchanged apart from the repository library lookup below. This folder does not include its own copy of the native SunVox libraries. Its copy of `sunvox.lua` also looks for the repository's `libs/` two or three folders above the game, so it runs straight from a checkout. `build.py` copies the five desktop libraries from the repository's `libs/` into the packages it builds.

A headphone-wearing cat, 96 fire escapes and a rave that you build by jumping.
There are no enemies, lives or kill planes. Your record is an air jump, a
way to rescue a miss and the instrument for a rhythm bonus. Use it near the
kick to get a second bounce. Landing refills your discs.

## Start

Use [LÖVE 11.5](https://love2d.org/) with LuaJIT. Run `love game` from this
folder. The Windows build can also run as a standalone extracted folder.
Press Enter, move right and hold Space to jump to the first cassette.
Release and tap again in the air. Press F1 for help or see
[the complete controls](game/PLAY.txt). Tab from the title runs the pilot.

The title screen also offers **MixTower**. Click a few windows, mute the
kick and change the two lead voices. The rooftop opens this same sequencer
with your last live mix and cassette notes still playing. F7 writes tracker
and MIDI arrangements. F8 starts and stops a WAV. F9 opens the save folder.

The project runs locally. The Studio files and tools are optional. The
game draws its own 360 × 360 pixels, procedurally generates the district
layouts and synthesizes the music and movement cues as you play.

## From one input to a whole run

The design borrows the idea of building an arcade game around one versatile
action from [Downwell](https://store.steampowered.com/app/360740/Downwell/)
and [Ojiro Fumoto's design talk](https://www.gamedeveloper.com/design/video-designing-i-downwell-i-around-one-key-mechanic).
UPBEAT's action is to scratch a record underfoot. The best moment to use it
depends on your height, how far you are from the next platform and where the
kick falls. The bonus only works once in an airborne sequence. You can save
a disc for a recovery or spend it for speed. The city and its cast are
original, including both pixel fonts and the title illustration.

## Version 1.0.1

The rooftop audience dances as you approach. Landing triggers a wave from
your position, confetti cannons and two bars of celebration. Enter skips to
the results. A second Enter opens MixTower. The win saves on landing.

The Scratch sweep now owns track 30 until it sends an explicit note-off.
One integer counter drives the bends and release across 59 audio blocks.
Starting another fall or changing songs also releases the old sweep.
The regression tests mute the music and inspect the rendered stereo
samples because the old stuck saw could outlive its Lua track record.
The bundled lovevox files and save format are unchanged.

The tower has separate values for feet, last landing, high water mark and
last completed deck. This separation matters. Falling changes your view,
score and audible mix. It cannot trap you at a checkpoint or make a
previously unlocked musical part disappear. A full drop can pass straight
through a deck. When you resume from disk you start at the last saved deck.

| Floors | District | New layers | Tempo after the next bar |
| --- | --- | --- | --- |
| 0–15 | Static Alley | Kick, hats | 114 |
| 16–31 | Laundry Line | Bass, clap | 118 |
| 32–47 | Night Market | Keys, conga | 122 |
| 48–63 | Sky Garden | Arp, dust | 126 |
| 64–79 | Radio City | Lead, break | 130 |
| 80–95 | First Light | Halo, bells | 134 |
| 96 | Rooftop Rave | Crowd | 138 |

The tape is a separate monophonic, 16-step melody. There are four pickups
per district. The last two districts can overwrite steps from the first
two. The roof reward is a performance you can edit. Try collecting all 24
on one run, then try for a clean climb or a faster finish on the same seed.

## Audio implementation

The game uses the bundled [lovevox](https://github.com/leastfraction/lovevox)
binding directly. There are no audio tracks to stream. The module graph
is built in Lua. The music slot has 21 sound sources plus the Dub echo,
Hall reverb and Club filter. The second slot handles jumps, steps, impacts,
scratches and menus. It stays independent of the tracker export.

| lovevox component | What to listen or look for |
| --- | --- |
| clock | Sixteenth-note scheduling, turns of the bar and tempo lifts |
| rhythm | Euclidean hats, shuffled voice, bass, chord, arp and hook masks |
| music | Scale degrees for chords, cassette notes and pitched cues |
| rng | Separate seeded streams for melody, tape, layout and particles |
| snapshot | Bright and distant effect states, morphed on slips or with brackets |
| units | Filter targets in hertz, including acid bass articulation |
| Native project API | Graph creation, event definitions, bends, project cloning and serialization |
| Raw SunVox API | Clock and instrumental patterns in the tracker copy |

The renderer makes 480 stereo frames per 10 ms tick at 48 kHz. Five short
buffers feed a LÖVE QueueableSource. World ticks use that same clock. A
synthetic clock keeps the platforming playable if audio is unavailable.
The HUD scope uses actual mixed samples. The channel meters show note
activity. The game stores a rolling event log for F7 and streams longer
takes directly to disk for F8. The tracker and MIDI exports use the current
BPM, repeat short takes and omit the SFX bus. For an exact account of a
slip or a filter movement, use the WAV.

## Source map

| Under game/ | Responsibility |
| --- | --- |
| main.lua, app.lua | Device input, modes, pause, demo and recording commands |
| profile.lua | Bounded integer save data, checkpoint and saved sequence |
| charts.lua, tower.lua, pilot.lua | Rules, procedural platforms, collisions and autonomous player |
| sound.lua, pressing.lua | Synths, clock, score, audio output and export |
| mix.lua | Playable window sequencer, mute groups and patch changes |
| pixel.lua, inks.lua | Bitmap fonts, CPU rasterizer, palettes and two-scale glow |
| cat.lua, city.lua | Character animation, stage portrait, parallax and district scenery |
| view.lua, interface.lua | In-game drawing, HUD, guide, record selection and title |
| tests/check.lua, tests/reel.lua | Verification and optional audio/video capture |

## Rebuild and test

From the extracted source root, use Python 3 with the standard library for
packaging. The Windows option takes the unpacked official x64 LÖVE runtime.

```sh
python build.py
python build.py --windows /path/to/love-11.5-win64
love game --check
love game --live-check
```

The portable archive includes native Windows x64, Linux x64 and ARM64, and
macOS x64 and ARM64 libraries. The OS must allow loading the native library.
The Windows build places the DLL in libs/windows/x64 beside the fused
executable. The test commands select a separate upbeat-test save identity.

The tests cover 108 simulated climbs, ordinary keyboard jumps, an on-beat
refund, an intentional 95-floor fall, a lift and recovery, all five decks,
the rooftop, persistence, sequencer editing, WAV headers, SunVox reload
and playback, MIDI creation and the live PCM queue. The release ran in
LÖVE 11.5 on Linux x64 with software graphics and an OpenAL null output.
The Windows executable and DLL imports were checked and the exact same
game payload was fused with LÖVE for Linux and tested. Native Windows,
macOS, physical controllers and speakers were not tested.

## Reproduce the optional recordings

1. Run `love game --reel` from source with at least 2 GB free. Copy the
   generated upbeat-test/reel folder to work/reel in this project. Copy
   its .sunvox and .mid files into Studio if regenerating the examples.
2. Run `python tools/assemble.py` with NumPy and FFmpeg available and
   the dist folder created. It edits the captured 50 fps frames and the
   same audio buffer that drove the simulation. The preview cuts between
   sections. The uninterrupted audio is in the separate Studio ZIP.
3. For stem rendering, make a temporary LÖVE folder containing the
   game/sunvox.lua, game/sunvox, game/libs and Studio entries. Copy
   tools/print-stems.lua to main.lua there and run the folder in LÖVE.
   Copy the resulting upbeat-mastering/stems directory to work/stems.
4. Run `python tools/studio.py` for the recordings and REAPER project
   in work/album. Use `python tools/verify-mix.py` for file, item and
   timing checks. These need NumPy, FFmpeg and FFprobe. The optional
   `python tools/midicheck.py Studio/*.mid` uses mido.

## Dependencies and notices

This game (its code, music, SunVox patches, art and text) is licensed under
[Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International
(CC BY-NC-SA 4.0)](https://creativecommons.org/licenses/by-nc-sa/4.0/). See
[LICENSE](LICENSE). Commercial use is not permitted. The vendored lovevox
copy in `game/` stays MIT, and `build.py` puts this `LICENSE` into the
packages it builds.

The binding, six helper modules, native libraries and their notices are from
[leastfraction/lovevox at e8b15d4](https://github.com/leastfraction/lovevox/tree/e8b15d4346df1ee8dc78009f414681f90413e624).
See [the lovevox licence](game/LOVEVOX-LICENSE.txt) and the complete
[SunVox notices](game/licenses/README.txt). Keep the licence files with any
redistribution. The standalone Windows package includes LÖVE's notices.

Powered by SunVox (modular synth & tracker)  
Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru
