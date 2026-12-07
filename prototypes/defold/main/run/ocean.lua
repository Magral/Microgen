local Random = require "main.run.rng"
local ScreenLayout = require "main.run.screen_layout"
local WaterMotion = require "visual_core.water_motion"
local Flora = require "main.run.ocean_flora"
local BiomeVisual = require "main.run.biome_visual"
local EcologyMotion = require "main.run.ecology_motion"
local Rays = require "main.run.ocean_rays"
local Events = require "main.run.ecology_events"
local Ocean = {}
Ocean.__index = Ocean

local CURRENT_DIVISOR = 6
local DEPTH = {.55,.88,1.18}
local WAKE_LIFE = 1.8
local MOTES = 100
local MAX_WAKES = 96
local DEEP_BODIES = 8
local TAU = 2*math.pi
local fluid_view = hash("fluid_view")
local fluid_stage = hash("fluid_stage")
local fluid_conditions = hash("fluid_conditions")

local function node(layer, texture, frame)
    local value = gui.new_box_node(vmath.vector3(),vmath.vector3())
    gui.set_layer(value,layer)
    if layer=="deepwater" then gui.set_material(value,"gel_background") end
    gui.set_texture(value,texture)
    gui.play_flipbook(value,frame)
    gui.set_enabled(value,false)
    return value
end

local function place(n,x,y,w,h)
    gui.set_position(n,vmath.vector3(x,y,0))
    gui.set_size(n,vmath.vector3(w,h,0))
end

local flow,wrap=WaterMotion.flow,WaterMotion.wrap

function Ocean.new(width,height,cx,cy)
    local background=node("water","liquid","liquid_flow")
    place(background,width*.5,height*.5,width,height)
    gui.set_material(background,"liquid")
    return setmetatable({width=width,height=height,cx=cx,cy=cy,background=background,
        particles={},depths={},wakes={},wake_nodes={},tracking={},points={},flora=Flora.new(),rays=Rays.new(),time=0,tick=0},Ocean)
end

function Ocean:reset(seed,x,y,scale,elapsed)
    self.seed,self.elapsed=seed,elapsed
    self.time,self.tick=0,0
    self.event=nil
    self.tracking,self.wakes={},{}
    local random=Random.new(seed+710917)
    for i=1,MOTES do
        local level=i<=60 and 1 or i<=90 and 2 or 3
        local depth=DEPTH[level]
        local item=self.particles[i]
        if not item then
            item = {node=node("deepwater","water_details","water_haze")}
            if level==3 then item.top=node("water_surface","water_details","water_haze") end
            self.particles[i]=item
        end
        item.level,item.depth=level,depth
        local sx,sy=self.width*.65/(scale*depth),self.height*.70/(scale*depth)
        item.x,item.y=x+random:randf_range(-sx,sx),y+random:randf_range(-sy,sy)
        item.r=random:randf_range(.9,2.5)
        item.phase=random:randf()*TAU
        item.vx,item.vy=flow(item.x,item.y,0)
        local size=item.r*(level==1 and 2.2 or level==2 and 5.2 or 12)
        gui.set_size(item.node,vmath.vector3(size*(1.0+.45*math.sin(item.phase)^2),size,0))
        gui.set_rotation(item.node,vmath.vector3(0,0,math.deg(item.phase)))
        local color=level==1 and vmath.vector4(.58,.78,.76,.22)
            or level==2 and vmath.vector4(.62,.85,.82,.27) or vmath.vector4(.56,.78,.76,.085)
        gui.set_color(item.node,color)
        if item.top then
            local top_size=item.r*11
            gui.set_size(item.top,vmath.vector3(top_size,top_size,0))
            gui.set_color(item.top,vmath.vector4(.48,.87,.85,.055))
        end
    end
    for i=1,DEEP_BODIES do
        local item=self.depths[i]
        if not item then
            item={node=node("deepwater","water_details","water_far_body")}
            gui.set_color(item.node,vmath.vector4(.015,.085,.11,.28))
            self.depths[i]=item
        end
        item.phase=random:randf()*TAU
        item.x=x+random:randf_range(-self.width,self.width)/(scale*.38)
        item.y=y+random:randf_range(-self.height,self.height)/(scale*.38)
        item.r=random:randf_range(60,150)
        item.ecology_tick=nil;item.ecology_zone=nil;item.density=1
        item.role="grazers";item.vx,item.vy=0,0;item.target_vx,item.target_vy=0,0
    end
