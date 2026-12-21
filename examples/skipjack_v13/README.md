# Skipjack / Pirate Radio

A short, single-player arcade campaign for LÖVE 11.5 and LuaJIT.
Five stages, 200 reproducible FM settings, a harder encore circuit, two
display modes, and an in-game recording and score export system.

Run `love examples/skipjack_v13` from the repository root (or `love .` in
this directory). On Windows you can drop `examples/skipjack_v13` onto
`love.exe`. Press `F3` in game to toggle the D5 debug overlay. No package manager, network or external
SunVox installation is needed. Choose New Broadcast, then launch with
Enter. The title-screen Tab demo is a useful way to see the controls.

Read [the flight manual](game/PILOT.txt) for weapons, movement, radar,
scoring, saves, recording, MIDI and gamepad controls. See [design
notes](game/DESIGN.md) for the DOS research and visual references.

## Soundtrack

[98.4-FM](98.4-FM/) has all five stage arrangements from the default
frequency, each exported by the game as an eight-bar SunVox project and
a type-1 MIDI file. These are optional listening and editing copies.
The game synthesizes its own audio from Lua. Try other frequencies in
Mixing Desk, toggle parts with 1 through 6 and use F7 to make new pairs.
F8 records a live take, including dynamic changes. F9 opens the folder.

| Stage | Song | Mode | BPM |
| --- | --- | --- | ---: |
| Glass Strait | Wave Runner | D Dorian | 104 |
| The Kelp Beds | Ghost Net | A minor | 112 |
| Needle Sound | Mirror Salt | E Mixolydian | 116 |
| Black Rain | Squall Line | C Phrygian | 124 |
| The Null Sea | Last Light | D harmonic minor | 130 |

The rhythm section and carrier start each stage. Recovered instruments
join on their next musical events. Diving closes a low-pass filter,
while two hull points or fewer adds 16 BPM and a second heartbeat.
The final encounter adds a further 8 BPM. The beat window for a free
reload spans 0.18 beats to either side. It is optional for parries.

## Source map

| File in game/ | Purpose |
| --- | --- |
| main.lua, conf.lua | LÖVE callbacks, desktop window and input |
| bridge.lua, profile.lua | Menus, stage transitions, save and playback state |
| flight.lua, charts.lua | 120 Hz simulation, actors, seeded routes and refits |
| autopilot.lua | Title demo and integration-test controls |
| pixel.lua, coast.lua | 480 by 270 rasterizer, fonts, palettes and scenery |
| cover.lua, sprites.lua | Procedural title art, ship, masts, trawler and enemies |
| ocean.lua, menu.lua | Game view, radar, interface and mixing desk |
| radio.lua | Two live SunVox graphs, clock, harmony, SFX and WAV writer |
| pressing.lua | MIDI writer and native tracker arrangement export |
| audio_pack.lua | D4 data packs for the FX and music graphs |
| (repo root) sunvox.lua, sunvox/ | Shared lovevox library and v1.3 helpers (staged by build.py) |
| (repo root) libs/, licenses/ | Native SunVox libraries and notices (staged by build.py) |

## Technical notes

* This is the lovevox v1.3 port using `sunvox.output`, `sunvox.macros`,
  `sunvox.cues`, `sunvox.buses`, `sunvox.pack`, and `sunvox.overlay`
  from the parent repository checkout. `build.py` stages `sunvox.lua`,
  `sunvox/`, the five desktop native libraries from `libs/`, and current
  notices into a self-contained `Skipjack.love`.
  The five included SunVox 2.1.4d binaries match the repository's SHA-256 list.
  The portable build includes Windows x64, Linux x64 and arm64, and
  macOS x64 and arm64. Operating system policy and the installed LÖVE
  runtime can affect loading native libraries.
