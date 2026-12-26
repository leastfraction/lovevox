# Changelog

## Unreleased

- Workbench (v2.0, W3 + W5): macros, cues and scenes can be edited in the inspector. A macro's name in the right panel opens its value, smoothing and target from, to and curve, and "Keep live value" stores the fader's current position. A cue's quant, chance and cooldown can be changed, and its steps added, removed, reordered and edited. Scenes and presets can be captured from the current sound, renamed, deleted, and their stored controller values edited; a preset is a snapshot of one module. Text fields commit on Enter or when focus leaves. Edits are written into the pack file in place, so comments, spacing and key order stay. Ctrl+S saves: the previous file is kept as `<pack>.bak`, the new text is checked before it replaces the pack, a save is refused if the file changed on disk, and the bundled sample is read-only. Ctrl+Z undoes and Ctrl+Y or Ctrl+Shift+Z redoes. Every edit is appended to a command log beside the pack (`<pack>.commands.log`).
- Workbench (v2.0, W1 + W2): a new `workbench/` app, run with `love workbench`. It opens a pack by drag-and-drop, a command-line path, or its bundled `sample_pack.lua`, and browses the source, elements, cues and scenes. Elements can be auditioned with note, velocity, duration, bend, rapid-fire and test jitter, and the audition pad plays single notes. Cues can be fired, macros move live, scenes recall snapshots, and sources list their modules and pattern mutes. The bottom strip shows transport, the scope and spectrum, and the event log.
- Workbench fixes: hovering a slider no longer crashes, buttons such as the octave controls now respond when clicked, and the audition pad lets go of its key when the mouse is released.
- Workbench fix: auditioning an element pitched by a degree and a scale, such as the sample pack's chime, no longer fails with "scale must be a sunvox.music scale".
- Docs: the README is now an overview with the title screens of the four demo games, and the detailed function descriptions, example descriptions, controller and timing table, gotchas and test details moved to [GUIDE.md](GUIDE.md). The README keeps a short list of gotchas.

## 1.4.0

- `sunvox.VERSION` is now `1.4.0`.
- Demo game: Aurelia, attached to the v1.4.0 release. It was made before the R7–R9 reliability repairs and vendors its own copy of the library from before those repairs.
- Deferred: LV51.

- v1.4 review fixes, R9 radio/key, space, mixer, docs and CI:
  - Radio (LV32): a station supplies a key only while the radio is on, the tuning is inside that station's band, and the settled clarity belongs to that station. Tuning into static no longer publishes the unheard station's key.
  - Key following (LV33): each update chooses one key. A clear station wins, then the room, then the radio fallback, then the current key holds.
  - Key following (LV45): a scheduled key remembers who scheduled it. Detaching or replacing that follower cancels its unplayed change. A key the game scheduled itself stays.
  - Key following (LV46): `am:getKeyAt(beat)` and `am:getScaleAt(beat, octave)` report the key planned for a future beat. `am:getKey()` stays the key sounding now.
  - Space (LV37): graph edits are validated before the old edge is removed.
  - Space (LV38): a carried emitter is heard relative to the listener inside the space model.
  - Space (LV44): redirecting a room transition continues from the heard mixture. `interrupt = "snap"` keeps the old snap back to the nearer endpoint.
  - Mixer (LV39): a closed slot is ignored for solo, and `addSlot` refuses a project that is already closed.
  - Mixer (LV40): the equal-power rule is documented as holding when the incoming side starts silent. The fade law is unchanged.
  - Docs (D04, D05): the `sunvox.lua` header matches `sunvox.VERSION` (1.3.0), the in-repo roadmap lists the v1.4 milestones, and the README has a controller and timing table.
  - CI (C05, C06, C07): a required real-time job runs against a virtual audio sink, Adaptive Bench and Three Rooms are smoked in both modes, and Three Rooms releases the projects and clocks it created.
  - Example: `examples/r9_world/`.


