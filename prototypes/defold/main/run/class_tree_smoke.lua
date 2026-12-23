local Simulation=require "main.run.simulation"
local Tree=require "main.run.class_tree"
local Progression=require "main.run.progression"

return function()
    -- Покупка здоровья действует на текущий организм, а не на следующее поколение.
    local health=Simulation.new(698,nil,{health=0},"predator",{form="predator",branch="predator",seed=698},nil,true)
    health.hp=50
    assert(Progression.apply_health_rank(health,7))
    assert(math.abs(health.max_hp-135)<.001 and math.abs(health.hp-67.5)<.001)
    assert(not Progression.apply_health_rank(health,7),"Health must not be credited twice")
    local checkpoint=health:snapshot()
    assert(Progression.apply_health_rank(checkpoint,8))
    local resumed=assert(Simulation.restore(checkpoint))
    assert(math.abs(resumed.max_hp-140)<.001 and math.abs(resumed.hp-70)<.001)
    assert(Progression.apply_health_rank(health,8))
    health.hp=health.max_hp
    assert(Progression.apply_health_rank(health,9) and health.hp==health.max_hp)
    for _,class_id in ipairs({"predator","toxic","colony","crusher"}) do
        local tree=Tree.tree(class_id)
        assert(#tree.nodes==122 and #tree.branches==3,"Each class needs three connected lanes with 122 nodes")
        for _,node in ipairs(tree.nodes) do
            assert(type(node.icon)=="string" and node.icon~="" and node.max_rank>=1,
                "Every connected node needs an icon and a visible rank cap")
        end
        for _,branch in ipairs(tree.branches) do
            local sim=Simulation.new(700+#class_id,nil,nil,class_id,
                {form=class_id,branch=class_id,seed=700+#class_id},nil,true)
            assert(sim.class_tree_enabled and sim:skill_rank(class_id.."_common_core")==1)
            sim.skill_points=7
            assert(sim:buy_skill(branch.nodes[1]),"The first class skill should open from the root")
            assert(sim.skill_branch==branch.id and sim.skill_points==6)
            for _,other in ipairs(tree.branches) do
                if other.id~=branch.id then
                    assert(not Tree.is_available(sim,other.nodes[1]),"Only one specialization may be selected")
                end
            end
            assert(sim:form_ability().id and sim:form_evolution(),"The primary active skill must unlock its class combat cycle")
            assert(sim:buy_skill(branch.nodes[2]),"The core skill upgrade must open after the signature skill")
            assert(sim:buy_skill(branch.nodes[5]),"A second active skill must open from the primary upgrade")
            assert(sim:form_defense().id==class_id.."_secondary" and sim:form_defense_ready(),
                "The secondary skill must become a usable action after its node is bought")
            sim.enemies={}
            assert(sim:spawn_enemy({x=sim.player.x+90,y=sim.player.y},"boss"))
            assert(sim:activate_form_ability(1,0),"Every specialization must activate its primary action")
            sim.hp=sim.max_hp*.20
            assert(sim:activate_form_defense(),"Every specialization must activate its defensive action")
            assert((sim.cooldowns.special_attack or 0)>0 and (sim.cooldowns.special_defense or 0)>0)
            local active_key=({predator="predator_escape_active",toxic="toxic_cocoon_active",
                colony="colony_bastion_active",crusher="crusher_guard_active"})[class_id]
            assert((sim.cooldowns[active_key] or 0)>0,"Class secondary must preserve its original defense")
            assert((sim.cooldowns.rescue or 0)>=1.5,"Critical health must trigger the rescue window")
            assert(sim.cooldowns.special_defense>=45 and sim.cooldowns.special_defense<=60,
                "Combined defensive ultimate must retain a long cooldown")
            local protected_hp=sim.hp
            sim:hurt_player(sim.max_hp*2,{kind="collision",name="Test"})
            assert(sim.hp==protected_hp,"Critical rescue must prevent lethal damage")
            assert(not sim:activate_form_defense(),"Cooldown must prevent a repeated rescue")
            if class_id=="predator" then assert(sim.hp>sim.max_hp*.20) end
            if class_id=="colony" then assert(sim.colony_bastion_hp>0) end
            local choice_a,choice_b=branch.nodes[3],branch.nodes[4]
            assert(Tree.is_available(sim,choice_a) and Tree.is_available(sim,choice_b))
            assert(sim:buy_skill(choice_a))
            assert(not Tree.is_available(sim,choice_b),"Primary mutually exclusive options cannot both be bought")
            assert(sim:buy_skill(branch.nodes[6]))
            local secondary_a,secondary_b=branch.nodes[7],branch.nodes[8]
            assert(Tree.is_available(sim,secondary_a) and Tree.is_available(sim,secondary_b))
            assert(sim:buy_skill(secondary_b))
            assert(not Tree.is_available(sim,secondary_a),"Secondary mutually exclusive options cannot both be bought")
            local restored=assert(Simulation.restore(sim:snapshot()))
            assert(restored.skill_branch==branch.id and restored:skill_rank(branch.nodes[1])==1
                and restored:skill_rank(branch.nodes[5])==1 and restored:skill_rank(choice_a)==1
                and restored:skill_rank(secondary_b)==1 and restored.skill_points==1,
                "Tree ranks, actions and spent points must survive a checkpoint")
        end
    end

    local infection=Simulation.new(739,nil,nil,"toxic",{form="toxic",branch="toxic",seed=739},nil,true)
    local infection_branch=Tree.branch("toxic","infection")
    infection.skill_points=3
    assert(infection:buy_skill(infection_branch.nodes[1]) and infection:buy_skill(infection_branch.nodes[2])
        and infection:buy_skill(infection_branch.nodes[5]))
    infection.enemies={}
    for i=1,3 do
        local enemy=infection:spawn_enemy({x=infection.player.x+35+i*28,y=infection.player.y+18},"hunter")
        assert(enemy)
    end
    assert(infection:activate_form_defense(),"The Ironistaya spore action should activate")
    local infected=0
    for _,enemy in ipairs(infection.enemies) do if enemy.infect>0 then infected=infected+1 end end
    assert(infected==3,"The Infection branch must visibly mark a group, not only change a damage value")

    local chain=Simulation.new(741,nil,nil,"toxic",{form="toxic",branch="toxic",seed=741},nil,true)
    local chain_branch=Tree.branch("toxic","chain")
    chain.skill_points=3
    assert(chain:buy_skill(chain_branch.nodes[1]) and chain:buy_skill(chain_branch.nodes[2])
        and chain:buy_skill(chain_branch.nodes[3]))
    assert(chain:skill_effect("range")>=.06,"The long arc choice must increase chain-lightning reach")
    local long_arc=assert(chain:spawn_enemy({x=chain.player.x+290,y=chain.player.y},"hunter"))
    chain:_electric(1,1,{})
    assert(long_arc.hp<long_arc.max_hp,"The long arc choice must affect the real attack reach")

    local crusher=Simulation.new(743,nil,nil,"crusher",{form="crusher",branch="crusher",seed=743},nil,true)
    local crusher_branch=Tree.branch("crusher","colossus")
    crusher.skill_points=3
    assert(crusher:buy_skill(crusher_branch.nodes[1]) and crusher:buy_skill(crusher_branch.nodes[2])
        and crusher:buy_skill(crusher_branch.nodes[5]))
    local boss=assert(crusher:spawn_enemy({x=crusher.player.x+90,y=crusher.player.y},"boss"))
    assert(crusher:activate_form_defense() and boss.fractured and boss.crusher_fracture_time>0,
        "The Colossus action must apply a timed fracture to its target")
    crusher:_update_enemy_status(boss,boss.crusher_fracture_time+0.1,crusher:body_radius())
    assert(not boss.fractured,"Crusher fracture must expire after its short vulnerability window")

    local level=Simulation.new(731,nil,nil,"predator",{form="predator",branch="predator",seed=731},nil,true)
    local no_xp_bonus=Simulation.new(731,nil,nil,"predator",{form="predator",branch="predator",seed=731},nil,true)
    level.skill_ranks.predator_common_metabolism=3
    no_xp_bonus:gain_xp(1)
    level:gain_xp(1)
    assert(level.xp>no_xp_bonus.xp,"Ranked metabolism must raise experience gain")
    level.xp=level:xp_needed()-1
    level:gain_xp(2)
    assert(level.level==2 and level.skill_points==1 and level.pending_levels==0,
        "Each level awards exactly one skill point without a mutation-choice modal")
    for tier=1,3 do
        level.reward_queue={{token="tree-cyst-"..tier,tier=tier}}
        level.reward_options={}
        local options=level:prepare_reward()
        assert(#options==1 and options[1].kind=="skill_points" and options[1].amount==tier)
        local before=level.skill_points
        assert(level:claim_reward(1) and level.skill_points==before+tier)
        assert(not level:claim_reward(1),"A claimed cyst cannot grant its points twice")
    end

    local legacy=Simulation.new(744)
    legacy.pending_levels=2
    local old=legacy:snapshot()
    old.class_tree_enabled=nil
    old.skill_points=nil
    old.skill_ranks=nil
    old.skill_branch=nil
    local migrated=assert(Simulation.restore(old))
    assert(migrated.class_tree_enabled and migrated.skill_points==2 and migrated.pending_levels==0,
        "Old unclaimed levels must migrate to the class tree exactly once")
    print("MICROGEN MG71-76 CLASS TREE READY classes=4 nodes=122 dual_actions=1 infection_chain=1 chain_choice=1 fracture_expiry=1 levels=1 cysts=1,2,3 legacy=1 branches=12 rescue=1 choices=2")
end
