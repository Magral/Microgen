local V=require "main.run.combat_math"
local M={duration=6,camp_radius=25}
local function active(boss)
    return (boss.boss_stun or 0)>0
end
M.active=active

-- Направление фиксируется до следующего заряда. Для кольца выбираем
-- промежуток между лучами, для веера и потока — боковую часть мембраны.
function M.charge(sim,boss)
    if not sim.world.layout then return end
    local ring=sim:boss_charged_attack(boss).count==12
    local side=(boss.boss_phase or 1)==2 and -1 or 1
    boss.weak_angle=boss.boss_angle+side*math.pi/3
    boss.weak_half=ring and .21 or .36
    boss.charge_origin=V.point(sim.player.x,sim.player.y)
end

local function aligned(sim,boss,form,origin)
    if boss.kind~="boss" or not boss.weak_angle or active(boss) or boss.hp<=0
        or sim.run_loadout.form~=form or not boss.charge_origin
        or V.distance_squared(sim.player,boss.charge_origin)<45^2 then return end
    local x,y=V.normal(origin.x-boss.pos.x,origin.y-boss.pos.y)
    return x*math.cos(boss.weak_angle)+y*math.sin(boss.weak_angle)>=math.cos(boss.weak_half)
end

function M.in_reach(sim,boss)
    local form=sim.run_loadout.form
    if form=="colony" then
        for _,p in ipairs(sim:clone_positions()) do
            if V.distance_squared(p,boss.pos)<(boss.r+18)^2 and aligned(sim,boss,form,p) then return true end
        end
        return false
    end
    if not aligned(sim,boss,form,sim.player) then return false end
    if form=="predator" then return sim:mouth_contact(boss) and sim.form_action.kind~="dash" end
    local rank=sim.build:rank("acid")
    return rank>0 and V.distance_squared(sim.player,boss.pos)<
        sim:_attack_reach(boss,require("main.run.organ_attack").acid_reach(sim,rank))^2
end

function M.contact(sim,boss,form,origin,amount)
    if not aligned(sim,boss,form,origin) then return end
    boss.stagger=math.min(1,(boss.stagger or 0)+amount)
    if boss.stagger<.999999 then return end
    boss.stagger,boss.boss_stun=0,M.duration
    boss.boss_windup,boss.boss_exposed,boss.shot_cd=0,M.duration,1.1
    boss.weak_angle,boss.charge_origin,boss.camp_origin=nil,nil,nil
    boss.vel=V.point()
    sim:_effect("pulse",boss.pos,boss.r*1.35,.6)
    sim:_message("Босс оглушён · 6 с")
end

function M.tick(boss,dt)
    if not active(boss) then return false end
    boss.boss_stun=math.max(0,boss.boss_stun-dt)
    boss.boss_exposed=boss.boss_stun
    return true
end

-- Серия залпов с одной позиции подавляет восстановление, пока игрок
-- не выйдет из зоны. Короткая остановка для атаки безопасна.
function M.volley(sim,boss)
    if not sim.world.layout then return end
    if not boss.camp_origin or V.distance_squared(sim.player,boss.camp_origin)>M.camp_radius^2 then
        boss.camp_origin=V.point(sim.player.x,sim.player.y)
        boss.camp_count=0
    end
    boss.camp_count=boss.camp_count+1
end

function M.suppressed(sim)
    if not sim.boss_spawned then return false end
    for _,boss in ipairs(sim.enemies) do
        if boss.kind=="boss" and boss.camp_origin and (boss.camp_count or 0)>=2
            and V.distance_squared(sim.player,boss.camp_origin)<=M.camp_radius^2
            and V.distance_squared(sim.player,boss.pos)<=460^2 and not sim:_safe_zone(sim.player) then return true end
    end
    return false
end

return M
