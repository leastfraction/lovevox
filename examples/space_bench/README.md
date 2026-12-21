# Space bench (v1.4 E2 + E3)

Graph and plane spaces, zones, emitters and a voice budget with `sunvox/space.lua`. From the repo root:

    love examples/space_bench

Add `--offline` when the machine has no audio device (audio is rendered and discarded). Without it, the
bench plays through the D0 LÖVE output (`sunvox/output.lua`, with the limiter).

**Graph mode** (start): three rooms in a row, Lobby - Generator Room - Rooftop. Each room has its own
acoustics (`reverb`, `reception`, `key`) and its own looping sound: a radio tune in the Lobby, a generator
hum in the Generator Room, wind on the Rooftop. Every sound goes through its own Amplifier (Volume and
Balance) and Filter Pro (Freq), which the space drives. The room next door bleeds in, muffled and panned
towards its exit; rooms two exits away are out of reach (`maxHops = 1`). Walking crossfades over the
exit's `fade`.

**Plane mode** (`Tab`): a 2D map. The hall and cave zones, and the generator, come from Aseprite-style
slice JSON (`zone:` and `snd:` slices with `key=value` data). Four drips are scattered in the cave (seed 7)
and four birds in the open air (seed 11). Sounds get quieter, duller and pan left or right with distance;
the acoustics follow the zone the listener stands in.

Only the current mode's emitters sound.

| Key | Action |
| --- | --- |
| Tab | switch graph / plane |
| 1 2 3 | graph: walk to Lobby, Generator Room, Rooftop (Left / Right step along the row) |
| WASD or arrows | plane: walk |
| R | graph: dream rewiring (Lobby - Rooftop joined, Generator Room sealed off), R again restores the exits |
| B | cycle the voice budget: 4, 1, 2 |
| F3 | debug overlay, with the space section |
| Esc | quit |
