-- Визуальный подход и однократный автоматический вход. Не меняет
-- радиус безопасной зоны, покупки, движение или состояние сохранений.
local M={}
local ENTER,RELEASE,DURATION=150,230,.65
function M.step(state,sim,dt,allowed)
    if not state or state.sim~=sim or state.world~=sim.world then
        state={sim=sim,world=sim.world,index=0,progress=0,inside=0,blocked=0}
    end
    local nearest,dist=0,RELEASE^2
    for i,site in ipairs(sim.world.colonies) do
        local dx,dy=site.pos.x-sim.player.x,site.pos.y-sim.player.y
        local d=dx*dx+dy*dy
        if d<dist then nearest,dist=i,d end
    end
    if state.blocked~=0 then
        local site=sim.world.colonies[state.blocked]
        local dx,dy=site and site.pos.x-sim.player.x or RELEASE,site and site.pos.y-sim.player.y or RELEASE
        if dx*dx+dy*dy>=RELEASE^2 then state.blocked=0 end
    end
    if nearest~=state.index then state.index,state.inside,state.progress=nearest,0,0 end
    if not allowed or nearest==0 then
        state.inside,state.progress=0,0
        return state
    end
    if nearest==state.blocked then
        state.inside=0
        -- После выхода клетки не телепортируются на старое место.
        state.progress=math.max(0,state.progress-math.min(.1,math.max(0,dt))*2.5)
        return state
    end
    if sim:nearby_colony()==nearest then
        state.inside=math.min(DURATION,state.inside+math.min(.1,math.max(0,dt)))
        state.progress=math.min(.35+.65*state.inside/DURATION,state.progress+math.min(.1,math.max(0,dt))*3.5)
        if state.inside>=DURATION then
            state.progress,state.blocked=1,nearest
            return state,nearest
        end
    else
        state.inside=0
        local target=.35*math.max(0,math.min(1,(RELEASE-math.sqrt(dist))/(RELEASE-ENTER)))
        local delta=math.min(.1,math.max(0,dt))*2.5
        state.progress=state.progress+math.max(-delta,math.min(delta,target-state.progress))
    end
    return state
end

function M.test()
    local sim={world={colonies={{pos={x=0,y=0}},{pos={x=1000,y=0}}}},player={x=200,y=0}}
    function sim:nearby_colony()
        for i,site in ipairs(self.world.colonies) do
            if (self.player.x-site.pos.x)^2+(self.player.y-site.pos.y)^2<150^2 then return i end
        end
        return 0
    end
    local s,entered=M.step(nil,sim,.1,true)
    assert(not entered and s.progress>0 and s.progress<.35)
    sim.player.x=100
    for _=1,6 do s,entered=M.step(s,sim,.1,true);assert(not entered) end
    s,entered=M.step(s,sim,.1,true)
    assert(entered==1 and s.progress==1 and s.blocked==1)
    s,entered=M.step(s,sim,.1,true)
    assert(not entered and s.progress>0 and s.progress<1,"Exit should animate back")
    for _=1,10 do s,entered=M.step(s,sim,.1,true);assert(not entered) end
    assert(s.progress==0)
    sim.player.x=250;s=M.step(s,sim,.1,true);assert(s.blocked==0)
    sim.player.x=100
    for _=1,3 do s,entered=M.step(s,sim,.1,true);assert(not entered) end
    s=M.step(s,sim,.1,false);assert(s.inside==0 and s.progress==0)
    sim.player.x=900
    for _=1,7 do s,entered=M.step(s,sim,.1,true) end
    assert(entered==2)
    sim.world={colonies=sim.world.colonies}
    s,entered=M.step(s,sim,.1,true);assert(not entered and s.blocked==0)
    print("MICROGEN MG30 COLONY ENTRY READY approach=1 auto=1 rearm=1 priority=1")
end
return M
