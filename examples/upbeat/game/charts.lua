local D={W=360,H=360,left=69,right=291,step=47,top=96}
function D.clamp(n,a,b) return math.min(b,math.max(a,n)) end
function D.wrap(n,t,d) return (n+d-1)%t+1 end
function D.time(t) return ("%02d:%02d.%02d"):format(math.floor(t/60),math.floor(t)%60,math.floor(t*100)%100) end
D.district={"STATIC ALLEY","LAUNDRY LINE","NIGHT MARKET","SKY GARDEN","RADIO CITY","FIRST LIGHT","ROOFTOP RAVE"}
D.skill={"CRUISE","CLUB","AFTERHOURS"}
D.decks={
 {{"DEEP SUB","HIGH TOPS","JUMP A LITTLE HIGHER"},{"ACID LINE","METRONOME","WIDER BEAT WINDOW"}},
 {{"WARM KEYS","SOFT PAWS","HALVE FALL TAX"},{"RAVE STAB","HUSTLE","FASTER RUN SPEED"}},
 {{"GLASS ARP","LIFT PASS","A SECOND AIR DISC"},{"SAW ARP","SLOW FALL","CAP FALL SPEED"}},
 {{"WHISTLE","TAPE HEAD","DOUBLE TAPE SCORE"},{"LASER","GROUND LOOP","LANDINGS EXTEND CHAIN"}},
 {{"DAYBREAK","FLIGHT CASE","ONE MORE AIR DISC"},{"GHOST CHOIR","BIG FINISH","DOUBLE CLIMB SCORE"}}
}
D.parts={"KICK","HATS","BASS","CLAP","KEYS","CONGA","ARP","DUST","LEAD","BREAK","HALO","BELLS","CROWD"}
D.tones={"D DORIAN","F MINOR","G MIXO","C LYDIAN"}
D.scales={{"D3","dorian"},{"F3","minor"},{"G3","mixolydian"},{"C3","lydian"}}
D.pitch={1,2,3,4,5,6,7,8}
D.deckNames={"BASS","KEYS","ARP","LEAD","HALO"}
function D.zone(height) return math.min(7,math.max(1,math.floor(height/16)+1)) end
function D.copy(t) local s={};for i,v in pairs(t) do s[i]=v end;return s end
function D.empty() local s={};for i=1,16 do s[i]=0 end;return s end
return D
