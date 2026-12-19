-- Снимок мира на паузе. Ничего не открывает и не потребляет RNG.
local Catalog=require "main.run.catalog"
local Events=require "main.run.ecology_events"
local Ecosystem=require "main.run.ecosystem"
local Routes=require "main.run.routes"
local Journal={}
local function card(title,meta,detail,extra,icon)
    return {title=title,meta=meta,detail=detail,extra=extra,art_id=icon,icon=icon and (Catalog.item(icon).icon or icon)}
end

function Journal.goal(sim)
    local target=sim:stage_miniboss_target()
    local used=0
    for _,nest in ipairs(sim.world.nests) do if nest.used then used=used+1 end end
    local progress=("Мини-боссы · %d из %d"):format(sim.minibosses_defeated,target)
    local goal,title=Routes.objective(sim)
    if sim.stage_transition then return card(title,progress,"Забери награду за победу.") end
    if sim.boss_spawned then return card(sim:boss_title(),progress,"Найди главную угрозу на карте. Перед боем проверь запас здоровья.") end
    if sim.minibosses_defeated>=target then return card(title,progress,"Освободи место на арене, чтобы появилась главная угроза.") end
    if sim.minibosses_spawned>sim.minibosses_defeated then
        return card(title,progress,goal and "Ищи метку на карте. Во время залпа смещайся вбок." or "Исследуй окрестности гнёзд. Мини-босс вне разведанной зоны.")
    end
    local need=2*(sim.minibosses_spawned+1)
    local detail=used>=need and "Гнёзд достаточно. Освободи место для мини-босса."
        or (goal and "Подплыви к центру отмеченного гнезда." or "Исследуй туман. Два гнезда вызывают мини-босса.")
    return card(title,progress,detail,("Гнёзда · %d из %d"):format(used,need))
end

local function zone_card(sim,i)
    local world,state=sim.world,sim.ecosystem
    local here=world:biome(sim.player.x,sim.player.y)==i
    local z=state.zones[i]
    local event,start,finish=Events.window(world,state.tick,i)
    local active=state.tick>=start
    local seconds=math.ceil(((active and finish or start)-state.tick)*Ecosystem.period-state.clock)
    return card(world:biome_name(i)..(here and " · ты здесь" or ""),world:condition_name(i),
        ("%s · %s %d с"):format(event.label,active and "осталось" or "через",seconds),
        ("Пища %d · хищники %d"):format(z.food,z.predators))
end

local function nearby(sim)
    local closest,distance
    for _,e in ipairs(sim.enemies) do
        if e.hp>0 and not e.captured and e.kind~="prey" then
            local d=math.sqrt((e.pos.x-sim.player.x)^2+(e.pos.y-sim.player.y)^2)-e.r-sim:body_radius()
            if d<=sim:sensing_radius() and (not distance or d<distance) then closest,distance=e,d end
        end
    end
    if not closest then return card("Рядом тихо","Обзор · "..sim:sensing_radius(),"В пределах обзора нет живых противников. Можно поискать пищу.") end
    local hint=({spitter="Уходи поперёк линии выстрела.",boss="Следи за лучами залпа. Тактика — на вкладке «Бой».",
        miniboss="Уклонись от залпа. Поглощение возможно лишь при низком здоровье цели."})[closest.kind]
    return card(sim:_enemy_label(closest),distance<=0 and "Контакт" or ("До мембраны · %d"):format(math.ceil(distance)),
        hint or (closest.r>=sim:body_radius() and "Крупная цель. Держи дистанцию и ослабь её до сближения."
        or "Меньше тебя. При сближении следи за здоровьем и ядовитыми следами."),
        ("Здоровье цели · %.0f%%"):format(100*closest.hp/closest.max_hp))
end

function Journal.route(sim)
    local rows={Journal.goal(sim),nearby(sim),zone_card(sim,1),zone_card(sim,2)}
    local event,hint=Routes.opportunity(sim)
    local contest=Routes.food_contest(sim)
    if event then
        local zone=sim.world:biome(event.pos.x,event.pos.y)
        rows[zone+2].extra=event.name.." · выбери на карте"
    elseif contest then
        local zone=sim.world:biome(contest.pos.x,contest.pos.y)
        rows[zone+2].extra=contest.status=="active" and "Охраняемая пища · вымани стража или обойди"
            or contest.status=="cleared" and "Скопление пищи · цель на карте" or "Пищевая точка · выбери на карте"
    elseif hint then rows[2].extra=hint end
    return rows
