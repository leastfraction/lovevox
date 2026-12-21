"""Usage: python tools/midicheck.py Studio/*.mid"""
import sys,mido
from pathlib import Path
for p in map(Path,sys.argv[1:]):
    f=mido.MidiFile(p)
    assert f.type==1 and f.ticks_per_beat==480
    print(p, round(f.length,5), 'seconds')
    number=0
    for t in f.tracks:
        held=set()
        assert sum(msg.time for msg in t)==15360
        for m in t:
            if m.type=='note_on' and m.velocity:
                assert m.note not in held,(t.name,m)
                held.add(m.note)
                number+=1
            elif m.type in ('note_off','note_on'):
                assert m.note in held,(t.name,m)
                held.remove(m.note)
        assert not held
    print(len(f.tracks)-1, 'musical tracks,',number,'paired events')
    assert number>0