* The sound engine uses the single-threaded offline API to render live
  480-frame stereo blocks. A LÖVE QueueableSource sends these to the
  sound card. This keeps the tape and the output on one sample clock.
  Project one contains the effects. Project two contains the instruments,
  echo, reverb and filter. Mixing Desk F7 clones the graph in a temporary
  slot before writing patterns. It preserves the playing song's RNG state.
* The ship's trajectory marker and its bombs use the same equation. The
  direct-fire weapon has a limited steering cone. Input is sampled per
  frame, while the simulation advances in steps of 1/120 second. Trials
  with the same dial reproduce the level and musical starting material.
  Real-time player actions and effects will vary.
* Artwork and fonts are drawn into a small RGBA image and uploaded once
  per frame. F4 removes most scenery and maps the remaining inks to black,
  cyan, magenta and white. The CGA option retains widescreen coordinates.
* The profile is plain data under the LÖVE identity `skipjack-radio`.
  The game reads numeric fields only. Volume sliders and display options
  persist. The M key affects monitoring in the current session.

## Rebuild

Run `python build.py` with Python 3.9 or later for the desktop .love file.
For the Windows distribution, unpack the [official LÖVE 11.5 Windows x64
ZIP](https://github.com/love2d/love/releases/tag/11.5) and pass its directory.

```sh
python build.py --windows /path/to/love-11.5-win64
```

The script writes to dist/. It uses the standard LÖVE fused executable
format. The Windows DLL lives at libs/windows/x64/sunvox.dll beside the
executable. Keep the folder together. The .love archive contains native
libraries for all the listed platforms. lovevox copies the matching one
to the LÖVE save directory on first launch.

## Run the checks

```sh
love game --check
love game --live-check
```

The checks use a separate `skipjack-test` identity. The first writes
screenshots, a one-second WAV and sample arrangements there, verifies
tracker playback and campaign transitions, checks 1,000 charts, and
flies complete routes under simulated inputs. The second exercises the
live audio queue. A Linux headless run can use the SDL offscreen video
driver, Mesa software OpenGL and the OpenAL null audio driver.

The optional source-only `--reel` argument performs a complete scripted
run, writing uncompressed 480 by 270 RGBA at 50 fps and stereo 48 kHz
signed 16-bit PCM in a new test folder. Allow at least 6 GB of free
space for this developer capture. The capture script is omitted from
the release archives built by build.py.

## Licence

This game (its code, music, SunVox patches, art and text) is licensed under
[Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International
(CC BY-NC-SA 4.0)](https://creativecommons.org/licenses/by-nc-sa/4.0/). See
[LICENSE](LICENSE). Commercial use is not permitted. This port runs on the repository's own lovevox (`sunvox.lua`, `sunvox/` at the root), which stays MIT.
`build.py` puts this `LICENSE` into the packages it builds.

## Credits

LÖVE 11.5 by the LÖVE Development Team. lovevox by Jason Donnelly,
including portions of moonvox. See [the binding's MIT notice](game/LOVEVOX-LICENSE.txt)
and [the native library notices](game/licenses/).

Powered by SunVox (modular synth & tracker)  
Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru

## Release verification

The Linux x64 test used the official LÖVE 11.5 runtime, Mesa's offscreen
renderer and an OpenAL null device. The folder project, portable .love
archive and a Linux fused executable with an external native library all
passed the checks. The pilot finished all five stages on 88.0, 92.3, 98.4,
101.7 and 107.9 FM in each difficulty. A further 98.4 FM flight used just
the gun for direct attacks. Layout assertions covered 200 frequencies
times five stages. These are automated runs.

The tracker tests reopened projects with the SunVox library and checked
duration, tempo and playback. The five supplied MIDI files were also
parsed independently to check tracks, note pairs and duration. The video
is edited from game-rendered frames and the corresponding digital mix.

The Windows build contains the official x64 runtime. Its PE architecture,
DLL dependencies, fused game data and native SunVox exports were checked.
Windows and macOS execution, a physical controller and listening through
a physical sound device were outside this test environment.