end

local function boss_cards(sim)
    local boss
    for _,e in ipairs(sim.enemies) do if e.kind=="boss" and e.hp>0 then boss=e;break end end
    local pattern=boss and sim:boss_charged_attack(boss) or sim:boss_attack()
    local phase=boss and ("Фаза %d"):format(boss.boss_phase or 1) or "Первый залп"
    local status,tip="Слабая зона","Сместись к золотой дуге после начала заряда. Не стой на месте два залпа подряд."
    if boss then
        if (boss.boss_stun or 0)>0 then
            status,tip=("Оглушение · %.1f с"):format(boss.boss_stun),"Босс не атакует. Сосредоточь урон на нём, пока он оглушён."
        elseif (boss.boss_windup or 0)>0 then
            status,tip=("До залпа · %.1f с"):format(boss.boss_windup),"После залпа атакуй открытое ядро. Заходи со стороны золотой дуги."
        elseif (boss.boss_exposed or 0)>0 then
            status,tip=("Ядро открыто · %.1f с"):format(boss.boss_exposed),"Окно уязвимости уже открыто. Атакуй сейчас."
        end
    end
    return card(pattern.name,phase,pattern.hint,("Лучи · %d"):format(pattern.count),pattern.organ),
        card(sim:boss_title(),status,tip)
end

local function evolution(build,form)
    local e=Catalog.form_specialization(form).evolution
    if not e then return card("Эволюция","Без специализации","Открой каталог эволюций, чтобы подобрать сочетание органов.") end
    local a,b=build:rank(e.organ),build:rank(e.passive)
    local status=build:evolved(e.organ) and "Эволюция получена" or
        (a>=e.organ_rank and b>=e.passive_rank and "Условия выполнены" or "Высшая эволюция")
    return card(e.name,status,("%s · %d/%d\n%s · %d/%d"):format(Catalog.item(e.organ).name,a,e.organ_rank,
        Catalog.item(e.passive).name,b,e.passive_rank),nil,e.organ)
end

local function pairing(build)
    for _,id in ipairs(Catalog.SYNERGY_IDS) do
        local s=Catalog.SYNERGIES[id]
        local a,b=s.needs[1],s.needs[2]
        if build:stored_rank(a)==0 then a,b=b,a end
        if build:stored_rank(a)>0 and build:stored_rank(b)==0 then
            return card(s.name,"До синергии · 1","Есть · "..Catalog.item(a).name.."\nНужен компонент · "..Catalog.item(b).name,nil,b)
        end
    end
    return card("Синергии","Активно · "..#build:active_synergies(),"Сочетания и их эффекты можно посмотреть в разделе «Организм».")
end

function Journal.combat(sim)
    local attack,window=boss_cards(sim)
    return {attack,window,evolution(sim.build,sim.run_loadout.form),pairing(sim.build)}
end

local categories={{"Органы",Catalog.ORGAN_IDS},{"Адаптации",Catalog.ADAPTATION_IDS},{"Синергии",Catalog.SYNERGY_IDS}}
function Journal.collection(profile,index)
    local category=categories[index]
    local known,rows={},{}
    for _,id in ipairs((index==3 and profile.synergies or profile.discovered) or {}) do known[id]=true end
    for _,id in ipairs(category[2]) do
        if known[id] then
            local item=index==3 and Catalog.SYNERGIES[id] or Catalog.item(id)
            local meta=index==3 and (Catalog.item(item.needs[1]).name.." + "..Catalog.item(item.needs[2]).name) or "Открыто семейством"
            rows[#rows+1]=card(item.name,meta,item.desc,nil,index~=3 and (id) or nil)
            rows[#rows].long_detail=true
        end
    end
    return rows,("%s · %d из %d"):format(category[1],#rows,#category[2])
end
return Journal
