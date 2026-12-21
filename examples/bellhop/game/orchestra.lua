-- Bellhop / live sound design pack. Edit the targets, envelopes, mix and events while running.
-- Keep the six dial names and the cue interface intact. Graph topology changes need a restart.
local function gen(n,v,w,a,r,p)
 return {name=n,type="Generator",ctls={Mode=0,Volume=v,Waveform=w,Attack=a,Release=r,Panning=p or 128}}
end
local function fm(n,v,m,q,r,p,s)
 return {name=n,type="FM",ctls={["C.Volume"]=v,["M.Volume"]=m,["M.Freq ratio"]=q,
 ["C.Attack"]=1,["M.Attack"]=0,["C.Decay"]=25,["M.Decay"]=13,["C.Sustain"]=s or 85,
 ["M.Sustain"]=18,["C.Release"]=r,["M.Release"]=18,Mode=0,Panning=p,Polyphony=8}}
end
local function drum(n,v,w,r,a)
 return {name=n,type="Kicker",ctls={Volume=v,Waveform=w,Release=r,Acceleration=a,["No click"]=1,Polyphony=3}}
end
local function amp(n) return {name=n,type="Amplifier"} end
local function visual(key) return {shader="sky",uniform=key} end
local function dial(mod,ctl,a,b) return {module=mod,ctl=ctl,unit="real",from=a,to=b} end
return {
 version=1,meta={name="The Clockwork Choir",description="A music box for a very fast post route"},
 graph={scaled="real",modules={
  drum("Kick",191,2,33,205), drum("Wood",87,0,11,222),
  gen("Brush",60,3,0,10,123),gen("Tick",37,3,0,2,156),
  gen("Bass",111,0,1,8),gen("Reed",42,2,1,6,116),
  gen("Silk",34,1,22,43,146), fm("Tines",79,32,2,34,98,95),
  fm("Bird",94,50,3,29,162),fm("Glass",80,31,2,42,88),
  gen("Pipe",88,5,3,15,142),
  {name="Muffle",type="Filter Pro",ctls={Type=0,Freq=3900,Q=5000,["Roll-off"]=1}},
  {name="Tail",type="Echo",ctls={Delay=101,Feedback=67,Dry=240,Wet=40}},
  {name="Hall",type="Reverb",ctls={Dry=235,Wet=40,Feedback=182,Damp=163}},
  {name="AirEQ",type="EQ"},
  fm("Coin",77,58,4,34,128),gen("Leap",65,0,1,8,130),
  gen("Wind",68,3,1,13),drum("Knock",128,0,19,204),
  gen("Rip",47,1,1,20),fm("Bell",122,70,3,87,135,43),
  {name="Belfry",type="Reverb",ctls={Dry=235,Wet=46,Feedback=180,Damp=151}},
  amp("Drums"),amp("Low"),amp("Chords"),amp("Tune"),amp("Choir"),amp("Foley"),amp("Calls")
 },routes={
  {"Kick","Drums"},{"Wood","Drums"},{"Brush","Drums"},{"Tick","Drums"},{"Drums","Output"},
  {"Bass","Low"},{"Reed","Low"},{"Low","Output"},
  {"Silk","Muffle"},{"Tines","Muffle"},{"Muffle","Hall"},{"Hall","Chords"},{"Chords","Output"},
  {"Pipe","Tail"},{"Glass","Tail"},{"Tail","AirEQ"},{"AirEQ","Tune"},{"Tune","Output"},
  {"Bird","Choir"},{"Choir","Output"},
  {"Coin","Foley"},{"Leap","Foley"},{"Wind","Foley"},{"Knock","Foley"},{"Rip","Foley"},{"Foley","Output"},
  {"Bell","Belfry"},{"Belfry","Calls"},{"Calls","Output"}
 }},
 buses={
  drums={module="Drums"}, bass={module="Low"}, chords={module="Chords"}, tune={module="Tune"},
  choir={module="Choir"}, foley={module="Foley",budget=7}, calls={module="Calls",priority=5,budget=4}
 },
 ducks={
  {source="calls",targets={"chords","tune",{bus="tune",module="AirEQ",ctl="Middle",amount=-4}},amount=-3.8,
   attack=.012,hold=.04,release=.26},
  {source="drums",mode="level",targets={"bass","chords"},threshold=-23,knee=12,amount=-2.3,attack=.009,release=.14}
 },
 macros={
  eclipse={value=0,smooth=.14,targets={visual("eclipse"),dial("Glass","M.Volume",19,74),dial("Tail","Feedback",46,113),dial("Silk","Panning",147,94)}},
  rush={value=.16,smooth=.13,targets={visual("rush"),{module="Muffle",ctl="Freq",unit="hz",from=620,to=8100,curve="exp"},dial("Reed","Volume",9,49)}},
  lift={value=0,smooth=.079,targets={visual("lift"),dial("Hall","Wet",23,107),dial("Bird","Panning",185,68)}},
  bloom={value=0,targets={visual("bloom"),dial("Belfry","Wet",33,135),dial("Tines","M.Volume",27,75)}},
  peril={value=0,smooth=.24,targets={visual("peril"),dial("Muffle","Q",16384,20700),dial("Silk","Volume",34,13)}},
  tide={value=.5,targets={visual("tide"),dial("Tail","Wet",18,68),dial("Tick","Panning",91,179)}}
 },
 lfos={pendulum={target="tide",sync="bar",wave="sine",depth=.42}},
 elements={
  pip={module="Leap",bus="foley",note="C4",duration=.046,vel=.62,jitter={vel=.05},voices=3},
  ping={module="Coin",bus="foley",note="G5",duration="1/16",vel=.53,jitter={pan=.31},voices=3,priority=2},
  whoosh={module="Wind",bus="foley",note="C5",duration=.06,vel=.34,voices=2,jitter={pan=.23}},
  bump={module="Knock",bus="foley",note="C3",duration=.1,vel=.79,voices=3,jitter={pitch=1,vel=.07}},
  brass={module="Bell",note="D5",bus="calls",duration="1/8",vel=.68,voices=4,priority=6},
  skid={module="Rip",bus="foley",note="A2",duration=.09,vel=.74},
  step={module="Wind",bus="foley",duration=.015,vel=.14,cooldown=.085,priority=-1,voices=1,
   pick="roundRobin",variants={{note="D4"},{note="G4"},{note="C4"}}}
 },
 cues={
  hop={{element="pip",note="A3"},{element="pip",at=.034,note="E4"},{element="pip",at=.071,note="B4",vel=.37}},
  land={{element="step"}}, collect={{element="ping"}}, twig={{element="brass",vel=.45}},
  ring={{element="brass"},{element="whoosh"},{emit="halo"}},
  stomp={{element="bump"},{element="pip",note="D5",at=.045},{emit="dust"}},
  smash={{element="bump",note="A2"},{element="whoosh"},{element="bump",note="E3",at=.045},{emit="dust"}},
  hurt={{element="skid"},{element="whoosh",vel=.55},{element="skid",note="E2",at=.105},{emit="crack"}},
  tumble={{element="pip",note="C4"},{element="pip",note="G3",at=.066},{element="pip",note="C3",at=.13},{element="pip",note="C2",at=.21}},
  spring={{cue="hop"},{element="pip",note="G5",at=.11},{element="ping",note="C6",at=.16}},
  repair={{element="ping",note="D5"},{element="ping",note="G5",atBeats=.25}},
  wake={quant="1/8",steps={{emit="wing"},{element="whoosh",vel=.22}}},
  stamp={quant="beat",steps={{element="brass",note="C5"},{element="brass",note="G5",atBeats=.25},{emit="seal",atBeats=.25}}},
  shot={{element="skid",note="G3",vel=.43},{element="bump",note="E3",vel=.5}},
  final={quant="beat",steps={{emit="halo"},{macro="lift",to=1,seconds=.25},
   {element="brass",note="D4"},{element="brass",note="A4",atBeats=.25},{element="brass",note="D5",atBeats=.5},
   {element="brass",note="F#5",atBeats=.75},{element="brass",note="A5",atBeats=1},{emit="wing",atBeats=1}}}
 }
}
