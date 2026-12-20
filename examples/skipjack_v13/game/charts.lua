-- Numbers are shared by the flight model, bridge instruments and synthesizer.
local D = {W=480, H=270, floor=235, sea=116, home=122, step=1/120}
D.voices={"BASS","BELLS","LEAD","SNARE","CHORDS","ARP"}
D.difficulty={"CRUISE","PIRATE","ACE"}
D.charts={
    {name="GLASS STRAIT", song="WAVE RUNNER", root="D3", mode="dorian", bpm=104,
     layout={"A","B","A"}, patrols=2, mines=0, dusk=1, text="THREE MASTS. ONE STOLEN SONG."},
    {name="THE KELP BEDS", song="GHOST NET", root="A2", mode="minor", bpm=112,
     layout={"B","A","B","A"}, patrols=4, mines=3, dusk=2, text="POP THE MINES FROM A DISTANCE."},
    {name="NEEDLE SOUND", song="MIRROR SALT", root="E3", mode="mixolydian", bpm=116,
     layout={"A","AB","B","A"}, patrols=5, mines=4, dusk=3, text="TWIN MASTS NEED BOTH SIDES."},
    {name="BLACK RAIN", song="SQUALL LINE", root="C3", mode="phrygian", bpm=124,
     layout={"B","AB","A","B","A"}, patrols=6, mines=6, dusk=4, text="RED HUNTERS CAN FOLLOW YOU BELOW."},
    {name="THE NULL SEA", song="LAST LIGHT", root="D3", mode="harmonicMinor", bpm=130,
     layout={"AB","B","A","AB"}, patrols=6, mines=6, dusk=5, text="SOMETHING IS LISTENING."},
}
D.mods={
    {"TWIN FINS","FIRE A PAIR OF EXTRA SHOTS EVERY THIRD BURST."},
    {"BIG BREAK","SURFACE PULSES TRAVEL TWICE AS FAR."},
    {"DEEP POCKETS","CARRY TWO EXTRA CHARGES PER SORTIE."},
    {"HARD SHELL","ADD TWO POINTS TO YOUR MAXIMUM HULL."},
    {"FEEDBACK","REPAIR ONE HULL FOR EACH MAST FLIPPED."},
    {"AFTERBURNER","BOOST FASTER WITH NO EXTRA FUEL COST."},
}
function D.clamp(v,a,b) return math.max(a,math.min(b,v)) end
function D.sign(v) return v<0 and -1 or 1 end
function D.channel(f) return string.format("%.1f FM",f*.1) end
function D.run(f,d)
    return {fm=f,diff=d,stage=1,lives=({5,4,3})[d],score=0,loop=0,mods={},discs=0}
end
function D.seed(f,stage) return 4261000+f*977+stage*7919 end
return D
