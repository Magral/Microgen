local Melee=require "main.run.melee"
local Stagger = require "main.run.boss_stagger"
local Art = require "main.arena_art"
local BodyArt = require "main.body_art"
local GelShape = require "main.gel_shape"
local Tissue = require "main.tissue_motion"
local Anatomy = require "main.anatomy"
local Fixture = require "main.arena_data"
local Genome = require "main.run.genome"
local Ocean = require "main.run.ocean"
local OceanLight = require "main.run.ocean_light"
local WallCells = require "main.run.wall_cells"
local Effects = require "main.run.effects_view"
local GuiPool = require "visual_core.gui_pool"
local OrganicMotion = require "visual_core.organic_motion"
local Lifecycle = require "main.run.tissue_lifecycle"
local Decals = require "main.run.biome_decals"
local Routes=require "main.run.routes"
local offset=require("main.run.combat_math").offset

local Scene = {}
Scene.__index = Scene
local WIDTH, HEIGHT = Fixture.size[1], Fixture.size[2]
local CX, CY = WIDTH / 2, HEIGHT * .49
local HP_TRACK = vmath.vector4(.04,.11,.14,.42)
local HP_FILL = vmath.vector4(.70,.80,.79,.60)
local WHITE = vmath.vector4(1,1,1,1)
local NEST_LABELS = {"ГЕНОМ", "ПИТАНИЕ", "ПАРАЗИТ"}
local NEST_LABEL_COLORS = {
    vmath.vector4(.87,.75,1,1), vmath.vector4(.70,1,.70,1), vmath.vector4(1,.63,.61,1)
}
local LANDMARK_STYLE=hash("landmark_style")
local COLONY_TARGET=hash("colony_target")
local SUBSTRATE_STYLE=hash("substrate_style")
local WALL_CENTER=hash("wall_center")
local WALL_PLANES={}
for i=1,8 do WALL_PLANES[i]=hash("wall_plane_"..i) end
local SUBSTRATE_KIND={wall=0,bed=1,bed_fibril=2,fibril=3}
local BIOME_TINT = {vmath.vector4(.72,.88,1,1), vmath.vector4(1,.89,.60,1)}
local WORLD_GRAIN = 2147483647
local TAU = 2*math.pi

local FRAMES = {
    prey = {"actor_00", "actor_03", "actor_10"},
    hunter = {"actor_01", "actor_07", "actor_14"},
    spitter = {"actor_02", "actor_06", "actor_12"},
    miniboss = {"actor_15"},
    boss = {"actor_18"},
}

local function grain(x,y,seed,salt)
    local high=math.floor(seed/65536)
    local seed_term=(seed%65536*83492791+((high*83492791)%WORLD_GRAIN)*65536)%WORLD_GRAIN
    local n=(x*73856093+y*19349663+seed_term+salt*15485863)%WORLD_GRAIN
    return ((n*48271+12820163)%WORLD_GRAIN)/WORLD_GRAIN
end

local function position(node,x,y)
    gui.set_position(node,vmath.vector3(x,y,0))
end

local function size(node,w,h)
    gui.set_size(node,vmath.vector3(w,h,0))
end

local function box(layer)
    local node = gui.new_box_node(vmath.vector3(),vmath.vector3())
    gui.set_layer(node,layer)
    if layer=="bed" or layer=="substrate" then gui.set_material(node,"gel_background") end
    return node
end

local function sprite(slot, texture, frame)
    if slot.frame == frame and slot.texture == texture then return end
    gui.set_texture(slot.node,texture)
    gui.play_flipbook(slot.node,frame)
    slot.frame, slot.texture = frame,texture
end

local function pool(layer, label, maximum)
    local group = GuiPool.new(function()
        if label then
            local node = gui.new_text_node(vmath.vector3(), "")
            gui.set_font(node, "interface")
            gui.set_layer(node, layer)
            return node
        end
        return box(layer)
    end, maximum)
    group.layer, group.label = layer, label
    return group
end

-- Временное исчерпание визуального бюджета не должно останавливать update.
local function take(group)
    local slot=GuiPool.take(group)
    if not slot and not group.overflow_reported then
        group.overflow_reported=true
        print("MICROGEN VISUAL POOL SATURATED layer="..tostring(group.layer).." limit="..tostring(group.maximum))
    end
    return slot
end

local POOL_NAMES={"bed","walls","landmarks","fields","organisms","fragments","objects","effects","labels","health_bars","cyst_glow"}

local function finish(group)
    return GuiPool.finish(group)
end

local function frame_index(frame)
    return tonumber(frame:match("^actor_(%d+)$"))
end

local function color_at(alpha, color)
    return vmath.vector4(color.x,color.y,color.z,alpha)
end

local function smoothstep(lo,hi,value)
    local t=math.max(0,math.min(1,(value-lo)/(hi-lo)))
    return t*t*(3-2*t)
end

local function breathing_scale(time,seed,amplitude)
    return OrganicMotion.breathing_scale(time,seed,amplitude)
end

local function breathing_shape(time,seed,amplitude)
    return OrganicMotion.breathing_shape(time,seed,amplitude)
end

local function damage_shape(reaction)
    return OrganicMotion.damage_shape(reaction)
end

local function damage_direction(player, facing, source)
    local origin = source and source.pos
    if not origin then return 0, 0 end
    local x, y = origin.x or origin[1], origin.y or origin[2]
    if type(x) ~= "number" or type(y) ~= "number" then return 0, 0 end
    local dx, dy = x - player.x, y - player.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.0001 then return 0, 0 end
    dx, dy = dx / length, dy / length
    local cos_facing, sin_facing = math.cos(facing or 0), math.sin(facing or 0)
    return dx * cos_facing + dy * sin_facing, -dx * sin_facing + dy * cos_facing
end

local function feeding_turn(progress)
    return OrganicMotion.absorption_turn(progress)
end

local function feeding_pose(sim,item,progress)
    local entry=item.entry_distance or item.r or 0
    local depth=math.min(sim:body_radius()*.32,entry*.35)
    local x,y,scale,opacity=OrganicMotion.absorption_pose(progress,item.entry_angle or 0,entry,depth)
    return {x=sim.player.x+x,y=sim.player.y+y},scale,opacity
end

local function visibly_inside(x,y,padding)
    return x >= -padding and y >= -padding and x <= WIDTH+padding and y <= HEIGHT+padding
end

