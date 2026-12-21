-- Text only. Checkpoint resumes preserve the melody, collectibles and rescued calls.
local fs=love.filesystem
local M={}
local function path(b) return b.assist and "soft.txt" or "arcade.txt" end
function M.load(b)
 b.save={};b.check=nil;b.top=1
 local file=fs.getInfo(path(b)) and fs.read(path(b))
 if not file then b.select=1;return end
 for line in file:gmatch("[^\r\n]+") do
  local i,score,num=line:match("^best ([1-6]) (%d+) ([0-3])$")
  if i then
   i=tonumber(i);b.save[i]={best=tonumber(score),birds=tonumber(num)}
   b.top=math.min(6,math.max(b.top,i+1))
  end
  local route,seed,pts,found,melody,pos,night,falls=line:match("^post ([1-6]) (%d+) (%d+) ([01]+) ([0-8]+) ([1-8]) ([01]) (%d+)$")
  if route and #melody==8 and tonumber(seed)<=4294967295 then
   b.check={route=tonumber(route),seed=tonumber(seed),pts=tonumber(pts),found=found,
    melody=melody,pos=tonumber(pos),night=night=="1",falls=tonumber(falls)}
  end
 end
 b.select=b.check and b.check.route or b.top
end
local function write(b)
 local lines={"BELLHOP 1"}
 for i=1,6 do
  if b.save[i] then lines[#lines+1]="best "..i.." "..b.save[i].best.." "..b.save[i].birds end
 end
 local c=b.check
 if c then lines[#lines+1]=table.concat({"post",c.route,c.seed,c.pts,c.found,c.melody,c.pos,c.night and "1" or "0",c.falls}," ") end
 local ok,err=fs.write(path(b),table.concat(lines,"\n"))
 if not ok then print(err);b.a.message="SAVE FAILED" end
end
function M.post(b)
 local w=b.w
 local found={}
 for i,o in ipairs(w.items) do found[i]=o.got and 1 or 0 end
 b.check={route=w.route,seed=w.seed,pts=w.points,found=table.concat(found),melody=table.concat(b.a.s.melody),
  pos=b.a.s.write,night=w.night,falls=w.falls}
 write(b)
end
function M.restore(b)
 local w,c,s=b.w,b.check,b.a.s
 w.x=w.flags[2].x;w.spawn={w.x,180};w.cam=w.x-130;w.flags[2].used=true;w.check=2
 w.ground=nil;w.points=c.pts;w.falls=c.falls;w.night=c.night
 for i,o in ipairs(w.items) do
  if c.found:sub(i,i)=="1" then o.got=true
   if o.bird then w.found=w.found+1;require("score").free(s)
   else w.collected=w.collected+1 end
  end
 end
 for j=1,8 do s.melody[j]=tonumber(c.melody:sub(j,j)) end
 s.write=c.pos
 for _,o in ipairs(w.seals) do if o.x<w.x then o.used=true end end
end
function M.finish(b)
 local w=b.w
 local old=b.save[w.route] or {}
 b.save[w.route]={best=math.max(w.points,old.best or 0),birds=math.max(old.birds or 0,w.found)}
 if b.check and b.check.route==w.route then b.check=nil end
 b.top=math.min(6,math.max(b.top,w.route+1))
 write(b)
end
return M
