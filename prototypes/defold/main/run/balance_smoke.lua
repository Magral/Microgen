local Simulation = require "main.run.simulation"
local Scene = require "main.run.scene"
local GelShape = require "main.gel_shape"
local Catalog = require "main.run.catalog"
local Build = require "main.run.build_model"
local Legacy = require "main.run.genome_legacy"
local Size = require "main.run.size_rules"
local SaveStore = require "main.run.save_store"
local StageRewards = require "main.run.stage_rewards"
local Util = require "main.run.meta_util"
local Effects = require "main.run.effects_view"
local EnemyPressureSmoke = require "main.run.enemy_pressure_smoke"

local M = {}
local STEP = 1 / 60
local HORIZON_SECONDS = 600
-- Одинаковые карты для всех форм: сравнение без подмены географии.
local SEEDS = {147, 171, 247, 271, 347, 371}
local BRANCHES = {
    {form = "predator", starter = "devour"},
    {form = "toxic", starter = "acid"},
    {form = "colony", starter = "division"},
}
local HYBRID_SEEDS = {147, 247, 347}
local SPECIALIZATION_SEEDS = {147, 347}
local HYBRID_SCENARIOS = {
    {form="predator",starter="devour",name="acid_bite",
        seed_organs={chemoreceptor_ridge=6,devour=3,tentacle=2,osmotic_vacuole=2,acid=2},
        seed_adaptations={magnet=3,armor=2,regen=2},evolve=true,
        expected_synergies={"acid_bite"}},
    {form="toxic",starter="acid",name="enzyme_target",
        seed_organs={chemoreceptor_ridge=2,enzymes=2,devour=2},
        seed_marked_target=true,expected_synergies={"enzyme_target"}},
    {form="toxic",starter="acid",name="shared_shell",
        seed_organs={synaptic_node=2,division=3,barrier=2},expected_synergies={"shared_shell"}},
}
local EVOLUTION_SCENARIOS = {
    {form="predator",starter="devour",name="apex_predator",
        seed_organs={chemoreceptor_ridge=6,devour=3,tentacle=2},
        seed_adaptations={magnet=3,armor=2,regen=2}},
    {form="toxic",starter="acid",name="living_reactor",
        seed_organs={osmotic_vacuole=6,acid=3,infection=2},
        seed_adaptations={catalysis=3,armor=2,regen=2}},
    {form="colony",starter="division",name="collective_mind",
        seed_organs={synaptic_node=6,division=4,barrier=2},
        seed_adaptations={armor=3,regen=2}},
}
local DIRECTIONS = {
    {1, 0}, {0.70710678, 0.70710678}, {0, 1}, {-0.70710678, 0.70710678},
    {-1, 0}, {-0.70710678, -0.70710678}, {0, -1}, {0.70710678, -0.70710678},
}

local function finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local PILOT_PRIORITY = {
    predator = { chemoreceptor_ridge = 98, devour = 120, tentacle = 115, spikes = 110, cilia = 100, pulse = 95, acid = 60 },
    toxic = { osmotic_vacuole = 98, acid = 120, infection = 115, enzymes = 110, trail = 100, electric = 70, barrier = 80 },
    colony = { synaptic_node = 98, division = 120, electric = 115, barrier = 110, pulse = 95, spikes = 80 },
}

local function mutation_priority(sim, id)
    local branch = PILOT_PRIORITY[sim.build.branch] or {}
    local priority = branch[id] or 35
    if sim.build:rank(id) > 0 then priority = priority + 12 end
    if id == "regen" then return 105 end
    if id == "armor" then return 90 end
    if id == "speed" then return 78 end
    if id == "catalysis" and sim.build:used_organ_cells() > 0 then return 88 end
    if id == "magnet" then return 18 end
    return priority
end

local function settle_levels(sim)
    while sim.pending_levels > 0 do
        local offers = sim:prepare_offers()
        table.sort(offers, function(a, b)
            local score_a, score_b = mutation_priority(sim, a), mutation_priority(sim, b)
            if score_a == score_b then return a < b end
            return score_a > score_b
        end)
        local selected = false
        for _, id in ipairs(offers) do
            if sim:choose_mutation(id) then
                selected = true
                break
            end
        end
        if not selected then
            if not sim:take_level_biomass() then sim:commit_level_pick() end
        end
    end
end

local function settle_rewards(sim)
    local attempts = 0
    while #sim.reward_queue > 0 and attempts < 16 do
        attempts = attempts + 1
        local options = sim:prepare_reward()
        local claimed = false
        for index = 1, #options do
            if sim:claim_reward(index) then
                claimed = true
                break
            end
        end
        if not claimed then break end
    end
end

local function settle_stage(sim)
    if not sim.stage_transition then return end
    if sim.boss_reward and sim.boss_reward.organ then
        local claimed = sim:claim_boss_reward()
        if not claimed then
            for _, id in ipairs(Catalog.ORGAN_IDS) do
                if sim.build:rank(id) > 0 and sim:claim_boss_reward(id) then
                    claimed = true
                    break
                end
            end
        end
    end
    assert(sim:enter_next_stage(), "Balance run could not enter the next stage")
end

local colony_direction

