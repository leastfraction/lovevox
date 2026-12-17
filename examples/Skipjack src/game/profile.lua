-- The file is data only. Checkpoints refer to the start of the stage.
local D=require("charts")
local M={}
local ranges={cga={0,0,1},music={8,0,10},effects={8,0,10},full={0,0,1},integer={0,0,1},diff={2,1,3},shake={1,0,1},sight={1,0,1}}
local path="skipper-1.ini"
function M.load(s)
    local f=love.filesystem
    local text=f.getInfo(path) and f.read(path,8192) or ""
    local raw={}
    for k,v in text:gmatch("([%w_]+)=(%d+)") do raw[k]=tonumber(v) end
    local function val(name,d,a,b)
        local v=raw[name]
        if v and v>=a and v<=b then return v end
        return d
    end
    s.opt={}
    for k,a in pairs(ranges) do s.opt[k]=val(k,a[1],a[2],a[3]) end
    s.best={}
    for i=1,3 do s.best[i]=val("best"..i,0,0,9999999) end
    s.fm=val("fm",984,880,1079)
    if raw.stage and raw.stage>=1 and raw.stage<=5 then
        local r=D.run(val("dial",984,880,1079),val("skill",2,1,3))
        r.stage=raw.stage
        r.loop=val("loop",0,0,999)
        r.lives=val("lives",3,1,9)
        r.score=val("score",0,0,9999999)
        r.discs=val("discs",0,0,15)
        local count=0
        for i=1,#D.mods do
            if raw["mod"..i]==1 and count<r.stage-1 then r.mods[i]=true; count=count+1 end
        end
        s.check=r
    end
end
function M.copy(run)
    local r={}
    for k,v in pairs(run) do r[k]=v end
    r.mods={}
    for k,v in pairs(run.mods) do r.mods[k]=v end
    return r
end
function M.save(s)
    if s.testing then return end
    local data={}
    local function put(k,v) data[#data+1]=k.."="..v.."\n" end
    for k in pairs(ranges) do put(k,s.opt[k]) end
    put("fm",s.fm)
    for i=1,3 do put("best"..i,s.best[i]) end
    local r=s.check
    if r then
        put("stage",r.stage);put("loop",r.loop);put("dial",r.fm);put("skill",r.diff)
        put("score",r.score);put("discs",r.discs);put("lives",r.lives)
        for k in pairs(r.mods) do put("mod"..k,1) end
    end
    local ok=love.filesystem.write(path,table.concat(data))
    if not ok then s.toast="SAVE FAILED";s.toastTime=4 end
end
return M
