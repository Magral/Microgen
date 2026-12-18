local Routes=require "main.run.routes"
local Sim=require "main.run.simulation"
local Events=require "main.run.ecology_events"
local State=require "main.run.map_state"
local M={}

local function make(seed,form)
    return Sim.new(seed,nil,nil,form,{seed=seed,form=form,branch=form})
end

local function test_path()
    local w={tile_size=110,w=5,h=3,cells={}}
    local sim={player={x=55,y=165},world=w,explored={},radius=14}
    function sim:terrain_radius() return self.radius end
    function w:walkable(x,y,r) return not (x==275 and r>=26) end
    for i=1,15 do w.cells[i]=0;sim.explored[i]=true end
    w.cells[8]=1
    local goal={pos={x=495,y=165}}
    local path=assert(Routes.path(sim,goal))
    assert(#path==7 and path==Routes.path(sim,goal))
    for _,p in ipairs(path) do assert(p.index~=8 and sim.explored[p.index]) end
    sim.radius=26
    assert(not Routes.path(sim,goal))
    sim.radius=14
    sim.explored[3],sim.explored[13]=nil,nil
    assert(not Routes.path(sim,goal))
    sim.explored[3],sim.map_revision=true,1
    assert(#Routes.path(sim,goal)==7)
end

local function test_pins()
    local s=make(147,"predator")
    local w=s.world
    local n,c=w.nests[1],s.cysts[1]
    s.explored={}
    assert(not Routes.target(s) and #Routes.options(s)==0)
    local function reveal(p) s.explored[State.point_index(w,p)]=true end
    reveal(n.pos);reveal(c.pos)
    assert(Routes.target(s).kind=="nest")
    local options=Routes.options(s)
    for _,item in ipairs(options) do if item.kind=="cyst" then Routes.pin(s,item) end end
    assert(Routes.target(s).kind=="cyst")
    local loaded=assert(Sim.restore(s:snapshot()))
    assert(Routes.target(loaded).kind=="cyst")
    loaded.cysts[1].captured=true
    Routes.refresh(loaded)
    assert(not loaded.route_pin)
    Routes.pin(s,nil)
    assert(Routes.target(s).kind=="nest" and s:stage_miniboss_target()==2)
    s.best_stage=s.stage_index
    assert(s:stage_miniboss_target()==1)
    s.minibosses_spawned=1
    local elite=assert(s:spawn_enemy(n.pos,"miniboss"))
    assert(Routes.target(s).kind=="mini")
    elite.hp=0
    assert(not Routes.target(s))
    s.minibosses_defeated=1
    assert(s:_update_boss_gate() and Routes.target(s).kind=="boss")
    reveal(w.colonies[1].pos)
    for _,item in ipairs(Routes.options(s)) do if item.kind=="colony" then Routes.pin(s,item) end end
    assert(s.route_pin)
    s.player=w.colonies[1].pos
    Routes.refresh(s)
    assert(not s.route_pin)
    Routes.pin(s,options[1])
    assert(s.route_pin)
    s.stage_transition=true
    s.pending_stage_seed=331
    assert(s:enter_next_stage() and not s.route_pin)
end

local function test_events()
    local s=make(331,"toxic")
    local zone=s.world:biome(s.player.x,s.player.y)
    s.ecosystem.tick=Events.first(s.world,zone)
    s.world.conditions[zone]=1
    s.remains={{pos=s.player,id=999}}
    local item=assert(Routes.opportunity(s))
    assert(item.kind=="remains")
    Routes.pin(s,item)
    s.paused=true
    s:step(.5)
    assert(s.route_pin and Routes.target(s).kind=="remains")
    s.ecosystem.tick=item.finish
    Routes.refresh(s)
    assert(not s.route_pin and not Routes.opportunity(s))
    s.ecosystem.tick=item.finish-1
    s.world.conditions[zone]=2
    s.enemies={{kind="hunter",pos=s.player,hp=1}}
    local stop,warning=Routes.opportunity(s)
    assert(not stop and warning)
    s.enemies[1].captured=true
    assert(not select(2,Routes.opportunity(s)))
end

-- Контрольный участок: настоящее стартовое питание и одно гнездо
-- на разведанном краю стартовой поляны. В обеих ветках одинаковый мир.
local function trial(seed,form,detour)
    local s=make(seed,form)
    local w=s.world
    local zone=w:biome(s.player.x,s.player.y)
    w.conditions[zone]=0
    s.ecosystem.tick=Events.first(w,zone)
    local event=assert(Routes.opportunity(s))
    assert(event.kind=="food")
    local n=w.nests[1]
    n.pos={x=s.player.x+295,y=s.player.y}
    assert(w:walkable(n.pos.x,n.pos.y,26))
    if detour then Routes.pin(s,event) end
    local travelled=0
    for _=1,160 do
        if n.used or s.outcome~="" then break end
        local p=s.player
        local goal=assert(Routes.target(s))
        local target=goal.pos
        s:step(.05,(target.x-p.x)/35,(target.y-p.y)/35,true)
        travelled=travelled+math.sqrt((s.player.x-p.x)^2+(s.player.y-p.y)^2)
    end
    return {done=n.used==true,time=s.elapsed,path=travelled,harm=s.combat_stats.damage_taken,xp=s.xp,bio=s.build.biomass}
end
function M.test()
    test_path()
    test_pins()
    test_events()
    local gained=0
    for _,form in ipairs({"predator","toxic","colony"}) do
        for _,seed in ipairs({147,331,999}) do
            local a,b=trial(seed,form,false),trial(seed,form,true)
            print(("MICROGEN MG51 PAIR %s %d time=%.2f/%.2f path=%.0f/%.0f damage=%.1f/%.1f dna=%d/%d bio=%d/%d goal=%s/%s"):format(
                form,seed,a.time,b.time,a.path,b.path,a.harm,b.harm,a.xp,b.xp,a.bio,b.bio,tostring(a.done),tostring(b.done)))
            assert(a.done and b.done,"Both paths must reach the nest")
            if b.done and b.xp>a.xp then gained=gained+1 end
        end
    end
    assert(gained>0)
    print("MICROGEN MG52 ROUTES READY pairs=9 restore=1")
end
return M
