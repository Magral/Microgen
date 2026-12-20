-- Полноразмерные связанные деревья классов. Один и тот же формат используется
-- симуляцией, экраном навыков и проверками сохранений.
local M = {}

local COMMON = {
    {id="core", name="Боевой инстинкт", kind="active", max_rank=1, icon="devour", desc="Открывает сигнатурный боевой цикл формы."},
    {id="tissue", name="Упругая ткань", kind="passive", max_rank=3, icon="tentacle", effect={speed=.012}, desc="Скорость движения +1,2% за ранг."},
    {id="metabolism", name="Быстрый обмен", kind="passive", max_rank=3, icon="metabolism", effect={xp=.02}, desc="Получаемый опыт +2% за ранг."},
    {id="edge", name="Точная атака", kind="passive", max_rank=3, icon="spikes", effect={damage=.02}, desc="Урон классовых атак +2% за ранг."},
    {id="recovery", name="Восстановление ткани", kind="passive", max_rank=3, icon="regen", effect={regen=.02}, desc="Регенерация +2% за ранг; не увеличивает щит."},
    {id="reach", name="Чувствительные реснички", kind="passive", max_rank=3, icon="magnet", effect={reach=.025}, desc="Дальность классовых атак +2,5% за ранг."},
    {id="impact", name="Резонансный контакт", kind="passive", max_rank=3, icon="pulse", effect={impact=.025}, desc="Сила контактного удара +2,5% за ранг."},
    {id="focus", name="Фокус рецепторов", kind="passive", max_rank=3, icon="electric", effect={duration=.025}, desc="Длительность классовых эффектов +2,5% за ранг."},
    {id="adaptation", name="Адаптивная мембрана", kind="passive", max_rank=3, icon="armor", effect={damage_reduction=.005}, desc="Входящий урон −0,5% за ранг. Общий предел защиты сохраняется."},
    {id="catalysis", name="Ускоренный катализ", kind="passive", max_rank=3, icon="catalysis", effect={cooldown=.015}, desc="Перезарядка классового навыка −1,5% за ранг."},
    {id="reserve", name="Запас цитоплазмы", kind="passive", max_rank=3, icon="barrier", effect={health=.015}, desc="Максимальное здоровье +1,5% за ранг."},
}

