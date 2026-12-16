# Changelog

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
