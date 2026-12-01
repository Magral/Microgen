local World = require "main.run.world"
local Simulation = require "main.run.simulation"

local M = {}

local function equal(first, second)
    if type(first) ~= type(second) then return false end
    if type(first) ~= "table" then return first == second end
    for key, value in pairs(first) do
        if not equal(value, second[key]) then return false end
    end
    for key in pairs(second) do
        if first[key] == nil then return false end
    end
    return true
end

local function same_list(a, b, label)
    assert(equal(a, b), label .. " data must repeat for a fixed seed")
end

local function find_walkable(world, biome)
    for y = 3, world.h - 4 do
        for x = 3, world.w - 4 do
            local point = {x = (x + 0.5) * world.tile_size, y = (y + 0.5) * world.tile_size}
            if world:biome(point.x, point.y) == biome and world:walkable(point.x, point.y, 22) then
                return point
            end
        end
    end
    error("Could not find walkable space in biome " .. biome)
end

local function check_transition_debounce(seed)
    local sim = Simulation.new(seed)
    local zone_one, zone_two = find_walkable(sim.world, 1), find_walkable(sim.world, 2)
    sim.player, sim.previous_player = zone_two, zone_two
    sim.sound_biome = 1
    sim.enemies, sim.pickups, sim.fields, sim.shots = {}, {}, {}, {}
    for _ = 1, 10 do
        sim:step(0.1, 0, 0)
        if sim.sound_biome == 2 then break end
    end
    assert(sim.sound_biome == 2,"Crossing into the second zone must confirm after a stable dwell")
    local confirmed = 0
    for _, feedback in ipairs(sim.feedback) do
        if feedback.kind == "biome" then confirmed = confirmed + 1 end
    end
    assert(confirmed == 1,"One stable crossing must emit one biome transition cue")

    sim.feedback = {}
    sim.player, sim.previous_player = zone_one, zone_one
    sim:step(0.2, 0, 0)
    sim.player, sim.previous_player = zone_two, zone_two
    for _ = 1, 10 do sim:step(0.1, 0, 0) end
    assert(sim.sound_biome == 2,
        "A short boundary flicker must not emit a false reverse transition")
    for _, feedback in ipairs(sim.feedback) do
        assert(feedback.kind ~= "biome","A short boundary flicker must not create a transition cue")
    end
end

function M.run()
    require("main.run.ecology_motion").test()
    print("MICROGEN MG13 ECOLOGY MOTION READY")
    local seeds = {147, 347, 497, 697, 947, 1347, 2347, 3347}
    for _, seed in ipairs(seeds) do
        local world = World.generate(seed)
        local repeated = World.generate(seed)
        assert(world.boundary_phase == repeated.boundary_phase
            and world.conditions[1] == repeated.conditions[1]
            and world.conditions[2] == repeated.conditions[2],
            "Biome boundaries and conditions must repeat for a fixed seed")
        same_list(world.cells, repeated.cells, "Cave map")
        same_list(world.nutrients, repeated.nutrients, "Nutrients")
        same_list(world.nests, repeated.nests, "Nests")
        same_list(world.colonies, repeated.colonies, "Colonies")

        assert(world:reachable(world.boss_pos.x, world.boss_pos.y),
            "Main threat must be reachable from the starting cave")
        local colonies_by_biome, nutrients_by_biome = {0, 0}, {0, 0}
        for _, colony in ipairs(world.colonies) do
            local biome = world:biome(colony.pos.x, colony.pos.y)
            colonies_by_biome[biome] = colonies_by_biome[biome] + 1
            assert(world:reachable(colony.pos.x, colony.pos.y),
                "Every colony landmark must connect to the starting cave")
        end
        for _, nest in ipairs(world.nests) do
            assert(world:reachable(nest.pos.x, nest.pos.y),
                "Every nest must connect to the starting cave")
        end
        for _, nutrient in ipairs(world.nutrients) do
            local biome = world:biome(nutrient.pos.x, nutrient.pos.y)
            nutrients_by_biome[biome] = nutrients_by_biome[biome] + 1
            assert(world:walkable(nutrient.pos.x, nutrient.pos.y, 0),
                "Nutrients must spawn in walkable space")
        end
        assert(colonies_by_biome[1] >= 1 and colonies_by_biome[2] >= 1,
            "Both biomes must contain a colony landmark")
        assert(nutrients_by_biome[1] > 0 and nutrients_by_biome[2] > 0,
            "Both biomes must contain reachable nutrients")
        local eco=require("main.run.ecosystem").test(world)
        print(string.format("MICROGEN MG13 ECOLOGY SEED seed=%d ticks=%d hunted=%d migrated=%d competition=%d",
            seed,eco.tick,eco.hunted,eco.migrated,eco.competition))
        print(string.format("MICROGEN WORLD SEED seed=%d colonies=%d/%d nutrients=%d/%d",
            seed, colonies_by_biome[1], colonies_by_biome[2],
            nutrients_by_biome[1], nutrients_by_biome[2]))
    end
    local sim=Simulation.new(seeds[1])
    sim:step(.5,0,0)
    local saved=sim:snapshot()
    local restored=assert(Simulation.restore(saved))
    same_list(sim.ecosystem,restored.ecosystem,"Ecology checkpoint")
    saved.ecosystem=nil
    assert(Simulation.restore(saved).ecosystem.tick==0,"Legacy checkpoint migration")
    print("MICROGEN MG13 ECOLOGY READY seeds=8 ticks=300 checkpoint=1")
    check_transition_debounce(seeds[1])
    print("MICROGEN WORLD TRANSITION DEBOUNCE READY")
    print("MICROGEN WORLD GENERATION READY seeds=" .. #seeds .. " deterministic=1 reachable=1")
end

return M
