local Journal=require "main.run.field_journal"
local Simulation=require "main.run.simulation"
local Catalog=require "main.run.catalog"
local Events=require "main.run.ecology_events"
local M={}

function M.test()
    assert(Journal.combat(Simulation.new(147))[3].meta=="Без специализации")
    for i,form in ipairs(Catalog.FORM_IDS) do
        local sim=Simulation.new(146+i,nil,nil,form,{form=form,branch=form,seed=147})
        local world=sim.world
        local saved=sim:snapshot()
        local route,combat=Journal.route(sim),Journal.combat(sim)
        assert(route[1].title=="Исследуй гнёзда")
        local evo=Catalog.form_specialization(form).evolution
        assert(combat[3].title==evo.name)
        for k=1,4 do assert(sim.rng.state[k]==saved.rng_state[k]) end
        local restored=assert(Simulation.restore(saved))
        assert(Journal.route(restored)[3].detail==route[3].detail)
        assert(Journal.combat(restored)[3].detail==combat[3].detail)
        sim.minibosses_spawned=1
        assert(Journal.goal(sim).title=="Победи мини-босса")
        sim.minibosses_defeated=sim:stage_miniboss_target()
        sim.boss_spawned=true
        assert(Journal.goal(sim).title==sim:boss_title())
        world.conditions[1]=(i-1)%3
        local first=Events.first(world,1)
        for tick=0,first+48 do
            local event,start,finish=Events.window(world,tick,1)
            assert(event==Events.at(world,start,1) and finish>tick and not Events.at(world,finish,1))
            assert((start<=tick)==(Events.at(world,tick,1)~=nil))
        end
        local actor={kind="boss",pos=sim.player,hp=100,max_hp=100,r=50,boss_phase=i,boss_pattern=i,boss_windup=.5}
        sim.enemies={actor}
        assert(Journal.route(sim)[2].meta=="Контакт")
        local fight=Journal.combat(sim)
        assert(fight[1].title==sim:boss_charged_attack(actor).name and fight[2].meta:find("До залпа"))
        actor.boss_windup,actor.boss_exposed=0,1
        assert(Journal.combat(sim)[2].meta:find("Ядро открыто"))
        actor.boss_stun=5
        assert(Journal.combat(sim)[2].meta:find("Оглушение"))
        actor.captured=true
        assert(Journal.route(sim)[2].title=="Рядом тихо")
        sim.build.organs[evo.organ]=evo.organ_rank
        sim.build.adaptations[evo.passive]=evo.passive_rank
        assert(Journal.combat(sim)[3].meta=="Условия выполнены")
    end
    local profile={discovered={"acid","acid","armor","unknown"},synergies={"enzyme_bite","enzyme_bite"}}
    for i=1,3 do assert(#Journal.collection(profile,i)==1 and #Journal.collection({},i)==0) end
    print("MICROGEN MG45 JOURNAL READY forms=4 zones=2 restore=1")
end
return M