function Scene.new(tissue_atlas)
    -- 0: выключено (аварийный fallback); 1: преломление; 2: контроль без смещения.
    -- Режим 2 разрешён только в детерминированной визуальной фикстуре.
    local mode=sys.get_config_string("microgen.gel_optics","1")
    local optics_mode=mode=="0" and 0 or (mode=="2" and sys.get_config_string("microgen.visual_capture","0")=="1" and 2 or 1)
    return setmetatable({
        optics_mode=optics_mode,optics_active=false,optics_needed=false,
        atlas=tissue_atlas, anatomy=Anatomy.new("anatomy"), ocean=Ocean.new(WIDTH,HEIGHT,CX,CY),
        -- Пулы выделяются лениво. Бюджет стен и грунта учитывает отдаление камеры;
        -- неиспользуемые узлы скрываются, а не пересоздаются.
        walls=pool("substrate",nil,1024), bed=pool("bed",nil,512), landmarks=pool("substrate",nil,48),
        fields=pool("fields",nil,96), organisms=pool("organisms",nil,64), fragments=pool("organisms",nil,96),
        objects=pool("objects",nil,96), effects=pool("effects",nil,192), labels=pool("world_labels",true,96),
        health_bars=pool("world_labels",nil,128), cyst_glow=pool("cyst_glow",nil,12), decals=Decals.new(),
        motions=setmetatable({},{__mode="k"}), scale=1,width=WIDTH,height=HEIGHT,
        hud_visible=true,world_label_positions={},
        impact_x=0,impact_y=0,impact_strength=0,
    },Scene)
end

function Scene:project(p)
    return CX+(p.x-self.x)*self.scale, CY-(p.y-self.y)*self.scale
end

function Scene.test_wall_cells(world)
    WallCells.test(world,grain)
end

function Scene:terrain_frame(world,col,row)
    if self.terrain_source~=world then
        self.terrain_source,self.frames=world,{}
    end
    local id=row*world.w+col+1
    local entry=self.frames[id]
    if entry~=nil then return entry end
    local solid=world.cells[id]==1
    local kind
    if solid then kind="wall"
    else
        local growth=grain(math.floor(col/3),math.floor(row/3),world.seed_value,1)<.43
        local fibril=grain(col,row,world.seed_value,2)<.095
        kind=growth and (fibril and "bed_fibril" or "bed") or (fibril and "fibril" or false)
    end
    if kind then
        local x,y=(col+.5)*world.tile_size,(row+.5)*world.tile_size
        local biome=world:biome(x,y)
        local phase=math.floor(grain(col,row,world.seed_value,0)*4+.5)%4
        entry={frame=kind.."_"..(biome-1).."_"..phase,x=x,y=y,solid=solid,tint=BIOME_TINT[biome],
            style=vmath.vector4(SUBSTRATE_KIND[kind],biome-1,grain(col,row,world.seed_value,7),phase)}
        if solid then
            local geometry=WallCells.geometry(world,col,row,grain)
            local c=geometry.center
            entry.wall_center=vmath.vector4(c[1],c[2],c[3],c[4])
            entry.wall_planes={}
            for i,v in ipairs(geometry.planes) do entry.wall_planes[i]=vmath.vector4(v[1],v[2],v[3],v[4]) end
        end
    else entry=false end
    self.frames[id]=entry
    return entry
end

function Scene:render_ground(sim)
    local world, scale = sim.world, self.scale
    local tile = world.tile_size
    local x0 = math.max(0, math.floor((self.x-CX/scale-110)/tile))
    local x1 = math.min(world.w-1, math.floor((self.x+(WIDTH-CX)/scale+110)/tile))
    local y0 = math.max(0, math.floor((self.y-(HEIGHT-CY)/scale-110)/tile))
    local y1 = math.min(world.h-1, math.floor((self.y+CY/scale+110)/tile))
    for row=y0,y1 do
        for col=x0,x1 do
            local entry=self:terrain_frame(world,col,row)
            if entry then
                -- Твёрдые каменные клетки — полноценные визуальные объекты.
                -- Резервируем их экранный силуэт до раскладки подписей гнёзд
                -- и колоний, иначе подпись может лечь на край каменной гряды.
                if entry.solid then
                    self:reserve_world_label_obstacle({x=entry.x,y=entry.y},tile*.58)
                end
                -- Бюджеты независимы: нельзя заменять переполненный пул стен пулом грунта.
                local slot
                if entry.solid then slot=take(self.walls)
                else slot=GuiPool.take(self.bed) end
                if slot then
                if not slot.substrate then
                    gui.set_material(slot.node,"substrate")
                    gui.set_color(slot.node,WHITE)
                    slot.substrate=true
                end
                if slot.entry~=entry then
                    gui.set(slot.node,SUBSTRATE_STYLE,entry.style)
                    if entry.solid then
                        gui.set(slot.node,WALL_CENTER,entry.wall_center)
                        for i,property in ipairs(WALL_PLANES) do gui.set(slot.node,property,entry.wall_planes[i]) end
                    end
                    slot.entry=entry
                end
                local x,y=CX+(entry.x-self.x)*scale,CY-(entry.y-self.y)*scale
                if slot.x~=x or slot.y~=y then
                    position(slot.node,x,y)
                    slot.x,slot.y=x,y
                end
                if slot.scale~=scale then
                    size(slot.node,208*scale,208*scale)
                    slot.scale=scale
                end
                end
            end
        end
    end
    Decals.draw(self.decals,world,x0,x1,y0,y1,function(p) return self:project(p) end,scale,self.dense_combat)
    local time=self.visual_time
    for _,nest in ipairs(world.nests) do
        local kind=math.max(0,math.min(2,nest.kind or 0))
        if self:draw_landmark(nest.pos,232,kind,nest.used,world.seed_value) then
            if self.capture_counts then self.capture_counts.nests=self.capture_counts.nests+1 end
            -- Истощённое гнездо отличается видом; подпись оставляем только активным.
            if not nest.used then
                self:draw_world_label({x=nest.pos.x,y=nest.pos.y-148},NEST_LABELS[kind+1],NEST_LABEL_COLORS[kind+1],.72)
            end
        end
    end
    for index,colony in ipairs(world.colonies) do
        local variant=(index-1)%4
        local entry=self.colony_entry
        local progress=entry and entry.sim==sim and entry.world==world and entry.index==index and entry.progress or 0
        local blend=progress*progress*(3-2*progress)
        local p=colony.pos
        local radius=sim:body_radius()
        local diameter=360+(math.max(360,2*(radius+58))-360)*blend
        if blend>0 then
            p={x=p.x+(sim.player.x-p.x)*blend,y=p.y+(sim.player.y-p.y)*blend}
        end
        if self:draw_landmark(p,diameter,3+variant,false,world.seed_value,
            vmath.vector4(blend,(radius+13)/(diameter*.5),0,0),colony.pos) then
            if self.capture_counts then
                self.capture_counts.colonies=self.capture_counts.colonies+1
                self.capture_counts.colony_approach=math.max(self.capture_counts.colony_approach or 0,blend)
            end
            -- Единственный постоянный якорь. У HUD/других объектов скрываем,
            -- а не переносим название в произвольное место экрана.
            if blend==0 then
                local label=self:draw_world_label({x=colony.pos.x,y=colony.pos.y+183},"КОЛОНИЯ "..tostring(index),
                    vmath.vector4(.83,.96,.91,1),.68,0)
                if label and self.capture_counts then self.capture_counts.colony_labels=self.capture_counts.colony_labels+1 end
            end
        end
    end
