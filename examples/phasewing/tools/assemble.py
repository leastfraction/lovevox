from pathlib import Path
import numpy as np
import subprocess
frames=[0]+[int(s) for s in Path('work/reel/cuts.txt').read_text().splitlines()]
cuts=list(zip(frames,frames[1:]))
assert len(cuts)==7
assert Path('work/reel/video.rgba').stat().st_size==518400*frames[-1]
assert Path('work/reel/audio.pcm').stat().st_size==3840*frames[-1]
total=sum(b-a for a,b in cuts)
print('Preview seconds', total/50)
root=Path('work/reel')
x=np.memmap(root/'audio.pcm',mode='r',dtype='<i2').reshape(-1,960,2)
with open('work/preview.pcm','wb') as q:
 for i,(a,b) in enumerate(cuts):
  buf=x[a:b].astype('f').reshape(-1,2)
  tail=33000 if i==len(cuts)-1 else 3400
  buf[:2400]*=np.linspace(0,1,2400)[:,None]
  buf[-tail:]*=np.linspace(1,0,tail)[:,None]
  q.write(buf.astype('<i2').tobytes())
args=['ffmpeg','-hide_banner','-loglevel','warning','-y','-f','rawvideo','-pix_fmt','rgba','-s','480x270','-framerate','50','-i','pipe:0','-f','s16le','-ar','48000','-ac','2','-i','work/preview.pcm','-vf',f'scale=1920:1080:flags=neighbor:out_color_matrix=bt709,format=yuv420p,fade=t=out:s={total-30}:n=30','-c:v','libx264','-pix_fmt','yuv420p','-preset','veryfast','-tune','animation','-threads','6','-g','100','-crf','15','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-c:a','aac','-b:a','224k','-movflags','+faststart','-metadata','title=PHASEWING / Arcade Theremin — Gameplay','dist/Phasewing-Gameplay.mp4']
pr=subprocess.Popen(args,stdin=subprocess.PIPE)
with (root/'video.rgba').open('rb') as v:
 for a,b in cuts:
  v.seek(a*518400)
  for _ in range(a,b):pr.stdin.write(v.read(518400))
pr.stdin.close()
assert pr.wait()==0
