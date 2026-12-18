local Minimap = {}
Minimap.__index = Minimap
local Routes=require "main.run.routes"
local TRACK=string.char(106,234,216,255)
local PIN=string.char(255,215,95,255)
local State=require "main.run.map_state"
local DynamicTexture=require "visual_core.dynamic_texture"
local TEXTURE="discovered_map"
local UNKNOWN=string.char(10,32,39,255)
local WALL=string.char(25,57,66,255)
-- Те же три условия среды, что на большой карте.
local CONDITIONS={[0]=string.char(66,129,127,255),[1]=string.char(119,136,78,255),[2]=string.char(135,91,178,255)}
local COLONY=string.char(114,237,203,255)
local NEST=string.char(225,166,98,255)
local THREAT=string.char(243,103,135,255)
local PLAYER=string.char(224,255,240,255)
local INTERVAL=.25

local function raster(sim,pixels)
    local world=sim.world
    for i=1,world.w*world.h do
        local tile=UNKNOWN
        if sim.explored[i] then
            if world.cells[i]==1 then tile=WALL
            else
                local x=((i-1)%world.w+.5)*world.tile_size
                local y=(math.floor((i-1)/world.w)+.5)*world.tile_size
                tile=CONDITIONS[world.conditions[world:biome(x,y)]] or CONDITIONS[0]
            end
        end
        pixels[i]=tile
    end
    local goal,pinned
    if sim.stage_miniboss_target then
        goal,pinned=Routes.target(sim)
        for _,p in ipairs(Routes.path(sim,goal) or {}) do pixels[p.index]=TRACK end
    end
    for _,colony in ipairs(world.colonies or {}) do
        local at=State.point_index(world,colony.pos)
        if at and colony.visited then pixels[at]=COLONY end
    end
    for _,nest in ipairs(world.nests or {}) do
        local at=State.point_index(world,nest.pos)
        if at and sim.explored[at] and not nest.used then pixels[at]=NEST end
    end
    local active=State.point_index(world,State.boss_active(sim))
    if active then pixels[active]=THREAT end
    local at=goal and State.point_index(world,goal.pos)
    if at then pixels[at]=pinned and PIN or TRACK end
    local player=State.point_index(world,sim.player)
    if player then pixels[player]=PLAYER end
    return table.concat(pixels)
end

function Minimap.new(world)
    local visible={}
    for i=1,world.w*world.h do visible[i]=UNKNOWN end
    local texture=DynamicTexture.new(TEXTURE,world.w,world.h,{flip_vertically=false})
    local data=table.concat(visible)
    DynamicTexture.upload(texture,data,0)
    return setmetatable({visible=visible,texture=texture,data=data,revision=0},Minimap)
end
function Minimap:attach(node)
    if DynamicTexture.is_ready(self.texture) then gui.set_texture(node,TEXTURE) end
end

function Minimap:update(sim)
    local world=sim.world
    local now=sim.elapsed or 0
    local player=State.point_index(world,sim.player)
    local active=State.point_index(world,State.boss_active(sim))
    -- Смена мира и перемещение маркеров немедленны. Изменения ресурсов
    -- при стоящем игроке проверяются не чаще 4 Гц; одинаковые байты не загружаются.
    if self.pin==sim.route_pin and self.world==world and self.sim==sim and self.player==player and self.active==active
        and self.next_refresh and now<self.next_refresh and now>=(self.last_refresh or 0) then return end
    self.pin=sim.route_pin
    self.world,self.sim,self.player,self.active=world,sim,player,active
    self.last_refresh,self.next_refresh=now,now+INTERVAL
    local data=raster(sim,self.visible)
    if self.data==data and DynamicTexture.is_ready(self.texture) then return end
    local revision=self.revision+1
    if DynamicTexture.upload(self.texture,data,revision) then
        self.revision,self.data=revision,data
    end
end

function Minimap.test()
    local world={w=3,h=2,tile_size=10,conditions={0,2},cells={0,0,0,0,0,0},
        nests={{pos={x=15,y=5}}},colonies={},boss_pos={x=25,y=15}}
    function world:biome(x) return x<10 and 1 or 2 end
    local sim={world=world,player={x=5,y=5},explored={[1]=true,[2]=true,[3]=true,[6]=true},boss_spawned=true}
    local pixels={}
    local first=raster(sim,pixels)
    assert(pixels[1]==PLAYER and pixels[2]==NEST and pixels[3]==CONDITIONS[2] and pixels[4]==UNKNOWN and pixels[6]==THREAT)
    world.nests[1].used=true
    sim.stage_transition=true
    local second=raster(sim,pixels)
    assert(first~=second and pixels[2]==CONDITIONS[2] and pixels[6]==CONDITIONS[2],"Stationary map must reflect depleted nest and defeated boss")
    assert(second==raster(sim,pixels))
end
return Minimap