end

function Scene:draw_landmark(p,diameter,kind,used,seed,target,identity)
    local x,y=self:project(p)
    local extent=diameter*self.scale
    if not visibly_inside(x,y,extent*.5) then return end
    local slot=take(self.landmarks)
    if not slot then return end
    if not slot.landmark then
        gui.set_material(slot.node,"landmark")
        gui.set_color(slot.node,WHITE)
        slot.landmark=true
    end
    position(slot.node,x,y)
    size(slot.node,extent,extent)
    identity=identity or p
    local phase=(identity.x*.013+identity.y*.021+((seed or 0)%997)*.017)%TAU
    gui.set(slot.node,LANDMARK_STYLE,vmath.vector4(kind,used and 1 or 0,self.visual_time,phase))
    gui.set(slot.node,COLONY_TARGET,target or vmath.vector4(0))
    return true
end

function Scene:draw_effect(group, frame, p, radius, color, angle)
    if self.secondary_effect then
        if self.secondary_limit and group==self.effects and group.count>=self.secondary_limit then return end
        color=color_at(color.w*.53,color)
    end
    local x,y = self:project(p)
    local extent = radius*self.scale
    if not visibly_inside(x,y,extent) then return end
    local slot = take(group)
    if not slot then return end
    sprite(slot,"cells",frame)
    position(slot.node,x,y)
    size(slot.node,extent*2,extent*2)
    gui.set_color(slot.node,color)
    gui.set_rotation(slot.node,vmath.vector3(0,0,angle or 0))
end

function Scene:set_labels_visible(visible)
    self.hide_labels = not visible
    if self.hide_labels then
        self.labels.count = 0
        finish(self.labels)
    end
end

function Scene:draw_number(p, message, color, scale)
    if self.hide_labels then return end
    local x,y = self:project(p)
    if not visibly_inside(x,y,50) then return end
    local slot = take(self.labels)
    if not slot then return end
    gui.set_text(slot.node,message)
    gui.set_color(slot.node,color)
    gui.set_scale(slot.node,vmath.vector3(scale,scale,1))
    position(slot.node,x,y)
end

-- Подписи раскладываются в экранных координатах: обходят HUD, уже
-- размещённые подписи и силуэты игровых объектов, не только друг друга.
local function overlaps_label(x,y,width,height,other,padding)
    padding=padding or 0
    return math.abs(x-other.x)<(width+other.width)*.5+padding
        and math.abs(y-other.y)<(height+other.height)*.5+padding
end

function Scene:reset_world_label_layout()
    self.world_label_positions={}
    self.world_label_obstacles={}
end

