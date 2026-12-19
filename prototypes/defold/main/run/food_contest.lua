-- Необязательное скопление ранней пищи и один конкурент, который его охраняет.
local V=require "main.run.combat_math"
local Genome=require "main.run.genome"
local Rng=require "main.run.rng"
local M={}
local offset,distance_squared=V.offset,V.distance_squared
local floor=math.floor
local CANDIDATE_RADIUS={390,430,470,510,550,590,630,660,690,720}

local function safe_site(sim,p)
    if sim.world:biome(p.x,p.y)~=sim.world:biome(sim.world.start.x,sim.world.start.y)
        or not sim.world:walkable(p.x,p.y,42) then return false end
    for _,colony in ipairs(sim.world.colonies) do
        if distance_squared(p,colony.pos)<210^2 then return false end
    end
    for _,nest in ipairs(sim.world.nests) do
        if distance_squared(p,nest.pos)<125^2 then return false end
    end
    return true
end

local function initially_revealed(world,p)
    local tile=world.tile_size
    local sx,sy=floor(world.start.x/tile),floor(world.start.y/tile)
    local x,y=floor(p.x/tile),floor(p.y/tile)
    return (x-sx)^2+(y-sy)^2<=4.5^2
end

function M.anchor(world)
    local phase=(world.seed_value%24)*V.tau/24
    for _,radius in ipairs(CANDIDATE_RADIUS) do
        for i=0,23 do
            local p=offset(world.start,phase+i*V.tau/24,radius)
            if safe_site({world=world},p) and not initially_revealed(world,p) then return p end
        end
    end
    -- До старта мир уже соединён. Этот полный обход сохраняет гарантию
    -- пищевого участка даже при необычном рисунке скал около точки старта.
    local best,best_distance
    for y=2,world.h-3 do
        for x=2,world.w-3 do
            local p={x=(x+.5)*world.tile_size,y=(y+.5)*world.tile_size}
            local d=distance_squared(p,world.start)
            if d>=350^2 and d<=720^2 and safe_site({world=world},p) and not initially_revealed(world,p)
                and (not best_distance or d<best_distance) then best,best_distance=p,d end
        end
    end
    assert(best,"World must provide an accessible food site beyond initial exploration")
    return best
end

function M.setup(sim)
    local center=M.anchor(sim.world)
    local encounter={id=string.format("%d:%d:food",sim.world.seed_value,sim.stage_index),
        route_id=-2000110-sim.stage_index,pos=center,biome=sim.world:biome(center.x,center.y),
        status="dormant",guard_id=nil,food_spawned=false}
    sim.food_contest=encounter
    return encounter
end

local function drop_food(sim,encounter)
    if encounter.food_spawned then return end
    for i=0,5 do
        local p=offset(encounter.pos,i*V.tau/6,38+i%2*13)
        if not sim.world:walkable(p.x,p.y,7) then p=encounter.pos end
        -- Не сливаем награду с обычными запасами на лимите 600 предметов.
        -- Отрицательные стабильные ID не сдвигают общий счётчик сущностей.
        sim.pickups[#sim.pickups+1]={pos=p,type=i%2==0 and "dna" or "bio",
            amount=i%2==0 and 2 or 4,id=-100110-sim.stage_index*10-i,food_contest_id=encounter.id}
    end
    encounter.food_spawned=true
end

local function separated_state(rng)
    local state={}
    for i=1,4 do state[i]=rng.state[i] end
    return state
end

function M.spawn_guard(sim,encounter)
    if #sim.enemies>=sim.ENEMY_CAP then return nil end
    local p
    for i=0,7 do
        local candidate=offset(encounter.pos,i*V.tau/8,116)
        if sim.world:walkable(candidate.x,candidate.y,32) then p=candidate;break end
    end
    p=p or encounter.pos
    local main_rng,main_next=sim.rng,sim.next_id
    local main_state=separated_state(main_rng)
    sim.rng=Rng.new(sim.world.seed_value+731927+sim.stage_index)
    local rival=sim:spawn_enemy(p,"hunter")
    sim.rng=main_rng
    main_rng.state=main_state
    sim.next_id=main_next
    if not rival then return nil end
    rival.id=-1000000-sim.stage_index
    rival.genome=Genome.create(sim.world.seed_value,rival.id,"hunter",rival.biome)
    rival.traits=Genome.traits(sim.world.seed_value,rival.id,sim.elapsed,"hunter")
    rival.food_guard=true
    rival.guard_pos={x=encounter.pos.x,y=encounter.pos.y}
    encounter.guard_id=rival.id
    return rival
end

function M.start(sim)
    local e=sim.food_contest
    if not e or e.status~="dormant" or sim.elapsed<12 or #sim.enemies>=sim.ENEMY_CAP
        or not sim.route_pin or sim.route_pin.stage~=sim.stage_index
        or sim.route_pin.kind~="food" or sim.route_pin.id~=e.route_id
        or distance_squared(sim.player,e.pos)>260^2 then return false end
    local rival=M.spawn_guard(sim,e)
    if not rival then return false end
    drop_food(sim,e)
    e.status="active"
    sim:_message("Скопление пищи охраняет крупная амёба. Её можно выманить, победить или обойти.")
    return true
end

function M.mode(enemy,player)
    local home=enemy.guard_pos
    if not enemy.food_guard or not home then return nil end
    local outside=distance_squared(player,home)>450^2
    local displaced=distance_squared(enemy.pos,home)>22^2
    if outside then return displaced and "return" or "stay" end
    return "chase"
end

function M.update(sim)
    local e=sim.food_contest
    if not e then return end
    M.start(sim)
    if e.status=="active" then
        local guard
        for _,enemy in ipairs(sim.enemies) do
            if enemy.id==e.guard_id and enemy.hp>0 and not enemy.captured then guard=enemy;break end
        end
        if not guard then
            e.status="cleared"
            sim:_message("Охранник отступил. Пищу можно собрать.")
        end
    end
    if e.food_spawned and e.status~="collected" then
        local left=0
        for _,item in ipairs(sim.pickups) do
            if item.food_contest_id==e.id then left=left+1 end
        end
        if left==0 then
            e.status="collected"
            for _,enemy in ipairs(sim.enemies) do
                if enemy.id==e.guard_id then enemy.food_guard=false end
            end
            sim:_message("Скопление пищи собрано.")
        end
    end
end

function M.test_geometry()
    local World=require "main.run.world"
    for seed=1,48 do
        local world=World.generate(seed)
        local p=M.anchor(world)
        local d=math.sqrt(distance_squared(p,world.start))
        assert(d>=300 and d<=720 and safe_site({world=world},p) and not initially_revealed(world,p),
            "Food must be reachable and hidden until exploration")
    end
    assert(M.mode({food_guard=true,guard_pos={x=0,y=0},pos={x=180,y=0}},
        {x=520,y=0})=="return")
    assert(M.mode({food_guard=true,guard_pos={x=0,y=0},pos={x=18,y=0}},
        {x=520,y=0})=="stay")
    assert(M.mode({food_guard=true,guard_pos={x=0,y=0},pos={x=140,y=0}},
        {x=350,y=0})=="chase")
    print("MICROGEN MG63 FOOD GEOMETRY READY seeds=48 paths=1")
end
return M
