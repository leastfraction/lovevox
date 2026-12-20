-- A studio pressing of the eight-bar station theme. Keep the editable
-- tracker and type-1 MIDI versions separate from the live, continuous tape.
local sv=require("sunvox")
local D=require("charts")
local fs=love.filesystem
local M={}
local function round(v) return math.floor(v+.5) end
local function pack(fmt,...) return love.data.pack("string",">"..fmt,...) end
local char=string.char
local function vlq(v)
    local s=char(v%128)
    v=math.floor(v/128)
    while v>0 do
        s=char(128+v%128)..s
        v=math.floor(v/128)
    end
    return s
end
local names={"Carrier","Drums","Bass","Bells","Lead","Snare","Chords","Arp"}
local group={Pilot=1,Kick=2,Dust=2,Bass=3,Bells=4,Lead=5,Snare=6,Rim=6,Pad=7,Ripple=8}
local drum={Kick=36,Dust=42,Snare=38,Rim=37}
local gm={89,0,38,10,80,0,90,81}
local function midi(notes,song,tempo)
    local ppq=480
    local tracks={}
    local function track(name,content)
        local s=char(0,255,3)..vlq(#name)..name..content..char(255,47,0)
        tracks[#tracks+1]="MTrk"..pack("I4",#s)..s
    end
    track(song,char(0,255,81,3)..pack("I3",round(60000000/tempo))..
          char(0,255,88,4,4,2,24,8)..vlq(32*ppq))
    for i,name in ipairs(names) do
        local chan=(i==2 or i==6) and 9 or i-1
        local ev={}
        local function add(at,note,vel)
            ev[#ev+1]={at=at,vel=vel,msg=char(144+chan,note,vel)}
        end
        local playing={}
        for _,n in ipairs(notes) do
            if group[n.module]==i then
                local num=drum[n.module] or n.pitch+11
                local t=round(n.t*ppq)
                if playing[num] then playing[num].at=math.min(t,playing[num].at) end
                add(t,num,round(n.vel*127))
                add(math.min(32*ppq,round((n.t+n.d)*ppq)),num,0)
                playing[num]=ev[#ev]
            end
        end
        if #ev>0 then
            table.sort(ev,function(a,b) return a.at==b.at and a.vel<b.vel or a.at<b.at end)
            local last=0
            local bytes={chan~=9 and char(0,192+chan,gm[i]) or ""}
            for _,e in ipairs(ev) do
                bytes[#bytes+1]=vlq(e.at-last)..e.msg
                last=e.at
            end
            bytes[#bytes+1]=vlq(32*ppq-last)
            track(name,table.concat(bytes))
        end
    end
    return "MThd"..pack("I4I2I2I2",6,1,#tracks,ppq)..table.concat(tracks)
end
local function arrange(p,notes,song,tempo)
    local slot,raw=p.slot,sv.raw()
    assert(p:setName(song))
    assert(p:withLock(function()
        for i=0,raw.sv_get_number_of_patterns(slot)-1 do
            if raw.sv_get_pattern_lines(slot,i)>0 then assert(raw.sv_remove_pattern(slot,i)==0) end
        end
        local groups={}
        local function pattern(name,count,row)
            local id=raw.sv_new_pattern(slot,-1,0,row*32,count,256,193+row,name)
            assert(id>=0)
            return id
        end
        local function event(id,tr,y,n,v,m,fx,par)
            assert(raw.sv_set_pattern_event(slot,id,tr,y,n,v,m,fx or 0,par or 0)==0)
        end
        local conductor=pattern("Clock",2,0)
        event(conductor,0,0,0,0,0,0x0F,3)
        event(conductor,1,0,0,0,0,0x1F,tempo)
        local lanes={1,2,1,2,1,3,3,1}
        local tracks={[0]=0,0,1,2,0,0,1,0,0,1,0,1,2,0}
        for _,n in ipairs(notes) do
            local g=group[n.module]
            if not groups[g] then groups[g]=pattern(names[g],lanes[g],g) end
            local tr=tracks[n.track]
            local y=round(n.t*8)
            local off=math.min(255,math.max(y+1,round((n.t+n.d)*8)))
            -- Note lengths quantize to the 8 LPB grid. A one-tick delay
            -- approximates the small swing on odd sixteenths.
            local delay=n.t*8-y>.1
            event(groups[g],tr,y,n.pitch,1+round(n.vel*128),p:module(n.module)+1,delay and 0x1D or 0,delay and 1 or 0)
            if off>y then event(groups[g],tr,off,sv.NOTE_OFF,0,0) end
        end
        return true
    end))
    return assert(p:saveToString())
end
function M.write(radio,notes)
    local label=radio.chart.song.." "..D.channel(radio.fm)
    local name="Skipjack-"..radio.fm.."-"..radio.level.."-"..os.date("%Y%m%d-%H%M%S")
    local stem=name
    local n=1
    while fs.getInfo(stem..".sunvox") or fs.getInfo(stem..".mid") do n=n+1;stem=name.."-"..n end
    local data=midi(notes,label,radio.bpm)
    -- Work in a fresh slot. No patterns, transport or note-offs on the live
    -- bus are touched by the exporter, even when the tape is running.
    local original=assert(radio.music:saveToString())
    local p=assert(sv.load(original))
    local ok,bytes=pcall(arrange,p,notes,label,radio.bpm)
    assert(p:close())
    if not ok then error(bytes) end
    assert(fs.write(stem..".sunvox",bytes))
    assert(fs.write(stem..".mid",data))
    return stem
end
return M