- v1.4 review fixes, R8 voices and controller semantics:
  - Voices (LV28): a release retires a voice only after its note-off is accepted. A refused manual `release` returns `nil, err` and keeps the handle and slot. A refused timed or bulk release keeps the voice and retries on later updates, up to 8 times. A steal whose victim cannot be released plays nothing.
  - Voices (LV29): a slot stays reserved while a steal or release is in progress. A play nested in `onSteal` or `onRelease` takes another free slot and fails with `nil, "voice budget full"` if none is free. Callbacks run after the slot state is settled, and a callback error is reported after the bookkeeping is consistent.
  - Voices (LV30): handles are bound to the note occurrence they started. After `allNotesOff`, `silence`, `close`, or an accepted replacement on the same track, the handle is stale and does not send a note-off that could cut the replacement.
  - Voices (LV31): a controller name passed to `voice:ctl` is refused with `nil, err` and sends nothing, because a controller event on a track changes the module for every note on it. A raw 0xCCEE number remains available. Use `proj:ctl` for a module-wide change.
  - Controllers (LV34): roaming clarity and static targets keep `scaled = "norm"`, interpolate in that domain, and convert to real units once.
  - Controllers (LV35): adaptive, mutate, space and roaming remember a controller value only after the write is accepted, and retry a refused write on later updates, including after a swap has finished, up to 8 times.
  - Space (LV36): replacing an emitter target clears the cached write, so the new destination gets its first write even when the value is unchanged.
  - Controllers (LV42): ranges are compiled in the declared unit. A dB gain treats 0 as silence and full gain as unity (0 dB) unless an endpoint is given. Space no longer applies real-unit defaults to unit targets.
  - Controllers (LV43): an unknown unit is rejected before a layer, swap or param name is stored, and a failed first write rolls the registration back so the id can be retried.
  - Controllers (LV50): an omitted `ctl` on an adaptive layer or mutate swap selects the controller named Volume, and registration fails if the module has none. An explicit `ctl = 1` still means controller 1.
  - Example: `examples/r8_voices/`.

- v1.4 review fixes, R7 core reliability:
  - PCM (LV48): `sunvox.audioCallback` checks stereo capacity in the session's sample format, so float32 stereo needs 8 bytes per frame. `signals:push` bounds sized arrays and `SoundData` by their real size, matches float and int16 element types exactly, and rejects incomplete Lua stereo pairs. Raw pointers stay caller-sized.
  - Signals (LV41): normalized band and spectrum readings are clamped to 0..1. Raw magnitudes, onset detection and dB levels are unchanged.
  - Clock (LV26): each note occurrence has its own identity, and the project tracks the note the engine last started on each track separately from notes that are only planned. An automatic release or retry is sent only while it belongs to that sounding note. Cancelling a planned attack also drops its paired release.
  - Clock (LV27): `duration = 0` stays accepted. A zero-length note, including one shorter than a sample, sends neither its attack nor its release, while its callback and controller write still run once.
  - Clock (LV49): `clock:stop()` releases durationless notes this clock started, and drops a recorded durationless attack that has not reached the engine yet, so it cannot start after stop. Cancelling a planned durationless note frees its track reservation.
  - Clock (LV52): a bare function action that throws is consumed, or a repeating one advances, so its side effects are not replayed. The error is still reported.
  - Clock (LV53): a refused timestamp no longer sends the event unstamped. The clock reports the slot and operation and retries the event. An automatic note-off whose timestamp fails is sent immediately, and that fallback is reported.
  - Packs (LV47): reload validates duck definitions before changing live ducks. A rejected reload leaves the existing duck enabled, and rollback restores an in-progress fade without calling `setGain`.

