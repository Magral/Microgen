-- Снимок постоянных бонусов создаётся только при рождении организма.
-- При восстановлении используются upgrades из сохранённого забега.
local M = {}

function M.for_birth(profile)
    local ranks = profile.upgrades or {}
    local result = {health=ranks.health or 0, collect=ranks.collect or 0, regen=ranks.regen or 0}
    local architect=M.architect_rank(ranks)
    if architect>0 then result.architect=architect end
    for _,id in ipairs(profile.legacy.research) do
        if id=="fibers" or id=="enzymes" then result[id]=true end
    end
    return result
end

-- Только трофеи главных боссов; обычные исследования не дают этот бонус.
M.ARCHITECT_MAX=5
function M.architect_rank(upgrades)
    local n=type(upgrades)=="table" and tonumber(upgrades.architect) or 0
    if not n or n~=n or n==math.huge or n==-math.huge then return 0 end
    return math.max(0,math.min(M.ARCHITECT_MAX,math.floor(n)))
end

function M.architect_factor(upgrades)
    return 1-.05*M.architect_rank(upgrades)
end

function M.value(id,rank)
    if id=="health" then return 100+5*rank end
    if id=="collect" then return 8*rank end
    if id=="regen" then return .1*rank end
    error("Неизвестное улучшение "..tostring(id))
end

function M.label(id,rank)
    local value=M.value(id,rank)
    if id=="health" then return value.." HP" end
    if id=="collect" then return value.." ед." end
    return ("%.1f HP/с"):format(value)
end

function M.health_text(state)
    return ("%.0f / %.0f"):format(state.hp,state.max_hp)
end

return M
