-- Единые правила доступности целей и координат обеих карт.
-- Только представление: не меняет разведку, ресурсы и сохранения.
local M={}
function M.index(world,x,y)
    if x<0 or y<0 or x>=world.w or y>=world.h then return nil end
    return y*world.w+x+1
end
function M.point_index(world,p)
    if not p then return nil end
    return M.index(world,math.floor(p.x/world.tile_size),math.floor(p.y/world.tile_size))
end
function M.discovered(sim,world,p)
    local i=M.point_index(world,p)
    return i~=nil and sim~=nil and sim.explored~=nil and sim.explored[i]==true
end
function M.cyst_available(cyst)
    return not cyst.used and not cyst.consumed and not cyst.captured
end
function M.boss_active(sim)
    return sim and sim.boss_spawned and not sim.stage_transition and (sim.boss_marker or sim.world.boss_pos) or nil
end
function M.exploration(world,sim,reveal)
    local bits,count={},0
    for i=1,world.w*world.h do
        local seen=reveal or (sim and sim.explored and sim.explored[i])
        bits[i]=seen and "1" or "0"
        if seen then count=count+1 end
    end
    return table.concat(bits),count
end
function M.test()
    local world={w=3,h=2,tile_size=10,boss_pos={x=15,y=15}}
    local sim={world=world,explored={[1]=true,[4]=true},boss_spawned=true}
    assert(M.point_index(world,{x=30,y=0})==nil and M.point_index(world,{x=-1,y=10})==nil)
    assert(M.discovered(sim,world,{x=0,y=10}) and not M.discovered(sim,world,{x=30,y=0}))
    local key,n=M.exploration(world,sim,false)
    sim.explored={[2]=true,[4]=true}
    local other,n2=M.exploration(world,sim,false)
    assert(key~=other and n==2 and n2==2)
    assert(M.cyst_available({}) and not M.cyst_available({captured=true}) and not M.cyst_available({used=true}))
    assert(M.boss_active(sim)==world.boss_pos)
    sim.stage_transition=true
    assert(not M.boss_active(sim))
end
return M
