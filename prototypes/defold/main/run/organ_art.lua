-- Процедурные объёмные иллюстрации всех органов и адаптаций; фиксированный кэш.
local Volume = require "visual_core.volume_sprite"
local Catalog = require "main.run.catalog"
local DynamicTexture = require "visual_core.dynamic_texture"
local M = {}
local SIZE = 96
local specs = {
    acid = {
        seed=17, low_color={.15,.25,.04}, high_color={.64,.88,.25}, rim_color={.80,1,.43},
        shapes={{x=47,y=54,rx=25,ry=30,angle=-.30},
            {kind="capsule",x1=51,y1=39,x2=63,y2=15,radius=8}}
    },
    enzymes = {
        seed=31, low_color={.29,.12,.035}, high_color={.95,.58,.22}, rim_color={1,.84,.42},
        shapes={{x=30,y=60,rx=20,ry=16,angle=-.6},
            {kind="capsule",x1=31,y1=58,x2=64,y2=34,radius=10},
            {x=65,y=32,rx=20,ry=17,angle=-.6}}
    },
    infection = {
        seed=53, low_color={.25,.06,.24}, high_color={.80,.34,.65}, rim_color={1,.70,.94},
        shapes={{x=36,y=47,rx=21,ry=29,angle=.25},{x=61,y=49,rx=21,ry=29,angle=-.25},
            {kind="capsule",x1=47,y1=61,x2=48,y2=81,radius=8}}
    },
    tentacle = {
        seed=67, low_color={.06,.22,.21}, high_color={.31,.84,.71}, rim_color={.63,1,.91},
        shapes={{x=35,y=68,rx=21,ry=17,angle=-.2},
            {kind="capsule",x1=36,y1=64,x2=54,y2=44,radius=10},
            {kind="capsule",x1=54,y1=44,x2=49,y2=25,radius=8},
            {kind="capsule",x1=49,y1=25,x2=70,y2=17,radius=5}}
    },
    barrier = {
        seed=71, low_color={.10,.14,.33}, high_color={.48,.61,.90}, rim_color={.85,.94,1},
        shapes={{x=48,y=48,rx=34,ry=35},{x=48,y=28,rx=24,ry=17},
            {x=25,y=53,rx=12,ry=23,angle=-.28},{x=71,y=53,rx=12,ry=23,angle=.28}}
    },
    devour = {
        seed=79, low_color={.30,.09,.07}, high_color={.92,.48,.30}, rim_color={1,.80,.57},
        shapes={{x=47,y=33,rx=34,ry=14,angle=.12},{x=47,y=66,rx=34,ry=13,angle=-.12},
            {kind="capsule",x1=20,y1=34,x2=20,y2=65,radius=10}}
    },
    division = {
        seed=83, low_color={.23,.09,.34}, high_color={.75,.41,.88}, rim_color={1,.78,1},
        shapes={{x=30,y=48,rx=22,ry=28,angle=-.25},{x=65,y=48,rx=21,ry=27,angle=.25},
            {kind="capsule",x1=41,y1=48,x2=54,y2=48,radius=9}}
    },
    electric = {
        seed=97, low_color={.05,.17,.32}, high_color={.27,.70,.96}, rim_color={.78,1,1},
        shapes={{x=27,y=27,rx=15,ry=15},{x=66,y=44,rx=19,ry=18},{x=34,y=74,rx=13,ry=13},
            {kind="capsule",x1=27,y1=27,x2=66,y2=44,radius=6},
            {kind="capsule",x1=66,y1=44,x2=34,y2=74,radius=6}}
    },
    regen = {
        seed=101, low_color={.04,.23,.15}, high_color={.35,.86,.54}, rim_color={.75,1,.83},
        shapes={{x=47,y=50,rx=26,ry=31,angle=-.3},{x=24,y=29,rx=12,ry=14,angle=-.2},
            {x=72,y=65,rx=12,ry=15,angle=.2}}
    },
}
-- Силуэты описаны геометрией, а не внешними картинками; у каждого свой seed.
local function ellipse(x,y,rx,ry,angle) return {x=x,y=y,rx=rx,ry=ry,angle=angle or 0} end
local function tube(x1,y1,x2,y2,r) return {kind="capsule",x1=x1,y1=y1,x2=x2,y2=y2,radius=r} end
local function add(id,seed,low,high,rim,shapes)
    specs[id]={seed=seed,low_color=low,high_color=high,rim_color=rim,shapes=shapes}
end
add("spikes",103,{.25,.13,.06},{.88,.64,.29},{1,.89,.56},{
    ellipse(48,65,27,17),tube(30,58,18,24,7),tube(47,54,49,12,8),tube(65,59,80,29,6)})
add("pulse",107,{.09,.16,.34},{.38,.67,.91},{.79,.93,1},{
    ellipse(48,48,31,27),ellipse(23,48,12,21),ellipse(73,48,10,19),
    ellipse(48,23,21,10),ellipse(48,73,18,10)})
