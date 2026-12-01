-- Представительная анимация популяций; не является боевой симуляцией.
local Water=require "visual_core.water_motion"
local M={}
local min,max,sqrt=math.min,math.max,math.sqrt
local function unit(x,y)
    local l=sqrt(x*x+y*y)
    if l<.001 then return 0,0 end
    return x/l,y/l
end
function M.role(z,index)
    local total=z.grazers+z.scavengers+z.predators
    if total==0 then return "empty" end
    -- Стабильный порядок слотов; хотя бы один представитель живого вида.
    local pred=z.predators>0 and min(3,math.ceil(8*z.predators/total)) or 0
    local scav=z.scavengers>0 and min(8-pred,math.ceil(8*z.scavengers/total)) or 0
    if z.grazers>0 then scav=min(scav,7-pred) end
    local role=(index-1)%8
    if role<pred then return "predators" end
    if role<pred+scav then return "scavengers" end
    if z.grazers>0 then return "grazers" end
    return z.scavengers>0 and "scavengers" or "predators"
end
function M.velocity(item,others,z,time,viscosity)
    local vx,vy=Water.flow(item.x,item.y,time)
    vx,vy=vx*.35,vy*.35
    local role=item.role
    local flow=z.flows and (z.flows[role] or 0) or z.flow
    local migration=(item.ecology_zone==1 and flow or -flow)*8
    vx=vx+migration
    local best,distance=nil,600*600
    for _,other in ipairs(others) do
        if other~=item and other.ecology_zone==item.ecology_zone then
            local match=(role=="predators" and z.caught>0 and other.role==z.target)
                or (role==z.target and z.caught>0 and other.role=="predators")
                or (z.shortage>0 and role~="predators" and role~="empty"
                    and other.role~="predators" and other.role~="empty")
            if match then
                local dx,dy=other.x-item.x,other.y-item.y
                local d=dx*dx+dy*dy
                if d<distance and d>1 then best,distance=other,d end
            end
        end
    end
    if best then
        local dx,dy=unit(best.x-item.x,best.y-item.y)
        -- Хищник преследует, добыча уклоняется; конкуренты расходятся.
        local force=role=="predators" and 42 or best.role=="predators" and -36 or -18
        vx,vy=vx+dx*force,vy+dy*force
    end
    local speed=sqrt(vx*vx+vy*vy)
    local limit=viscosity==1 and 36 or 60
    if speed>limit then vx,vy=vx*limit/speed,vy*limit/speed end
    return vx,vy
end
function M.test()
    local z={grazers=20,scavengers=10,predators=8,flow=0,caught=2,shortage=0,target="grazers"}
    local a={x=100,y=100,role="predators",ecology_zone=1}
    local b={x=200,y=100,role="grazers",ecology_zone=1}
    local alone=M.velocity(a,{a},z,0,0)
    local chase=M.velocity(a,{a,b},z,0,0)
    local drift=M.velocity(b,{b},z,0,0)
    local flee=M.velocity(b,{a,b},z,0,0)
    assert(chase>alone and flee>drift,"Predator chase and prey escape")
    z.caught=0;z.shortage=4
    a.role="scavengers"
    assert(M.velocity(a,{a,b},z,0,0)<M.velocity(a,{a},z,0,0),"Competition separation")
    z.shortage=0;z.flow=3
    assert(M.velocity(a,{a},z,0,0)>M.velocity(a,{a},{flow=0,caught=0,shortage=0},0,0),"Migration drift")
    -- Встречные потоки видов не исчезают при нулевом общем потоке.
    z.flow=0;z.flows={grazers=-1,scavengers=1,predators=0}
    local still={flow=0,caught=0,shortage=0}
    assert(M.velocity(a,{a},z,0,0)>M.velocity(a,{a},still,0,0),"Scavenger migration")
    assert(M.velocity(b,{b},z,0,0)<M.velocity(b,{b},still,0,0),"Opposite grazer migration")
    local x,y=M.velocity(a,{a,b},z,0,1)
    assert(x*x+y*y<=36*36+.001,"Viscous speed cap")
    assert(M.role({grazers=0,scavengers=0,predators=0},1)=="empty")
    assert(M.role({grazers=0,scavengers=0,predators=4},8)=="predators")
end
return M
