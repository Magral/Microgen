-- MG-13: фоновая экосистема двух биомов. Не создаёт боевых объектов,
-- не потребляет ДНК/ресурсы игрока и не использует RNG забега.
local M={}
local Events=require "main.run.ecology_events"
local floor,min,max=math.floor,math.min,math.max
local PERIOD=2
M.period=PERIOD
local CAP=96
local RESOURCE_CAP=120
local species={"grazers","scavengers","predators"}
local function integer(v,lo,hi,default)
    if type(v)~="number" or v~=v or v==math.huge or v==-math.huge then return default end
    return max(lo,min(hi,floor(v)))
end
local function zone(world,i)
    local seed=(world.seed_value+i*193)%997
    return {food=70+seed%31,grazers=24+seed%17,scavengers=16+seed%11,
        predators=5+seed%5,flow=0,caught=0,shortage=0,target="grazers",
        detritus=12+seed%13,flows={grazers=0,scavengers=0,predators=0}}
end
function M.new(world)
    return {tick=0,clock=0,zones={zone(world,1),zone(world,2)},
        hunted=0,competition=0,migrated=0}
end
function M.restore(world,saved)
    local state=M.new(world)
    if type(saved)~="table" or type(saved.zones)~="table" then return state end
    state.tick=integer(saved.tick,0,2147483647,0)
    state.clock=type(saved.clock)=="number" and saved.clock==saved.clock and saved.clock>=0
        and saved.clock<PERIOD and saved.clock or 0
    for _,key in ipairs({"hunted","competition","migrated"}) do
        state[key]=integer(saved[key],0,2147483647,0)
    end
    for i=1,2 do
        local src=saved.zones[i]
        if type(src)=="table" then
            local z=state.zones[i]
            z.food=integer(src.food,0,RESOURCE_CAP,z.food)
            for _,key in ipairs(species) do z[key]=integer(src[key],0,CAP,z[key]) end
            z.flow=integer(src.flow,-3,3,0)
            z.detritus=integer(src.detritus,0,RESOURCE_CAP,z.detritus)
            if type(src.flows)=="table" then
                for _,key in ipairs(species) do z.flows[key]=integer(src.flows[key],-1,1,0) end
                z.flow=z.flows.grazers+z.flows.scavengers+z.flows.predators
            else
                -- Старый общий поток не содержит информации о видах.
                z.flow=0
            end
            z.caught=integer(src.caught,0,24,0)
            z.shortage=integer(src.shortage,0,23,0)
            z.target=src.target=="scavengers" and "scavengers" or "grazers"
        end
    end
    return state
end
local function cycle(state,world)
    state.tick=state.tick+1
    for i,z in ipairs(state.zones) do
        local condition=world.conditions[i] or 0
        local event=Events.at(world,state.tick,i)
        local recharge=(condition==0 and 11 or condition==1 and 6 or 9)+(event and event.recharge or 0)
        z.food=min(RESOURCE_CAP,z.food+recharge)
        if event and event.detritus>0 then z.detritus=min(RESOURCE_CAP,z.detritus+event.detritus) end
        local demand_g=floor(z.grazers/7)
        local demand_s=floor(z.scavengers/9)
        -- Сапрофаги перерабатывают остатки охоты, при нехватке
        -- конкурируют с потребителями взвеси за общий ресурс.
        local recycled=min(z.detritus,demand_s)
        z.detritus=z.detritus-recycled
        demand_s=demand_s-recycled
        -- Обе популяции используют общий ресурс. Очерёдность меняется,
        -- чтобы ни один вид не получал постоянное преимущество.
        local g,s
        if state.tick%2==0 then
            g=min(z.food,demand_g);s=min(z.food-g,demand_s)
        else
            s=min(z.food,demand_s);g=min(z.food-s,demand_g)
        end
        z.food=z.food-g-s
        local shortage=demand_g+demand_s-g-s
        z.shortage=shortage
        state.competition=state.competition+shortage
        z.grazers=max(0,z.grazers-(demand_g-g))
        z.scavengers=max(0,z.scavengers-(demand_s-s))
        z.detritus=min(RESOURCE_CAP,z.detritus+shortage)
        if g==demand_g and z.food>=15 then z.grazers=min(CAP,z.grazers+1) end
        if s==demand_s and z.food>=12 and state.tick%2==0 then z.scavengers=min(CAP,z.scavengers+1) end
        -- Хищники охотятся на более многочисленный вид; поедание
        -- ограничено количеством добычи и численностью хищников.
        local target=z.grazers>=z.scavengers and "grazers" or "scavengers"
        local extra=event and z.predators>=4 and event.catch or 0
        local caught=min(z[target],24,floor(z.predators/4)+extra)
        z.target,z.caught=target,caught
        z[target]=z[target]-caught
        state.hunted=state.hunted+caught
        z.detritus=min(RESOURCE_CAP,z.detritus+caught*2)
        -- Разложение ограничивает накопление даже при отсутствии сапрофагов.
        z.detritus=max(0,z.detritus-floor(z.detritus/20))
        if caught>0 and state.tick%3==0 then z.predators=min(CAP,z.predators+1)
        elseif caught==0 and state.tick%2==0 then z.predators=max(0,z.predators-1) end
        -- Фоновое заселение из глубины не даёт навсегда обнулить вид.
        if state.tick%10==0 then
            for _,key in ipairs(species) do z[key]=max(1,z[key]) end
        end
        z.flow=0
        for _,key in ipairs(species) do z.flows[key]=0 end
    end
    local a,b=state.zones[1],state.zones[2]
    -- Один мигрант на вид и шаг: перенос сохраняет суммарную численность.
    for _,key in ipairs(species) do
        local delta=a[key]-b[key]
        local score=delta
        if key=="grazers" then score=score+(b.food-a.food)/4
        elseif key=="scavengers" then score=score+(b.food-a.food)/8+(b.detritus-a.detritus)/3
        else score=score+((b.grazers+b.scavengers)-(a.grazers+a.scavengers))/4 end
        local from,to,sign=a,b,1
        if score<0 then from,to,sign=b,a,-1 end
        if math.abs(score)>=5 and from[key]>1 and to[key]<CAP then
            from[key]=from[key]-1;to[key]=to[key]+1
            a.flows[key]=sign;b.flows[key]=-sign
            a.flow=a.flow+sign;b.flow=b.flow-sign
            state.migrated=state.migrated+1
        end
    end