- v1.4 E7 + P3 Slot mixer and Three rooms proof of concept:
  - New `sunvox/mixer.lua` (`require("sunvox.mixer")`): mixes several SunVox slots (`Project` instances) through SunVox's native per-slot `sv_volume` (`proj:volume`), with no double rendering in native playback or D0 `sunvox/output.lua`. `addSlot` (gain, dB, mute, solo, `maxVolume` ceiling; refuses duplicate ids or projects), `removeSlot`, `getSlot`, `listSlots`, `setGain` / `setDb` / `getGain` / `getEffectiveGain`, master gain, `setMute` / `setSolo` with `sunvox/buses.lua` semantics, `fadeTo` (linear default, `equal_power` option), `crossfade` (equal-power default, `linear` option, `target`), `update(dt)`, and `getTelemetry()`.
  - New optional read-only `mixer` section in `sunvox/overlay.lua`.
  - New `examples/three_rooms/`: the v1.4 proof of concept combining signals, space, voices, roaming, adaptive, mutate and the slot mixer over D0 output.
- v1.4 E5 + E6 Adaptive music, swaps and bounded mutation:
  - New `sunvox/adaptive.lua` (`require("sunvox.adaptive")`): named states and crossfaded layers, immediate or `sunvox/clock`-quantized (`"beat"` / `"bar"`) state switching with generation-guarded pending replacement, cue/callback stingers, musical key parsing via `sunvox/music` (`parseKey`, `setKey`, `getScale`) with deduplicated `onKeyChange`, `followRadio` with opt-in `thinWithRadio` layer ducking and station key following, `followSpace`, and `getTelemetry()`.
  - New `sunvox/mutate.lua` (`require("sunvox.mutate")`): crossfaded sub-graph swaps (`addSwap`, `swapTo`) using equal-power (`cos`/`sin`, default) or `linear` curves with smooth mid-fade retargeting; deterministic, strictly bounded seeded parameter mutation (`addParam`, `mutate`, `resetParams`) under `sunvox/rng`; and the `drift` dial (`0..1`) with two-way `sunvox/macros` sync, continuous seeded walks, and `addDriftTarget` for lockstep audio/visual drift.
  - New optional read-only `adaptive` and `mutate` sections in `sunvox/overlay.lua`. Example: `examples/adaptive_bench/`.