local CLASSES = {
    predator = {name="Гончая", color="f3a277",common_icon="class_hound_common",branches={
        {id="venom",name="Ядовитая слюна",icon="class_hound_venom",primary="Ядовитый укус",secondary="Токсичный след",ultimate="Эпидемический разрыв",keystone="Живая отрава",passive_prefix="Ядовитая ткань",passive_effects={"damage","duration","spread","radius"},variant_a="Густая доза",variant_b="Заражённый след",secondary_a="Споровый выдох",secondary_b="Едкая лужа",icons={"infection","trail","enzymes","acid"},effects={{damage=.02},{duration=.025},{spread=.10},{damage=.025}}},
        {id="bleed",name="Рваная рана",icon="class_hound_bleed",primary="Рассечение",secondary="Кровавый след",ultimate="Охота на израненных",keystone="Неотступная погоня",passive_prefix="Кровавый ритм",passive_effects={"damage","duration","speed","impact"},variant_a="Глубокий надрез",variant_b="Открытая рана",secondary_a="Длинный след",secondary_b="Повторное рассечение",icons={"devour","spikes","tentacle","cilia"},effects={{damage=.025},{duration=.02},{speed=.012},{impact=.025}}},
        {id="breach",name="Пробой",icon="class_hound_breach",primary="Таранный укус",secondary="Раскол панциря",ultimate="Сокрушительный разгон",keystone="Пробивной импульс",passive_prefix="Пробивная ткань",passive_effects={"impact","damage","cooldown","range"},variant_a="Пролом",variant_b="Отбрасывающий удар",secondary_a="Раскол брони",secondary_b="Пробой насквозь",icons={"devour","spikes","pulse","tentacle"},effects={{impact=.03},{damage=.025},{cooldown=.02},{reach=.02}}},
    }},
    toxic = {name="Железистая", color="a6dc78",common_icon="class_iron_common", branches={
        {id="infection",name="Заражение",icon="class_iron_infection",primary="Заразный выброс",secondary="Споровое облако",ultimate="Цепная эпидемия",keystone="Носитель инфекции",passive_prefix="Споровая культура",passive_effects={"damage","duration","spread","radius"},variant_a="Быстрый перенос",variant_b="Долгая инкубация",secondary_a="Плотное облако",secondary_b="Разлёт спор",icons={"infection","enzymes","trail","acid"},effects={{damage=.025},{duration=.03},{spread=.12},{radius=.03}}},
        {id="chain",name="Цепная молния",icon="class_iron_chain",primary="Биоразряд",secondary="Перепрыгивающая дуга",ultimate="Грозовой симбиоз",keystone="Проводящая ткань",passive_prefix="Проводящая ткань",passive_effects={"damage","chain","chain_damage","cooldown"},variant_a="Дальняя дуга",variant_b="Разветвлённый разряд",secondary_a="Тройная цепь",secondary_b="Сильный финальный разряд",icons={"electric","pulse","catalysis","acid"},effects={{damage=.025},{chain=1},{chain_damage=.025},{cooldown=.02}}},
        {id="catalyst",name="Каталитический реактор",icon="class_iron_catalyst",primary="Катализатор",secondary="Реактивное облако",ultimate="Синтез вспышки",keystone="Экзотермическая связь",passive_prefix="Катализ ткани",passive_effects={"damage","radius","spread","duration"},variant_a="Горячая смесь",variant_b="Долгая реакция",secondary_a="Широкий выброс",secondary_b="Сжатая вспышка",icons={"catalysis","acid","infection","electric"},effects={{damage=.02},{radius=.025},{spread=.08},{duration=.025}}},
    }},
    colony = {name="Колония-матка", color="c59ae9",common_icon="class_colony_common", branches={
        {id="swarm",name="Охотничий рой",icon="class_colony_swarm",primary="Быстрые сателлиты",secondary="Роевой залп",ultimate="Волна выводка",keystone="Живой улей",passive_prefix="Роевые связи",passive_effects={"damage","speed","targets","duration"},variant_a="Рассеянный рой",variant_b="Рой преследования",secondary_a="Широкий залп",secondary_b="Сдвоенный укус",icons={"division","cilia","spikes","magnet"},effects={{damage=.02},{speed=.015},{targets=1},{duration=.02}}},
        {id="focus",name="Синаптическая сеть",icon="class_colony_focus",primary="Синхронный фокус",secondary="Нейронный импульс",ultimate="Общий разум",keystone="Одна цель",passive_prefix="Синаптический контур",passive_effects={"damage","range","focus","cooldown"},variant_a="Метка цели",variant_b="Синхронный залп",secondary_a="Усиленный сигнал",secondary_b="Переключение фокуса",icons={"electric","division","magnet","catalysis"},effects={{damage=.025},{range=.04},{focus=.025},{cooldown=.02}}},
        {id="brood",name="Пожирающий выводок",icon="class_colony_brood",primary="Пиявки-симбионты",secondary="Жертвенный залп",ultimate="Поглощение выводка",keystone="Обратный симбиоз",passive_prefix="Питающий выводок",passive_effects={"damage","impact","healing","duration"},variant_a="Общий запас",variant_b="Жертвенный размен",secondary_a="Вытягивание ткани",secondary_b="Быстрое насыщение",icons={"devour","division","infection","regen"},effects={{damage=.02},{impact=.025},{healing=.02},{duration=.025}}},
    }},
    crusher = {name="Крушитель", color="efa66d",common_icon="class_crusher_common", branches={
        {id="flurry",name="Шквал",icon="class_crusher_flurry",primary="Частые щупальца",secondary="Критическая серия",ultimate="Рассечение роя",keystone="Ритм ударов",passive_prefix="Ритм шквала",passive_effects={"speed","damage","crit","impact"},variant_a="Быстрая серия",variant_b="Критический финал",secondary_a="Каскад ударов",secondary_b="Крит по израненным",icons={"cilia","tentacle","spikes","devour"},effects={{speed=.015},{damage=.02},{crit=.02},{impact=.02}}},
        {id="colossus",name="Колосс",icon="class_crusher_colossus",primary="Тяжёлый замах",secondary="Удар по панцирю",ultimate="Колоссальный пролом",keystone="Сокрушительный вес",passive_prefix="Тяжёлая мускулатура",passive_effects={"damage","impact","stagger","cooldown"},variant_a="Усиленный замах",variant_b="Раскол панциря",secondary_a="Оглушающий удар",secondary_b="Таранный раскол",icons={"tentacle","pulse","spikes","armor"},effects={{damage=.03},{impact=.03},{stagger=.08},{cooldown=.02}}},
        {id="pulse",name="Пульсатор",icon="class_crusher_pulse",primary="Ударная волна",secondary="Вихрь щупалец",ultimate="Сдвиг течения",keystone="Удержание зоны",passive_prefix="Резонансный центр",passive_effects={"radius","damage","slow","range"},variant_a="Дальняя волна",variant_b="Сильное замедление",secondary_a="Вращающийся удар",secondary_b="Разрыв течения",icons={"pulse","cilia","tentacle","electric"},effects={{radius=.03},{damage=.02},{slow=.025},{reach=.025}}},
    }},
}

