local Attack=require "main.run.organ_attack"
local Stagger = require "main.run.boss_stagger"
local V = require "main.run.combat_math"
local Geometry = require "visual_core.effect_geometry"
local Effects = {}

local min, max, sin = math.min, math.max, math.sin
local pi, tau = math.pi, V.tau
local point, offset, heading = V.point, V.offset, V.angle
local thread_frames = {"thread_0", "thread_1", "thread_2"}
local bolt_frames = {"bolt_0", "bolt_1", "bolt_2"}

local function clamp(value)
    return max(0, min(1, value))
end

local function mix(a, b, u)
    return point(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u)
end

local function rgb(hex, alpha)
    hex = hex:gsub("^#", "")
    local value = tonumber(hex, 16)
    if not value then value = 0xd3b7f0 end
    return vmath.vector4(
        math.floor(value / 65536) / 255,
        math.floor(value / 256) % 256 / 255,
        value % 256 / 255,
        clamp(alpha)
    )
end

local function wave(scene, frame, p, radius, color, alpha, angle, squash, group)
    if alpha <= 0 or radius <= 0 then return end
    -- Atlas contours are inset to leave room for the soft outer stroke.
    local size = radius / 0.44
    scene:draw_combat(group or scene.effects, frame, p, size, size * (squash or 1), rgb(color, alpha), angle or 0)
end

local function filament(scene, frame, a, b, width, color, alpha)
    if alpha <= 0 then return end
    local x,y,length,angle=Geometry.segment(a.x,a.y,b.x,b.y,.8)
    if not length then return end
    scene:draw_combat(scene.effects, frame, point(x,y), length / 0.85, width,
        rgb(color, alpha), angle)
end

