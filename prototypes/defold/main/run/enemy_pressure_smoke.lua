local Simulation = require "main.run.simulation"

local M = {}
local TAU = math.pi * 2
local STEP = 1 / 60
local SEEDS = {147, 171, 247, 271, 347, 371}
local WAVES_PER_SEED = 30

local function probe(seed)
    local sim = Simulation.new(seed)
    sim.stage_index, sim.level, sim.elapsed = 4, 41, 600
    sim.enemies = {}
    assert(sim:body_radius() == 96, "Level 41 probe must use the capped player radius")
    return sim
end

-- Парный профиль A: прежняя политика появления врагов на стадии 3 до MG-10.
local function spawn_baseline_wave(sim)
    local wave_size = math.min(3, 2 + math.floor(sim.elapsed / 180))
    local wave_slots = math.min(wave_size, Simulation.ENEMY_CAP - 2 - #sim.enemies)
    for index = 1, wave_slots do
        for _ = 1, 12 do
            local rng, world = sim.rng, sim.world
            local angle = rng:randf() * TAU
            local distance = rng:randf_range(650, 900)
            local pos = {
                x = sim.player.x + math.cos(angle) * distance,
                y = sim.player.y + math.sin(angle) * distance,
            }
            if world:walkable(pos.x, pos.y, 25) and not sim:_safe_zone(pos) then
                local kind
                if index == 2 then
                    kind = "prey"
                elseif rng:randf() < 0.24 then
                    kind = "prey"
                elseif world:biome(pos.x, pos.y) == 2 and rng:randf() < 0.3 then
                    kind = "spitter"
                else
                    kind = "hunter"
                end
                -- До MG-10 размер противника не зависел от номера стадии.
                local stage = sim.stage_index
                sim.stage_index = 3
                sim:spawn_enemy(pos, kind)
                sim.stage_index = stage
                break
            end
        end
    end
end

local function measure(seed, candidate)
    local sim = probe(seed)
    local result = {total = 0, prey = 0, comparable = 0, radius_sum = 0, hunters = 0, spitters = 0}
    local threshold = sim:body_radius() * 0.82
    for _ = 1, WAVES_PER_SEED do
        sim.enemies = {}
        if candidate then sim:_spawn_wave() else spawn_baseline_wave(sim) end
        for _, enemy in ipairs(sim.enemies) do
            result.total = result.total + 1
            result.radius_sum = result.radius_sum + enemy.r
            if enemy.kind == "prey" then result.prey = result.prey + 1
            elseif enemy.kind == "spitter" then result.spitters = result.spitters + 1
            else result.hunters = result.hunters + 1 end
            if enemy.r >= threshold then result.comparable = result.comparable + 1 end
        end
    end
    result.mean_radius = result.total > 0 and result.radius_sum / result.total or 0
    result.prey_rate = result.total > 0 and result.prey / result.total or 0
    result.comparable_rate = result.total > 0 and result.comparable / result.total or 0
    return result
end

local function radial_motion(seed, enemy_radius)
    local sim = probe(seed)
    local enemy = assert(sim:spawn_enemy({
        x = sim.player.x + 800, y = sim.player.y,
    }, "hunter"))
    enemy.pos = {x = sim.player.x + 800, y = sim.player.y}
    enemy.r, enemy.hp, enemy.max_hp = enemy_radius, 10000, 10000
    enemy.phase, enemy.vel = math.pi, {x = 0, y = 0}
    -- Изолируем управление от стен процедурной пещеры: это регрессионная проверка ИИ.
    sim.world.move_body = function(_, x, y, dx, dy) return x + dx, y + dy end
    for _ = 1, 120 do sim:_update_enemy(1, STEP, sim:body_radius(), false) end
    local dx, dy = enemy.pos.x - sim.player.x, enemy.pos.y - sim.player.y
    return math.sqrt(dx * dx + dy * dy)
end

local function validate_early_stage_profile()
    local sim = Simulation.new(147)
    sim.stage_index, sim.elapsed = 3, 600
    local found_large = false
    for _ = 1, 70 do
        sim.enemies = {}
        local enemy = assert(sim:spawn_enemy(sim.player, "hunter"))
        local expected_large = (enemy.id * 31 + sim.world.seed_value) % 7 == 0
        if expected_large then
            found_large = true
            assert(enemy.r >= 44 and enemy.r <= 48, "Stages 1-3 must retain the legacy large-enemy profile")
        else
            assert(enemy.r >= 23 and enemy.r < 30, "Stages 1-3 must retain the legacy regular-enemy profile")
        end
    end
    assert(found_large, "Stage 3 regression probe must include a legacy large enemy")
end

local function validate_mg14_maneuvers()
    local sim=probe(147)
    local radius=sim:body_radius()
    local actor={kind="hunter",r=86,id=2,traits={"swift"}}
    local function steering(distance,safe)
        return sim:enemy_steering(actor,radius,distance,safe,1,0)
    end
    local function near(a,b) return math.abs(a-b)<.00001 end
    local x,y=steering(500,false)
    assert(x>0 and near(y,.5) and near(x*x+y*y,1),"Flank direction and speed")
    actor.id=3
    local a,b=steering(500,false)
    assert(near(a,x) and near(b,-y),"Stable mirrored direction")
    a,b=steering(500,false)
    assert(near(a,x) and near(b,-y),"Deterministic steering")
    for _,distance in ipairs({299,651,800}) do
        a,b=steering(distance,false)
        assert(a==1 and b==0,"Outside flank range")
    end
    a,b=steering(500,true)
    assert(a==1 and b==0,"Safe zone")
    actor.r=46
    assert(sim:enemy_maneuver(actor,radius,500,false)==nil,"Small hunter retains avoidance")
    actor.r=86;actor.traits={}
    assert(sim:enemy_maneuver(actor,radius,500,false)==nil,"Non-swift hunter")
    actor.traits={"swift"};actor.resident_id=2
    assert(sim:enemy_maneuver(actor,radius,500,false)==nil,"Resident retains behavior")
    actor.resident_id=nil
    sim.stage_index=3
    assert(sim:enemy_maneuver(actor,radius,500,false)==nil,"Early stage unchanged")
    sim.stage_index=4;actor.kind="spitter";actor.id=2
    x,y=steering(450,false)
    assert(near(x,.6) and near(y,.8) and near(x*x+y*y,1),"Spitter orbit")
    actor.spit_windup=.3
    assert(sim:enemy_maneuver(actor,radius,450,false)==nil,"Charged spitter retains movement")
    actor.spit_windup=0
    assert(sim:enemy_maneuver(actor,radius,299,false)==nil,"Close retreat unchanged")
    print("MICROGEN MG14 ENEMY MANEUVERS READY modes=2 deterministic=1 speed=1")
end

function M.run()
    validate_mg14_maneuvers()
    validate_early_stage_profile()
    local totals = {
        baseline = {total = 0, prey = 0, comparable = 0, radius_sum = 0},
        candidate = {total = 0, prey = 0, comparable = 0, radius_sum = 0},
    }
    for _, seed in ipairs(SEEDS) do
        local baseline = measure(seed, false)
        local candidate = measure(seed, true)
        assert(baseline.total > 0 and candidate.total > 0, "A/B profile must spawn enemies for every paired seed")
        assert(baseline.comparable == 0, "Legacy stage-4 enemies must remain below the level-41 size threshold")
        for _, key in ipairs({"total", "prey", "comparable", "radius_sum"}) do
            totals.baseline[key] = totals.baseline[key] + baseline[key]
            totals.candidate[key] = totals.candidate[key] + candidate[key]
        end
        print(string.format(
            "MICROGEN ENEMY DISTRIBUTION A/B seed=%d baseline_total=%d baseline_prey=%d baseline_comparable=%d baseline_mean_radius=%.1f candidate_total=%d candidate_prey=%d candidate_comparable=%d candidate_mean_radius=%.1f",
            seed, baseline.total, baseline.prey, baseline.comparable, baseline.mean_radius,
            candidate.total, candidate.prey, candidate.comparable, candidate.mean_radius))
    end
    local baseline_prey_rate = totals.baseline.prey / totals.baseline.total
    local candidate_prey_rate = totals.candidate.prey / totals.candidate.total
    local candidate_comparable_rate = totals.candidate.comparable / totals.candidate.total
    local baseline_mean_radius = totals.baseline.radius_sum / totals.baseline.total
    local candidate_mean_radius = totals.candidate.radius_sum / totals.candidate.total
    assert(totals.candidate.total >= totals.baseline.total * 0.9,
        "Late-stage tuning must not materially reduce total enemy spawn count")
    assert(candidate_prey_rate <= baseline_prey_rate * 0.35,
        "Late-stage prey frequency must fall by at least 65 percent")
    assert(candidate_comparable_rate >= 0.28,
        "At least 28 percent of stage-4 enemies must be comparable to a level-41 player")
    assert(candidate_mean_radius >= baseline_mean_radius * 1.35,
        "Late-stage mean enemy radius must materially increase")
    print(string.format(
        "MICROGEN ENEMY DISTRIBUTION A/B SUMMARY seeds=%d waves_per_seed=%d baseline_total=%d baseline_prey_rate=%.3f baseline_comparable=%d baseline_mean_radius=%.1f candidate_total=%d candidate_prey_rate=%.3f candidate_comparable_rate=%.3f candidate_mean_radius=%.1f",
        #SEEDS, WAVES_PER_SEED, totals.baseline.total, baseline_prey_rate, totals.baseline.comparable,
        totals.baseline.radius_sum / totals.baseline.total, totals.candidate.total, candidate_prey_rate,
        candidate_comparable_rate, candidate_mean_radius))
    local baseline_distance = radial_motion(147, 46)
    local candidate_distance = radial_motion(147, 86)
    assert(baseline_distance > 850, "Legacy smaller amoebae should reproduce the outward/avoidance movement")
    assert(candidate_distance < 750, "Comparable-size late-stage amoebae must approach the player")
    print(string.format(
        "MICROGEN ENEMY PRESSURE MOTION A/B seed=147 baseline_radius=46 final_distance=%.1f candidate_radius=86 final_distance=%.1f",
        baseline_distance, candidate_distance))
    local repeat_a, repeat_b = measure(147, true), measure(147, true)
    assert(repeat_a.total == repeat_b.total and repeat_a.prey == repeat_b.prey
        and repeat_a.comparable == repeat_b.comparable and repeat_a.radius_sum == repeat_b.radius_sum,
        "Enemy distribution must be deterministic for an identical seed and stage")
    print("MICROGEN ENEMY PRESSURE A/B READY")
end

return M
