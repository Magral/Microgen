local Save=require "main.run.save_store"
local Simulation=require "main.run.simulation"
local Legacy=require "main.run.genome_legacy"
local Progression=require "main.run.progression"
local copy=require("main.run.meta_util").copy

local function hit(sim)
    local enemy={hp=1000,max_hp=1000,r=15,pos={x=sim.player.x+20,y=sim.player.y},kind="hunter"}
    return sim:hit_enemy(enemy,5,"tentacle")
end

return function()
    local files={}
    local backend={get_save_file=function(_,name) return name end,
        load=function(path) return copy(files[path]) end,
        save=function(path,data) files[path]=copy(data);return true end}
    local store=Save.new("mg32",backend)
    assert(store:create_family("Первая","predator"))
    local family=store:family_id()
    local old=Simulation.new(147,nil,{health=0,collect=0,regen=0})
    old.hp,old.family_id=63,family
    assert(store:save_checkpoint(old:snapshot(),family))
    assert(store:bank(64) and store:buy_upgrade("health") and store:buy_upgrade("regen"))
    assert(not store:research("fibers") and not store:research("enzymes"))
    for _,id in ipairs({"colony","fibers","memory","receptive","enzymes"}) do
        assert(store:research(id) and not store:research(id),id)
    end
    assert(store:create_family("Вторая","predator"))
    local separate=Progression.for_birth(store.profile)
    assert(separate.health==0 and not separate.fibers and not separate.enzymes)
    assert(store:select_family(family))
    store=Save.new("mg32",backend)
    store:load_profile()
    local profile=store.profile
    local saved=profile.checkpoint
    for i=1,2 do
        local restored=assert(Simulation.restore(saved))
        assert(Progression.health_text(restored)=="66 / 105" and restored:regeneration()==0)
        assert(math.abs(restored.hp-66.15)<.00001 and restored.upgrades.health==1)
        assert(not Progression.apply_health_rank(restored,1),"Повторное начисление здоровья")
        assert(math.abs(restored.hp-66.15)<.00001 and restored.max_hp==105)
        assert(not restored.build.fibers and not restored.build.enzymes)
        saved=restored:snapshot()
    end
    local loadout=Legacy.loadout(profile)
    for _,seed in ipairs({147,247,347}) do
        local base=Simulation.new(seed,profile.unlocked,{},loadout.branch,loadout)
        local sim=Simulation.new(seed,profile.unlocked,Progression.for_birth(profile),loadout.branch,loadout)
        assert(sim.hp==105 and sim.max_hp==105 and base.hp==100)
        assert(#base.enemies==#sim.enemies)
        for i,enemy in ipairs(base.enemies) do
            assert(enemy.hp==sim.enemies[i].hp and enemy.speed==sim.enemies[i].speed)
        end
        local before,after=hit(base),hit(sim)
        assert(before>0 and math.abs(after-before*1.08)<.00001)
        assert(math.abs(sim:movement()-base:movement()*1.05)<.00001)
        sim.hp=70
        sim:heal_player(sim:regeneration())
        local restored=assert(Simulation.restore(sim:snapshot()))
        assert(math.abs(restored.hp-70.1)<.00001 and restored.max_hp==105)
        assert(restored:movement()==sim:movement() and hit(restored)==after)
        print(("MICROGEN MG32 READY seed=%d hp=100/105 damage=%.2f/%.2f speed=%.2f/%.2f regen=0/0.1"):format(
            seed,before,after,base:movement(),sim:movement()))
    end
end
