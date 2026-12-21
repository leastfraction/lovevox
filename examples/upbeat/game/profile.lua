-- Non-executable, versioned, bounded integer profiles. One autosaved deck,
-- independent of the scratch sequencer and the three best runs.
local fs=love.filesystem
local D=require("charts")
local P={}
local function defaults()
 return {seed=909,skill=2,music=8,effects=7,full=0,integer=0,shake=1,glow=3,sync=4,
   high1=0,high2=0,high3=0,best1=0,best2=0,best3=0,wins=0}
end
local function lines(text)
 local out={}
 for k,n in text:gmatch("(%w+)=(%d+)") do out[k]=n end
 return out
end
local function list(s,limit)
 local a={}
 if not s then return a end
 for digit in s:gmatch("%d") do a[#a+1]=math.min(limit,tonumber(digit)) end
 return a
end
local function parse(t)
 local n=tonumber(t.deck)
 if not n or n<16 or n>80 or n%16~=0 or #(t.tapes or "")~=n or t.tapes:find("[^01]") then return nil end
 if #(t.choices or "")~=n/16 or t.choices:find("[^12]") or #(t.tune or "")~=16 then return nil end
 local r={deck=n,tapes=t.tapes,tune=list(t.tune,8),choices=list(t.choices,2)}
 for k,range in pairs({seed={1,9999},skill={1,3},score={0,1e7},time={0,1e11},best={0,96},found={0,24},falls={0,1e7}}) do
  local a=tonumber(t[k])
  if not a or a<range[1] or a>range[2] then return nil end
  r[k]=a
 end
 r.time=r.time*.01
 return r
end
function P.load(blank)
 local o=defaults()
 if blank then return o end
 local ranges={seed={1,9999},skill={1,3},glow={0,4},music={0,10},effects={0,10},integer={0,1},full={0,1},shake={0,1},sync={0,15}}
 local t=lines(fs.read("upbeat1.ini") or "")
 for k,v in pairs(o) do
  local r=ranges[k] or {0,1e10}
  o[k]=D.clamp(tonumber(t[k]) or v,r[1],r[2])
 end
 local m
 if #(t.keys or "")==16 and #(t.patch or "")==5 and not t.patch:find("[^12]") then
  m={pattern=list(t.keys,8),choices=list(t.patch,2),key=D.clamp(tonumber(t.tonic) or 1,1,4),
   tempo=D.clamp(tonumber(t.tempo) or 128,80,172),seed=D.clamp(tonumber(t.mixseed) or 909,1,9999)}
 end
 return o,parse(lines(fs.read("deck1.ini") or "")),m
end
local function write(path,t)
 local a={}
 if t then
  for k,v in pairs(t) do a[#a+1]=k.."="..(type(v)=="table" and table.concat(v) or v) end
 end
 table.sort(a)
 return fs.write(path,table.concat(a,"\n"))
end
function P.write(o,s,m)
 local a,b=D.copy(o),s and D.copy(s)
 if m then
  a.keys,a.patch,a.tonic,a.tempo,a.mixseed=m.pattern,m.choices,m.key,m.tempo,m.seed
 end
 if b then b.time=math.floor(b.time*100+.5) end
 return write("upbeat1.ini",a) and write("deck1.ini",b)
end
return P
