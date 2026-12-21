# Roaming bench (v1.4 E4)

Roaming characters, a carried radio and the voice manager with `sunvox/roaming.lua` and `sunvox/voices.lua`.
From the repo root:

    love examples/roaming_bench

Add `--offline` when the machine has no audio device (audio is rendered and discarded). Without it, the
bench plays through the D0 LÖVE output (`sunvox/output.lua`, with the limiter).

Three rooms in a row, Lobby - Basement - Rooftop, in a graph space (`sunvox/space.lua`). Their radio
reception is 0.85, 0.2 and 1.0.

**Martha** patrols Lobby, Basement, Rooftop, Basement and round again, taking 2.5 s per move. Her warm
drone follows her `presence`: how loudly the space hears her from your room, smoothed, written to the
`martha_presence` macro. When she arrives in your room she plays a three-note chime through the voice
manager (at most once every 3 s).

**Radio.** You carry a radio with three stations: 88.5 (key D), 96.0 (key Am) and 104.3 (key F). Tuned to a
station you hear its tone; between stations, filtered static. `signal_clarity = reception * tuning`, so the
Basement smothers the stations and the Rooftop clears them up. The radio reports the station's key only
while the signal is clear enough (for adaptive music in E5).

**Pad.** Z, X, C and V hold notes on a second voice manager with its own tracks (4..11). When the cap is
full the oldest note is stolen; letting go of a stolen key does nothing to the note that took its place
(stale-safe handles).

| Key | Action |
| --- | --- |
| 1 2 3 | walk to Lobby, Basement, Rooftop |
| Left / Right | tune the radio down / up by 0.1 (Q / E by 0.5) |
| 7 8 9 | jump to the D, Am, F station |
| P | radio power on / off |
| Z X C V | hold pad notes |
| B | cycle the pad polyphony cap: 4, 2, 8 |
| F3 | debug overlay, with the space, voices and roaming sections |
| Esc | quit |
