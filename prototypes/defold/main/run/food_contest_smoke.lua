local Simulation=require "main.run.simulation"
local Food=require "main.run.food_contest"
local Routes=require "main.run.routes"
local V=require "main.run.combat_math"
local Journal=require "main.run.field_journal"

local M={}
local FORMS={"predator","toxic","colony","crusher"}
local SEEDS={147,177,247,271,331,347}

local function same_rng(a,b)
    for i=1,4 do assert(a[i]==b[i],"Food encounter must not change the main RNG") end
end

local function tagged(sim)
    local result={}
    for _,item in ipairs(sim.pickups) do
        if item.food_contest_id==sim.food_contest.id then result[#result+1]=item end
    end
    return result
end

function M.run()
    Food.test_geometry()
    local cases=0
    for _,form in ipairs(FORMS) do
        for _,seed in ipairs(SEEDS) do
            local setup=Food.setup
            Food.setup=function() end
            local control=Simulation.new(seed,nil,nil,form,{form=form,branch=form,seed=seed})
            Food.setup=setup
            local sim=Simulation.new(seed,nil,nil,form,{form=form,branch=form,seed=seed})
            assert(sim.next_id==control.next_id,"Encounter food must not shift existing entity IDs")
            same_rng(sim.rng.state,control.rng.state)
            assert(#tagged(sim)==0 and sim.food_contest.status=="dormant")
            assert(not Routes.food_contest(sim),"An undiscovered food site must remain hidden")
            local before=control:spawn_enemy(control.player,"hunter")
            local after=sim:spawn_enemy(sim.player,"hunter")
            assert(before.id==after.id and before.hp==after.hp and before.r==after.r
                and before.speed==after.speed,"Food encounter must not change ordinary enemy generation")
            local legacy=assert(Simulation.restore(control:snapshot()))
            assert(legacy.food_contest.status=="dormant"
                and legacy.food_contest.id==string.format("%d:%d:food",seed,legacy.stage_index)
                and not legacy.route_pin and legacy.next_id==control.next_id,
                "A pre-1.5.30 save should gain the optional site without a new route or ID shift")

            local home=sim.food_contest.pos
            sim.player={x=home.x+261,y=home.y}
            sim.elapsed=12
            Food.update(sim)
            assert(sim.food_contest.status=="dormant","The encounter should be easy to bypass")
            sim.player={x=home.x+259,y=home.y}
            Food.update(sim)
            assert(sim.food_contest.status=="dormant","Approaching without choosing the food route must be safe")
            sim:_reveal()
            local opportunity=assert(Routes.food_contest(sim))
            assert(opportunity.kind=="food" and opportunity.food_contest_id==sim.food_contest.id
                and opportunity.name=="Пищевая точка")
            local opportunity_fn=Routes.opportunity
            Routes.opportunity=function() return nil,nil end
            local journal=Journal.route(sim)
            Routes.opportunity=opportunity_fn
            local food_zone=sim.world:biome(opportunity.pos.x,opportunity.pos.y)
            assert(journal[food_zone+2].extra:find("Пищевая точка",1,true),
                "The discovered optional food site should appear in the field journal")
            local options=Routes.options(sim)
            local listed=false
            for _,option in ipairs(options) do
                if option.food_contest_route and option.id==opportunity.id then listed=true end
            end
            assert(listed,"Known optional food route must appear on the map")
            if form=="predator" and seed==147 then
                for index=1,600 do
                    sim.pickups[index]={pos={x=sim.world.start.x,y=sim.world.start.y},type="dna",amount=1,id=index}
                end
            end
            Routes.pin(sim,opportunity)
            Food.update(sim)
            assert(sim.food_contest.status=="active" and sim.food_contest.guard_id)
            local drops=tagged(sim)
            local reward=0
            for _,item in ipairs(drops) do reward=reward+item.amount end
            assert(#drops==6,"The encounter should create six food drops")
            assert(reward==18,"The opted-in food cluster must yield the planned 18 resources")
            if form=="predator" and seed==147 then
                assert(#sim.pickups==606,"The optional reward must remain intact at the ordinary pickup cap")
            end
            local guard
            for _,enemy in ipairs(sim.enemies) do if enemy.id==sim.food_contest.guard_id then guard=enemy end end
            assert(guard and guard.kind=="hunter" and guard.food_guard and guard.genome and guard.traits)
            assert(sim.next_id==control.next_id,"Guard creation must not shift future entity IDs")
            same_rng(sim.rng.state,control.rng.state)

            control.player={x=home.x+259,y=home.y}
            control:_reveal()
            sim:_reveal()
            local control_goal,control_label=Routes.objective(control)
            local main_goal,main_label=Routes.objective(sim)
            assert((not control_goal and not main_goal or control_goal and main_goal
                and control_goal.kind==main_goal.kind and control_goal.id==main_goal.id)
                and control_label==main_label,"Food setup must not replace the main objective")
            assert(Routes.food_contest(sim).name=="Охраняемая пища")
            local restored=assert(Simulation.restore(sim:snapshot()))
            Food.update(restored)
            local pinned=Routes.target(restored)
            assert(pinned and pinned.kind=="food" and pinned.id==sim.food_contest.route_id
                and pinned.name=="Охраняемая пища",
                "Pinned food encounter must survive checkpoint restore")
            local after_goal,after_label=Routes.objective(restored)
            assert((not main_goal and not after_goal or main_goal and after_goal
                and main_goal.kind==after_goal.kind and main_goal.id==after_goal.id)
                and main_label==after_label,"Optional food must not replace the stage objective")

            guard=assert((function()
                for _,enemy in ipairs(restored.enemies) do
                    if enemy.id==restored.food_contest.guard_id then return enemy end
                end
            end)())
            guard.pos={x=home.x+120,y=home.y}
            assert(Food.mode(guard,{x=home.x+300,y=home.y})=="chase","Player can lure the guard away")
            assert(Food.mode(guard,{x=home.x+500,y=home.y})=="return","Guard returns when player leaves")
            guard.pos={x=home.x,y=home.y}
            assert(Food.mode(guard,{x=home.x+500,y=home.y})=="stay","Guard protects the food while player bypasses")
            local guard_index
            for index,enemy in ipairs(restored.enemies) do
                if enemy==guard then guard_index=index;break end
            end
            assert(guard_index,"Food guard must remain in the active simulation")
            guard.pos={x=home.x+116,y=home.y}
            guard.vel={x=0,y=0}
            restored.player={x=home.x+520,y=home.y}
            local before_return=V.distance_squared(guard.pos,home)
            for _=1,60 do restored:_update_enemy(guard_index,1/60,restored:body_radius(),false) end
            assert(V.distance_squared(guard.pos,home)<(math.sqrt(before_return)-20)^2,
                "A guard should move back toward food when the player leaves")
            guard.pos={x=home.x,y=home.y}
            guard.vel={x=0,y=0}
            restored.player={x=home.x+300,y=home.y}
            for _=1,30 do restored:_update_enemy(guard_index,1/60,restored:body_radius(),false) end
            assert(V.distance_squared(guard.pos,home)>8^2,
                "A guard should leave its post to chase a nearby player")

            local keep={}
            for _,item in ipairs(restored.pickups) do
                if item.food_contest_id~=restored.food_contest.id then keep[#keep+1]=item end
            end
            restored.pickups=keep
            Food.update(restored)
            assert(restored.food_contest.status=="collected","Cleared food cluster should complete")
            Routes.refresh(restored)
            assert(not restored.route_pin,"Collected food cannot remain pinned")
            cases=cases+1
        end
    end
    print(string.format("MICROGEN MG63-68 FOOD CONTEST READY forms=%d seeds=%d cases=%d reward=18 restore=1 legacy_save=1 capacity=600 outcomes=3 movement=2",
        #FORMS,#SEEDS,cases))
end

return M
