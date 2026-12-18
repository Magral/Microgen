local MapView = {}
local Routes=require "main.run.routes"
local DynamicTexture = require "visual_core.dynamic_texture"
local State = require "main.run.map_state"

local MAP_TEXTURE = "microgen_detailed_map"
local MAP_SCALE = 8
local MAP_WIDTH, MAP_HEIGHT = 52 * MAP_SCALE, 38 * MAP_SCALE
local map_texture = DynamicTexture.new(MAP_TEXTURE, MAP_WIDTH, MAP_HEIGHT)
local uploaded_map
local RGB = {
    [0] = {5, 20, 29}, [1] = {11, 35, 44}, [2] = {10, 77, 90},
    [3] = {28, 38, 23}, [4] = {67, 89, 23}, [5] = {30, 21, 50},
    [6] = {63, 35, 111},
}
local MEMBRANE = {[2]={44,223,241}, [4]={185,228,76}, [6]={180,111,255}}

local function cell_index(world, x, y)
    return State.index(world,x,y)
end

local function cell_tint(world, x, y, sim, reveal)
    local index = cell_index(world, x, y)
    local seen = reveal or (sim and sim.explored and sim.explored[index])
    if not seen then return 0 end
    local biome = world:biome((x + .5) * world.tile_size, (y + .5) * world.tile_size)
    local condition = world.conditions[biome]
    if condition == 1 then return world.cells[index] == 1 and 3 or 4 end
    if condition == 2 then return world.cells[index] == 1 and 5 or 6 end
    return world.cells[index] == 1 and 1 or 2
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

local function upload(cache)
    if uploaded_map == cache then return end
    assert(cache.width == MAP_WIDTH and cache.height == MAP_HEIGHT,
        "microgen map dimensions differ from the shared texture contract")
    local updated = DynamicTexture.upload(map_texture, cache.data, cache)
    if updated or (map_texture.ready and map_texture.revision == cache) then
        uploaded_map = cache
    end
end

