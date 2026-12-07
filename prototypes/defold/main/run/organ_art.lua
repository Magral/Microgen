-- Художественные иллюстрации для каталога и карточек. Сохраняют кэш Visual-Core.
local Catalog = require "main.run.catalog"
local DynamicTexture = require "visual_core.dynamic_texture"
local Semantic = require "main.run.semantic_art"
local M = {}
local SIZE = 96
local ids,supported,evolution_ids={},{},{}
for _,id in ipairs(Catalog.ORGAN_IDS) do ids[#ids+1]=id end
for _,id in ipairs(Catalog.ADAPTATION_IDS) do ids[#ids+1]=id end
M.count=#ids
for id in pairs(Catalog.EVOLUTIONS) do evolution_ids[#evolution_ids+1]=id end
table.sort(evolution_ids)
M.evolution_count=#evolution_ids
for _,id in ipairs(evolution_ids) do ids[#ids+1]="evolution_"..id end
for _,id in ipairs(ids) do supported[id]=true end
M.total_count=#ids
function M.result_id(id)
    local key="evolution_"..id
    return supported[key] and key or nil
end
function M.generate(id)
    if supported[id] then return Semantic.generate(id) end
end
-- Время жизни текстур привязано к GUI-скрипту. Повторное открытие меню
-- не генерирует и не загружает изображение заново.
function M.supported(id) return supported[id]~=nil end

function M.cached(owner,id)
    local state=owner.organ_art and owner.organ_art[id]
    return state and DynamicTexture.is_ready(state) and state.name or nil
end

function M.texture(owner,id)
    if not supported[id] then return nil end
    owner.organ_art = owner.organ_art or {}
    local state=owner.organ_art[id]
    if not state then
        state=DynamicTexture.new("microgen_volume_"..id,SIZE,SIZE)
        owner.organ_art[id]=state
    end
    if not DynamicTexture.is_ready(state) then
        local start=socket.gettime()
        local rgba=M.generate(id)
        if not DynamicTexture.upload(state,rgba,1) then return nil end
        owner.art_build_count=(owner.art_build_count or 0)+1
        owner.art_build_ms=math.max(owner.art_build_ms or 0,(socket.gettime()-start)*1000)
    end
    return state.name
end

function M.test(owner)
    assert(M.count==21 and M.evolution_count==11 and M.total_count==32,
        "All organs, adaptations and evolution results require an illustration")
    for _,id in ipairs(evolution_ids) do assert(M.result_id(id),"Missing evolution result: "..id) end
    assert(not M.result_id("heal"),"Collectible cannot have an evolution result")
    local images={}
    for _,id in ipairs(ids) do
        assert(supported[id],"Missing semantic art: "..id)
        local rgba,w,h=M.generate(id)
        assert(w==SIZE and h==SIZE and #rgba==SIZE*SIZE*4,
            "Semantic illustration must have correct RGBA dimensions")
        assert(rgba==M.generate(id),"Semantic illustration must be deterministic")
        local transparent,opaque=0,0
        for i=4,#rgba,4 do
            local alpha=rgba:byte(i)
            if alpha==0 then transparent=transparent+1 end
            if alpha==255 then opaque=opaque+1 end
        end
        assert(transparent>0 and opaque>0,"Organ art must preserve a transparent edges")
        for _,previous in ipairs(images) do assert(previous~=rgba,"Organ art must be distinct") end
        images[#images+1]=rgba
        local name=assert(M.texture(owner,id),"Semantic illustration must upload")
        local builds=owner.art_build_count
        assert(M.cached(owner,id)==name and M.texture(owner,id)==name and owner.art_build_count==builds,
            "Repeated requests must reuse the texture without regeneration")
    end
    assert(M.texture(owner,"heal")==nil,"Healing must keep its own collectible icon")
end
return M
