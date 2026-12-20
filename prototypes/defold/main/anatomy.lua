local Attack=require "main.run.organ_attack"
local Catalog = require "main.run.catalog"
local Evolution = require "main.run.evolution_rules"
local Rewards = require "main.run.rewards"
local Tissue = require "main.tissue_motion"
local GelShape = require "main.gel_shape"
local Curves = require "visual_core.geometry"

local Anatomy = {}
local TAU = 2 * math.pi
local OVERLAY_DIAMETER = 4.2
local properties = {}
for _, name in ipairs({"ranks", "glands", "action", "barrier", "mouth", "body", "edge", "lip", "growth", "appendages", "process", "ultimate", "hunt",
    "shape_12", "shape_34", "shape_56", "shape_78", "shape_rest"}) do
    properties[name] = hash("anatomy_" .. name)
end
local shape_properties = {properties.shape_12, properties.shape_34, properties.shape_56,
    properties.shape_78, properties.shape_rest}

local function unit(value)
    return math.max(0, math.min(1, value))
end

local function smoothstep(lo, hi, value)
    local t = unit((value - lo) / (hi - lo))
    return t * t * (3 - 2 * t)
end

local function stage(rank)
    if rank >= 10 then return 3 end
    if rank >= 6 then return 2 end
    if rank >= 3 then return 1 end
    return 0
end

local function set(node, name, x, y, z, w)
    gui.set(node, properties[name], vmath.vector4(x, y, z, w))
end

local function new_box(layer)
    local node = gui.new_box_node(vmath.vector3(), vmath.vector3())
    if layer then gui.set_layer(node, layer) end
    gui.set_material(node, "anatomy")
    return node
end

function Anatomy.new(layer)
    local legacy_curve=sys.get_config_string("microgen.visual_capture","0")=="1"
        and sys.get_config_string("microgen.mg22_profile","0")=="1"
        and sys.get_config_string("microgen.mg22_curve","1")=="0"
    return {node = new_box(layer), layer = layer, ribbons = {}, lashes = {}, points = {}, legacy_curve=legacy_curve}
end

local silhouette=GelShape.radius

local ARCH = {}
for i = 0, 16 do ARCH[i] = math.max(0, math.sin(i / 16 * math.pi)) ^ 0.85 end

local function jaw(shape, activation)
    local gap = 0.016 + activation * 0.19
    local width = 0.23 + activation * 0.18
    local center = silhouette(shape, 0) - (0.105 + activation * 0.15)
    local across_scale, fit = 1, 1
    local cone = math.tan(0.67)
    for i = 0, 16 do
        local across = math.abs((i / 16 - 0.5) * width * 2)
        if across > 0.00001 then
            across_scale = math.min(across_scale, math.max(0.03, center - gap * ARCH[i] * 1.42) * cone / across)
        end
    end
    width = width * across_scale
    for i = 0, 16 do
        local across = (i / 16 - 0.5) * width * 2
        for j = 1, 2 do
            local depth = center + (j == 1 and 0.38 or -1.42) * gap * ARCH[i]
            local length = math.sqrt(depth * depth + across * across)
            fit = math.min(fit, silhouette(shape, math.atan2(across, depth)) * 0.96 / math.max(0.00001, length))
        end
    end
    return center * fit, width * fit, gap * fit
end

local function front_feeding(entries, facing, progress_field)
    local activation = 0
    for _, entry in ipairs(entries) do
        if entry.captured and entry.entry_angle and math.cos(entry.entry_angle - facing) > math.cos(0.7) then
            activation = math.max(activation, math.sin(math.pi * unit(entry[progress_field] or 0)))
        end
    end
    return activation
end

local function hex_color(hex)
    local rgb = tonumber(hex, 16)
    return {math.floor(rgb / 65536) / 255, math.floor(rgb / 256) % 256 / 255, rgb % 256 / 255}
end

local function blend(a, b, weight)
    return {a[1] + (b[1] - a[1]) * weight, a[2] + (b[2] - a[2]) * weight, a[3] + (b[3] - a[3]) * weight}
