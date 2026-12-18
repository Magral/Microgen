-- MG-25: короткие циклы фоновой экосистемы. Состояние вычисляется
-- из уже сохраняемого tick, seed и условий мира; отдельной записи нет.
local M={}
local PERIOD,DURATION=24,4
local profiles={
    [0]={id="bloom",label="Цветение взвеси",recharge=4,detritus=0,catch=0,light=.02,r=.50,g=.94,b=.76},
    [1]={id="decay",label="Распад органики",recharge=0,detritus=6,catch=0,light=-.04,r=.92,g=.74,b=.43},
    [2]={id="hunt",label="Период охоты",recharge=0,detritus=0,catch=1,light=.03,r=.76,g=.63,b=.96},
}
function M.first(world,zone)
    return 12+world.seed_value%8+(zone-1)*12
end
function M.at(world,tick,zone)
    if not tick or (zone~=1 and zone~=2) then return nil end
    local offset=tick-M.first(world,zone)
    if offset<0 or offset%PERIOD>=DURATION then return nil end
    return profiles[world.conditions[zone]]
end
-- Окно текущего или следующего события в тактах экосистемы.
function M.window(world,tick,zone)
    local start=M.first(world,zone)
    if tick>=start then
        start=start+math.floor((tick-start)/PERIOD)*PERIOD
        if tick>=start+DURATION then start=start+PERIOD end
    end
    return M.at(world,start,zone),start,start+DURATION
end
function M.test()
    local seen={}
    for seed=147,154 do
        local world={seed_value=seed,conditions={0,1}}
        local counts={0,0}
        for tick=0,100 do
            local a,b=M.at(world,tick,1),M.at(world,tick,2)
            assert(not (a and b),"Ecological events must not overlap")
            if a then counts[1]=counts[1]+1;assert(a.id=="bloom") end
            if b then counts[2]=counts[2]+1;assert(b.id=="decay") end
            assert(M.at(world,tick,1)==a and M.at(world,tick,2)==b)
        end
        for zone=1,2 do
            local first=M.first(world,zone)
            assert(not M.at(world,first-1,zone) and M.at(world,first,zone)
                and M.at(world,first+3,zone) and not M.at(world,first+4,zone)
                and M.at(world,first+24,zone))
            assert(counts[zone]>=12)
        end
        world.conditions[1]=2
        seen[M.at(world,M.first(world,1),1).id]=true
    end
    assert(seen.hunt and not M.at({seed_value=147,conditions={0,1}},0,1))
end
return M