local function thread(scene, a, b, width, color, alpha, phase)
    local frame = thread_frames[math.floor(phase * 9) % #thread_frames + 1]
    filament(scene, frame, a, b, width, color, alpha)
end

local function speck(scene, p, radius, color, alpha)
    if alpha <= 0 then return end
    scene:draw_effect(scene.effects, "speck", p, radius, rgb(color, alpha), 0)
end

local function feedback(scene, sim, fx, t, q)
    local heal = fx.type == "heal"
    local amount = fx.amount or 0
    local scale = max(0.01, scene.scale)
    local p = point(fx.pos.x + (heal and -38 or 7) / scale, fx.pos.y - (18 + t * 24 + (heal and 20 or 0)) / scale)
    -- Не закрываем ядро игрока собственными числами. Остальные числа
    -- смещаем наружу от центра схватки, не меняя координаты событий.
    if fx.player or heal then
        local side=heal and -1 or 1
        p=point(fx.pos.x+side*(sim:body_radius()*.78+24/scale),
            fx.pos.y-sim:body_radius()*.75-(24+t*20)/scale)
    elseif scene.dense_combat then
        local dx,dy=fx.pos.x-sim.player.x,fx.pos.y-sim.player.y
        local length=math.sqrt(dx*dx+dy*dy)
        if length>1 then p=point(fx.pos.x+dx/length*46/scale,fx.pos.y+dy/length*46/scale) end
    end
    local text = heal and string.format(amount < 0.1 and "+%.2f" or "+%.1f", amount)
        or (amount < 1 and string.format("%.1f", amount) or tostring(math.floor(amount + 0.5)))
    local tint = heal and "69ffaf" or fx.player and "ff7185" or "ef9199"
    p=scene:place_feedback(p,text,.72)
    if not p then return end
    scene:draw_number(point(p.x + 1 / scale, p.y + 1 / scale), text, rgb("170c12", q * 0.8), 0.72)
    scene:draw_number(p, text, rgb(tint, min(1, fx.life * 2)), 0.72)
end

local function cloud(scene, p, r, t, alpha, angle, time)
    local color = "e4bd77"
    for i = -1, 1 do
        local a = angle + pi + i * 0.58
        local tip = offset(p, a, r * (0.3 + 0.48 * t))
        local spread = r * (0.24 + 0.20 * t)
        wave(scene, "plume", tip, spread, color, alpha * 0.8, a - time * 0.13 + i * 0.16)
        filament(scene, "petal", offset(p, a, r * 0.12), tip, spread * 1.3, color, alpha * 0.46)
    end
end

local function colony(scene, sim, p, r, t, alpha, time, toxic)
    local clones = sim:clone_positions()
    local color = toxic and "a9db69" or "f4b992"
    for i = 1, max(1, min(3, #clones)) do
        local q = clones[i] or p
        if V.distance_squared(p, q) > 4 then
            thread(scene, p, q, 32, color, alpha * 0.64, time + i)
        end
        if toxic then
            wave(scene, "membrane", q, r * (0.33 + t * 0.38), color, alpha, time * 0.25 + i)
            wave(scene, "plume", q, r * (0.4 + t * 0.4), color, alpha * 0.44, -time * 0.4 + i)
        else
            local beat = sin(t * pi * 3 + i) * 0.10
            wave(scene, "ring", q, r * (0.35 + beat), color, alpha, time * 0.25 + i)
            filament(scene, "petal", offset(q, pi, r * 0.33), offset(q, 0, r * 0.33),
                r * (0.6 + beat), color, alpha * 0.72)
        end
    end
end

-- A compound effect is built from a few tinted paths, so every synergy has its
-- own silhouette while sharing texture state and the scene's existing GUI pool.
function Effects.draw(scene, sim, fx)
    local kind, p = fx.type, fx.pos
    if not p or kind == "lash" then return end
    local q = clamp((fx.life or 0) / max(0.01, fx.max or 1))
    local t = 1 - q
    if kind == "damage" or kind == "heal" then
        feedback(scene, sim, fx, t, q)
        return
    end

    local time = sim.elapsed or 0
    local tip = fx["end"] or p
    local delta = V.distance_squared(tip, p)
    local angle = delta > 1 and heading(tip.x - p.x, tip.y - p.y) or time * 0.12
    local alpha = sin(pi * t)^0.65
    local r = fx.r or 22

    if kind=="blades" then
        local reach=r*(.86-.32*t*t)
        local width=28+fx.power*36
        local n=scene.dense_combat and 4 or 7
        local tint=fx.evolved and "ffd382" or "92f5df"
        for i=1,n do
            local a=fx.heading+((i-.5)/n-.5)*2.09
            local edge=offset(p,a,reach)
            scene:draw_combat(scene.effects,"projectile",edge,reach*3.1/n,width,
                rgb(tint,q),a+pi*.5)
            if not scene.dense_combat then
                local root=offset(p,a-.28,reach*.32)
                filament(scene,"thread_1",root,edge,width*.94,tint,q*.97)
            end
        end
        local sweep=fx.heading-1.04+2.08*clamp(t*2.7)
        local point_end=offset(p,sweep,reach)
        filament(scene,"thread_0",offset(p,sweep-.4,reach*.32),point_end,width*1.6,"fffacf",q)
        if fx.evolved then wave(scene,"membrane",point_end,width*.66,tint,q,sweep) end
    elseif kind=="impact" then
        local axis=fx.heading
        local size=r*(.28+fx.power*.18)
        local tint=fx.critical and "ffae58" or (fx.evolved and "ffe692" or "9cffe2")
        if fx.style=="fist" then
            local hand=mix(p,fx.origin,t*t)
            local base=mix(fx.origin,hand,.32)
            filament(scene,"thread_0",base,hand,size*2.4,tint,q)
            wave(scene,"membrane",hand,size,tint,q,axis,.94)
            scene:draw_effect(scene.effects,"surge",hand,size*1.28,rgb(tint,.92*q),axis)
            for i=-1,1 do
                local knuckle=offset(hand,axis+i*.78,size*.68)
                speck(scene,knuckle,size*.42,"efffca",q)
            end
        elseif fx.style=="ram" then
            for side=-1,1,2 do
                local flank=offset(fx.origin,axis+side*pi*.5,r*.86)
                filament(scene,"thread_0",offset(flank,axis,-r*1.5),flank,r*.44,"ff905f",q)
                filament(scene,"thread_1",flank,p,r*.62,"ffde86",q)
            end
            wave(scene,"ring",p,r*(.58+t),"ffcb84",q,axis,.54)
        end
        local rays=fx.critical and 6 or 3
        if scene.dense_combat then rays=fx.critical and 3 or 1 end
        for i=1,rays do
            local a=axis+(i-(rays+1)*.5)*.8
            local start=offset(p,a,size*(.18+t))
            local finish=offset(p,a,size*(1.15+t*1.45)*(fx.critical and 1.55 or 1))
            filament(scene,"thread_0",start,finish,size*.44,tint,q*q)
        end
        if fx.critical then wave(scene,"ring",p,size*(1.1+t*2),tint,q,axis) end
    elseif kind == "electric" or kind == "enzymes" or kind == "cilia" then
        local color = kind == "electric" and "a6e5ef" or kind == "enzymes" and "ebc787" or "b1e8c9"
        if kind == "electric" then
            local frame = bolt_frames[math.floor(t * 20) % #bolt_frames + 1]
            filament(scene, frame, p, tip, 23, color, alpha * 0.9)
        else
            thread(scene, p, tip, 22, color, alpha * 0.83, time)
        end
        if kind == "cilia" then
            for side = -1, 1, 2 do
                thread(scene, p, offset(p, angle + side * 0.5, r), 15, color, alpha * 0.43, time + side)
            end
        end
    elseif kind == "infection" then
        local advance = clamp(t / 0.55)
        local reached = mix(p, tip, advance * advance * (3 - 2 * advance))
        -- Один живой канал и три движущиеся споры вместо трёх параллельных полос.
        thread(scene,p,reached,scene.dense_combat and 12 or 19,"eba6da",alpha*.78,time)
        for j=0,(scene.dense_combat and 1 or 2) do
            local u=(t*1.6+j/3)%1
            speck(scene,offset(mix(p,reached,u),angle+pi/2,sin(u*pi*3+time*4)*6),
                2.7,"ffc9f2",alpha*.85)
        end
        if not scene.dense_combat then wave(scene,"membrane",reached,r*(.10+.12*t),"eba6da",alpha*.40,time) end
    elseif kind=="spike_hit" then
        local axis=fx.heading or angle
        wave(scene,"ring",p,r*(.65+1.6*t),"ffda86",q,axis,.68)
        if not scene.dense_combat then
            for side=-1,1,2 do
                local ray=axis+side*.82
                filament(scene,"thread_0",offset(p,ray,r*t),offset(p,ray,r*(1.55+1.6*t)),10*q+3,"fff3bd",q)
            end
        end
    elseif kind == "bite" then
        local axis=fx.heading or angle
        local gap=Attack.jaw_gap(t*fx.max)
        local joint=offset(p,axis,-r*.32*t)
        for side=-1,1,2 do
            local normal=axis+side*pi*.5
            local hinge=offset(joint,normal,r*.76)
            local jaw=offset(hinge,axis,r*.68)
            local fang=offset(offset(joint,axis,r*1.04),normal,r*(.04+gap*.58))
            filament(scene,"thread_1",hinge,jaw,r*.78,"ffb67c",q)
            filament(scene,"thread_0",jaw,fang,r*.72,"fff7cf",q)
        end
        speck(scene,offset(joint,axis,r),r*.32,"fff3ba",q*(1-gap))
    elseif kind == "acid_grasp" then
        local color = "b9f27b"
        r = max(22, r)
        if scene.dense_combat then
            thread(scene,p,tip,14+r*.12,color,alpha*.8,time)
            speck(scene,tip,5,color,alpha*.85)
            return
        end
        for side = -1, 1, 2 do
            local normal = angle + side * pi / 2
            local root = offset(p, normal, r * 0.15)
            local finish = offset(tip, normal, r * 0.19 * q)
            thread(scene, root, finish, 18 + r * 0.32, color, alpha * 0.9, time + side)
            filament(scene, "petal", finish, offset(tip, angle, r * 0.17), r * 0.85, color, alpha * 0.88)
        end
        wave(scene, "membrane", tip, r * (0.23 + 0.30 * t), color, alpha * 0.58, time)
    elseif kind == "spike_pulse" then
        wave(scene, "thorn", p, r * (0.35 + t * 0.90), "90d4f2", alpha, -time * 0.29)
    elseif kind == "toxic_colony" or kind == "metabolic_colony" then
        colony(scene, sim, p, max(22, r), t, alpha, time, kind == "toxic_colony")
    elseif kind == "spore_feast" then
        local color = "e1a1ee"
        r = max(22, r)
        local petals=scene.dense_combat and 3 or 6
        for i = 0, petals-1 do
            local a = i * tau / petals + time * 0.18
            local root = offset(p, a, r * (0.95 - 0.56 * t))
            local finish = offset(p, a + 0.48, r * (0.35 - 0.20 * t))
            filament(scene, "petal", root, finish, r * 0.45, color, alpha)
            if not scene.dense_combat then wave(scene, "membrane", root, r * 0.09 * (1 - t * 0.6), color, alpha * 0.75, a + time) end
        end
    elseif kind == "enzyme_bite" then
        local color = "ffcf84"
        r = max(22, r)
        for side = -1, 1, 2 do
            local a = angle + side * (1.45 + 0.50 * q)
            wave(scene, "jaw", tip, r * (0.35 + 0.10 * sin(t * pi)), color, alpha, a)
        end
        wave(scene, "arc", tip, r * (0.22 + t * 0.35), color, alpha * 0.48, angle + pi)
    elseif kind == "conductive_bath" then
        local color = "8ef4ef"
        r = max(22, r)
        if delta <= 4 then tip = offset(p, angle, r * 0.8) end
        local frame = bolt_frames[math.floor(t * 22) % #bolt_frames + 1]
        filament(scene, frame, p, tip, 32, color, alpha)
        for i = 0, 3 do
            local root = mix(p, tip, 0.2 + i * 0.18)
            local branch = angle + (i % 2 == 0 and -1 or 1)
            filament(scene, bolt_frames[i % #bolt_frames + 1], root, offset(root, branch, r * 0.36), 18,
                color, alpha * 0.72)
        end
        wave(scene, "membrane", tip, r * (0.28 + 0.42 * t), color, alpha * 0.67, time * 3.0)
    elseif kind == "barbed_cilia" then
        r = max(22, r)
        for i = -2, 2 do
            local root = offset(p, angle + pi / 2, i * r * 0.18)
            local finish = offset(offset(root, angle, r * (0.45 + 0.3 * sin(t * pi))),
                angle + pi / 2, r * 0.13 * sin(t * pi + i * 0.4))
            filament(scene, "barb", root, finish, 25, "a7efbf", alpha)
        end
    elseif kind == "shield_pulse" then
        local color = "a4bfff"
        wave(scene,"membrane",p,r*(.65+t*.35),color,alpha*.82,time*.7)
        wave(scene,"corona",p,r*(.86+t*.34),color,alpha*.42,time*.08)
    elseif kind == "ferment_cloud" then
        cloud(scene, p, max(22, r), t, alpha, angle, time)
    elseif kind == "barrier_block" then
        wave(scene, "skin", sim.player, r, "78bfff", q * 0.39, time * 0.11)
        wave(scene, "membrane", sim.player, r * (1 + t * 0.13), "a3d6ff", q, time * 0.11)
    elseif kind == "membrane_break" then
        for i = -2, 2 do
            local a = angle + i * 0.46
            filament(scene, "beam", offset(p, a, r * t * 0.65), offset(p, a, r * (0.38 + t)), 8, "ffcf83", q)
        end
    elseif kind == "mantle" then
        wave(scene, "arc", p, r * (0.9 + t * 0.6), "c7f27f", alpha * 0.9, angle)
    elseif kind == "womb_feed" or kind == "womb_burst" then
        local radius = r * (0.35 + t * 0.65)
        wave(scene, "membrane", sim.player, radius, "eea1d8", alpha * 0.77, time * 0.6)
        if kind == "womb_burst" then
            wave(scene, "corona", sim.player, radius * 0.86, "ffcfec", alpha * 0.67, -time * 0.2)
        end
    elseif kind == "assimilate" or kind == "mutation" then
        local color = fx.color or (kind == "mutation" and "98eecb" or "d3b7f0")
        local center = sim.player
        if kind == "mutation" then
            wave(scene, "ring", center, r * (0.45 + t * 0.5), color, alpha * 0.87, time * 0.3)
        end
        for i = 0, 7 do
            local a = i * 2.399 + time * 0.15
            local particle = offset(center, a, r * (0.15 + 0.55 * t))
            speck(scene, particle, 3 * q + 0.5, color, alpha * 0.75)
        end
        if fx.text then
            local text_y = min(170 / scene.scale, sim:body_radius() * 1.5 + 35 / scene.scale)
            scene:draw_number(offset(center, pi / 2, text_y), fx.text, rgb(color, min(1, fx.life * 1.5)), 1)
        end
    else
        local color = kind == "hurt" and "f5989e" or "9be8db"
        wave(scene, "ring", p, r * (1 - q * 0.6), color, q * 0.60, time * 0.18)
    end
end

-- Визуальный бюджет: новые сигналы важнее старых повторов. Модель боя не меняется.
local essential={barrier_block=true,membrane_break=true,shield_pulse=true,mutation=true,assimilate=true,hurt=true}
function Effects.select_feedback(scene, entries)
    local result={}
    local distance=110/max(.01,scene.scale)
    for pass=1,2 do
        for i=#entries,1,-1 do
            local fx=entries[i]
            if fx.pos and (fx.type=="damage" or fx.type=="heal") and (fx.life or 0)>0
                and (fx.max or 0)-fx.life<=.50
                and ((pass==1)==(fx.player==true or fx.type=="heal")) then
                local cluster
                for _,item in ipairs(result) do
                    if item.type==fx.type and item.player==fx.player
                        and (fx.player or V.distance_squared(item.pos,fx.pos)<=distance*distance) then
                        cluster=item;break
                    end
                end
                if cluster then
                    cluster.amount=cluster.amount+(fx.amount or 0)
                elseif #result<6 then
                    result[#result+1]={type=fx.type,player=fx.player,pos=fx.pos,
                        amount=fx.amount or 0,life=fx.life,max=fx.max}
                end
            end
        end
    end
    return result
end

function Effects.draw_batch(scene, sim)
    local entries=sim.effects
    -- Сначала важные сигналы. Повторяющиеся защитные и лечебные ореолы
    -- не рисуются поверх друг друга.
    local seen={}
    for i=#entries,1,-1 do
        local fx=entries[i]
        if essential[fx.type] and not seen[fx.type] then
            seen[fx.type]=true
            Effects.draw(scene,sim,fx)
        end
    end
    local start=scene.effects.count
    local budget=scene.dense_combat and 24 or 36
    local per_kind=scene.dense_combat and 1 or 2
    local maximum=scene.dense_combat and 7 or 10
    scene.secondary_limit=start+budget
    local kinds={}
    local drawn=0
    for i=#entries,1,-1 do
        local fx=entries[i]
        local kind=fx.type
        if not essential[kind] and kind~="damage" and kind~="heal" and kind~="lash"
            and (kinds[kind] or 0)<per_kind and drawn<maximum and scene.effects.count-start<budget
            and (fx.max or 0)-(fx.life or 0)<=.48 then
            local before=scene.effects.count
            scene.secondary_effect=true
            Effects.draw(scene,sim,fx)
            scene.secondary_effect=false
            if scene.effects.count>before then
                kinds[kind]=(kinds[kind] or 0)+1
                drawn=drawn+1
            end
        end
    end
    scene.secondary_limit=nil
    scene.secondary_nodes=scene.effects.count-start
    for _,fx in ipairs(Effects.select_feedback(scene,entries)) do
        Effects.draw(scene,sim,fx)
    end
end

function Effects.draw_field(scene, field, time, compact)
    local p, r = field.pos, field.r
    local color = field.hostile and "e499b6" or field.kind == "spore" and "dfa3ec" or "b2dd75"
    local alpha = clamp(field.life / 0.5) * (field.hostile and 0.55 or 0.28)
    local age = field.max - field.life
    if scene.dense_combat then
        -- Вражеское поле всегда сохраняет контур своего полного радиуса.
        -- Дружеское поле остаётся мягким пятном, а не ещё одним кольцом.
        if field.hostile then
            wave(scene,"ring",p,r,color,clamp(field.life/.5)*.72,0,nil,scene.fields)
        else
            wave(scene,"skin",p,r,color,clamp(field.life/.5)*.075,field.pos.x*.2,nil,scene.fields)
        end
        return
    end
    if not compact then
        wave(scene, "skin", p, r, color, (field.hostile and 0.36 or 0.18) * field.life / field.max, field.pos.x * 0.2,
            nil, scene.fields)
    elseif field.hostile then
        wave(scene, "ring", p, r, color, min(0.88, field.life * 1.6), time * 0.08, nil, scene.fields)
    end
    for i = 0, (not compact and field.hostile and 1 or 0) do
        local radius = r * (0.64 + i * 0.23 + sin(time * 1.2 + i + age) * 0.035)
        wave(scene, "membrane", p, radius, color, alpha * (0.72 - i * 0.2), time * 0.08 + i * 1.7,
            0.84 + i * 0.08, scene.fields)
    end
end

function Effects.draw_infection(scene, actor, time, enzyme)
    local color = enzyme and "ffc16d" or "fa69c5"
    local phase = actor.genome and actor.genome.phase or actor.phase or 0
    local radius = actor.r * (1.15 + sin(time * 3 + phase) * 0.032)
    local remaining = enzyme and actor.enzyme_time or actor.infect
    local growth = min(1, max(0.55, (4.5 - (remaining or 2)) * 1.8))
    wave(scene, "vessel", actor.pos, radius * growth * 0.83, color, 0.37 + sin(time * 3 + phase) * 0.08,
        phase + sin(time * 1.4) * 0.15)
end

function Effects.draw_shot(scene, shot)
    local angle = heading(shot.vel.x, shot.vel.y)
    local color = shot.hostile and "e27e9d" or "e7d1a7"
    local tail=offset(shot.pos,angle+pi,shot.hostile and 18 or 54)
    filament(scene,shot.hostile and "thread_1" or "thread_0",tail,shot.pos,shot.hostile and 5 or 8,color,.62)
    if shot.hostile then
        scene:draw_combat(scene.effects,"projectile",offset(shot.pos,angle,-5.1),19,8,rgb(color,.98),angle)
    elseif not scene.secondary_limit or scene.effects.count<scene.secondary_limit then
        local force=clamp((shot.damage or 0)/80)
        scene:draw_atlas(scene.effects,"combat","projectile",offset(shot.pos,angle,-8),
            27+12*force,14+7*force,rgb("fff0b0",1),angle)
    end
    wave(scene,"ring",shot.pos,6.5,shot.hostile and "ff9daf" or "ffe5b6",.38,angle)
end

function Effects.draw_spitter(scene, sim, enemy, time)
    local windup = enemy.spit_windup or 0
    if windup <= 0 then return end
    local charge = Geometry.charge(windup,0.65)
    local angle = enemy.spit_angle or 0
    local aim = sim.player
    local dx, dy = aim.x - enemy.pos.x, aim.y - enemy.pos.y
    local distance = math.sqrt(dx * dx + dy * dy)
    local length = min(520, distance)
    local root = offset(enemy.pos, angle, enemy.r * 0.8)
    local tip = offset(enemy.pos, angle, length)
    local pulse = 0.5 + 0.5 * sin(time * 18)
    local pulse_pos = mix(root,tip,0.24+charge*0.56+sin(time*12)*0.035)
    -- Контрастный контур отделяет линию прицеливания от биома, а импульс
    -- движется по ней к игроку и показывает направление будущего выстрела.
    local pixel=1/max(.01,scene.scale or 1)
    filament(scene,"beam",root,tip,max(16+charge*5,7*pixel),"202719",0.48+charge*0.20)
    filament(scene,"beam",root,tip,max(5+charge*4,3*pixel),"d8ef8b",0.76+charge*.16)
    speck(scene,pulse_pos,enemy.r*0.095,"f4ffd0",0.82)
    wave(scene, "ring", enemy.pos, enemy.r * (0.75 + pulse * 0.12), "d8ef8b",
        0.26 + charge * 0.30, time * 0.4)
    wave(scene, "plume", root, enemy.r * (0.18 + charge * 0.08), "eff7ad",
        0.30 + charge * 0.35, angle)
end

local ENEMY_MARKERS = {
    spitter = {frame = "plume", color = "e4f694"},
    miniboss = {frame = "corona", color = "ddadfb"},
}

function Effects.draw_enemy_marker(scene, sim, actor, time)
    local kind = actor.kind
    if kind ~= "prey" and kind ~= "hunter" and kind ~= "spitter" and kind ~= "miniboss" then return end
    if actor.captured or not actor.hp or actor.hp <= 0 or not actor.max_hp then return end
    local scale = max(0.01, scene.scale)
    if actor.food_guard then
        local pulse=.5+.5*sin(time*2.4)
        wave(scene,"corona",actor.pos,actor.r*(1.55+.10*pulse),"ffb56f",.25+.08*pulse,time*.08)
        wave(scene,"ring",actor.pos,actor.r*1.30,"ffe0a2",.88,0)
        if sim:_can_be_absorbed(actor) then
            wave(scene,"ring",actor.pos,max(actor.r*1.17,25/scale),"70ffbb",.76,0)
        end
        scene:draw_world_label(point(actor.pos.x,actor.pos.y-actor.r-22/scale),"СТРАЖ ПИЩИ",
            rgb("ffe0a2",1),.68)
        return
    end
    -- Метка использует те же ограничения, что и фактическое поглощение в бою.
    if sim:_can_be_absorbed(actor) then
        local radius = max(actor.r * 1.23, 25 / scale)
        local pulse = 0.5 + 0.5 * sin(time * tau / 0.8)
        if scene.dense_combat then
            speck(scene,point(actor.pos.x,actor.pos.y-actor.r-8/scale),5/scale,"70ffbb",.9)
        else
            wave(scene, "ring", actor.pos, radius, "70ffbb", 0.53 + 0.12 * pulse, 0)
        end
        -- Только визуальное кольцо; текстовая подсказка больше не нужна.
        return
    end
    if sim:is_chemoreceptor_marked(actor) then
        wave(scene,"ring",actor.pos,max(actor.r*1.2,25/scale),"c7acff",.88,0)
        scene:draw_world_label(point(actor.pos.x,actor.pos.y-actor.r-18/scale),"ЦЕЛЬ",rgb("dbc9ff",1),.72)
    -- Манёвр охотника остаётся в AI; отдельная текстовая метка не нужна.
    end
    -- Обычная метка охотника больше не использует абстрактный оранжевый значок.
    if kind == "hunter" and actor.r > sim:body_radius() * 1.08 then
        local pulse = 0.5 + 0.5 * sin(time * 2.4)
        wave(scene, "corona", actor.pos, actor.r * 1.38, "ff8398", .13 + pulse * .09, time * .10)
        wave(scene, "ring", actor.pos, actor.r * 1.23, "ff8398", .78, 0)
        for index = 0, 3 do
            local angle = index * tau / 4 + time * .08
            local root = offset(actor.pos, angle, actor.r * 1.04)
            local tip = offset(actor.pos, angle, actor.r * 1.28)
            filament(scene, "thorn", root, tip, max(10, actor.r * .13), "ffb5c2", .58)
        end
        return
    end
    -- Крупный охотник MG-10 уже преследует игрока при отношении радиусов от 0,82.
    -- Янтарная внешняя мембрана отличает сопоставимый размер; красная метка выше
    -- остаётся только для превышающего игрока противника. Геном и контур тела неизменны.
    if kind == "hunter" and sim.stage_index >= 4 and actor.r >= sim:body_radius() * .82 then
        local pulse = .5 + .5 * sin(time * 2.4)
        wave(scene, "corona", actor.pos, actor.r * 1.24, "ffc680", .06 + pulse * .05, time * .06)
        wave(scene, "membrane", actor.pos, actor.r * 1.12, "ffc680", .38, 0)
    end
    local marker = ENEMY_MARKERS[kind]
    if not marker then return end
    local size = max(24, min(48, actor.r))
    local center = point(actor.pos.x, actor.pos.y + actor.r + size * 0.45)
    scene:draw_combat(scene.effects, marker.frame, center, size, size, rgb(marker.color, .92), 0)
end

function Effects.draw_miniboss(scene, sim, enemy, time)
    if (enemy.mini_windup or 0) <= 0 then return end
    local attack = sim:miniboss_charged_attack(enemy)
    local charge = Geometry.charge(enemy.mini_windup,.65)
    local pixel = 1 / max(.01,scene.scale or 1)
    wave(scene,"ring",enemy.pos,enemy.r*1.16,attack.color,.55+.35*charge,0)
    for ray=0,attack.count-1 do
        local angle=sim:boss_ray_angle(enemy.mini_angle,attack,ray)
        local root=offset(enemy.pos,angle,enemy.r*.85)
        local tip=offset(enemy.pos,angle,enemy.r+attack.speed*2)
        filament(scene,"beam",root,tip,max(12,6*pixel),"171522",.72)
        filament(scene,"beam",root,tip,max(5,3*pixel),attack.color,.72+.26*charge)
        speck(scene,mix(root,tip,.16+.67*charge),max(3,4*pixel),"fff1d2",.9)
    end
    scene:draw_world_label(point(enemy.pos.x,enemy.pos.y-enemy.r-26*pixel),attack.name,rgb(attack.color,1),.74)
end

function Effects.draw_boss(scene, sim, boss, time)
    local pixel=1/max(.01,scene.scale or 1)
    if Stagger.active(boss) then
        wave(scene,"ring",boss.pos,boss.r*1.22,"62f6ef",.78,time*.4)
        scene:draw_number(point(boss.pos.x,boss.pos.y-boss.r-48*pixel),
            ("Оглушение · %.1f с"):format(boss.boss_stun),rgb("80fff2",1),.78)
        return
    end
    if boss.weak_angle then
        local reachable=Stagger.in_reach(sim,boss)
        local r=boss.r*1.08
        for i=-4,4 do
            local p=offset(boss.pos,boss.weak_angle+boss.weak_half*i/4,r)
            speck(scene,p,max(6*pixel,boss.r*.07),reachable and "62f6ef" or i==0 and "fffbd1" or "ffc236",1)
        end
        scene:draw_number(point(boss.pos.x,boss.pos.y-boss.r-48*pixel),
            (reachable and "В зоне · %.0f%%" or "Оглушение · %.0f%%"):format(100*(boss.stagger or 0)),rgb(reachable and "62f6ef" or "ffdc73",1),.73)
    end
    if (boss.boss_windup or 0) > 0 then
        local attack = sim:boss_charged_attack(boss)
        local attack_title = attack.name
        if sim.stage_index >= 4 and boss.boss_phase then
            attack_title = "Фаза " .. boss.boss_phase .. " · " .. attack.name
        end
        local charge = Geometry.charge(boss.boss_windup,1.1)
        local pulse = 0.5 + 0.5 * sin(time * (8 + charge * 7))
        -- Два локальных сигнала заряда вместо четырёх перекрывающихся ореолов.
        wave(scene, "corona", boss.pos, boss.r * 1.32, attack.color, .13 + pulse * .09, time * .045)
        wave(scene, "ring", boss.pos, boss.r * (1.13 - .15 * charge), attack.color, .52 + .38 * charge, 0)
        for ray = 0, attack.count - 1 do
            local angle = sim:boss_ray_angle(boss.boss_angle, attack, ray)
            local root = offset(boss.pos, angle, boss.r * 0.85)
            local tip = offset(boss.pos, angle, attack.speed * 2)
            local travel = 0.16 + charge * 0.67
            local pulse_pos = mix(root,tip,travel)
            -- Тёмная окантовка отделяет опасную траекторию от фона, яркое ядро
            -- сохраняет цвет типа атаки. Сигнал движется наружу по лучу.
            -- Сохраняем видимую толщину при отдалении камеры. Линия
            -- остаётся предупреждением, а не непрозрачной стеной.
            local pixel = 1 / max(.01,scene.scale or 1)
            -- Два контрастных слоя: широкая тёмная кромка отделяет телеграф
            -- от текстуры биома, яркое ядро показывает тип и направление атаки.
            filament(scene,"beam",root,tip,max(23+7*charge,8*pixel),"171522",0.72+charge*0.20)
            filament(scene,"beam",root,tip,max(9+5*charge,4*pixel),attack.color,.72+.26*charge)
            speck(scene,pulse_pos,max(boss.r*.055,5*pixel),"fff1d2",.80+.20*charge)
        end
        -- Отступы в логических пикселях не схлопываются при изменении zoom.
        local unit = 1 / max(.01, scene.scale or 1)
        -- Подписи начинаются за пределами полного силуэта босса, включая
        -- шипы и ореол; между названием атаки и подсказкой остаётся 38 px.
        local visual_extent=boss.r*2.15
        local title=scene:place_world_label(point(boss.pos.x,boss.pos.y-visual_extent-24*unit),attack_title,.83)
        local hint=scene:place_world_label(point(boss.pos.x,boss.pos.y-visual_extent-62*unit),attack.hint,.72)
        if title then
            scene:draw_number(point(title.x+2*unit,title.y+2*unit),attack_title,rgb("101421",1),.83)
            scene:draw_number(title,attack_title,rgb(attack.color,1),.83)
        end
        if hint then
            scene:draw_number(point(hint.x+2*unit,hint.y+2*unit),attack.hint,rgb("101421",1),.72)
            scene:draw_number(hint,attack.hint,rgb("f8efe3",.97),.72)
        end
    end
    if (boss.boss_exposed or 0) > 0 then
        local pulse = 0.5 + 0.5 * sin(time * 12)
        wave(scene, "corona", boss.pos, boss.r * .48, "80ffe6", .44 + pulse * .18, time * .18)
        wave(scene, "skin", boss.pos, boss.r * 0.28, "80ffe6", 0.65 + pulse * 0.35, time)
        wave(scene, "membrane", boss.pos, boss.r * 0.29, "a2ffe1", 0.96, -time)
        scene:draw_world_label(point(boss.pos.x,boss.pos.y-boss.r-24),"УЯЗВИМ",rgb("a2ffe1",.98),.82)
    end
end

function Effects.draw_breakup(scene, data, elapsed, time)
    if not data or not data.pos then return end
    local t = clamp((elapsed or data.time or 0) / 1.35)
    wave(scene, "reward", data.pos, 25 + sin((time or 0) * 2.5) * 1.6, "ffdb9b", 0.96, t * 0.45)
end

local toxin_kinds = {toxin = true, acid = true, spore = true, toxic = true, pool = true}

local function damage_impact(player, radius, source, time)
    if not source or not source.pos then return nil end
    local age = time - (source.time or -10)
    if age < 0 or age > 0.48 then return nil end
    local origin = source.pos
    if not origin.x then origin = point(origin[1], origin[2]) end
    local dx, dy = origin.x - player.x, origin.y - player.y
    if dx * dx + dy * dy < 1 then return nil end
    local strength = clamp(1 - age / 0.48)
    local angle = heading(dx, dy)
    return offset(player, angle, radius * 0.78), angle, strength
end

function Effects.draw_player(scene, sim, time)
    local radius = sim:body_radius()
    if sim.build:rank("chemoreceptor_ridge")>0 then
        for i=-1,1 do
            local angle=sim.facing+i*.38
            local base=offset(sim.player,angle,radius*.68)
            local tip=offset(sim.player,angle,radius*(1.07+.06*sin(time*5+i)))
            thread(scene,base,tip,max(8,radius*.22),"c7acff",.83,time+i)
            speck(scene,tip,max(2.5,radius*.08),"e1d3ff",.95)
        end
    end
    if sim.build:rank("osmotic_vacuole")>0 then
        local count=sim:vacuole_charge_count()
        local cap=sim:vacuole_parameters()
        for i=1,cap do
            local p=offset(sim.player,sim.facing+pi+(i-(cap+1)/2)*.48,radius*.67)
            wave(scene,"membrane",p,radius*.18,"a9e86f",i<=count and .95 or .30,time*.2)
            if i<=count then speck(scene,p,radius*.12,"e3fba3",.95) end
        end
    end
    if sim.build:rank("synaptic_node")>0 then
        wave(scene,"ring",sim.player,radius*.40,"c6a6ff",.85,time*.3)
        for i,p in ipairs(sim:clone_positions()) do
            thread(scene,sim.player,p,max(8,radius*.30),"c6a6ff",.68+.18*sin(time*4+i),time+i)
        end
    end
    local spikes=sim.build:rank("spikes")
    if spikes>0 and sim.spike_heading and sim.elapsed-sim.spike_time<.36 then
        local n=Attack.volley(sim,spikes)
        for i=1,n do
            local a=sim.spike_heading+(i-(n+1)*.5)*.13
            filament(scene,"beam",offset(sim.player,a,radius*.57),offset(sim.player,a,radius*1.12),
                8+spikes,"ffe3a3",.83)
        end
    end
    local rank = sim.build:rank("acid")
    if rank > 0 then
        local reach = Attack.acid_reach(sim,rank)
        local links=0
        for _,enemy in ipairs(sim.enemies) do
            if enemy.hp>0 and not sim:_is_engulfing(enemy)
                and V.distance_squared(sim.player,enemy.pos)<sim:_attack_reach(enemy,reach)^2 then
                local a=heading(enemy.pos.x-sim.player.x,enemy.pos.y-sim.player.y)
                local root=offset(sim.player,a,radius*.7)
                local tip=offset(enemy.pos,a+pi,enemy.r*.7)
                thread(scene,root,tip,10+rank,"b5ef65",.72,time)
                speck(scene,mix(root,tip,(time*2)%1),6,"dfff91",.95)
                speck(scene,tip,7,"aff74d",.86)
                links=links+1
                if links>=(scene.dense_combat and 1 or 3) then break end
            end
        end
        if not scene.dense_combat then wave(scene, "skin", sim.player, reach, "8cd34d", 0.085, 0) end
        wave(scene, "ring", sim.player, reach, "99d966", scene.dense_combat and .045 or .12, time * 0.07)
    end
    if (sim.invuln or 0) > 0 then
        wave(scene, "ring", sim.player, radius * 1.4, "f2c3d1", 0.2 + 0.2 * sin(time * 24), time * 0.4)
    end
    local last = sim.last_damage or {}
    local impact, impact_angle, impact_strength = damage_impact(sim.player, radius, last, time)
    if impact then
        local pulse_radius = radius * (0.12 + (1 - impact_strength) * 0.16)
        local color = toxin_kinds[last.kind] and "efbf77" or "ff879b"
        wave(scene, "membrane", impact, pulse_radius, color, impact_strength * 0.44, impact_angle)
        wave(scene, "ring", impact, pulse_radius * 0.82, color, impact_strength * 0.30, impact_angle)
    end
    if last.kind == "toxin" and time - (last.time or -10) < 1.5 then
        Effects.draw_infection(scene, {pos = sim.player, r = radius, genome = sim.player_genome}, time)
    end
end

function Effects.draw_damage_sources(scene, sim, time)
    for _, marker in ipairs(sim.damage_markers or {}) do
        local color = toxin_kinds[marker.kind] and "f1b76c" or "ff8398"
        local radius = 19
        for _, enemy in ipairs(sim.enemies) do
            if V.distance_squared(enemy.pos, marker.pos) < 16 then
                radius = enemy.r * 1.3
                break
            end
        end
        wave(scene, "ring", marker.pos, radius, color, clamp(marker.life / max(0.01, marker.max)) * 0.36, time * 0.25)
    end
    local source = sim.last_damage or {}
    local age = time - (source.time or -10)
    if age < 0 or age > 3 then return end
    local origin = source.pos or sim.player
    if not origin.x then origin = point(origin[1], origin[2]) end
    local dx, dy = origin.x - sim.player.x, origin.y - sim.player.y
    local radius, scale = sim:body_radius(), max(0.01, scene.scale)
    local toxin = toxin_kinds[source.kind]
    local color = toxin and "efbf77" or "ff879b"
    local alpha = clamp((3 - age) * 1.3)
    if dx * dx + dy * dy < (radius * 1.6)^2 then
        local reach = radius * 1.35 + 8 / scale
        wave(scene, "ring", sim.player, reach, color, alpha * (scene.dense_combat and .25 or .47), time * 0.2)
        if toxin and not scene.dense_combat then
            wave(scene, "membrane", sim.player, reach + (8 + sin(time * 4) * 2) / scale, color, alpha * 0.27,
                -time * 0.25)
        end
    else
        local angle = heading(dx, dy)
        local reach = 170 / scale
        local p = offset(sim.player, angle, reach)
        local rear = offset(p, angle + pi, 11 / scale)
        for side = -1, 1, 2 do
            local q = offset(rear, angle + side * pi / 2, 7 / scale)
            filament(scene, "beam", q, p, 10 / scale, color, alpha * 0.9)
        end
    end
    -- Название источника уже отображается в HUD; не дублируем его над клеткой.
    if age < 0.4 then
        wave(scene, "ring", sim.player, radius * 1.18, "ff9aab", (1 - age / 0.4) * 0.22, time * 0.2)
    end
end

Effects.damage_impact = damage_impact

return Effects
