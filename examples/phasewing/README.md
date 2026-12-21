# Phasewing · Arcade Theremin

> **In the lovevox repository:** `examples/phasewing/`. From the repo root, run `love examples/phasewing/game` (checks: `love examples/phasewing/game --check` and `--live-check`). Phasewing was built on lovevox v1.2 and keeps its own vendored v1.2 copy of `sunvox.lua` and `sunvox/`, unchanged apart from the repository library lookup below. This folder does not include its own copy of the native SunVox libraries. Its copy of `sunvox.lua` also looks for the repository's `libs/` two or three folders above the game, so it runs straight from a checkout. `build.py` copies the five desktop libraries from the repository's `libs/` into the packages it builds.

Fly a mechanical luna moth through a piece of music. Altitude is a note, the
causeway is a keyboard and your path becomes a second player one bar later.

## Start

Run `love game` with [LÖVE 11.5](https://love2d.org/) and LuaJIT. The game
uses [lovevox](https://github.com/leastfraction/lovevox) and the bundled
native SunVox Library. It runs offline. All sprites, instruments, level
geometry, music and effects are generated in the game. You can play without
the Studio folder.

Press **Enter** at the title, hold **Space** and fly one lane right and one
step up to meet the first gold note. **Tab** flies an automatic demonstration.
**F1** opens the field guide. See [the flight manual](game/FLIGHT-MANUAL.txt)
for the rest. All flight commands can be learned on the first movement.

The other half of the game is **Soundcheck**. Press **M** to isolate the moth,
then **L** to arm the two-bar loop. Once REC lights up, draw a phrase on the
pad. When PLAY lights up, improvise against the returning voice. Try **T** to
change tuning, **A** and **S** to bring in drums and bass, then **F2** to
watch all the oscillators and effects.

## Why this shape

The DOS version of Zaxxon moves in discrete steps. That control constraint
is the heart of this instrument. A vertical step moves between five selected
scale degrees and leaves the oscillator running during the bend. The
isometric shadow still tells you how high you're flying. A front view on
the left removes the ambiguity of trying to read an opening edge-on.

The PC port's long bright cyan surfaces made it difficult to track height.
Phasewing reserves the most luminous colours for useful information. **F4**
switches to a four-ink display with ordered stipple and magenta obstacles.
The transition from a fortified deck to open air survives as a musical
breakdown. Surviving early drones can rejoin the swarm. The gold tuning
forks restore your craft, so a recovery run doubles as a melodic detour.
The last opponent is a spinning mechanical bell that scores its attack
as a cross through one pitch and lane.

Research references include the [PC review and screenshots](https://www.old-games.com/download/3160/zaxxon),
[the DOS catalogue entry](https://dos.games/zaxxon) and a
[history of the arcade design](https://en.wikipedia.org/wiki/Zaxxon).
The designs, characters, layouts, score and art in this project are original.
The bitmap renderer and some audio and packaging helpers carry over from Skipjack.

## The instrument

`game/orchestra.lua` constructs two SunVox projects. The first contains
19 modules including Output. The second is reserved for game cues. The main
graph can be saved independently, so explosions never turn into notes in
the editable arrangement.

| lovevox feature | Where to hear or see it |
| --- | --- |
| Graph builder and named controllers | Silk and Edge feed Breath → Prism → Halo → Sky. Open F2 in Soundcheck to inspect the real connections. |
| clock | The audio renderer advances by 480 stereo frames at 48 kHz. Flight, gates, projectiles, meter, wingbeats, looper and score all use that beat coordinate. |
| music | Diatonic chords, five playable degrees per movement, ratio tuning and nearest 19-EDO steps. Glide spans the lowest to highest selected pitch. |
| rhythm | Euclidean hat voice, swing and seeded bass, bell and pulse patterns. Danger increases hat density. |
| rng | Independent streams for architecture, music, debris and boss positions. A bounded random walk builds a melodic contour. |
| snapshot | Glass and Nebula are captured on the running graph. The game blends them as conditions change. Brackets control the blend in Soundcheck. |
| units | Cutoffs in Hz and gesture gain ramps in dB. |
| noteFreq and bend | Two sustained oscillators with vibrato and a slightly stretched octave. The recorded loop plays back on a third oscillator an octave lower. |
| define, trigger and controller pulses | Musical feedback for a gate, phase shield, pickup, impact and stage clear. |
| Project inspector and raw FFI | Module routing and individual 256-sample scope taps. Tracker export creates named patterns and writes events under a lock. |

The audio model uses SunVox's offline render API as a live generator. A short
LÖVE QueueableSource feeds the stereo PCM to the device. **F8** writes this
same post-limiter stream as a WAV. No microphone, MIDI port or external audio
server is involved. Actual output latency depends on the playback device.

### Feedback between flight and music

At the start of a beat the last note in the same slot of the previous bar
sounds as a bell. If your chain is at least four, that memory also shoots
from the old position on beats when you fired. A gold gate freezes the four
notes into a rising and falling eighth-note figure until the next gold gate.
The state of the flight thus changes the pitches in the arrangement as
well as its density, effects and tempo.

With two or fewer hull points the next bar takes the tempo up 10 BPM, the
hats tighten and the filter and room darken. Open sky subtracts 4 BPM and
thins out the kick. The last opponent adds 8 BPM. These changes use musical
boundaries, so a shift in tempo changes the time you have left to react.

### Exports

`game/pressing.lua` clones the live graph into a temporary slot. It builds
eight bars of tracker data at 8 lines per beat and a separate type-1 MIDI
file at 480 PPQ. The tracker reconstructs the two held gestures at sixteenth
note resolution. MIDI samples them 24 times per beat, transmitting pitch
wheel, pan, expression and a two-semitone bend-range RPN on independent
channels. The game implements the MIDI writer in Lua. The six exports in
[Studio](Studio/NOTES.txt) are examples.

Both editable formats take the current tempo. Neither reproduces every
controller change or the separate effects project. F8 captures the rendered
performance, including tempo automation. F9 opens the save directory.

## Where to change things

| File in game/ | Responsibility |
| --- | --- |
| charts.lua | Roots, degrees, progressions, drum accents and stage lengths |
| flight.lua | Seeded construction, pilot, collisions, bar memory, rewards, boss |
| orchestra.lua | Synth graphs, performance, song generator, queue, recorder |
| studio.lua and patchbay.lua | Gesture looper, tunings, scope inspector |
| pressing.lua | Native tracker and MIDI exports |
| pixel.lua, art.lua, marquee.lua | Software pixel rasterizer, fonts, sprite geometry, title |
| view.lua and interface.lua | Isometric projection, combat HUD, menus and guide |
| main.lua and app.lua | LÖVE callbacks, controls, settings, checkpoints and modes |

## Build and verify

From the extracted source folder, use Python 3 for packaging.

```sh
python build.py
python build.py --windows /path/to/love-11.5-win64
love game --check
love game --live-check
```

The first command builds the portable .love. For the second command, pass
the unpacked official Windows 64-bit LÖVE runtime. The Windows package fuses
the game with love.exe and places the SunVox DLL under libs/windows/x64.
The portable package includes Windows x64 and Linux and macOS x64/ARM64
libraries. macOS may require local permission to load a downloaded dylib.

The two test commands use the separate phasewing-test identity. The first
runs 105 pilot simulations and exercises the actual native renderer,
snapshots, scope signals, WAV recording, SunVox reload and playback, loss,
retry, stage progression and credits. The second pumps a live queue, pauses,
resumes, switches to Soundcheck and checks for a sustained voice. The
release was exercised with LÖVE 11.5 on Linux x64 with software rendering
and an OpenAL null output. The Windows PE files and DLL imports were
checked and the same fused payload ran under Linux. Native Windows, macOS,
physical sound hardware and gamepads remain untested.

For the optional production capture, run `love game --reel` from source.
Allow at least 2 GB in the LÖVE save folder. Copy the resulting
phasewing-test/reel directory to work/reel in this project. Run
`python tools/assemble.py` with FFmpeg and NumPy installed to make the
50 fps video under dist after building. `python tools/studio.py` writes
the six FLACs under work/album and updates the Studio files. The optional
`tools/midicheck.py` accepts MIDI filenames and uses mido to verify track
lengths, expression and note pairing.

## Dependencies and notices

This game (its code, music, SunVox patches, art and text) is licensed under
[Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International
(CC BY-NC-SA 4.0)](https://creativecommons.org/licenses/by-nc-sa/4.0/). See
[LICENSE](LICENSE). Commercial use is not permitted. The vendored lovevox
copy in `game/` stays MIT, and `build.py` puts this `LICENSE` into the
packages it builds.

The bundled lovevox binding, six helper files and required native libraries
come from [leastfraction/lovevox at e8b15d4](https://github.com/leastfraction/lovevox/tree/e8b15d4346df1ee8dc78009f414681f90413e624).
See [LOVEVOX-LICENSE.txt](game/LOVEVOX-LICENSE.txt) and the accompanying
[licence directory](game/licenses/README.txt). Keep the entire directory
with redistributions. The Windows release also includes LÖVE's notices.

Powered by SunVox (modular synth & tracker)  
Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru
