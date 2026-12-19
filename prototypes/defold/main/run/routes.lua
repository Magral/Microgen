-- Маршруты используют только разведанные клетки. Поиск не управляет движением.
local State=require "main.run.map_state"
local Grid=require "visual_core.grid_search"
local Events=require "main.run.ecology_events"
local R={}
local names={nest="Гнездо",cyst="Циста",colony="Колония",food="Пища",remains="Остатки",
    boss="Главная угроза",mini="Мини-босс"}
local function distance2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function marker(kind,obj,index)
    return {kind=kind,pos=obj.pos,id=index or obj.id,name=obj.food_contest_route and obj.name or names[kind],
        food_contest_id=obj.food_contest_id,food_contest_route=obj.food_contest_route}
end
local function known(s,p) return State.discovered(s,s.world,p) end
local function available(s,kind,obj)
    if not obj or not known(s,obj.pos) then return false end
    if kind=="nest" then return not obj.used end
    if kind=="cyst" then return State.cyst_available(obj) end
    if kind=="colony" then return distance2(s.player,obj.pos)>150^2 end
    if obj.captured then return false end
    if kind=="food" and obj.food_contest_id then
        return s.food_contest and obj.food_contest_id==s.food_contest.id and s.food_contest.status~="collected"
    end
    local zone=s.world:biome(obj.pos.x,obj.pos.y)
    local event=Events.at(s.world,s.ecosystem.tick,zone)
    if kind=="food" then
        return event and event.id=="bloom" and (obj.type=="bio" or obj.type=="dna")
    end
    return kind=="remains" and event and event.id=="decay"
end

-- Цель ступени не зависит от закреплённой остановки.
function R.objective(s)
    if s.stage_transition then return nil,"Ступень пройдена" end
    local boss=State.boss_active(s)
    if boss then
        return marker("boss",{pos=boss}),"Главная угроза"
    end
    if s.minibosses_defeated>=s:stage_miniboss_target() then return nil,"Путь к боссу" end
    local best,d
    if s.minibosses_spawned>s.minibosses_defeated then
        for _,e in ipairs(s.enemies) do
            if e.kind=="miniboss" and e.hp>0 and not e.captured and known(s,e.pos) then
                local delta=distance2(e.pos,s.player)
                if not d or delta<d then best,d=marker("mini",e),delta end
            end
        end
        return best,"Победи мини-босса"
    end
    local used=0
    for i,n in ipairs(s.world.nests) do
        if n.used then used=used+1
        elseif known(s,n.pos) then
            local delta=distance2(n.pos,s.player)
            if not d or delta<d then best,d=marker("nest",n,i),delta end
        end
    end
    if used>=2*(s.minibosses_spawned+1) then return nil,"Жди мини-босса" end
    return best,"Исследуй гнёзда"
end

local function resolve(s)
    local pin=s.route_pin
    if type(pin)~="table" or pin.stage~=s.stage_index or s.stage_transition then return end
    local k=pin.kind
    if type(pin.id)~="number" then return end
    if k=="nest" or k=="colony" then
        local obj=(k=="nest" and s.world.nests or s.world.colonies)[pin.id]
        if available(s,k,obj) then return obj end
    elseif k=="food" and s.food_contest and pin.id==s.food_contest.route_id then
        local obj=R.food_contest(s)
        if available(s,k,obj) then return obj end
    else
        local items=k=="cyst" and s.cysts or k=="food" and s.pickups or k=="remains" and s.remains
        local guarded=k=="food" and s.food_contest and s.food_contest.status~="collected"
        if not items or (k~="cyst" and not guarded
            and (type(pin.finish)~="number" or pin.finish<=s.ecosystem.tick)) then return end
        for _,obj in ipairs(items) do
            if obj.id==pin.id and available(s,k,obj) then return obj end
        end
    end
end
function R.refresh(s)
    if s.route_pin and not resolve(s) then s.route_pin=nil end
end
function R.target(s)
    local pin=resolve(s)
    if pin then return marker(s.route_pin.kind,pin,s.route_pin.id),true end
    local main=R.objective(s)
    return main,false
end
function R.pin(s,item)
    s.route_pin=nil
    if item then
        s.route_pin={stage=s.stage_index,kind=item.kind,id=item.id,finish=item.finish}
        R.refresh(s)
    end
end

function R.food_contest(s)
    local e=s.food_contest
    if not e or e.status=="collected" or not known(s,e.pos) then return end
    local name=e.status=="active" and "Охраняемая пища" or e.status=="cleared" and "Скопление пищи" or "Пищевая точка"
    return {kind="food",pos=e.pos,id=e.route_id,name=name,food_contest_id=e.id,food_contest_route=true}
end

-- Координаты Grid начинаются с единицы. В кэше нет ссылок на сохранение.
local cache=setmetatable({},{__mode="k"})
function R.path(s,item)
    if not item then return end
    local w=s.world
    local a,b=State.point_index(w,s.player),State.point_index(w,item.pos)
    if not a or not b then return end
    local r=s:terrain_radius()
    local memo=cache[s]
    if memo and memo.world==w and memo.a==a and memo.b==b and memo.radius==r and memo.seen==s.explored and memo.revision==s.map_revision then
        return memo.path
    end
    local tile=w.tile_size
    local function open(x,y)
        local index=(y-1)*w.w+x
        return s.explored[index] and w.cells[index]==0 and w:walkable((x-.5)*tile,(y-.5)*tile,r)
    end
    local path=Grid.shortest_path(w.w,w.h,(a-1)%w.w+1,math.floor((a-1)/w.w)+1,
        (b-1)%w.w+1,math.floor((b-1)/w.w)+1,open)
    if path then
        for _,p in ipairs(path) do
            p.index=(p.y-1)*w.w+p.x
            p.x,p.y=(p.x-.5)*tile,(p.y-.5)*tile
        end
    end
    cache[s]={world=w,a=a,b=b,radius=r,seen=s.explored,revision=s.map_revision,path=path}
    return path
end

-- Оставляем одну ближайшую достижимую находку на событие.
function R.opportunity(s)
    for zone=1,2 do
        local event=Events.at(s.world,s.ecosystem.tick,zone)
        if event then
            if event.id=="hunt" then
                for _,e in ipairs(s.enemies) do
                    if e.kind=="hunter" and e.hp>0 and not e.captured and known(s,e.pos)
                        and s.world:biome(e.pos.x,e.pos.y)==zone and distance2(s.player,e.pos)<=s:sensing_radius()^2 then
                        return nil,"Охота · хищник рядом"
                    end
                end
                return
            end
            local kind=event.id=="bloom" and "food" or "remains"
            local w=s.world
            local tile,r=w.tile_size,s:terrain_radius()
            local reachable=Grid.flood_fill(w.w,w.h,math.floor(s.player.x/tile)+1,math.floor(s.player.y/tile)+1,
                function(x,y)
                    local idx=(y-1)*w.w+x
                    return s.explored[idx] and w.cells[idx]==0 and w:walkable((x-.5)*tile,(y-.5)*tile,r)
                end)
            local best,d
            for _,obj in ipairs(kind=="food" and s.pickups or s.remains) do
                local x,y=math.floor(obj.pos.x/tile)+1,math.floor(obj.pos.y/tile)+1
                if reachable[y] and reachable[y][x] and available(s,kind,obj) then
                    local delta=distance2(s.player,obj.pos)
                    if not d or delta<d then best,d=marker(kind,obj),delta end
                end
            end
            if best then
                local _,_,finish=Events.window(w,s.ecosystem.tick,zone)
                best.finish=finish
                return best,event.label
            end
        end
    end
end
function R.options(s)
    local event,hint=R.opportunity(s)
    local options={}
    if event then options[1]=event end
    local contest=R.food_contest(s)
    if contest then options[#options+1]=contest end
    local function add(kind,list,indexed)
        for i,obj in ipairs(list) do
            if available(s,kind,obj) then options[#options+1]=marker(kind,obj,indexed and i or nil) end
        end
    end
    add("nest",s.world.nests,true)
    add("cyst",s.cysts)
    add("colony",s.world.colonies,true)
    return options,hint
end
return R
