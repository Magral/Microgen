local Attack=require "main.run.organ_attack"
local V=require "main.run.combat_math"
local Simulation=require "main.run.simulation"
local Catalog=require "main.run.catalog"
local M={}

local function effect(sim,kind)
    for _,fx in ipairs(sim.effects) do
        if fx.type==kind then return fx end
    end
end

local function ram(sim)
    sim.build.organs={devour=6,chemoreceptor_ridge=6}
    sim.build.adaptations.magnet=3
    sim.build.stats.evolutions.chemoreceptor_ridge=true
    assert(sim:activate_form_ability(1,0))
    sim:_advance_dash(1/60)
end

local function melee_capture(sim,enemy,name)
    local rank=name=="melee_low" and 1 or 8
    local radius=sim:body_radius()
    local function target(x,y)
        local e=enemy("hunter",x,y,radius*.53)
        e.hp,e.max_hp,e.tissue_budget=1000,1000,1000
        return e
    end
    local prey=target(radius*1.52,0)
    if name=="melee_fist" then
        sim.build.organs={tentacle=rank}
        sim:_tentacle(rank,1,1,{})
    elseif name=="melee_ram" then
        ram(sim)
    else
        sim.build.organs={cilia=rank}
        sim.build.stats.evolutions.cilia=name=="melee_evolved"
        target(radius*1.16,radius*1.16)
        target(radius*1.16,-radius*1.16)
        sim:_cilia(rank,sim:ability_scale(),{})
    end
    assert(prey.hp<1000 and effect(sim,"impact"))
end

local function check_melee()
    local Melee=require "main.run.melee"
    local sim=Simulation.new(147,nil,nil,"predator",{form="predator",branch="predator",seed=147})
    sim.enemies,sim.residents={},{}
    local function target(x,y)
        local e=assert(sim:spawn_enemy({x=sim.player.x+x,y=sim.player.y+y},"hunter"))
        e.r,e.hp,e.max_hp,e.tissue_budget=12,1000,1000,1000
        return e
    end
    sim.facing=0
    sim.build.organs={tentacle=1}
    local prey=target(sim:body_radius()+14,0)
    sim:_tentacle(1,1,1,{})
    assert(effect(sim,"impact").style=="fist" and not effect(sim,"lash"))
    assert(not prey.impulse and Melee.recoil(sim,prey)>0 and sim.hitstop==.025)
    local taps=0
    local bridge={haptic=function() taps=taps+1 end}
    Melee.haptic(.01,sim,false,true,bridge)
    Melee.haptic(.01,sim,true,false,bridge)
    Melee.haptic(0,sim,true,true,bridge)
    Melee.haptic(.01,sim,true,true,bridge)
    assert(taps==1)
    assert(Melee.advance(sim,.02)==0 and math.abs(Melee.advance(sim,.02)-.015)<1e-6)
    local pos=prey.pos
    local wall=sim.world
    while wall:walkable(pos.x+1,pos.y,7.2) do pos=V.offset(pos,0,1) end
    prey.pos=pos
    local _,push=Melee.recoil(sim,prey)
    assert(push==0 and wall:walkable(pos.x,pos.y,7.2))
    sim.elapsed=sim.elapsed+.5
    assert(Melee.recoil(sim,prey)==0)
    sim.effects,sim.enemies={},{}
    sim.build.organs={cilia=1}
    local edge,outside,rear=target(110,0),target(111,0),target(-10,0)
    local flank=target(25,60)
    sim:_cilia(1,1,{})
    assert(edge.hp<1000 and outside.hp==1000 and rear.hp==1000 and flank.hp==1000)
    assert(effect(sim,"impact").style=="blade")
    edge.kind,edge.boss_exposed,edge.impulse="boss",1,nil
    sim.effects={}
    sim:_cilia(1,1,{})
    assert(effect(sim,"impact").critical and not edge.impulse and sim.hitstop==.025)
    sim.enemies,sim.effects={},{}
    local evolved=target(110,0)
    local food=target(75,0)
    food.r=sim:body_radius()*.5
    evolved.r=sim:body_radius()
    sim.build.organs.cilia=8
    sim.build.stats.evolutions.cilia=true
    sim:_cilia(8,1,{})
    assert(not food.impulse and evolved.impulse.x>0 and effect(sim,"blades").evolved)
    sim.enemies,sim.effects={},{}
    local victim=target(sim:body_radius()+12,0)
    victim.r=sim:body_radius()
    ram(sim)
    assert(effect(sim,"impact").style=="ram")
    assert(victim.impulse.x>0)
    local hp=victim.hp
    sim:_advance_dash(.1)
    assert(victim.hp==hp and hp<1000)
    print("MICROGEN MG57 MELEE READY fist=1 blade=1 ram=1")
end

