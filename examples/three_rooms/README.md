# Three rooms (v1.4 P3 proof of concept)

Every v1.4 module in one playable scene, streamed through the D0 LÖVE output (`sunvox/output.lua`).

From the repo root:

    love examples/three_rooms

Add `--offline` when the machine has no audio device (audio is rendered and discarded). `--smoke=N`
runs N frames headless, presses a few keys, and quits with status 0.

## Two slots, one mixer

- **bed**: a soft chord pad (re-struck every half bar), an 8th-note pulse, and each room's own signature
  sound (Lobby music box, Basement drips, Sunroom birds). A room next door is heard muffled through the exit.
- **world**: the radio you carry (station jingles and static) and Martha's humming presence and arrival chime.

`sunvox/mixer` sets each slot's native SunVox volume, so the output sums both slots without rendering twice.

## Keys

| Key | Action |
| --- | --- |
| `1` `2` `3` | walk to Lobby, Basement, Sunroom |
| `W` | dream rewiring: open or close a corridor between Basement and Sunroom |
| `Left` `Right`, `Q` `E`, `7` `8` `9` | tune the radio; jump to 88.5 (D), 96.0 (Am), 104.3 (F) |
| `P` | radio power |
| `Up` `Down` | drift dial (audio and room shapes together) |
| `M` | seeded mutation burst |
| `4` / `5` | mute bed / world |
| `6` | solo world |
| `X` | crossfade between bed and world |
| `F3` | debug overlay |
| `Esc` | quit |

Martha patrols Lobby, Basement, Sunroom and plays a three-note chime when she arrives in your room.
The radio's clarity is reception times tuning, so the Basement smothers it; a clear station shifts the
bed's key and thins the pad.
