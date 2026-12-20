-- Repeatable no-cheat flight controller used for balance and release tests.
-- The pilot knows the chart, but can only operate the player's controls.
local D=require("charts")
local abs=math.abs
local P={}
function P.fly(w,style)
    local p=w.p
    local k={dir=0,v=0}
    if w.state=="dock" then w:launch(1);return k end
    if w.state~="live" or w.fanfare>0 then return k end
    local best,nextA=100000,nil
    for _,a in ipairs(w.posts) do
        if a.hp>0 then
            local u=w:delta(a.x,p.x)
            local d=abs(u)+(p.dir*u<0 and 180 or 0)
            if p.dir*u< -4 and p.dir*u> -48 then d=d+200 end
            if a.sd*(p.y-D.sea)<0 then d=d+45 end
            if d<best then best,nextA=d,a end
        end
    end
    local boss=w.boss
    if boss then nextA=boss end
    if not nextA then return k end
    local dx=w:delta(nextA.x,p.x)
    local sd=D.sign(nextA.y-D.sea)
    local need=sd*65+D.sea
    if boss or p.bombs<=0 or style=="gun" then need=nextA.y end
    if boss and abs(dx)<45 then need=D.sea+sd*83 end
    if abs(dx)>35 then k.dir=D.sign(dx) end
    local err=need-p.y-p.vy*.067
    k.v=math.abs(err)<4 and 0 or D.sign(err)
    
    local x,_,_,_,ds=w:arc()
    local line=abs(w:delta(x,nextA.x))
    if p.bombs>0 and p.fuse<=0 and ds==sd and line<19 and style~="gun" then k.drop=true end
    k.fire=boss~=nil or p.bombs<=0 or style=="gun" or abs(dx)>170
    if style=="show" then
        k.drop=k.drop and #w.bombs==0
        k.fire=p.bombs<=0 or w.pending==1
    end
    if p.hp<=1 and not p.auto and not boss and p.fuel>8 and style~="reckless" then w:recall() end
    return k
end
return P