- v1.4 E4 Roaming and carried emitters + voice manager: new `sunvox/voices.lua` (`require("sunvox.voices")`). A manager owns a set of SunVox tracks (`maxVoices`, `tracks` list or range) and plays notes with global and per-group polyphony caps (`groups`, `setGroup`) and steal policies `lowest_priority` (default; refuses when every candidate outranks the new voice), `oldest`, `quietest` and `none` (`nil, "voice budget full"`), with per-call overrides. Timed `duration` or `durationBeats` (with a clock) releases on `update(dt)`; `releaseGroup`, `releaseTag`, `releaseAll`; `onSteal` / `onRelease` callbacks; `getTelemetry()`. Stale-safe voice handles (closes backlog s): `release`, `bend`, `ctl` and `setPriority` return `false, "stale voice"` once the voice was released or stolen, and never touch the voice that took the track.
- v1.4 E4: new `sunvox/roaming.lua` (`require("sunvox.roaming")`), built on `sunvox/space.lua`. Roaming characters backed by space emitters: `moveCharacter` to a node (graph, optional transit time) or to x, y (plane, by speed or duration), `setPath` waypoint patrols (loop, pingpong), smoothed `presence` from spatial audibility with an optional `presenceMacro`, and motifs (cue name, note phrase through `sunvox.voices`, or callback) on `arrive`, `approach` or `triggerMotif`, gated by `motifCooldown`. Carried emitters follow the listener; the carried radio tunes `stations` (`freq`, `key`, `bandwidth`) and computes `signal_clarity = reception * tuningMatch` (0 when off) and `static`, drives macros, SunVox controllers or `onUpdate`, and reports the tuned station's `key` while clear. `getTelemetry()`; new optional read-only `voices` and `roaming` sections of the debug overlay. Example: `examples/roaming_bench/`.
- v1.4 E2 + E3 Space model, zones and emitters: new `sunvox/space.lua` (`require("sunvox.space")`). Graph spaces (nodes with `reverb`, `damping`, `reception`, `key`; exits with `bleed`, `muffle`, `fade`, `pan`; muffled neighbour bleed over `maxHops`; `moveTo` crossfades; live dream rewiring) and plane spaces (2D listener and emitters, linear/inverse/exp distance rolloff, stereo pan, distance muffle, rectangle/circle/polygon zones with feather and priority). Aseprite slice placement (`loadAsepriteSlices`, JSON text or table), seeded scatter with `sunvox/rng.lua`, and virtual emitters under a voice budget (`priority`, audibility, id ranking; `setBudget`). Emitters drive SunVox gain, pan and muffle controllers and/or call `onUpdate`, `onActivate`, `onVirtualize`. `getAcoustics()` and `getTelemetry()`; new optional read-only `space` section of the debug overlay (`overlay.new{ space = sp }`). Example: `examples/space_bench/`.
- v1.4 E1 Scope and signals: new `sunvox/signals.lua` (`require("sunvox.signals")`). Named taps on SunVox modules (`proj:scope`) or on pushed PCM (Lua arrays, `float*`/`int16_t*` buffers, LÖVE `SoundData`, e.g. from `sunvox.render` or the D0 output tap). Each update gives the waveform, peak, RMS, dB, an attack/release envelope and peak hold; with the FFT (pure-Lua radix-2, Hann window) also named bands (`low`/`mid`/`high` or custom) and optional log-spaced spectrum bins; onset detection by spectral or energy flux with cooldown, a decaying pulse and `onOnset` listeners. `getTelemetry()` feeds a new optional read-only `signals` section of the debug overlay (`overlay.new{ signals = sig }`). Example: `examples/signal_bench/`.
- Licence: the five demo games (Skipjack, Skipjack v1.3, Upbeat, Phasewing, Bellhop) are now CC BY-NC-SA 4.0, each with its own `LICENSE`; the lovevox library and the small API examples stay MIT. Each game's `build.py` includes its `LICENSE` in the packages it builds.

## 1.3.0

- `sunvox.VERSION` is now `1.3.0`.
- v1.3 design layer: D0 LÖVE output (`sunvox/output.lua`), D0b small binding gaps, D1 macros, D2 cues and elements, D3 buses and ducking, D4 data packs, D5 debug overlay, and the P2 proof of concept (`examples/pack_bench/`, `examples/skipjack_v13/`).
- R5 core reliability pass and R6 design-layer, examples, CI & docs reliability pass (details below).
- Demo games: Upbeat (`examples/upbeat/`), Phasewing (`examples/phasewing/`) and Bellhop (`examples/bellhop/`) join Skipjack under `examples/`. They use the repository's `libs/` instead of vendoring the native libraries. Bellhop is the v1.3.0 demo game.

## v1.3 development history

### R6 — Design-layer, examples, CI & docs reliability pass
- **Packs (`sunvox/pack.lua`):**
  - `Pack:reload()` now stages and validates candidates against the real context before mutating shared state, rolls back live state on any late/injected error, and routes failures through `failed()` without advancing `reloads` or firing `onReload` (LV04).
  - `Pack:apply()` now respects constructor `applyGraph = false` via `pick`, preflights prerequisites before mutating the project graph, rolls back owned graph/subsystem changes on error, and sets `applied = true` only on success (LV05).
  - `applyBuses` tracks only pack-created ducks (preserving host-owned ducks on reload), fixes the `budget = false` clear sentinel, warns on newly added buses at reload, and `cues` pins element/cue definitions needed by in-flight instances (LV13).
  - `pack.validate` accepts musical subdivision strings for `duration` (`"1/8"`, etc.), validates cue/stop `quant`, detects definite static cue cycles, and `copy()` preserves trusted scale/project objects (LV17, LV22).