end

function Ocean:track(key,p,radius)
    local previous=self.tracking[key]
    if not previous then self.tracking[key]={x=p.x,y=p.y,distance=0,tick=self.tick};return end
    previous.tick=self.tick
    local dx,dy=p.x-previous.x,p.y-previous.y
    previous.x,previous.y=p.x,p.y
    local squared=dx*dx+dy*dy
    if self.dt<=0 or squared>=10000 then return end
    local distance=math.sqrt(squared)
    previous.distance=previous.distance+distance
    if distance/self.dt<10 or previous.distance<=radius*.7 then return end
    previous.distance=0
    if #self.wakes>=MAX_WAKES then table.remove(self.wakes,1) end
    local vx,vy=flow(p.x,p.y,self.time)
    self.wakes[#self.wakes+1]={x=p.x,y=p.y,r=radius,age=0,angle=-math.deg(math.atan2(dy,dx)),vx=vx,vy=vy}
end

function Ocean:begin(sim,x,y,scale,visual_step,dense)
    local elapsed=sim.elapsed or 0
    if self.sim~=sim or self.seed~=sim.world.seed_value then
        self:reset(sim.world.seed_value,x,y,scale,elapsed)
        self.sim=sim
        if sim.ecology_capture then
            -- Только визуальная фикстура: четыре представителя на зону,
            -- штатные роли, цвета и движение рассчитываются ниже.
            for i,item in ipairs(self.depths) do
                local side=i<=4 and -1 or 1
                local slot=(i-1)%4
                item.x=x+side*self.width*(.13+.10*(slot%2))/(scale*.38)
                item.y=y+self.height*(slot<2 and -.17 or .17)/(scale*.38)
                item.r=112
            end
        end
    end
    local dt=math.min(.1,math.max(0,visual_step or elapsed-self.elapsed))
    self.elapsed,self.dt=elapsed,dt
    self.time,self.tick=self.time+dt,self.tick+1
    gui.set_enabled(self.background,true)
    -- Сохраняем масштаб жидкой среды и положение границы биомов
    -- при заполнении дополнительных полей широкого/высокого экрана.
    local window_width,window_height=window.get_size()
    if self.cover_window_width~=window_width or self.cover_window_height~=window_height then
        self.cover_window_width,self.cover_window_height=window_width,window_height
        self.cover_width,self.cover_height=ScreenLayout.cover_size(self.width,self.height,window_width,window_height)
        gui.set_size(self.background,vmath.vector3(self.cover_width,self.cover_height,0))
    end
    local cover_width,cover_height=self.cover_width or self.width,self.cover_height or self.height
    local extra_x,extra_y=(cover_width-self.width)*.5,(cover_height-self.height)*.5
    gui.set(self.background,fluid_view,vmath.vector4(
        x-(self.cx+extra_x)/scale,y-(self.height-self.cy+extra_y)/scale,
        cover_width/scale,cover_height/scale))
    gui.set(self.background,fluid_stage,vmath.vector4(self.time,sim.world.boundary_phase,sim.world.w*sim.world.tile_size*.5,(sim.world.seed_value%1021)/1021))
    if self.condition_world~=sim.world then
        local a,b=BiomeVisual.profile(sim.world.conditions[1]),BiomeVisual.profile(sim.world.conditions[2])
        gui.set(self.background,fluid_conditions,vmath.vector4(a.scatter,b.scatter,a.viscosity,b.viscosity))
        self.condition_world=sim.world
    end
    local zone=sim.world:biome(x,y)
    local event=not dense and sim.ecosystem and Events.at(sim.world,sim.ecosystem.tick,zone) or nil
    -- Только десять уже существующих верхних частиц, без новых узлов.
    -- Цвет меняется на границе события, в плотном бою сразу обычный.
    if event~=self.event then
        local tint=event and vmath.vector4(event.r,event.g,event.b,.12)
            or vmath.vector4(.48,.87,.85,.055)
        for i=MOTES-9,MOTES do gui.set_color(self.particles[i].top,tint) end
        self.event=event
    end
    Rays.update(self.rays,sim.world,x,y,self.width,self.height,self.time,self.tick,dense,event)
    return dt
end

local function show_point(states,n,x,y,w,h,margin)
    local visible=x>=-margin and x<=w+margin and y>=-margin and y<=h+margin
    local state=states[n]
    if not state then state={position=vmath.vector3(),visible=false};states[n]=state end
    if state.visible~=visible then
        gui.set_enabled(n,visible)
        state.visible=visible
    end
    if visible and (state.position.x~=x or state.position.y~=y) then
        state.position.x,state.position.y=x,y
        gui.set_position(n,state.position)
    end
    return visible
end

function Ocean:draw(x,y,scale)
    local dt,tick,time=self.dt,self.tick,self.time
    local w,h=self.width,self.height
    Flora.draw(self.flora,self.sim.world,x,y,scale,self.cx,self.cy,w,h,time)
    local ecosystem=self.sim.ecosystem
    -- Два линейных прохода по восьми слотам. Локальное распределение
    -- видов не зависит от того, какие глобальные индексы попали в биом.
    local count_a,count_b=0,0
    for _,item in ipairs(self.depths) do
        item.x=wrap(item.x,x,w*.80/(scale*.38))
        item.y=wrap(item.y,y,h*.85/(scale*.38))
        if ecosystem then
            item.next_zone=self.sim.world:biome(item.x,item.y)
            if item.next_zone==1 then count_a=count_a+1 else count_b=count_b+1 end
        end
    end
    local index_a,index_b=0,0
    for _,item in ipairs(self.depths) do
        if ecosystem then
            local zone=item.next_zone
            local index,count
            if zone==1 then index_a=index_a+1;index,count=index_a,count_a
            else index_b=index_b+1;index,count=index_b,count_b end
            if item.ecology_tick~=ecosystem.tick or item.ecology_zone~=zone
                or item.ecology_index~=index or item.ecology_count~=count then
                local z=ecosystem.zones[zone]
                local population=z.grazers+z.scavengers+z.predators
                item.role=EcologyMotion.role(z,index,count)
                -- Сдержанные, но различимые силуэты глубины: не похожи
                -- на интерактивных противников переднего плана.
                local alpha=math.min(.44,.20+population/410)
                gui.set_color(item.node,item.role=="predators" and vmath.vector4(.78,.28,.40,alpha)
                    or item.role=="scavengers" and vmath.vector4(.70,.65,.25,alpha)
                    or vmath.vector4(.28,.65,.76,item.role=="empty" and 0 or alpha))
                item.density=.75+math.min(.35,population/250)
                item.ecology_tick,item.ecology_zone=ecosystem.tick,zone
                item.ecology_index,item.ecology_count=index,count
            end
        end
    end
    -- Максимум 8×7 сравнений на 6 кадров, без новых узлов, частиц и текстур.
    if ecosystem and tick%CURRENT_DIVISOR==0 then
        for _,item in ipairs(self.depths) do
            local zone=item.ecology_zone
            item.target_vx,item.target_vy=EcologyMotion.velocity(item,self.depths,ecosystem.zones[zone],
                time,self.sim.world.conditions[zone])
        end
    end
    for _,item in ipairs(self.depths) do
        local blend=1-math.exp(-dt*3)
        item.vx=item.vx+(item.target_vx-item.vx)*blend
        item.vy=item.vy+(item.target_vy-item.vy)*blend
        item.x=item.x+item.vx*dt
        item.y=item.y+item.vy*dt
        local tx,ty=self.cx+(item.x-x)*scale*.38,self.cy-(item.y-y)*scale*.38
        local radius=item.r*(item.density or 1)*(.90+math.sin(time*.12+item.phase)*.06)
        if show_point(self.points,item.node,tx,ty,w,h,radius*1.6) then
            local role=item.role
            local stretch=role=="predators" and 1.55 or role=="scavengers" and .72 or 1
            local angle=item.phase+math.sin(time*.07+item.phase)*.05
            if item.vx*item.vx+item.vy*item.vy>4 then angle=-math.atan2(item.vy,item.vx) end
            gui.set_rotation(item.node,vmath.vector3(0,0,math.deg(angle)))
            gui.set_size(item.node,vmath.vector3(radius*2*stretch,radius*1.4/stretch,0))
        end
    end
    for i,item in ipairs(self.particles) do
        if (tick+i)%CURRENT_DIVISOR==0 then item.vx,item.vy=flow(item.x,item.y,time) end
        local depth=item.depth
        item.x=wrap(item.x+item.vx*dt*depth,x,w*.65/(scale*depth))
        item.y=wrap(item.y+item.vy*dt*depth,y,h*.70/(scale*depth))
        local tx,ty=self.cx+(item.x-x)*scale*depth,self.cy-(item.y-y)*scale*depth
        show_point(self.points,item.node,tx,ty,w,h,item.r*8)
        if item.top then show_point(self.points,item.top,tx,ty,w,h,item.r*8) end
    end
    for i=#self.wakes,1,-1 do
        local wake=self.wakes[i]
        wake.age=wake.age+dt
        if wake.age>=WAKE_LIFE then table.remove(self.wakes,i)
        else
            if (tick+i)%4==0 then wake.vx,wake.vy=flow(wake.x,wake.y,time) end
            wake.x,wake.y=wake.x+wake.vx*dt*.35,wake.y+wake.vy*dt*.35
        end
    end
    for i,wake in ipairs(self.wakes) do
        local n=self.wake_nodes[i]
        if not n then n=node("deepwater","water_details","water_wake");self.wake_nodes[i]=n end
        local age=wake.age/WAKE_LIFE
        local radius=wake.r*scale*(.65+age*.50)
        if show_point(self.points,n,self.cx+(wake.x-x)*scale,self.cy-(wake.y-y)*scale,w,h,radius*3) then
            gui.set_size(n,vmath.vector3(radius*(.9+age*1.35),radius*(2.7+age*3.1),0))
            gui.set_rotation(n,vmath.vector3(0,0,wake.angle))
            gui.set_color(n,vmath.vector4(.45,.8,.76,.22*(1-age)^2))
        end
    end
    for i=#self.wakes+1,#self.wake_nodes do
        local n=self.wake_nodes[i]
        local state=self.points[n]
        if state and state.visible then gui.set_enabled(n,false);state.visible=false end
    end
    if tick%30==0 then
        for id,item in pairs(self.tracking) do
            if tick-item.tick>30 then self.tracking[id]=nil end
        end
    end
end

function Ocean:hide()
    Flora.hide(self.flora)
    Rays.hide(self.rays)
    gui.set_enabled(self.background,false)
    self.points={}
    for _,item in ipairs(self.particles) do
        gui.set_enabled(item.node,false)
        if item.top then gui.set_enabled(item.top,false) end
    end
    for _,item in ipairs(self.depths) do gui.set_enabled(item.node,false) end
    for _,n in ipairs(self.wake_nodes) do gui.set_enabled(n,false) end
end

return Ocean
