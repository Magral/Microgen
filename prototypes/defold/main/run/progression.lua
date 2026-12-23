-- Постоянные бонусы задаются при рождении; ранг здоровья синхронизируется сразу при покупке.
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

-- Сохраняем долю текущего HP и множители навыков; повторная синхронизация
-- того же ранга ничего не меняет. Работает и на снимке, и на живой симуляции.
function M.apply_health_rank(state, rank)
    if type(state)~="table" or type(state.hp)~="number" or type(state.max_hp)~="number"
        or state.max_hp<=0 or state.max_hp==math.huge or state.hp~=state.hp or state.max_hp~=state.max_hp
        or (state.outcome and state.outcome~="") then return false end
    if type(rank)~="number" or rank~=rank or rank<0 or rank==math.huge then return false end
    state.upgrades=type(state.upgrades)=="table" and state.upgrades or {}
    local old=tonumber(state.upgrades.health) or 0
    if old~=old or old<0 or old==math.huge then return false end
    if rank<=old then return false end
    local ratio=math.max(0,math.min(1,state.hp/state.max_hp))
    state.max_hp=state.max_hp/M.value("health",old)*M.value("health",rank)
    state.hp=state.max_hp*ratio
    state.upgrades.health=rank
    return true
end

function M.health_text(state)
    return ("%.0f / %.0f"):format(state.hp,state.max_hp)
end

return M
