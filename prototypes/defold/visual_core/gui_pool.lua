local M = {}

function M.new(create, layer, label)
    return {create = create, layer = layer, label = label, slots = {}, count = 0}
end

function M.take(group)
    local index = group.count + 1
    group.count = index
    local slot = group.slots[index]
    if not slot then
        slot = {node = group.create(group)}
        group.slots[index] = slot
    end
    if slot.enabled==false then gui.set_enabled(slot.node,true) end
    slot.enabled=true
    return slot
end

function M.finish(group)
    for index=group.count+1,#group.slots do
        local slot = group.slots[index]
        if slot.enabled then gui.set_enabled(slot.node,false) end
        slot.enabled=false
    end
    group.count = 0
end

return M
