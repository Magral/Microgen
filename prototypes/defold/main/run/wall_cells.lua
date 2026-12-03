-- Визуальная клеточная ткань: общие биссектрисы соседних клеток.
-- Геометрия не используется в физике и не расходует RNG забега.
local M={}
local directions={{1,0},{0,1},{-1,0},{0,-1},{1,1},{-1,1},{-1,-1},{1,-1}}
local opposite={3,4,1,2,7,8,5,6}
-- Нелинейное перемешивание и чередование центров создают живую ткань.
local function jitter(col,row,seed,grain,salt)
    local h=math.floor(grain(col,row,seed,salt)*65521)
    return ((h*h+8191*h+131)%65521)/65520-.5
end
local function center(col,row,seed,grain,spacing)
    return (((row+seed)%2-.5)*.24+jitter(col,row,seed,grain,17)*.09)*spacing,
           (((col+seed)%2-.5)*.24+jitter(col,row,seed,grain,23)*.09)*spacing
end
function M.geometry(world,col,row,grain)
    local spacing=world.tile_size/104
    local x,y=center(col,row,world.seed_value,grain,spacing)
    local planes={}
    for i,d in ipairs(directions) do
        local nx,ny=col+d[1],row+d[2]
        local cx,cy=center(nx,ny,world.seed_value,grain,spacing)
        local dx,dy=d[1]*spacing+cx-x,-d[2]*spacing+cy-y
        local length=math.sqrt(dx*dx+dy*dy)
        local exposed=nx<0 or ny<0 or nx>=world.w or ny>=world.h
            or world.cells[ny*world.w+nx+1]~=1
        planes[i]={dx/length,dy/length,length*.5,exposed and 1 or 0}
    end
    return {center={x,y,col,-row},planes=planes,spacing=spacing}
end
function M.test(world,grain)
    local count=0
    for row=1,world.h-2 do
        for col=1,world.w-2 do
            if world.cells[row*world.w+col+1]==1 then
                local g=M.geometry(world,col,row,grain)
                local x,y=g.center[1],g.center[2]
                for i,d in ipairs(directions) do
                    local p=g.planes[i]
                    local b=M.geometry(world,col+d[1],row+d[2],grain)
                    local v=b.planes[opposite[i]]
                    assert(math.abs(p[1]+v[1])<1e-8 and math.abs(p[2]+v[2])<1e-8
                        and math.abs(p[3]-v[3])<1e-8,"Shared wall membrane must have reciprocal planes")
                    local midx=x+p[1]*p[3]-d[1]*g.spacing-b.center[1]
                    local midy=y+p[2]*p[3]+d[2]*g.spacing-b.center[2]
                    assert(math.abs(v[3]-v[1]*midx-v[2]*midy)<1e-8,"Shared edge must coincide in world coordinates")
                    assert(p[3]>.40 and p[3]<1.10,"Wall cell geometry outside safe range")
                end
                local used={}
                for k=0,71 do
                    local a=k*math.pi/36
                    local u,v=math.cos(a),math.sin(a)
                    local r,edge=10,0
                    for i,p in ipairs(g.planes) do
                        local projection=p[1]*u+p[2]*v
                        if projection>0 and p[3]/projection<r then r,edge=p[3]/projection,i end
                    end
                    used[edge]=true
                    assert(r>.40 and math.abs(x+u*r)<.87 and math.abs(y+v*r)<.87,
                        "Wall cell must fit visual quad with room for membrane")
                end
                local edges=0
                for _ in pairs(used) do edges=edges+1 end
                assert(edges>=4,"Cell must remain a connected polygon")
                count=count+1
            end
        end
    end
    assert(count>0,"Wall fixture has no interior solid cells")
    print("MICROGEN CELL WALL READY cells="..count)
end
return M
