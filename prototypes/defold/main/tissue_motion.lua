local Jelly = require "main.jelly_motion"
local VisualTissue = require "visual_core.tissue_motion"

local tissue = setmetatable({}, {__index = VisualTissue})
local TAU = 2 * math.pi

function tissue.load_atlas()
    return VisualTissue.load_atlas("/main/cells.a.texturesetc")
end

function tissue.attach_fragment(atlas, node, look, first, last, phase)
    local state = tissue.attach(atlas, node, look.frame)
    if not state then return nil end
    local diameter = 2 * look.source_radius
    tissue.set_fragment(node, look.dimensions[1] / diameter, look.dimensions[2] / diameter,
        look.pose, look.stain, first, last, phase)
    return state
end

function tissue.motion(previous, dt, x, y, genome, player_facing)
    local state = previous
    if not state or state.genome ~= genome then
        local angle = genome and genome.rotation or 0
        state = Jelly.new(angle)
        state.genome = genome
        state.phase = genome and genome.phase or 0
        local seed, identity = genome and genome.seed or 0, genome and genome.identity or 0
        state.wound_phase = ((seed * 73 + identity * 151) % 997) / 997 * TAU
        state.x, state.y = x, y
    end

    local dx, dy = x - state.x, y - state.y
    state.x, state.y = x, y
    if dt and dt > 0 then
        if dx * dx + dy * dy >= 100 * 100 then dx, dy = 0, 0 end
        local interval = math.max(dt, 0.001)
        state:step(dt, dx / interval, dy / interval)
    end
    if player_facing then state.angle = player_facing end
    return state
end

return tissue
