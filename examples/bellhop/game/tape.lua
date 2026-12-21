-- Rolling score export. The mixer's 16th-note controller readbacks become tracker automation.
-- FX, dynamics between ticks and sub-line gates belong to the WAV take.
local sv=require("sunvox")
local char,pack,round=string.char,love.data.pack,function(x) return math.floor(x+.5) end
local function be(fmt,...) return pack("string",">"..fmt,...) end
local function vlq(v)
 local out=char(v%128)
 while v>=128 do v=math.floor(v/128);out=char(128+v%128)..out end
 return out
end
local parts={{"Clockwork",0,4,9,0},{"Bass",5,5,0,38},{"Reed",6,6,1,81},{"Silk",7,9,2,48},
 {"Tines",10,12,3,5},{"Tune",13,13,4,78},{"Spark",14,14,5,10},{"Birds",15,15,6,14}}
local drums={[0]=36,38,40,42,37}
local function midi(rows,name)
 local tracks={}
 local finish=#rows*120
 local function track(n,data)
  local bytes=char(0,255,3)..vlq(#n)..n..data..char(255,47,0)
  tracks[#tracks+1]="MTrk"..be("I4",#bytes)..bytes
 end
 track(name,char(0,255,81,3)..be("I3",round(60000000/rows[1].bpm))..char(0,255,88,4,4,2,24,8)..vlq(finish))
 for _,part in ipairs(parts) do
  local ev,prev={},{}
  local channel=part[4]
  for j,row in ipairs(rows) do
   for _,n in ipairs(row.events) do
    if n.track>=part[2] and n.track<=part[3] then
     local key=drums[n.track] or n.note+11
     local at=(j-1)*120+round(n.offset*480)
     local off={math.min(finish,at+round(n.durationBeats*480)),0,char(128+channel,key,0)}
     if prev[key] then prev[key][1]=math.min(prev[key][1],at) end
     prev[key]=off
     ev[#ev+1]={at,1,char(144+channel,key,round(n.vel*127))}
     ev[#ev+1]=off
    end
   end
  end
  table.sort(ev,function(x,y) return x[1]<y[1] or x[1]==y[1] and x[2]<y[2] end)
  local t=0
  local buf={channel==9 and "" or char(0,192+channel,part[5])}
  for _,e in ipairs(ev) do buf[#buf+1]=vlq(e[1]-t)..e[3];t=e[1] end
  buf[#buf+1]=vlq(finish-t)
  track(part[1],table.concat(buf))
 end
 local buf={}
 for j,row in ipairs(rows) do
  for k,v in ipairs(row.knobs) do
   buf[#buf+1]=vlq(j>1 and k==1 and 120 or 0)..char(191,19+k,round(v*127))
  end
 end
 track("Dials CC 20-25",table.concat(buf)..vlq(120))
 return "MThd"..be("I4I2I2I2",6,1,#tracks,480)..table.concat(tracks)
end
local function tracker(p,rows,name,controls)
 assert(p:setName(name))
 local count=#rows*2
 assert(p:withLock(function()
  for i=0,p:patternCount()-1 do
   local exists=pcall(p.patternInfo,p,i)
   if exists then assert(p:removePattern(i)) end
  end
  local function pat(title,n,id)
   return assert(p:newPattern{tracks=n,lines=count,y=id*32,name=title,iconSeed=id+199})
  end
  local function put(id,x,y,e) assert(p:setPatternEvent(id,x,y,e)) end
  local time=pat("8 LPB",2,0)
  put(time,0,0,{ctl=15,ctlVal=3}); put(time,1,0,{ctl=31,ctlVal=rows[1].bpm})
  local track={}
  for j,part in ipairs(parts) do
   local id=pat(part[1],part[3]-part[2]+1,j)
   for k=part[2],part[3] do track[k]={id,k-part[2]} end
  end
  local auto=pat("Macro motion",#controls,9)
  for j,row in ipairs(rows) do
   local y=(j-1)*2
   for _,n in ipairs(row.events) do
    local lane=track[n.track]
    put(lane[1],lane[2],y,{note=n.note,module=n.module,vel=1+round(n.vel*128),ctl=n.offset>0 and 29 or 0,ctlVal=n.offset>0 and 1 or 0})
    local stop=math.min(count-1,y+math.max(1,round(n.durationBeats*8)))
    put(lane[1],lane[2],stop,{note="off"})
   end
   for k,c in ipairs(controls) do
    if j==1 or row.ctl[k]~=rows[j-1].ctl[k] then
     put(auto,k-1,y,{module=c[1],ctl=(c[2]+1)*256,ctlVal=row.ctl[k]})
    end
   end
  end
  return true
 end))
 return assert(p:saveToString())
end
return function(a,stem)
 local s=a.s
 if s.step<1 then return nil,"PLAY A FEW NOTES FIRST" end
 stem=stem or a.path()
 local name="Bellhop - "..require("routes")[s.route][1]
 local rows={}
 for k=math.max(0,s.step-127),s.step do rows[#rows+1]=s.history[k%128+1] end
 local p=assert(sv.load(assert(a.p:saveToString())))
 local ok,data=pcall(tracker,p,rows,name,a.controls)
 assert(p:close())
 if not ok then error(data) end
 local bytes=midi(rows,name)
 assert(love.filesystem.write(stem..".sunvox",data))
 assert(love.filesystem.write(stem..".mid",bytes))
 return stem
end
