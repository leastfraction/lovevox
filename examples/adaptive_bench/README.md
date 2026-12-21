# Adaptive & Mutate bench (v1.4 E5 + E6)

Adaptive music states, radio key following with opt-in layer thinning, equal-power sub-graph swaps,
and seeded bounded mutation with the `drift` macro — built on `sunvox/adaptive.lua` and `sunvox/mutate.lua`.

From the repo root:

    love examples/adaptive_bench

Add `--offline` when the machine has no audio device (audio is rendered and discarded). Without it,
the bench plays through the D0 LÖVE output (`sunvox/output.lua`, with the limiter).

**Adaptive states (E5).** Three states — `ambient`, `pulse`, and `dream` — crossfade three music
layers (Pad, Bass, Arp) and fire a stinger chime on transition.

Each layer has its own voice and rhythm, all in the key adaptive reports:

- **Pad**: a soft, low-passed analog chord moving I - VI - IV - V, re-struck every half bar and released
  before the next chord, so notes never pile up. It thins when the radio is tuned in.
- **Bass**: a punchy 8th-note groove (root, fifth, octave) with short notes. It is never thinned.
- **Arp**: a staccato 16th-note arpeggio, played on both swap legs.

`ambient` is the pad alone; `pulse` is a light pad with punchy bass and a lively arp; `dream` is a lush
pad, gentle bass and a shimmering arp through more reverb. Each layer row shows its target and effective
gain (`(thinned)` while the radio ducks it, `(off)` when its target is 0) and flashes the note it last
struck, so you can see which layer is playing. Toggle `Q` to switch between
bar-line quantized transitions (showing the pending state until the next bar line) and immediate
transitions.

**Carried Radio (E5 + E4).** Three stations: 88.5 (key `D`), 96.0 (key `Am`), and 104.3 (key `F`).
Tuning onto a station shifts the generative bed's musical key live and smoothly thins the opted-in
Pad layer (`thinWithRadio = 0.65`) so the radio breathes while the Bass layer stays intact.

**A/B Synth Swap (E6).** Press `S` to equal-power crossfade the lead/arp sub-graph between a warm
analog generator leg and a metallic FM leg, with live gain bars for both legs.

**Drift & Seeded Mutation (E6).** `Up` / `Down` adjusts the `drift` macro (`0..1`), driving slow
seeded walks on filter cutoff, resonance, and echo wet alongside the background geometry/palette in
lockstep. `M` fires a deterministic seeded mutation burst; `R` resets all parameters to base.

| Key | Action |
| --- | --- |
| 1 2 3 | switch adaptive state: Ambient, Pulse, Dream |
| Q | toggle transition timing: Bar-line quantized vs. Immediate |
| Left / Right | tune the radio down / up by 0.2 (7 8 9 jump to D, Am, F) |
| P | radio power on / off |
| S | equal-power A/B synth swap (Warm Analog <-> Metallic FM) |
| Up / Down | raise / lower `drift` macro (0..1) |
| M | trigger a seeded bounded mutation burst |
| R | reset mutated parameters to base |
| F3 | debug overlay (clock, output, adaptive, mutate, roaming) |
| Esc | quit |
