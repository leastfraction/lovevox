"""Usage python tools/studio.py PATH_TO_LOVE_SAVE_FOLDER/album dist
Run love game --album followed by love game --stems first. Requires ffmpeg, numpy and mido.
"""
import sys, subprocess as sp, zipfile, shutil, wave
from pathlib import Path
import numpy as np
import mido

root=Path(sys.argv[1])
dest=Path(sys.argv[2])
dest.mkdir(exist_ok=True)
out=dest.parent/'remix'/'Bellhop-Studio'
arr=out/'Scores'
mix=out/'Performances'
stems=out/'Lantern-Fair'
for d in (arr,mix,stems): d.mkdir(exist_ok=True,parents=True)

def ff(*args,inp=None):
 return sp.run(['ffmpeg','-y','-v','error',*map(str,args)],input=inp,stdout=sp.PIPE,check=True).stdout
def flac(x,f):
 ff('-f','f32le','-ar','48000','-ac','2','-i','-','-c:a','flac','-sample_fmt','s32','-bits_per_raw_sample',24,f,inp=x.astype('<f4').tobytes())
 data=np.frombuffer(ff('-i',f,'-f','f32le','-'),dtype='<f4')
 assert len(x)==len(data) and abs(x-data).max()<3e-7
 return data
midis=sorted(root.glob("*.mid"))
assert len(midis)==6
for i,f in enumerate(midis):
 m=mido.MidiFile(f)
 live={};cc=set();total=0
 for e in m:
  if e.type.startswith('note'):
   k=(e.note,e.channel)
   live[k]=live.get(k,0)+(1 if e.type=='note_on' and e.velocity else -1)
   assert live[k]>=0
   total+=1
  if e.type=="control_change": cc.add(e.control)
 assert cc==set(range(20,26)) and not any(live.values())
 assert abs(m.length-32*60/[116,124,110,132,140,136][i])<.0001
 assert f.with_suffix('.sunvox').read_bytes().startswith(b'SVOX')
 for sfx in ('.mid','.sunvox'): shutil.copy(f.with_suffix(sfx),arr)
 wav=f.with_suffix('.wav')
 with wave.open(str(wav)) as w:
  duration=w.getnframes()/48000
 ff('-i',wav,'-af',f'afade=t=in:d=.03,afade=t=out:st={duration-.7}:d=.7'.replace('d=.','d=0.'),'-metadata','title='+f.stem[3:].replace('-',' '),'-metadata','album=Bellhop | The Clockwork Choir','-metadata','track='+str(i+1),'-c:a','flac',mix/(f.stem+'.flac'))
 print(f.name,'duration',round(duration,3),'MIDI notes',total//2,'CCs',len(cc))

order=['Clockwork','Bass','Reed','Silk','Tines','Tune','Spark','Birds']
bar=240/140
N=round(bar*8*48000)
rpp=['<REAPER_PROJECT 0.1 "7.0/x64" 0','  RIPPLE 0','  TEMPO 140 4 4','  SAMPLERATE 48000 1 0','  LOOP 1',f'  LOOPSEL 0 {bar*8:.12f}',f'  TIMESEL 0 {bar*8:.12f}']
sections=[tuple(range(8)),(0,1,3,7),(0,1,3,4,5,7),tuple(range(8)),(0,2,4,6,7),tuple(range(8))]
labels=['Original eight','Doors open','Harp lights','Parade','Flyaway','Last bells']
frames=N*6
master=np.zeros(frames*2)
for j,label in enumerate(labels):
 rpp.append(f'  MARKER {j+1} {j*N/48000:.12f} "{label}" 0 0 1 B 0')
for i,n in enumerate(order):
 x=np.fromfile(root/(n+'.f32'),'<f4')
 assert x.size==2*N and np.std(x)>.003
 for k in range(2):
  x[k:480*2:2]*=np.linspace(0,1,480)
  x[-480*2+k::2]*=np.linspace(1,0,480)
 src=flac(x,stems/(n+'.flac'))
 rpp.extend(['  <TRACK',f'    NAME "{n}"','    VOLPAN 1 0 -1 -1 1','    ISBUS 0 0','    MAINSEND 1 0'])
 for j,ch in enumerate(sections):
  if i not in ch: continue
  master[2*j*N:2*(j+1)*N]+=src
  rpp.extend(['    <ITEM',f'      POSITION {j*N/48000:.12f}',f'      LENGTH {N/48000:.12f}','      LOOP 0','      FADEIN 1 0 0 1 0 0 0','      FADEOUT 1 0 0 1 0 0 0',f'      NAME "{n}"','      VOLPAN 1 0 1 -1','      <SOURCE FLAC',f'        FILE "{n}.flac"','      >','    >'])
 rpp.append('  >')
rpp.append('>')
(stems/'Lantern-Fair.rpp').write_text('\n'.join(rpp)+'\n')
assert abs(master).max()<.98
flac(master,stems/'Parade-edit.flac')
print('48-bar edit,',len(master)/96000,'s',abs(master).max(),'peak,',sum(map(len,sections)),'items')
(out/'Read-me.txt').write_text("""BELLHOP    /    THE CLOCKWORK CHOIR
Studio edition   |   48 kHz stereo

PERFORMANCES
Six live game mixes from the input pilot, recorded through the same callback and
limiter as play. Listen for the little envelope chirps, broken red seals, changes of
mode, stereo birdsong and the clockwork boss. Each track has short endpoint fades.

SCORES
The last eight bars of each run are here as editable SunVox and Type 1 MIDI.
These excerpts are the generated band. The full performances include the sound
effects. Open the .sunvox files with SunVox 2.1.4d or compatible. The first
pattern sets 8 lines per beat and the route tempo. Values in the Macro motion
pattern are controller samples taken every sixteenth. In MIDI use channel 16
and CC 20 to 25 for Eclipse, Rush, Lift, Bloom, Peril and Tide in that order.
The MIDI programs are approximate General MIDI voicings.

LANTERN FAIR
Open Lantern-Fair.rpp in REAPER from the extracted folder. Keep the eight FLACs
beside the project. The first eight bars are the original parts together. Five
more sections take the band apart and build it back up, for 48 bars at 140 BPM.
Each stem comes from a separate solo render of one of the score patterns, with
10 ms fades on both ends. No plug-ins required. Parade-edit.flac is the stereo
sum of the arranged items. All nine of these FLAC files are 24 bit.

Powered by SunVox (modular synth & tracker)
Copyright (c) 2008 - 2026, Alexander Zolotov <nightradio@gmail.com>, WarmPlace.ru
lovevox by Jason Donnelly   |   github.com/leastfraction/lovevox
""")
with zipfile.ZipFile(dest/'Bellhop-Studio.zip','w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
 for p in sorted(out.rglob('*')):
  if p.is_file(): z.write(p,p.relative_to(out.parent))

