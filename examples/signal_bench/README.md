# Signal bench (v1.4 E1)

Scope and signals with `sunvox/signals.lua`. From the repo root:

    love examples/signal_bench

Add `--offline` when the machine has no audio device (audio is rendered and discarded). Without it, the
bench plays through the D0 LÖVE output (`sunvox/output.lua`, with the limiter).

A rhythmic patch runs on the clock: a DrumSynth kick on every beat, a bass line on eighths and an arpeggio
on sixteenth notes. Four taps listen to it:

- `master`: a PCM tap fed by the output tap (the audio that reaches the speakers), with a 16-bin spectrum.
- `kick`: a module tap on `Kick` (`proj:scope`).
- `bass`: a module tap on `Bass`.
- `arp`: a module tap on `Arp` with `fft = false`, for level and energy onsets only.

The screen shows the master oscilloscope, peak, RMS and envelope meters with a peak-hold marker, the
low/mid/high bands, the 16-bin log spectrum, an onset ring with its counter, and the three module taps.
The circle in the lower right swells with the low band and flashes on master onsets.

| Key | Action |
| --- | --- |
| Space | pause / resume the beat (audio keeps rendering, so notes ring out and keys 1-3 still play and move the meters) |
| 1 | kick hit |
| 2 | bass note |
| 3 | chime |
| F3 | debug overlay, with the signals section |
| Esc | quit |
