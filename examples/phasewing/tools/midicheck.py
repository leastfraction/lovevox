import sys,mido
from collections import Counter
from pathlib import Path
def check(p):
 track=mido.MidiFile(p)
 assert track.type==1 and track.ticks_per_beat==480
 print(p,round(track.length,4),'seconds')
 for t in track.tracks:
  held=set()
  count=bend=pan=0
  assert sum(msg.time for msg in t)==15360
  for msg in t:
   if msg.type=='note_on' and msg.velocity:
    assert msg.note not in held,(t.name,msg)
    held.add(msg.note)
    count+=1
   elif msg.type in ('note_off','note_on'):
    assert msg.note in held,(t.name,msg)
    held.remove(msg.note)
   if msg.type=='pitchwheel':bend+=1
   if msg.type=='control_change' and msg.control==10:pan+=1
  assert not held
  if t.name in ('Luna','Theremin'):
   assert bend>0 and pan>0
   print('  ',t.name,count,'notes,',bend,'bends,',pan,'pans')
for name in sys.argv[1:]:
 check(Path(name))
