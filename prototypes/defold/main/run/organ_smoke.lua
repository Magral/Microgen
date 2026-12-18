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

function M.capture(sim,enemy,name)
    local spikes=name:find("spike")~=nil
    local rank=name:find("low") and 1 or 8
    sim.build.organs={[spikes and "spikes" or "tentacle"]=rank}
    sim.facing=0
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
