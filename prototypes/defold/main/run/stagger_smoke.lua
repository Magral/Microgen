local Simulation=require "main.run.simulation"
local V=require "main.run.combat_math"

local function verify(form)
    local sim=Simulation.new(147,nil,nil,form,{seed=147,form=form,branch=form})
    sim.enemies,sim.residents,sim.boss_spawned,sim.level={},{},true,10
    sim.upgrades.regen=1
    local boss=assert(sim:spawn_enemy(V.offset(sim.player,0,800),"boss"))
    boss.r,boss.hp,boss.max_hp,boss.shot_cd=140,5000,5000,0
    sim.player=V.offset(boss.pos,0,185)
    sim.facing=math.pi
    sim:_boss_windup(boss,.01)
    assert(boss.weak_angle,"Нет заряда")
    local Stagger=require "main.run.boss_stagger"
    assert(not Stagger.in_reach(sim,boss))
    local function attack()
        sim.cooldowns.bite=0
        sim:_attack(.1)
    end
    for i=1,21 do attack() end
    assert((boss.stagger or 0)==0)
    sim.player=V.offset(boss.pos,boss.weak_angle,185)
    sim.facing=boss.weak_angle+math.pi
    sim.elapsed=sim.facing/1.6
    assert(Stagger.in_reach(sim,boss),form)
    attack()
    local partial=boss.stagger
    assert(partial and partial>0,form)
    sim=assert(Simulation.restore(sim:snapshot()))
    boss=sim.enemies[1]
    assert(boss.stagger==partial)
    for i=1,21 do
        attack()
        if boss.boss_stun then break end
    end
    assert(boss.boss_stun==6 and boss.boss_exposed==6 and boss.boss_windup==0 and boss.stagger==0,form)
    sim=assert(Simulation.restore(sim:snapshot()))
    boss=sim.enemies[1]
    local shots,x,hp=#sim.shots,boss.pos.x,boss.hp
    sim:hit_enemy(boss,10,"tentacle")
    local damage=hp-boss.hp
    for i=1,6 do sim:_update_enemy(1,1,sim:body_radius(),false) end
    assert(boss.boss_stun==0 and #sim.shots==shots and boss.pos.x==x)
    hp=boss.hp
    sim:hit_enemy(boss,10,"tentacle")
    assert(damage>hp-boss.hp)
    for i=1,2 do
        sim:_boss_windup(boss,4)
        sim:_boss_windup(boss,2)
    end
    assert(#sim.shots>shots and sim:regeneration()==0)
    sim.player.x=sim.player.x+80
    assert(sim:regeneration()>0)
end

return function()
    for _,form in ipairs({"predator","toxic","colony"}) do verify(form) end
    print("MICROGEN MG34 READY")
end