end

local ACID, INFECTION = hex_color("bbec76"), hex_color("ec9bd5")
local WHITE = {1, 1, 1}

local function organ_color(build, name, base)
    local grade = build:quality(name)
    return grade > 0 and blend(base, hex_color(Rewards.quality_color(grade)), 0.63) or base
end

local function deform(pose, x, y)
    if pose and Tissue.deform_point then return Tissue.deform_point(pose, x, y) end
    return x, y
end

-- Тот же корень, цель и десять точек прежней ленты. Контрольные точки
-- задают плавный изгиб без увеличения числа сегментов или боевой дальности.
local function strike_controls(points,rx,ry,tx,ty,bend)
    local vx,vy=tx-rx,ty-ry
    local reach=math.sqrt(vx*vx+vy*vy)
    -- Нормаль к фактическому направлению удара: при боковой цели
    -- изгиб больше не вырождается в прямую. Амплитуда непрерывно
    -- стремится к нулю при совпадении корня и цели.
    local factor=reach>0 and math.min(.33,reach*.18)/reach or 0
    if bend then factor=factor*bend end
    local bx,by=vy*factor,-vx*factor
    points[1][1],points[1][2]=rx,ry
    points[2][1],points[2][2]=rx+vx/3+bx*.72,ry+vy/3+by*.72
    points[3][1],points[3][2]=rx+vx*2/3+bx,ry+vy*2/3+by
    points[4][1],points[4][2]=tx,ty
end

function Anatomy.test_curves()
    local p={{},{},{},{}}
    strike_controls(p,0,0,2,0)
    local x,y=Curves.cubic_bezier(p[1],p[2],p[3],p[4],0)
    local ex,ey=Curves.cubic_bezier(p[1],p[2],p[3],p[4],1)
    assert(x==0 and y==0 and ex==2 and ey==0,"Curve endpoints must remain fixed")
    local previous=0
    for i=1,9 do
        local sx,sy=Curves.cubic_bezier(p[1],p[2],p[3],p[4],i/9)
        assert(sx>=previous and sx<=2.000001 and math.abs(sy)<=.33,"Bounded tentacle arc")
        previous=sx
    end
    strike_controls(p,0,0,0,2)
    local lateral_x,lateral_y=Curves.cubic_bezier(p[1],p[2],p[3],p[4],.5)
    assert(lateral_x>.1 and lateral_x<=.33 and math.abs(lateral_y-1)<.000001,
        "Lateral strike must retain a smooth transverse arc")
    strike_controls(p,1,1,1,1)
    local cx,cy=Curves.cubic_bezier(p[1],p[2],p[3],p[4],.5)
    assert(cx==1 and cy==1,"Zero-length strike must not generate a loop")
end

