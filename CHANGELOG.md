# Changelog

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
