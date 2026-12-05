-- Визуальный жизненный цикл. Не меняет HP, время захвата, награды,
-- физику или состав съедобных останков.
local Animation=require "visual_core.animation"
local M={}
function M.digestion(progress)
    return Animation.smoothstep(.48,1,progress or 0)
end
function M.breakup(progress)
    return Animation.smoothstep(.22,1,progress or 0)
end
function M.release(delay)
    return Animation.smoothstep(0,.10,.10-math.max(0,delay or 0))
end
function M.glow(tier,time,seed,dense)
    if dense or tier<3 then return 0 end
    return .09+.045*Animation.pulse(time,2.4,(seed or 0)%17/17)
end
function M.wound(previous,target,dt)
    if previous==nil or target>=previous then return target end
    local next_value=Animation.damp(previous,target,7,math.max(0,math.min(.1,dt or 0)))
    if next_value-target<.001 then return target end
    return next_value
end
function M.test()
    assert(M.digestion(0)==0 and M.digestion(.48)==0 and M.digestion(1)==1)
    assert(M.breakup(0)==0 and M.breakup(1)==1)
    assert(M.release(.1)==0 and M.release(0)==1 and M.release(.05)>.49 and M.release(.05)<.51)
    assert(M.glow(2,0,1,false)==0 and M.glow(3,0,1,true)==0)
    assert(M.glow(3,0,1,false)>=.09 and M.glow(3,1,1,false)<=.135001)
    local previous=0
    for i=0,100 do
        local v=M.digestion(i/100)
        assert(v>=previous and v<=1)
        previous=v
    end
    assert(M.wound(nil,.7,0)==.7 and M.wound(.2,.7,0)==.7)
    assert(M.wound(.7,.2,0)==.7)
    local healed=M.wound(.7,.2,.1)
    assert(healed>.2 and healed<.7)
    for i=1,20 do healed=M.wound(healed,.2,.1) end
    assert(healed==.2)
end
return M
