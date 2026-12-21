"""Sanity-check the local RPP item list, paths, timing, media and edit."""
import re
from pathlib import Path
import numpy as np
import subprocess,json
def decode(path):
    x=subprocess.check_output(['ffmpeg','-nostdin','-loglevel','error','-i',str(path),'-f','f32le','-'])
    return np.frombuffer(x,'<f4').reshape(-1,2)
base=Path('work/album')
frames=round(60*32*48000/138)
for path in base.rglob('*.flac'):
    meta=json.loads(subprocess.check_output(['ffprobe','-v','error','-of','json','-show_streams',str(path)]))['streams'][0]
    assert meta['sample_rate']=='48000' and meta['channels']==2
    if path.parent.name=='Stems':
        assert meta['duration_ts']==frames and meta['bits_per_raw_sample']=='24'
    samples=decode(path)
    assert .002<abs(samples).max()<1 and np.isfinite(samples).all()
    print(path,len(samples))
doc=(base/'First-Light.RPP').read_text()
level=0
for line in doc.splitlines():
    if line.strip().startswith('<'):level+=1
    if line.strip()=='>':level-=1
    assert level>=0
assert level==0 and doc.count('<TRACK')==9
tracks=doc.split('<TRACK')[1:]
data={}
render=np.zeros((frames*5,2))
for track in tracks:
    end=0
    for item in track.split('<ITEM')[1:]:
        path=base/re.search('FILE "([^"]+)"',item)[1]
        if path not in data:data[path]=decode(path)
        vals=[float(re.search(k+' ([0-9.]+)',item)[1]) for k in ['POSITION','LENGTH','SOFFS']]
        pos,length,offset=vals
        for value in vals:assert abs(value*138/240-round(value*138/240))<.000001
        assert pos+1e-8>=end and offset+length<=32*60/138+1e-8
        end=pos+length
        a=round(pos*48000);b=round(end*48000);start=round(offset*48000)
        segment=data[path][start:start+b-a].copy()
        segment[:20]*=np.linspace(0,1,20)[:,None];segment[-144:]*=np.linspace(1,0,144)[:,None]
        render[a:a+len(segment)]+=segment
assert len(data)==9
check=decode(base/'05-Fire-Escape-Edit.flac')
assert len(check)==4*frames
err=np.sqrt(np.mean((render[frames:]-check)**2))
print('Validated',doc.count('<ITEM'),'items. Edit RMS difference',err)
assert err<1e-5
