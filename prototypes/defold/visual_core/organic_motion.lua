local M = {}

local function smoothstep(low, high, value)
    local t = math.max(0, math.min(1, (value - low) / (high - low)))
    return t * t * (3 - 2 * t)
end

function M.breathing_scale(time, seed, amplitude)
    return 1 + math.sin((time or 0) * 2.1 + (seed or 0) * .73) * (amplitude or .012)
end

function M.breathing_shape(time, seed, amplitude)
    local phase = (time or 0) * 2.1 + (seed or 0) * .73
    local strength = amplitude or .012
    return 1 + math.sin(phase) * strength, 1 + math.sin(phase + math.pi * .5) * strength * .65
end

function M.damage_shape(reaction)
    local impact = math.max(0, math.min(1, reaction or 0))
    return 1 - impact * .035, 1 + impact * .022
end

function M.absorption_turn(progress)
    return math.sin(smoothstep(.12, .72, progress or 0) * math.pi) * .14
end

function M.absorption_pose(progress, angle, entry, depth)
    local crossing = smoothstep(.12, .72, progress)
    local distance = entry + (depth - entry) * crossing
    local curl = math.sin(crossing * math.pi) * .16
    local dissolve = smoothstep(.55, 1, progress)
    return math.cos(angle + curl) * distance, math.sin(angle + curl) * distance,
        1 - dissolve * .96, 1 - dissolve
end

return M