function M.capture(sim,enemy,name)
    local spikes=name:find("spike")~=nil
    local rank=name:find("low") and 1 or 8
    sim.build.organs={[spikes and "spikes" or "tentacle"]=rank}
    sim.facing=0
    if name:match("^melee_") then return melee_capture(sim,enemy,name) end
    if name:match("^bite_") then
        sim.build.organs={devour=rank}
        local prey=enemy("hunter",sim:body_radius()+52,0,65)
        prey.hp,prey.max_hp,prey.tissue_budget=1000,1000,1000
        sim:_bite({})
        local bite=assert(effect(sim,"bite"))
        assert(prey.hp<1000)
        if name=="bite_closed" then
            bite.life=bite.max-.08
            sim.bite_flash=1-.08*Attack.bite_decay
        end
        return
    end
    local target=enemy("hunter",400,0,72)
    target.hp,target.max_hp,target.tissue_budget=1000,1000,1000
    if not spikes and rank>1 then
        for _,sign in ipairs({-1,1}) do enemy("hunter",292,sign*205,55) end
    end
    Attack.aim(sim,1,0,true)
    sim:_attack(1/60)
    if spikes then
        assert(#sim.shots==Attack.volley(sim,rank))
        if name=="spike_contact" then
            for i=1,60 do
                sim.elapsed=sim.elapsed+1/60
                sim:_update_shots(1/60)
                if effect(sim,"spike_hit") then break end
            end
            assert(target.hp<1000 and effect(sim,"spike_hit"))
            return
        end
        for i=1,32 do sim.elapsed=sim.elapsed+1/60;sim:_update_shots(1/60) end
        assert(#sim.shots>0)
    else
        assert(target.hp<1000)
        if name=="arm_windup" then
            sim.effects={}
            sim.cooldowns.tentacle=.025
        elseif name=="arm_return" then
            for _,fx in ipairs(sim.effects) do fx.life=math.max(.01,fx.max-.29) end
        end
    end
end

function M.run()
    check_melee()
    local test=Simulation.new(147)
    test.enemies,test.residents={},{}
    test.build.organs={devour=1}
    test.facing=0
    local prey=assert(test:spawn_enemy(V.offset(test.player,math.pi,test:body_radius()),"hunter"))
    prey.r=10
    prey.hp,prey.max_hp,prey.tissue_budget=1000,1000,1000
    test:_bite({})
    assert(not effect(test,"bite") and prey.hp==1000)
    test:_shot(test.player,{x=450,y=0},12,false)
    for _=1,120 do test:_update_shots(1/60) end
    assert(not effect(test,"spike_hit"))
    test.facing=math.pi
    test:_bite({})
    assert(effect(test,"bite") and prey.hp<1000)

    local hit={max=Attack.release,life=Attack.release}
    local flash,bend=Attack.stroke(hit)
    assert(flash==1 and bend==1)
    hit.life=hit.max-.16
    flash,bend=Attack.stroke(hit)
    assert(flash==0 and bend<0 and Attack.extension(hit)<1)
    hit.life=0
    flash,bend=Attack.stroke(hit)
    assert(flash==0 and math.abs(bend)<1e-6 and Attack.extension(hit)==0)
    for _,rank in ipairs({1,8}) do
        local sim=Simulation.new(147)
        sim.enemies,sim.residents={},{}
        sim.build.organs={tentacle=rank,spikes=rank}
        local reach=Attack.lash_reach(sim,rank)
        local function spawn(dx)
            local e=assert(sim:spawn_enemy({x=sim.player.x+dx,y=sim.player.y},"hunter"))
            e.r,e.hp,e.max_hp,e.tissue_budget=20,1000,1000,1000
            return e
        end
        local rear,front=spawn(-reach*.8),spawn(reach-1)
        Attack.aim(sim,1,0,true)
        assert(sim:_nearest(650,nil,true)==front)
        Attack.aim(sim,0,0,true)
        assert(sim:_nearest(650,nil,true)==rear)
        Attack.aim(sim,1,0,false)
        assert(sim:_nearest(650,nil,true)==rear)
        Attack.aim(sim,1,0,true)
        sim:_attack(1/60)
        assert(front.hp<1000 and (rank>1 or rear.hp==1000))
        assert(#sim.shots==Attack.volley(sim,rank) and sim.shots[1].vel.x>0)
        assert(sim.cooldowns.tentacle==.85*sim:cooldown_factor() and sim.cooldowns.spikes==1.3*sim:cooldown_factor())
        local limbs=0
        for _,fx in ipairs(sim.effects) do
            if fx.type=="lash" then
                limbs=limbs+1
                assert(Attack.extension(fx)==1)
                fx.life=.1
                assert(Attack.extension(fx)<.4)
            end
        end
        assert(limbs==Catalog.tentacle_count(rank))
        local restored=assert(Simulation.restore(sim:snapshot()))
        assert(not restored.aim_x and restored.cooldowns.tentacle==sim.cooldowns.tentacle)
        front.pos.x=sim.player.x+reach+1
        rear.hp=0
        sim.cooldowns.tentacle=0
        sim:_attack(1/60)
        assert(sim.cooldowns.tentacle==0)
        Attack.aim(sim,-1,0,true)
        assert(sim:_nearest(650,nil,true)==front)
    end
    print("MICROGEN MG36 READY")
end
return M
