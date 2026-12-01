-- Процедурные объёмные иллюстрации органов; только три фиксированных текстуры.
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
}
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
    for _,id in ipairs({"acid","enzymes","infection"}) do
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
