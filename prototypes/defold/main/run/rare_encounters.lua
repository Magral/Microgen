-- MG-27: спящие симбионты вместо одной из существующих цист.
-- Выбор вида не расходует RNG мира, не меняет позиции/число наград.
local M={}
local profiles={
    {id="luminous",name="Светящийся симбионт",family=5,r=.54,g=.91,b=1,mutations={"charged_nucleus","neural_filaments"}},
    {id="spore",name="Споровый симбионт",family=3,r=.84,g=.65,b=.96,mutations={"spore_pouch","spore_comb"}},
    {id="crystal",name="Кристальный симбионт",family=4,r=1,g=.85,b=.52,mutations={"elastic_cortex","catalytic_film"}},
}
local by_id={}
for _,p in ipairs(profiles) do by_id[p.id]=p end
function M.get(id) return by_id[id] end
function M.select(seed,stage,tier,identity)
    if stage<2 or tier~=3 or identity~="map:5" then return nil end
    local index=(seed+stage*7)%6
    return profiles[index+1] and profiles[index+1].id
end
-- Только замена уже предложенного временного варианта. Эволюции, обычные
-- мутации и качество сохраняются. Нет дополнительной награды или броска RNG.
function M.specialize(options,build,id)
    local p=M.get(id)
    if not p then return nil end
    local slot,offered=nil,{}
    for i,option in ipairs(options) do
        if option.kind=="temporary" then slot=i;offered[option.id]=true end
    end
    if not slot then return nil end
    local option=options[slot]
    for _,target in ipairs(p.mutations) do
        if offered[target] then
            for _,item in ipairs(options) do
                if item.kind=="temporary" and item.id==target then item.symbiont=id;return target end
            end
        elseif build:temporary_offer_available(target,option.quality) then
            options[slot]={kind="temporary",id=target,quality=option.quality,symbiont=id}
            return target
        end
    end
end
return M
