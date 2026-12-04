-- Неколлизионная растительность дальнего плана: мир не меняется.
local Field = require "visual_core.vegetation_field"
local Nature = require "main.run.micro_flora_art"
local Motion = require "visual_core.vegetation_motion"
local Parallax = require "visual_core.parallax"
local Texture = require "visual_core.dynamic_texture"
local BiomeVisual = require "main.run.biome_visual"
local M = {}
local MAX_VISIBLE, SIZE = 24, 96
local variants = {
    kelp_ocean={kind="kelp",palette="ocean",seed=29},
    coral_ocean={kind="coral",palette="ocean",seed=47},
    kelp_toxic={kind="kelp",palette="desert",seed=61},
    coral_toxic={kind="coral",palette="alien",seed=83},
}
function M.new()
    return {nodes={},textures={},points={},count=0}
end
function M.placements(world)
    local seed=world.seed_value%2147483647
    local points=Field.generate(seed,world.w*world.tile_size,world.h*world.tile_size,{
        count=112, margin=100,min_distance=145,cluster=0,
        kinds={"kelp","coral"},scale_min=.68,scale_max=1.30,
    })
    for _,p in ipairs(points) do
        p.biome=world:biome(p.x,p.y)
        p.variant=p.kind..(p.biome==2 and "_toxic" or "_ocean")
        -- Две глубины и различная морфология по условиям биома, без новых текстур.
        p.depth=p.kind=="kelp" and .84 or .62
        p.condition=world.conditions[p.biome] or 0
        p.visual=BiomeVisual.profile(p.condition)
        p.stretch=p.kind=="kelp" and p.visual.kelp_stretch or p.visual.coral_stretch
        p.margin_factor=math.sqrt(p.stretch*p.stretch+1/(p.stretch*p.stretch))
    end
    return points
end
local function texture(state,key)
    local item=state.textures[key]
    if not item then
        item=Texture.new("microgen_flora_"..key,SIZE,SIZE)
        state.textures[key]=item
    end
    if not Texture.is_ready(item) then
        local spec=variants[key]
        local rgba=Nature.rasterize(spec.kind,spec.seed,SIZE,SIZE,spec.palette~="ocean")
        if not Texture.upload(item,rgba,1) then return nil end
    end
    return item.name
end
function M.hide(state)
    for _,slot in ipairs(state.nodes) do
        if slot.enabled then gui.set_enabled(slot.node,false);slot.enabled=false end
    end
    state.count=0
end
function M.draw(state,world,x,y,scale,cx,cy,w,h,time)
    if state.world~=world then
        state.world=world
        state.points=M.placements(world)
        M.hide(state)
    end
    local center_x,center_y=world.w*world.tile_size*.5,world.h*world.tile_size*.5
    local kx,ky=Parallax.offset(x,y,center_x,center_y,.84)
    local cx_far,cy_far=Parallax.offset(x,y,center_x,center_y,.62)
    local count=0
    -- Анимация дальнего плана в 20 Гц; позиция за камерой обновляется каждый кадр.
    local animation_tick=math.floor(time*20)
    for _,p in ipairs(state.points) do
        local dx,dy=kx,ky
        if p.depth==.62 then dx,dy=cx_far,cy_far end
        local radius=math.max(30,math.min(160,115*p.scale*scale*p.visual.growth))
        local tx,ty=cx+(p.x-center_x-dx)*scale,cy-(p.y-center_y-dy)*scale
        -- Диагональ повёрнутого прямоугольника + максимальный сдвиг от Motion.sway.
        local margin=radius*p.margin_factor+8
        if tx>=-margin and tx<=w+margin and ty>=-margin and ty<=h+margin then
            local name=texture(state,p.variant)
            if name then
                count=count+1
                local slot=state.nodes[count]
                if not slot then
                    local n=gui.new_box_node(vmath.vector3(),vmath.vector3())
                    gui.set_layer(n,"deepwater")
                    gui.set_material(n,"gel_background")
                    slot={node=n}
                    state.nodes[count]=slot
                end
                local n=slot.node
                if slot.texture~=name then gui.set_texture(n,name);slot.texture=name end
                if not slot.enabled then gui.set_enabled(n,true);slot.enabled=true end
                local changed=slot.point~=p
                if changed or slot.tick~=animation_tick then
                    local sway,rotation=Motion.sway(time,p.visual.wind,.65,p.phase,p.visual.frequency)
                    slot.sway,slot.tick=sway,animation_tick
                    gui.set_rotation(n,vmath.vector3(0,0,p.rotation+rotation))
                    local pulse=.5+.5*math.sin(time*p.visual.pulse+p.phase)
                    local alpha=(.24+.07*pulse)*(p.condition==0 and 1.06 or 1)
                    local tint=p.biome==2 and vmath.vector4(.79,.88,.65,alpha)
                        or vmath.vector4(.64,.86,.92,alpha+.015)
                    gui.set_color(n,tint)
                end
                gui.set_position(n,vmath.vector3(tx+(slot.sway or 0),ty,0))
                if changed or slot.radius~=radius then
                    gui.set_size(n,vmath.vector3(radius*2/p.stretch,radius*2*p.stretch,0))
                    slot.radius=radius
                end
                slot.point=p
                if count==MAX_VISIBLE then break end
            end
        end
    end
    for i=count+1,#state.nodes do
        local slot=state.nodes[i]
        if slot.enabled then gui.set_enabled(slot.node,false);slot.enabled=false end
    end
    state.count=count
end
function M.test(world)
    local a,b=M.placements(world),M.placements(world)
    assert(#a>0 and #a<=112 and #a==#b,"Flora count must be bounded")
    for i,p in ipairs(a) do
        assert(p.x==b[i].x and p.y==b[i].y and p.variant==b[i].variant and p.visual==b[i].visual,"Flora must follow the world seed")
        assert(p.stretch>=.78 and p.stretch<=1.34 and p.margin_factor>=math.sqrt(2) and p.visual.growth>0,"Bounded flora geometry")
        assert(variants[p.variant] and p.x>=0 and p.y>=0 and p.x<=world.w*world.tile_size
            and p.y<=world.h*world.tile_size,"Flora placement must be within world")
    end
    for _,spec in pairs(variants) do
        local rgba,w,h=Nature.rasterize(spec.kind,spec.seed,SIZE,SIZE,spec.palette~="ocean")
        assert(w==SIZE and h==SIZE and #rgba==SIZE*SIZE*4,"Flora texture size mismatch")
        local other=Nature.rasterize(spec.kind,spec.seed,SIZE,SIZE,spec.palette~="ocean")
        assert(rgba==other,"Flora texture must be deterministic")
        local clear,visible,translucent=0,0,0
        for i=4,#rgba,4 do local a=rgba:byte(i); if a==0 then clear=clear+1 elseif a<255 then translucent=translucent+1 end; if a>8 then visible=visible+1 end end
        assert(clear>SIZE*SIZE*.3 and visible>100 and translucent>100,"Flora must have transparent silhouette and tissue")
    end
end
return M
