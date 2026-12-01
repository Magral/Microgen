-- Динамический свет воды: единая модель для мембраны и желез.
-- Не влияет на симуляцию и не использует случайные числа.
local WaterMotion = require "visual_core.water_motion"
local BiomeVisual = require "main.run.biome_visual"
local M={}
local function clamp(v) return math.max(0,math.min(1,v)) end
local function smooth(v) v=clamp(v);return v*v*(3-2*v) end
function M.sample(world,x,y,time,angle,kind)
    local boundary=world.w*world.tile_size*.5+math.sin(y/650+world.boundary_phase)*350+math.sin(y/210)*100
    local toxic=smooth((x-boundary+200)/400)
    local vx,vy=WaterMotion.flow(x,y,time)
    -- Направление задаётся в GUI-координатах мира; затем переводится в локальную
    -- систему повёрнутого организма. Свет не приклеивается к его мембране.
    local lx,ly=-.56+vx*.009,.83-vy*.006
    local length=math.sqrt(lx*lx+ly*ly)
    lx,ly=lx/length,ly/length
    local c,s=math.cos(angle),math.sin(angle)
    local strength=.82+.18*math.sin(x*.003+y*.0017+time*.55+world.boundary_phase)
    local a,b=BiomeVisual.profile(world.conditions[1]),BiomeVisual.profile(world.conditions[2])
    strength=strength*(a.light+(b.light-a.light)*toxic)
    if kind=="boss" then strength=strength*1.12
    elseif kind=="miniboss" then strength=strength*1.06 end
    return c*lx-s*ly,s*lx+c*ly,strength,toxic
end
function M.test(world)
    local y=world.h*world.tile_size*.5
    local x=world.w*world.tile_size*.5
    local a,b,c,d=M.sample(world,x,y,0,0,"player")
    local rx,ry,rc,rd=M.sample(world,x,y,0,math.pi/2,"player")
    assert(math.abs(a*a+b*b-1)<.00001 and math.abs(rx+b)<.00001 and math.abs(ry-a)<.00001,
        "Ocean light must be normalized and rotate into body coordinates")
    assert(c==rc and d==rd,"Body rotation must not change world light intensity")
    local _,_,_,cold=M.sample(world,0,y,0,0,"player")
    local _,_,_,warm=M.sample(world,world.w*world.tile_size,y,0,0,"player")
    assert(cold==0 and warm==1,"Light must follow biome boundary")
    local _,_,boss=M.sample(world,x,y,0,0,"boss")
    assert(boss>c and boss<=1.12,"Boss light contrast must remain bounded")
end
return M
