-- MG-12: изолированная проверка каталога и модели сборки.
-- Никаких изменений боевых параметров, RNG или сохранений игрока.
local Catalog=require "main.run.catalog"
local Build=require "main.run.build_model"
local Recommendations=require "main.run.recommendations"
local M={}
local function near(a,b,label)
    assert(math.abs(a-b)<.000001,label..": "..tostring(a).." ~= "..tostring(b))
end
local function has(list,id)
    for _,v in ipairs(list) do if v==id then return true end end
    return false
end
local function equip(build,id,rank)
    local target=Catalog.ORGANS[id] and build.organs or build.adaptations
    target[id]=rank or 1
end
local function reload(build)
    local copy=Build.new()
    copy:from_dict(build:to_dict())
    return copy
end
local multipliers={"reach_mult","radius_mult","duration_mult","bite_cooldown_mult",
    "search_radius_mult","field_radius_mult","coordination_radius_mult"}
local bonuses={"shot_bonus","clone_bonus","target_bonus","mark_duration_bonus",
    "charge_lifetime_bonus","passive_protection_bonus"}
function M.run()
    local specializations,temporary,synergies,evolutions=0,0,0,0
    local unique={}
    for _,id in ipairs(Catalog.ORGAN_IDS) do
        local choices=Catalog.SPECIALIZATIONS[id]
        assert(choices and #choices==2,"Each organ must have two specialization choices: "..id)
        for _,spec in ipairs(choices) do
            assert(not unique[spec.id] and spec.desc and spec.name,"Invalid specialization: "..spec.id)
            unique[spec.id]=true
            local build=Build.new()
            equip(build,id,6)
            build.specializations[id]=spec.id
            build=reload(build)
            assert(build.specializations[id]==spec.id,"Specialization lost on reload")
            near(build:power(id),spec.power or 1,spec.id.." power")
            for _,key in ipairs(multipliers) do
                near(build:specialization_value(id,key),spec[key] or 1,spec.id.." "..key)
            end
            for _,key in ipairs(bonuses) do
                near(build:specialization_bonus(id,key),spec[key] or 0,spec.id.." "..key)
            end
            if spec.synergy_power then
                local partner
                for _,sid in ipairs(Catalog.SYNERGY_IDS) do
                    local needs=Catalog.SYNERGIES[sid].needs
                    if needs[1]==id then partner=needs[2];break
                    elseif needs[2]==id then partner=needs[1];break end
                end
                assert(partner,"Synergy specialization without a partner")
                equip(build,partner)
                near(build:power(id),spec.synergy_power,spec.id.." synergy power")
                build=reload(build)
                near(build:power(id),spec.synergy_power,spec.id.." restored synergy power")
            end
            specializations=specializations+1
        end
    end
    for _,id in ipairs(Catalog.TEMP_MUTATION_IDS) do
        local data=Catalog.TEMP_MUTATIONS[id]
        local build=Build.new()
        assert(build:apply_temporary_mutation(id,0))
        build=reload(build)
        assert(build:temporary_mutation_rank(id)==1)
        for target,value in pairs(data.power_targets or {}) do
            equip(build,target,1)
            near(build:power(target),value,id.." "..target)
        end
        for target,values in pairs(data.value_targets or {}) do
            for key,value in pairs(values) do near(build:specialization_value(target,key),value,id.." "..key) end
        end
        for target,values in pairs(data.bonus_targets or {}) do
            for key,value in pairs(values) do near(build:specialization_bonus(target,key),value,id.." "..key) end
        end
        for target,value in pairs(data.passive_bonuses or {}) do
            near(build:temporary_passive_bonus(target),value,id.." passive "..target)
        end
        assert(build:apply_temporary_mutation(id,3) and build:apply_temporary_mutation(id,3))
        assert(not build:apply_temporary_mutation(id,3),"Temporary rank/quality cap")
        build=reload(build)
        assert(build:temporary_mutation_rank(id)==3 and build:temporary_mutation_quality(id)==3)
        temporary=temporary+1
    end
    for _,id in ipairs(Catalog.SYNERGY_IDS) do
        local data=Catalog.SYNERGIES[id]
        local a,b=data.needs[1],data.needs[2]
        local build=Build.new()
        equip(build,a)
        assert(not has(build:active_synergies(),id),"Single organ activated synergy")
        equip(build,b)
        assert(has(build:active_synergies(),id),"Pair failed to activate synergy")
        build=reload(build)
        assert(has(build:active_synergies(),id),"Synergy lost on reload")
        local target=Catalog.ORGANS[b] and build.organs or build.adaptations
        target[b]=nil
        assert(not has(build:active_synergies(),id),"Stale synergy after removal")
        synergies=synergies+1
    end
    for _,id in ipairs(Catalog.EVOLUTION_IDS) do
        local recipe=Catalog.EVOLUTIONS[id]
        local build=Build.new()
        build.form=recipe.form or "predator"
        equip(build,id,(recipe.organ_rank or 6)-1)
        equip(build,recipe.passive,recipe.passive_rank or 3)
        assert(not build:evolve(id),"Evolution without required organ rank")
        equip(build,id,recipe.organ_rank or 6)
        equip(build,recipe.passive,(recipe.passive_rank or 3)-1)
        assert(not build:evolve(id),"Evolution without required adaptation")
        equip(build,recipe.passive,recipe.passive_rank or 3)
        assert(build:evolve(id) and not build:evolve(id))
        build=reload(build)
        assert(build:evolved(id),"Evolution lost on reload")
        near(build:power(id),recipe.form and 1 or (recipe.power or 1.30),id.." evolution power")
        if recipe.value_key then near(build:specialization_value(id,recipe.value_key),recipe.value_multiplier,id.." evolution value") end
        evolutions=evolutions+1
    end
    assert(specializations==30 and temporary==9 and synergies==16 and evolutions==11,"Unexpected catalog coverage")
    print("MICROGEN MG12 CATALOG READY specializations=30 temporary=9 synergies=16 evolutions=11")
    local specs={
        {"tentacle","electric","reach_mult",1.06,"neural_filaments"},
        {"infection","cilia","duration_mult",1.08,"spore_comb"},
        {"enzymes","barrier","duration_mult",1.08,"catalytic_film"},
    }
    for _,s in ipairs(specs) do
        local b=Build.new()
        equip(b,s[1],6)
        near(b:specialization_value(s[1],s[3]),1,"Single organ has no hybrid bonus")
        assert(not b:temporary_offer_available(s[5],0),"Hybrid offer requires both organs")
        equip(b,s[2],6)
        near(b:specialization_value(s[1],s[3]),s[4],"Hybrid parameter")
        assert(b:temporary_offer_available(s[5],0))
        local score,reason=Recommendations.score(b,"predator",{kind="temporary",id=s[5],quality=0})
        assert(score==64 and reason=="Усиливает гибридные органы","Hybrid utility must be recommended")
        assert(b:apply_temporary_mutation(s[5],0))
        b=reload(b)
        local extra=Catalog.TEMP_MUTATIONS[s[5]].value_targets[s[1]]
        near(b:specialization_value(s[1],s[3]),s[4]*(extra and extra[s[3]] or 1),"Restored hybrid parameter")
        b.organs[s[2]]=nil
        near(b:specialization_value(s[1],s[3]),extra and extra[s[3]] or 1,"Removing partner removes only synergy")
    end
    print("MICROGEN MG26 HYBRIDS READY pairs=3 temporary=3 evolutions=2 restore=1")
end
return M