add("trail",109,{.09,.26,.08},{.48,.78,.28},{.85,.99,.51},{
    ellipse(68,23,17,17),ellipse(54,44,13,16,-.6),ellipse(36,64,10,13,-.5),
    ellipse(19,80,6,8),tube(66,26,38,61,7)})
add("cilia",113,{.07,.23,.22},{.47,.84,.68},{.85,1,.92},{
    ellipse(48,65,29,17),tube(25,60,11,30,4),tube(35,51,24,19,4),
    tube(48,51,48,12,5),tube(61,51,72,19,4),tube(70,60,85,33,4)})
add("chemoreceptor_ridge",127,{.19,.10,.35},{.63,.43,.90},{.90,.80,1},{
    ellipse(48,64,32,14),tube(22,61,28,31,5),tube(46,56,48,19,6),
    tube(73,62,70,34,5),ellipse(28,27,10,10),ellipse(48,18,12,12),ellipse(70,30,9,10)})
add("osmotic_vacuole",131,{.12,.25,.04},{.63,.84,.24},{.91,1,.62},{
    ellipse(46,48,30,35,-.18),ellipse(62,36,19,18,.3),ellipse(30,67,13,14,.2),
    tube(65,60,75,77,5)})
add("synaptic_node",137,{.20,.10,.34},{.68,.46,.88},{.94,.85,1},{
    ellipse(48,48,16,19),tube(48,48,18,22,5),tube(48,48,78,25,5),
    tube(48,48,26,78,5),tube(48,48,72,76,5),
    ellipse(18,22,10,10),ellipse(78,25,10,10),ellipse(26,78,10,9),ellipse(72,76,9,10)})
add("metabolism",139,{.15,.26,.08},{.56,.82,.39},{.90,1,.65},{
    ellipse(34,33,19,24,.25),ellipse(62,60,23,28,.4),
    tube(38,42,58,58,10),ellipse(26,74,9,11)})
add("catalysis",149,{.31,.14,.06},{.90,.56,.27},{1,.87,.61},{
    ellipse(28,33,15,16),ellipse(64,29,14,17),ellipse(53,66,21,21),
    tube(28,33,53,66,8),tube(64,29,53,66,8)})
add("armor",151,{.11,.20,.31},{.46,.65,.82},{.86,.94,1},{
    ellipse(48,48,30,32),ellipse(32,27,18,17,-.3),ellipse(65,27,17,16,.3),
    ellipse(26,58,14,20,-.3),ellipse(70,58,14,20,.3),ellipse(48,76,21,11)})
add("speed",157,{.27,.15,.06},{.91,.68,.33},{1,.92,.62},{
    ellipse(26,67,17,17),tube(28,66,46,46,7),tube(46,46,67,36,6),
    tube(67,36,79,16,4),tube(31,71,62,67,5),tube(62,67,82,48,3)})
add("magnet",163,{.23,.10,.31},{.76,.42,.76},{1,.79,.96},{
    ellipse(48,66,23,16),tube(32,61,20,30,8),tube(64,61,76,30,8),
    ellipse(20,25,12,13),ellipse(76,25,12,13)})
