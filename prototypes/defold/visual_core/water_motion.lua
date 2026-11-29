local M = {}

function M.flow(x, y, time)
    return (math.sin(y * .0019 + time * .23) + math.cos(x * .0011 - y * .0008 - time * .12)) * 12,
        (math.cos(x * .0018 - time * .18) - math.sin(y * .001 + time * .11)) * 12
end

function M.wrap(position, center, half_extent)
    return center + (position - center + half_extent) % (half_extent * 2) - half_extent
end

return M