local function tendril(state, draw, angle, phase, length, width, pigment, strike)
    local index = draw.count + 1
    draw.count = index
    local node = state.ribbons[index]
    if not node then
        node = new_box(state.layer)
        state.ribbons[index] = node
    end
    gui.set_enabled(node, true)
    local dir_x, dir_y = math.cos(angle), math.sin(angle)
    local anchor = silhouette(draw.shape, angle)
    local root_x, root_y = dir_x * 0.76 * anchor, dir_y * 0.76 * anchor
    local deform_x, deform_y = deform(draw.pose, root_x, root_y)
    local left, right, bottom, top = math.huge, -math.huge, math.huge, -math.huge
    local points = state.points
    local controls=state.strike_controls
    if strike and not state.legacy_curve then
        if not controls then controls={{},{},{},{}};state.strike_controls=controls end
        strike_controls(controls,deform_x,deform_y,strike.x,strike.y,strike.bend)
    end
    for i = 0, 9 do
        local t = i / 9
        local swell = math.sin(t * 4 + phase * 1.5) * t * 0.24
        local extension = 0.76 + t * length
        local x = dir_x * anchor * extension + dir_y * swell + deform_x - root_x
        local y = dir_y * anchor * extension - dir_x * swell + deform_y - root_y
        if strike then
            local sx,sy
            if state.legacy_curve then
                -- Старый визуальный вариант только для A/B изолированной фикстуры.
                local arc=math.sin(t*math.pi)*.25
                sx=deform_x+(strike.x-deform_x)*t+dir_y*arc
                sy=deform_y+(strike.y-deform_y)*t-dir_x*arc
            else
                sx,sy=Curves.cubic_bezier(controls[1],controls[2],controls[3],controls[4],t)
            end
            x = x + (sx - x) * strike.extension
            y = y + (sy - y) * strike.extension
        end
        points[2 * i + 1], points[2 * i + 2] = x, y
        left, right, bottom, top = math.min(left, x), math.max(right, x), math.min(bottom, y), math.max(top, y)
    end
    local flash = strike and strike.flash or 0
    local pad = width * (1 + 1.3*flash) + 2 / math.max(1, draw.radius)
    local x, y = (left + right) * 0.5, (bottom + top) * 0.5
    local w, h = right - left + 2 * pad, top - bottom + 2 * pad
    gui.set_position(node, vmath.vector3(draw.x + draw.radius * (x * draw.cos + y * draw.sin),
        draw.y + draw.radius * (y * draw.cos - x * draw.sin), 0))
    gui.set_size(node, vmath.vector3(w * draw.radius, h * draw.radius, 0))
    gui.set_rotation(node, draw.angle)
    for i = 1, 5 do
        local j = (i - 1) * 4 + 1
        gui.set(node, shape_properties[i], vmath.vector4(points[j] - x, points[j + 1] - y,
            points[j + 2] - x, points[j + 3] - y))
    end
    set(node, "mouth", w, h, width, draw.radius)
    set(node, "growth", flash, 0, 0, 1)
    set(node, "edge", pigment[1], pigment[2], pigment[3], strike and strike.extension or 0)
end

local function strike_tip(state, sim, limb, target, extension, radius, cosine, sine)
    local tip = state.lashes[limb] or {}
    local x, y = target.x - sim.player.x, target.y - sim.player.y
    tip.x, tip.y = (x * cosine + y * sine) / radius, (x * sine - y * cosine) / radius
    tip.extension, tip.flash, tip.bend = extension, 0, nil
    state.lashes[limb] = tip
    return tip
end