local function direction(sim, tick)
    if sim.run_loadout.form=="colony" then
        local x,y=colony_direction(sim,tick)
        if x then return x,y end
    end
    local player, radius = sim.player, sim:body_radius()
    local colony_pilot=sim.run_loadout.form=="colony"
    local toxic_pilot=sim.run_loadout.form=="toxic"
    -- Возвращаем проверенные в #408 радиусы: расширение зоны избегания
    -- токсичной формы в #423 ухудшило выживаемость с 2/8 до 0/8.
    local threat_radius=colony_pilot and 500 or 380
    local danger_radius=colony_pilot and 650 or 520
    local away_x, away_y, nearest_target, target_score = 0, 0, nil, math.huge
    for _, enemy in ipairs(sim.enemies) do
        if enemy.hp > 0 and not enemy.captured then
            local dx, dy = player.x - enemy.pos.x, player.y - enemy.pos.y
            local distance = math.sqrt(dx * dx + dy * dy)
            local edible = enemy.kind == "prey" or
                (enemy.r <= radius * 1.2 and sim:interaction(enemy).eligible)
            if edible then
                local cost = distance + (enemy.kind == "prey" and 0 or 80)
                if cost < target_score then nearest_target, target_score = enemy, cost end
            elseif distance < threat_radius then
                local weight = (threat_radius - distance) / threat_radius / math.max(40, distance)
                away_x, away_y = away_x + dx * weight, away_y + dy * weight
            end
        end
    end
    if sim.elapsed >= 8 then
        for _, resident in ipairs(sim.residents) do
            if not resident.dead and not resident.active then
                local dx, dy = player.x - resident.pos.x, player.y - resident.pos.y
                local distance = math.sqrt(dx * dx + dy * dy)
                if distance < threat_radius then
                    local weight = (threat_radius - distance) / threat_radius / math.max(40, distance)
                    away_x, away_y = away_x + dx * weight, away_y + dy * weight
                end
            end
        end
    end

    local away_length = math.sqrt(away_x * away_x + away_y * away_y)
    local desired_x, desired_y
    if away_length > 0.0001 then
        desired_x, desired_y = away_x / away_length, away_y / away_length
    elseif nearest_target then
        local dx, dy = nearest_target.pos.x - player.x, nearest_target.pos.y - player.y
        local distance = math.max(0.0001, math.sqrt(dx * dx + dy * dy))
        if toxic_pilot and nearest_target.kind ~= "prey" then
            -- Токсичная форма наносит урон кислотной аурой: держим безопасный
            -- радиус вместо бесполезного сближения до столкновения.
            local acid_reach=(75+sim.build:rank("acid")*9)
                *sim.build:specialization_value("acid","radius_mult")*sim:ability_scale()
            local safe=nearest_target.r+radius*.75+28
            local desired_range=math.max(safe,acid_reach*.78)
            local radial=math.max(-1,math.min(1,(distance-desired_range)/36))
            local tangent=math.abs(distance-desired_range)<24 and .32 or 0
            local ux,uy=dx/distance,dy/distance
            desired_x,desired_y=ux*radial-uy*tangent,uy*radial+ux*tangent
        else
            desired_x, desired_y = dx / distance, dy / distance
        end
    else
        local roam = DIRECTIONS[math.floor(sim.elapsed / 12) % #DIRECTIONS + 1]
        desired_x, desired_y = roam[1], roam[2]
    end

    local best_x, best_y, best_score = desired_x, desired_y, -math.huge
    local step_distance = math.max(16, 85 * STEP * 2)
    for _, candidate in ipairs(DIRECTIONS) do
        local nx, ny = player.x + candidate[1] * step_distance, player.y + candidate[2] * step_distance
        local score = candidate[1] * desired_x + candidate[2] * desired_y
        if not sim.world:walkable(nx, ny, math.min(26, radius * 0.65)) then
            score = score - 100
        end
        for _, enemy in ipairs(sim.enemies) do
            if enemy.hp > 0 and not enemy.captured and enemy.kind ~= "prey" then
                local current_x, current_y = player.x - enemy.pos.x, player.y - enemy.pos.y
                local next_x, next_y = nx - enemy.pos.x, ny - enemy.pos.y
                local current_distance = math.sqrt(current_x * current_x + current_y * current_y)
                local next_distance = math.sqrt(next_x * next_x + next_y * next_y)
                if current_distance < danger_radius or next_distance < danger_radius then
                    local clearance = enemy.r + radius * 0.75 + (colony_pilot and 115 or 65)
                    local separation_weight=colony_pilot and 0.045 or 0.025
                    local collision_weight=colony_pilot and 0.055 or 0.03
                    score = score + (next_distance - current_distance) * separation_weight
                        - math.max(0, clearance - next_distance) * collision_weight
                end
            end
        end
        for _, field in ipairs(sim.fields) do
            if field.hostile then
                local fx, fy = nx - field.pos.x, ny - field.pos.y
                local distance = math.sqrt(fx * fx + fy * fy)
                local clearance = field.r + radius * 0.65 + (colony_pilot and 90 or 60)
                score = score - math.max(0, clearance - distance) * (colony_pilot and 0.04 or 0.025)
            end
        end
        for _, colony in ipairs(sim.world.colonies) do
            local cx, cy = nx - colony.pos.x, ny - colony.pos.y
            if cx * cx + cy * cy < 150 * 150 then score = score + 0.08 end
        end
        if score > best_score then best_x, best_y, best_score = candidate[1], candidate[2], score end
    end
    return best_x, best_y
end

-- Маршрутный пилот используется только в отдельной матрице прохождения.
-- Поиск пути по сетке мира; никакого изменения координат или здоровья объектов.
local function route_waypoint(world, from, goal, clearance, cache)
    local tile=world.tile_size
    local w,h=world.w,world.h
    local function cell(p)
        local x,y=math.floor(p.x/tile),math.floor(p.y/tile)
        if x<0 or y<0 or x>=w or y>=h then return nil end
        return y*w+x+1
    end
    local function center(i)
        return {x=((i-1)%w+.5)*tile,y=(math.floor((i-1)/w)+.5)*tile}
    end
    local start,finish=cell(from),cell(goal)
    if not start or not finish then return nil end
    if start==finish then return goal end
    if cache.world==world and cache.start==start and cache.finish==finish and cache.clearance==clearance then
        return cache.next
    end
    local queue,seen,first={start},{[start]=true},{}
    local head=1
    local next_point
    while head<=#queue do
        local current=queue[head];head=head+1
        if current==finish then next_point=center(first[current]);break end
        local x,y=(current-1)%w,math.floor((current-1)/w)
        for _,delta in ipairs({{1,0},{0,1},{-1,0},{0,-1}}) do
            local nx,ny=x+delta[1],y+delta[2]
            local id=ny*w+nx+1
            if nx>=0 and ny>=0 and nx<w and ny<h and not seen[id] then
                seen[id]=true
                local p=center(id)
                if world:walkable(p.x,p.y,clearance) then
                    first[id]=first[current] or id
                    queue[#queue+1]=id
                end
            end
        end
    end
    cache.world,cache.start,cache.finish,cache.clearance,cache.next=world,start,finish,clearance,next_point
    return next_point
end

local function distance(a,b)
    return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
end

local function colony_attack_target(sim)
    local radius=sim:body_radius()
    local health=sim.hp/math.max(1,sim.max_hp)
    local best,best_score
    for _,enemy in ipairs(sim.enemies) do
        if enemy.hp>0 and not enemy.captured and enemy.kind~="prey" then
            local ratio=enemy.r/math.max(1,radius)
            local giant=enemy.kind=="boss" or ratio>=1.6
            local vulnerable=enemy.fractured or (enemy.enzyme_time or 0)>0
                or (enemy.boss_exposed or 0)>0
            local critical_large=health<.42 and ratio>1.08 and not vulnerable
            if (not giant or vulnerable) and not critical_large then
                local d=distance(sim.player,enemy.pos)
                -- Сначала выбираем небольшие цели, чтобы не входить в контакт с крупными амёбами.
                local size_penalty=ratio>1.08 and (220+(ratio-1.08)*180) or 0
                if health<.55 and ratio>1.08 then size_penalty=size_penalty+150 end
                local score=d+size_penalty-(enemy.kind=="miniboss" and 55 or 0)
                if not best or score<best_score then best,best_score=enemy,score end
            end
        end
    end
    return best
end

local function colony_attack_range(sim,enemy)
    local radius=sim:body_radius()
    return math.max(enemy.r+radius*.75+40,enemy.r+111)
end

colony_direction=function(sim,tick)
    local target=colony_attack_target(sim)
    local health=sim.hp/math.max(1,sim.max_hp)
    if health<.68 then
        local heal,best_distance
        for _,item in ipairs(sim.pickups) do
            if item.type=="heal" and not item.captured and item.pos then
                local d=distance(sim.player,item.pos)
                if not heal or d<best_distance then heal,best_distance=item,d end
            end
        end
        -- При критическом здоровье колония сначала восстанавливается,
        -- даже если рядом остаётся доступная для копий цель.
        if heal then target=nil end
    end
    local player,radius=sim.player,sim:body_radius()
    -- Не преследуем цель ценой остановки ранней прокачки.
    if sim.level<6 then
        for _,item in ipairs(sim.pickups) do
            if item.type=="dna" and not item.captured and item.pos
                and distance(player,item.pos)<180 then
                target=nil
                break
            end
        end
    end
    -- Раннее развитие требует не только ДНК с карты, но и поглощения добычи.
    -- Не держим боевую орбиту вокруг уже доступной для поглощения амёбы.
    local edible,edible_distance
    if health>=.68 then
        for _,enemy in ipairs(sim.enemies) do
            if enemy.hp>0 and not enemy.captured and enemy.kind~="boss"
                and enemy.kind~="miniboss" and enemy.r<=radius*1.25
                and sim:_can_be_absorbed(enemy,radius) then
                local d=distance(player,enemy.pos)
                if d<=180 and (not edible or d<edible_distance) then
                    local safe=true
                    for _,other in ipairs(sim.enemies) do
                        if other~=enemy and other.hp>0 and not other.captured and other.kind~="prey"
                            and not sim:_can_be_absorbed(other,radius)
                            and distance(enemy.pos,other.pos)<other.r+radius*.75+50 then
                            safe=false
                            break
                        end
                    end
                    if safe then edible,edible_distance=enemy,d end
                end
            end
        end
    end
    if edible then target=nil end
    if not target then
        -- Если все противники слишком велики для копий, не отдаём управление
        -- общему автопилоту: тот мог выбирать сближение с добычей прямо под телами врагов.
        local health=sim.hp/math.max(1,sim.max_hp)
        local supply
        local best_supply_distance=math.huge
        local best_priority=-1
        for _,item in ipairs(sim.pickups) do
            if not item.captured and item.pos and
                ((health<.82 and item.type=="heal") or (sim.level<6 and item.type=="dna")) then
                local d=distance(player,item.pos)
                -- При низком здоровье ближайшая ДНК не должна вытеснять лечение.
                local priority=(health<.68 and item.type=="heal") and 1 or 0
                if priority>best_priority or (priority==best_priority and d<best_supply_distance) then
                    supply,best_supply_distance,best_priority=item,d,priority
                end
            end
        end
        local dx,dy=0,0
        local collecting=not supply and edible or nil
        if supply then
            dx,dy=supply.pos.x-player.x,supply.pos.y-player.y
        elseif collecting then
            dx,dy=collecting.pos.x-player.x,collecting.pos.y-player.y
        else
            for _,enemy in ipairs(sim.enemies) do
                if enemy.hp>0 and not enemy.captured and enemy.kind~="prey" then
                    local ex,ey=player.x-enemy.pos.x,player.y-enemy.pos.y
                    local d=math.max(40,math.sqrt(ex*ex+ey*ey))
                    local weight=1/(d*d)
                    dx,dy=dx+ex*weight,dy+ey*weight
                end
            end
            for _,resident in ipairs(sim.residents) do
                if not resident.dead and not resident.active then
                    local ex,ey=player.x-resident.pos.x,player.y-resident.pos.y
                    local d=math.max(40,math.sqrt(ex*ex+ey*ey))
                    local weight=1/(d*d)
                    dx,dy=dx+ex*weight,dy+ey*weight
                end
            end
            if dx*dx+dy*dy<.000001 then
                local roam=DIRECTIONS[math.floor(sim.elapsed/8)%#DIRECTIONS+1]
                dx,dy=roam[1],roam[2]
            end
        end
        local length=math.max(.001,math.sqrt(dx*dx+dy*dy))
        dx,dy=dx/length,dy/length
        local best_x,best_y,best_score=0,0,-math.huge
        local step_distance=math.max(16,85*STEP*2)
        for _,candidate in ipairs(DIRECTIONS) do
            local nx,ny=player.x+candidate[1]*step_distance,player.y+candidate[2]*step_distance
            local score=candidate[1]*dx+candidate[2]*dy
            if not sim.world:walkable(nx,ny,math.min(26,radius*.65)) then score=score-100 end
            for _,enemy in ipairs(sim.enemies) do
                if enemy~=collecting and enemy.hp>0 and not enemy.captured and enemy.kind~="prey" then
                    local current=distance(player,enemy.pos)
                    local next_d=distance({x=nx,y=ny},enemy.pos)
                    local safe=enemy.r+radius*.75+150
                    score=score+(next_d-current)*.12-math.max(0,safe-next_d)*.09
                end
            end
            for _,field in ipairs(sim.fields) do
                if field.hostile then
                    local next_d=distance({x=nx,y=ny},field.pos)
                    score=score-math.max(0,field.r+radius*.65+100-next_d)*.06
                end
            end
            if score>best_score then best_x,best_y,best_score=candidate[1],candidate[2],score end
        end
        return best_x,best_y
    end
    local d=math.max(.001,distance(player,target.pos))
    local range=colony_attack_range(sim,target)
    local ux,uy=(target.pos.x-player.x)/d,(target.pos.y-player.y)/d
    local error=d-range
    local radial=math.max(-1,math.min(1,error/48))
    local tangent=.28
    if math.abs(error)<24 then radial=0;tangent=.72 end
    local desired_x,desired_y=ux*radial-uy*tangent,uy*radial+ux*tangent
    local length=math.sqrt(desired_x*desired_x+desired_y*desired_y)
    if length>.001 then desired_x,desired_y=desired_x/length,desired_y/length end

    local best_x,best_y,best_score=0,0,-math.huge
    local step_distance=math.max(16,85*STEP*2)
    for _,candidate in ipairs(DIRECTIONS) do
        local nx,ny=player.x+candidate[1]*step_distance,player.y+candidate[2]*step_distance
        local next_pos={x=nx,y=ny}
        local next_distance=distance(next_pos,target.pos)
        local score=candidate[1]*desired_x+candidate[2]*desired_y
        score=score-math.abs(next_distance-range)*.0015
        score=score-math.max(0,target.r+radius*.75+40-next_distance)*.16
        if not sim.world:walkable(nx,ny,math.min(26,radius*.65)) then score=score-100 end
        for _,other in ipairs(sim.enemies) do
            if other~=target and other.hp>0 and not other.captured and other.kind~="prey" then
                local current=distance(player,other.pos)
                local next_enemy=distance(next_pos,other.pos)
                local safe=other.r+radius*.75+115
                score=score+(next_enemy-current)*.045-math.max(0,safe-next_enemy)*.055
            end
        end
        if sim.elapsed>=8 then
            for _,resident in ipairs(sim.residents) do
                if not resident.dead and not resident.active then
                    local safe=resident.r+radius+65
                    score=score-math.max(0,safe-distance(next_pos,resident.pos))*.045
                end
            end
        end
        for _,field in ipairs(sim.fields) do
            if field.hostile then
                local safe=field.r+radius*.65+90
                score=score-math.max(0,safe-distance(next_pos,field.pos))*.04
            end
        end
        for _,colony in ipairs(sim.world.colonies) do
            if distance(next_pos,colony.pos)<150 then score=score+.08 end
        end
        for _,shot in ipairs(sim.shots) do
            if shot.hostile then
                local vx,vy=shot.vel.x,shot.vel.y
                local speed2=vx*vx+vy*vy
                if speed2>1 then
                    local t=math.max(0,math.min(.65,((nx-shot.pos.x)*vx+(ny-shot.pos.y)*vy)/speed2))
                    local sx,sy=shot.pos.x+vx*t,shot.pos.y+vy*t
                    local separation=math.sqrt((nx-sx)^2+(ny-sy)^2)
                    score=score-math.max(0,radius*.78+22-separation)*.10
                end
            end
        end
        if score>best_score then best_x,best_y,best_score=candidate[1],candidate[2],score end
    end
    return best_x,best_y
end

local function progression_supply_target(sim)
    local health=sim.hp/math.max(1,sim.max_hp)
    local function nearest(kind,limit)
        local best,best_distance
        for _,item in ipairs(sim.pickups) do
            if item.type==kind and not item.captured and item.pos then
                local d=distance(sim.player,item.pos)
                if d<=limit and (not best or d<best_distance) then best,best_distance=item,d end
            end
        end
        return best
    end
    if health<.78 then
        local heal=nearest("heal",620)
        if heal then return heal.pos,nil,"supply_heal" end
    end
    if sim.level<5 then
        local dna=nearest("dna",380)
        if dna then return dna.pos,nil,"supply_dna" end
    end
end

local function progression_target(sim)
    local best,best_d
    for _,enemy in ipairs(sim.enemies) do
        if enemy.hp>0 and not enemy.captured and (enemy.kind=="boss" or enemy.kind=="miniboss") then
            local d=distance(sim.player,enemy.pos)
            if not best or d<best_d then best,best_d=enemy,d end
        end
    end
    local supply_pos,supply_enemy,supply_kind=progression_supply_target(sim)
    if supply_pos and sim.hp<=sim.max_hp*.55 then return supply_pos,supply_enemy,supply_kind end
    if best then return best.pos,best,best.kind end
    if supply_pos then return supply_pos,supply_enemy,supply_kind end
    for _,nest in ipairs(sim.world.nests) do
        if not nest.used then
            local d=distance(sim.player,nest.pos)
            if not best or d<best_d then best,best_d=nest,d end
        end
    end
    if best then return best.pos,nil,"nest" end
    if sim.boss_spawned then return sim.boss_marker,nil,"boss_marker" end
    return nil,nil,"search"
end

local function objective_attack_range(sim,enemy)
    local radius=sim:body_radius()
    -- Повреждающее столкновение начинается на enemy.r + radius*0.75,
    -- а не на меньшем радиусе блокирования тел.
    local damage_contact=enemy.r+radius*0.75
    local form=sim.run_loadout.form
    if form=="predator" then
        -- Рывок пересекает запас дистанции и всё ещё достигает рта цели.
        return damage_contact+35
    elseif form=="toxic" then
        local rank=sim.build:rank("acid")
        local acid=(75+rank*9)*sim.build:specialization_value("acid","radius_mult")*sim:ability_scale()
        return math.max(damage_contact+35,math.min(enemy.r*.78+acid*.90,enemy.r+acid))
    elseif form=="colony" then
        -- Безопасная дистанция одновременно оставляет цель в зоне орбиты копий.
        return colony_attack_range(sim,enemy)
    end
    return damage_contact+35
end

-- MG-17: прогноз фактического перемещения с той же инерцией, что в Simulation:step.
-- Только диагностический пилот, не игровая механика.
local function late_predicted_position(p,velocity,dx,dy,speed,inertia,t)
    local response=inertia*(1-math.exp(-t/inertia))
    return p.x+dx*speed*t+(velocity.x-dx*speed)*response,
        p.y+dy*speed*t+(velocity.y-dy*speed)*response
end

local function late_shot_penalty(p,velocity,dx,dy,speed,inertia,r,shot)
    local closest=math.huge
    local horizon=math.min(.65,math.max(0,shot.life or 0))
    if horizon<=0 then return 0 end
    for i=1,5 do
        local t=horizon*i/5
        local px,py=late_predicted_position(p,velocity,dx,dy,speed,inertia,t)
        local sx,sy=shot.pos.x+shot.vel.x*t,shot.pos.y+shot.vel.y*t
        closest=math.min(closest,math.sqrt((px-sx)^2+(py-sy)^2))
    end
    return math.max(0,r*.78+22-closest)*.16
end

local function late_heal_goal(sim)
    if sim.hp>=sim.max_hp*.72 then return nil end
    local best,best_distance
    for _,item in ipairs(sim.pickups) do
        if item.type=="heal" and not item.captured and item.pos then
            local d=distance(sim.player,item.pos)
            if d<=780 and (not best or d<best_distance) then best,best_distance=item,d end
        end
    end
    return best and best.pos or nil
end

-- Восстановление только в существующих безопасных зонах.
-- Не лечим игрока из теста: ждём штатной регенерации, удерживая цель
-- до восстановления, чтобы не метаться между боем и убежищем.
local function late_recovery_goal(sim,cache)
    local health=sim.hp/math.max(1,sim.max_hp)
    if health>=.85 then cache.recovery_goal=nil;return nil,false end
    if not cache.recovery_goal and health<.42 then
        local best,best_distance
        local clearance=math.min(26,sim:body_radius()*.65)
        for _,colony in ipairs(sim.world.colonies) do
            local d=distance(sim.player,colony.pos)
            if d<=900 and (not best or d<best_distance)
                and route_waypoint(sim.world,sim.player,colony.pos,clearance,{}) then
                best,best_distance=colony.pos,d
            end
        end
        cache.recovery_goal=best
    end
    local goal=cache.recovery_goal
    if not goal then return nil,false end
    return goal,distance(sim.player,goal)<70 and sim:_safe_zone(sim.player)
end

local function late_colony_exposed_range(sim,enemy)
    return math.max(enemy.r+80,enemy.r+sim:body_radius()*.75+24)
end

-- Во время активного боя не выбираем орбиту внутри убежища:
-- там босс не начинает заряд, а закрытая мембрана не пропускает
-- обычные атаки копий. Отступление на восстановление остаётся отдельной целью.
local function late_boss_orbit_point(sim,enemy,range,clearance)
    local best,best_distance
    for i=0,15 do
        local angle=i*math.pi/8
        local q={x=enemy.pos.x+math.cos(angle)*range,y=enemy.pos.y+math.sin(angle)*range}
        if sim.world:walkable(q.x,q.y,clearance) and not sim:_safe_zone(q) then
            local d=distance(sim.player,q)
            if not best or d<best_distance then best,best_distance=q,d end
        end
    end
    return best
end

local function progression_direction(sim,tick,cache,diagnostics)
    local goal,enemy=progression_target(sim)
    local predictive=cache and cache.late_predictive and sim.stage_index>=4
    local recovering=false
    if cache and cache.late_recovery and sim.stage_index>=4 then
        local shelter,wait=late_recovery_goal(sim,cache)
        if wait then return 0,0 end
        if shelter then goal,enemy,recovering=shelter,nil,true end
    end
    if predictive and not recovering then
        local heal=late_heal_goal(sim)
        if heal then goal,enemy=heal,nil end
    end
    if not goal then
        if diagnostics then diagnostics.no_goal_ticks=diagnostics.no_goal_ticks+1 end
        return direction(sim,tick)
    end
    local p,r=sim.player,sim:body_radius()
    local clearance=math.min(26,r*.65)
    local d=distance(p,goal)
    local dx,dy=0,0
    local waypoint=goal
    local combat_range
    local forced_orbit=false
    local early_regen_engage=enemy and enemy.kind=="boss" and cache and cache.early_regen_engage
        and sim.stage_index<4 and sim.run_loadout.form=="colony"
        and sim.hp>=sim.max_hp*.85 and Util.index(enemy.traits or {},"regen")
    local engage=early_regen_engage or (enemy and enemy.kind=="boss" and cache and cache.late_engage
        and sim.stage_index>=4 and sim.run_loadout.form=="colony")
    if enemy then
        combat_range=objective_attack_range(sim,enemy)
        if (early_regen_engage or (cache and cache.late_recovery and sim.stage_index>=4 and sim.run_loadout.form=="colony"))
            and enemy.kind=="boss" and (enemy.boss_exposed or 0)>0 and sim.hp>=sim.max_hp*.42 then
            -- Копии проводят большую часть орбиты за пределом ткани босса
            -- при старом радиусе r+111. В окно уязвимости сокращаем дистанцию,
            -- оставляя запас 24 над повреждающим контактом.
            combat_range=late_colony_exposed_range(sim,enemy)
            if early_regen_engage then
                -- В раннем открытом окне копии должны доставать до ткани.
                -- Сохраняем 24 единицы запаса над повреждающим контактом.
                combat_range=math.max(enemy.r+64,enemy.r+sim:body_radius()*.75+24)
            end
        end
        local ux,uy=(p.x-goal.x)/math.max(d,.001),(p.y-goal.y)/math.max(d,.001)
        waypoint={x=goal.x+ux*combat_range,y=goal.y+uy*combat_range}
        if engage and (sim:_safe_zone(p) or sim:_safe_zone(waypoint)
            or not sim.world:walkable(waypoint.x,waypoint.y,clearance)) then
            local outside=late_boss_orbit_point(sim,enemy,combat_range,clearance)
            if outside then
                waypoint=outside
                forced_orbit=true
            end
        end
        -- Поздние крупные тела: точка безопасной орбиты может лежать в стене,
        -- даже когда сам противник достижим. Ищем другую сторону кольца.
        if sim.stage_index>=4 and not sim.world:walkable(waypoint.x,waypoint.y,clearance) then
            local best,best_distance
            for _,dir in ipairs(DIRECTIONS) do
                local q={x=goal.x+dir[1]*combat_range,y=goal.y+dir[2]*combat_range}
                if sim.world:walkable(q.x,q.y,clearance) then
                    local cost=distance(p,q)
                    if not best or cost<best_distance then best,best_distance=q,cost end
                end
            end
            waypoint=best or goal
        end
    end
    local direct=true
    local route_distance=distance(p,waypoint)
    local samples=math.max(1,math.ceil(route_distance/30))
    if route_distance>450 then direct=false else
        for i=1,samples do
            if not sim.world:walkable(p.x+(waypoint.x-p.x)*i/samples,p.y+(waypoint.y-p.y)*i/samples,clearance) then
                direct=false;break
            end
        end
    end
    if enemy and not forced_orbit and d<combat_range+50 and (sim.stage_index<4 or direct) then
        local ux,uy=(goal.x-p.x)/math.max(d,.001),(goal.y-p.y)/math.max(d,.001)
        local error=d-combat_range
        local radial=math.max(-1,math.min(1,error/34))
        local tangent=.28
        if enemy.kind=="boss" and (enemy.boss_windup or 0)>0 then
            radial=d>combat_range+35 and .35 or -.45
            tangent=1
        elseif enemy.kind=="boss" and (enemy.boss_exposed or 0)>0 then
            -- Не бросаемся в тело босса в окно уязвимости: держим радиус атаки.
            radial=math.max(-.45,math.min(.45,error/36))
            tangent=.10
            if sim.stage_index>=4 and sim.run_loadout.form=="predator" then
                -- Во время открытой мембраны пасть должна быть направлена к боссу.
                radial=math.max(.15,radial)
                tangent=0
            end
        elseif enemy.kind=="boss" then
            radial=math.max(-.70,math.min(.70,error/38))
            tangent=.42
        end
        dx,dy=ux*radial-uy*tangent,uy*radial+ux*tangent
    else
        local route=direct and waypoint or route_waypoint(sim.world,p,waypoint,clearance,cache)
        if not route and enemy and sim.stage_index>=4 then
            route=route_waypoint(sim.world,p,goal,clearance,cache)
        end
        if not route then
            if diagnostics then diagnostics.route_fallbacks=diagnostics.route_fallbacks+1 end
            return direction(sim,tick)
        end
        dx,dy=route.x-p.x,route.y-p.y
    end
    local len=math.sqrt(dx*dx+dy*dy)
    if len>.001 then dx,dy=dx/len,dy/len end
    local speed,inertia
    if predictive then
        speed,inertia=sim:movement()
    end
    local best_x,best_y,best_score=0,0,-math.huge
    for _,candidate in ipairs(DIRECTIONS) do
        local nx,ny=p.x+candidate[1]*22,p.y+candidate[2]*22
        if sim.world:walkable(nx,ny,clearance) then
            local next_pos={x=nx,y=ny}
            local score=candidate[1]*dx+candidate[2]*dy
            if engage and sim:_safe_zone(next_pos) then score=score-2 end
            if enemy then
                local next_distance=distance(next_pos,enemy.pos)
                local safe_distance=enemy.r+r*.75+24
                score=score-math.max(0,safe_distance-next_distance)*.14
                if enemy.kind=="boss" and (enemy.boss_windup or 0)>0 then
                    local angle=enemy.boss_angle or 0
                    local rx,ry=nx-enemy.pos.x,ny-enemy.pos.y
                    local function ray_penalty(heading)
                        local along=rx*math.cos(heading)+ry*math.sin(heading)
                        local side=math.abs(-rx*math.sin(heading)+ry*math.cos(heading))
                        if along>0 and along<520 then return math.max(0,r*.9+34-side)*.055 end
                        return 0
                    end
                    local penalty=0
                    if sim.stage_index>=4 then
                        local attack=sim:boss_charged_attack(enemy)
                        for ray=0,attack.count-1 do
                            penalty=math.max(penalty,ray_penalty(sim:boss_ray_angle(angle,attack,ray)))
                        end
                    else
                        penalty=ray_penalty(angle)
                    end
                    score=score-penalty
                end
            end
            for _,other in ipairs(sim.enemies) do
                if other~=enemy and other.hp>0 and not other.captured and other.kind~="prey" then
                    local safe=other.r+r*.75+42
                    score=score-math.max(0,safe-distance(next_pos,other.pos))*.045
                end
            end
            for _,field in ipairs(sim.fields) do
                if field.hostile then
                    local fx,fy=nx-field.pos.x,ny-field.pos.y
                    local dfield=math.sqrt(fx*fx+fy*fy)
                    local safe=field.r+r*.65+35
                    score=score-math.max(0,safe-dfield)*.045
                    if predictive and field.life>.15 then
                        local t=math.min(.45,field.life)
                        local px,py=late_predicted_position(p,sim.player_velocity,candidate[1],candidate[2],speed,inertia,t)
                        local future=math.sqrt((px-field.pos.x)^2+(py-field.pos.y)^2)
                        score=score-math.max(0,field.r+r*.65+15-future)*.055
                    end
                end
            end
            for _,shot in ipairs(sim.shots) do
                if shot.hostile then
                    if predictive then
                        score=score-late_shot_penalty(p,sim.player_velocity,candidate[1],candidate[2],speed,inertia,r,shot)
                    else
                        local vx,vy=shot.vel.x,shot.vel.y
                        local speed2=vx*vx+vy*vy
                        if speed2>1 then
                            local t=math.max(0,math.min(.65,((nx-shot.pos.x)*vx+(ny-shot.pos.y)*vy)/speed2))
                            local sx,sy=shot.pos.x+vx*t,shot.pos.y+vy*t
                            local separation=math.sqrt((nx-sx)^2+(ny-sy)^2)
                            score=score-math.max(0,r*.78+20-separation)*.12
                        end
                    end
                end
            end
            if score>best_score then best_x,best_y,best_score=candidate[1],candidate[2],score end
        end
    end
    if engage and not forced_orbit and (enemy.boss_exposed or 0)>0 and d<combat_range+45 then
        local speed,inertia=sim:movement()
        local ux,uy=(goal.x-p.x)/math.max(d,.001),(goal.y-p.y)/math.max(d,.001)
        local approach=sim.player_velocity.x*ux+sim.player_velocity.y*uy
        local thrust=math.max(-1,math.min(1,(d-combat_range-approach*inertia)/(.25*speed)))
        return ux*thrust,uy*thrust
    end
    return best_x,best_y
end

local function validate_mg17_predictive_pilot()
    local p,velocity={x=0,y=0},{x=0,y=0}
    local x,y=late_predicted_position(p,velocity,1,0,100,.2,.4)
    assert(x>22 and x<24 and y==0,"Prediction must include inertia")
    local shot={pos={x=-100,y=0},vel={x=200,y=0},life=1}
    local stationary=late_shot_penalty(p,velocity,0,0,110,.2,25,shot)
    local evade=late_shot_penalty(p,velocity,0,1,110,.2,25,shot)
    assert(stationary>evade,"Predictive pilot must prefer a lateral dodge")
    shot.life=0
    assert(late_shot_penalty(p,velocity,0,0,110,.2,25,shot)==0)
    local sim=Simulation.new(147,nil,nil,"toxic",{form="toxic",branch="toxic",seed=147})
    local heal={type="heal",pos={x=sim.player.x+650,y=sim.player.y}}
    sim.pickups={heal}
    sim.hp=sim.max_hp*.65
    assert(late_heal_goal(sim)==heal.pos,"Recover before critical damage")
    sim.hp=sim.max_hp*.9
    assert(not late_heal_goal(sim))
    print("MICROGEN MG17 PREDICTIVE PILOT READY inertia=1 dodge=1 expiry=1 healing=1")
end

local function validate_mg17_recovery_pilot()
    local sim=Simulation.new(147,nil,nil,"colony",{form="colony",branch="colony",seed=147})
    local p=sim.player
    sim.world.colonies={{pos=p}}
    local cache={late_recovery=true}
    sim.hp=sim.max_hp*.40
    local hp=sim.hp
    local goal,wait=late_recovery_goal(sim,cache)
    assert(goal==p and wait and sim.hp==hp,"Shelter recovery must wait without granting HP")
    sim.hp=sim.max_hp*.70
    goal,wait=late_recovery_goal(sim,cache)
    assert(goal==p and wait,"Recovery must retain shelter until sufficiently healed")
    sim.hp=sim.max_hp*.86
    goal,wait=late_recovery_goal(sim,cache)
    assert(not goal and not wait and not cache.recovery_goal,"Recovery must resume objective after healing")
    sim.hp=sim.max_hp*.40
    sim.world.colonies={}
    assert(not late_recovery_goal(sim,cache),"Missing shelter must not prevent ordinary objectives")
    local boss={r=140}
    local range=late_colony_exposed_range(sim,boss)
    assert(range>=boss.r+sim:body_radius()*.75+24 and range<=boss.r+123,
        "Exposed-boss orbit must avoid contact and permit clone hits")
    assert(range<colony_attack_range(sim,boss),"Exposed orbit should provide more clone contact")
    print("MICROGEN MG17 RECOVERY PILOT READY shelter=1 hysteresis=1 no_free_heal=1 orbit=1")
end

local function validate_mg17_engagement_pilot()
    local sim=Simulation.new(147,nil,nil,"colony",{form="colony",branch="colony",seed=147})
    local p=sim.player
    local enemy={kind="boss",pos={x=p.x+220,y=p.y},r=140}
    sim.world.colonies={{pos=p}}
    local original=sim.world.walkable
    sim.world.walkable=function() return true end
    local q=assert(late_boss_orbit_point(sim,enemy,220,26))
    assert(not sim:_safe_zone(q) and math.abs(distance(q,enemy.pos)-220)<1e-6,
        "Boss engagement must select a walkable attack orbit outside shelters")
    sim.world.walkable=function() return false end
    assert(not late_boss_orbit_point(sim,enemy,220,26),"No valid orbit must fall back to ordinary navigation")
    sim.world.walkable=original
    print("MICROGEN MG17 ENGAGEMENT PILOT READY outside_shelter=1 orbit=1 fallback=1")
end

local function validate_colony_combat_pilot()
    local sim=Simulation.new(147,nil,nil,"colony",{form="colony",branch="colony",seed=147})
    local radius=sim:body_radius()
    local target={id=9901,kind="hostile",r=radius*1.25,pos={x=sim.player.x+500,y=sim.player.y},hp=100,max_hp=100}
    local giant={id=9902,kind="hostile",r=radius*1.8,pos={x=sim.player.x+900,y=sim.player.y},hp=100,max_hp=100}
    sim.enemies={target,giant}
    -- Изолируем боевой сценарий от случайной ДНК стартовой карты.
    -- Приоритет ресурсов проверяется отдельно ниже.
    sim.pickups={}
    assert(colony_attack_target(sim)==target,"Colony pilot must select a target that clones can damage")
    local range=colony_attack_range(sim,target)
    assert(range>=target.r+radius*.75+34,"Colony copies must attack outside body collision range")
    assert(range-105<=target.r+18,"Colony copies must reach the selected target from their orbit")
    local dx,dy=colony_direction(sim,1)
    assert(dx>0 and dx*dx+dy*dy>.5,"Colony pilot must approach a distant clone target")
    sim.enemies={giant}
    assert(not colony_attack_target(sim),"Colony pilot must not chase a giant that clones cannot damage")
    local flee_x,flee_y=colony_direction(sim,1)
    assert(flee_x and flee_x<0 and flee_x*flee_x+flee_y*flee_y>.5,
        "Colony pilot must evade a giant when no clone-attack target exists")
    sim.hp=sim.max_hp*.5
    sim.enemies={target}
    sim.pickups={{type="heal",captured=false,pos={x=sim.player.x-120,y=sim.player.y}}}
    local heal_x,heal_y=colony_direction(sim,2)
    assert(heal_x<0 and heal_x*heal_x+heal_y*heal_y>.5,
        "Colony pilot must prioritize nearby healing at critical health over combat")
    sim.pickups[#sim.pickups+1]={type="dna",captured=false,pos={x=sim.player.x+60,y=sim.player.y}}
    sim.level=2
    heal_x,heal_y=colony_direction(sim,3)
    assert(heal_x<0,"Critical healing must take priority over closer DNA")
    sim.hp=sim.max_hp
    sim.pickups={{type="dna",captured=false,pos={x=sim.player.x-120,y=sim.player.y}}}
    local dna_x,dna_y=colony_direction(sim,4)
    assert(dna_x<0 and dna_x*dna_x+dna_y*dna_y>.5,
        "Early colony must collect nearby DNA instead of chasing a distant enemy")
    sim.pickups={}
    local prey=assert(sim:spawn_enemy({x=sim.player.x-120,y=sim.player.y},"prey"))
    prey.r=radius*.5
    sim.enemies={target,prey}
    assert(sim:_can_be_absorbed(prey,radius),"Prey fixture must be edible")
    local prey_x,prey_y=colony_direction(sim,5)
    assert(prey_x<0 and prey_x*prey_x+prey_y*prey_y>.5,
        "Colony pilot must absorb safe nearby prey instead of orbiting a distant target")
    print("MICROGEN COLONY COMBAT PILOT READY")
end

local function validate_toxic_combat_pilot()
    local sim=Simulation.new(147,nil,nil,"toxic",{form="toxic",branch="toxic",seed=147})
    local radius=sim:body_radius()
    local target=assert(sim:spawn_enemy({x=sim.player.x+40,y=sim.player.y},"hunter"))
    target.r=radius*.8
    target.hp=target.max_hp*.4
    sim.enemies={target}
    assert(sim:interaction(target).eligible,"Toxic pilot fixture must be a valid small enemy")
    local x,y=direction(sim,1)
    assert(x<0 and x*x+y*y>.5,
        "Toxic pilot must retreat when a target enters the acid aura's safe orbit")
    target.pos={x=sim.player.x+220,y=sim.player.y}
    x,y=direction(sim,2)
    assert(x>0 and x*x+y*y>.5,
        "Toxic pilot must approach a distant target while preserving acid range")
    print("MICROGEN TOXIC COMBAT PILOT READY")
end

local function validate_progression_pilot()
    for _,seed in ipairs(SPECIALIZATION_SEEDS) do
        local sim=Simulation.new(seed,nil,nil,"colony",{form="colony",branch="colony",seed=seed})
        local p=sim.player
        for _,nest in ipairs(sim.world.nests) do
            assert(route_waypoint(sim.world,p,nest.pos,14,{}),"No walkable route to nest")
        end
        assert(route_waypoint(sim.world,p,sim.world.boss_pos,14,{}),"No walkable route to boss")
        local goal,enemy,kind=progression_target(sim)
        assert(goal and not enemy and kind=="supply_dna","Progression pilot must collect early DNA before the first nest")
        sim.level=5
        goal,enemy,kind=progression_target(sim)
        assert(goal and not enemy and kind=="nest","Progression pilot must return to nest objectives after early growth")
    end
    print("MICROGEN OBJECTIVE PILOT READY")
end

-- Катаклизм применяется на входе врагов в фактический радиус поля,
-- а не после того, как они подошли вплотную к организму.
local function ability_trigger_radius(sim)
    local ability=sim:form_ability()
    if ability.id~="toxic_cataclysm" then return 115 end
    local rank=sim.build:rank("acid")
    local radius=(75+rank*9)*sim.build:specialization_value("acid","radius_mult")*sim:ability_scale()
    local charges=sim:vacuole_charge_count()
    local cfg=Catalog.SIGNATURE_ORGANS.osmotic_vacuole
    local field_radius=radius*(ability.radius_multiplier or 1)*(1+charges*(cfg.radius_per_charge or 0))
    return field_radius*sim.build:specialization_value("osmotic_vacuole","field_radius_mult",1)
end

local function validate_objective_combat_range()
    for _,scenario in ipairs(EVOLUTION_SCENARIOS) do
        local sim=Simulation.new(147,nil,nil,scenario.form,
            {form=scenario.form,branch=scenario.form,seed=147})
        for id,rank in pairs(scenario.seed_organs or {}) do sim.build.organs[id]=rank end
        for id,rank in pairs(scenario.seed_adaptations or {}) do sim.build.adaptations[id]=rank end
        sim.build._synergy_signature=nil
        assert(sim.build:evolve(Catalog.signature_organ(scenario.form)),
            "Combat-range fixture must reach its form evolution: "..scenario.form)
        local boss={kind="boss",r=140,pos={x=sim.player.x+140,y=sim.player.y}}
        local range=objective_attack_range(sim,boss)
        local damage_contact=boss.r+sim:body_radius()*.75
        assert(range>=damage_contact+34,
            "Objective pilot must remain outside actual collision damage range: "..scenario.form)
        if scenario.form=="predator" then
            assert(range<boss.r+sim:body_radius()*1.18+64,
                "Predator dash must still reach the boss from its safe ring")
        elseif scenario.form=="toxic" then
            assert(range<ability_trigger_radius(sim)+boss.r*.5,
                "Toxic field must reach the boss from its safe ring")
        elseif scenario.form=="colony" then
            assert(range-105<boss.r+18,
                "Colony copies must reach the boss from their safe ring")
        end
    end
    print("MICROGEN OBJECTIVE COMBAT RANGE READY")
end

-- Регенерация главного босса ограничена отдельно от обычных амёб:
-- снижение не должно случайно ослабить весь набор противников.
local function validate_boss_regeneration()
    local sim=Simulation.new(147,nil,nil,"colony",{form="colony",branch="colony",seed=147})
    assert(type(sim._update_enemy_status)=="function",
        "Combat status update must be available for regeneration checks")
    local function regenerated_hp(kind)
        local enemy={kind=kind,r=40,hp=500,max_hp=1000,traits={"regen"},infect=0,
            slow=0,rupture_slow=0,grasp=0,crown_time=0,enzyme_time=0,tissue_budget=0}
        sim:_update_enemy_status(enemy,1,sim:body_radius())
        return enemy.hp
    end
    local boss_hp=regenerated_hp("boss")
    local common_hp=regenerated_hp("common")
    assert(math.abs(boss_hp-506)<0.001,
        "Boss regeneration must remain at 0.6% max HP per second")
    assert(math.abs(common_hp-512)<0.001,
        "Common amoeba regeneration must remain at 1.2% max HP per second")
    print("MICROGEN BOSS REGENERATION BALANCE READY")
end

-- Катаклизм не должен тратить перезарядку на безвредную добычу или уже
-- захваченную цель: способность предназначена для сдерживания угроз.
local function toxic_ability_target(sim)
    return sim:_nearest(ability_trigger_radius(sim), function(enemy)
        return enemy.kind ~= "prey" and not sim:_is_engulfing(enemy)
    end)
end

-- Измеряем ресурсы с карты отдельно от опыта за врагов,
-- регенерации и покупок. Счётчики существуют только в smoke test.
local function install_pickup_metrics(sim)
    local metrics={dna=0,dna_xp=0,early_dna=0,heal=0,heal_hp=0}
    local collecting=false
    local collect,gain_xp,heal_pickup=sim._collect,sim.gain_xp,sim._heal_pickup
    sim._collect=function(self,dt)
        collecting=true
        collect(self,dt)
        collecting=false
    end
    sim.gain_xp=function(self,amount)
        gain_xp(self,amount)
        if collecting then
            metrics.dna=metrics.dna+1
            metrics.dna_xp=metrics.dna_xp+amount
            if self.elapsed<=120 then metrics.early_dna=metrics.early_dna+1 end
        end
    end
    sim._heal_pickup=function(self,amount)
        local before=self.hp
        heal_pickup(self,amount)
        if collecting and self.hp>before then
            metrics.heal=metrics.heal+1
            metrics.heal_hp=metrics.heal_hp+self.hp-before
        end
    end
    return metrics
end

local function validate_pickup_metrics()
    local sim=Simulation.new(147,nil,nil,"colony",{form="colony",branch="colony",seed=147})
    local metrics=install_pickup_metrics(sim)
    sim.hp=sim.max_hp*.5
    sim:gain_xp(1)
    sim:_heal_pickup(1)
    assert(metrics.dna==0 and metrics.heal==0,"Non-pickup XP and healing must not count")
    local function pickup(kind,amount)
        return {type=kind,amount=amount,pos={x=sim.player.x,y=sim.player.y},
            captured=true,internal=true,entry_angle=0,progress=.9,duration=.5}
    end
    sim.pickups={pickup("dna",3),pickup("heal",10)}
    local hp_before=sim.hp
    sim:_collect(.1)
    assert(#sim.pickups==0 and metrics.dna==1 and metrics.dna_xp==3 and metrics.early_dna==1,
        "Collected DNA must count exactly once and as early growth")
    assert(metrics.heal==1 and metrics.heal_hp>0 and math.abs(metrics.heal_hp-(sim.hp-hp_before))<.00001,
        "Pickup healing must report actual restored HP")
    sim:_collect(.1)
    assert(metrics.dna==1 and metrics.heal==1,"Collected pickups must not count twice")
    sim.elapsed=121
    sim.pickups={pickup("dna",2)}
    sim:_collect(.1)
    assert(metrics.dna==2 and metrics.dna_xp==5 and metrics.early_dna==1,
        "Late DNA must not count as early growth")
    print("MICROGEN PICKUP METRICS READY")
end

local function run(seed, scenario, horizon_seconds)
    horizon_seconds = horizon_seconds or HORIZON_SECONDS
    local branch, starter = scenario.form, scenario.starter
    local unlocked=Catalog.base_unlocked()
    local signature=Catalog.signature_organ(branch)
    if not Util.index(unlocked,signature) then unlocked[#unlocked+1]=signature end
    for id in pairs(scenario.seed_organs or {}) do
        if not Util.index(unlocked,id) then unlocked[#unlocked+1]=id end
    end
    local sim = Simulation.new(seed, unlocked, nil, branch, {form = branch, branch = branch, seed = seed, imprint = signature},scenario.legacy_world)
    -- Историческая матрица проверяет прежнюю одноразовую защиту только
    -- в контрольной симуляции. Все обычные забеги используют MG-80.
    if scenario.historical_barrier then
        local hurt=sim.hurt_player
        sim.hurt_player=function(self,...)
            local before=self.barrier_fraction or 1
            hurt(self,...)
            if (self.barrier_fraction or 1)<before then
                self.barrier_fraction=0
                self.cooldowns.barrier=8
            end
        end
    end
    local initial_world_seed=sim.world.seed_value
    -- Считаем те же уникальные события, которые GUI зачисляет в профиль.
    -- Не добавляем наград и не меняем порядок событий симуляции.
    local core_tokens,core_events={},0
    local original_event=sim._event
    sim._event=function(self,kind,entry)
        if kind=="core" and entry.token and not core_tokens[entry.token] then
            core_tokens[entry.token]=true
            core_events=core_events+entry.amount
        end
        return original_event(self,kind,entry)
    end
    local start_stage=scenario.start_stage or 1
    local target_stage=start_stage+1
    if scenario.start_stage then
        -- Изолированная диагностическая фикстура позднего уровня, не новый старт игры.
        if scenario.enter_late_stage then
            -- Подготовленная фикстура уровня, но мир/экосистема/ресурсы
            -- создаются штатным переходом, а не переименованием первой стадии.
            sim.stage_index=start_stage-1
            sim.level=scenario.start_level or 41
            sim.elapsed=scenario.start_elapsed or 600
            sim.stage_transition=true
            sim.pending_stage_seed=seed
            assert(sim:enter_next_stage(),"Late fixture must use stage transition")
            assert(sim.stage_index==start_stage and sim.world.seed_value==seed
                and #sim.enemies==0 and sim.minibosses_spawned==0 and sim.minibosses_defeated==0
                and not sim.boss_spawned and not sim.stage_transition)
            for _,nest in ipairs(sim.world.nests) do assert(not nest.used) end
            initial_world_seed=sim.world.seed_value
        else
            sim.stage_index=start_stage
            sim.level=scenario.start_level or 41
        end
    end
    local initial_elapsed=sim.elapsed
    assert(sim.build:rank(starter) == 1, "Balance run must start with its form's organ")
    assert(sim.build:rank(signature) > 0, "Balance run must equip its form signature organ")
    for id,rank in pairs(scenario.seed_organs or {}) do sim.build.organs[id]=rank end
    for id,rank in pairs(scenario.seed_adaptations or {}) do sim.build.adaptations[id]=rank end
    if scenario.seed_marked_target then
        -- Изолируем сценарий от случайного выбора другой цели: все исходные
        -- противники остаются в симуляции, но находятся за радиусом поиска.
        -- Единственная доступная цель раннего ферментативного удара — раненная
        -- добыча в радиусе хеморецептора; сама атака и продление идут штатно.
        for index,enemy in ipairs(sim.enemies) do
            enemy.pos={x=sim.player.x+700+index*40,y=sim.player.y+700}
        end
        local target=assert(sim:spawn_enemy({x=sim.player.x+90,y=sim.player.y},"hunter"))
        target.hp=target.max_hp*.5
    end
    sim.build._synergy_signature=nil
    if scenario.evolve then assert(sim.build:evolve(signature),"Advanced evolution fixture must meet its requirements") end
    if scenario.block_evolution then sim.build.evolution_candidates=function() return {} end end
    if scenario.signature_specialization then
        local choices=Catalog.SPECIALIZATIONS[signature] or {}
        local selected=assert(choices[scenario.signature_specialization],"Unknown signature specialization")
        assert(sim.build:stored_rank(signature)>=6,"Specialization fixture requires maximum rank")
        sim.build.specializations[signature]=selected.id
    end
    local start_signature_specialization=sim.build.specializations[signature] or ""
    local start_cells=sim.build:used_organ_cells()
    local start_capacity=sim.build.organ_capacity
    local start_synergies=sim.build:active_synergies()
    local start_colony_inputs={
        division=sim.build:stored_rank("division"),
        synaptic=sim.build:stored_rank("synaptic_node"),
        barrier=sim.build:stored_rank("barrier"),barrier_capacity=sim:barrier_capacity(),
        armor=sim.build.adaptations.armor or 0,
        regen=sim.build.adaptations.regen or 0,
        synergies=table.concat(start_synergies,","),
        evolved=sim.build:evolved(signature),
    }
    for _,id in ipairs(scenario.expected_synergies or {}) do
        assert(Util.index(sim.build:active_synergies(),id),"Hybrid fixture must activate "..id)
    end
    if scenario.disabled_synergy then
        local active_synergies=sim.build.active_synergies
        sim.build.active_synergies=function(self)
            local active,filtered=active_synergies(self),{}
            for _,id in ipairs(active) do if id~=scenario.disabled_synergy then filtered[#filtered+1]=id end end
            return filtered
        end
        assert(not Util.index(sim.build:active_synergies(),scenario.disabled_synergy),
            "Hybrid control must actually disable "..scenario.disabled_synergy)
    end
    local pickups=install_pickup_metrics(sim)
    local synergy_triggers={acid_bite=0,enzyme_target=0,shared_shell=0}
    local track_acid=Util.index(scenario.expected_synergies or {},"acid_bite")~=nil or scenario.disabled_synergy=="acid_bite"
    local track_enzyme=Util.index(scenario.expected_synergies or {},"enzyme_target")~=nil or scenario.disabled_synergy=="enzyme_target"
    local track_shell=Util.index(scenario.expected_synergies or {},"shared_shell")~=nil or scenario.disabled_synergy=="shared_shell"
    if track_acid then
        local original=sim._acid_bite_refund
        sim._acid_bite_refund=function(self)
            local before=self.cooldowns.special_attack or 0
            original(self)
            if (self.cooldowns.special_attack or 0)<before then synergy_triggers.acid_bite=synergy_triggers.acid_bite+1 end
        end
    end
    if track_enzyme then
        local original=sim._apply_enzymes
        sim._apply_enzymes=function(self,enemy,duration)
            local active=Util.index(self.build:active_synergies(),"enzyme_target")~=nil
            local marked=self:is_chemoreceptor_marked(enemy)
            local before=enemy.enzyme_time or 0
            original(self,enemy,duration)
            if active and marked and (enemy.enzyme_time or 0)>before then
                synergy_triggers.enzyme_target=synergy_triggers.enzyme_target+1
            end
        end
    end
    if track_shell then
        local original=sim.barrier_capacity
        sim.barrier_capacity=function(self)
            local capacity=original(self)
            if capacity>0 and Util.index(self.build:active_synergies(),"shared_shell") then
                synergy_triggers.shared_shell=synergy_triggers.shared_shell+1
            end
            return capacity
        end
    end
    -- Считаем успешные активации, а не попытки нажатия.
    local attack_uses,defense_uses=0,0
    local activate_attack,activate_defense=sim.activate_form_ability,sim.activate_form_defense
    sim.activate_form_ability=function(self,...)
        local used=activate_attack(self,...)
        if used then attack_uses=attack_uses+1 end
        return used
    end
    sim.activate_form_defense=function(self,...)
        local used=activate_defense(self,...)
        if used then defense_uses=defense_uses+1 end
        return used
    end
    local max_enemies, max_fields, max_remains = 0, 0, 0
    local steps, first_hit = 0, nil
    local toxin_sources = {}
    local contact_damage, contact_hits = 0, 0
    local clone_damage,clone_hits,clone_swarm_damage,clone_swarm_hits=0,0,0,0
    if branch=="colony" then
        local original_clone_hit=sim._synaptic_hit
        sim._synaptic_hit=function(self,enemy,amount,index)
            local swarm=(self.cooldowns.colony_swarm_active or 0)>0
            local dealt=original_clone_hit(self,enemy,amount,index)
            if dealt>0 then
                clone_damage,clone_hits=clone_damage+dealt,clone_hits+1
                if swarm then clone_swarm_damage,clone_swarm_hits=clone_swarm_damage+dealt,clone_swarm_hits+1 end
            end
            return dealt
        end
    end
    local boss_contact_damage,miniboss_contact_damage=0,0
    local original_hurt = sim.hurt_player
    sim.hurt_player = function(self, amount, source)
        local health_before = self.hp
        original_hurt(self, amount, source)
        local dealt = health_before - self.hp
        if dealt > 0 and source and source.kind == "collision" then
            contact_damage, contact_hits = contact_damage + dealt, contact_hits + 1
            if source.enemy and source.enemy.kind=="boss" then boss_contact_damage=boss_contact_damage+dealt end
            if source.enemy and source.enemy.kind=="miniboss" then miniboss_contact_damage=miniboss_contact_damage+dealt end
        end
        if dealt > 0 and source and source.kind == "toxin" then
            local id = tostring(source.id or 0)
            local entry = toxin_sources[id]
            if not entry then
                entry = { id = id, name = source.name or "Источник неизвестен", damage = 0, hits = 0, first = self.elapsed }
                toxin_sources[id] = entry
            end
            entry.damage, entry.hits, entry.last = entry.damage + dealt, entry.hits + 1, self.elapsed
        end
    end

    local pilot_cache={late_predictive=scenario.late_predictive==true,late_recovery=scenario.late_recovery==true,
        late_engage=scenario.late_engage==true,
        early_regen_engage=scenario.progression==true and not scenario.legacy_world
            and not scenario.historical_progression}
    local route_diagnostics={no_goal_ticks=0,route_fallbacks=0}
    local nests_seen,minibosses,boss_damage,exposed_damage,boss_hp_remaining=0,0,0,0,0
    local minibosses_spawned,boss_spawned=0,false
    local boss_healing,boss_regen=0,false
    local max_boss_phase=0
    local closest_boss_distance, boss_charge_ticks, boss_exposed_ticks=math.huge,0,0
    local boss_ticks,boss_safe_ticks,boss_exposed_reach_ticks,boss_blocked_hits,boss_attempts=0,0,0,0,0
    if scenario.progression then
        local original_status=sim._update_enemy_status
        sim._update_enemy_status=function(self,enemy,dt,radius)
            local hp_before=enemy.hp
            original_status(self,enemy,dt,radius)
            if enemy.kind=="boss" then
                if Util.index(enemy.traits or {},"regen") then boss_regen=true end
                boss_healing=boss_healing+math.max(0,enemy.hp-hp_before)
            end
        end
        local original_hit=sim.hit_enemy
        sim.hit_enemy=function(self,enemy,...)
            local exposed=(enemy.boss_exposed or 0)>0
            local dealt=original_hit(self,enemy,...)
            if enemy.kind=="boss" then
                boss_attempts=boss_attempts+1
                if dealt<=0 then boss_blocked_hits=boss_blocked_hits+1 end
                boss_damage=boss_damage+dealt
                if exposed then exposed_damage=exposed_damage+dealt end
                boss_hp_remaining=math.max(0,enemy.hp)
            end
            return dealt
        end
    end
    for tick = 1, horizon_seconds * 60 do
        if sim.outcome ~= "" or (scenario.progression and sim.stage_index>=target_stage) then break end
        settle_stage(sim)
        settle_levels(sim)
        settle_rewards(sim)

        local move_x, move_y
        if scenario.progression then move_x,move_y=progression_direction(sim,tick,pilot_cache,route_diagnostics)
        else move_x,move_y=direction(sim,tick) end
        local health_before = sim.hp
        if scenario.use_ability ~= false and sim:form_ability_ready() and tick % 30 == 0 then
            local _,elite=progression_target(sim)
            if branch=="predator" then
                local target=sim:_nearest(110,function(e) return not e.captured and sim:_can_be_absorbed(e) end)
                if scenario.progression and elite and distance(sim.player,elite.pos)<sim:body_radius()+elite.r+64
                    and (elite.kind~="boss" or (elite.boss_exposed or 0)>0) then target=elite end
                if target then sim:activate_form_ability(target.pos.x-sim.player.x,target.pos.y-sim.player.y) end
            elseif branch=="toxic" then
                local target=toxic_ability_target(sim)
                if scenario.progression and elite then
                    local range=ability_trigger_radius(sim)+elite.r*.5
                    if distance(sim.player,elite.pos)<=range
                        and (elite.kind~="boss" or (elite.boss_exposed or 0)>0 or (elite.boss_windup or 0)>0) then
                        target=elite
                    end
                end
                if target then sim:activate_form_ability() end
            else
                local target=scenario.progression and elite or colony_attack_target(sim)
                local use=false
                if target then
                    local d=distance(sim.player,target.pos)
                    local reach=105+target.r+18
                    local safe=target.r+sim:body_radius()*.75+12
                    use=d<=reach and d>=safe
                        and (target.kind~="boss" or (target.boss_exposed or 0)>0 or (target.boss_windup or 0)>0)
                end
                if use then sim:activate_form_ability() end
            end
        end
        -- Колониальный бастион включается до опасного контакта с элитой.
        local _,objective_elite=progression_target(sim)
        local defense_threshold=branch=="colony" and .95 or .90
        local boss_windup= scenario.progression and objective_elite and objective_elite.kind=="boss"
            and (objective_elite.boss_windup or 0)>0
        local defensive_window=scenario.progression and branch=="colony" and boss_windup
            and distance(sim.player,objective_elite.pos)<520
        if scenario.use_defense ~= false and sim:form_defense_ready()
            and (sim.hp<=sim.max_hp*defense_threshold or defensive_window) and tick%30==0 then
            sim:activate_form_defense()
        end
        sim:step(STEP, move_x, move_y)
        if scenario.progression then
            local visited=0
            for _,nest in ipairs(sim.world.nests) do if nest.used then visited=visited+1 end end
            nests_seen=math.max(nests_seen,visited)
            minibosses=math.max(minibosses,sim.minibosses_defeated)
            minibosses_spawned=math.max(minibosses_spawned,sim.minibosses_spawned or 0)
            boss_spawned=boss_spawned or sim.boss_spawned
            for _,enemy in ipairs(sim.enemies) do
                if enemy.kind=="boss" then
                    boss_hp_remaining=enemy.hp
                    max_boss_phase=math.max(max_boss_phase,enemy.boss_phase or 0)
                    closest_boss_distance=math.min(closest_boss_distance,distance(sim.player,enemy.pos))
                    if (enemy.boss_windup or 0)>0 then boss_charge_ticks=boss_charge_ticks+1 end
                    if (enemy.boss_exposed or 0)>0 then boss_exposed_ticks=boss_exposed_ticks+1 end
                    if scenario.enter_late_stage then
                        boss_ticks=boss_ticks+1
                        if sim:_safe_zone(sim.player) then boss_safe_ticks=boss_safe_ticks+1 end
                        if branch=="colony" and (enemy.boss_exposed or 0)>0 then
                            for _,pos in ipairs(sim:clone_positions()) do
                                if distance(pos,enemy.pos)<enemy.r+18 then
                                    boss_exposed_reach_ticks=boss_exposed_reach_ticks+1
                                    break
                                end
                            end
                        end
                    end
                    if Util.index(enemy.traits or {},"regen") then boss_regen=true end
                end
            end
        end
        if not first_hit and sim.hp < health_before then
            local hit = sim.last_damage
            if hit then first_hit = string.format("%.1f/%s/%s", hit.time, hit.kind, hit.name) end
        end
        settle_levels(sim)
        settle_rewards(sim)
        settle_stage(sim)
        sim.feedback = {}

        steps = tick
        max_enemies = math.max(max_enemies, #sim.enemies)
        max_fields = math.max(max_fields, #sim.fields)
        max_remains = math.max(max_remains, #sim.remains)

        assert(finite(sim.elapsed) and finite(sim.hp) and finite(sim.player.x) and finite(sim.player.y),
            "Balance run produced a non-finite simulation value")
        assert(#sim.enemies <= Simulation.ENEMY_CAP, "Balance run exceeded the enemy cap")
        assert(#sim.fields <= 80, "Balance run exceeded the field cap")
        assert(#sim.remains <= 96, "Balance run exceeded the remains cap")
    end

    assert(finite(sim.elapsed) and finite(sim.build.biomass) and finite(sim.kills) and finite(sim.absorbed)
        and finite(sim.combat_stats.damage_dealt) and finite(sim.combat_stats.damage_taken)
        and finite(sim.combat_stats.blocked) and finite(sim.combat_stats.healed),
        "Balance run ended with invalid summary values")
    local history = sim.combat_stats.history
    local last_hit = history[#history]
    local cause = last_hit and string.format("%s/%s/%.1f", last_hit.kind, last_hit.name, last_hit.amount) or "none"
    local sources = {}
    for _, entry in pairs(sim.combat_stats.sources) do
        if entry.damage > 0 then sources[#sources + 1] = entry end
    end
    table.sort(sources, function(a, b)
        if a.damage == b.damage then return a.name < b.name end
        return a.damage > b.damage
    end)
    local source_labels = {}
    for index = 1, math.min(3, #sources) do
        local entry = sources[index]
        source_labels[index] = string.format("%s/%s=%.1f(%d)", entry.kind, entry.name, entry.damage, entry.hits)
    end
    local source_summary = #source_labels > 0 and table.concat(source_labels, ";") or "none"
    local fatal_hit=sim.outcome=="death" and sim.last_damage or nil
    local death_source=fatal_hit and string.format("%s/%s",fatal_hit.kind or "unknown",
        fatal_hit.name or "Неизвестный источник") or "none"
    local death_damage=fatal_hit and fatal_hit.amount or 0
    if sim.outcome=="death" then
        assert(fatal_hit and death_source~="none","A death result must identify its final damaging source")
    end
    local active_synergies=sim.build:active_synergies()
    local active_synergy_text=#active_synergies>0 and table.concat(active_synergies,",") or "none"
    local toxin_labels = {}
    for _, entry in pairs(toxin_sources) do toxin_labels[#toxin_labels + 1] = entry end
    table.sort(toxin_labels, function(a, b)
        if a.damage == b.damage then return a.id < b.id end
        return a.damage > b.damage
    end)
    local toxin_summary = {}
    for index = 1, math.min(4, #toxin_labels) do
        local entry = toxin_labels[index]
        toxin_summary[index] = string.format("%s/%s=%.1f(%d)@%.1f-%.1f", entry.id, entry.name,
            entry.damage, entry.hits, entry.first, entry.last or entry.first)
    end
    local toxin_source_summary = #toxin_summary > 0 and table.concat(toxin_summary, ";") or "none"
    local boss_active_at_stop=sim.boss_spawned and boss_hp_remaining>0
    local stop_reason
    if sim.stage_index>=target_stage then
        stop_reason="stage"..target_stage.."_reached"
    elseif sim.outcome=="death" then
        stop_reason=boss_active_at_stop and "death_at_boss" or "death_before_boss"
    elseif sim.outcome=="" then
        stop_reason=boss_active_at_stop and "timeout_at_boss" or "timeout_before_boss"
    else
        stop_reason="outcome_"..sim.outcome
    end
    assert(scenario.use_ability~=false or attack_uses==0,"Attack-disabled control activated an attack")
    assert(scenario.use_defense~=false or defense_uses==0,"Defense-disabled control activated a defense")
    for _,id in ipairs(scenario.expected_synergies or {}) do
        assert(synergy_triggers[id]>0,"Expected synergy produced no real combat trigger: "..id)
    end
    if scenario.disabled_synergy then
        assert(synergy_triggers[scenario.disabled_synergy]==0,
            "Disabled synergy unexpectedly affected combat: "..scenario.disabled_synergy)
    end
    if scenario.progression and not scenario.repeat_run and not scenario.start_stage then
        print(string.format("MICROGEN OBJECTIVE RESULT form=%s seed=%d build=%s nests=%d minibosses=%d boss_damage=%.1f boss_hp=%.1f boss_healing=%.1f boss_regen=%d exposed_damage=%.1f boss_contact=%.1f miniboss_contact=%.1f clone_damage=%.1f clone_hits=%d swarm_damage=%.1f swarm_hits=%d reached_two=%d seconds=%.1f contact_damage=%.1f contact_hits=%d attack_uses=%d defense_uses=%d dna_pickups=%d dna_xp=%.1f early_dna=%d heal_pickups=%d pickup_heal_hp=%.1f biomass=%.1f losses=%d stage=%d level=%d kills=%d absorbed=%d damage_taken=%.1f outcome=%s",
            branch,seed,scenario.evolve and "evolved" or "base",nests_seen,minibosses,boss_damage,boss_hp_remaining,boss_healing,boss_regen and 1 or 0,
            exposed_damage,boss_contact_damage,miniboss_contact_damage,clone_damage,clone_hits,clone_swarm_damage,clone_swarm_hits,
            sim.stage_index>=2 and 1 or 0,sim.elapsed,contact_damage,contact_hits,attack_uses,defense_uses,
            pickups.dna,pickups.dna_xp,pickups.early_dna,pickups.heal,pickups.heal_hp,sim.build.biomass,
            sim.outcome=="death" and 1 or 0,sim.stage_index,sim.level,sim.kills,sim.absorbed or 0,sim.combat_stats.damage_taken,
            sim.stage_index>=2 and "stage2" or (sim.outcome=="" and "timeout" or sim.outcome)))
    end
    if scenario.progression and not scenario.repeat_run and not scenario.evolve and not scenario.start_stage
        and not scenario.colony_evolution_diagnostic then
        print(string.format("MICROGEN ENCOUNTER RESULT form=%s seed=%d nests=%d minibosses_defeated=%d minibosses_spawned=%d boss_spawned=%d boss_hp_remaining=%.1f stop_reason=%s no_goal_ticks=%d route_fallbacks=%d",
            branch,seed,nests_seen,minibosses,minibosses_spawned,boss_spawned and 1 or 0,
            boss_hp_remaining,stop_reason,route_diagnostics.no_goal_ticks,route_diagnostics.route_fallbacks))
    end
    local marker=scenario.run_marker or "MICROGEN BALANCE RUN"
    print(string.format(
        "%s seed=%d branch=%s starter=%s signature=%s signature_rank=%d scenario=%s pilot=%s seconds=%.1f stage=%d level=%d kills=%d absorbed=%d hp=%.1f damage_dealt=%.1f damage_taken=%.1f contact_damage=%.1f contact_hits=%d clone_damage=%.1f clone_hits=%d swarm_damage=%.1f swarm_hits=%d damage_blocked=%.1f healed=%.1f attack_uses=%d defense_uses=%d first_hit=%s last_hit=%s damage_sources=%s toxin_sources=%s outcome=%s steps=%d peak_enemies=%d peak_fields=%d peak_remains=%d synergy_triggers=acid:%d,enzyme:%d,shell:%d dna_pickups=%d dna_xp=%.1f early_dna=%d heal_pickups=%d pickup_heal_hp=%.1f",
        marker,seed,branch,starter,signature,sim.build:rank(signature),scenario.name or "base",scenario.progression and "objective" or "kite",sim.elapsed,sim.stage_index,sim.level,sim.kills,
        sim.absorbed or 0,sim.hp,sim.combat_stats.damage_dealt,sim.combat_stats.damage_taken,contact_damage,contact_hits,
        clone_damage,clone_hits,clone_swarm_damage,clone_swarm_hits,
        sim.combat_stats.blocked,sim.combat_stats.healed,attack_uses,defense_uses,first_hit or "none",cause,source_summary,toxin_source_summary,
        sim.outcome=="" and "alive" or sim.outcome,steps,max_enemies,max_fields,max_remains,
        synergy_triggers.acid_bite,synergy_triggers.enzyme_target,synergy_triggers.shared_shell,
        pickups.dna,pickups.dna_xp,pickups.early_dna,pickups.heal,pickups.heal_hp))
    local finish_cores=sim.outcome=="victory" and 2 or (sim.outcome=="death" and sim.elapsed>=60 and 1 or 0)
    return {duration=sim.elapsed-initial_elapsed,core_events=core_events,finish_cores=finish_cores,earned_cores=core_events+finish_cores,
        alive=sim.outcome=="",losses=sim.outcome=="death" and 1 or 0,seconds=sim.elapsed,hp=sim.hp,
        level=sim.level,kills=sim.kills,absorbed=sim.absorbed or 0,stage=sim.stage_index,biomass=sim.build.biomass,
        dna_pickups=pickups.dna,dna_xp=pickups.dna_xp,early_dna=pickups.early_dna,
        heal_pickups=pickups.heal,pickup_heal_hp=pickups.heal_hp,damage_dealt=sim.combat_stats.damage_dealt,
        damage_taken=sim.combat_stats.damage_taken,contact_damage=contact_damage,contact_hits=contact_hits,
        clone_damage=clone_damage,clone_hits=clone_hits,clone_swarm_damage=clone_swarm_damage,clone_swarm_hits=clone_swarm_hits,
        blocked=sim.combat_stats.blocked,healed=sim.combat_stats.healed,
        attack_uses=attack_uses,defense_uses=defense_uses,synergy_triggers=synergy_triggers,
        boss_damage=boss_damage,boss_healing=boss_healing,boss_regen=boss_regen,
        boss_contact_damage=boss_contact_damage,miniboss_contact_damage=miniboss_contact_damage,
        nests_seen=nests_seen,minibosses=minibosses,minibosses_spawned=minibosses_spawned,
        boss_spawned=boss_spawned,boss_hp_remaining=boss_hp_remaining,max_boss_phase=max_boss_phase,
        closest_boss_distance=closest_boss_distance==math.huge and -1 or closest_boss_distance,
        boss_charge_ticks=boss_charge_ticks,boss_exposed_ticks=boss_exposed_ticks,
        boss_ticks=boss_ticks,boss_safe_ticks=boss_safe_ticks,boss_exposed_reach_ticks=boss_exposed_reach_ticks,
        boss_attempts=boss_attempts,boss_blocked_hits=boss_blocked_hits,
        stop_reason=stop_reason,no_goal_ticks=route_diagnostics.no_goal_ticks,
        route_fallbacks=route_diagnostics.route_fallbacks,
        seed=seed,world_seed=initial_world_seed,outcome=sim.outcome=="" and "alive" or sim.outcome,
        death_source=death_source,death_damage=death_damage,first_hit=first_hit or "none",
        damage_sources=source_summary,toxin_sources=toxin_source_summary,
        active_synergies=active_synergy_text,evolved=sim.build:evolved(signature),
        max_hp=sim.max_hp,clone_count=branch=="colony" and #sim:clone_positions() or 0,
        start_division=start_colony_inputs.division,start_synaptic=start_colony_inputs.synaptic,
        start_barrier=start_colony_inputs.barrier,start_barrier_capacity=start_colony_inputs.barrier_capacity,
        start_armor=start_colony_inputs.armor,
        start_regen=start_colony_inputs.regen,start_synergies=start_colony_inputs.synergies,
        start_evolved=start_colony_inputs.evolved,start_signature_specialization=start_signature_specialization,
        start_cells=start_cells,start_capacity=start_capacity}
end

local function run_batch(marker,scenario,seeds)
    local seconds,levels,kills,absorbed,dealt,damage,blocked,healed,stages,survivors=0,0,0,0,0,0,0,0,0,0
    local acid_triggers,enzyme_triggers,shell_triggers=0,0,0
    local attack_uses,defense_uses=0,0
    local contact_damage,contact_hits=0,0
    local clone_damage,clone_hits,clone_swarm_damage,clone_swarm_hits=0,0,0,0
    local boss_damage,boss_contact_damage,miniboss_contact_damage=0,0,0
    local boss_healing,regen_bosses=0,0
    local results={}
    for _,seed in ipairs(seeds) do
        local config=Util.copy(scenario)
        config.run_marker=marker
        local result=run(seed,config,config.horizon_seconds)
        results[seed]=result
        seconds,levels,kills,absorbed,dealt,damage,blocked,healed,stages=seconds+result.seconds,levels+result.level,
            kills+result.kills,absorbed+result.absorbed,dealt+result.damage_dealt,
            damage+result.damage_taken,blocked+result.blocked,healed+result.healed,stages+result.stage
        attack_uses=attack_uses+result.attack_uses
        defense_uses=defense_uses+result.defense_uses
        contact_damage=contact_damage+result.contact_damage
        contact_hits=contact_hits+result.contact_hits
        boss_damage=boss_damage+(result.boss_damage or 0)
        boss_healing=boss_healing+(result.boss_healing or 0)
        if result.boss_regen then regen_bosses=regen_bosses+1 end
        boss_contact_damage=boss_contact_damage+(result.boss_contact_damage or 0)
        miniboss_contact_damage=miniboss_contact_damage+(result.miniboss_contact_damage or 0)
        clone_damage=clone_damage+(result.clone_damage or 0)
        clone_hits=clone_hits+(result.clone_hits or 0)
        clone_swarm_damage=clone_swarm_damage+(result.clone_swarm_damage or 0)
        clone_swarm_hits=clone_swarm_hits+(result.clone_swarm_hits or 0)
        acid_triggers=acid_triggers+result.synergy_triggers.acid_bite
        enzyme_triggers=enzyme_triggers+result.synergy_triggers.enzyme_target
        shell_triggers=shell_triggers+result.synergy_triggers.shared_shell
        if result.alive then survivors=survivors+1 end
        collectgarbage("collect")
    end
    local summary=marker:gsub(" RUN$"," SUMMARY")
    print(string.format("%s form=%s scenario=%s maps=%d mean_seconds=%.1f mean_stage=%.2f mean_level=%.2f mean_kills=%.2f mean_absorbed=%.2f mean_damage_dealt=%.1f mean_damage_taken=%.1f mean_contact_damage=%.1f mean_contact_hits=%.1f mean_clone_damage=%.1f mean_clone_hits=%.1f mean_swarm_damage=%.1f mean_swarm_hits=%.1f mean_boss_damage=%.1f mean_boss_healing=%.1f regen_bosses=%d mean_boss_contact=%.1f mean_miniboss_contact=%.1f mean_damage_blocked=%.1f mean_healed=%.1f survivors=%d attack_uses=%d defense_uses=%d mean_synergy_triggers=acid:%.2f,enzyme:%.2f,shell:%.2f",
        summary,scenario.form,scenario.name or "base",#seeds,seconds/#seeds,stages/#seeds,
        levels/#seeds,kills/#seeds,absorbed/#seeds,dealt/#seeds,damage/#seeds,contact_damage/#seeds,contact_hits/#seeds,
        clone_damage/#seeds,clone_hits/#seeds,clone_swarm_damage/#seeds,clone_swarm_hits/#seeds,
        boss_damage/#seeds,boss_healing/#seeds,regen_bosses,boss_contact_damage/#seeds,miniboss_contact_damage/#seeds,blocked/#seeds,healed/#seeds,
        survivors,attack_uses,defense_uses,acid_triggers/#seeds,enzyme_triggers/#seeds,shell_triggers/#seeds))
    return results
end

local function print_colony_death_diagnostic(seed,condition,result)
    local marker=condition=="natural" and "MICROGEN COLONY NATURAL DIAGNOSTIC"
        or condition=="historical" and "MICROGEN COLONY HISTORICAL DIAGNOSTIC"
        or "MICROGEN COLONY DEATH DIAGNOSTIC"
    print(string.format("%s seed=%d condition=%s evolution=%d outcome=%s stop_reason=%s death_source=%s death_damage=%.1f first_hit=%s damage_sources=%s toxin_sources=%s damage_taken=%.1f contact_damage=%.1f blocked=%.1f healed=%.1f hp=%.1f max_hp=%.1f seconds=%.1f stage=%d level=%d kills=%d absorbed=%d biomass=%.1f clones=%d clone_damage=%.1f clone_hits=%d swarm_damage=%.1f swarm_hits=%d attack_uses=%d defense_uses=%d synergies=%s start_division=%d start_synaptic=%d start_barrier=%d start_armor=%d start_regen=%d",
        marker,seed,condition,result.start_evolved and 1 or 0,result.outcome,result.stop_reason,
        result.death_source,result.death_damage,result.first_hit,result.damage_sources,result.toxin_sources,
        result.damage_taken,result.contact_damage,result.blocked,result.healed,result.hp,result.max_hp,
        result.seconds,result.stage,result.level,result.kills,result.absorbed,result.biomass,
        result.clone_count,result.clone_damage,result.clone_hits,result.clone_swarm_damage,
        result.clone_swarm_hits,result.attack_uses,result.defense_uses,result.start_synergies,
        result.start_division,result.start_synaptic,result.start_barrier,result.start_armor,result.start_regen))
end

local function print_pair_comparison(label,with_effect,without_effect,seeds)
    local totals={seconds=0,stage=0,level=0,kills=0,absorbed=0,damage_dealt=0,damage_taken=0,blocked=0,healed=0,hp=0}
    local wins=0
    for _,seed in ipairs(seeds) do
        local a,b=assert(with_effect[seed],"Missing paired run with effect"),assert(without_effect[seed],"Missing paired control run")
        local delta={}
        for key in pairs(totals) do
            delta[key]=a[key]-b[key]
            totals[key]=totals[key]+delta[key]
        end
        if a.alive and not b.alive then wins=wins+1 elseif b.alive and not a.alive then wins=wins-1 end
        print(string.format("MICROGEN PAIRED RESULT comparison=%s seed=%d delta_seconds=%.1f delta_stage=%.2f delta_level=%.2f delta_kills=%.2f delta_absorbed=%.2f delta_damage_dealt=%.1f delta_damage_taken=%.1f delta_damage_blocked=%.1f delta_healed=%.1f delta_hp=%.1f outcome_with=%s outcome_without=%s",
            label,seed,delta.seconds,delta.stage,delta.level,delta.kills,delta.absorbed,delta.damage_dealt,
            delta.damage_taken,delta.blocked,delta.healed,delta.hp,a.alive and "alive" or "death",b.alive and "alive" or "death"))
    end
    local n=#seeds
    print(string.format("MICROGEN PAIRED SUMMARY comparison=%s pairs=%d mean_delta_seconds=%.1f mean_delta_stage=%.2f mean_delta_level=%.2f mean_delta_kills=%.2f mean_delta_absorbed=%.2f mean_delta_damage_dealt=%.1f mean_delta_damage_taken=%.1f mean_delta_damage_blocked=%.1f mean_delta_healed=%.1f mean_delta_hp=%.1f survival_pair_wins=%d",
        label,n,totals.seconds/n,totals.stage/n,totals.level/n,totals.kills/n,totals.absorbed/n,
        totals.damage_dealt/n,totals.damage_taken/n,totals.blocked/n,totals.healed/n,totals.hp/n,wins))
end

local function run_colony_defense_comparison()
    local baseline={
        form="colony",starter="division",name="эволюционная колония · барьер 2",
        seed_organs={division=4,synaptic_node=6,barrier=2},
        seed_adaptations={armor=3,regen=2},
        evolve=true,horizon_seconds=300,expected_synergies={"shared_shell"},
    }
    local upgraded=Util.copy(baseline)
    upgraded.name="эволюционная колония · барьер 4"
    upgraded.seed_organs.barrier=4

    local without_upgrade=run_batch("MICROGEN COLONY DEFENSE RUN",baseline,SPECIALIZATION_SEEDS)
    local with_upgrade=run_batch("MICROGEN COLONY DEFENSE RUN",upgraded,SPECIALIZATION_SEEDS)
    for _,seed in ipairs(SPECIALIZATION_SEEDS) do
        local a,b=assert(without_upgrade[seed]),assert(with_upgrade[seed])
        assert(a.seed==seed and b.seed==seed and a.world_seed==b.world_seed,
            "Colony barrier comparison must use the same seed and world")
        for _,field in ipairs({"start_division","start_synaptic","start_armor",
            "start_regen","start_synergies","start_evolved"}) do
            assert(a[field]==b[field],string.format(
                "Barrier comparison changed another initial input: seed=%d field=%s",seed,field))
        end
        assert(a.start_barrier==2 and b.start_barrier==4,
            "Barrier comparison must change only rank two to rank four")
        assert(a.start_synergies=="shared_shell" and b.start_synergies=="shared_shell",
            "Both matched builds must keep the shared shell synergy active")
        assert(a.start_barrier_capacity>0 and b.start_barrier_capacity>a.start_barrier_capacity,
            "The higher barrier rank must have a larger starting shield capacity")
        print(string.format(
            "MICROGEN COLONY DEFENSE PAIR seed=%d same_world=1 changed_only=barrier_rank baseline_rank=%d upgrade_rank=%d baseline_capacity=%.2f upgrade_capacity=%.2f delta_damage_taken=%.1f delta_damage_blocked=%.1f delta_healed=%.1f delta_hp=%.1f delta_absorbed=%d delta_clone_damage=%.1f synergy=%s",
            seed,a.start_barrier,b.start_barrier,a.start_barrier_capacity,b.start_barrier_capacity,
            b.damage_taken-a.damage_taken,b.blocked-a.blocked,b.healed-a.healed,b.hp-a.hp,
            b.absorbed-a.absorbed,b.clone_damage-a.clone_damage,a.start_synergies))
    end
    print_pair_comparison("барьер_ранг_2_против_4",with_upgrade,without_upgrade,SPECIALIZATION_SEEDS)
    print("MICROGEN COLONY DEFENSE COMPARISON READY seeds=2 pairs=2 same_world=1 changed_only=barrier_rank synergy=shared_shell")
end

local function validate_resident_start_safety()
    local sim = Simulation.new(347, nil, nil, "colony")
    local resident = sim.residents[1]
    resident.pos = { x = sim.player.x, y = sim.player.y }
    for index = 2, #sim.residents do
        sim.residents[index].pos = { x = sim.player.x + 1200 + index * 100, y = sim.player.y }
    end

    sim.elapsed = 0
    sim:_update_ecology()
    assert(not resident.active and #sim.enemies == 0,
        "Resident amoeba became hostile during the initial safety window")

    sim.elapsed = 7.99
    sim:_update_ecology()
    assert(not resident.active and #sim.enemies == 0,
        "Resident amoeba became hostile before the eight-second safety window ended")

    sim.elapsed = 8
    sim:_update_ecology()
    assert(resident.active and #sim.enemies == 1,
        "Resident amoeba did not activate after the initial safety window")
    print("MICROGEN RESIDENT START SAFETY READY")
end

local function validate_combat_checkpoint()
    local sim = Simulation.new(347, nil, nil, "predator", {form = "predator", seed = 347})
    sim.elapsed, sim.hp, sim.bite_flash, sim._danger_at = 120, 20, 0.8, 119.5
    sim.cooldowns.devour = 0.25
    local spitter = assert(sim:spawn_enemy({x = sim.player.x + 300, y = sim.player.y}, "spitter"))
    spitter.shot_cd = 0
    sim:_spitter_windup(spitter, STEP, 300)
    local saved = sim:snapshot()
    local restored = assert(Simulation.restore(saved))
    assert(restored.bite_flash == sim.bite_flash and restored._danger_at == sim._danger_at
        and restored.cooldowns.devour == sim.cooldowns.devour,
        "Reload must preserve bite state and cooldowns")

    local resumed_spitter = restored.enemies[1]
    assert(resumed_spitter.spit_windup == spitter.spit_windup
        and resumed_spitter.spit_angle == spitter.spit_angle,
        "Reload must preserve an ongoing enemy windup")
    local delay = spitter.spit_windup
    sim:_spitter_windup(spitter, delay, 300)
    restored:_spitter_windup(resumed_spitter, delay, 300)
    local shot, resumed_shot = sim.shots[1], restored.shots[1]
    assert(shot and resumed_shot and shot.vel.x == resumed_shot.vel.x and shot.vel.y == resumed_shot.vel.y,
        "Resumed enemy attack must follow the original direction")

    saved.bite_flash, saved._danger_at = nil, nil
    local legacy = assert(Simulation.restore(saved))
    assert(legacy.bite_flash == 0 and legacy._danger_at == -10, "Older saves must remain readable")
    print("MICROGEN COMBAT CHECKPOINT READY")
end

local function validate_contact_balance()
    local sim = Simulation.new(147, nil, nil, "colony", {form="colony",branch="colony",seed=147})
    local function impact(ratio, elite)
        local rules = Size.profile(100, 100 * ratio, 1, 0, 0, false)
        return sim:contact_impact(rules, elite), rules.impact
    end
    local small, original_small = impact(1.2, false)
    local medium, original_medium = impact(1.8, false)
    local large, original_large = impact(2.4, false)
    local elite, original_elite = impact(2.4, true)
    assert(small == original_small, "Small contact damage must remain unchanged")
    assert(medium < original_medium and medium > small, "Large contact damage must scale smoothly")
    assert(math.abs(large - original_large * 0.65) < 0.00001 and large > medium,
        "Largest ordinary amoebas must deal 35 percent less contact damage to the base colony")
    assert(math.abs(elite - original_elite * 1.2) < 0.00001, "Elite contact damage must remain unchanged")
    local predator = Simulation.new(147, nil, nil, "predator", {form="predator",branch="predator",seed=147})
    local predator_medium = predator:contact_impact(Size.profile(100,180,1,0,0,false),false)
    assert(medium < predator_medium,
        "Base colony must reduce medium-large contact damage before its evolution")
    local toxic = Simulation.new(147,nil,nil,"toxic",{form="toxic",branch="toxic",seed=147})
    local target = {kind="hunter",r=20,hp=100,max_hp=100,captured=false,infect=0,
        pos={x=toxic.player.x+10000,y=toxic.player.y}}
    assert(math.abs(toxic:damage_reduction({kind="collision",enemy=target})-0.06)<0.00001,
        "Toxic form must reduce ordinary contact damage even before poisoning")
    target.pos={x=toxic.player.x,y=toxic.player.y}
    assert(math.abs(toxic:damage_reduction({kind="collision",enemy=target})-0.18)<0.00001,
        "Toxic regulation must stack its poison-specific protection")
    target.kind="boss"
    assert(math.abs(toxic:damage_reduction({kind="collision",enemy=target})-0.09)<0.00001,
        "Boss contact protection must remain lower than ordinary enemy protection")
    assert(math.abs(toxic:damage_reduction({kind="projectile",enemy=target}))<0.00001,
        "Toxic contact protection must not reduce projectile damage")
    local toxic_small=toxic:contact_impact(Size.profile(100,105,1,0,0,false),false)
    local toxic_large,toxic_original=toxic:contact_impact(Size.profile(100,240,1,0,0,false),false),Size.profile(100,240,1,0,0,false).impact
    assert(math.abs(toxic_small-Size.profile(100,105,1,0,0,false).impact)<0.00001,
        "Toxic contact protection must not affect small amoebas")
    assert(math.abs(toxic_large-toxic_original*.70)<0.00001,
        "Toxic form must reduce largest ordinary amoeba contact damage by 30 percent")
    print("MICROGEN EARLY FORM DEFENSE READY")
    -- Проверяем отдельную защиту высших форм, не меняя обычные формы и элиту.
    for _, form in ipairs({"predator", "toxic", "colony"}) do
        local evolved = Simulation.new(147, nil, nil, form, {form=form, branch=form, seed=147})
        local cfg = Catalog.FORM_SPECIALIZATIONS[form].evolution
        evolved.build.organs[cfg.organ] = cfg.organ_rank
        evolved.build.adaptations[cfg.passive] = cfg.passive_rank
        assert(evolved.build:evolve(cfg.organ), "Contact fixture must unlock form evolution")
        local rules = Size.profile(100, 240, 1, 0, 0, false)
        local multiplier = form == "predator" and .75 or (form=="colony" and .45 or .55)
        assert(math.abs(evolved:contact_impact(rules, false) - rules.impact * multiplier) < .00001,
            "Large ordinary contact protection must match evolved form: "..form)
        assert(math.abs(evolved:contact_impact(rules, true) - rules.impact * 1.2) < .00001,
            "Elite contact remains unchanged: "..form)
        local below_large_rules = Size.profile(100, 108, 1, 0, 0, false)
        assert(math.abs(evolved:contact_impact(below_large_rules, false) - below_large_rules.impact) < .00001,
            "Evolved protection must not affect amoebas at the large-size threshold: "..form)
        local large_label_rules = Size.profile(100, 120, 1, 0, 0, false)
        local large_label_multiplier
        if form=="predator" then
            large_label_multiplier=1
        elseif form=="colony" then
            large_label_multiplier=1-(0.20+0.35*Size.smoothstep(1.08,2.4,large_label_rules.ratio))
        else
            large_label_multiplier=1-(0.15+0.30*Size.smoothstep(1.08,2.4,large_label_rules.ratio))
        end
        assert(math.abs(evolved:contact_impact(large_label_rules, false) - large_label_rules.impact * large_label_multiplier) < .00001,
            "Evolved glandular and colony forms must scale protection with large-label size: "..form)
    end
    for _, kind in ipairs({"hunter", "spitter", "prey", "miniboss", "boss"}) do
        local enemy = {kind=kind, rupture_slow=1.5, rupture_strength=.40}
        local expected = (kind == "boss" or kind == "miniboss") and .80 or .60
        assert(math.abs(sim:rupture_speed_multiplier(enemy)-expected)<.00001,
            "Cataclysm movement multiplier: "..kind)
        enemy.rupture_slow=0
        assert(sim:rupture_speed_multiplier(enemy)==1, "Expired cataclysm does not slow: "..kind)
    end
    print("MICROGEN CONTACT BALANCE READY")
end

local function validate_colony_coverage()
    local sim = Simulation.new(147, nil, nil, "colony", {form = "colony", branch = "colony", seed = 147})
    assert(sim.build:rank("division") == 1, "Colony must start with division")
    assert(Catalog.clone_count(1) == 2 and Catalog.clone_count(2) == 3
        and Catalog.clone_count(3) == 4 and Catalog.clone_count(4) == 5 and Catalog.clone_count(10) == 5,
        "Early clone count and late clone cap must match the balance rules")
    local clones = sim:clone_positions()
    assert(#clones == 2, "Colony must start with two actual clones")
    for index, p in ipairs(clones) do
        local q = clones[index % #clones + 1]
        local dx, dy = p.x - q.x, p.y - q.y
        assert(math.abs(dx * dx + dy * dy - 4 * 105 * 105) < 0.01,
            "Two clones must be opposite each other")
    end
    local restored = assert(Simulation.restore(sim:snapshot()))
    assert(#restored:clone_positions() == 2, "Reload must preserve colony coverage")
    print("MICROGEN COLONY COVERAGE READY")
end

local function validate_toxin_overlap()
    local sim = Simulation.new(147, nil, nil, "colony")
    sim.world.colonies = {}
    local p = sim.player
    local hits = {}
    sim.hurt_player = function(_, amount, source)
        hits[#hits + 1] = { amount = amount, id = source.id }
    end
    sim:_field(p, 48, 6, 2.8, "enemy_toxin", true, "Токсин", 101)
    sim:_field(p, 48, 8, 2.8, "enemy_toxin", true, "Токсин", 101)
    sim:_field({ x = p.x + 1000, y = p.y }, 48, 100, 2.8, "enemy_toxin", true, "Дальний токсин", 101)
    sim:_field(p, 48, 6, 2.8, "enemy_toxin", true, "Другой токсин", 102)
    sim:_field(p, 48, 4, 2.8, "enemy_toxin", true, "Старое поле")
    sim:_field(p, 48, 4, 2.8, "enemy_toxin", true, "Старое поле")
    sim:_update_fields(0.25)
    local totals, counts = {}, {}
    for _, hit in ipairs(hits) do
        local id = hit.id or 0
        totals[id] = (totals[id] or 0) + hit.amount
        counts[id] = (counts[id] or 0) + 1
    end
    assert(counts[101] == 1 and totals[101] == 2, "Same-source overlap must use only the strongest local field")
    assert(counts[102] == 1 and totals[102] == 1.5, "Independent hostile sources must retain their damage")
    assert(counts[0] == 2 and totals[0] == 2, "Legacy unidentified fields must remain independent")
    sim.world.colonies = {{ pos = p }}
    hits = {}
    sim:_update_fields(0.25)
    assert(#hits == 0, "Safe zones must still protect against hostile fields")
    print("MICROGEN TOXIN OVERLAP READY")
end

local function validate_mg17_toxin_limit()
    for _,form in ipairs({"predator","toxic","colony"}) do
        local sim=Simulation.new(147,nil,nil,form,{form=form,branch=form,seed=147})
        sim.world.colonies={}
        local p=sim.player
        local sum,by_id=0,{}
        sim.hurt_player=function(_,amount,source)
            sum=sum+amount
            by_id[source.id]=(by_id[source.id] or 0)+amount
        end
        local function run(stage,clouds,safe)
            sim.stage_index=stage
            sim.fields={}
            sim.world.colonies=safe and {{pos=p}} or {}
            sum,by_id=0,{}
            for _,cloud in ipairs(clouds) do
                sim:_field(cloud.pos or p,48,cloud.damage,cloud.life or 2.8,
                    "enemy_spore",true,"Споры",cloud.id)
            end
            sim:_update_fields(.25)
            return sum
        end
        local clouds={{id=101,damage=8},{id=101,damage=6},{id=102,damage=8},
            {id=103,damage=8},{id=104,damage=6},{id=105,damage=100,pos={x=p.x+1000,y=p.y}}}
        assert(math.abs(run(3,clouds)-7.5)<1e-8,"Early stacking must not change")
        assert(math.abs(run(4,clouds)-3)<1e-8,"Late overlap cap must be 150% of the strongest source")
        assert(by_id[101] and by_id[102] and by_id[103] and by_id[104] and not by_id[105])
        assert(math.abs(run(4,{{id=101,damage=8}})-2)<1e-8,"Single field must keep full damage")
        assert(math.abs(run(4,{{id=101,damage=8,life=.125}})-1)<1e-8,"Expired fraction must not deal damage")
        assert(run(4,clouds,true)==0,"Colony safe zone must remain protected")
    end
    print("MICROGEN MG17 TOXIN LIMIT READY forms=3 early=1 single=1 overlap=1 expiry=1 safe=1")
end

local function validate_mg17_reactor_resistance()
    local sim=Simulation.new(147,nil,nil,"toxic",{form="toxic",branch="toxic",seed=147})
    local toxin={kind="toxin",pos=sim.player}
    local projectile={kind="projectile",pos=sim.player}
    local function near(actual,expected)
        assert(math.abs(actual-expected)<1e-8,"Reactor resistance: "..tostring(actual).." expected "..tostring(expected))
    end
    sim.stage_index=4
    near(sim:damage_reduction(toxin),0)
    sim.build.organs.osmotic_vacuole=6
    sim.build.adaptations.catalysis=3
    assert(sim.build:evolve("osmotic_vacuole"))
    sim.stage_index=3
    near(sim:damage_reduction(toxin),0)
    sim.stage_index=4
    near(sim:damage_reduction(toxin),.30)
    near(sim:damage_reduction(projectile),0)
    sim.hp=sim.max_hp
    sim:hurt_player(10,toxin)
    near(sim.max_hp-sim.hp,7)
    sim.build.adaptations.armor=3
    local armor=sim:damage_reduction(projectile)
    near(sim:damage_reduction(toxin),math.min(.60,1-(1-armor)*.70))
    local restored=assert(Simulation.restore(sim:snapshot()))
    near(restored:damage_reduction(toxin),sim:damage_reduction(toxin))
    sim.cooldowns.toxic_cocoon_active=6
    near(sim:damage_reduction(toxin),.75)
    near(sim:damage_reduction(projectile),.75)
    print("MICROGEN MG17 REACTOR READY early=1 unevolved=1 toxin=1 projectile=1 armor=1 restore=1 cocoon=1")
end

local function validate_save_recovery()
    -- Изолированный backend: настоящие файлы профиля игрока не затрагиваются.
    local records, fail_write = {}, false
    local backend = {
        get_save_file = function(_, filename) return filename end,
        load = function(path) return Util.copy(records[path]) end,
        save = function(path, record)
            if fail_write then return false end
            records[path] = Util.copy(record)
            return true
        end,
    }
    local store = SaveStore.new("balance_recovery", backend)
    assert(store:create_family("Первая", "predator"), "Initial family must be saved")
    local family = store:family_id()
    local sim = Simulation.new(147, nil, nil, "predator", {form = "predator", branch = "predator", seed = 147})
    sim.family_id, sim.hp, sim.elapsed, sim.absorbed = family, 62, 45, 3
    assert(store:save_checkpoint(sim:snapshot(), family), "Checkpoint must be committed")
    assert(store:credit_once("test-reward", 7), "Reward must be credited once")
    local committed = store.revision
    fail_write = true
    assert(not store:bank(9) and store.revision == committed and store.profile.cores == 7,
        "Failed write must not change the committed in-memory profile")
    fail_write = false
    local reopened = SaveStore.new("balance_recovery", backend)
    reopened:load_profile()
    assert(reopened.revision == committed and reopened.profile.cores == 7,
        "Failed write must leave the last committed profile readable")
    assert(not reopened:credit_once("test-reward", 7) and reopened.profile.cores == 7,
        "Reload must not duplicate a previously credited reward")
    local restored = assert(Simulation.restore(reopened.profile.checkpoint))
    assert(restored.family_id == family and restored.hp == 62 and restored.elapsed == 45 and restored.absorbed == 3,
        "Reload must preserve the checkpoint, family identity and absorption count")
    local old_checkpoint=Util.copy(reopened.profile.checkpoint)
    old_checkpoint.absorbed=nil
    local old_restore=assert(Simulation.restore(old_checkpoint))
    assert(old_restore.absorbed==0,"Older checkpoints must default the absorption counter to zero")
    -- Повреждаем только самый свежий слот и проверяем предыдущую ревизию.
    records[reopened.paths[reopened.active_file]] = { revision = committed, profile = { version = -1 } }
    local fallback = SaveStore.new("balance_recovery", backend)
    fallback:load_profile()
    assert(fallback.revision == committed - 1 and fallback:family_id() == family,
        "Corrupted newest slot must fall back to the previous valid revision")
    local previous = assert(Simulation.restore(fallback.profile.checkpoint))
    assert(previous.hp == 62 and previous.elapsed == 45, "Fallback must retain the last valid checkpoint")
    assert(fallback:create_family("Вторая", "colony"), "Second family must be saved")
    assert(not fallback:save_checkpoint(sim:snapshot(), family), "Stale checkpoint must not overwrite another family")
    assert(fallback:select_family(family), "Original family must remain selectable")
    assert(fallback.profile.checkpoint.family_id == family, "Family switching must retain its own checkpoint")
    print("MICROGEN SAVE RECOVERY READY")
end

local function validate_form_specialization_data()
    local expected = {
        predator = {organ = "chemoreceptor_ridge", cells = 1},
        toxic = {organ = "osmotic_vacuole", cells = 2},
        colony = {organ = "synaptic_node", cells = 2},
        crusher = {organ = "", cells = 0},
    }
    for _, form_id in ipairs(Catalog.FORM_IDS) do
        local data, expected_form = Catalog.form_specialization(form_id), expected[form_id]
        assert(data and data.ability and data.passive and data.evolution, "Every form must define its ability, passive and evolution")
        assert(data.signature_organ == expected_form.organ, "Form signature organ must be stable")
        local legacy_form = Legacy.FORMS[form_id]
        if form_id=="crusher" then
            assert(data.signature_organ=="" and data.evolution.organ=="tentacle" and data.evolution.passive=="catalysis",
                "Crusher uses its class tree and starter tentacles instead of a signature organ")
            assert(legacy_form.signature_organ=="" and legacy_form.ability==data.ability and legacy_form.passive==data.passive,
                "Crusher metadata must point to the shared form model without adding an empty organ")
        else
        local organ = Catalog.ORGANS[data.signature_organ]
        assert(organ and organ.signature and organ.form == form_id, "Signature organ must belong to its form")
        assert(Catalog.cell_cost(data.signature_organ) == expected_form.cells, "Signature organ cell cost changed")
        assert(Catalog.SIGNATURE_ORGANS[data.signature_organ].form == form_id, "Signature organ parameters must match their form")
        assert(data.evolution.passive and data.evolution.passive_rank == 3, "Form evolution must use the shared passive-rank contract")
        assert(#(Catalog.SPECIALIZATIONS[data.signature_organ] or {}) == 2, "Every signature organ must have two specializations")
        assert(legacy_form.signature_organ == data.signature_organ and legacy_form.ability == data.ability
            and legacy_form.passive == data.passive, "Legacy form metadata must point to the shared form model")
        end
    end

    local baseline = Catalog.base_unlocked()
    assert(Util.index(baseline, "chemoreceptor_ridge"), "Predator signature organ must be available by default")
    assert(not Util.index(baseline, "osmotic_vacuole") and not Util.index(baseline, "synaptic_node")
        and not Util.index(baseline, "division"), "Research-gated organs must not be available by default")

    local staged = Build.new()
    staged.unlocked = {"chemoreceptor_ridge", "osmotic_vacuole", "synaptic_node"}
    local offers = staged:offers({randf = function() return 0 end})
    assert(#offers == 3, "Unlocked signature organs must enter hybrid level-up offers")

    local old_unlocked = {
        "tentacle", "acid", "spikes", "pulse", "trail", "infection", "cilia", "enzymes",
        "electric", "barrier", "devour", "metabolism", "catalysis", "armor", "regen", "speed", "magnet",
    }
    local old_profile = SaveStore.defaults()
    old_profile.unlocked = Util.copy(old_unlocked)
    old_profile.legacy = Legacy.defaults()
    old_profile.legacy.research = {"toxic", "colony"}
    old_profile.legacy.selected_form = "toxic"
    old_profile.checkpoint = Simulation.new(147, nil, nil, "predator",
        {form = "predator", branch = "predator", seed = 147}):snapshot()
    old_profile.checkpoint.build.unlocked = Util.copy(old_unlocked)

    local migrated = SaveStore.normalize_profile(old_profile)
    assert(migrated, "An older profile with both form researches must remain valid")
    assert(Util.index(migrated.unlocked, "chemoreceptor_ridge")
        and Util.index(migrated.unlocked, "osmotic_vacuole")
        and Util.index(migrated.unlocked, "synaptic_node")
        and Util.index(migrated.unlocked, "division"), "Migration must restore all organs granted by existing research")
    assert(Util.index(migrated.checkpoint.build.unlocked, "chemoreceptor_ridge")
        and Util.index(migrated.checkpoint.build.unlocked, "osmotic_vacuole")
        and Util.index(migrated.checkpoint.build.unlocked, "synaptic_node"),
        "Migration must update the unlocked list inside an old checkpoint")
    local restored = Simulation.restore(migrated.checkpoint)
    assert(restored and Util.index(restored.build.unlocked, "osmotic_vacuole")
        and Util.index(restored.build.unlocked, "synaptic_node"), "Migrated checkpoint must restore with researched organs")

    local old_colony = SaveStore.defaults()
    old_colony.unlocked = Util.copy(old_unlocked)
    old_colony.unlocked[#old_colony.unlocked + 1] = "division"
    old_colony.legacy = Legacy.defaults()
    local migrated_colony = SaveStore.normalize_profile(old_colony)
    assert(migrated_colony and Util.index(migrated_colony.legacy.research, "colony")
        and Util.index(migrated_colony.unlocked, "synaptic_node"),
        "Legacy division unlock must imply colony research and its new signature organ")

    local archived_state = SaveStore.defaults()
    archived_state.families = nil
    archived_state.unlocked = Util.copy(old_unlocked)
    archived_state.legacy = Legacy.defaults()
    archived_state.legacy.research = {"toxic"}
    archived_state.legacy.selected_form = "toxic"
    local old_with_archive = Util.copy(old_profile)
    old_with_archive.checkpoint.family_id = "family-2"
    old_with_archive.families = {
        version = 1, active = "family-2", next_id = 3,
        items = {
            {id = "family-1", name = "Архивная железистая", form = "toxic", slot = 1, state = archived_state},
            {id = "family-2", name = "Активная хищная", form = "predator", slot = 2, state = {}},
        },
    }
    local migrated_archive = SaveStore.normalize_profile(old_with_archive)
    assert(migrated_archive, "Archived family profile must remain valid after migration")
    assert(Util.index(migrated_archive.families.items[1].state.unlocked, "osmotic_vacuole"),
        "Archived family migration must restore the signature organ from its saved research")

    local fresh = SaveStore.defaults()
    fresh.unlocked = Util.copy(old_unlocked)
    fresh.legacy = Legacy.defaults()
    local fresh_clean = SaveStore.normalize_profile(fresh)
    assert(fresh_clean and not Util.index(fresh_clean.unlocked, "osmotic_vacuole")
        and not Util.index(fresh_clean.unlocked, "synaptic_node"),
        "Migration must not grant forms that have not been researched")

    local records = {}
    local backend = {
        get_save_file = function(_, filename) return filename end,
        load = function(path) return Util.copy(records[path]) end,
        save = function(path, record) records[path] = Util.copy(record); return true end,
    }
    local store = SaveStore.new("signature_research", backend)
    store.profile.cores = 12
    assert(not store:unlock("osmotic_vacuole"), "Research-gated organ must not be purchased outside its research")
    assert(store:research("toxic") and Util.index(store.profile.unlocked, "osmotic_vacuole"),
        "Toxic research must unlock the osmotic vacuole")
    assert(store:research("colony") and Util.index(store.profile.unlocked, "synaptic_node")
        and Util.index(store.profile.unlocked, "division"), "Colony research must unlock division and the synaptic node")

    local family_records = {}
    local family_backend = {
        get_save_file = function(_, filename) return filename end,
        load = function(path) return Util.copy(family_records[path]) end,
        save = function(path, record) family_records[path] = Util.copy(record); return true end,
    }
    local family_store = SaveStore.new("signature_families", family_backend)
    assert(family_store:create_family("Железистая", "toxic")
        and Util.index(family_store.profile.unlocked, "osmotic_vacuole"),
        "Creating a researched toxic family must unlock its signature organ")
    assert(family_store:create_family("Колониальная", "colony")
        and Util.index(family_store.profile.unlocked, "synaptic_node")
        and Util.index(family_store.profile.unlocked, "division"),
        "Creating a colony family must unlock its signature organ and division")

    local old_build = Build.new()
    old_build:from_dict({unlocked = old_unlocked, organs = {devour = 1}})
    assert(Util.index(old_build.unlocked, "chemoreceptor_ridge"),
        "Loading a legacy build must append the new baseline signature organ")
    print("MICROGEN FORM SPECIALIZATION DATA READY")
end

local function validate_gel_shapes()
    local signatures={}
    for family=0,5 do
        local genome={family=family,phase=.7,asymmetry=.12}
        local shape=GelShape.for_genome(genome)
        assert(shape==GelShape.for_genome(genome),"Shape must be cached")
        local lo,hi=2,0
        for i=0,719 do
            local r=GelShape.radius(shape,i*math.pi/360)
            lo,hi=math.min(lo,r),math.max(hi,r)
            assert(r>.40 and r<1.24,"Gel contour outside safe visual bounds")
        end
        assert(hi-lo>.42,"Elongated pseudopods must have visible relief")
        -- Не допускаем резких разрывов контура или исчезающих узких игл.
        for i=0,719 do
            local angle=i*math.pi/360
            local left=GelShape.radius(shape,angle-math.pi/360)
            local right=GelShape.radius(shape,angle+math.pi/360)
            assert(math.abs(right-left)<.12,"Gel contour must remain smooth")
        end
        assert(math.abs(GelShape.radius(shape,0)-shape[5].y)<.00001,"Jaw and contour must agree")
        local key=tostring(shape[1])..tostring(shape[2])..tostring(shape[3])
        assert(not signatures[key],"Families must have distinct contours")
        signatures[key]=true
    end
    -- Проверяем различие морфотипов по доминирующей гармонике.
    local expected={3,2,1,4,5,7}
    for family=0,5 do
        local shape=GelShape.for_genome({family=family,phase=.7,asymmetry=.12})
        local best,dominant=0,0
        for i=1,4 do
            local v=shape[i]
            local a,b=v.x*v.x+v.y*v.y,v.z*v.z+v.w*v.w
            if a>best then best,dominant=a,i*2-1 end
            if b>best then best,dominant=b,i*2 end
        end
        assert(dominant==expected[family+1],"Each morphotype must have its own silhouette")
    end
    -- Различия внутреннего строения передаются без изменения геометрии.
    local one=GelShape.for_genome({family=4,phase=.7,asymmetry=.12,nuclei=1,tissue=0})
    local three=GelShape.for_genome({family=4,phase=.7,asymmetry=.12,nuclei=3,tissue=2})
    assert(one[5].z==1 and one[5].w==0 and three[5].z==3 and three[5].w==2)
    for i=0,71 do
        assert(math.abs(GelShape.radius(one,i*math.pi/36)-GelShape.radius(three,i*math.pi/36))<.00001)
    end
    for family=0,5 do
        for lobes=3,7 do
            local shape=GelShape.for_genome({family=family,phase=lobes*.8,asymmetry=.15,lobes=lobes})
            for i=0,359 do
                local r=GelShape.radius(shape,i*math.pi/180)
                assert(r>.40 and r<1.24,"Individual contour outside safe visual bounds")
            end
        end
    end
    -- Даже при совпадении семейства визуальный профиль игрока отделён
    -- от исходного генома и не меняет облик обычной амёбы.
    for form,family in pairs({predator=2,toxic=1,colony=4}) do
        for lobes=3,7 do
            local source={family=family,phase=lobes*.8,lobes=lobes,asymmetry=.15,nuclei=3,tissue=2}
            local original=GelShape.for_genome(source)
            local visual=GelShape.visual_genome(source,form)
            assert(visual~=source and visual==GelShape.visual_genome(source,form))
            assert(visual==GelShape.visual_genome(visual,form))
            assert(not source.player_contour and original==GelShape.for_genome(source))
            local shape=GelShape.for_genome(visual)
            assert(shape[5].z==3 and shape[5].w==2)
            assert(math.abs(GelShape.radius(shape,0)-shape[5].y)<.00001)
            local lo,hi=2,0
            for i=0,359 do
                local r=GelShape.radius(shape,i*math.pi/180)
                lo,hi=math.min(lo,r),math.max(hi,r)
            end
            assert(hi/lo<1.28 and hi-lo>.035,"Player contour must be rounded with soft relief")
        end
    end
    print("MICROGEN GEL SHAPES READY families=6 nuclei=3 tissues=3")
end

local function validate_mg37_boss_trophy()
    local progression=require "main.run.progression"
    for _,scenario in ipairs({"organ","materials","maxed","capped"}) do
        local take_organ=scenario=="organ" or scenario=="maxed"
        local initial_rank=scenario=="capped" and 5 or 0
        local records,fail={},false
        local backend={
            get_save_file=function(_,name) return name end,
            load=function(path) return Util.copy(records[path]) end,
            save=function(path,data)
                if fail then return false end
                records[path]=Util.copy(data)
                return true
            end,
        }
        local store=SaveStore.new("mg37_boss_trophy",backend)
        assert(store:create_family("Проверка","predator"))
        if initial_rank>0 then
            local profile=Util.copy(store.profile)
            profile.upgrades.architect=initial_rank
            assert(store:write_profile(profile))
        end
        local sim=Simulation.new(147,nil,progression.for_birth(store.profile),"predator",{form="predator",branch="predator",seed=147})
        sim.family_id=store:family_id()
        sim.stage_transition=true
        sim.boss_reward={organ="acid",name="Проверка",claimed=false}
        if scenario=="maxed" then
            sim.build.organs.acid=Catalog.max_rank("acid")
            sim.build.qualities.acid=3
        end
        sim.cooldowns.special_attack,sim.cooldowns.special_defense=20,30
        local state=assert(StageRewards.capture_equipment(store.profile,sim:snapshot().build))
        local body,stock=state.body_capacity,state.stock_capacity
        local before=store.profile.organ_materials.organelle or 0
        local next_rank=math.min(5,initial_rank+1)
        local factor=progression.architect_factor({architect=next_rank})/progression.architect_factor(sim.upgrades)
        fail=true
        assert(not StageRewards.claim_boss_reward(store,sim,take_organ))
        assert(not sim.boss_reward.claimed and progression.architect_rank(sim.upgrades)==initial_rank)
        assert(sim.cooldowns.special_attack==20 and sim.cooldowns.special_defense==30)
        fail=false
        assert(StageRewards.claim_boss_reward(store,sim,take_organ))
        assert(sim.upgrades.architect==next_rank and store.profile.upgrades.architect==next_rank)
        assert(math.abs(sim.cooldowns.special_attack-20*factor)<.00001
            and math.abs(sim.cooldowns.special_defense-30*factor)<.00001)
        assert(progression.architect_factor({architect=99})==.75)
        assert(sim.boss_reward.claimed and sim.build.organ_capacity==body+2 and sim.stock_capacity==stock+1)
        if not take_organ or scenario=="maxed" then
            assert(store.profile.organ_materials.organelle==before+sim:boss_reward_materials().organelle)
        end
        assert(not StageRewards.claim_boss_reward(store,sim,take_organ))
        local reopened=SaveStore.new("mg37_boss_trophy",backend)
        reopened:load_profile()
        assert(reopened.profile.organism.body_capacity==body+2 and reopened.profile.organism.stock_capacity==stock+1)
        assert(reopened.profile.checkpoint.boss_reward.claimed)
        assert(reopened.profile.checkpoint.upgrades.architect==next_rank)
        assert(progression.for_birth(reopened.profile).architect==next_rank)
    end
    print("MICROGEN MG37 BOSS TROPHY READY choices=4 rollback=1 duplicate=0 architect=5")
end

local function validate_enemy_markers()
    local sim = Simulation.new(147, nil, nil, "toxic", {form = "toxic", seed = 147})
    local radius = sim:body_radius()
    local frames, labels = {}, {}
    local scene = {
        scale = 3, effects = {},
        draw_combat = function(_, _, frame, _, _, _, color)
            frames[#frames + 1] = {frame = frame, color = color}
        end,
        place_world_label = function(_, position) return position end,
        draw_number = function(_, _, label) labels[#labels + 1] = label end,
        draw_world_label = function(_, _, label) labels[#labels + 1] = label end,
    }
    local function inspect(kind, ratio, hp, captured)
        frames, labels = {}, {}
        local actor = {kind = kind, pos = {x = sim.player.x + 100, y = sim.player.y},
            r = radius * ratio, hp = hp, max_hp = 100, captured = captured}
        Effects.draw_enemy_marker(scene, sim, actor, 0.2)
        local green = false
        for _, item in ipairs(frames) do
            assert(item.frame ~= "barb", "Hunter must never show the old orange icon")
            if item.frame == "ring" and item.color.y > 0.9 and item.color.x < 0.6 then green = true end
        end
        assert(#labels==0,"Ordinary enemy markers must not display absorption or flank text")
        return green, actor
    end
    assert(inspect("prey", 0.5, 100), "Small prey must be clearly marked")
    assert(inspect("hunter", 1.0, 10), "Weakened edible hunter must be marked")
    assert(not inspect("hunter", 1.0, 100), "Healthy non-edible hunter must not be marked")
    sim.stage_index=4
    assert(not inspect("hunter", .90, 100), "Comparable healthy hunter must not show absorption marker")
    local amber_membrane=false
    for _,item in ipairs(frames) do
        if item.frame=="membrane" and item.color.x>.9 and item.color.y>.6 and item.color.z<.6 then amber_membrane=true end
    end
    assert(amber_membrane,"Stage 4 comparable hunter must have an amber membrane")
    inspect("hunter", .7, 100)
    for _,item in ipairs(frames) do assert(item.frame~="membrane","Small hunter must not inherit the comparable-size membrane") end
    sim.stage_index=1
    local oversized_marked = inspect("hunter", 2.0, 1)
    local threat_ring, threat_spines = false, 0
    for _, item in ipairs(frames) do
        if item.frame == "ring" and item.color.x > 0.8 and item.color.y < 0.7 then threat_ring = true end
        if item.frame == "thorn" then threat_spines = threat_spines + 1 end
    end
    assert(not oversized_marked and threat_ring and threat_spines == 4,
        "Oversized hunter must show a red threat ring and four directional spines, not an absorption marker")
    assert(not inspect("miniboss", 0.5, 20), "Miniboss above 15 percent health must not be marked")
    assert(inspect("miniboss", 0.5, 15), "Eligible weakened miniboss must be marked")
    assert(not inspect("boss", 0.5, 1), "Boss must never have an absorption marker")
    assert(not inspect("prey", 0.5, 0) and #frames == 0, "Dead actor must not be marked")
    assert(not inspect("prey", 0.5, 100, true) and #frames == 0, "Captured actor must not be marked")
    assert(not inspect("clone", 0.5, 100) and #frames == 0, "Friendly clone must not be marked")
    assert(not inspect(nil, 0.5, 100) and #frames == 0, "Inactive resident must not be marked")
    assert(not inspect("spitter", 1.0, 100) and #frames == 1 and frames[1].frame == "plume",
        "Non-edible spitter must retain its distinct marker")
    local function bar(kind,ratio,hp,captured,is_player)
        return Scene.enemy_health_fraction({kind=kind,r=radius*ratio,hp=hp,max_hp=100,captured=captured},radius,is_player)
    end
    assert(bar("hunter",1.01,100)==1 and bar("hunter",2,35)==.35)
    assert(bar("boss",3,80)==.8 and bar("miniboss",2,10)==.1)
    assert(bar("prey",.99,10)==nil and bar("hunter",1,100)==nil)
    assert(bar("hunter",2,0)==nil and bar("hunter",2,100,true)==nil)
    assert(bar("clone",2,100)==nil and bar("prey",2,100,false,true)==nil)
    print("MICROGEN ENEMY MARKERS READY")
end

local function validate_form_passives()
    local function new(form, branch, traits)
        return Simulation.new(147, nil, nil, branch or form,
            {form = form, branch = branch or form, seed = 147, traits = traits or {}})
    end
    local function near(actual, expected, label)
        assert(math.abs(actual - expected) < 0.00001, label .. ": " .. tostring(actual))
    end
    local function take(sim, amount, source, expected, label)
        sim.hp = sim.max_hp
        sim:hurt_player(amount, source)
        near(sim.max_hp - sim.hp, expected, label)
    end

    -- Убийство не лечит; завершённое поглощение лечит в дополнение к старой пасти.
    local predator = new("predator", "toxic")
    predator.hp = 50
    predator.enemies = {}
    predator:spawn_enemy(predator.player, "prey")
    predator:_die(1, false)
    near(predator.hp, 50, "Kill without absorption must not heal")
    predator:spawn_enemy(predator.player, "prey")
    predator:_die(1, true)
    near(predator.hp, 53.8, "Feast plus existing mouth healing")
    assert(predator.absorbed==1,"Absorption counter must distinguish completed absorption from kills")
    near(predator.cooldowns.form_feast, 5, "Feast cooldown")
    predator:spawn_enemy(predator.player, "prey")
    predator:_die(1, true)
    near(predator.hp, 54.6, "Second absorption must not bypass cooldown")
    assert(predator.absorbed==2,"Absorption counter must include each completed absorption")
    predator.cooldowns.form_feast = 2.5
    local restored = assert(Simulation.restore(predator:snapshot()))
    near(restored.cooldowns.form_feast, 2.5, "Feast cooldown survives checkpoint")
    restored.stage_transition, restored.pending_stage_seed = true, 171
    assert(restored:enter_next_stage())
    near(restored.cooldowns.form_feast, 2.5, "Stage transition must not reset feast cooldown")
    restored.cooldowns.form_feast = 0
    restored.max_hp, restored.hp = 200, 100
    restored:_feast()
    near(restored.hp, 104, "Feast capped at four HP")
    local folds = new("predator", "predator", {"folds"})
    folds.hp = 50
    folds:_feast()
    near(folds.hp, 52.7, "Feast respects inherited healing penalty")
    folds.cooldowns.form_feast, folds.hp = 0, 99
    folds:_feast()
    near(folds.hp, 100, "Feast cannot exceed maximum health")
    local legacy = predator:snapshot()
    legacy.cooldowns.form_feast = nil
    local old = assert(Simulation.restore(legacy))
    assert(old:_ready("form_feast"), "Old checkpoint defaults to ready")

    local toxic = new("toxic", "colony")
    toxic.build.organs.acid = nil
    toxic.enemies = {}
    local enemy = assert(toxic:spawn_enemy(toxic.player, "hunter"))
    enemy.infect = 2
    local contact = {kind = "collision", enemy = enemy}
    take(toxic, 10, contact, 8.2, "Toxic form infected contact")
    enemy.kind = "boss"
    take(toxic, 10, contact, 9.1, "Boss contact reduction")
    enemy.kind = "miniboss"
    take(toxic, 10, contact, 9.1, "Miniboss contact reduction")
    enemy.kind = "hunter"
    take(toxic, 10, {kind = "projectile", enemy = enemy}, 10, "Projectiles unaffected")
    take(toxic, 10, {kind = "toxin", enemy = enemy}, 10, "Hostile toxins unaffected")
    enemy.infect = 0
    enemy.enzyme_time = 2
    toxic.fields = {}
    toxic:_field(enemy.pos, 48, 6, 2, "enemy_toxin", true)
    take(toxic, 10, contact, 9.4, "Enemy toxin and enzymes alone do not qualify for poison bonus")
    toxic:_field(enemy.pos, 48, 6, 2, "poison")
    toxic:_field(enemy.pos, 48, 6, 2, "spore")
    take(toxic, 10, contact, 8.2, "Overlapping player poison does not stack defense")
    enemy.infect = 2
    take(toxic, 10, contact, 8.2, "Infection and fields do not stack defense")
    enemy.infect = 0
    toxic.fields[2].life, toxic.fields[3].life = 0, 0
    take(toxic, 10, contact, 9.4, "Expired player poison does not qualify for poison bonus")
    toxic.build.organs.acid = 1
    take(toxic, 10, contact, 8.2, "Active acid aura counts as player poison")
    toxic.build.adaptations.armor = 3
    take(toxic, 10, contact, 4.6, "Toxic defense adds to armor")
    toxic.build.adaptations.armor = 6
    take(toxic, 10, contact, 4, "Toxic defense obeys 60 percent cap")

    local colony = new("colony", "predator")
    local projectile = {kind = "projectile"}
    take(colony, 10, projectile, 9.7, "Two starter copies protect at three percent")
    colony.build.organs.division = 4
    take(colony, 10, projectile, 9.25, "Five copies protect at seven and a half percent")
    colony.build.specializations.division = "division_hunter_buds"
    assert(colony:active_clone_count() == 6, "Existing specialization still grants sixth copy")
    take(colony, 10, projectile, 9.25, "Sixth copy cannot exceed defense cap")
    colony.build.adaptations.armor = 6
    take(colony, 10, projectile, 4, "Colony and armor obey shared cap")
    colony.build.adaptations.armor = nil
    colony.build.organs.division = nil
    assert(#colony:clone_positions() == 0, "No division means no active copies")
    take(colony, 10, projectile, 10, "No copies means no defense")
    colony.hp = 50
    colony:_feast()
    near(colony.hp, 50, "Colony cannot inherit feast from foreign mouth")
    colony.build.organs.devour, colony.build.organs.acid = 1, 1
    take(colony, 10, contact, 10, "Colony cannot inherit toxic regulation")
    predator.build.organs.division = 4
    predator.build.organs.synaptic_node = 1
    take(predator, 10, projectile, 10, "Foreign copies and signature cannot grant colony passive")
    toxic.hp = 50
    toxic.build.organs.devour = 1
    toxic:_feast()
    near(toxic.hp, 50, "Foreign mouth cannot grant feast")
    local unselected = Simulation.new(147, nil, nil, "colony")
    unselected.build.organs.division = 4
    take(unselected, 10, projectile, 10, "Legacy no-form run retains original behavior")
    print("MICROGEN FORM PASSIVES READY")
end

local function validate_form_abilities()
    local function near(actual,expected,label)
        assert(math.abs(actual-expected)<.0001,label..": "..tostring(actual))
    end
    local expected={
        predator={organ="chemoreceptor_ridge",adapt="magnet",attack="predator_primordial_rage",defense="predator_instinct"},
        toxic={organ="osmotic_vacuole",adapt="catalysis",attack="toxic_cataclysm",defense="toxic_osmotic_cocoon"},
        colony={organ="synaptic_node",adapt="armor",attack="colony_great_swarm",defense="colony_living_bastion"},
    }
    local function fresh(form)
        local sim=Simulation.new(147,nil,nil,form,{form=form,branch=form,seed=147})
        sim.enemies,sim.residents,sim.fields={},{},{}
        local spec=expected[form]
        sim.build.organs[spec.organ]=6
        sim.build.adaptations[spec.adapt]=3
        assert(not sim:form_ability().id and not sim:form_defense().id,
            "Both ultimate abilities stay locked before claiming the form evolution: "..form)
        assert(not sim:form_ability_ready() and not sim:form_defense_ready(),
            "Locked abilities cannot be activated: "..form)
        assert(sim.build:evolve(spec.organ),"Form evolution must unlock after organ VI and adaptation III: "..form)
        assert(sim:form_ability().id==spec.attack and sim:form_defense().id==spec.defense,
            "Only the selected form receives its own unique abilities: "..form)
        return sim
    end

    -- Проверка реальных параметров обеих ультимативных способностей
    -- у каждой формы, а не только формулы ранга в изоляции.
    for form in pairs(expected) do
        local tested=fresh(form)
        local attack,defense=tested:form_ability().cooldown,tested:form_defense().cooldown
        for _,rank in ipairs({1,5}) do
            tested.upgrades.architect=rank
            near(tested:form_ability().cooldown,attack*(1-.05*rank),"Trophy attack cooldown")
            near(tested:form_defense().cooldown,defense*(1-.05*rank),"Trophy defense cooldown")
        end
    end

    local function probe_form_attack(form,source,budget)
        local sim=fresh(form)
        -- Исключаем отдельную адаптацию катализатора из проверки бонуса формы.
        if form=="toxic" then sim.build.adaptations.catalysis=0 end
        local target=assert(sim:spawn_enemy(Util.copy(sim.player),"prey"))
        target.r,target.hp,target.max_hp,target.tissue_budget=12,1000,1000,budget or 1000
        return sim:hit_enemy(target,10,source)
    end
    near(probe_form_attack("predator","devour"),11,
        "Predator form increases its signature bite damage by 10%")
    near(probe_form_attack("predator","acid"),10,
        "Predator bonus does not leak into unrelated acid damage")
    near(probe_form_attack("toxic","acid"),13.5,
        "Toxic form increases direct acid damage by 35%")
    near(probe_form_attack("toxic","trail"),13.5,
        "Toxic form increases poison field damage by 35%")
    near(probe_form_attack("toxic","infection"),13.5,
        "Toxic form increases spore infection damage by 35%")
    near(probe_form_attack("toxic","division"),10,
        "Toxic bonus does not leak into colony clone damage")
    near(probe_form_attack("colony","division"),18,
        "Colony form increases coordinated clone damage by 80%")
    near(probe_form_attack("colony","division",1),1.8,
        "Colony damage bonus must pass through the shared tissue budget")
    near(probe_form_attack("colony","acid",1),1,
        "Colony tissue-budget bonus must not affect unrelated damage sources")
    near(probe_form_attack("predator","division",1),1,
        "Colony tissue-budget bonus must not leak into other forms")
    near(probe_form_attack("colony","devour"),10,
        "Colony bonus does not leak into unrelated predator bites")

    local predator=fresh("predator")
    local origin=Util.copy(predator.player)
    predator._move_player_against_bodies=function(self,x,y) return {x=self.player.x+x,y=self.player.y+y} end
    local prey=assert(predator:spawn_enemy({x=origin.x+45,y=origin.y},"prey"))
    prey.r,prey.hp,prey.max_hp,prey.tissue_budget=12,100,100,100
    predator.hp=predator.max_hp*.5
    assert(predator:activate_form_defense(),"Predator survival instinct activates")
    near(predator.hp,predator.max_hp*.8,"Predator instantly restores 30% maximum health")
    local hp_before_repeat=predator.hp
    predator.effects={{type="heal",life=1}}
    predator:heal_player(1)
    near(predator.hp,hp_before_repeat+1,"Healing can safely reuse a visual effect without an amount")
    assert(predator.effects[1].amount==1,"Repeated healing initializes a missing effect amount")
    predator.effects={}
    assert(predator.cooldowns.predator_escape_active==6 and predator.cooldowns.special_defense==75,
        "Predator defense duration and long cooldown")
    local fast,normal=fresh("predator"),fresh("predator")
    fast.enemies,fast.residents,fast.fields={}, {}, {}
    normal.enemies,normal.residents,normal.fields={}, {}, {}
    local function free_move(self,dx,dy) return {x=self.player.x+dx,y=self.player.y+dy} end
    fast._move_player_against_bodies,normal._move_player_against_bodies=free_move,free_move
    fast.cooldowns.predator_escape_active=6
    local fast_start,normal_start=fast.player.x,normal.player.x
    fast:step(.1,1,0)
    normal:step(.1,1,0)
    near((fast.player.x-fast_start)/(normal.player.x-normal_start),1.45,
        "Survival instinct increases actual movement speed by 45%")
    assert(predator:activate_form_ability(1,0) and not predator:activate_form_ability(1,0),
        "Predator ultimate attack starts once")
    assert(predator.form_action.kind=="dash" and predator.cooldowns.special_attack==55
        and predator.cooldowns.predator_frenzy_active==5,"Primordial rage starts dash and bite frenzy")
    near(predator:form_ability().damage_multiplier,3,"Primordial rage triple bite")
    near(predator:form_ability().frenzy_multiplier,1.60,"Primordial rage follow-up bite bonus")
    local restored_predator=assert(Simulation.restore(predator:snapshot()))
    assert(restored_predator.form_action.kind=="dash" and restored_predator.cooldowns.special_attack==55
        and restored_predator.cooldowns.special_defense==75
        and restored_predator.cooldowns.predator_escape_active==6
        and restored_predator.cooldowns.predator_frenzy_active==5,
        "Predator ultimate effects and both cooldowns survive checkpoint")
    local legacy_checkpoint=predator:snapshot()
    legacy_checkpoint.cooldowns.special_attack=nil
    legacy_checkpoint.cooldowns.special_defense=nil
    legacy_checkpoint.cooldowns.form_ability=12
    legacy_checkpoint.cooldowns.defense_active=3
    legacy_checkpoint.cooldowns.defense_cooldown=21
    legacy_checkpoint.cooldowns.emergency_regen_cooldown=14
    legacy_checkpoint.cooldowns.toxic_cocoon_active=3
    legacy_checkpoint.cooldowns.colony_swarm_active=3
    legacy_checkpoint.cooldowns.colony_bastion_active=3
    legacy_checkpoint.colony_bastion_hp=20
    local migrated=assert(Simulation.restore(legacy_checkpoint))
    assert(migrated.cooldowns.special_attack==12 and migrated.cooldowns.special_defense==nil
        and migrated.cooldowns.form_ability==nil and migrated.cooldowns.defense_active==nil
        and migrated.cooldowns.defense_cooldown==nil and migrated.cooldowns.emergency_regen_cooldown==nil,
        "Legacy checkpoints migrate attack cooldown and remove universal defensive timers")
    assert(migrated.cooldowns.predator_escape_active==6 and migrated.cooldowns.predator_frenzy_active==5
        and migrated.cooldowns.toxic_cocoon_active==nil and migrated.cooldowns.colony_swarm_active==nil
        and migrated.cooldowns.colony_bastion_active==nil and migrated.colony_bastion_hp==0,
        "Checkpoint restore rejects active effects belonging to other forms")
    restored_predator.stage_transition=true
    restored_predator.pending_stage_seed=restored_predator.world.seed_value+100
    assert(restored_predator:enter_next_stage(),"Predator can enter next stage")
    assert(restored_predator.cooldowns.special_attack==55 and restored_predator.cooldowns.special_defense==75
        and restored_predator.cooldowns.predator_escape_active==6 and restored_predator.cooldowns.predator_frenzy_active==5
        and not restored_predator.form_action.kind,
        "Attack/defense cooldowns and active effects survive stage transition")
    predator:_advance_dash(.24)
    local rank=predator.build:rank("devour")
    local expected_dash_damage=Catalog.scaled_damage(7+rank*5,rank)*3*1.10
    near(100-prey.hp,expected_dash_damage,
        "Primordial rage dash bite includes the predator's 10% signature damage bonus and triple ability multiplier")
    assert(not predator.form_action.kind and predator.player.x>origin.x,
        "Primordial rage performs a collision-checked dash bite")
    prey.hp,prey.tissue_budget=100,100
    local followup_damage=predator:hit_enemy(prey,Catalog.scaled_damage(12,1),"devour")
    near(followup_damage,Catalog.scaled_damage(12,1)*1.10*1.60,
        "Primordial rage multiplies the predator's 10% signature bite bonus by the 60% frenzy bonus")

    local toxic=fresh("toxic")
    toxic.fields={
        {pos=Util.copy(toxic.player),r=90,life=4,damage=3,hostile=true,kind="enemy_spore"},
        {pos=Util.copy(toxic.player),r=70,life=4,damage=3,hostile=true,kind="enemy_toxin"},
        {pos=Util.copy(toxic.player),r=70,life=4,damage=3,hostile=true,kind="enemy_projectile"},
        {pos=Util.copy(toxic.player),r=70,life=4,damage=3,hostile=false,kind="poison"},
    }
    assert(toxic:activate_form_defense(),"Osmotic cocoon activates")
    assert(#toxic.fields==2 and toxic.fields[1].kind=="enemy_projectile" and toxic.fields[2].kind=="poison"
        and toxic.cooldowns.toxic_cocoon_active==6 and toxic.cooldowns.special_defense==75,
        "Osmotic cocoon clears only nearby enemy toxin/spore clouds")
    local toxic_hp=toxic.hp
    toxic:hurt_player(100,{kind="projectile",name="Проверка осмотического кокона"})
    near(toxic.hp,toxic_hp-25,"Osmotic cocoon reduces incoming damage by 75%")
    assert(toxic:activate_form_ability(),"Toxic cataclysm activates")
    local field=toxic.fields[#toxic.fields]
    assert(field and field.kind=="rupture" and field.source=="acid")
    near(field.life,8,"Toxic cataclysm field duration")
    near(field.damage,Catalog.scaled_damage(7,1)*1.35,"Toxic cataclysm enhanced acid damage")
    near(field.rupture_strength,.40,"Toxic cataclysm slow strength")
    assert(toxic.cooldowns.special_attack==60,"Toxic cataclysm long attack cooldown")
    local toxic_enemy=assert(toxic:spawn_enemy(toxic.player,"hunter"))
    toxic_enemy.r,toxic_enemy.hp,toxic_enemy.max_hp,toxic_enemy.tissue_budget=12,100,100,100
    toxic:_update_fields(.1)
    near(toxic_enemy.rupture_strength,.40,"Toxic cataclysm applies the promised slow")
    local restored_toxic=assert(Simulation.restore(toxic:snapshot()))
    assert(restored_toxic.cooldowns.special_attack==60 and restored_toxic.cooldowns.special_defense==75
        and restored_toxic.cooldowns.toxic_cocoon_active>0 and restored_toxic.fields[#restored_toxic.fields].kind=="rupture",
        "Toxic abilities, active field and cooldowns survive checkpoint")

    local colony=fresh("colony")
    colony.build.organs.division=4
    local base_clones=#colony:clone_positions()
    assert(colony:activate_form_defense(),"Living bastion activates")
    assert(colony.cooldowns.colony_bastion_active==8 and colony.colony_bastion_hp==colony.max_hp*.70
        and colony.cooldowns.special_defense==80,"Living bastion has limited durability and long cooldown")
    assert(colony:activate_form_ability(),"Great swarm activates")
    assert(colony.cooldowns.colony_swarm_active==10 and colony.cooldowns.special_attack==65
        and #colony:clone_positions()==base_clones+2,
        "Great swarm creates two additional visible combat copies")
    local colony_base,colony_swarm=fresh("colony"),fresh("colony")
    colony_base.build.organs.division=4
    colony_swarm.build.organs.division=4
    colony_swarm.cooldowns.colony_swarm_active=10
    local base_target=assert(colony_base:spawn_enemy(Util.copy(colony_base.player),"prey"))
    local swarm_target=assert(colony_swarm:spawn_enemy(Util.copy(colony_swarm.player),"prey"))
    base_target.r,base_target.hp,base_target.max_hp,base_target.tissue_budget=12,1000,1000,1000
    swarm_target.r,swarm_target.hp,swarm_target.max_hp,swarm_target.tissue_budget=12,1000,1000,1000
    local base_clone_damage=colony_base:hit_enemy(base_target,10,"division")
    local swarm_clone_damage=colony_swarm:hit_enemy(swarm_target,10,"division")
    near(swarm_clone_damage,base_clone_damage*1.60,"Great swarm increases real clone damage by 60%")
    local restored_colony=assert(Simulation.restore(colony:snapshot()))
    near(restored_colony.colony_bastion_hp,colony.max_hp*.70,"Living bastion durability survives checkpoint")
    assert(restored_colony.cooldowns.colony_bastion_active==8 and restored_colony.cooldowns.colony_swarm_active==10
        and restored_colony.cooldowns.special_attack==65 and restored_colony.cooldowns.special_defense==80
        and #restored_colony:clone_positions()==base_clones+2,
        "Colony ultimate effects and both cooldowns survive checkpoint")
    restored_colony.stage_transition=true
    restored_colony.pending_stage_seed=restored_colony.world.seed_value+100
    assert(restored_colony:enter_next_stage(),"Colony can enter next stage")
    near(restored_colony.colony_bastion_hp,colony.max_hp*.70,"Living bastion durability survives stage transition")
    assert(restored_colony.cooldowns.colony_bastion_active==8 and restored_colony.cooldowns.colony_swarm_active==10
        and restored_colony.cooldowns.special_attack==65 and restored_colony.cooldowns.special_defense==80,
        "Colony shield, swarm and both cooldowns survive stage transition")
    local hp_before=colony.hp
    local function expected_bastion_damage(amount)
        local residual=amount*(1-colony:damage_reduction({kind="projectile"}))
        local absorbed=math.min(residual*.85,colony.colony_bastion_hp)
        return residual-absorbed,absorbed
    end
    local expected1,absorbed1=expected_bastion_damage(20)
    colony:hurt_player(20,{kind="projectile",name="Проверка бастиона"})
    near(colony.hp,hp_before-expected1,"Living bastion absorbs 85% of first hit")
    near(colony.colony_bastion_hp,colony.max_hp*.70-absorbed1,"Living bastion spends limited durability")
    local hp_before_second=colony.hp
    local expected2=expected_bastion_damage(1000)
    colony:hurt_player(1000,{kind="projectile",name="Проверка бастиона"})
    near(colony.hp,hp_before_second-math.min(hp_before_second,expected2),
        "Living bastion allows damage through after its finite shield is depleted")
    assert(colony.colony_bastion_hp==0 and colony.cooldowns.colony_bastion_active==0,
        "Living bastion ends when its finite shield is depleted")

    local hybrid=Simulation.new(147,nil,nil,"predator",{form="predator",branch="predator",seed=147})
    hybrid.build.organs.osmotic_vacuole=6
    hybrid.build.adaptations.catalysis=3
    hybrid.build.stats.evolutions.osmotic_vacuole=true
    assert(not hybrid.build:evolved("osmotic_vacuole") and not hybrid:form_ability().id
        and not hybrid:form_defense().id,
        "A foreign signature organ never unlocks another form's ultimate buttons")
    local hollow_colony=fresh("colony")
    hollow_colony.build.organs.division=0
    assert(hollow_colony:form_defense().id=="colony_living_bastion"
        and not hollow_colony:form_defense_ready() and not hollow_colony:activate_form_defense(),
        "Living bastion remains unlocked but cannot activate without living copies")
    assert(Catalog.FORM_SPECIALIZATIONS.colony.defense.capacity_fraction==.70,
        "Colony bastion capacity is raised to 55 percent after balance review")
    assert(Catalog.FORM_SPECIALIZATIONS.colony.evolution.maximum_reduction==.12,
        "Collective mind membrane reduction cap is raised to nine percent")
    print("MICROGEN FORM ULTIMATE ABILITIES READY")
    print("MICROGEN COLONY BALANCE READY")
end

local function validate_signature_organs()
    local function near(a,b,msg) assert(math.abs(a-b)<.00001,msg..": "..tostring(a)) end
    local function fresh(form)
        local sim=Simulation.new(147,nil,nil,form,{form=form,branch=form,seed=147})
        sim.enemies,sim.residents,sim.fields={}, {}, {}
        return sim
    end
    local function enemy(sim,x,kind,hp,r)
        local e=assert(sim:spawn_enemy({x=sim.player.x+x,y=sim.player.y},kind))
        e.hp,e.max_hp,e.r,e.tissue_budget=hp,100,r,100
        return e
    end
    local sim=fresh("toxic")
    sim.build.organs.chemoreceptor_ridge=1
    local weak=enemy(sim,50,"hunter",50,sim:body_radius())
    local prey=enemy(sim,100,"prey",8,8)
    sim:_update_chemoreceptor()
    assert(sim:is_chemoreceptor_marked(prey) and not sim:is_chemoreceptor_marked(weak),"Prefer absorbable target")
    near(sim:marked_bite_multiplier(prey),1.08,"Base marked bite")
    near(sim.cooldowns.chemoreceptor_mark,4,"Retarget interval")
    near(sim.signature_mark_until-sim.elapsed,2.5,"Base mark duration")
    local saved=assert(Simulation.restore(sim:snapshot()))
    assert(saved:is_chemoreceptor_marked(saved.enemies[2]),"Mark survives checkpoint")
    sim.build.organs.chemoreceptor_ridge=6
    sim.build.specializations.chemoreceptor_ridge="chemoreceptor_deep_sensor"
    local radius,duration,bonus=sim:chemoreceptor_parameters()
    near(radius,264,"Deep sensor");near(duration,3.2,"Rank three");near(bonus,.12,"Rank six")
    sim.build.specializations.chemoreceptor_ridge="chemoreceptor_neural_sight"
    radius,duration=sim:chemoreceptor_parameters()
    near(radius,220,"Exclusive specialization");near(duration,4.2,"Neural sight")
    local prev=sim.signature_mark_id
    sim:_update_chemoreceptor()
    assert(sim.signature_mark_id==prev,"No premature retarget")
    sim.build.organs.chemoreceptor_ridge=nil
    assert(not sim:is_chemoreceptor_marked(prey),"Removed organ loses mark")

    local toxic=fresh("toxic")
    toxic.build.organs.osmotic_vacuole=6
    toxic.build.adaptations.catalysis=3
    toxic.build.specializations.osmotic_vacuole="vacuole_stable_chamber"
    assert(toxic.build:evolve("osmotic_vacuole"),"Vacuole charge fixture must receive its own ultimate evolution")
    local a=enemy(toxic,30,"hunter",100,10)
    toxic:hit_enemy(a,1,"acid")
    toxic:hit_enemy(a,1,"acid")
    assert(toxic:vacuole_charge_count()==1,"Repeated ticks cannot farm charges")
    near(toxic.vacuole_charges[1]-toxic.elapsed,26,"Stable chamber")
    for i=1,5 do local e=enemy(toxic,40+i,"hunter",100,10);toxic:hit_enemy(e,1,"infection") end
    assert(toxic:vacuole_charge_count()==4,"Rank six cap")
    local restored=assert(Simulation.restore(toxic:snapshot()))
    assert(restored:vacuole_charge_count()==4,"Charges survive checkpoint")
    toxic.build.specializations.osmotic_vacuole="vacuole_hyperosmotic_sac"
    assert(toxic:activate_form_ability())
    local f=toxic.fields[1]
    near(f.life,9,"Cataclysm duration includes four stored charges")
    local base=(75+9)*toxic.build:specialization_value("acid","radius_mult")*toxic:ability_scale()
    near(f.r,base*2.0*1.32*1.15,"Cataclysm radius includes ability and vacuole charge multipliers")
    near(f.damage,Catalog.scaled_damage(7,1)*1.35,"Cataclysm damage multiplier")
    assert(toxic:vacuole_charge_count()==0,"Activation consumes charges")
    toxic.elapsed=8
    toxic:_vacuole_charge(a)
    assert(toxic:vacuole_charge_count()==1,"Target can charge again after eight seconds")
    toxic.elapsed=35
    assert(toxic:vacuole_charge_count()==0,"Expired charges disappear after their full lifetime")

    local colony=fresh("predator")
    colony.build.organs.division=4
    colony.build.organs.synaptic_node=6
    local target=enemy(colony,100,"hunter",100,10)
    local hits={}
    colony.hit_enemy=function(_,e,amount,source) hits[#hits+1]=amount;return amount end
    colony:_synaptic_hit(target,10,1)
    colony:_synaptic_hit(target,10,1)
    colony:_synaptic_hit(target,10,2)
    colony:_synaptic_hit(target,10,3)
    colony:_synaptic_hit(target,10,4)
    colony:_synaptic_hit(target,10,5)
    colony:_synaptic_hit(target,10,6)
    near(hits[1],10,"First copy");near(hits[2],10,"Same copy cannot stack")
    near(hits[3],10.5,"Second copy");near(hits[6],12,"Rank six cap");near(hits[7],12,"Sixth copy capped")
    colony.elapsed=2.01
    colony:_synaptic_hit(target,10,1)
    near(hits[8],10,"Coordination expires")
    colony.build.specializations.synaptic_node="synapse_branched_network"
    local r=colony:synaptic_parameters()
    near(r,316.8,"Branched network radius")
    colony.build.specializations.synaptic_node="synapse_protective_network"
    near(colony:damage_reduction({kind="projectile"}),.015,"Gear protection in hybrid")
    colony.build.adaptations.armor=6
    near(colony:damage_reduction({kind="projectile"}),.6,"Armor cap")
    assert(not colony:form_ability().id and not colony:form_defense().id and colony:form_passive().id=="feast",
        "A signature organ does not unlock ultimate abilities before the matching evolution")
    print("MICROGEN SIGNATURE ORGANS READY")
end

local function validate_form_evolutions_and_synergies()
    local function near(a,b,label) assert(math.abs(a-b)<.00001,label..": "..tostring(a)) end
    local function fresh(form)
        local sim=Simulation.new(147,nil,nil,form,{form=form,branch=form,seed=147})
        sim.enemies,sim.fields,sim.residents={},{},{}
        sim.build.organ_capacity=40
        return sim
    end
    local function target(sim)
        local e=assert(sim:spawn_enemy({x=sim.player.x+100,y=sim.player.y},"hunter"))
        e.r,e.hp,e.max_hp,e.tissue_budget=10,100,100,100
        return e
    end
    local function evolve(sim,id,adapt)
        sim.build.organs[id]=5;sim.build.adaptations[adapt]=3
        assert(not sim.build:evolve(id),"Rank five is insufficient")
        sim.build.organs[id]=6;sim.build.adaptations[adapt]=2
        assert(not sim.build:evolve(id),"Adaptation rank two is insufficient")
        sim.build.adaptations[adapt]=3
        sim.reward_queue={{tier=2,token="form-evolution-fixture"}}
        sim.reward_options={}
        local options=sim:prepare_reward()
        assert(options[1].kind=="evolution" and options[1].id==id,"Own form evolution offered through reward")
        assert(sim:claim_reward(1) and sim.build:evolved(id),"Reward activates evolution")
        assert(not sim.build:evolve(id),"Evolution cannot be claimed twice")
    end
    local function equipment_roundtrip(sim,id,adapt,form)
        local profile=SaveStore.defaults()
        profile.organism=nil
        profile.legacy=Legacy.defaults()
        profile.legacy.selected_form=form
        profile.checkpoint={build=sim.build:to_dict()}
        local state,err=StageRewards.capture_equipment(profile,sim.build)
        assert(state,err or "Evolved equipment must be capturable")
        local found=false
        for _,part in ipairs(state.equipped) do if part.kind==id and part.evolved then found=true end end
        assert(found,"Evolution flag must survive family equipment capture")
        local family=Build.new()
        family.form=form
        family.unlocked=Util.copy(Catalog.base_unlocked())
        StageRewards.apply_equipment(state,family)
        assert(family:rank(id)==6 and family.stats.evolutions[id],"Family equipment must restore evolved organ")
        assert(not family:evolved(id),"Evolution stays dormant until its passive requirement is met")
        family.adaptations[adapt]=3
        assert(family:evolved(id),"Restored evolution activates again when its requirement is met")
    end
    -- Два готовых обычных рецепта и высшая форма: в редкой награде
    -- возможен альтернативный выбор, но нельзя получить две награды.
    local choice=fresh("predator")
    choice.build.organs.chemoreceptor_ridge=6
    choice.build.organs.tentacle=6
    choice.build.organs.acid=6
    choice.build.adaptations.magnet=3
    choice.build.adaptations.armor=3
    choice.reward_queue={{tier=3,token="mg12-evolution-choice"}}
    choice.reward_options={}
    local options=choice:prepare_reward()
    assert(#options==3 and options[1].kind=="evolution" and options[1].id=="chemoreceptor_ridge"
        and options[2].kind=="evolution" and (options[2].id=="tentacle" or options[2].id=="acid") and options[3].kind=="temporary",
        "Rare reward must offer a second eligible evolution and preserve temporary mutation")
    local restored=assert(Simulation.restore(choice:snapshot()))
    local restored_options=restored:prepare_reward()
    assert(#restored_options==3 and restored_options[1].id==options[1].id
        and restored_options[2].id==options[2].id and restored_options[3].id==options[3].id,
        "Evolution choices must survive checkpoint restore")
    local alternative=options[2].id
    assert(restored:claim_reward(2) and restored.build:evolved(alternative)
        and not restored.build:evolved("chemoreceptor_ridge") and not restored:claim_reward(1),
        "Alternative evolution consumes exactly one reward")
    local seen={}
    for n=1,16 do
        choice.reward_queue={{tier=3,token="mg12-diversity-"..n}}
        choice.reward_options={}
        local rolled=choice:prepare_reward()
        seen[rolled[2].id]=true
        assert(rolled[1].id=="chemoreceptor_ridge" and rolled[2].id~=rolled[1].id)
    end
    assert(seen.tentacle and seen.acid,"Both eligible alternatives must be accessible")
    choice.reward_queue={{tier=2,token="mg12-normal-choice"}}
    choice.reward_options={}
    options=choice:prepare_reward()
    assert(options[1].id=="chemoreceptor_ridge" and options[2].kind=="temporary",
        "Tier two preserves the existing reward structure")
    print("MICROGEN MG12 EVOLUTION CHOICE READY")
    local temp=fresh("predator")
    assert(#temp.build:evolution_candidates()==0)
    local seen_temporary={}
    for n=1,16 do
        temp.reward_queue={{tier=3,token="mg12-temp-"..n}}
        temp.reward_options={}
        local choices=temp:prepare_reward()
        assert(#choices==3 and choices[1].kind=="temporary" and choices[2].kind=="mutation"
            and choices[3].kind=="temporary" and choices[1].id~=choices[3].id
            and choices[1].quality==choices[3].quality,
            "Legendary reward must retain a regular mutation and offer two distinct temporary choices")
        seen_temporary[choices[3].id]=true
    end
    local variants=0
    for _ in pairs(seen_temporary) do variants=variants+1 end
    assert(variants>=2,"Alternative temporary rewards must vary")
    local selected=temp.reward_options[3].id
    local restored_temp=assert(Simulation.restore(temp:snapshot()))
    assert(restored_temp:prepare_reward()[3].id==selected)
    assert(restored_temp:claim_reward(3) and restored_temp.build:temporary_mutation_rank(selected)==1
        and not restored_temp:claim_reward(1),"Only one temporary choice may be claimed")
    -- Полный набор без доступных повышений: никаких новых эффектов и
    -- никакого обхода лимита трёх мутаций.
    temp.build.temporary_mutations={}
    for i=1,3 do
        temp.build.temporary_mutations[i]={id=Catalog.TEMP_MUTATION_IDS[i],rank=3,quality=3}
    end
    temp.reward_queue={{tier=3,token="mg12-temp-full"}}
    temp.reward_options={}
    for _,option in ipairs(temp:prepare_reward()) do assert(option.kind~="temporary") end
    assert(#temp.build.temporary_mutations==3)
    temp.build.temporary_mutations={}
    temp.reward_queue={{tier=2,token="mg12-temp-epic"}}
    temp.reward_options={}
    local count=0
    for _,option in ipairs(temp:prepare_reward()) do if option.kind=="temporary" then count=count+1 end end
    assert(count==1,"Epic reward must retain its previous temporary choice")
    print("MICROGEN MG12 TEMPORARY CHOICE READY")
    local pred=fresh("predator")
    pred.build.branch="toxic"
    evolve(pred,"chemoreceptor_ridge","magnet")
    near(pred:form_ability().cooldown, 55,"Primordial rage cooldown")
    near(pred.build:power("chemoreceptor_ridge"),1,"No generic damage multiplier on form evolution")
    local restored=assert(Simulation.restore(pred:snapshot()))
    near(restored:form_ability().cooldown, 55,"Evolution survives reload")
    equipment_roundtrip(pred,"chemoreceptor_ridge","magnet","predator")
    local foreign=fresh("toxic")
    foreign.build.organs.chemoreceptor_ridge=6
    foreign.build.adaptations.magnet=3
    assert(not foreign.build:evolve("chemoreceptor_ridge"),"Foreign form cannot evolve signature")
    foreign.build.stats.evolutions.chemoreceptor_ridge=true
    assert(not foreign.build:evolved("chemoreceptor_ridge") and not foreign:form_ability().id and not foreign:form_defense().id,
        "Foreign evolved organ never unlocks another form's ultimate abilities")
    local toxic=fresh("toxic")
    evolve(toxic,"osmotic_vacuole","catalysis")
    assert(toxic:activate_form_ability())
    near(toxic.fields[1].life,8,"Toxic cataclysm duration")
    near(toxic.fields[1].rupture_strength,.40,"Toxic cataclysm slow")
    near(toxic.fields[1].damage,Catalog.scaled_damage(7,1)*1.35,"Toxic cataclysm enhanced DPS")
    local e=target(toxic);e.pos=toxic.player
    toxic:_update_fields(.1)
    near(e.rupture_strength,.40,"Toxic cataclysm slows actual target")
    equipment_roundtrip(toxic,"osmotic_vacuole","catalysis","toxic")
    local colony=fresh("colony")
    evolve(colony,"synaptic_node","armor")
    colony.build.organs.division=4
    colony.build.organs.barrier=4
    assert(Util.index(colony.build:active_synergies(),"shared_shell"),
        "High-rank colony barrier keeps its defensive synergy active")
    near(colony:form_ability().cooldown,65,"Great swarm cooldown")
    near(colony:damage_reduction({kind="projectile"}),colony.build:passive("armor")+.12,"Collective defense")
    colony.build.adaptations.armor=6
    near(colony:damage_reduction({kind="projectile"}),.60,"Armor cap")
    equipment_roundtrip(colony,"synaptic_node","armor","colony")
    local base_clone_count=#colony:clone_positions()
    assert(colony:activate_form_ability())
    assert(colony.cooldowns.colony_swarm_active==10 and #colony:clone_positions()==base_clone_count+2,
        "Great swarm adds two temporary combat copies")
    local reload=assert(Simulation.restore(colony:snapshot()))
    assert(reload.cooldowns.colony_swarm_active==10 and #reload:clone_positions()==base_clone_count+2,
        "Temporary combat copies and their timer survive checkpoint")
    local cap_target=target(colony)
    cap_target.tissue_budget=1
    local swarm_actual=colony:hit_enemy(cap_target,100,"division")
    near(swarm_actual,1.8,"Great swarm respects the colony form-specific tissue damage budget")
    near(colony:hit_enemy(cap_target,100,"division"),0,
        "Repeated clone hits cannot bypass an exhausted tissue budget")
    near(cap_target.tissue_budget,0,"Great swarm consumes only the shared form-specific tissue budget")
    print("MICROGEN TISSUE DAMAGE CAP READY")

    pred.build.organs.enzymes=1
    local marked=target(pred)
    pred.signature_mark_id,pred.signature_mark_until=marked.id,pred.elapsed+3
    pred:_apply_enzymes(marked,4)
    near(marked.enzyme_time,5,"Marked enzyme duration")
    pred:_apply_enzymes(marked,4)
    near(marked.enzyme_time,5,"Enzyme duration not multiplied repeatedly")
    local unmarked=target(pred)
    pred:_apply_enzymes(unmarked,4);near(unmarked.enzyme_time,4,"Unmarked duration")
    pred.build.organs.osmotic_vacuole=1
    marked.infect=2
    pred.cooldowns.special_attack=8
    pred.vacuole_charges={pred.elapsed+10}
    pred:hit_enemy(marked,1,"devour")
    near(pred.cooldowns.special_attack,7,"Acid bite refund")
    assert(pred:vacuole_charge_count()==1,"Acid bite must not consume a vacuole charge")
    pred:hit_enemy(marked,1,"devour")
    near(pred.cooldowns.special_attack,7,"Acid bite cooldown prevents repeat")
    pred.cooldowns.acid_bite=0;marked.infect=0;pred.fields={}
    pred:hit_enemy(marked,1,"devour")
    near(pred.cooldowns.special_attack,7,"Unpoisoned bite does not refund")
    pred.build.organs.synaptic_node=1;pred.build.organs.barrier=1;pred.build.organs.division=1
    local base=Catalog.scaled_damage(14,1)*pred.build:power("barrier")
    near(pred:barrier_capacity(),base*1.2,"Two clones increase shield")
    pred.build.organs.division=4
    near(pred:barrier_capacity(),base*1.3,"Shield cap")
    pred.build.organs.division=nil
    near(pred:barrier_capacity(),base,"No copies, no shield bonus")
    local protected,unprotected=fresh("toxic"),fresh("toxic")
    for _,probe in ipairs({protected,unprotected}) do
        probe.build.organs.synaptic_node=1;probe.build.organs.barrier=1;probe.build.organs.division=1
        probe.hp=100
    end
    unprotected.build.active_synergies=function() return {} end
    protected:hurt_player(100,{kind="projectile"})
    unprotected:hurt_player(100,{kind="projectile"})
    assert(protected.hp>unprotected.hp,"Shared shell must reduce actual damage through the barrier, not only the preview value")
    -- Сохраняем прежний каталог полностью, включая порядок старых рецептов;
    -- MG-26 дополняет его, но не отменяет проверку старых механик.
    local previous_evolutions={"tentacle","acid","spikes","pulse","infection","electric",
        "chemoreceptor_ridge","osmotic_vacuole","synaptic_node"}
    local previous_synergies={"enzyme_bite","conductive_bath","barbed_cilia","shield_pulse",
        "metabolic_colony","ferment_cloud","acid_grasp","spike_pulse","toxic_colony",
        "spore_feast","enzyme_target","acid_bite","shared_shell"}
    for i,id in ipairs(previous_evolutions) do
        assert(Catalog.EVOLUTION_IDS[i]==id and Catalog.EVOLUTIONS[id],"Previous evolution must remain: "..id)
    end
    for i,id in ipairs(previous_synergies) do
        assert(Catalog.SYNERGY_IDS[i]==id and Catalog.SYNERGIES[id],"Previous synergy must remain: "..id)
    end
    assert(#Catalog.EVOLUTION_IDS==11 and #Catalog.SYNERGY_IDS==16,"MG-26 adds two evolutions and three synergies")
    for _,id in ipairs({"cilia","barrier"}) do assert(Catalog.EVOLUTIONS[id],"Missing MG-26 evolution: "..id) end
    for _,id in ipairs({"neural_lash","spore_fan","catalytic_shield"}) do
        assert(Catalog.SYNERGIES[id],"Missing MG-26 synergy: "..id)
    end
    local function barrier_damage(rank)
        local probe=fresh("colony")
        probe.build.organs.division=nil
        probe.build.organs.synaptic_node=nil
        probe.build.organs.barrier=rank
        probe.build.adaptations.armor=nil
        probe.hp=probe.max_hp
        local source={kind="projectile",name="synthetic capacity probe",pos=probe.player,id=9903}
        local capacity=probe:barrier_capacity()
        near(probe:damage_reduction(source),0,"Isolated barrier probe has no passive armor")
        probe:hurt_player(80,source)
        local damage=probe.max_hp-probe.hp
        near(damage,math.max(0,80-capacity),"Barrier absorbs only its remaining capacity")
        return capacity,damage
    end
    local capacity_two,damage_two=barrier_damage(2)
    local capacity_four,damage_four=barrier_damage(4)
    assert(capacity_four>capacity_two and damage_four<damage_two,
        "Higher barrier rank must block more when one hit exceeds the lower capacity")
    -- MG-80: серия ударов, переполнение, таймер, импульс, сохранение и стадии.
    local shield=fresh("colony")
    shield.build.organs.division=nil
    shield.build.organs.synaptic_node=nil
    shield.build.organs.barrier=2
    shield.build.adaptations.armor=nil
    local source={kind="projectile",name="Проверка щита",pos=shield.player}
    local cap=shield:barrier_capacity()
    local health=shield.hp
    near(shield:damage_reduction(source),0,"MG80 isolated damage")
    shield:hurt_player(cap*.25,source)
    near(shield:barrier_status(),cap*.75,"MG80 first weak hit")
    near(shield.hp,health,"MG80 health protected")
    near(shield.cooldowns.barrier or 0,0,"MG80 no early cooldown")
    shield:hurt_player(cap*.25,source)
    near(shield:barrier_status(),cap*.5,"MG80 second weak hit")
    near(shield.hp,health,"MG80 consecutive protection")
    local saved=shield:snapshot()
    shield=assert(Simulation.restore(saved))
    near(shield:barrier_status(),cap*.5,"MG80 restore partial shield")
    shield.build.organs.barrier=4
    near(shield:barrier_status(),shield:barrier_capacity()*.5,"MG80 preserve fraction on upgrade")
    shield.build.organs.barrier=2
    shield.stage_transition=true
    shield.pending_stage_seed=148
    assert(shield:enter_next_stage())
    near(shield:barrier_status(),cap*.5,"MG80 preserve partial shield across stage")
    source.pos=shield.player
    shield:hurt_player(cap*.5+3,source)
    near(shield.hp,health-3,"MG80 overflow")
    near(shield:barrier_status(),0,"MG80 depleted")
    near(shield.cooldowns.barrier,8,"MG80 cooldown begins after depletion")
    shield:hurt_player(2,source)
    near(shield.hp,health-5,"MG80 depleted shield does not block")
    near(shield.cooldowns.barrier,8,"MG80 damage does not restart cooldown")
    shield:advance_barrier(2)
    shield=assert(Simulation.restore(shield:snapshot()))
    near(shield.cooldowns.barrier,6,"MG80 preserve cooldown in checkpoint")
    shield.stage_transition=true
    shield.pending_stage_seed=149
    assert(shield:enter_next_stage())
    near(shield.cooldowns.barrier,6,"MG80 preserve cooldown across stage")
    shield.enemies={}
    shield:_pulse(1,1,1,{"shield_pulse"})
    near(shield.cooldowns.barrier,4,"MG80 pulse shortens cooldown")
    shield:advance_barrier(3.9)
    near(shield:barrier_status(),0,"MG80 no protection before ready")
    shield:advance_barrier(.2)
    near(shield:barrier_status(),cap,"MG80 full recovery")
    local legacy=shield:snapshot()
    legacy.barrier_fraction=nil
    legacy.cooldowns.barrier=4
    local migrated=assert(Simulation.restore(legacy))
    near(migrated:barrier_status(),0,"MG80 old cooldown migration")
    migrated:advance_barrier(4)
    near(migrated:barrier_status(),cap,"MG80 old save recovery")
    legacy.cooldowns.barrier=0
    near(assert(Simulation.restore(legacy)):barrier_status(),cap,"MG80 old ready shield")
    print("MICROGEN MG80 SHIELD READY partial=1 overflow=1 cooldown=1 pulse=1 stage=1 save=1 migration=1")
    print("MICROGEN FORM EVOLUTIONS SYNERGIES READY")
end
-- Изолированная проверка цепочки стадий; не измеряет боевую сложность.
local function validate_stage_progression()
    for _, scenario in ipairs(BRANCHES) do
        local sim=Simulation.new(147,nil,nil,scenario.form,{form=scenario.form,branch=scenario.form,seed=147})
        for stage=1,2 do
            sim.enemies={}
            local target=sim:stage_miniboss_target()
            assert(#sim.world.nests>=target*2,"Not enough nests for stage progression")
            for n=1,target do
                for j=1,n*2 do sim.world.nests[j].used=true end
                sim:_update_minibosses()
                assert(sim.minibosses_spawned==n,"Miniboss gate")
                assert(sim.enemies[#sim.enemies].kind=="miniboss")
                sim:_die(#sim.enemies,false)
                assert(sim.minibosses_defeated==n,"Miniboss defeat gate")
            end
            local boss=assert(sim:spawn_enemy(sim.world.boss_pos,"boss"))
            assert(boss.kind=="boss")
            sim:_die(#sim.enemies,false)
            assert(sim.stage_transition and sim.boss_reward.organ,"Boss defeat must unlock stage")
            settle_stage(sim)
            assert(sim.stage_index==stage+1 and not sim.stage_transition and sim.minibosses_defeated==0,"Stage transition/reset")
        end
        print("MICROGEN STAGE PROGRESSION READY form="..scenario.form.." stage="..sim.stage_index)
    end
end


local function validate_world_label_layout()
    local width,height=Scene.layout_width,Scene.layout_height
    local fake=setmetatable({x=0,y=0,scale=1,hud_visible=true},Scene)
    fake.project=function(_,p) return p.x,p.y end
    Scene.reset_world_label_layout(fake)
    local anchor={x=420,y=height-320}
    -- Reserve a nest/organism silhouette directly under the original anchor.
    Scene.reserve_world_label_obstacle(fake,anchor,32,32)
    local first=Scene.place_world_label(fake,anchor,"ГНЕЗДО ПИТАНИЯ",.72)
    local second=Scene.place_world_label(fake,{x=anchor.x+18,y=anchor.y-4},"АТАКА БОССА",.83)
    local a,b=fake.world_label_positions[1],fake.world_label_positions[2]
    assert(a and b,"World labels must be registered")
    local function clear_of_hud(label)
        return not (label.x-label.width*.5<900 and label.y+label.height*.5>height-374)
    end
    local function overlap(left,right,padding)
        return math.abs(left.x-right.x)<(left.width+right.width)*.5+padding
            and math.abs(left.y-right.y)<(left.height+right.height)*.5+padding
    end
    assert(clear_of_hud(a) and clear_of_hud(b),"World labels must not cover the HUD")
    assert(not overlap(a,b,10),"World labels must not overlap one another")
    local obstacle=fake.world_label_obstacles[1]
    assert(not overlap(a,obstacle,8) and not overlap(b,obstacle,8),
        "World labels must not cover reserved object silhouettes")
    assert(first and second,"World label placement must return world positions")
    local right,top=width-110,height-60
    fake.hud_right,fake.hud_top=right,top
    local third=Scene.place_world_label(fake,{x=right-442,y=top-97},"СПОРОВОЕ КОЛЬЦО",.83)
    local c=fake.world_label_positions[3]
    assert(third and c and not (c.x+c.width*.5>right-560 and c.y+c.height*.5>top-210),
        "World labels must avoid minimap and top-right buttons, including safe area")
    -- Редкая клетка не получает чужой далёкий якорь, даже если
    -- свободное место имеется в другой части экрана.
    Scene.reset_world_label_layout(fake)
    fake.hud_visible=false
    local near_anchor={x=width*.5,y=height*.5}
    local local_label=Scene.place_world_label(fake,near_anchor,"Симбионт",.68,128)
    assert(local_label and #fake.world_label_positions==1)
    local local_slot=fake.world_label_positions[1]
    assert((local_slot.x-near_anchor.x)^2+(local_slot.y-near_anchor.y)^2<=128^2)
    Scene.reset_world_label_layout(fake)
    Scene.reserve_world_label_obstacle(fake,near_anchor,300,300)
    assert(not Scene.place_world_label(fake,near_anchor,"Симбионт",.68,128)
        and #fake.world_label_positions==0,"Local labels must not jump to a remote object")
    print("MICROGEN MG29 LOCAL LABEL READY limit=128 blocked=1")
    print("MICROGEN WORLD LABEL LAYOUT READY hud=clear objects=clear labels=2")
end

local function validate_mg14_boss_phases()
    for _,seed in ipairs({147,347,947}) do
        local sim=Simulation.new(seed)
        sim.stage_index=4
        sim._safe_zone=function() return false end
        sim._feedback=function() end
        local boss=assert(sim:spawn_enemy(sim.player,"boss"))
        local base=sim:boss_attack()
        local names={}
        local function charge(hp,phase)
            boss.hp=boss.max_hp*hp
            boss.shot_cd=0
            boss.boss_windup=0
            sim:_boss_windup(boss,.01)
            assert(boss.boss_phase==phase and boss.boss_windup==1.1,"Boss phase charge")
            local attack=sim:boss_charged_attack(boss)
            names[phase]=attack.name
            return attack
        end
        local first=charge(.95,1)
        assert(first==base,"Initial archetype")
        boss.hp=boss.max_hp*.30
        assert(sim:boss_charged_attack(boss)==first,"Damage cannot change the announced attack")
        local saved=assert(Simulation.restore(sim:snapshot()))
        local restored
        for _,e in ipairs(saved.enemies) do if e.id==boss.id then restored=e end end
        assert(restored and restored.boss_phase==1 and saved:boss_charged_attack(restored).name==first.name,
            "Charged pattern survives checkpoint")
        local shots=0
        sim._shot=function(_,_,_,damage) assert(damage==13,"Projectile damage");shots=shots+1 end
        sim:_boss_windup(boss,1.1)
        assert(shots==first.count and boss.boss_exposed==1.5,"Telegraph must match fired pattern")
        charge(.65,2)
        charge(.30,3)
        assert(names[1]~=names[2] and names[1]~=names[3] and names[2]~=names[3],"Three distinct patterns")
        assert(charge(.85,3).name==names[3],"Regeneration must not revert a phase")
        assert(sim:boss_attack()==base,"Reward archetype remains stable")
        boss.boss_pattern=nil
        assert(sim:boss_charged_attack(boss)==base,"Legacy pending charge")
        sim.stage_index=3
        assert(charge(.20,1)==sim:boss_attack(),"Early stages retain their pattern")
    end
    print("MICROGEN MG14 BOSS PHASES READY seeds=3 phases=3 checkpoint=1")
end

local function validate_mg14_miniboss_patterns()
    local sim=Simulation.new(147)
    sim.stage_index=4
    sim._feedback=function() end
    local enemy=assert(sim:spawn_enemy({x=sim.player.x+200,y=sim.player.y},"miniboss"))
    for _,pattern in ipairs({"fan","ring"}) do
        enemy.traits=pattern=="fan" and {"toxic"} or {"spores"}
        enemy.shot_cd,enemy.mini_windup=0,0
        local fired={}
        sim._shot=function(_,_,velocity,damage)
            assert(damage==7,"Legacy miniboss projectile damage")
            fired[#fired+1]=velocity
        end
        sim:_miniboss_windup(enemy,.01,200)
        assert(enemy.mini_pattern==pattern and enemy.mini_windup==.65 and #fired==0,"Warning before fire")
        local angle=enemy.mini_angle
        local attack=sim:miniboss_charged_attack(enemy)
        local saved=assert(Simulation.restore(sim:snapshot()))
        local restored
        for _,e in ipairs(saved.enemies) do if e.id==enemy.id then restored=e end end
        assert(restored and restored.mini_angle==angle and restored.mini_pattern==pattern and restored.mini_windup==.65,
            "Miniboss warning persists")
        enemy.traits={}
        sim:_miniboss_windup(enemy,.65,200)
        assert(#fired==5 and enemy.shot_cd==1.5,"Five projectiles and legacy cooldown")
        for i,v in ipairs(fired) do
            local a=sim:boss_ray_angle(angle,attack,i-1)
            assert(math.abs(v.x-math.cos(a)*100)<.001 and math.abs(v.y-math.sin(a)*100)<.001,
                "Warning geometry matches shot")
        end
        sim:_miniboss_windup(enemy,.85,200)
        assert(enemy.mini_windup==.65 or enemy.shot_cd<=.650001,"Warning within cooldown")
        enemy.shot_cd=0
        sim:_miniboss_windup(enemy,.01,200)
        local before=#fired
        sim:_miniboss_windup(enemy,.65,850)
        assert(enemy.mini_windup==0 and #fired==before,"Cancel beyond attack range")
    end
    sim.stage_index=3
    enemy.shot_cd=0
    local count=0
    sim._shot=function() count=count+1 end
    sim:_miniboss_windup(enemy,.01,200)
    assert(count==5,"Early stage preserves immediate ring")
    print("MICROGEN MG14 MINIBOSS PATTERNS READY patterns=2 rays=5 checkpoint=1")
end

local function validate_mg15_elite_economy()
    -- Независимые семейства; одинаковое число убийств и разное число
    -- появившихся/поверженных элит. Старые балансы не пересчитываются.
    for i,scenario in ipairs({
        {spawned=0,defeated=0,credited=0},
        {spawned=2,defeated=0,credited=0},
        {spawned=2,defeated=1,credited=2},
        {spawned=2,defeated=2,credited=4},
    }) do
        local records,fail={},false
        local backend={
            get_save_file=function(_,name) return name end,
            load=function(path) return Util.copy(records[path]) end,
            save=function(path,data)
                if fail then return false end
                records[path]=Util.copy(data)
                return true
            end,
        }
        local store=SaveStore.new("mg15_elite_economy",backend)
        assert(store:create_family("Проверка","predator"))
        local sim=Simulation.new(147,nil,nil,"predator",{form="predator",branch="predator",seed=147})
        sim.family_id=store:family_id()
        sim.outcome,sim.elapsed,sim.kills="death",45,8
        sim.minibosses_spawned,sim.minibosses_defeated=scenario.spawned,scenario.defeated
        -- Моделируем уже сохранённые события GUI, а не повторную выдачу.
        local profile=Util.copy(store.profile)
        profile.organium=17+scenario.credited
        for n=1,scenario.defeated do
            profile.credited[#profile.credited+1]=sim.run_id..":organium:elite:"..n
        end
        assert(store:write_profile(profile))
        local expected=19+scenario.credited
        fail=true
        assert(not store:finish_run(sim) and store.profile.organium==17+scenario.credited)
        fail=false
        assert(store:finish_run(sim) and store.profile.organium==expected)
        local reopened=SaveStore.new("mg15_elite_economy",backend)
        reopened:load_profile()
        assert(reopened.profile.organium==expected and reopened.profile.runs==1)
        assert(reopened:finish_run(sim) and reopened.profile.organium==expected and reopened.profile.runs==1)
        print(string.format("MICROGEN MG15 ELITE ECONOMY CASE spawned=%d defeated=%d credited=%d final_delta=2",scenario.spawned,scenario.defeated,scenario.credited))
    end
    print("MICROGEN MG15 ELITE ECONOMY READY cases=4 checkpoint=1")
end

local function validate_mg15_research_progress()
    local records,fail={},false
    local backend={
        get_save_file=function(_,name) return name end,
        load=function(path) return Util.copy(records[path]) end,
        save=function(path,data)
            if fail then return false end
            records[path]=Util.copy(data)
            return true
        end,
    }
    local store=SaveStore.new("mg15_research",backend)
    assert(store:create_family("Исследования","predator"))
    assert(store:focus_research("folds"))
    local progress=Legacy.focus_progress(store.profile)
    assert(progress.id=="folds" and progress.requires[1]=="sensory" and not progress.ready)
    assert(store:bank(4) and store:research("sensory"))
    assert(store.profile.cores==0 and Legacy.focus_progress(store.profile).remaining==6)
    assert(store:bank(6))
    fail=true
    assert(not store:research("folds") and store.profile.cores==6)
    fail=false
    assert(store:research("folds") and store.profile.cores==0 and store.profile.legacy.focus=="")
    assert(store:bank(4) and store:research("memory"))
    local sim=Simulation.new(147,nil,nil,"predator",{form="predator",branch="predator",seed=147})
    local imprint={id="devour",recipe=sim.player_genome,origin={generation=1,biome=1,elapsed=60}}
    local profile=Util.copy(store.profile)
    profile.legacy.imprints={imprint}
    profile.legacy.pending={imprint}
    for i=1,Legacy.MAX_PENDING_QUEUE do profile.legacy.pending_queue[i]={imprint} end
    assert(store:write_profile(profile) and not Legacy.can_start(store.profile))
    assert(store:claim_imprint("devour") and Legacy.can_start(store.profile))
    for i=1,3 do assert(store:claim_imprint("devour")) end
    assert(store.profile.legacy.knowledge.structure==3)
    assert(store:focus_research("colony") and Legacy.focus_progress(store.profile).cost==5)
    assert(store:bank(5))
    local reopened=SaveStore.new("mg15_research",backend)
    reopened:load_profile()
    assert(Legacy.focus_progress(reopened.profile).ready)
    assert(reopened:research("colony") and reopened.profile.cores==0)
    assert(reopened.profile.legacy.knowledge.structure==0 and reopened.profile.legacy.focus=="")
    assert(Util.index(reopened.profile.legacy.forms,"colony") and Util.index(reopened.profile.unlocked,"division"))
    print("MICROGEN MG15 RESEARCH READY prerequisites=1 focus=1 discount=3 queue=1 checkpoint=1")
end

local function validate_mg15_family_goals()
    local profile={cores=17,best_stage=3,legacy={research={"memory","sensory","memory"}},
        discovered={"acid","acid","devour","invalid"},synergies={"acid_bite","acid_bite","invalid"}}
    local goals=Legacy.goals(profile)
    assert(#goals==4 and goals[1].current==2 and goals[1].target==4)
    assert(goals[2].current==2 and goals[2].target==5)
    assert(goals[3].current==1 and goals[3].target==3)
    assert(goals[4].current==3 and goals[4].target==6 and not goals[4].complete)
    assert(profile.cores==17 and #profile.legacy.research==3 and #profile.discovered==4)
    local empty=Legacy.goals({})
    assert(empty[1].current==0 and empty[2].current==0 and empty[3].current==0 and empty[4].current==0)
    local complete=Legacy.goals({best_stage=7,legacy={research=Legacy.RESEARCH_IDS},
        discovered=Catalog.ORGAN_IDS,synergies=Catalog.SYNERGY_IDS})
    for _,goal in ipairs(complete) do assert(goal.complete and goal.current>=goal.target) end
    print("MICROGEN MG15 FAMILY GOALS READY categories=4 migration=1 readonly=1")
end

local function validate_rare_encounters()
    local Rare=require("main.run.rare_encounters")
    local seen={}
    for seed=147,152 do
        assert(not Rare.select(seed,1,3,"map:5") and not Rare.select(seed,2,2,"map:5")
            and not Rare.select(seed,2,3,"elite:5"))
        local sim=Simulation.new(seed,nil,nil,"predator",{form="predator",branch="predator",seed=seed})
        local original=sim.cysts
        sim.stage_index=2
        sim:_create_cysts()
        assert(#sim.cysts==#original and #sim.cysts<=6,"Rare encounters replace existing cysts")
        local count=0
        for i,cyst in ipairs(sim.cysts) do
            assert(cyst.pos.x==original[i].pos.x and cyst.pos.y==original[i].pos.y and cyst.tier==original[i].tier)
            if cyst.rare then
                count=count+1;seen[cyst.rare]=true
                assert(cyst.tier==3 and Rare.get(cyst.rare))
                local restored=assert(Simulation.restore(sim:snapshot()))
                assert(restored.cysts[i].rare==cyst.rare)
                -- Сбор реального объекта и сохранение очереди до выбора.
                restored.cysts={restored.cysts[i]}
                restored.player=restored.cysts[1].pos
                restored:_update_cysts(1)
                assert(#restored.cysts==0 and #restored.reward_queue==1 and restored.reward_queue[1].rare==cyst.rare)
                local ordinary=assert(Simulation.restore(restored:snapshot()))
                ordinary.reward_queue[1].rare=nil
                local options=restored:prepare_reward()
                local control=ordinary:prepare_reward()
                assert(#options==#control and #options<=3)
                for j,limb in ipairs(restored.rng.state) do assert(limb==ordinary.rng.state[j],"Rare reward must not consume RNG") end
                local selected
                for j,option in ipairs(options) do
                    assert(option.kind==control[j].kind and option.quality==control[j].quality)
                    if option.kind~="temporary" then assert(option.id==control[j].id) end
                    if option.symbiont then selected=j end
                end
                assert(selected,"Special temporary option must be visible")
                local resumed=assert(Simulation.restore(restored:snapshot()))
                assert(resumed:prepare_reward()[selected].symbiont==cyst.rare)
                local id=options[selected].id
                assert(resumed:claim_reward(selected) and resumed.build:temporary_mutation_rank(id)==1)
                assert(not resumed:claim_reward(selected) and #resumed.reward_queue==0)
            end
        end
        assert(count<2)
    end
    assert(seen.luminous and seen.spore and seen.crystal,"All three species must occur")
    local blocked=Build.new()
    blocked.temporary_mutations={{id="charged_nucleus",rank=3,quality=3},{id="elastic_cortex",rank=3,quality=3},{id="spore_pouch",rank=3,quality=3}}
    local options={{kind="mutation",id="armor",quality=3}}
    assert(not Rare.specialize(options,blocked,"luminous") and #options==1 and options[1].id=="armor")
    print("MICROGEN MG27 ENCOUNTERS READY species=3 seeds=6 restore=1 rng=1 bounded=1")
end

local function validate_lineage()
    local function near(actual,expected)
        assert(type(actual)=="number" and math.abs(actual-expected)<.00001,
            "Lineage modifier mismatch: expected "..tostring(expected)..", got "..tostring(actual))
    end
    local Heredity=require("main.run.heredity")
    local migrated={legacy={history={
        {form="predator",elapsed=60,outcome="death"},
        {form="predator",elapsed=75,outcome="death"},
        {form="toxic",elapsed=90,outcome="death"},
        {form="colony",elapsed=59,outcome="death"},
    }}}
    local clean=Legacy.normalize(migrated)
    local lives,forms=Legacy.lineage_progress(clean)
    assert(lives==3 and forms==2 and Legacy.lineage_trait(clean,"streamlined")
        and not Legacy.lineage_trait(clean,"dense") and clean.branch_preference=="")
    migrated.legacy=clean
    assert(Legacy.lineage_progress(Legacy.normalize(migrated))==3,"Migration must be idempotent")
    local records={}
    local backend={get_save_file=function(_,name) return name end,
        load=function(path) return Util.copy(records[path]) end,
        save=function(path,record) records[path]=Util.copy(record);return true end}
    local store=SaveStore.new("mg28-lineage",backend)
    assert(store:create_family("Линия","predator"))
    local family=store:family_id()
    assert(not store:select_lineage_branch("toxic") and not store:toggle_trait("streamlined"))
    for i=1,6 do
        local form=i<=4 and "predator" or "toxic"
        local sim=Simulation.new(147,nil,nil,form,{form=form,branch=form,seed=147})
        sim.family_id,sim.elapsed,sim.outcome=family,60,"death"
        local token="mg28-life-"..i
        assert(store:finish_run(sim,token,0) and store:finish_run(sim,token,0))
        assert(Legacy.lineage_progress(store.profile.legacy)==i,"Duplicate life must not advance lineage")
    end
    assert(Legacy.lineage_trait(store.profile.legacy,"dense") and store:toggle_trait("streamlined") and store:toggle_trait("dense"))
    assert(store:select_lineage_branch("colony") and store:save_preset("Линия") and store:select_lineage_branch("")
        and store:load_preset(1))
    local loadout=Legacy.loadout(store.profile)
    assert(loadout.form=="predator" and loadout.branch=="colony" and #loadout.traits==2)
    local sim=Simulation.new(147,nil,nil,loadout.branch,loadout)
    local base=Simulation.new(147,nil,nil,"predator",{form="predator",branch="predator",seed=147})
    assert(sim.build.branch=="colony" and sim.build:rank("devour")==base.build:rank("devour")
        and sim.max_hp==base.max_hp)
    near(sim.lineage_speed,1.04);near(sim.lineage_inertia,1.20)
    near(sim.lineage_contact,.95);near(sim.lineage_healing,.95)
    assert(sim.player_genome.stretch>=1.10 and sim.player_genome.tissue==2 and sim.player_genome.nuclei>=2)
    assert(Heredity.motion_modifiers({})==1 and Heredity.dense_modifiers({})==1)
    local copy=assert(Simulation.restore(sim:snapshot()))
    assert(copy.build.branch=="colony" and copy:has_trait("streamlined") and copy:has_trait("dense"))
    near(copy.lineage_speed,sim.lineage_speed);near(copy.lineage_contact,sim.lineage_contact)
    sim.hp,base.hp=50,50
    sim:heal_player(10);base:heal_player(10)
    near(sim.hp,59.5);near(base.hp,60)
    assert(store:create_family("Отдельная","predator"))
    assert(Legacy.lineage_progress(store.profile.legacy)==0 and not store:toggle_trait("dense"))
    assert(store:select_family(family))
    local reopened=SaveStore.new("mg28-lineage",backend)
    reopened:load_profile()
    assert(Legacy.lineage_progress(reopened.profile.legacy)==6 and Legacy.loadout(reopened.profile).branch=="colony")
    print("MICROGEN MG28 LINEAGE READY lives=6 forms=2 migration=1 duplicate=1 family=1 preset=1 restore=1")
end

function M.run()
    require("main.run.colony_entry").test()
    require("main.run.food_contest_smoke").run()
    require("main.run.audio_smoke").run()
    validate_lineage()
    validate_rare_encounters()
    validate_mg15_family_goals()
    validate_mg15_research_progress()
    validate_mg15_elite_economy()
    validate_mg14_boss_phases()
    validate_mg14_miniboss_patterns()
    require("main.run.mg14_progression_smoke").run()
    require("main.run.build_diversity_smoke").run()
    validate_world_label_layout()
    validate_pickup_metrics()
    validate_colony_combat_pilot()
    validate_toxic_combat_pilot()
    validate_stage_progression()
    validate_progression_pilot()
    validate_objective_combat_range()
    validate_boss_regeneration()
    validate_form_specialization_data()
    validate_form_evolutions_and_synergies()
    validate_signature_organs()
    validate_form_abilities()
    validate_form_passives()
    validate_gel_shapes()
    validate_mg37_boss_trophy()
    local WallWorld=require("main.run.world")
    for _,seed in ipairs({147,247,371}) do
        Scene.test_wall_cells(WallWorld.generate(seed))
    end
    validate_enemy_markers()
    validate_save_recovery()
    validate_toxin_overlap()
    validate_mg17_toxin_limit()
    validate_mg17_reactor_resistance()
    validate_mg17_predictive_pilot()
    validate_mg17_recovery_pilot()
    validate_mg17_engagement_pilot()
    validate_colony_coverage()
    validate_contact_balance()
    validate_resident_start_safety()
    validate_combat_checkpoint()
    EnemyPressureSmoke.run()
    local active_form_results={}
    local form_ability_counters={}
    local survival_baseline=require("main.run.survival_baseline")
    local survival_controls=0
    local economy_cores,economy_seconds,economy_zero=0,0,0
    for _,scenario in ipairs(BRANCHES) do
        local seconds,levels,kills,absorbed,dealt,damage,stages,survivors=0,0,0,0,0,0,0,0
        local paired,legacy_results={},{}
        local legacy=Util.copy(scenario)
        legacy.legacy_world=true
        legacy.name="карта до MG-33"
        legacy.run_marker="MICROGEN MG33 LEGACY RUN"
        local historical=Util.copy(legacy)
        historical.historical_barrier=true
        historical.run_marker="MICROGEN MG80 HISTORICAL RUN"
        local historical_results={}
        for _,seed in ipairs(SEEDS) do
            local before=run(seed,historical)
            survival_baseline.check(scenario.form,seed,before)
            historical_results[seed]=before
            local previous=run(seed,legacy)
            assert(previous.world_seed==before.world_seed and previous.start_cells==before.start_cells)
            legacy_results[seed]=previous
            local result=run(seed,scenario)
            assert(result.world_seed==previous.world_seed and result.start_cells==previous.start_cells)
            survival_controls=survival_controls+1
            assert(result.earned_cores>=0 and result.earned_cores==result.core_events+result.finish_cores)
            economy_cores=economy_cores+result.earned_cores
            economy_seconds=economy_seconds+result.seconds
            if result.earned_cores==0 then economy_zero=economy_zero+1 end
            print(string.format("MICROGEN MG15 CORE PACE CASE form=%s seed=%d seconds=%.1f events=%d finish=%d total=%d outcome=%s",
                scenario.form,seed,result.seconds,result.core_events,result.finish_cores,result.earned_cores,result.outcome))
            paired[seed]=result
            seconds,levels,kills,absorbed,dealt,damage,stages=seconds+result.seconds,levels+result.level,
                kills+result.kills,absorbed+result.absorbed,dealt+result.damage_dealt,
                damage+result.damage_taken,stages+result.stage
            if result.alive then survivors=survivors+1 end
            collectgarbage("collect")
        end
        print_pair_comparison("MG80_"..scenario.form,legacy_results,historical_results,SEEDS)
        print_pair_comparison("MG33_"..scenario.form,paired,legacy_results,SEEDS)
        active_form_results[scenario.form]=paired
        print(string.format("MICROGEN BALANCE SUMMARY branch=%s maps=%d mean_seconds=%.1f mean_stage=%.2f mean_level=%.2f mean_kills=%.2f mean_absorbed=%.2f mean_damage_dealt=%.1f mean_damage_taken=%.1f survivors=%d",
            scenario.form,#SEEDS,seconds/#SEEDS,stages/#SEEDS,levels/#SEEDS,kills/#SEEDS,
            absorbed/#SEEDS,dealt/#SEEDS,damage/#SEEDS,survivors))
    end
    assert(survival_controls==18,"All survival controls must be checked")
    print("MICROGEN MG12 SURVIVAL CONTROL READY forms=3 seeds=6 exact_outcomes=18")
    print(string.format("MICROGEN MG15 CORE PACE READY cases=18 cores=%d seconds=%.1f zero=%d cores_per_min=%.3f",
        economy_cores,economy_seconds,economy_zero,60*economy_cores/math.max(1,economy_seconds)))
    -- BRANCHES — контрольные базовые забеги без высшей эволюции; обе способности закрыты.
    for _,scenario in ipairs(HYBRID_SCENARIOS) do
        local active=run_batch("MICROGEN HYBRID BALANCE RUN",scenario,HYBRID_SEEDS)
        local control=Util.copy(scenario)
        control.name=scenario.name.." · без эффекта синергии"
        control.expected_synergies=nil
        control.disabled_synergy=scenario.expected_synergies[1]
        local controls=run_batch("MICROGEN HYBRID CONTROL RUN",control,HYBRID_SEEDS)
        print_pair_comparison("синергия_"..scenario.name,active,controls,HYBRID_SEEDS)
    end
    for _,scenario in ipairs(EVOLUTION_SCENARIOS) do
        local control=Util.copy(scenario)
        control.name="без высшей эволюции"
        control.block_evolution=true
        local controls=run_batch("MICROGEN EVOLUTION BALANCE RUN",control,SEEDS)
        local evolved=Util.copy(scenario)
        evolved.name="с высшей эволюцией"
        evolved.evolve=true
        local active=run_batch("MICROGEN EVOLUTION BALANCE RUN",evolved,SEEDS)
        print_pair_comparison("высшая_эволюция_"..scenario.name,active,controls,SEEDS)

        local specialization=Util.copy(evolved)
        specialization.name="атака + защита"
        local combined=run_batch("MICROGEN SPECIALIZATION RUN",specialization,SPECIALIZATION_SEEDS)

        local attack_control=Util.copy(specialization)
        attack_control.name="только защита"
        attack_control.use_ability=false
        local defense_only=run_batch("MICROGEN SPECIALIZATION RUN",attack_control,SPECIALIZATION_SEEDS)
        print_pair_comparison("атака_"..scenario.name,combined,defense_only,SPECIALIZATION_SEEDS)

        local defense_control=Util.copy(specialization)
        defense_control.name="только атака"
        defense_control.use_defense=false
        local attack_only=run_batch("MICROGEN SPECIALIZATION RUN",defense_control,SPECIALIZATION_SEEDS)
        print_pair_comparison("защита_"..scenario.name,combined,attack_only,SPECIALIZATION_SEEDS)

        local ability=Catalog.form_specialization(scenario.form)
        local attack_count,defense_count=0,0
        for _,seed in ipairs(SPECIALIZATION_SEEDS) do
            attack_count=attack_count+(combined[seed].attack_uses or 0)+(attack_only[seed].attack_uses or 0)
            defense_count=defense_count+(combined[seed].defense_uses or 0)+(defense_only[seed].defense_uses or 0)
        end
        assert(attack_count>0,"Evolved form attack ability was never activated: "..scenario.form)
        assert(defense_count>0,"Evolved form defense ability was never activated: "..scenario.form)
        form_ability_counters[scenario.form]={attack_id=ability.ability.id,attack_uses=attack_count,
            defense_id=ability.defense.id,defense_uses=defense_count}

        -- Контроль с той же высшей эволюцией, но без обеих активных кнопок:
        -- отделяет эффект способностей от постоянных бонусов эволюции.
        local no_abilities=Util.copy(specialization)
        no_abilities.name="без обеих способностей"
        no_abilities.use_ability=false
        no_abilities.use_defense=false
        local neither=run_batch("MICROGEN SPECIALIZATION RUN",no_abilities,SPECIALIZATION_SEEDS)
        print_pair_comparison("обе_способности_"..scenario.name,combined,neither,SPECIALIZATION_SEEDS)
    end
    -- MG-12: сравнение именно специализаций органов, а не кнопок высшей формы.
    local specialization_pairs=0
    for _,scenario in ipairs(EVOLUTION_SCENARIOS) do
        local a,b=Util.copy(scenario),Util.copy(scenario)
        a.name="signature_1";b.name="signature_2"
        a.signature_specialization=1;b.signature_specialization=2
        a.block_evolution=true;b.block_evolution=true
        a.horizon_seconds=180;b.horizon_seconds=180
        local first=run_batch("MICROGEN MG12 SIGNATURE RUN",a,SPECIALIZATION_SEEDS)
        local second=run_batch("MICROGEN MG12 SIGNATURE RUN",b,SPECIALIZATION_SEEDS)
        for _,seed in ipairs(SPECIALIZATION_SEEDS) do
            local x,y=assert(first[seed]),assert(second[seed])
            assert(x.world_seed==y.world_seed and x.start_cells==y.start_cells
                and x.start_capacity==y.start_capacity and x.start_synergies==y.start_synergies
                and x.start_evolved==y.start_evolved,"MG12 paired fixture mismatch")
            assert(x.start_signature_specialization~="" and y.start_signature_specialization~=""
                and x.start_signature_specialization~=y.start_signature_specialization,"MG12 specialization mismatch")
            print(string.format("MICROGEN MG12 SIGNATURE PAIR form=%s seed=%d first=%s second=%s cells=%d capacity=%d",
                scenario.form,seed,x.start_signature_specialization,y.start_signature_specialization,x.start_cells,x.start_capacity))
            specialization_pairs=specialization_pairs+1
        end
        print_pair_comparison("MG12_signature_"..scenario.form,second,first,SPECIALIZATION_SEEDS)
    end
    assert(specialization_pairs==6,"MG12 requires six paired comparisons")
    print("MICROGEN MG12 SIGNATURE READY pairs=6 forms=3")
    -- Не заменяем контрольную матрицу: ещё 12 честных прогонов на тех же seed.
    -- Обычный старт и подготовленная высшая форма измеряются отдельно.
    local natural_progression_runs={}
    for _,scenario in ipairs(BRANCHES) do
        local objective=Util.copy(scenario)
        objective.progression=true
        objective.name="прохождение со старта"
        natural_progression_runs[scenario.form]={
            scenario=objective,
            results=run_batch("MICROGEN OBJECTIVE RUN",objective,SPECIALIZATION_SEEDS),
        }
    end
    -- Целевой пилот оценивается отдельно от пассивного контроля: здесь
    -- доступны гнёзда, элиты и главный босс. Награды за незавершённую
    -- жизнь не моделируются, события уже получены в ходе забега.
    local active_cases,active_cores,active_seconds,active_zero=0,0,0,0
    for _,scenario in ipairs(BRANCHES) do
        for _,seed in ipairs(SPECIALIZATION_SEEDS) do
            local result=assert(natural_progression_runs[scenario.form].results[seed])
            if result.stage>=2 then assert(result.core_events>=13,"Stage clear must credit boss cores") end
            active_cases=active_cases+1
            active_cores=active_cores+result.earned_cores
            active_seconds=active_seconds+result.seconds
            if result.earned_cores==0 then active_zero=active_zero+1 end
            print(string.format("MICROGEN MG15 ACTIVE PACE CASE form=%s seed=%d seconds=%.1f stage=%d events=%d finish=%d total=%d outcome=%s",
                scenario.form,seed,result.seconds,result.stage,result.core_events,result.finish_cores,result.earned_cores,result.outcome))
        end
    end
    assert(active_cases==6)
    print(string.format("MICROGEN MG15 ACTIVE PACE READY cases=6 cores=%d seconds=%.1f zero=%d cores_per_min=%.3f",
        active_cores,active_seconds,active_zero,60*active_cores/math.max(1,active_seconds)))
    local natural_colony=assert(natural_progression_runs.colony,"Missing natural colony progression results")
    for _,seed in ipairs(SPECIALIZATION_SEEDS) do
        print_colony_death_diagnostic(seed,"natural",assert(natural_colony.results[seed]))
    end
    -- Историческая гибель и актуальная выживаемость — разные критерии.
    -- Прежнюю одноразовую защиту и тактику включаем только в контрольной фикстуре.
    do
        local historical=Util.copy(natural_colony.scenario)
        historical.historical_barrier=true
        historical.historical_progression=true
        historical.repeat_run=true
        historical.name="контроль до MG-80"
        historical.run_marker="MICROGEN MG80 LEGACY OBJECTIVE"
        local death=run(347,historical)
        print_colony_death_diagnostic(347,"historical",death)
        assert(death.losses==1 and death.death_source~="none",
            "Historical colony seed 347 must reproduce its death and identify the final damage source")
        local current=assert(natural_colony.results[347],"Missing colony progression seed 347")
        assert(current.losses==0 and current.stage>=2 and current.stop_reason=="stage2_reached",
            "Current colony seed 347 must preserve its stage clear with MG80 shield")
    end
    -- Фиксируем прежний тупик на старой карте и реальное прохождение на новой.
    local previous_colony=Util.copy(natural_colony.scenario)
    previous_colony.legacy_world=true
    previous_colony.repeat_run=true
    previous_colony.run_marker="MICROGEN MG33 LEGACY OBJECTIVE"
    local reproducible_colony_timeout=run(147,previous_colony)
    assert(natural_colony.results[147].stage>=2 and natural_colony.results[147].stop_reason=="stage2_reached",
        "MG33 colony must clear the first stage on seed 147")
    assert(reproducible_colony_timeout.stop_reason=="timeout_at_boss"
        and reproducible_colony_timeout.boss_hp_remaining>0,
        "Natural colony seed 147 must reproduce its stalled boss encounter")
    local deterministic_fields={"alive","losses","seconds","hp","level","kills","absorbed","stage","biomass",
        "dna_pickups","dna_xp","early_dna","heal_pickups","pickup_heal_hp","damage_dealt","damage_taken",
        "nests_seen","minibosses","minibosses_spawned","boss_spawned","boss_hp_remaining","boss_damage",
        "boss_healing","boss_regen","stop_reason","no_goal_ticks","route_fallbacks"}
    local repeated_runs=0
    for _,scenario in ipairs(BRANCHES) do
        local original=assert(natural_progression_runs[scenario.form],"Missing natural progression results")
        local repeat_scenario=Util.copy(original.scenario)
        repeat_scenario.repeat_run=true
        repeat_scenario.name="повтор с теми же seed"
        local repeated=run_batch("MICROGEN OBJECTIVE REPEAT RUN",repeat_scenario,SPECIALIZATION_SEEDS)
        for _,seed in ipairs(SPECIALIZATION_SEEDS) do
            local first,again=assert(original.results[seed]),assert(repeated[seed])
            for _,field in ipairs(deterministic_fields) do
                assert(first[field]==again[field],string.format(
                    "Natural progression must repeat exactly for %s seed=%d metric=%s (%s ~= %s)",
                    scenario.form,seed,field,tostring(first[field]),tostring(again[field])))
            end
            print(string.format("MICROGEN ENCOUNTER REPRODUCIBLE form=%s seed=%d stop_reason=%s nests=%d minibosses=%d/%d boss_spawned=%d boss_hp_remaining=%.1f no_goal_ticks=%d route_fallbacks=%d",
                scenario.form,seed,first.stop_reason,first.nests_seen,first.minibosses,
                first.minibosses_spawned,first.boss_spawned and 1 or 0,first.boss_hp_remaining,
                first.no_goal_ticks,first.route_fallbacks))
            repeated_runs=repeated_runs+1
        end
    end
    assert(repeated_runs==6,"Natural progression must compare both seeds for all three forms")
    print("MICROGEN OBJECTIVE REPEAT READY forms=3 seeds_per_form=2 comparisons="..repeated_runs)
    print("MICROGEN ENCOUNTER MATRIX READY forms=3 seeds_per_form=2 samples=6 reproducible=6")
    for _,scenario in ipairs(EVOLUTION_SCENARIOS) do
        local objective=Util.copy(scenario)
        objective.progression=true
        objective.evolve=true
        objective.name="прохождение высшей формой"
        if scenario.form=="colony" then
            objective.colony_evolution_diagnostic=true
            objective.name="колония с высшей эволюцией"
            local control=Util.copy(objective)
            control.evolve=false
            control.name="колония без высшей эволюции"
            local without_evolution=run_batch(
                "MICROGEN COLONY EVOLUTION CONTROL RUN",control,SPECIALIZATION_SEEDS)
            local with_evolution=run_batch(
                "MICROGEN COLONY EVOLUTION RUN",objective,SPECIALIZATION_SEEDS)
            local pairs=0
            for _,seed in ipairs(SPECIALIZATION_SEEDS) do
                local base=assert(without_evolution[seed])
                local evolved=assert(with_evolution[seed])
                assert(base.seed==seed and evolved.seed==seed and base.world_seed==evolved.world_seed,
                    "Colony evolution comparison must use the same seed and map")
                for _,field in ipairs({"start_division","start_synaptic","start_barrier",
                    "start_armor","start_regen","start_synergies"}) do
                    assert(base[field]==evolved[field],string.format(
                        "Colony evolution comparison must preserve its initial build: seed=%d field=%s",
                        seed,field))
                end
                assert(not base.start_evolved and evolved.start_evolved,
                    "Colony evolution comparison must change only the evolution flag")
                print_colony_death_diagnostic(seed,"without_evolution",base)
                print_colony_death_diagnostic(seed,"with_evolution",evolved)
                print(string.format("MICROGEN COLONY EVOLUTION DELTA seed=%d same_start=1 outcome_without=%s outcome_with=%s delta_damage_taken=%.1f delta_blocked=%.1f delta_healed=%.1f delta_level=%d delta_absorbed=%d delta_damage_dealt=%.1f delta_clone_damage=%.1f",
                    seed,base.outcome,evolved.outcome,evolved.damage_taken-base.damage_taken,
                    evolved.blocked-base.blocked,evolved.healed-base.healed,evolved.level-base.level,
                    evolved.absorbed-base.absorbed,evolved.damage_dealt-base.damage_dealt,
                    evolved.clone_damage-base.clone_damage))
                pairs=pairs+1
            end
            assert(pairs==#SPECIALIZATION_SEEDS,"Colony evolution comparison must include both fixed seeds")
            print("MICROGEN COLONY EVOLUTION PAIR READY seeds=2 pairs="..pairs.." same_initial_build=1")
        else
            run_batch("MICROGEN OBJECTIVE RUN",objective,SPECIALIZATION_SEEDS)
        end
    end
    run_colony_defense_comparison()
    for _,form in ipairs({"predator","toxic","colony"}) do
        local counters=assert(form_ability_counters[form],"Missing six-ability counter row: "..form)
        print(string.format("MICROGEN FORM ABILITY COUNTERS form=%s attack_id=%s attack_uses=%d defense_id=%s defense_uses=%d",
            form,counters.attack_id,counters.attack_uses,counters.defense_id,counters.defense_uses))
    end
    print("MICROGEN FORM ABILITY COUNTERS READY")
    print("MICROGEN OBJECTIVE MATRIX READY")
    -- Три ограниченных реальных боевых прогона на стадии 4. Исходы
    -- диагностические: не требуем победы и не подгоняем характеристики форм.
    local late_count=0
    for _,scenario in ipairs(EVOLUTION_SCENARIOS) do
        local late=Util.copy(scenario)
        late.start_stage,late.start_level=4,41
        late.evolve,late.progression=true,true
        late.name="поздняя диагностика"
        late.run_marker="MICROGEN MG14 LATE COMBAT RUN"
        local result=run(147,late,600)
        assert(result.stage>=4 and result.stage<=5 and result.max_boss_phase<=3)
        print(string.format("MICROGEN MG14 LATE COMBAT RESULT form=%s seed=147 stage=%d seconds=%.1f elites=%d boss=%d phase=%d hp=%.1f boss_hp=%.1f boss_damage=%.1f closest=%.1f charge_ticks=%d exposed_ticks=%d route_fallbacks=%d reason=%s",
            late.form,result.stage,result.seconds,result.minibosses,result.boss_spawned and 1 or 0,
            result.max_boss_phase,result.hp,result.boss_hp_remaining,result.boss_damage,
            result.closest_boss_distance,result.boss_charge_ticks,result.boss_exposed_ticks,result.route_fallbacks,result.stop_reason))
        late_count=late_count+1
        collectgarbage("collect")
    end
    print("MICROGEN MG14 LATE COMBAT READY cases="..late_count.." horizon=600 start_stage=4")
    -- MG-17: предрелизный риск. Не подменяем прежние три контрольных
    -- забега и не форсируем победу. Вход на стадию через штатный метод,
    -- фиксированный поздний возраст, два seed для каждой проблемной формы.
    local risk_cases=0
    for _,scenario in ipairs(EVOLUTION_SCENARIOS) do
        if scenario.form~="predator" then
            for _,seed in ipairs(SPECIALIZATION_SEEDS) do
                local late=Util.copy(scenario)
                late.start_stage,late.start_level,late.start_elapsed=4,41,600
                late.enter_late_stage,late.evolve,late.progression=true,true,true
                -- Одинаковые правила для обоих seed каждой формы.
                -- На расширенной арене прогноз учитывает скорость формы и поток.
                -- Копии удерживают орбиту вне убежища и тормозят при сближении.
                late.late_predictive=true
                late.late_recovery=true
                late.late_engage=late.form=="colony"
                late.name="предрелизная поздняя диагностика с восстановлением"
                late.run_marker="MICROGEN MG17 LATE RUN"
                local result=run(seed,late,600)
                assert(result.stage>=4 and result.stage<=5 and result.max_boss_phase<=3
                    and result.world_seed==seed and result.duration>=0 and result.duration<=600.01)
                print(string.format("MICROGEN MG17 LATE RESULT form=%s seed=%d duration=%.1f stage=%d nests=%d elites=%d boss=%d phase=%d hp=%.1f boss_hp=%.1f damage=%.1f fallback=%d reason=%s",
                    late.form,seed,result.duration,result.stage,result.nests_seen,result.minibosses,
                    result.boss_spawned and 1 or 0,result.max_boss_phase,result.hp,result.boss_hp_remaining,
                    result.boss_damage,result.route_fallbacks,result.stop_reason))
                assert(result.boss_safe_ticks<=result.boss_ticks
                    and result.boss_exposed_reach_ticks<=result.boss_exposed_ticks
                    and result.boss_blocked_hits<=result.boss_attempts)
                print(string.format("MICROGEN MG17 BOSS ENGAGEMENT form=%s seed=%d boss_ticks=%d shelter_ticks=%d closest=%.1f charge_ticks=%d exposed_ticks=%d clone_reach_ticks=%d attempts=%d blocked=%d healing=%.1f",
                    late.form,seed,result.boss_ticks,result.boss_safe_ticks,result.closest_boss_distance,
                    result.boss_charge_ticks,result.boss_exposed_ticks,result.boss_exposed_reach_ticks,
                    result.boss_attempts,result.boss_blocked_hits,result.boss_healing))
                risk_cases=risk_cases+1
                collectgarbage("collect")
            end
        end
    end
    assert(risk_cases==4)
    print("MICROGEN MG17 LATE READY cases=4 transition=1 start_stage=4 age=600 horizon=600")
    print("MICROGEN STAGE SIX BALANCE READY")
    print("MICROGEN BALANCE SMOKE READY")
end

return M
