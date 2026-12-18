local Routes = require "main.run.routes"
local MapState = require "main.run.map_state"
local Simulation = require "main.run.simulation"
local SaveStore = require "main.run.save_store"
local StageRewards = require "main.run.stage_rewards"
local Util = require "main.run.meta_util"

local M = {}

-- Проверяем реальные ворота, выдачу награды и переход; победы моделируются
-- вызовом _die, поэтому это не измерение сложности боя или выживаемости.
function M.run()
    local cases, replayed = 0, 0
    local seeds = {147, 347, 947}
    for fi, form in ipairs({"predator", "toxic", "colony"}) do
        for si, seed in ipairs(seeds) do
            local stage = si + 3
            local replay = fi == si
            local records = {}
            local fail = false
            local backend = {
                get_save_file = function(_, filename) return filename end,
                load = function(path) return Util.copy(records[path]) end,
                save = function(path, record)
                    if fail then return false end
                    records[path] = Util.copy(record)
                    return true
                end,
            }
            local store = SaveStore.new("mg14_progression", backend)
            assert(store:create_family("Проверка", form))
            local sim = Simulation.new(seed, nil, nil, form, {form=form, branch=form, seed=seed})
            sim.family_id = store:family_id()
            sim.stage_index = stage
            sim.best_stage = replay and stage or 0
            sim.enemies = {}
            local target = replay and 1 or 2
            assert(sim:stage_miniboss_target()==target)
            assert(sim.world:reachable(sim.world.boss_pos.x, sim.world.boss_pos.y))
            assert(#sim.world.nests>=target*2)
            for _, nest in ipairs(sim.world.nests) do nest.used=false end
            assert(not sim:_update_boss_gate(), "Boss must wait for defeated elites")
            for n=1,target do
                local nest=sim.world.nests[n*2]
                assert(sim.world:reachable(nest.pos.x,nest.pos.y))
                local first=sim.world.nests[n*2-1]
                sim.explored[MapState.point_index(sim.world,first.pos)]=true
                assert(Routes.objective(sim).kind=="nest")
                first.used=true
                sim:_update_minibosses()
                assert(sim.minibosses_spawned==n-1,"One nest cannot unlock the next elite")
                nest.used=true
                sim:_update_minibosses()
                assert(sim.minibosses_spawned==n)
                local elite=assert(sim.enemies[#sim.enemies])
                assert(elite.kind=="miniboss" and elite.elite_token)
                sim.explored[MapState.point_index(sim.world,elite.pos)]=true
                assert(Routes.objective(sim).kind=="mini")
                sim:_update_minibosses()
                assert(sim.minibosses_spawned==n,"No duplicate elite")
                assert(not sim:_update_boss_gate(),"A live elite cannot open the boss gate")
                sim:_die(#sim.enemies,false)
                assert(sim.minibosses_defeated==n)
            end
            -- Ошибка появления не должна закрывать ворота навсегда.
            local spawn=sim.spawn_enemy
            sim.spawn_enemy=function() return nil end
            assert(not sim:_update_boss_gate() and not sim.boss_spawned)
            sim.spawn_enemy=spawn
            assert(sim:_update_boss_gate() and sim.boss_spawned)
            assert(not sim:_update_boss_gate() and #sim.enemies==1,"Exactly one boss")
            assert(Routes.objective(sim).kind=="boss")
            local boss=sim.enemies[1]
            local expected=sim:boss_attack().organ
            boss.boss_phase=3
            sim:_die(1,false)
            assert(sim.stage_transition and sim.boss_reward.organ==expected and not sim.boss_reward.claimed,
                "Final phase cannot replace the original reward")
            assert(not sim:_update_boss_gate())
            assert(not Routes.target(sim))
            assert(not StageRewards.enter_next_stage(store,sim),"Unclaimed reward blocks travel")
            assert(store:save_checkpoint(sim:snapshot(),sim.family_id))
            sim=assert(Simulation.restore(store.profile.checkpoint))
            local amounts=sim:boss_reward_materials()
            local take_organ=(fi+si)%2==0
            local before=Util.copy(store.profile.organ_materials)
            fail=true
            assert(not StageRewards.claim_boss_reward(store,sim,take_organ)
                and not sim.boss_reward.claimed,"Failed save cannot consume reward")
            fail=false
            assert(StageRewards.claim_boss_reward(store,sim,take_organ))
            assert(sim.boss_reward.claimed and sim.boss_reward.receipt)
            if not take_organ then
                for id,amount in pairs(amounts) do
                    assert(store.profile.organ_materials[id]==(before[id] or 0)+amount)
                end
            end
            sim=assert(Simulation.restore(store.profile.checkpoint))
            assert(not StageRewards.claim_boss_reward(store,sim,take_organ),"Reward cannot be duplicated after reload")
            local next_seed=sim.pending_stage_seed
            assert(StageRewards.enter_next_stage(store,sim))
            assert(sim.stage_index==stage+1 and sim.world.seed_value==math.max(1,next_seed)
                and not sim.stage_transition and not sim.boss_spawned and sim.minibosses_defeated==0
                and sim.minibosses_spawned==0 and not sim.boss_reward.organ,"Next stage reset")
            local restored=assert(Simulation.restore(store.profile.checkpoint))
            assert(restored.stage_index==stage+1 and not restored.stage_transition)
            cases=cases+1
            if replay then replayed=replayed+1 end
            print(string.format("MICROGEN MG14 PROGRESSION CASE form=%s seed=%d stage=%d elites=%d reward=%s",form,seed,stage,target,take_organ and "organ" or "materials"))
        end
    end
    print(string.format("MICROGEN MG14 PROGRESSION READY cases=%d replay=%d checkpoint=1",cases,replayed))
end

return M
