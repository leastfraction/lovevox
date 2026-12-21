"""Master the four live performances and First Light stem session.

Needs NumPy and FFmpeg. From the source root, put the output of the reel
capture in work/reel and that of print-stems.lua in work/stems.
"""
from pathlib import Path
import numpy as np
import shutil,subprocess
import wave
src=Path('work/reel')
out=Path('work/album')
out.mkdir(exist_ok=True,parents=True)
(out/'Stems').mkdir(exist_ok=True)
Path('Studio').mkdir(exist_ok=True)
def write(name,x,depth=16):
    print(name, len(x), 'samples, peak', np.round(np.max(np.abs(x)),4))
    assert np.isfinite(x).all() and 1e-5<np.abs(x).max()<=1
    data=(np.rint(x*32768).clip(-32768,32767).astype('<i2') if depth==16 else x.astype('<f4')).tobytes()
    subprocess.run(['ffmpeg','-y','-v','error','-f','s16le' if depth==16 else 'f32le','-ac','2','-ar','48000',
                    '-i','pipe:0','-metadata','album=Upbeat / Rooftop Rave','-metadata','title='+name.split('/')[-1],
                    '-c:a','flac','-sample_fmt','s16' if depth==16 else 's32','-compression_level','8',str(out/(name+'.flac'))],input=data,check=True)

for j,p in enumerate(sorted(src.glob('*.sunvox'))):
    for f in (p,p.with_suffix('.mid')):shutil.copyfile(f,Path('Studio')/f.name)
    if j==0: buff=(src/'climb.pcm').read_bytes()
    else:
        with wave.open(str(p.with_suffix('.wav')),'rb') as wf:
            assert wf.getsampwidth()==2 and wf.getnchannels()==2 and wf.getframerate()==48000
            buff=wf.readframes(wf.getnframes())
    x=np.frombuffer(buff,'<i2').astype('f').reshape(-1,2)/32768
    x[-62000:]*=np.linspace(1,0,62000)[:,None]
    write(p.stem if j else '01-The-Climb-Live',x)

# All stems have the identical time origin and gain. Retain the stereo effects.
cols=['ec327d','ff74c8','8b65ed','4c7dfa','e78339','3de3c1','cdf153','9552c5','ffd529']
names=['Kick','Hats-and-clap','Bass','Chords','Percussion','Arp','Lead','Sky','Tapes']
bar=4*60/138
count=round(bar*8*48000)
songs={}
for j,n in enumerate(names):
    x=np.fromfile(Path('work/stems')/(n+'.pcm'),'<f4').reshape(-1,2)
    assert abs(len(x)-count)<12
    # Smooth the cut and round the tracker tick length to the nearest DAW sample.
    x[-144:]*=np.linspace(1,0,144)[:,None]
    x=np.pad(x[:count],((0,max(0,count-len(x))),(0,0)))
    songs[j+1]=x
    write('Stems/%02d-%s'%(j+1,n),x,24)

# A complete 8-bar mix followed by a 32-bar alternate arrangement.
regions=[('First Light',0),('Fire Escape Edit',8),('Break',24),('Lift',28),('Roof',32)]
sections=[(0,8,'123456789'),(8,4,'149'),(12,4,'12349'),(16,4,'1234569'),
          (20,4,'123456789'),(24,4,'4689'),(28,2,'24568'),(30,2,'1234568'),(32,4,'123456789'),(36,2,'12345678'),(38,2,'1248')]
text=['<REAPER_PROJECT 0.1 "7.0" 0','  TEMPO 138 4 4','  SAMPLERATE 48000 0 0',
      '  SNAP 1','  CURSOR 0','  SELECTION 0 %.13f'%(8*bar)]
for j,(title,pos) in enumerate(regions):
    text.append('  MARKER %d %.13f "%s" 0 0 1 B'%(j+1,pos*bar,title))
mix=np.zeros((round(48000*bar*40),2),'f')
for j,(name,col) in enumerate(zip(names,cols),1):
    color=0x1000000+int.from_bytes(bytes.fromhex(col),'little')
    text.extend(['  <TRACK','    NAME "%02d  %s"'%(j,name.replace('-',' ')),'    PEAKCOL %d'%color,
                 '    VOLPAN 1 0 -1 -1 1','    MAINSEND 1 0'])
    for pos,length,active in sections:
        if str(j) not in active:continue
        offs=(pos%8)*bar
        assert pos%8+length<=8
        a=round(pos*bar*48000)
        b=round((pos+length)*bar*48000)
        block=songs[j][round(offs*48000):round(offs*48000)+b-a].copy()
        if length<8:
            block[:20]*=np.linspace(0,1,20)[:,None];block[-144:]*=np.linspace(1,0,144)[:,None]
        mix[a:a+len(block)]+=block
        text.extend(['    <ITEM','      POSITION %.13f'%(pos*bar),'      LENGTH %.13f'%(length*bar),
                     '      LOOP 0','      NAME "%s"'%name,'      SOFFS %.13f'%offs,
                     '      FADEIN 0 0.00042 0 0 0 0 0','      FADEOUT 0 0.003 0 0 0 0 0',
                     '      VOLPAN 1 0 1 -1','      <SOURCE FLAC',
                     '        FILE "Stems/%02d-%s.flac"'%(j,name),'      >','    >'])
    text.append('  >')
text.append('>')
(out/'First-Light.RPP').write_text('\n'.join(text)+'\n',encoding='utf8')
write('05-Fire-Escape-Edit',mix[count:],24)