local PASSIVE_NAMES = {
    "Густая мембрана", "Чуткие рецепторы", "Запас ферментов", "Упругие волокна", "Стабильный разгон",
    "Быстрый отклик", "Крепление органа", "Усиленный контакт", "Биологический резонанс", "Точная траектория",
    "Плотные миофибриллы", "Ускоренная секреция", "Чистый импульс", "Короткая пауза", "Прочное ядро",
    "Собранная цитоплазма", "Избирательное давление", "Точная координация", "Резервная ткань", "Настроенная мембрана",
    "Экономный разряд", "Сильный рефлекс", "Устойчивое сцепление", "Клеточная память", "Второй импульс",
    "Слаженный ритм", "Микроворсинки", "Надёжная связка",
}

local function add_node(tree, class_id, branch_id, node, parent, index)
    node.id = class_id .. (branch_id and ("_" .. branch_id) or "_common") .. "_" .. node.id
    node.parent = parent
    node.class_id, node.branch = class_id, branch_id or ""
    node.index = index
    tree.nodes[#tree.nodes + 1] = node
    tree.by_id[node.id] = node
    return node.id
end

local EFFECT_LABELS={damage="урон классовых атак",duration="длительность эффекта",spread="прогресс к дополнительной цели заражения",
    radius="радиус эффекта",chain="число целей цепной молнии",chain_damage="урон цепной молнии",
    cooldown="перезарядка активного навыка",targets="число сателлитов",speed="скорость организма",
    impact="сила контактного удара",focus="урон по отмеченной цели",healing="лечение выводка",
    crit="шанс критического удара",stagger="длительность пролома",slow="сила замедления",
    range="дальность атаки",reach="дальность атаки",damage_reduction="снижение входящего урона",
    health="максимальное здоровье",regen="скорость восстановления",xp="получаемый опыт"}

local function effect_text(effect)
    if not effect then return "" end
    local parts={}
    for _,key in ipairs({"damage","duration","spread","radius","chain","chain_damage","cooldown","targets",
        "speed","impact","focus","healing","crit","stagger","slow","range","reach",
        "damage_reduction","health","regen","xp"}) do
        local value=effect[key]
        if value and value~=0 then
            local amount
            if key=="chain" or key=="targets" then amount=(value>0 and "+" or "")..tostring(value).." за ранг"
            else
                local percent=string.format("%.1f%%",math.abs(value)*100):gsub("%.",",")
                amount=(key=="cooldown" and value>0 and "−" or value<0 and "−" or "+")..percent.." за ранг"
            end
            parts[#parts+1]=(EFFECT_LABELS[key] or key).." "..amount
        end
    end
    return table.concat(parts,"; ")
end

local function build_tree(class_id, spec)
    local tree={id=class_id,name=spec.name,color=spec.color,nodes={},by_id={},branches={}}
    local parent,root="",""
    for i,source in ipairs(COMMON) do
        local node={}; for k,v in pairs(source) do node[k]=v end
        if i==1 then node.icon=spec.common_icon or node.icon end
        parent=add_node(tree,class_id,nil,node,parent,i)
        if i==1 then root=parent end
    end
    for branch_index,branch in ipairs(spec.branches) do
        local ids={}
        local definitions={
            {id="signature",name=branch.primary,kind="active",max_rank=5,icon=branch.icon,desc="Основной активный приём специализации. Ранг усиливает его базовое действие.",effect=branch.effects[1]},
            {id="enhance",name="Улучшение · "..branch.primary,kind="upgrade",max_rank=1,icon=branch.icons[2],desc="Открывает усиленный вариант основного приёма."},
            {id="variant_a",name=branch.variant_a,kind="choice",max_rank=1,icon=branch.icons[3],choice_group=branch.id.."_variant",desc="Пассивная модификация основного навыка; конкурирует со вторым вариантом."},
            {id="variant_b",name=branch.variant_b,kind="choice",max_rank=1,icon=branch.icons[4],choice_group=branch.id.."_variant",desc="Другой пассивный вариант основного навыка; конкурирует с первым."},
            {id="secondary",name=branch.secondary,kind="active",max_rank=5,icon=branch.icons[2],desc="Второй активный навык выбранной специализации.",effect=branch.effects[2]},
            {id="secondary_upgrade",name="Настройка · "..branch.secondary,kind="upgrade",max_rank=1,icon=branch.icons[3],desc="Расширяет область или длительность второго навыка."},
            {id="secondary_a",name=branch.secondary_a,kind="choice",max_rank=1,icon=branch.icons[1],choice_group=branch.id.."_secondary",desc="Пассивная модификация второго навыка; конкурирует со вторым вариантом."},
            {id="secondary_b",name=branch.secondary_b,kind="choice",max_rank=1,icon=branch.icons[4],choice_group=branch.id.."_secondary",desc="Другой пассивный вариант второго навыка; конкурирует с первым."},
            {id="ultimate",name=branch.ultimate,kind="ultimate",max_rank=1,icon=branch.icons[3],desc="Ключевой активный приём конца ветки."},
            {id="keystone",name=branch.keystone,kind="key",max_rank=1,icon=branch.icon,desc="Финальная пассивная механика специализации."},
        }
        local branch_node_ids={}
        for i,source in ipairs(definitions) do
            local node={}; for k,v in pairs(source) do node[k]=v end
            local spec_effect=branch.effects[((i-1)%#branch.effects)+1]
            if node.kind=="active" then node.effect=spec_effect end
            if node.id=="variant_a" or node.id=="secondary_upgrade" then node.effect=branch.effects[3] end
            if node.id=="variant_b" or node.id=="secondary_a" then node.effect=branch.effects[4] end
            if node.id=="secondary_b" then node.effect=branch.effects[2] end
            if node.kind=="key" then node.effect=branch.effects[4] end
            if class_id=="toxic" and branch.id=="infection" and i==1 then node.effect={spread=.10,duration=.02} end
            if branch.id=="chain" and i==1 then node.effect={chain=1,chain_damage=.025} end
            if class_id=="toxic" and branch.id=="catalyst" and i==1 then node.effect={radius=.05,spread=.08} end
            if class_id=="toxic" and branch.id=="chain" then
                if node.id=="variant_a" then node.effect={range=.06}
                elseif node.id=="variant_b" then node.effect={chain=1}
                elseif node.id=="secondary_upgrade" then node.effect={range=.08}
                elseif node.id=="secondary_a" then node.effect={chain=2}
                elseif node.id=="secondary_b" then node.effect={chain_damage=.10} end
            end
            if node.kind~="passive" and node.effect then
                local detail=effect_text(node.effect)
                if detail~="" then node.desc=node.desc.."\n"..detail end
            end
            local prerequisite
            if i==1 then prerequisite=root
            elseif i==2 or i==3 or i==4 then prerequisite=ids[2] or ids[1]
            elseif i==5 then prerequisite=ids[2]
            elseif i==6 then prerequisite=ids[5]
            elseif i==7 or i==8 then prerequisite=ids[6]
            elseif i==9 then prerequisite=ids[6]
            else prerequisite=ids[9] end
            local id=add_node(tree,class_id,branch.id,node,prerequisite,11+(branch_index-1)*37+i)
            ids[i]=id
            branch_node_ids[#branch_node_ids+1]=id
        end
        local previous=ids[1]
        for i=1,27 do
            local group=math.floor((i-1)/9)
            if (i-1)%9==0 then
                previous=ids[group==0 and 1 or group==1 and 5 or 9]
            end
            local effect_key
            local effect_order=branch.passive_effects or {"damage","duration","cooldown","range"}
            effect_key=effect_order[(i-1)%#effect_order+1]
            local effect_value=({damage=.003,duration=.004,cooldown=.003,range=.004,spread=.04,chain_damage=.006,
                chain=1,targets=1,speed=.002,impact=.004,focus=.004,healing=.003,crit=.004,stagger=.01,radius=.004,slow=.004})[effect_key] or .003
            local effect={[effect_key]=effect_value}
            local name=PASSIVE_NAMES[i]
            local node={id="passive_"..i,name=branch.passive_prefix.." · "..name,kind="passive",max_rank=3,
                icon=branch.icons[((i-1)%#branch.icons)+1],effect=effect,
                desc=branch.passive_prefix.." · "..name:lower()..". "..
                    ({damage="Урон +0,3%",duration="Длительность +0,4%",cooldown="Перезарядка −0,3%",range="Дальность +0,4%",
                        spread="Прогресс к дополнительной цели заражения +4%",chain_damage="Урон цепной молнии +0,6%",chain="Цепь +1 цель",
                        targets="Рой +1 сателлит",speed="Скорость +0,2%",impact="Сила удара +0,4%",focus="Урон фокуса +0,4%",
                        healing="Лечение выводка +0,3%",crit="Шанс критического удара +0,4%",stagger="Оглушение +1%",
                        radius="Радиус +0,4%",slow="Замедление +0,4%"})[effect_key].." за ранг."}
            local id=add_node(tree,class_id,branch.id,node,previous,11+(branch_index-1)*37+10+i)
            previous=id
        end
        tree.branches[#tree.branches+1]={id=branch.id,name=branch.name,icon=branch.icon,nodes=branch_node_ids}
    end
    return tree
end

M.CLASSES=CLASSES
M.TREES={}
for id,spec in pairs(CLASSES) do M.TREES[id]=build_tree(id,spec) end
M.NODE_COUNT=122

function M.tree(class_id)
    return M.TREES[class_id] or M.TREES.predator
end

function M.starting_ranks(class_id)
    local root=M.tree(class_id).nodes[1]
    return root and {[root.id]=1} or {}
end

function M.branch(class_id,id)
    for _,branch in ipairs(M.tree(class_id).branches) do if branch.id==id then return branch end end
end

function M.rank(sim,id)
    return (sim.skill_ranks or {})[id] or 0
end

function M.total_spent(sim)
    local total=0
    for _,rank in pairs(sim.skill_ranks or {}) do total=total+rank end
    return total
end

function M.effect(sim,key)
    sim._skill_effect_cache=sim._skill_effect_cache or {}
    if sim._skill_effect_cache[key]~=nil then return sim._skill_effect_cache[key] end
    local result=0
    local tree=M.tree(sim.run_loadout and sim.run_loadout.form or "predator")
    for _,node in ipairs(tree.nodes) do
        local rank=(sim.skill_ranks or {})[node.id] or 0
        local value=node.effect and node.effect[key]
        if value then result=result+value*rank end
    end
    sim._skill_effect_cache[key]=result
    return result
end

function M.is_available(sim,id)
    local class_id=sim.run_loadout and sim.run_loadout.form or "predator"
    local tree=M.tree(class_id)
    local node=tree.by_id[id]
    if not node then return false,"Навык не найден" end
    local rank=M.rank(sim,id)
    if rank>=node.max_rank then return false,"Максимальный ранг" end
    if (sim.skill_points or 0)<1 then return false,"Нет очков навыка" end
    local selected=sim.skill_branch or ""
    if node.branch~="" and selected~="" and selected~=node.branch then return false,"Выбрана другая специализация" end
    if node.parent~="" and M.rank(sim,node.parent)<=0 then return false,"Сначала открой предыдущий узел" end
    if node.choice_group then
        for sibling,sibling_node in pairs(tree.by_id) do
            if sibling_node.choice_group==node.choice_group and sibling~=id and M.rank(sim,sibling)>0 then
                return false,"Этот вариант уже выбран"
            end
        end
    end
    return true
end

function M.buy(sim,id)
    local available=M.is_available(sim,id)
    if not available then return false end
    local tree=M.tree(sim.run_loadout and sim.run_loadout.form or "predator")
    local node=tree.by_id[id]
    sim.skill_ranks=sim.skill_ranks or {}
    sim.skill_branch=sim.skill_branch or ""
    sim.skill_ranks[id]=(sim.skill_ranks[id] or 0)+1
    sim.skill_points=math.max(0,(sim.skill_points or 0)-1)
    if node.branch~="" and sim.skill_branch=="" then sim.skill_branch=node.branch end
    sim._skill_effect_cache={}
    return true
end

function M.sanitize(class_id,raw)
    local tree=M.tree(class_id)
    local clean,points,branch,choices={ },0,"",{}
    if type(raw)~="table" then return M.starting_ranks(class_id),branch,1 end
    for _,node in ipairs(tree.nodes) do
        local rank=tonumber(raw[node.id]) or 0
        if node==tree.nodes[1] then rank=math.max(1,rank) end
        rank=math.max(0,math.min(node.max_rank,math.floor(rank)))
        local parent_open=node.parent=="" or (clean[node.parent] or 0)>0
        local branch_open=node.branch=="" or branch=="" or branch==node.branch
        local choice_open=not node.choice_group or not choices[node.choice_group]
        if rank>0 and parent_open and branch_open and choice_open then
            clean[node.id]=rank
            points=points+rank
            if node.branch~="" then branch=node.branch end
            if node.choice_group then choices[node.choice_group]=node.id end
        end
    end
    return clean,branch,points
end

return M
