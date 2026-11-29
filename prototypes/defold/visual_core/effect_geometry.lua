local M = {}
local atan2 = math.atan2 or math.atan

function M.segment(ax, ay, bx, by, minimum_length)
    local dx, dy = bx - ax, by - ay
    local length = math.sqrt(dx * dx + dy * dy)
    if length < (minimum_length or 0.001) then return nil end
    return ax + dx * 0.5, ay + dy * 0.5, length, atan2(dy, dx)
end

function M.charge(remaining, duration)
    return 1 - math.max(0, math.min(1, remaining / duration))
end

return M
