#!/usr/bin/env python3
"""Builds assets/demo.sunvox, the tiny project used by the demo, with the Python tools in sunvox_radio (sv.py).

    LEAD  (Generator, saw)  --+
                              +--> FILTER (Filter) --> DIST (Distortion) --> VERB (Reverb) --> Output
    PAD   (Generator, sine) --+
    pattern "PAD LOOP" on the timeline: a slow Am-F-C-G chord loop on PAD (with explicit note-offs, so the pad breathes)

LEAD has no pattern: the demo plays it from LOVE with proj:note(). Usage: build_demo_sunvox.py [out.sunvox]
Env: SUNVOX_RADIO_DIR (default: ../sunvox_radio beside this repository) - folder holding sv.py + lib/sunvox.so"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
SR = os.environ.get("SUNVOX_RADIO_DIR", os.path.abspath(os.path.join(HERE, "..", "..", "sunvox_radio")))
sys.path.insert(0, SR)
import sv
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "assets", "demo.sunvox")
out = os.path.abspath(out)
S = 0
sv.sv_init(None, 44100, 2, 1 | 2 | 8 | 16); sv.sv_open_slot(S)
sv.sv_lock_slot(S)
def mod(kind, name, x, y): return sv.sv_new_module(S, kind.encode(), name.encode(), x, y, 0)
lead = mod("Generator", "LEAD", 100, 100); pad = mod("Generator", "PAD", 100, 300)
filt = mod("Filter", "FILTER", 300, 200); dist = mod("Distortion", "DIST", 450, 200); verb = mod("Reverb", "VERB", 600, 200)
for a, b in ((lead, filt), (pad, filt), (filt, dist), (dist, verb), (verb, 0)): sv.sv_connect_module(S, a, b)
def ctl(m, i, v): sv.sv_set_module_ctl_value(S, m, i, v, 0)
ctl(lead, 1, 1); ctl(lead, 3, 8); ctl(lead, 4, 120); ctl(lead, 0, 150)      # saw, short attack, release 120, volume
ctl(pad, 1, 5); ctl(pad, 3, 200); ctl(pad, 4, 300); ctl(pad, 0, 110)       # sine pad, slow attack / long release
ctl(filt, 1, 9000); ctl(filt, 2, 400); ctl(filt, 3, 0)                      # Freq 9000, Resonance 400, LP
ctl(dist, 1, 0); ctl(dist, 2, 0); ctl(dist, 0, 110)                         # Power starts at 0: the demo ramps it
ctl(verb, 1, 60)
sv.sv_unlock_slot(S)
# controller writes are queued events: run the engine a few blocks so they are applied before the project is saved
import ctypes
_buf = (ctypes.c_float * 2048)()
for _ in range(8): sv.sv_audio_callback(_buf, 1024, 0, sv.sv_get_ticks())
# --- pattern: 4 chords x 16 lines, notes on, explicit note-off at line 14 of each bar
# SunVox note numbers: 1 = C0, 13 = C1, ... 61 = C5
def n(name, octv): return 1 + octv * 12 + {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}[name]
chords = [("A", "C", "E"), ("F", "A", "C"), ("C", "E", "G"), ("G", "B", "D")]
sv.sv_lock_slot(S)
pat = sv.sv_new_pattern(S, -1, 0, 0, 3, 64, 0, b"PAD LOOP")
for bar, ch in enumerate(chords):
    for tr, nm in enumerate(ch):
        octv = 3 + (1 if nm in ("C", "D") and ch[0] != "C" else 0)
        sv.sv_set_pattern_event(S, pat, tr, bar * 16, n(nm, octv), 0, pad + 1, 0, 0)
        sv.sv_set_pattern_event(S, pat, tr, bar * 16 + 14, 128, 0, pad + 1, 0, 0)
sv.sv_unlock_slot(S)
sv.sv_set_song_name(S, b"love_sunvox demo")
os.makedirs(os.path.dirname(out), exist_ok=True)
assert sv.sv_save(S, out.encode()) == 0
print("wrote", out, os.path.getsize(out), "bytes; modules: LEAD=%d PAD=%d FILTER=%d DIST=%d VERB=%d" % (lead, pad, filt, dist, verb))
sv.sv_close_slot(S); sv.sv_deinit()