function Scene:reserve_world_label_obstacle(p,radius_x,radius_y)
    local x,y=self:project(p)
    local rx,ry=math.max(8,radius_x*self.scale),math.max(8,(radius_y or radius_x)*self.scale)
    if not visibly_inside(x,y,math.max(rx,ry)) then return end
    local obstacles=self.world_label_obstacles or {}
    obstacles[#obstacles+1]={x=x,y=y,width=rx*2,height=ry*2}
    self.world_label_obstacles=obstacles
end

-- Правый верхний HUD включает мини-карту и две кнопки. Резервируем
-- его фактическую safe area, иначе длинное название атаки оказывается под ним.
local function hud_overlap(scene,x,y,width,height)
    if not scene.hud_visible then return false end
    local right=scene.hud_right or WIDTH-42
    local top=scene.hud_top or HEIGHT-33
    return (x-width*.5<900 and y+height*.5>HEIGHT-450)
        or (x+width*.5>right-560 and y+height*.5>top-210)
end

-- Числа получают только близкие к попаданию свободные позиции; не
-- переносятся в другой конец экрана и не перекрывают HUD/предупреждения.
function Scene:place_feedback(p,message,scale)
    if self.hide_labels then return nil end
    local x,y=self:project(p)
    local width,height=math.max(44,#message*19*scale+12),math.max(28,32*scale)
    local placed=self.world_label_positions
    local offsets={{0,0},{0,36},{0,-36},{48,0},{-48,0},{48,36},{-48,36},{0,72},{0,-72}}
    for _,offset in ipairs(offsets) do
        local px,py=x+offset[1],y+offset[2]
        if px-width*.5>=24 and px+width*.5<=WIDTH-24 and py-height*.5>=30
            and py+height*.5<=HEIGHT-30 and not hud_overlap(self,px,py,width,height) then
            local clear=true
            for _,other in ipairs(placed) do
                if overlaps_label(px,py,width,height,other,8) then clear=false;break end
            end
            if clear then
                placed[#placed+1]={x=px,y=py,width=width,height=height}
                self.feedback_labels=(self.feedback_labels or 0)+1
                return {x=self.x+(px-CX)/self.scale,y=self.y-(py-CY)/self.scale}
            end
        end
    end
end

function Scene:place_world_label(p,message,scale,local_limit)
    if self.hide_labels then return p end
    scale=scale or 1
    local anchor_x,anchor_y=self:project(p)
    -- Считаем UTF-8 символы, а не байты: кириллица занимает несколько байт.
    local chars=#(message:gsub("[\128-\191]",""))
    -- Берём запас по реальной ширине кириллического шрифта: прежняя
    -- оценка по 13 px обрезала длинные подсказки у левого края экрана.
    local width=math.max(92,chars*19*scale+16)
    local height=math.max(28,32*scale)
    local placed=self.world_label_positions or {}
    local obstacles=self.world_label_obstacles or {}
    local step=math.max(30,height+12)
    local candidates={{0,0},{0,-step},{0,step},{step,0},{-step,0},
        {step,-step},{-step,-step},{step,step},{-step,step},
        {0,-step*2},{0,step*2},{step*2,0},{-step*2,0},
        {step*2,-step},{-step*2,-step},{step*2,step},{-step*2,step},
        {0,-step*3},{0,step*3},{step*3,0},{-step*3,0}}
    -- Подпись у верхней левой панели должна получить полноценную полосу
    -- справа от HUD или место под ним: коротких шагов от якоря недостаточно.
    if not local_limit and self.hud_visible and anchor_x-width*.5<900 and anchor_y+height*.5>HEIGHT-450 then
        local right_x=900+width*.5+16
        local below_y=HEIGHT-450-height*.5-16
        for _,dy in ipairs({0,-step,step,-step*2,step*2,-step*3,step*3}) do
            candidates[#candidates+1]={right_x-anchor_x,dy}
        end
        for _,dx in ipairs({0,step,-step,step*2,-step*2,step*3,-step*3}) do
            candidates[#candidates+1]={dx,below_y-anchor_y}
        end
    end
    local best_x,best_y,best_cost=nil,nil,math.huge
    for index,offset in ipairs(candidates) do
        local x,y=anchor_x+offset[1],anchor_y+offset[2]
        if (not local_limit or offset[1]^2+offset[2]^2<=local_limit^2)
            and x-width*.5>=24 and x+width*.5<=WIDTH-24
            and y-height*.5>=30 and y+height*.5<=HEIGHT-30 then
            local collision=hud_overlap(self,x,y,width,height)
            if not collision then
                for _,other in ipairs(placed) do
                    if overlaps_label(x,y,width,height,other,18) then collision=true;break end
                end
            end
            if not collision then
                for _,other in ipairs(obstacles) do
                    if overlaps_label(x,y,width,height,other,12) then collision=true;break end
                end
            end
            if not collision then
                local cost=math.abs(offset[1])+math.abs(offset[2])+index*.01
                if cost<best_cost then best_x,best_y,best_cost=x,y,cost end
                break
            end
        end
    end
    -- Если локальное кольцо занято, ищем ближайшую свободную ячейку
    -- по всей видимой области. Не возвращаем исходную позицию поверх объекта:
    -- в крайнем случае подпись пропускается, а не превращается в визуальный шум.
    if not best_x and not local_limit then
        local grid=math.max(32,height+12)
        local columns=math.floor((WIDTH-width-48)/grid)
        local rows=math.floor((HEIGHT-height-60)/grid)
        for row=0,rows do
            local y=30+height*.5+row*grid
            for column=0,columns do
                local x=24+width*.5+column*grid
                local collision=hud_overlap(self,x,y,width,height)
                if not collision then
                    for _,other in ipairs(placed) do
                        if overlaps_label(x,y,width,height,other,18) then collision=true;break end
                    end
                end
                if not collision then
                    for _,other in ipairs(obstacles) do
                        if overlaps_label(x,y,width,height,other,12) then collision=true;break end
                    end
                end
                if not collision then
                    local cost=math.abs(x-anchor_x)+math.abs(y-anchor_y)
                    if cost<best_cost then best_x,best_y,best_cost=x,y,cost end
                end
            end
        end
    end
    if not best_x then return nil end
    placed[#placed+1]={x=best_x,y=best_y,width=width,height=height}
    self.world_label_positions=placed
    local factor=math.max(.01,self.scale or 1)
    return {x=self.x+(best_x-CX)/factor,y=self.y-(best_y-CY)/factor}
end

function Scene:draw_world_label(p,message,color,scale,local_limit)
    local adjusted=self:place_world_label(p,message,scale,local_limit)
    if not adjusted then return nil end
    self:draw_number(adjusted,message,color,scale)
    return adjusted
end

function Scene:draw_atlas(group,texture,frame,p,width,height,color,angle)
    local x,y=self:project(p)
    width,height=width*self.scale,height*self.scale
    if not visibly_inside(x,y,(width+height)*.5) then return end
    local slot=take(group)
    if not slot then return end
    sprite(slot,texture,frame)
    position(slot.node,x,y)
    size(slot.node,width,height)
    gui.set_color(slot.node,color)
    gui.set_rotation(slot.node,vmath.vector3(0,0,-math.deg(angle or 0)))
end

function Scene:draw_combat(group,frame,p,width,height,color,angle)
    if self.secondary_effect then
        if self.secondary_limit and group==self.effects and group.count>=self.secondary_limit then return end
        color=color_at(color.w*.53,color)
    end
    self:draw_atlas(group,"combat",frame,p,width,height,color,angle)
end

local function feeding_contact(sim)
    local x,y,total=0,0,0
    for _,group in ipairs({sim.remains,sim.pickups,sim.enemies}) do
        for _,item in ipairs(group) do
            if item.captured and item.entry_angle then
                local progress=item.engulf or item.progress or 0
                local weight=math.sin(math.pi*math.min(1,progress/.76))
                local angle=item.entry_angle-sim.facing
                x,y=x+math.cos(angle)*weight,y-math.sin(angle)*weight
                total=total+1
            end
        end
    end
    local bite=sim.bite_flash or 0
    if bite>0 then x=x+bite;total=total+1 end
    if total==0 then return 0,0,0 end
    local length=math.sqrt(x*x+y*y)
    if length<.0001 then return 0,0,0 end
    return x/length,y/length,math.min(1,length/total)
end

local function body_art(kind, id, genome, is_player)
    if is_player or (genome and kind~="boss" and kind~="miniboss") then
        local family=genome and genome.family or 0
        return "body_"..family,BodyArt[family+1],108
    end
    local options=FRAMES[kind] or FRAMES.hunter
    local frame=options[id % #options + 1]
    -- Единый визуальный запас вокруг аналитического силуэта; радиус симуляции прежний.
    return frame,BodyArt[1],108
end

-- Размер сравнивается с фактическим радиусом игрока, не с типом врага.
local function enemy_health_fraction(actor, player_radius, is_player)
    if is_player or actor.captured or not actor.r or (actor.kind~="boss" and actor.r<=player_radius)
        or not actor.hp or actor.hp<=0 or not actor.max_hp or actor.max_hp<=0 then return nil end
    local kind=actor.kind
    if kind~="prey" and kind~="hunter" and kind~="spitter" and kind~="miniboss" and kind~="boss" then return nil end
    return math.min(1,actor.hp/actor.max_hp)
end

function Scene:draw_body(sim, actor, is_player, serial)
    local radius=is_player and sim:body_radius() or actor.r
    local genome=is_player and sim.player_genome or actor.genome
    if is_player then genome=GelShape.visual_genome(genome,sim.run_loadout and sim.run_loadout.form) end
    local frame,dimensions,source_radius=body_art(actor.kind,actor.id or serial or 1,genome,is_player)
    local body_position, shrink, opacity=actor.pos,1,1
    if actor.captured then
        body_position,shrink,opacity=feeding_pose(sim,actor,actor.engulf or 0)
    end
    local x,y = self:project(body_position)
    if not visibly_inside(x,y,radius*2*self.scale) then return end
    -- Резервируем последний узел для игрока.
    if not is_player and self.organisms.maximum and self.organisms.count>=self.organisms.maximum-1 then return end
    local slot = take(self.organisms)
    if not slot then return end
    if self.capture_counts then
        if is_player then self.capture_counts.player=1
        elseif actor.kind=="boss" then self.capture_counts.bosses=self.capture_counts.bosses+1
        elseif actor.kind=="miniboss" then self.capture_counts.minibosses=self.capture_counts.minibosses+1
        elseif actor.kind=="spitter" then self.capture_counts.spitters=self.capture_counts.spitters+1 end
    end
    if slot.frame ~= frame then
        sprite(slot,"cells",frame)
        slot.pose = Tissue.attach(self.atlas,slot.node,frame)
    end
    local phase = self.visual_time
    -- Сохраняем органическое течение мембраны Visual-Core; в плотной
    -- группе уменьшаем только вторичное масштабирование чужих силуэтов.
    local amplitude=is_player and .014 or (self.dense_combat and .005 or .009)
    local breath_x,breath_y=breathing_shape(phase,actor.id or serial or 1,amplitude)
    local impact_x,impact_y=damage_shape(is_player and self.reaction or 0)
    if not is_player and not actor.captured then
        local force,dx,dy=Melee.recoil(sim,actor)
        x,y=x+dx*self.scale,y-dy*self.scale
        local squash=.16*force
        impact_x,impact_y=impact_x*(1-squash),impact_y/(1-squash)
    end
    local stretch = self.scale*radius/source_radius*shrink
    local motion=Tissue.motion(self.motions[actor],self.dt,actor.pos.x,actor.pos.y,genome,is_player and sim.facing or nil)
    self.motions[actor]=motion
    self.ocean:track(actor,actor.pos,radius)
    local angle = is_player and sim.facing or ((genome and genome.rotation or 0)+Tissue.turn(motion))
    local overscan = slot.pose and Tissue.OVERSCAN or 1
    position(slot.node,x,y)
    size(slot.node,dimensions[1]*stretch*breath_x*impact_x*overscan,
        dimensions[2]*stretch*breath_y*impact_y*overscan)
    gui.set_rotation(slot.node,vmath.vector3(0,0,-math.deg(angle)))
    local cx,cy,bite=0,0,0
    if is_player then cx,cy,bite=feeding_contact(sim) end
    local infected = (actor.infection_time or actor.infect or 0)>0
    if is_player then
        local pigment_color=sim:body_color()
        if self.pigment_color~=pigment_color then
            self.pigment_color=pigment_color
            self.player_pigment="#"..pigment_color
        end
    elseif slot.pigment_genome~=genome then
        slot.pigment_genome=genome
        slot.pigment_hex=genome and ("#"..Genome.colors(genome)[1])
    end
    local hp=is_player and sim.hp or actor.hp
    local maxhp=is_player and sim.max_hp or actor.max_hp
    local health=hp and hp/math.max(1,maxhp) or 1
    local pigment=infected and "#bfdb6b" or (is_player and self.player_pigment or slot.pigment_hex)
    local relative=math.sqrt((actor.pos.x-self.x)^2+(actor.pos.y-self.y)^2)
    local tint=opacity==1 and WHITE or color_at(opacity,WHITE)
    if not is_player and not actor.captured and radius>sim:body_radius()*2
            and (actor.boss_windup or 0)<=0 and (actor.boss_exposed or 0)<=0 then
        local threshold=sim:body_radius()*6+radius
        local haze=smoothstep(threshold*.9,threshold*1.45,relative)
        tint=vmath.vector4(1-haze*.72,1-haze*.62,1-haze*.53,opacity*(1-haze*.30))
    end
    gui.set_color(slot.node,tint)
    local lx,ly,energy,biome=OceanLight.sample(sim.world,body_position.x,body_position.y,phase,angle,is_player and "player" or actor.kind)
    local compact=not is_player and radius*self.scale<32
    if slot.pose then
        local mode=compact and 0 or self.optics_mode
        -- Растворение только уже захваченной ткани, в прежнем узле.
        local decay=actor.captured and Lifecycle.digestion(actor.engulf or 0) or 0
        -- Подсвечиваем активное пищеварение и редкую крупную форму
        -- внутри её ткани, без новых колец. В плотном бою выключено.
        local glow=0
        if not self.dense_combat and not actor.captured then
            if is_player and bite>0 and sim.build:rank("acid")>0 then glow=.10*bite
            elseif actor.kind=="miniboss" then glow=.06 end
        end
        Tissue.set_refraction(slot.pose,mode,decay,glow)
        if self.capture_counts and decay>0 then self.capture_counts.dissolving=self.capture_counts.dissolving+1 end
        if self.capture_counts and glow>0 then self.capture_counts.luminous=self.capture_counts.luminous+1 end
        if mode>0 then self.optics_needed=true end
    end
    Tissue.update(slot.pose,motion,phase,angle,dimensions[1]/(2*source_radius),dimensions[2]/(2*source_radius),
        cx,cy,bite,infected and .55 or (is_player and .67 or .4),pigment,health,is_player and self.reaction or 0,
        is_player and self.impact_x or 0,is_player and self.impact_y or 0,
        is_player and self.impact_strength or 0,compact,
        vmath.vector4(lx,ly,energy,biome),is_player and 0 or Tissue.phenotype(actor.kind))
    if not is_player and actor.id and slot.pose then
        local look=slot.body_look or {}
        slot.body_look=look
        look.frame,look.dimensions,look.source_radius=frame,dimensions,source_radius
        look.angle,look.tint,look.pose,look.frozen=angle,tint,slot.pose,nil
        self.next_body_looks[actor.id]=look
    end
    local fraction=enemy_health_fraction(actor,sim:body_radius(),is_player)
    if fraction and (not self.health_bars.maximum or self.health_bars.count+2<=self.health_bars.maximum) then
        -- Тонкая нейтральная шкала с фиксированным экранным пределом.
        -- Отдельный ленивый пул: не конкурирует с боевыми эффектами.
        local width=actor.kind=="boss" and 150 or math.max(24,math.min(60,radius*self.scale*.45))
        local by=y+radius*self.scale+10
        local track=take(self.health_bars)
        position(track.node,x,by)
        size(track.node,width,4)
        gui.set_color(track.node,HP_TRACK)
        local bar=take(self.health_bars)
        local filled=width*fraction
        position(bar.node,x-width*.5+filled*.5,by)
        size(bar.node,filled,2.6)
        gui.set_color(bar.node,HP_FILL)
        if actor.kind=="boss" and sim.world.layout and (not self.health_bars.maximum or self.health_bars.count+2<=self.health_bars.maximum) then
            local stunned=Stagger.active(actor)
            local progress=stunned and actor.boss_stun/Stagger.duration or actor.stagger or 0
            local base=take(self.health_bars)
            position(base.node,x,by+12)
            size(base.node,152,10)
            gui.set_color(base.node,vmath.vector4(.025,.045,.065,.95))
            local meter=take(self.health_bars)
            position(meter.node,x-75+75*progress,by+12)
            size(meter.node,150*progress,6)
            gui.set_color(meter.node,stunned and vmath.vector4(.36,1,.95,1) or vmath.vector4(1,.79,.25,1))
        end
    end
    if not is_player and not actor.captured then
        self.signal_actors[#self.signal_actors+1]={actor=actor,infected=infected}
    end
    return slot.pose
end

local function fragment_slice(part)
    if part.cut_start then return part.cut_start,part.cut_end end
    if part.piece_count then
        local index=part.piece_index or 0
        return TAU*index/part.piece_count,TAU*(index+1)/part.piece_count
    end
    return 0,math.pi*.25
end

function Scene:fragment_look(part)
    local look=self.fragment_looks[part]
    if look then return look end
    local genome=part.genome
    local body=self.body_looks[part.body_id]
    if body then
        if not body.frozen then
            local pose={}
            for key,value in pairs(body.pose) do pose[key]=value end
            body.frozen={frame=body.frame,dimensions=body.dimensions,source_radius=body.source_radius,
                angle=body.angle,tint=body.tint,pose=pose}
        end
        look=body.frozen
    else
        local frame,dimensions,source_radius=body_art(part.body_kind,part.body_id or part.id or 1,genome)
        local color=tonumber(part.body_infected and "bfdb6b" or Genome.colors(genome)[1],16)
        local r,g,b=math.floor(color/65536)/255,(math.floor(color/256)%256)/255,(color%256)/255
        look={frame=frame,dimensions=dimensions,source_radius=source_radius,angle=genome.rotation or 0,
            genome=genome,tint=WHITE,stain=vmath.vector4(r,g,b,part.body_infected and .55 or .40),phenotype=Tissue.phenotype(part.body_kind)}
    end
    self.fragment_looks[part]=look
    return look
end

function Scene:draw_fragment(part,p,shrink,opacity,turn,decay)
    if not part.genome then return end
    local look=self:fragment_look(part)
    if not self.atlas[look.frame] then return end
    local dimensions=look.dimensions
    local radius=part.body_radius or (part.r or 9)*1.8
    local stretch=self.scale*radius/look.source_radius*Tissue.OVERSCAN*shrink
    local angle=look.angle+(part.rotation or part.genome.rotation or 0)-(part.genome.rotation or 0)
    local origin=p
    if part.anchor then
        local spin=(part.turn or 0)+(turn or 0)
        local c,s=math.cos(spin),math.sin(spin)
        origin={x=p.x-(part.anchor.x*c-part.anchor.y*s)*shrink,
            y=p.y-(part.anchor.x*s+part.anchor.y*c)*shrink}
    end
    local x,y=self:project(origin)
    if not visibly_inside(x,y,math.max(dimensions[1],dimensions[2])*stretch*.7) then return end
    local slot=take(self.fragments)
    if not slot then return end
    if slot.fragment~=part then
        local first,last=fragment_slice(part)
        sprite(slot,"cells",look.frame)
        slot.pose=Tissue.attach_fragment(self.atlas,slot.node,look,first,last,part.genome.phase or 0)
        slot.fragment=part
    end
    if slot.pose then
        local mode=(look.pose and look.pose.compact) and 0 or self.optics_mode
        local tear=not self.dense_combat and part.piece_count and Lifecycle.release(part.release_delay) or 0
        Tissue.set_refraction(slot.pose,mode,decay or 0,0,tear)
        if self.capture_counts and tear>0 then self.capture_counts.torn=self.capture_counts.torn+1 end
        if self.capture_counts and (decay or 0)>0 then self.capture_counts.dissolving=self.capture_counts.dissolving+1 end
        if mode>0 then self.optics_needed=true end
    end
    position(slot.node,x,y)
    size(slot.node,dimensions[1]*stretch,dimensions[2]*stretch)
    gui.set_rotation(slot.node,vmath.vector3(0,0,-math.deg(angle+(turn or 0))))
    gui.set_color(slot.node,color_at(opacity*look.tint.w,look.tint))
end

function Scene:render(sim, breakup_time, camera)
    -- Счётчики относятся только к текущему кадру, включая восстановление
    -- после прерванной отрисовки.
    for _,name in ipairs(POOL_NAMES) do self[name].count=0 end
    self.optics_needed=false
    self.secondary_effect=false
    self.secondary_limit=nil
    self.secondary_nodes,self.feedback_labels=0,0
    self.signal_actors={}
    self.x,self.y=camera and camera.x or sim.player.x,camera and camera.y or sim.player.y
    self.hud_visible=not camera or camera.hud_visible==true
    self:reset_world_label_layout()
    local target=camera and camera.scale or math.min(WIDTH/1280,HEIGHT/720)*sim:view_zoom()
    if self.sim~=sim or self.world~=sim.world then
        self.sim,self.world=sim,sim.world
        self.scale,self.visual_time,self.elapsed,self.reaction=target,0,sim.elapsed,0
        self.impact_x,self.impact_y,self.impact_strength=0,0,0
        self.last_hp=sim.hp
        self.motions=setmetatable({},{__mode="k"})
        self.clones={}
        self.body_looks,self.next_body_looks={},{}
        self.fragment_looks=setmetatable({},{__mode="k"})
    end
    for id in pairs(self.next_body_looks) do self.next_body_looks[id]=nil end
    -- Камера визуальной фикстуры может задавать независимый шаг анимации.
    -- В обычном забеге единственный источник времени — симуляция.
    local dt=math.min(.1,math.max(0,camera and camera.visual_step or sim.elapsed-self.elapsed))
    self.elapsed,self.dt=sim.elapsed,dt
    self.visual_time=self.visual_time+dt
    if camera then
        self.scale=target
        self.capture_counts=self.capture_counts or {}
        self.capture_counts.nests,self.capture_counts.colonies=0,0
        self.capture_counts.colony_approach,self.capture_counts.colony_labels=0,0
        self.capture_counts.organisms,self.capture_counts.effects=0,0
        self.capture_counts.player,self.capture_counts.bosses=0,0
        self.capture_counts.minibosses,self.capture_counts.spitters=0,0
        self.capture_counts.dissolving,self.capture_counts.torn,self.capture_counts.luminous=0,0,0
    else
        self.capture_counts=nil
        if math.abs(target-self.scale)>0.0001 then
            self.scale=self.scale+(target-self.scale)*(1-math.exp(-dt*2))
        end
    end
    -- Плотность измеряется в пространстве игры, независимо от разрешения.
    -- Гистерезис не даёт стилю мигать на границе группы.
    local nearby=0
    local reach=math.max(280,sim:body_radius()*3.2)
    for _,actor in ipairs(sim.enemies) do
        if not actor.captured and (actor.hp or 0)>0
            and (actor.pos.x-sim.player.x)^2+(actor.pos.y-sim.player.y)^2<=reach^2 then
            nearby=nearby+1
        end
    end
    if self.density_sim~=sim then self.dense_combat=false;self.density_sim=sim end
    self.dense_combat=nearby>=(self.dense_combat and 4 or 5)
    self.ocean:begin(sim,self.x,self.y,self.scale,camera and camera.visual_step,self.dense_combat)
    -- Резервируем экранное место под объекты до размещения их подписей.
    for _,nest in ipairs(sim.world.nests or {}) do
        self:reserve_world_label_obstacle(nest.pos,116,116)
    end
    for _,colony in ipairs(sim.world.colonies or {}) do
        self:reserve_world_label_obstacle(colony.pos,145,145)
    end
    for _,actor in ipairs(sim.enemies or {}) do
        -- Визуальный силуэт противника шире физического радиуса: учитываем
        -- шипы, мембранный ореол и телеграфы, особенно у боссов.
        local visual_extent=actor.kind=="boss" and 2.15
            or actor.kind=="miniboss" and 1.72 or 1.42
        self:reserve_world_label_obstacle(actor.pos,math.max(24,actor.r or 24)*visual_extent)
    end
    -- Остатки и подобранные объекты тоже занимают экранное пространство.
    -- Без их резервирования подписи колоний ложатся прямо на силуэты клеток.
    for _,group in ipairs({sim.remains or {},sim.pickups or {}}) do
        for _,item in ipairs(group) do
            if item.pos then
                self:reserve_world_label_obstacle(item.pos,math.max(28,item.r or item.radius or 32)*1.45)
            end
        end
    end
    for _,cyst in ipairs(sim.cysts) do
        if not cyst.captured and not cyst.used then
            self:reserve_world_label_obstacle(cyst.pos,cyst.r*1.10)
        end
    end
    self:reserve_world_label_obstacle(sim.player,sim:body_radius()*1.08)
    self:render_ground(sim)
    local time=self.visual_time
    self.reaction=math.max(0,self.reaction-dt*1.4)
    self.impact_strength=math.max(0,self.impact_strength-dt*2.5)
    -- Health loss curls the membrane away from the direction the hit arrived.
    if sim.hp < (self.last_hp or sim.hp) then
        local lost=(self.last_hp or sim.hp)-sim.hp
        self.reaction=math.max(self.reaction,math.min(1,.28+lost/math.max(1,sim.max_hp)*2.4))
        local hit_x,hit_y=damage_direction(sim.player,sim.facing,sim.last_damage)
        if hit_x*hit_x+hit_y*hit_y>0 then
            self.impact_x,self.impact_y,self.impact_strength=hit_x,hit_y,1
        end
    end
    self.last_hp=sim.hp
    local rich,friendly=0,0
    self.hostile_fields_drawn,self.friendly_fields_drawn=0,0
    -- Резервируем узлы сначала для опасных полей, затем для дружеских.
    for pass=1,2 do
        for _,field in ipairs(sim.fields) do
            if (not not field.hostile)==(pass==1) then
                local x,y=self:project(field.pos)
                if visibly_inside(x,y,field.r*self.scale*1.2)
                    and (field.hostile or not self.dense_combat or friendly<12) then
                    local detailed=rich<8 and (field.pos.x-self.x)^2+(field.pos.y-self.y)^2<440^2
                    if detailed then rich=rich+1 end
                    local before=self.fields.count
                    Effects.draw_field(self,field,time,not detailed)
                    if self.fields.count>before then
                        if field.hostile then self.hostile_fields_drawn=self.hostile_fields_drawn+1
                        else friendly=friendly+1;self.friendly_fields_drawn=friendly end
                    end
                end
            end
        end
    end
    for _,p in ipairs(sim.world.currents or {}) do
        self:draw_effect(self.fields,"surge",p,125,vmath.vector4(.23,.94,.87,.32),time*30)
        for i=0,2 do
            local a=time*1.8+i*2.0944
            local dot={x=p.x+math.cos(a)*76,y=p.y+math.sin(a)*76}
            self:draw_effect(self.fields,"surge",dot,24,vmath.vector4(.46,1,.92,.72))
        end
    end
    local contest=sim.food_contest
    if contest and contest.status~="collected" and Routes.food_contest(sim) then
        local pulse=.5+.5*math.sin(time*2.1)
        local halo=(91+8*pulse)/.44
        self:draw_combat(self.fields,"corona",contest.pos,halo,halo,
            vmath.vector4(1,.66,.30,.10+.06*pulse),time*.035)
        local ring=(60+4*pulse)/.44
        self:draw_combat(self.fields,"ring",contest.pos,ring,ring,
            vmath.vector4(1,.83,.47,.23),-time*.08)
        if contest.status=="active" then
            self:draw_combat(self.fields,"membrane",contest.pos,47/.44,47/.44,
                vmath.vector4(.98,.51,.28,.15),0)
        elseif contest.status=="dormant" and Routes.food_contest(sim) then
            for index=0,5 do
                local p=offset(contest.pos,index*TAU/6,38+index%2*13)
                local icon={x=p.x,y=p.y+math.sin(time*2.4+index)*2}
                self:draw_atlas(self.objects,"collectibles",index%2==0 and "dna" or "bio",
                    icon,17,17,vmath.vector4(1,1,1,.86),0)
            end
        end
    end
    for _,pickup in ipairs(sim.pickups) do
        local p,shrink,opacity=pickup.pos,1,1
        if pickup.captured then p,shrink,opacity=feeding_pose(sim,pickup,pickup.progress)
        else p={x=p.x,y=p.y+math.sin(time*2+pickup.id)*2} end
        local value=pickup.type
        local diameter=(value=="core" and 25 or value=="heal" and 20 or value:find("extension") and 29 or 17)*shrink
        self:draw_atlas(pickup.captured and self.effects or self.objects,"collectibles",value,p,
            diameter,diameter,opacity==1 and WHITE or color_at(opacity,WHITE),0)
    end
    for _,fragment in ipairs(sim.remains) do
        local p,shrink,opacity=fragment.pos,1,1
        if fragment.captured then p,shrink,opacity=feeding_pose(sim,fragment,fragment.progress) end
        self:draw_fragment(fragment,p,shrink,opacity,
            fragment.captured and feeding_turn(fragment.progress) or 0,
            fragment.captured and Lifecycle.digestion(fragment.progress) or 0)
    end
    if breakup_time and sim.boss_breakup.pieces then
        local t=math.min(1,breakup_time/1.35)
        local drift=(1-(1-t)^3)*1.6
        for _,part in ipairs(sim.boss_breakup.pieces) do
            local p={x=part.pos.x+part.anchor.x*drift,y=part.pos.y+part.anchor.y*drift}
            self:draw_fragment(part,p,1,1-t*t,part.spin*t,Lifecycle.breakup(t))
        end
    end
    for _,cyst in ipairs(sim.cysts) do
        if not cyst.used then
            local p,shrink,opacity=cyst.pos,1,1
            if cyst.captured then p,shrink,opacity=feeding_pose(sim,cyst,cyst.progress or 0) end
            local radius=18*(1+math.sin(time*2.3)*.045)
            local glow=not cyst.captured and Lifecycle.glow(3,time,0,self.dense_combat) or 0
            if glow>0 and self.cyst_glow.count<self.cyst_glow.maximum then
                self:draw_atlas(self.cyst_glow,"water_details","water_haze",p,
                    radius*3.8,radius*3.8,vmath.vector4(.55,.95,.76,glow),0)
            end
            self:draw_atlas(cyst.captured and self.effects or self.objects,"collectibles","cyst_1",p,
                radius*3.1*shrink,radius*3.1*shrink,color_at(opacity,WHITE),math.sin(time*.48)*.20)
        end
    end
    for index,actor in ipairs(sim.enemies) do self:draw_body(sim,actor,false,index) end
    local hide_player=camera and camera.hide_player
    if sim.build:rank("division")>0 and not hide_player then
        for index,p in ipairs(sim:clone_positions()) do
            local clone=self.clones[index] or {kind="clone",id=-10000-index,r=17}
            self.clones[index]=clone
            clone.pos,clone.genome=p,GelShape.visual_genome(sim.player_genome,sim.run_loadout and sim.run_loadout.form)
            self:draw_body(sim,clone,false,index)
        end
    end
    for index,resident in ipairs(sim.residents) do
        if not resident.dead and not resident.active then
            self:draw_body(sim,resident,false,index)
        end
    end
    if hide_player then
        Anatomy.hide(self.anatomy)
    else
        local player = self.player or {}
        self.player = player
        player.pos, player.vel, player.facing = sim.player,sim.player_velocity,sim.facing
        player.kind = "prey"
        for _,fx in ipairs(sim.effects) do
            if fx.type=="mutation" and fx.life>fx.max-.12 then self.reaction=1 end
        end
        local pose=self:draw_body(sim,player,true)
        if camera and camera.hide_player_anatomy then
            Anatomy.hide(self.anatomy)
        else
            Anatomy.update(self.anatomy,sim,CX,CY,sim:body_radius()*self.scale,self.scale,pose,time)
        end
    end
    -- Сначала полноценные предупреждения, затем вражеские снаряды.
    -- Обычные кольца и заражения не могут исчерпать пул раньше телеграфов.
    for _,entry in ipairs(self.signal_actors) do
        local actor=entry.actor
        if actor.kind=="boss" then Effects.draw_boss(self,sim,actor,time)
        elseif actor.kind=="spitter" then Effects.draw_spitter(self,sim,actor,time)
        elseif actor.kind=="miniboss" then Effects.draw_miniboss(self,sim,actor,time) end
    end
    for _,shot in ipairs(sim.shots) do if shot.hostile then Effects.draw_shot(self,shot) end end
    if not hide_player then
        Effects.draw_player(self,sim,sim.elapsed)
        Effects.draw_damage_sources(self,sim,sim.elapsed)
    end
    if breakup_time then Effects.draw_breakup(self,sim.boss_breakup,breakup_time,time) end
    -- Вторичный слой маркеров и статусов ограничен отдельно от атак.
    self.secondary_effect=true
    local status_start=self.effects.count
    self.secondary_limit=status_start+(self.dense_combat and 20 or 32)
    for _,shot in ipairs(sim.shots) do if not shot.hostile then Effects.draw_shot(self,shot) end end
    for _,entry in ipairs(self.signal_actors) do
        local actor=entry.actor
        if actor.kind~="boss" then Effects.draw_enemy_marker(self,sim,actor,time) end
        if entry.infected then Effects.draw_infection(self,actor,time) end
        if (actor.enzyme_time or 0)>0 and (not self.dense_combat or not entry.infected) then Effects.draw_infection(self,actor,time,true) end
    end
    local status_nodes=self.effects.count-status_start
    self.secondary_effect=false
    self.secondary_limit=nil
    Effects.draw_batch(self,sim)
    if self.capture_counts then
        self.capture_counts.organisms=self.organisms.count
        self.capture_counts.effects=self.effects.count
        self.capture_counts.secondary=self.secondary_nodes
        self.capture_counts.status=status_nodes
        self.capture_counts.feedback=self.feedback_labels
        self.capture_counts.dense=self.dense_combat
        self.capture_counts.hostile_fields=self.hostile_fields_drawn
        self.capture_counts.friendly_fields=self.friendly_fields_drawn
        self.capture_counts.landmark_nodes=self.landmarks.count
        self.capture_counts.decals,self.capture_counts.cyst_glow=self.decals.count,self.cyst_glow.count
    end
    self.body_looks,self.next_body_looks=self.next_body_looks,self.body_looks
    self.ocean:draw(self.x,self.y,self.scale)
    if self.optics_active~=self.optics_needed then
        self.optics_active=self.optics_needed
        msg.post("@render:","gel_background_active",{active=self.optics_active})
    end
    for _,name in ipairs(POOL_NAMES) do finish(self[name]) end
end

function Scene:hide()
    if self.optics_active then
        self.optics_active=false
        msg.post("@render:","gel_background_active",{active=false})
    end
    Anatomy.hide(self.anatomy)
    self.ocean:hide()
    Decals.hide(self.decals)
    for _,name in ipairs(POOL_NAMES) do
        self[name].count=0
        finish(self[name])
    end
end

-- Exposed for deterministic visual regression tests; gameplay uses the same helper.
Scene.enemy_health_fraction=enemy_health_fraction
Scene.feeding_pose=feeding_pose
Scene.feeding_turn=feeding_turn
Scene.breathing_scale=breathing_scale
Scene.breathing_shape=breathing_shape
Scene.damage_shape=damage_shape
Scene.damage_direction=damage_direction
Scene.damage_impact=Effects.damage_impact
Scene.layout_width,Scene.layout_height=WIDTH,HEIGHT

return Scene
