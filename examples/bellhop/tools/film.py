from pathlib import Path
import wave,sys,subprocess as sp
root=Path(sys.argv[1])
out=Path(sys.argv[2])
paths=[*sorted(root.glob("0[1-6]-*.rgba")),root/'07-studio.rgba',root/'07-road.rgba']
assert len(paths)==8
films=[];audio=[]
for i,p in enumerate(paths):
 name=p.with_suffix('.wav')
 frames=p.stat().st_size//(400*224*4)
 with wave.open(str(name)) as a:
  assert a.getnframes()==frames*1600 and a.getframerate()==48000
 sec=frames/30
 end=.65 if i==7 else .08
 raw=sp.check_output(['ffmpeg','-loglevel','error','-i',str(name),'-af',f'afade=t=in:d=0.036,afade=t=out:st={sec-end}:d={end},volume=2dB','-f','s16le','-'])
 audio.append(raw);films.append(str(p))
with wave.open(str(root/"mix.wav"),'wb') as w:
 w.setparams((2,2,48000,0,'NONE',''));w.writeframes(b''.join(audio))
sp.run(['ffmpeg','-y','-loglevel','error','-f','rawvideo','-pix_fmt','rgba','-s','400x224','-r','30','-i','concat:'+'|'.join(films),'-i',str(root/'mix.wav'),'-vf','scale=1600:896:flags=neighbor:out_color_matrix=bt709,format=yuv420p,fade=out:st=70.5:d=0.5','-c:v','libx264','-crf','16','-preset','fast','-threads','6','-color_primaries','bt709','-colorspace','bt709','-color_trc','bt709','-c:a','aac','-b:a','256k','-movflags','+faststart','-metadata','title=Bellhop | The Clockwork Choir | live lovevox gameplay',str(out)],check=True)
