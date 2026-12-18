local Catalog=require "main.run.catalog"
local V=require "main.run.combat_math"
local Curve=require "visual_core.animation"
local M={windup=.18,contact=.08,release=.42,bite_decay=4.5}

function M.aim(sim,x,y,manual)
    sim.aim_x,sim.aim_y=nil,nil
    if manual and x*x+y*y>.12^2 then sim.aim_x,sim.aim_y=V.normal(x,y) end
end

-- Приоритет в конусе 90°, затем обычное наведение в любом направлении.
function M.score(sim,target)
    local dx,dy=target.pos.x-sim.player.x,target.pos.y-sim.player.y
    local d=dx*dx+dy*dy
    if sim.aim_x and dx*sim.aim_x+dy*sim.aim_y>=math.sqrt(d*.5) then return d end
    return sim.aim_x and d+1e9 or d
end

function M.lash_reach(sim,rank)
    return (165+rank*12)*sim.build:specialization_value("tentacle","reach_mult")*sim:ability_scale()
end

function M.acid_reach(sim,rank)
    return (75+rank*9)*sim.build:specialization_value("acid","radius_mult")*sim:ability_scale()
end

function M.volley(sim,rank)
    return math.min(7,Catalog.shot_count(rank)+sim.build:specialization_bonus("spikes","shot_bonus"))
end

-- Отсчёт от подтверждённого удара, включая первый удар без перезарядки.
-- Пик на контакте, затем обратный изгиб при втягивании.
function M.stroke(effect)
    local age=effect.max-effect.life
    local flash=1-Curve.smoothstep(.035,.15,age)
    local bend=1-1.6*Curve.smoothstep(0,.16,age)+.6*Curve.smoothstep(.16,M.release,age)
    return flash,bend
end

function M.jaw_gap(age)
    return 1-Curve.smoothstep(0,.075,age)
end

function M.extension(effect)
    local age=effect.max-effect.life
    return 1-Curve.smoothstep(M.contact,effect.max,age)
end

function M.prepare(sim)
    local cd=sim.cooldowns and sim.cooldowns.tentacle or 0
    if cd<=0 or cd>M.windup then return 0 end
    return Curve.smoothstep(0,M.windup,M.windup-cd)
end
return M