local function raster_map(world, sim, reveal)
    local width, height = world.w * MAP_SCALE, world.h * MAP_SCALE
    local explored=State.exploration(world,sim,reveal)
    local cache = sim and sim.map_raster_cache
    -- Одинаковое количество открытых клеток не гарантирует одинаковую карту.
    local key = tostring(world.seed_value)..":"..table.concat(world.conditions,",")..":"..explored
    if cache and cache.world == world and cache.key == key then return upload(cache) end
    local kinds = {}
    for y = 0, world.h - 1 do
        local row = {}
        kinds[y] = row
        for x = 0, world.w - 1 do row[x] = cell_tint(world, x, y, sim, reveal) end
    end
    local function tile_kind(x, y)
        if x < 0 or y < 0 or x >= world.w or y >= world.h then return 0 end
        return kinds[y][x]
    end
    -- Texture detail is baked when exploration changes. Zooming reuses the raster.
    local tile_rows = {}
    for gy = 0, world.h - 1 do
        local row = {}
        tile_rows[gy] = row
        for gx = 0, world.w - 1 do
            local kind = tile_kind(gx, gy)
            local base = RGB[kind]
            local membrane = MEMBRANE[kind]
            local left, right = tile_kind(gx - 1, gy), tile_kind(gx + 1, gy)
            local up, down = tile_kind(gx, gy - 1), tile_kind(gx, gy + 1)
            local phase = gy * 2.17 + gx * .61
            local swell = .87 + .13 * math.sin(gx * .64 + gy * .31)
            local seed = (gx * 37 + gy * 71) % 19
            local rows = {}
            for py = 0, MAP_SCALE - 1 do
                local fy = (py + .5) / MAP_SCALE
                local warp_x = .16 + .10 * math.sin(fy * math.pi + phase)
                local scanline = {}
                for px = 0, MAP_SCALE - 1 do
                    local fx = (px + .5) / MAP_SCALE
                    local r, g, b = base[1], base[2], base[3]
                    local alpha = kind == 0 and 0 or 255
                    if membrane then
                        local distance = math.min(left ~= kind and fx or 1, right ~= kind and 1-fx or 1,
                            up ~= kind and fy or 1, down ~= kind and 1-fy or 1)
                        local rim = math.max(0, 1 - math.abs(distance - warp_x) * 4)
                        local glint = seed < 4 and math.max(0, .18 - math.abs(fx-.48) - math.abs(fy-.46)) or 0
                        local light = rim * .69 + glint
                        r = r*swell + (membrane[1]-r)*light
                        g = g*swell + (membrane[2]-g)*light
                        b = b*swell + (membrane[3]-b)*light
                        local unknown_x = math.min(left == 0 and fx or 1, right == 0 and 1-fx or 1)
                        local unknown_y = math.min(up == 0 and fy or 1, down == 0 and 1-fy or 1)
                        if unknown_x < .31 and unknown_y < .31 then
                            local corner = math.sqrt((.31-unknown_x)^2 + (.31-unknown_y)^2)
                            alpha = math.floor(255*clamp((.37-corner)/.13,0,1))
                        end
                    end
                    local opacity = alpha / 255
                    scanline[#scanline + 1] = string.char(
                        math.floor(r*opacity),math.floor(g*opacity),math.floor(b*opacity),alpha)
                end
                rows[py] = table.concat(scanline)
            end
            row[gx] = rows
        end
    end
    local data_rows = {}
    for gy = 0, world.h - 1 do
        for py = 0, MAP_SCALE - 1 do
            local scanline = {}
            for gx = 0, world.w - 1 do scanline[gx + 1] = tile_rows[gy][gx][py] end
            data_rows[#data_rows + 1] = table.concat(scanline)
        end
    end
    cache={key=key,world=world,data=table.concat(data_rows),width=width,height=height}
    if sim then sim.map_raster_cache=cache end
    upload(cache)
end

local function discovered(sim, world, point)
    return State.discovered(sim,world,point)
end

local function map_point(world, p, left, top, tile)
    return left + p.x / world.tile_size * tile,
        top - p.y / world.tile_size * tile
end

local function frame_marker(ui, x, y, shade, radius)
    local halo = ui:box(x, y, radius * 2, radius * 2, vmath.vector4(shade.x, shade.y, shade.z, .20))
    gui.set_blend_mode(halo, gui.BLEND_ADD)
    ui:box(x, y, radius, radius, shade)
end

local function draw_route(ui,world,sim,left,top,tile)
    local goal,pinned=Routes.target(sim)
    if not goal then return end
    local path=Routes.path(sim,goal)
    local shade=pinned and ui.colors.gold or ui.colors.mint
    if path then
        local stride=math.max(1,math.ceil(#path/90))
        for i=2,#path,stride do
            local x,y=map_point(world,path[i],left,top,tile)
            ui:box(x,y,6,6,shade)
        end
    end
    local x,y=map_point(world,goal.pos,left,top,tile)
    local r=tile*1.12
    for _,sign in ipairs({-1,1}) do
        ui:box(x+sign*r,y,4,r,shade)
        ui:box(x,y+sign*r,r,4,shade)
    end
end

function MapView.grid(ui, world, sim, left, bottom, tile, reveal, labels, frameless)
    local width, height = world.w * tile, world.h * tile
    local top = bottom + height
    if not frameless then
        ui:surface(left + width / 2, bottom + height / 2, width + 26, height + 26, "panel")
    end

    raster_map(world, sim, reveal)
    local map = ui:box(left + width / 2, bottom + height / 2, width, height, vmath.vector4(1,1,1,1))
    gui.set_texture(map, MAP_TEXTURE)

    -- A few deterministic nutrient glints give rare resource points a clear
    -- visual language without creating one node for every pickup.
    local nutrient_count = 0
    for i, nutrient in ipairs(world.nutrients or {}) do
        if nutrient.rich and (reveal or (sim and sim.explored and sim.explored[cell_index(world,
            math.floor(nutrient.pos.x / world.tile_size), math.floor(nutrient.pos.y / world.tile_size))])) then
            local x, y = map_point(world, nutrient.pos, left, top, tile)
            local color = i % 2 == 0 and vmath.vector4(.82, .62, 1, .95) or vmath.vector4(.55, 1, .83, .95)
            frame_marker(ui, x, y, color, tile * .25)
            nutrient_count = nutrient_count + 1
            if nutrient_count >= 24 then break end
        end
    end


    local function mark(point, color, radius, atlas, frame, exhausted)
        if not State.point_index(world,point) then return end
        local x, y = map_point(world, point, left, top, tile)
        local size = radius * (frameless and 3.25 or 1.65)
        local halo=ui:image("cells","surge",x,y,size*1.85,size*1.85)
        gui.set_color(halo,vmath.vector4(color.x,color.y,color.z,.64))
        local icon=ui:image(atlas, frame, x, y, size, size)
        if exhausted then gui.set_color(icon,vmath.vector4(.46,.51,.54,.75)) end
    end
    for _, colony in ipairs(world.colonies or {}) do
        if colony.visited or reveal or discovered(sim, world, colony.pos) then
            mark(colony.pos, vmath.vector4(.35, 1, .76, 1), tile * .46, "collectibles", "bio")
        end
    end
    for _, nest in ipairs(world.nests or {}) do
        if reveal or (sim and sim.explored and sim.explored[cell_index(world,
            math.floor(nest.pos.x / world.tile_size), math.floor(nest.pos.y / world.tile_size))]) then
            local tint=nest.used and vmath.vector4(.43,.48,.50,.75) or vmath.vector4(.98,.72,.33,1)
            mark(nest.pos,tint,tile*.49,"cells","field",nest.used)
        end
    end
    if sim then
        for _, cyst in ipairs(sim.cysts or {}) do
            local gx = math.floor(cyst.pos.x / world.tile_size)
            local gy = math.floor(cyst.pos.y / world.tile_size)
            if State.cyst_available(cyst) and (reveal or State.discovered(sim,world,cyst.pos)) then
                mark(cyst.pos, vmath.vector4(.82, .56, 1, 1), tile * .43,
                    "collectibles", "cyst_1")
            end
        end
    end
    local boss = reveal and world.boss_pos or State.boss_active(sim)
    if boss then
        mark(boss, vmath.vector4(1, .43, .49, 1), tile * .55, "collectibles", "core")
    end
    if sim and sim.player then
        mark(sim.player, vmath.vector4(.88, 1, .96, 1), tile * .58, "cells", "player")
    elseif world.start then
        mark(world.start, vmath.vector4(.88, 1, .96, 1), tile * .58, "cells", "player")
    end

    if sim and sim.player and not reveal then draw_route(ui,world,sim,left,top,tile) end
    if labels then
        local first_condition=world:condition_name(1)
        local second_condition=world:condition_name(2)
        local regions = {
            {x = left + width * .25, text = "СРЕДА I · " .. first_condition, color = vmath.vector4(.43, .91, .89, .95)},
            {x = left + width * .75, text = "СРЕДА II · " .. second_condition, color = vmath.vector4(.80, .78, 1, .95)},
        }
        for _, region in ipairs(regions) do
            ui:text(region.x, bottom + height * .82, region.text, .58, region.color, nil, true)
        end
    end
    return {left = left, bottom = bottom, top = top, width = width, height = height}
end

function MapView.screen(ui, sim, leave, zoom, set_zoom, locate, select_stop, choice)
    local world = sim.world
    local mint, pale, dim = ui.colors.mint, ui.colors.pale, ui.colors.dim
    local shield_color = vmath.vector4(.43,.86,1,1)
    ui:box(1230,540,2460,1080,vmath.vector4(.006,.035,.052,.81))
    zoom = clamp(zoom or 1, .76, 1.12)
    local tile = math.min(1540/world.w, 782/world.h) * zoom
    local center_x, center_y = 1400, 461
    local grid=MapView.grid(ui, world, sim, center_x - world.w * tile * .5,
        center_y - world.h * tile * .5, tile, false, false, true)

    ui:box(1230,1016,2460,128,vmath.vector4(.008,.043,.057,.91))
    ui:text(62,1019,"МИКРОГЕН",1.14,mint)
    ui:text(389,1034,("Здоровье  %.0f / %.0f"):format(sim.hp,sim.max_hp),.90,pale)
    local function meter(left,width,fraction,color)
        ui:box(left+width/2,991,width,9,vmath.vector4(.11,.24,.30,1))
        local fill=width*clamp(fraction,0,1)
        if fill>0 then ui:box(left+fill/2,991,fill,9,color) end
    end
    meter(389,310,sim.hp/math.max(1,sim.max_hp),mint)
    if sim.build:rank("barrier")>0 then
        local cooldown=sim.cooldowns.barrier or 0
        local shield=cooldown<=0 and ("Щит готов · до %.0f урона"):format(sim:barrier_capacity())
            or ("Щит восстанавливается · %.1f с"):format(cooldown)
        ui:fit_text(770,1034,shield,.90,shield_color,610,42)
        meter(770,480,1-cooldown/8,shield_color)
    else
        ui:text(770,1020,"Щит не установлен",.88,dim)
    end
    ui:text(1450,1020,"Биомасса  "..sim.build.biomass,1.06,mint)
    ui:button(2362,1016,90,86,"×",leave,false,1.4)
    ui:text(64,904,"Карта",1.74,pale)
    local _,explored=State.exploration(world,sim,false)
    ui:fit_text(64,858,string.format("Исследовано %.0f%%",100*explored/(world.w*world.h)),.78,dim,464,38)
    for biome=1,2 do
        local tint=MEMBRANE[2+world.conditions[biome]*2]
        local shade=vmath.vector4(tint[1]/255,tint[2]/255,tint[3]/255,1)
        local x=1060+(biome-1)*680
        ui:fit_text(x,921,world:condition_name(biome),.85,shade,600,42,true)
    end

    ui:surface(288,676,464,324,"card")
    ui:text(86,793,"Ступень " .. sim.stage_index,1.08,mint)
    ui:fit_text(86,736,sim:stage_name(),1.00,pale,404,56)
    ui:box(288,690,402,2,vmath.vector4(.27,.55,.57,.75))
    ui:text(86,652,"Цель забега",.82,mint)
    local nest_count = 0
    for _, nest in ipairs(world.nests or {}) do if nest.used then nest_count = nest_count + 1 end end
    ui:fit_text(86, 611, string.format("Гнёзда %d/%d · минибоссы %d/%d",
        nest_count, math.min(4, sim:stage_miniboss_target() * 2),
        sim.minibosses_defeated or 0, sim:stage_miniboss_target()), .82,
        vmath.vector4(.92, .83, .61, 1), 404, 52)
    local goal,pinned=Routes.target(sim)
    local _,objective=Routes.objective(sim)
    ui:fit_text(86,550,objective,.86,ui.colors.gold,404,56)
    local x=2210
    local options,hint=Routes.options(sim)
    local index=math.min(choice or 1,#options)
    local option=options[index]
    local path=Routes.path(sim,goal)
    ui:surface(x,695,384,420,"card")
    ui:fit_text(x,859,pinned and "ОСТАНОВКА" or "МАРШРУТ",.79,pinned and ui.colors.gold or mint,350,42,true)
    ui:fit_text(x,799,goal and goal.name or objective,.91,pale,350,54,true)
    local status=path and (#path==1 and "Цель рядом" or "Клеток до цели · "..(#path-1)) or "Разведай проход"
    if not goal and (sim.minibosses_defeated>=sim:stage_miniboss_target() or objective=="Жди мини-босса") then
        status="Ожидай появления"
    end
    ui:fit_text(x,742,status,.75,dim,350,42,true)
    ui:box(x,707,340,2,mint)
    if pinned and select_stop then
        ui:fit_text(x,630,"Когда достигнешь цели, карта снова покажет путь по заданию.",.75,dim,344,120,true)
        ui:button(x,536,350,64,"Снять метку",function()
            Routes.pin(sim,nil)
            select_stop(1)
        end,true,.84)
    elseif option and select_stop then
        local px,py=map_point(world,option.pos,grid.left,grid.top,tile)
        frame_marker(ui,px,py,ui.colors.gold,13)
        local prompt=option.finish and hint or ("Выбор · "..index.." / "..#options)
        ui:fit_text(x,672,prompt,.76,ui.colors.gold,350,40,true)
        local function next_stop() select_stop(index%#options+1) end
        local label=option.name..(#options>1 and "  >" or "")
        ui:button(x,611,350,64,label,next_stop,false,.84)
        ui:button(x,536,350,64,"Закрепить",function()
            Routes.pin(sim,option)
            select_stop(1)
        end,true,.84)
    else
        ui:fit_text(x,587,"Исследуй окрестности, чтобы выбрать остановку.",.78,dim,344,124,true)
    end

    ui:surface(288,275,464,446,"card")
    ui:text(86,451,"Обозначения",1.02,mint)

    local legend = {
        {"cells", "player", "Твой организм", vmath.vector4(.88, 1, .96, 1)},
        {"collectibles", "bio", "Колония", vmath.vector4(.35, 1, .76, 1)},
        {"cells", "field", "Гнездо · серое истощено", vmath.vector4(.98, .72, .33, 1)},
        {"collectibles", "cyst_2", "Циста с наградой", vmath.vector4(.82, .56, 1, 1)},
        {"collectibles", "core", "Главная угроза", vmath.vector4(1, .43, .49, 1)},
        {nil, nil, "Ценный нутриент", vmath.vector4(.84, .68, 1, 1)},
    }
    for i, item in ipairs(legend) do
        local y = 390 - (i - 1) * 58
        if item[1] then ui:image(item[1], item[2], 109, y, 36, 36)
        else frame_marker(ui, 109, y, item[4], 10) end
        ui:fit_text(152, y, item[3], .83, pale, 344, 46)
    end
    if hint and (not options[1] or not options[1].finish) then
        ui:fit_text(x,458,hint,.74,ui.colors.gold,350,39,true)
    end
    ui:button(2332, 394, 94, 94, "+", set_zoom and zoom<1.12 and function() set_zoom(math.min(1.12,zoom+.12)) end,false,1.35)
    ui:button(2332, 300, 94, 94, "−", set_zoom and zoom>.76 and function() set_zoom(math.max(.76,zoom-.12)) end,false,1.35)
    ui:button(2228, 174, 304, 78, "Общий вид", locate, false, .98)
end

return MapView