- **Cues (`sunvox/cues.lua`):**
  - Clocked playback rejects `element.proj ~= clock.project` with an explicit error before any side effects (LV08).
  - Partial-failure `proj:noteFreq` tracks are cleaned up (or retained for retry if `noteOff` also fails), and `kind == "ctl"` propagates both thrown and returned `nil, err` failures (LV09).
  - Voice resolution and bus admission now run before element voice stealing (with victim deduplication), and `scheduleSteps` / `update` stop immediately when `inst.stopped` becomes true (LV10).
  - Cue nesting depth is carried on instances across clock and delay boundaries so cyclic clocked cues cannot bypass `MAX_DEPTH` (LV22).
  - `pitchOf` uses `scale:getFreq(degree)` for microtonal / non-12-TET-grid scales while keeping the exact integer note path for standard 12-TET (LV24).
- **Buses (`sunvox/buses.lua`):**
  - `defineBus` and `setupSidechain` preflight options and journal/roll back owned graph and controller edits on failure (LV11).
  - `defineDuck` preserves `enabled = false`, unifies hold into a single transition, and applies pulse/hold overrides with deepest-attenuation `amount` and most-recent active handle `attack`/`release`/`hold` (LV12).
- **Macros (`sunvox/macros.lua`):** `Target:remove()`, `Mod:remove()`, and `Macros:remove()` compact inactive records safely outside active iteration so repeated reloads do not leak retired LFOs or mappings (LV14).
- **Overlay (`sunvox/overlay.lua`, `sunvox/cues.lua`, `sunvox/pack.lua`):** inspection getters (`getActive`, `isActive`, `getVoices`) are now pure read-only without mutating bus voices, and the overlay reads `pack:getVersion()` instead of deep-copying pack data (LV18).
- **Examples & packaging:**
  - `examples/skipjack_v13/build.py` stages root `sunvox.lua`, `sunvox/`, desktop `libs/`, and notices into a self-contained `Skipjack.love` and reads the Windows DLL from root `libs/` (LV20).
  - `examples/skipjack_v13/conf.lua` invokes the loaded `game/conf.lua` so the wrapper launches at 960×540; both examples align block update order and log update errors (C03).
  - `examples/pack_bench/main.lua` guards broken initial `pack.lua` startup without crashing and supports retrying with `R` (LV25).
- **CI & docs:** `tools/run_tests.sh` uses an isolated temp `XDG_DATA_HOME` with cleanup trap and checks `p:note` in the real-time smoke test (C01); synced `README.md`, `ROADMAP.md`, `CONTRIBUTING.md`, and `libs/README.md` with v1.3 status, core/full install recipes, and the Lua vs JSON pack trust boundary (C04, D01–D03).

### R5 — Core reliability pass
- Ordered per-slot offline clock dispatch (LV01), clean offline timeline teardown on `stop()` (LV02), `OFFLINE` sample-format normalization (LV03), separated clock release debt with bounded retry (LV06), monotonic voice tie-breaker (LV07), unified pulse/ramp failure cleanup (LV15), `units.rampCtl` dB fallback & discrete readback (LV16), `output` preflight/unwind/generation tracking (LV19), full `REQUIRED_SYMBOLS` coverage (LV21), closed-project clock safety (LV23), and FFI sized-array bounds checks (C02).

### v1.3 Design layer (D0–D5, P2)
- Added optional helpers: `sunvox/output.lua` (D0), `sunvox/macros.lua` (D1), `sunvox/cues.lua` (D2), `sunvox/buses.lua` (D3), `sunvox/pack.lua` (D4), `sunvox/overlay.lua` (D5), and P2 examples `examples/pack_bench/` and `examples/skipjack_v13/`.

## Unreleased: core reliability (R5, before v1.3)

