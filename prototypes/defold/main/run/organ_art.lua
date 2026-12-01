-- Процедурные объёмные иллюстрации органов; девять фиксированных текстур.
local Volume = require "visual_core.volume_sprite"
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
local ids={"acid","enzymes","infection","tentacle","barrier","devour","division","electric","regen"}
M.count=#ids
function M.generate(id)
    local spec=specs[id]
    if not spec then return nil end
    return Volume.generate(SIZE,SIZE,spec.shapes,{
        seed=spec.seed, blend=6, bevel=19, depth=23, roughness=0,
        low_color=spec.low_color,high_color=spec.high_color,rim_color=spec.rim_color,
        light_x=-.52,light_y=-.62,light_z=.83, ambient=.38,specular=.38,
        gloss=18,rim_strength=.24,opacity=1,
    })
end

-- Время жизни текстур привязано к GUI-скрипту. Повторное открытие меню
-- не генерирует и не загружает изображение заново.
function M.texture(owner,id)
    if not specs[id] then return nil end
    owner.organ_art = owner.organ_art or {}
    local state=owner.organ_art[id]
    if not state then
        state=DynamicTexture.new("microgen_volume_"..id,SIZE,SIZE)
        owner.organ_art[id]=state
    end
    if not DynamicTexture.is_ready(state) then
        local rgba=M.generate(id)
        if not DynamicTexture.upload(state,rgba,1) then return nil end
    end
    return state.name
end

function M.test(owner)
    local images={}
    for _,id in ipairs(ids) do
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
        assert(M.texture(owner,id)==name,"Repeated requests must reuse the texture")
    end
    assert(M.texture(owner,"heal")==nil,"Healing must keep its own collectible icon")
end
return M