local ids={}
for _,id in ipairs(Catalog.ORGAN_IDS) do ids[#ids+1]=id end
for _,id in ipairs(Catalog.ADAPTATION_IDS) do ids[#ids+1]=id end
M.count=#ids
-- Отдельные иллюстрации результата: условная морфология, не игровой хитбокс.
-- Девять фиксированных ключей из каталога, не генерация новых ресурсов по seed забега.
add("evolution_tentacle",167,{.08,.21,.23},{.38,.83,.76},{.80,1,.95},{
    ellipse(48,64,24,17),tube(31,60,17,37,8),tube(17,37,25,15,5),
    tube(65,60,79,37,8),tube(79,37,71,15,5),tube(48,55,48,24,7),ellipse(48,19,10,9)})
add("evolution_acid",173,{.12,.25,.06},{.65,.85,.27},{.93,1,.60},{
    ellipse(48,48,34,32),ellipse(30,31,16,18,-.4),ellipse(67,31,16,18,.4),
    ellipse(25,62,12,16),ellipse(70,62,12,16),ellipse(48,71,20,12)})
add("evolution_spikes",179,{.30,.13,.06},{.94,.64,.32},{1,.89,.58},{
    ellipse(32,66,21,17),tube(25,58,14,30,7),tube(40,56,48,12,7),
    tube(43,60,78,25,8),tube(45,70,83,56,5)})
add("evolution_pulse",181,{.06,.20,.31},{.38,.85,.85},{.85,1,.99},{
    ellipse(48,48,23,26),ellipse(19,48,9,22),ellipse(77,48,9,22),
    tube(28,48,68,48,8),ellipse(48,16,14,8),ellipse(48,80,14,8),
    tube(48,23,48,72,8)})
add("evolution_infection",191,{.26,.08,.28},{.78,.40,.65},{1,.76,.93},{
    ellipse(48,54,23,25),ellipse(23,31,13,16),ellipse(73,31,13,16),
    tube(28,40,43,53,7),tube(68,40,53,53,7),ellipse(29,78,10,10),
    ellipse(67,78,10,10),tube(37,69,29,78,5),tube(59,69,67,78,5)})
add("evolution_electric",193,{.06,.15,.32},{.36,.71,.98},{.80,1,1},{
    ellipse(48,48,19,19),ellipse(18,23,10,12),ellipse(78,26,10,12),
    ellipse(26,79,11,10),ellipse(72,77,11,10),tube(18,23,48,48,6),
    tube(78,26,48,48,6),tube(26,79,48,48,6),tube(72,77,48,48,6)})
add("evolution_chemoreceptor_ridge",197,{.29,.10,.08},{.94,.51,.28},{1,.85,.60},{
    ellipse(48,52,24,25),ellipse(26,27,15,13,-.4),ellipse(70,27,15,13,.4),
    tube(27,30,35,65,8),tube(69,30,61,65,8),tube(36,67,48,82,7),tube(60,67,48,82,7)})
add("evolution_osmotic_vacuole",199,{.13,.28,.05},{.61,.91,.29},{.90,1,.61},{
    ellipse(48,48,33,36),ellipse(30,31,17,20),ellipse(66,31,17,20),
    ellipse(48,65,19,17),tube(20,54,30,74,6),tube(76,54,66,74,6)})
add("evolution_synaptic_node",211,{.20,.09,.34},{.67,.46,.91},{.94,.84,1},{
    ellipse(48,48,16,16),ellipse(48,15,11,11),ellipse(79,37,12,11),
    ellipse(68,76,11,12),ellipse(28,76,11,12),ellipse(17,37,12,11),
    tube(48,15,48,48,6),tube(79,37,48,48,6),tube(68,76,48,48,6),
    tube(28,76,48,48,6),tube(17,37,48,48,6)})
local evolution_ids={}
for id in pairs(Catalog.EVOLUTIONS) do evolution_ids[#evolution_ids+1]=id end
table.sort(evolution_ids)
M.evolution_count=#evolution_ids
for _,id in ipairs(evolution_ids) do ids[#ids+1]="evolution_"..id end
M.total_count=#ids
function M.result_id(id)
    local key="evolution_"..id
    return specs[key] and key or nil
end
function M.generate(id)
    local spec=specs[id]
    if not spec then return nil end
    return Volume.generate(SIZE,SIZE,spec.shapes,{
        seed=spec.seed, blend=4, bevel=16, depth=23, roughness=.13,
        low_color=spec.low_color,high_color=spec.high_color,rim_color=spec.rim_color,
        light_x=-.52,light_y=-.62,light_z=.83, ambient=.40,specular=.24,
        gloss=12,rim_strength=.29,opacity=1,
    })
end

-- Время жизни текстур привязано к GUI-скрипту. Повторное открытие меню
-- не генерирует и не загружает изображение заново.
function M.supported(id) return specs[id]~=nil end

function M.cached(owner,id)
    local state=owner.organ_art and owner.organ_art[id]
    return state and DynamicTexture.is_ready(state) and state.name or nil
end

function M.texture(owner,id)
    if not specs[id] then return nil end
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
    assert(M.count==21 and M.evolution_count==9 and M.total_count==30,
        "All organs, adaptations and evolution results require an illustration")
    for _,id in ipairs(evolution_ids) do assert(M.result_id(id),"Missing evolution result: "..id) end
    assert(not M.result_id("heal"),"Collectible cannot have an evolution result")
    local images={}
    for _,id in ipairs(ids) do
        assert(specs[id],"Missing volume art: "..id)
        local rgba,w,h,normal,height=M.generate(id)
        assert(w==SIZE and h==SIZE and #rgba==SIZE*SIZE*4 and #normal==#rgba and #height==#rgba,
            "Volume organ maps must have equal RGBA dimensions")
        assert(rgba==M.generate(id),"Volume organ art must be deterministic")
        local transparent,opaque=0,0
        for i=4,#rgba,4 do
            local alpha=rgba:byte(i)
            if alpha==0 then transparent=transparent+1 end
            if alpha==255 then opaque=opaque+1 end
        end
        assert(transparent>0 and opaque>0,"Organ art must preserve a transparent silhouette")
        for _,previous in ipairs(images) do assert(previous~=rgba,"Organ art must be distinct") end
        images[#images+1]=rgba
        local name=assert(M.texture(owner,id),"Volume organ texture must upload")
        local builds=owner.art_build_count
        assert(M.cached(owner,id)==name and M.texture(owner,id)==name and owner.art_build_count==builds,
            "Repeated requests must reuse the texture without regeneration")
    end
    assert(M.texture(owner,"heal")==nil,"Healing must keep its own collectible icon")
end
return M