- Clock, offline: stamped commands are kept in Lua until their render slice and committed in time order per project slot, across clocks, with note-offs first at equal times. A future controller write no longer stretches a note or silences a note inserted later (LV01).
- Clock, offline: stopping the last clock, closing a project or dropping a clock no longer leaves a future timestamp at the head of the engine queue, so notes played directly afterwards sound (LV02).
- `sunvox.init`: raw `flags` containing `OFFLINE` (or its alias `USER_AUDIO_CALLBACK`) now select `AUDIO_FLOAT32` unless `AUDIO_INT16` is given, matching `offline = true` (LV03).
- Clock: a refused automatic note-off stays owed and is retried on later updates (8 attempts in all), including recorded offline note-offs refused at commit time; a note-off refused by `stop()` is retried by later `update()` calls while stopped. An action that throws after a side effect is not replayed (LV06).
- Tracks: same-frame chord allocations break ties by allocation order, so a full pool gives each chord note its own track (LV07).
- Pulses and ramps: a pulse whose ramp gives up after refused writes releases the controller, so `setBase` writes again; a refused zero-duration ramp returns `nil, err` and does not call `onDone`; `ctl()` cancels a ramp or pulse only after its write succeeds (LV15).
- Units: a dB ramp with a zero or equal endpoint falls back to linear; `currentReal` respects controller kind and rounding for cached normalised writes (LV16).
- Output: `output.new` checks `love.sound` / `love.audio` before starting the engine, unwinds only an engine it started itself, and an output from an earlier session refuses to attach to a later one (LV19).
- Library check: every `sv_*` function the library calls is required at load, so a library missing one is refused with its name (LV21).
- Clock: a follow clock on a closed project returns `nil, err` instead of throwing; dropped clocks and their closed projects can be collected. Plain function callbacks still run after `proj:close()` (LV23).
- FFI: `sunvox.audioCallback` and `proj:scope` require sized arrays and reject raw pointers (C02).

## Unreleased: reliability (R4, before v1.3)

- Clock: an event is never replayed once any of its side effects (fn, note, note-off, controller write) has gone out. A one-shot event is consumed and a repeating event moves on to its next step; `clock:update` still returns `nil, err`, and later events still fire (H3). A `ctl` action without `value=` or `to=` is rejected when it is scheduled.
- Projects: `deinit` checks each close result and returns `nil, err` if one failed. After `sv_deinit` every remaining project is invalidated, and a stale project raises an error instead of reaching a slot of a later session (H1). `close()` checks the `sv_close_slot` result before it frees the slot, and returns `nil, err` on failure, leaving the project open (and still locked, if it was closed inside a lock). A lock held at close is released before `sv_close_slot`, since a closed slot can no longer be unlocked and the audio thread would stall. Closing a stale project never touches a slot.
- Retries: a refused automatic note-off, a refused `ctlRamp` write and a ramp whose curve gives an unwritable value (NaN) are retried on each following update, 8 attempts in all, then stop and are reported by the next `sunvox.update` / `proj:update` as `nil, err` (H2).
- `clock:stop()` sends the pending note-offs of the notes it holds at once and frees their tracks. A refused note-off stays queued and `stop()` returns `nil, err`. A voice step already handed over may still play up to one lookahead after `stop()`, as before.
- `clock:cancel(handle)` matches the event itself, so a handle from another clock cannot cancel this clock's event.
- Non-finite inputs are rejected: an infinite number subdivision, and `clock:update(inf)` / `clock:update(-inf)` (NaN dt is still treated as 0). A rhythm `rng` result outside [0, 1) is reported through the voice's `onError` and the step does not play.
- Timers: due timers run one at a time, so an error in one leaves the others queued. `sunvox.update` resets its in-update flag even when a callback throws, then re-raises the original error (H5).
- `buildGraph` rollback counts the modules actually removed, names any cleanup that failed, and says that rollback undoes structure, not controller values (M3).
- `init` rejects `channels ~= 2` with `error()`. Chord inversion always lifts the lowest note, matching its documentation. Clock actions are shallow-copied when they are scheduled. The `stream:int(0)` error message now names `n`.
- Tests: new reliability sections (815 checks in total) (was 751), including review scenarios T1–T6 and T8 and the long-frame `late = "keep"` voice test.