function Anatomy.update(state, sim, x, y, radius, _, pose, visual_time)
    local node, build = state.node, sim.build
    gui.set_enabled(node,true)
    local genome = sim.player_genome
    local shape = pose and pose.shape or GelShape.for_genome(genome)
    local time = visual_time or sim.elapsed
    if state.sim~=sim then
        state.sim,state.growth,state.time=sim,{},time
        state.last_hp,state.recovery,state.digestion=sim.hp,0,0
        for _,kind in ipairs({"tentacle","acid","infection"}) do
            state.growth[kind]=sim.build:evolved(kind) and 1 or 0
        end
    end
    local step=math.max(0,math.min(.1,time-state.time))
    state.time=time
    for _,kind in ipairs({"tentacle","acid","infection"}) do
        state.growth[kind]=sim.build:evolved(kind) and math.min(1,state.growth[kind]+step/2.2) or 0
    end
    local facing, phase = sim.facing, genome.phase - genome.rotation
    local cosine, sine = math.cos(facing), math.sin(facing)
    local angle = vmath.vector3(0, 0, -math.deg(facing))
    local world_radius = sim:body_radius()
    local acid, enzymes, infection = build:rank("acid"), build:rank("enzymes"), build:rank("infection")
    local barrier, tentacle, cilia = build:rank("barrier"), build:rank("tentacle"), build:rank("cilia")
    local evolved_tentacle=build:evolved("tentacle")
    local pigment=sim:body_color()
    if state.pigment~=pigment then
        state.pigment=pigment
        state.body_color=hex_color(pigment)
        state.edge_color=blend(state.body_color,WHITE,.38)
    end
    local body,edge=state.body_color,state.edge_color
    local bite = math.max(Attack.jaw_gap((1-unit(sim.bite_flash or 0))/Attack.bite_decay), unit(sim.hound_charge or 0), front_feeding(sim.enemies, facing, "engulf"),
        front_feeding(sim.pickups, facing, "progress"), front_feeding(sim.remains, facing, "progress"))
    local mantle, block = 0, 0
    for limb in pairs(state.lashes) do state.lashes[limb] = nil end
    for _, effect in ipairs(sim.effects) do
        local life = unit(effect.life / math.max(effect.max, 0.001))
        if effect.type == "lash" and effect["end"] then
            local extension = Attack.extension(effect)
            local limb = effect.limb or 0
            local tip = strike_tip(state, sim, limb, effect["end"], extension, world_radius, cosine, sine)
            local flash,bend = Attack.stroke(effect)
            tip.flash = flash
            tip.bend = 1 + (limb%2==0 and 1 or -1)*3.2*bend
        elseif effect.type=="impact" and effect.style=="fist" then
            local extension=Attack.extension(effect)
            local flash=Attack.stroke(effect)
            local limbs=Catalog.tentacle_count(tentacle)
            for limb=0,limbs-1 do
                local tip=strike_tip(state,sim,limb,effect.pos,extension,world_radius,cosine,sine)
                local side=limb%2==0 and 1 or -1
                tip.bend=side*(1.1+limb*.25)
                tip.flash=flash*.52
                tip.x=tip.x+side*.12*math.sin(effect.heading-facing)
                tip.y=tip.y+side*.12*math.cos(effect.heading-facing)
            end
        elseif effect.type == "mantle" then
            mantle = math.sin(math.pi * life)
        elseif effect.type == "barrier_block" then
            block = math.max(block, life)
        end
    end
    if evolved_tentacle then
        for _, enemy in ipairs(sim.enemies) do
            if (enemy.crown_time or 0) > 0 and Evolution.crown_eligible(world_radius, enemy, build:rank("magnet")) then
                local extension = smoothstep(0, 0.18, enemy.crown_age or 0) * smoothstep(0, 0.18, enemy.crown_time)
                for _, limb in ipairs(enemy.crown_limbs or {}) do
                    local side = limb % 2 == 0 and -1 or 1
                    local offset = {x = enemy.pos.x - sim.player.x, y = enemy.pos.y - sim.player.y}
                    local tip = Evolution.crown_tip(offset, enemy.r, side, time + limb)
                    tip.x, tip.y = tip.x + sim.player.x, tip.y + sim.player.y
                    strike_tip(state, sim, limb, tip, extension, world_radius, cosine, sine)
                end
            end
        end
    end

    local draw = state.draw or {}
    state.draw = draw
    draw.x, draw.y, draw.radius, draw.angle, draw.cos, draw.sin, draw.shape, draw.pose, draw.count =
        x, y, radius, angle, cosine, sine, shape, pose, 0
    local count = Catalog.tentacle_count(tentacle)
    local tentacle_color = organ_color(build, "tentacle", edge)
    if evolved_tentacle and acid > 0 then tentacle_color = blend(tentacle_color, ACID, 0.35) end
    if evolved_tentacle and infection > 0 then tentacle_color = blend(tentacle_color, INFECTION, 0.25) end
    local windup=Attack.prepare(sim)
    local lash_mask=0
    for i=0,count-1 do
        local strike=state.lashes[i]
        if (strike and strike.extension>.04) or windup>0 then
            lash_mask=lash_mask+2^i
            tendril(state,draw,-phase-i*TAU/count,time+phase+i,
                1.02+tentacle*.055+state.growth.tentacle*.17-windup*.58,
                .125+tentacle*.009+windup*.036,tentacle_color,strike)
        end
    end
    local speed=build:rank("speed")
    local sensory=genome.family==5 or build:rank("magnet")>0
    set(node,"appendages",count,cilia,speed,sensory and 1 or 0)
    for i = draw.count + 1, #state.ribbons do gui.set_enabled(state.ribbons[i], false) end

    if state.shape ~= shape then
        for i, property in ipairs(shape_properties) do gui.set(node, property, shape[i]) end
        state.shape = shape
    end
    if state.jaw_shape ~= shape or state.bite ~= bite then
        state.center, state.width, state.gap = jaw(shape, bite)
        state.jaw_shape, state.bite = shape, bite
    end
    set(node, "mouth", state.center, state.width, state.gap, 1 / radius)
    local diameter = radius * OVERLAY_DIAMETER
    gui.set_position(node, vmath.vector3(x, y, 0))
    gui.set_size(node, vmath.vector3(diameter, diameter, 0))
    gui.set_rotation(node, angle)
    local devour, spikes = build:rank("devour"), build:rank("spikes")
    local lip = organ_color(build, "devour", edge)
    local wound_seed = ((genome.seed * 73 + genome.identity * 151) % 997) / 997 * TAU
    local distress = smoothstep(0.04, 1, 1 - unit(sim.hp / math.max(1, sim.max_hp)))
    -- Визуальный отклик только на фактическое изменение HP и захват ткани.
    local gain=math.max(0,sim.hp-(state.last_hp or sim.hp))
    state.last_hp=sim.hp
    state.recovery=math.min(1,(state.recovery or 0)*math.exp(-step*3.1)+gain*3/math.max(1,sim.max_hp))
    local digest=sim.digesting_id and sim.digesting_id~=-1 and 1 or bite
    state.digestion=(state.digestion or 0)+(digest-(state.digestion or 0))*(1-math.exp(-step*6))
    -- Два признака эволюции в свободном компоненте существующей константы.
    state.hybrid_evolution=(build:evolved("cilia") and 1 or 0)+(build:evolved("barrier") and 2 or 0)
    set(node,"process",state.digestion,state.recovery,build:rank("regen"),state.hybrid_evolution)
    local cd=sim.cooldowns or {}
    local frenzy=cd.predator_frenzy_active or 0
    local escape=cd.predator_escape_active or 0
    local cocoon=cd.toxic_cocoon_active or 0
    local swarm=cd.colony_swarm_active or 0
    local bastion=cd.colony_bastion_active or 0
    -- Положительный защитный сигнал — инстинкт хищника, отрицательный — бастион.
    -- Таймеры принадлежат боевой модели, не создаём новую механику.
    local defensive=unit(escape/.5)-unit(bastion/.5)
    local ultimate=state.ultimate
    if not ultimate then ultimate={0,0,0,0};state.ultimate=ultimate end
    ultimate[1],ultimate[2],ultimate[3],ultimate[4]=unit(frenzy/.5),unit(cocoon/.5),unit(swarm/.5),defensive
    set(node,"ultimate",ultimate[1],ultimate[2],ultimate[3],ultimate[4])
    set(node, "ranks", build:rank("armor"), spikes, devour, build:rank("pulse"))
    set(node, "glands", acid, enzymes, infection, barrier)
    set(node, "action", time, bite, -phase, mantle)
    set(node, "hunt", sim.hound_charge or 0, sim.hound_hit_flash or 0, 0, 0)
    set(node, "barrier", block, build:rank("trail"), build:rank("division"), sim.spore_charge or 0)
    set(node, "body", body[1], body[2], body[3], distress)
    set(node, "edge", edge[1], edge[2], edge[3], -wound_seed)
    set(node, "lip", lip[1], lip[2], lip[3], lash_mask)
    set(node, "growth", state.growth.tentacle, state.growth.acid, state.growth.infection, 0)
    if pose and Tissue.apply_deformation then Tissue.apply_deformation(node, pose) end
end

function Anatomy.hide(state)
    gui.set_enabled(state.node,false)
    for _,node in ipairs(state.ribbons) do gui.set_enabled(node,false) end
end

return Anatomy
