from pathlib import Path
from shutil import copyfile
import subprocess,wave
import numpy as np
root=Path("work/reel")
studio=Path("Studio");studio.mkdir(exist_ok=True)
out=Path("work/album");out.mkdir(exist_ok=True)
for i,title in enumerate(['Citrine Sea','Violet Engine','Silt Cathedral','Circuit Bloom','The Bell Eater','Duet for Two Moths'],1):
 name=f'{i:02d}-'+title.replace(' ','-')
 for ext in ('sunvox','mid'):
  copyfile(root/f'{i}.{ext}',studio/f'{name}.{ext}')
 f=root/f'{i}.wav'
 with wave.open(str(f)) as w:
  assert w.getnchannels()==2 and w.getframerate()==48000 and w.getsampwidth()==2
  n=w.getnframes();secs=n/48000
  s=np.frombuffer(w.readframes(n),dtype='<i2').astype('f').reshape(-1,2)/32768
  assert (np.abs(s).max()<.86)
  print(name,round(secs,2),'peak dB',20*np.log10(np.abs(s).max()),'RMS',20*np.log10((s*s).mean()**.5),'stereo',np.corrcoef(s.T)[0,1])
 subprocess.run(['ffmpeg','-loglevel','error','-y','-i',str(f),'-af',f'afade=t=in:d=0.024,afade=t=out:st={secs-1.3}:d=1.3','-c:a','flac','-compression_level','7','-metadata',f'title={title}','-metadata','album=Phasewing / Live Flights','-metadata',f'track={i}','-metadata','comment=Real-time synthesis with lovevox and SunVox',str(out/f'{name}.flac')],check=True)
