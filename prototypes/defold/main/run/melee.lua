-- Реакция привязана к фактически списанной ткани. Урон и выбор цели
-- остаются у органа, чтобы удар не мог обойти лимит ткани.
local V=require "main.run.combat_math"
local Curve=require "visual_core.animation"
local M={}
local strength={fist=64,blade=32,ram=128}
local organ={fist="tentacle",blade="cilia",ram="devour"}

function M.contact(sim,enemy,kind,critical)
    local x,y,d=V.normal(enemy.pos.x-sim.player.x,enemy.pos.y-sim.player.y)
    if d<.01 then x,y=math.cos(sim.facing),math.sin(sim.facing) end
    local heavy=strength[kind]
    local boss=enemy.kind=="boss" or enemy.kind=="miniboss"
    local evolved=sim.build:evolved(organ[kind] or kind)
    -- Не выбиваем из пасти доступную для поглощения добычу.
    if heavy and (kind=="ram" or evolved) and not boss and (enemy.crown_time or 0)<=0
        and (enemy.grasp or 0)<=0 and sim:_blocks_body(enemy,sim:body_radius()) then
        local force=heavy*math.min(1,sim:body_radius()/math.max(1,enemy.r))
        local old=enemy.impulse or V.point()
        enemy.impulse=V.point(old.x+x*force,old.y+y*force)
    end
    local rank=sim.build:rank(organ[kind] or kind)
    local size=sim:body_radius()
    local contact=V.offset(sim.player,V.angle(x,y),math.max(size*.8,d-enemy.r*.72))
    local impact={heading=V.angle(x,y),origin=sim.player,style=kind,critical=critical,
        power=math.min(rank,8)/8,evolved=evolved}
    sim:_effect("impact",contact,size,.26,impact)
    -- Кэш отрисовки не входит в сохранение и не держит удалённые цели.
    sim.recoils=sim.recoils or setmetatable({},{__mode="k"})
    sim.recoils[enemy]={at=sim.elapsed,x=x,y=y,weight=(boss and .24 or 1)*(heavy and 1 or .58)}
    if (heavy or critical) and sim.elapsed>=(sim.next_hitstop or 0) then
        sim.next_hitstop=sim.elapsed+.38
        sim.hitstop=critical and .04 or (kind=="ram" and .035 or .025)
    end
end

function M.recoil(sim,enemy)
    local hit=sim.recoils and sim.recoils[enemy]
    if not hit then return 0,0,0 end
    local age=sim.elapsed-hit.at
    if age>=.21 then sim.recoils[enemy]=nil;return 0,0,0 end
    local force=hit.weight*(1-Curve.smoothstep(.03,.21,age))
    local push=math.min(14,enemy.r*.22)*force
    local x,y=enemy.pos.x,enemy.pos.y
    local tx,ty=sim.world:move_body(x,y,hit.x*push,hit.y*push,math.min(26,enemy.r*.6))
    return force*math.cos(age*20),tx-x,ty-y
end

-- Пауза расходуется по настенным часам. Серия целей не суммирует задержки.
function M.advance(sim,dt)
    local delay=sim.hitstop or 0
    local spent=math.min(dt,delay)
    sim.hitstop=delay-spent
    return dt-spent
end
function M.haptic(step,sim,enabled,focused,bridge)
    if step>0 and (sim.hitstop or 0)>0 and enabled and focused and bridge and bridge.haptic then
        bridge.haptic()
    end
end
return M
