-- Musical grammar. One 16th-note decision at a time. No wall-clock note timers.
local music=require("sunvox.music")
local rng=require("sunvox.rng")
local rhythm=require("sunvox.rhythm")
local routes=require("routes")
local S={}
local floor=math.floor
local function copy(t) return {unpack(t)} end
local function newKey(s)
 local r=routes[s.route]
 s.mode=s.critical and (s.night and "phrygian" or "harmonicMinor") or r[s.night and 4 or 3]
 s.tonic=r[2]
 s.scale=music.newScale(s.tonic.."3",s.mode)
 s.label=s.tonic.." "..(s.mode=="harmonicMinor" and "HARM MIN" or s.mode:upper())
end
function S.new(i,seed)
 local r=routes[i]
 local root=rng.newStream(seed):child("flight"..i)
 local s={route=i,bpm=r[5],melody=copy(r[7]),write=1,prog=copy(r[6]),calls={},freed=0,
   rolls=root:child("birdsong"),kit=root:child("kit"),orn=root:child("ornaments"),
   euc=rhythm.euclid(r[8],16,i-1),base=0,beat=0,bar=0,degree=1,
   history={},step=-1,phrase=0,walk=rng.newWalk(root:child("reply"),{min=1,max=5,start=2})}
 newKey(s)
 return s
end
function S.write(s,d)
 s.melody[s.write]=d
 s.last=s.write
 s.write=s.write%8+1
 return s.scale:getNote(d+14)
end
function S.free(s)
 -- A bird trills once in sixteenths, then its contour enters an answering ostinato.
 local b=s.rolls
 local a=b:pick({1,3,5})
 s.trill={a,b:pick({2,4,5}),b:pick({5,6,8}),b:pick({3,5,7})}
 s.freed=math.min(3,s.freed+1)
 s.calls[(s.freed-1)%3+1]=copy(s.trill)
 s.phrase=0
end
function S.harmonic(s,night,critical)
 s.wantNight=night
 s.wantCritical=critical
end
function S.run(s,k,beat,m,play)
 local r=routes[s.route]
 local tick=k%16
 local bar=floor(k/16)
 local i=floor(tick/2)+1
 local h=s.history
 if k==0 or tick%4==0 then
  if s.night~=s.wantNight or s.critical~=s.wantCritical then
   s.night,s.critical=s.wantNight,s.wantCritical
   newKey(s)
  end
  local idx=(bar+s.freed)%4
  s.degree=s.boss and ({1,2,1,5})[bar%4+1] or s.prog[s.night and (4-idx) or (idx+1)]
  if s.critical and bar%2==1 then s.degree=5 end
 end
 local sc=s.scale
 local d=s.degree
 local chord=sc:getChord(d,4)
 local rush=m:get("rush")
 local air=m:get("lift")
 local f=s.freed
 local state={k=k,events={},mode=s.label,degree=d,bpm=s.bpm,knobs={}}
 for j,key in ipairs({"eclipse","rush","lift","bloom","peril","tide"}) do state.knobs[j]=m:get(key) end
 h[k%128+1]=state
 s.bar=bar; s.step=k; s.beat=beat; s.chord=chord
 local function e(track,module,note,v,len,late)
  local t={track=track,module=module,note=note,vel=v,durationBeats=len,offset=late or 0}
  state.events[#state.events+1]=t
  play(beat+(late or 0),t,state)
 end
 local off=(s.route==2 or s.route==3) and tick%2*.041 or 0
 local fill=bar%4==3
 local dark=s.night or s.critical
 if tick==0 or tick==8 or (tick==6 and (dark or s.route==2)) or
   (tick==10 and (s.route%2==1 or rush>.68)) or (tick%4==0 and (s.boss or s.route==5)) or
   (tick==14 and fill) then e(0,"Kick",33,.94,.43) end
 if tick%8==4 or (fill and tick==15) then
  e(1,"Wood",46,.71,.2); e(2,"Brush",48,tick==15 and .36 or .68,.19)
 elseif (tick==3 or tick==11) and s.kit:chance(.4) then e(2,"Brush",52,.21,.08,off) end
 if tick%2==0 or (s.euc[tick+1] and s.kit:chance(.25+.67*rush)) then
  local open=tick%4==2
  e(3,"Tick",62,(open and .56 or .3)*s.kit:range(.8,1.18),open and .14 or .045,off)
 end
 if s.euc[tick+1] and (f>0 or rush>.35 or s.boss) and tick%8~=4 then
  e(4,"Wood",tick%3==0 and 58 or 54,s.kit:range(.22,.41),.085,off)
 end
 -- Counterpoint alternates root, fifth and octave. Keep the low register bounded.
 local bs=dark and {[0]=0,[3]=7,[6]=0,[8]=0,[11]=4,[14]=7} or {[0]=0,[3]=4,[6]=7,[8]=0,[10]=4,[14]=0}
 local delta=bs[tick]
 if delta then
  local n=sc:getNote(d+delta-7)
  if n>43 then n=n-12 end
  local len=(tick==0 or tick==8) and .47 or .32
  e(5,"Bass",n,.91,len,off)
  e(6,"Reed",n+12,.57,len*.77,off)
 end
 if tick==0 or (tick==8 and (s.boss or f>1)) then
  for j=1,3 do
   local n=chord[j]+12
   if n>60 then n=n-12 end
   e(6+j,"Silk",n,.59,1.77)
  end
 end
 if tick==2 or tick==10 or (tick==13 and not dark) then
  for j=1,3 do
   local n=chord[j+1]
   if n<45 then n=n+12 end
   e(9+j,"Tines",n,.48,.32,off)
  end
 end
 local isRest=(bar%4==2 and i>5 and f>0) or (fill and i==8)
 if tick%2==0 and s.melody[i]>0 and not isRest then
  local deg=s.melody[i]
  local n=sc:getNote(deg+7)
  if i==1 or i==5 then -- turn melody towards the nearest chord tone
   local near,best=n,4
   for j=1,4 do
    for oct=0,1 do local q=chord[j]+12*oct
     if math.abs(q-n)<best then best,near=math.abs(q-n),q end
    end
   end
   n=near
  end
  local len=(s.melody[i%8+1]==0) and .74 or .32
  local swap=(bar%4>=2)~=(s.night==true)
  e(13,swap and "Glass" or "Pipe",n,i%2==1 and .68 or .51,len)
  if (s.boss or f==3 or air>.87) and tick%4==0 then
   e(14,swap and "Pipe" or "Glass",n+12,.30,.22)
  end
 elseif tick%2==1 and s.trill==nil and (rush>.69 or fill) and s.orn:chance(fill and .38 or .19) then
  e(14,"Glass",sc:getNote(7+s.walk:next()+2),.33,.13,off)
 end
 if s.trill then
  s.phrase=s.phrase+1
  e(15,"Bird",sc:getNote(12+s.trill[s.phrase]),.71,.19)
  if s.phrase==4 then s.trill=nil end
 elseif f>0 and tick%2==1 then
  local call=s.calls[1+bar%math.min(3,f)]
  if tick>=9 or f>=2 and s.euc[tick+1] or s.boss then
   local ix=1+(i-1)%4
   local q=call[dark and 5-ix or ix]
   e(15,"Bird",sc:getNote(q+7+(tick>=9 and 4 or 0)),.42+.11*air,.21,off)
  end
 end
end
return S
