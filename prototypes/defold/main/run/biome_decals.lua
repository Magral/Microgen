-- Неколлизионные пятна грунта. Три фиксированные текстуры, шесть
-- переиспользуемых узлов. Генерация не зависит от RNG симуляции.
local Decal=require "visual_core.procedural_decal"
local Texture=require "visual_core.dynamic_texture"
local M={}
local SIZE,MAX_VISIBLE=64,6
local specs={
    {kind="moss",palette="organic",seed=317},
    {kind="puddle",palette="ice",seed=521},
    {kind="crack",palette="stone",seed=839},
}
local function pixels(index)
    local spec=specs[index]
    return Decal.rasterize(spec.kind,spec.seed,SIZE,SIZE,{palette=spec.palette,detail=2,opacity=.70,roughness=.65})
end
function M.new()
    return {nodes={},textures={},ready=0,count=0}
end
function M.hide(state)
    for _,slot in ipairs(state.nodes) do
        if slot.enabled then gui.set_enabled(slot.node,false);slot.enabled=false end
    end
    state.count=0
end
local function prepare(state)
    -- Не более одной генерации/загрузки за кадр; после трёх успешных
    -- загрузок CPU-строки не удерживаются, GPU-текстуры переиспользуются.
    if state.ready==#specs then return end
    local i=state.ready+1
    local item=state.textures[i]
    if not item then
        item=Texture.new("microgen_bed_decal_"..i,SIZE,SIZE)
        state.textures[i]=item
    end
    if Texture.upload(item,pixels(i),1) or Texture.is_ready(item) then state.ready=i end
end
local function variant(world,col,row)
    local x,y=(col+.5)*world.tile_size,(row+.5)*world.tile_size
    local condition=world.conditions[world:biome(x,y)]
    return condition==1 and 2 or (condition==2 and 3 or 1)
end
function M.draw(state,world,x0,x1,y0,y1,project,scale,dense)
    if dense then M.hide(state);return end
    prepare(state)
    local count=0
    -- Выбор в координатах мира, без мерцания вариантов при движении камеры.
    for row=math.ceil(y0/3)*3,y1,3 do
        for col=math.ceil(x0/3)*3,x1,3 do
            if count>=MAX_VISIBLE then break end
            if world.cells[row*world.w+col+1]~=1 then
                local index=variant(world,col,row)
                local item=state.textures[index]
                if item and Texture.is_ready(item) then
                    local x,y=project({x=(col+.5)*world.tile_size,y=(row+.5)*world.tile_size})
                    local size=math.min(190,world.tile_size*.82*scale)
                    if x>=size*.5 and x<=2460-size*.5 and y>=size*.5 and y<=1080-size*.5 then
                        count=count+1
                        local slot=state.nodes[count]
                        if not slot then
                            local node=gui.new_box_node(vmath.vector3(),vmath.vector3())
                            gui.set_layer(node,"bed_decals")
                            gui.set_material(node,"gel_background")
                            gui.set_enabled(node,false)
                            slot={node=node,enabled=false}
                            state.nodes[count]=slot
                        end
                        local node=slot.node
                        if slot.texture~=item.name then gui.set_texture(node,item.name);slot.texture=item.name end
                        gui.set_position(node,vmath.vector3(x,y,0))
                        gui.set_size(node,vmath.vector3(size,size*.76,0))
                        if slot.col~=col or slot.row~=row or slot.world~=world then
                            local angle=(world.seed_value+col*37+row*71)%360
                            gui.set_rotation(node,vmath.vector3(0,0,angle))
                            gui.set_color(node,vmath.vector4(.78,.89,.86,.27))
                            slot.col,slot.row,slot.world=col,row,world
                        end
                        if not slot.enabled then gui.set_enabled(node,true);slot.enabled=true end
                    end
                end
            end
        end
        if count>=MAX_VISIBLE then break end
    end
    for i=count+1,#state.nodes do
        local slot=state.nodes[i]
        if slot.enabled then gui.set_enabled(slot.node,false);slot.enabled=false end
    end
    state.count=count
end
function M.test()
    for i=1,#specs do
        local rgba,w,h=pixels(i)
        assert(w==SIZE and h==SIZE and #rgba==SIZE*SIZE*4 and rgba==pixels(i),"Deterministic bounded decal")
        local clear,visible=0,0
        for offset=4,#rgba,4 do
            local alpha=rgba:byte(offset)
            if alpha==0 then clear=clear+1 elseif alpha>8 then visible=visible+1 end
        end
        assert(clear>0 and visible>0,"Decal needs a transparent border and visible pigment")
    end
end
return M