end
function M.update(state,world,dt)
    state.clock=state.clock+dt
    -- Simulation:step ограничен 0,5 с; на кадр не более одного шага.
    if state.clock>=PERIOD then
        state.clock=state.clock-PERIOD
        cycle(state,world)
        return true
    end
    return false
end
function M.test_events()
    Events.test()
    for condition=0,2 do
        local world={seed_value=147,conditions={condition,condition}}
        local state=M.new(world)
        state.tick=Events.first(world,1)-1
        for _,z in ipairs(state.zones) do
            z.food,z.detritus,z.grazers,z.scavengers,z.predators=0,0,0,0,0
            if condition==2 then z.grazers,z.predators=20,8 end
        end
        local restored=M.restore(world,state)
        M.update(state,world,2);M.update(restored,world,2)
        local a,b=state.zones[1],state.zones[2]
        if condition==0 then assert(a.food==15 and b.food==11,"Bloom replenishes suspended food")
        elseif condition==1 then assert(a.detritus==6 and b.detritus==0,"Decay feeds scavengers")
        else assert(a.caught==3 and b.caught==2,"Hunting intensifies the background food chain") end
        assert(state.tick==restored.tick and state.hunted==restored.hunted
            and a.food==restored.zones[1].food and a.detritus==restored.zones[1].detritus
            and a.caught==restored.zones[1].caught,"Event restore must reproduce the next cycle")
    end
    -- Сохраняем прежний допустимый диапазон caught при максимуме
    -- фоновых хищников: старое восстановление ограничивает его 24.
    local world={seed_value=147,conditions={2,2}}
    local state=M.new(world)
    state.tick=Events.first(world,1)-1
    state.zones[1].grazers,state.zones[1].predators=CAP,CAP
    M.update(state,world,2)
    assert(state.zones[1].caught==24 and M.restore(world,state).zones[1].caught==24,
        "Hunting event must preserve legacy catch cap")
end
function M.test(world)
    local a,b=M.new(world),M.new(world)
    -- Сравнение двух независимых прогонов и восстановления в середине.
    for i=1,1200 do
        M.update(a,world,.5);M.update(b,world,.5)
        if i==600 then b=M.restore(world,b) end
        assert(a.tick==b.tick and a.clock==b.clock and a.hunted==b.hunted
            and a.migrated==b.migrated and a.competition==b.competition,"Ecology determinism")
        for z=1,2 do
            local x,y=a.zones[z],b.zones[z]
            assert(x.food==y.food and x.food>=0 and x.food<=RESOURCE_CAP and x.flow==y.flow and x.caught==y.caught
                and x.shortage==y.shortage and x.target==y.target and x.detritus==y.detritus
                and x.detritus>=0 and x.detritus<=RESOURCE_CAP,"Resource bounds")
            for _,key in ipairs(species) do
                assert(x[key]==y[key] and x[key]>=0 and x[key]<=CAP,"Population bounds")
                assert(x.flows[key]==y.flows[key] and math.abs(x.flows[key])<=1,"Species flow bounds")
            end
        end
        assert(a.zones[1].flow+a.zones[2].flow==0,"Migration conservation")
        for _,key in ipairs(species) do
            assert(a.zones[1].flows[key]+a.zones[2].flows[key]==0,"Species migration conservation")
        end
    end
    assert(a.tick==300 and a.hunted>0 and a.migrated>0,"Ecology must actually evolve")
    local stressed=M.new(world)
    stressed.zones[1].food=0;stressed.zones[1].detritus=0
    stressed.zones[1].grazers=CAP;stressed.zones[1].scavengers=CAP
    M.update(stressed,world,2)
    assert(stressed.competition>0,"Competition must consume shared food")
    local chain=M.new(world)
    for _,z in ipairs(chain.zones) do
        z.food=0;z.detritus=40;z.grazers=20;z.scavengers=27;z.predators=0
    end
    M.update(chain,world,2)
    assert(chain.zones[1].detritus<40 and chain.zones[1].scavengers>=27,"Scavengers consume detritus")
    local old=M.new(world)
    old.zones[1].detritus=nil;old.zones[1].flows=nil
    assert(M.restore(world,old).zones[1].detritus>=0,"Legacy ecosystem recovery")
    return a
end
return M
