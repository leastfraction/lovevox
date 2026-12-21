-- Composition data. The five selected degrees are also the five flight levels.
local D={W=480,H=270}
D.songs={
 {song="CITRINE SEA",root="D3",mode="dorian",key="D DORIAN",bpm=108,grid={1,3,4,5,7},swing=.23,
  prog={{1,4,1,7,1,4,3,7},{1,7,4,1,6,4,7,1}},kicks={0,6,8,11},drift=5,split=36,exit=56,finish=88},
 {song="VIOLET ENGINE",root="F3",mode="lydian",key="F LYDIAN",bpm=116,grid={1,2,3,5,6},swing=.05,
  prog={{1,2,3,2,1,5,6,2},{1,3,2,6,1,2,5,2}},kicks={0,4,8,10,12},drift=7,split=36,exit=60,finish=96},
 {song="SILT CATHEDRAL",root="E3",mode="phrygian",key="E PHRYGIAN",bpm=112,grid={1,2,4,5,7},swing=.41,
  prog={{1,2,1,7,6,4,2,1},{1,7,6,1,4,2,1,1}},kicks={0,3,7,8,14},drift=5,split=40,exit=68,finish=104},
 {song="CIRCUIT BLOOM",root="G3",mode="mixolydian",key="G MIXO",bpm=126,grid={1,2,3,5,7},swing=.13,
  prog={{1,7,4,1,1,6,7,4},{1,4,1,7,5,4,7,1}},kicks={0,4,7,8,12},drift=9,split=36,exit=64,finish=104},
 {song="THE BELL EATER",root="C3",mode="harmonicMinor",key="C HARM MIN",bpm=132,grid={1,3,4,5,7},swing=.08,
  prog={{1,6,4,5,1,3,2,5},{1,4,7,3,6,4,5,5}},kicks={0,4,6,8,12,14},drift=7,split=32,exit=52,finish=84}
}
D.skills={"LEGATO","ARCADE","VIRTUOSO"}
D.health={9,6,4}
D.layers={"DRUMS","BASS","CHORD","GLASS","PULSE","CANON"}
D.tunings={"SCALE","JUST","19 EDO","GLIDE"}
D.clamp=function(x,lo,hi) return math.max(lo,math.min(hi,x)) end
function D.name(n)
 n=math.floor(n+.5)-1
 return ({"C","C#","D","D#","E","F","F#","G","G#","A","A#","B"})[n%12+1]..math.floor(n/12)
end
function D.seed(seed,level) return seed*137+level*10009 end
return D
