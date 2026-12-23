# Roadmap

The live roadmap is <https://cursor.com/canvas/store-f5f9aecd-aae3-400b-b9fd-d83b328feca1/afa3b90e-75a6-4503-a627-667723d5d34c>.

`sunvox.VERSION` is `1.4.0`.

## v1.2 Foundations (released)

- F1 lookahead clock
- F2 music theory
- F3 rhythms
- F4 seeded RNG
- F5 human units
- F6 snapshots
- P1 Metronome garden (proof of concept)
- R4 reliability pass

## v1.3 Design layer (released as 1.3.0)

- Docs & release cleanup
- D0 LÖVE output (`sunvox/output.lua`, optional)
- D0b small binding gaps
- D1 Macros (`sunvox/macros.lua`)
- D2 Cues and elements (`sunvox/cues.lua`)
- D3 Buses and ducking (`sunvox/buses.lua`)
- D4 Data packs (`sunvox/pack.lua`)
- D5 Debug overlay (`sunvox/overlay.lua`)
- P2 proof of concept: `examples/pack_bench/` + `examples/skipjack_v13/`
- R5 core reliability pass (merged on `main`)
- R6 design-layer, examples, CI & docs reliability pass
- Demo games: `examples/upbeat/`, `examples/phasewing/` and `examples/bellhop/` join `examples/Skipjack src/`

Where the code for these modules lives is described in [CONTRIBUTING.md](CONTRIBUTING.md).

## v1.4 (released as 1.4.0)

- E1 Scope and signals
- E2 Space model and zones
- E3 Emitters
- E4 Voice manager, roaming and radio
- E5 Adaptive music
- E6 Swaps and bounded mutation
- E7 Slot mixer
- P3 proof of concept: `examples/three_rooms/`
- Review repairs: R7 core reliability, R8 voices and controller semantics, R9 radio/key, space, mixer, docs and CI
