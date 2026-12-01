-- Неколлизионная растительность дальнего плана: мир не меняется.
local Field = require "visual_core.vegetation_field"
local Nature = require "visual_core.procedural_nature"
local Motion = require "visual_core.vegetation_motion"
local Parallax = require "visual_core.parallax"
local Texture = require "visual_core.dynamic_texture"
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
        local rgba=Nature.rasterize(spec.kind,spec.seed,SIZE,SIZE,{palette=spec.palette})
        if not Texture.upload(item,rgba,1) then return nil end
    end
    return item.name
end
function M.hide(state)
    for _,slot in ipairs(state.nodes) do gui.set_enabled(slot.node,false) end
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
    for _,p in ipairs(state.points) do
        local dx,dy=kx,ky
        if p.depth==.62 then dx,dy=cx_far,cy_far end
        local radius=math.max(30,math.min(160,115*p.scale*scale*(p.condition==0 and 1.16 or 1)))
        local tx,ty=cx+(p.x-center_x-dx)*scale,cy-(p.y-center_y-dy)*scale
        if tx>=-radius and tx<=w+radius and ty>=-radius and ty<=h+radius then
            local name=texture(state,p.variant)
            if name then
                count=count+1
                local slot=state.nodes[count]
                if not slot then
                    local n=gui.new_box_node(vmath.vector3(),vmath.vector3())
                    gui.set_layer(n,"deepwater")
                    slot={node=n}
                    state.nodes[count]=slot
                end
                local n=slot.node
                if slot.texture~=name then gui.set_texture(n,name);slot.texture=name end
                local sway,rotation=Motion.sway(time,p.condition==1 and .40 or .65,.65,p.phase,.8)
                gui.set_enabled(n,true)
                gui.set_position(n,vmath.vector3(tx+sway,ty,0))
                local stretch=p.kind=="kelp" and 1.22 or .86
                gui.set_size(n,vmath.vector3(radius*2/stretch,radius*2*stretch,0))
                gui.set_rotation(n,vmath.vector3(0,0,p.rotation+rotation))
                local pulse=.5+.5*math.sin(time*(p.condition==2 and 1.8 or 1.25)+p.phase)
                -- Слабая пульсация яркости, не отдельный световой проход.
                local tint=p.biome==2 and vmath.vector4(.94,.96,.65,.31+.09*pulse)
                    or vmath.vector4(.74,.97,1,.32+.10*pulse)
                gui.set_color(n,tint)
                if count==MAX_VISIBLE then break end
            end
        end
    end
    for i=count+1,#state.nodes do gui.set_enabled(state.nodes[i].node,false) end
    state.count=count
end
function M.test(world)
    local a,b=M.placements(world),M.placements(world)
    assert(#a>0 and #a<=112 and #a==#b,"Flora count must be bounded")
    for i,p in ipairs(a) do
        assert(p.x==b[i].x and p.y==b[i].y and p.variant==b[i].variant,"Flora must follow the world seed")
        assert(variants[p.variant] and p.x>=0 and p.y>=0 and p.x<=world.w*world.tile_size
            and p.y<=world.h*world.tile_size,"Flora placement must be within world")
    end
    for _,spec in pairs(variants) do
        local rgba,w,h=Nature.rasterize(spec.kind,spec.seed,SIZE,SIZE,{palette=spec.palette})
        assert(w==SIZE and h==SIZE and #rgba==SIZE*SIZE*4,"Flora texture size mismatch")
    end
end
return M
