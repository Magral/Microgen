local World=require "main.run.world"
local Simulation=require "main.run.simulation"
local Catalog=require "main.run.catalog"

local function open_cells(world)
    local count=0
    for _,cell in ipairs(world.cells) do if cell==0 then count=count+1 end end
    return count
end

local function verify_form(form,seed)
    local sim=Simulation.new(seed,nil,nil,form,{seed=seed,form=form,branch=form})
    sim.enemies,sim.residents={},{}
    local speed=sim:movement(0)
    -- Фактическое ускорение с места в свободной стартовой области.
    sim.spawn_timer=10
    sim.world.conditions={0,0}
    local x0=sim.player.x
    for _=1,60 do sim:step(1/60,1,0) end
    assert(sim.player.x>x0+speed*.70 and sim.player.x<x0+speed)
    sim.enemies,sim.residents={},{}
    local saved=sim:snapshot()
    local restored=assert(Simulation.restore(saved))
    assert(restored.world.layout==2 and #restored.world.currents==#sim.world.currents)
    local pos=sim.world.currents[1]
    sim.player={x=pos.x,y=pos.y}
    assert(math.abs(sim:movement(0)/speed-1.45)<.00001)
    local x,y=sim.world:move_body(pos.x,pos.y,-10000,0,22)
    assert(x>=132 and sim.world:walkable(x,y,22))
    local evo=Catalog.form_specialization(form).evolution
    local recipe=Catalog.EVOLUTIONS[evo.organ]
    sim.build.organs[evo.organ]=6
    sim.build.adaptations[recipe.passive]=3
    assert(sim.build:evolve(evo.organ))
    local function spawn(kind,dx)
        return assert(sim:spawn_enemy({x=pos.x+dx,y=pos.y},kind))
    end
    for i=1,3 do spawn("prey",i*30) end
    local far=spawn("prey",400)
    local boss=spawn("boss",-120)
    local hp= boss.hp
    boss.tissue_budget=1
    assert(sim:activate_form_ability(1,0) and not sim:activate_form_ability(1,0))
    assert(sim.kills==3 and #sim.remains>=6 and far.hp>0 and boss.hp==hp and boss.tissue_budget==1)
    sim.hp=15
    assert(sim:activate_form_defense())
    local protected=sim.hp
    sim:hurt_player(100,{kind="collision"})
    assert(sim.hp==protected and sim.cooldowns.rescue==1.5)
    assert(sim.world:walkable(sim.player.x,sim.player.y,22))
    local loaded=assert(Simulation.restore(sim:snapshot()))
    assert(loaded.cooldowns.rescue==1.5 and not loaded:activate_form_defense())
    return speed
end

return function(app)
    for _,seed in ipairs({147,247,347}) do
        local old=Simulation.new(seed,nil,nil,nil,nil,true)
        local restored=assert(Simulation.restore(old:snapshot()))
        assert(not restored.world.layout and #restored.world.currents==0)
        local world=World.generate(seed)
        local before,after=open_cells(old.world),open_cells(world)
        assert(after>before and world:reachable(world.boss_pos.x,world.boss_pos.y))
        for i,v in ipairs(old.world.cells) do
            assert(restored.world.cells[i]==v and (v==1 or world.cells[i]==0))
        end
        for _,list in ipairs({world.nests,world.colonies,world.currents}) do
            for _,item in ipairs(list) do
                local p=item.pos or item
                assert(world:reachable(p.x,p.y))
            end
        end
        local predator=verify_form("predator",seed)
        local toxic=verify_form("toxic",seed)
        local colony=verify_form("colony",seed)
        assert(toxic>predator and predator>colony and colony>85.2)
        print(("MICROGEN MG33 READY seed=%d area=%d/%d travel1000=%.2f/%.2f/%.2f"):format(
            seed,before,after,1000/predator,1000/toxic,1000/colony))
    end
    app:toggle_cruise()
    app.stick={x=100,y=0,ox=0,oy=0}
    assert(app:drive()==1)
    app.stick.y,app.stick.x=100,0
    app:drive()
    app:clear_pointer()
    local x,y=app:drive()
    assert(x==0 and y==-1)
    app:toggle_cruise()
    assert(not app.cruise and app:drive()==0)
    for _,screen in ipairs({"pause","reward","stage_transition"}) do
        app:toggle_cruise()
        app:overlay(screen)
        assert(not app.cruise and not app.course and app:drive()==0)
        app:show_run()
    end
end
