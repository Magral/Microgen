local Animation=require "visual_core.animation"
local M={}
local smooth=Animation.smoothstep
local names={"Редкая циста","Эпическая циста","Легендарная циста"}
local tones={{0,7,12},{0,4,7,14,16},{0,7,12,16,19,14,24}}
local function tint(c,a) return vmath.vector4(c.x,c.y,c.z,a) end

function M.begin(ui,tier,encounter)
    local s={time=0,tier=tier,notes=0,rays={},particles={},encounter=encounter}
    s.palette=({vmath.vector4(.38,.82,1,1),vmath.vector4(.84,.55,1,1),ui.colors.gold})[tier]
    -- Нейтральная оболочка и свет не выдают редкость до разрыва.
    s.core=ui:image("collectibles","cyst_bloom",1230,555,660,470)
    gui.set_color(s.core,vmath.vector4(.36,.9,.83,.36))
    s.wave=ui:image("collectibles","cyst_bloom",1230,555,680,440)
    gui.set_enabled(s.wave,false)
    s.halo=ui:image("cells","surge",1230,555,360,360)
    gui.set_enabled(s.halo,false)
    for i=1,24 do
        s.rays[i]=ui:image("collectibles","cyst_plume",1230,555,96,32)
        gui.set_enabled(s.rays[i],false)
        s.particles[i]=ui:image("collectibles","cyst_drop",1230,555,30+i%4*6,30+i%4*6)
        gui.set_enabled(s.particles[i],false)
    end
    s.closed=ui:image("collectibles","cyst_membrane",1230,555,450,450)
    gui.set_color(s.closed,vmath.vector4(.64,1,.96,1))
    s.left=ui:image("collectibles","cyst_membrane_left",1118,555,225,450)
    s.right=ui:image("collectibles","cyst_membrane_right",1342,555,225,450)
    gui.set_enabled(s.left,false)
    gui.set_enabled(s.right,false)
    -- Ограниченный набор фрагментов мембраны, без RNG забега.
    s.shells={}
    for i=1,12 do
        local node=ui:image("collectibles",i%2==0 and "cyst_shard_a" or "cyst_shard_b",1230,555,86+i%4*13,48+i%3*9)
        gui.set_enabled(node,false)
        s.shells[i]=node
    end
    s.flash=ui:image("collectibles","cyst_bloom",1230,555,600,480)
    gui.set_enabled(s.flash,false)
    s.star=ui:image("collectibles","cyst_pearl",1230,555,225,225)
    gui.set_enabled(s.star,false)
    s.title=ui:text(1230,815,"Мембрана дрожит…",1.15,ui.colors.mint,nil,true)
    s.subtitle=ui:text(1230,300,"",.9,ui.colors.text,nil,true)
    return s
end

function M.update(app,dt)
    local s,ui=app.reveal,app.modal
    s.time=s.time+dt
    local t=s.time
    local function move(node,x,y,angle)
        gui.set_position(node,vmath.vector3(ui:layout_x(1230+x),ui:layout_y(555+y),0))
        gui.set_rotation(node,vmath.vector3(0,0,angle))
    end
    gui.set_enabled(s.closed,t<.74)
    local open=smooth(.74,1.24,t)
    local decay=1-smooth(.94,1.46,t)
    gui.set_enabled(s.left,t>=.74 and decay>0)
    gui.set_enabled(s.right,t>=.74 and decay>0)
    local pressure=smooth(.14,.72,t)
    local sway=math.sin(t*23)*5*(1-open)
    move(s.closed,sway,0,0)
    local pulse=math.sin(t*18)*.035*pressure
    gui.set_scale(s.closed,vmath.vector3(1+pressure*.11+pulse,1+pressure*.07-pulse,1))
    local half=112.5*math.min(1,ui.vertical_scale/ui.horizontal_scale)
    move(s.left,-half-122*open+sway,48*open,43*open)
    move(s.right,half+149*open+sway,-35*open,-61*open)
    gui.set_scale(s.left,vmath.vector3(1-.50*open,1-.40*open,1))
    gui.set_scale(s.right,vmath.vector3(1-.50*open,1-.40*open,1))
    gui.set_color(s.left,vmath.vector4(.64,1,.96,decay))
    gui.set_color(s.right,vmath.vector4(.64,1,.96,decay))
    for i,node in ipairs(s.shells) do
        local start=.74+(i%4)*.025
        local travel=smooth(start,start+.78,t)
        local drift=smooth(start,start+1.25,t)
        local alpha=smooth(start,start+.06,t)*(1-smooth(1.26,2.02,t))
        gui.set_enabled(node,alpha>0)
        if alpha>0 then
            local angle=i*2*math.pi/12+.24*math.sin(i*7)+drift*.36*math.cos(i*2.7)
            local distance=116+(155+i%4*43)*travel
            move(node,math.cos(angle)*distance,math.sin(angle)*distance*.62,math.deg(angle)+travel*(i%2==0 and 75 or -98))
            gui.set_scale(node,vmath.vector3(1-.48*travel,1-.76*drift,1))
            gui.set_color(node,vmath.vector4(.64+i%3*.10,1,.96,alpha*.94))
        end
    end
    local flash=smooth(.74,.84,t)*(1-smooth(.89,1.23,t))
    gui.set_enabled(s.flash,flash>0)
    gui.set_scale(s.flash,vmath.vector3(.62+open,.62+open,1))
    gui.set_color(s.flash,vmath.vector4(.82,1,.96,flash*.85))
    local scale=.9+.15*Animation.pulse(t,.6,0)+open*.25
    gui.set_scale(s.core,vmath.vector3(scale,scale,1))
    if t<.95 then
        if t>=.74 then gui.set_text(s.title,"Мембрана разрывается…") end
        -- До раскрытия одинаковые капли цитоплазмы для всех трёх редкостей.
        for i=1,12 do
            local node=s.particles[i]
            gui.set_enabled(node,flash>0)
            local angle=i*2*math.pi/12+.31*math.sin(i*8)
            local distance=55+(90+i%5*21)*open
            move(node,math.cos(angle)*distance,math.sin(angle)*distance*.72,math.deg(angle))
            gui.set_scale(node,vmath.vector3(.64+open,.64,1))
            gui.set_color(node,vmath.vector4(.65,1,.94,flash*.9))
        end
        return
    end
    local tier,c=s.tier,s.palette
    if not s.opened then
        s.opened=true
        gui.set_text(s.title,names[tier])
        gui.set_color(s.title,c)
        gui.set_text(s.subtitle,s.encounter and s.encounter.name or "Награда готова")
        gui.set_enabled(s.star,true)
    end
    local age=t-.95
    local notes=tones[tier]
    local index=math.min(#notes,1+math.floor(age/.16))
    if index>s.notes then
        s.notes=index
        if app.audio_enabled and app.focused then app.audio:cyst_note(notes[index]) end
    end
    local burst=smooth(0,.34,age)
    local crown=tier==3 and smooth(.53,.98,age) or 0
    local n=({8,15,24})[tier]
    local light=vmath.vector4(.32+.68*c.x,.32+.68*c.y,.32+.68*c.z,1)
    gui.set_color(s.core,tint(c,.50+.31*burst))
    gui.set_color(s.star,tint(light,.6+.4*burst))
    gui.set_enabled(s.wave,true)
    gui.set_enabled(s.halo,true)
    local wave=smooth(0,1.24,age)
    gui.set_scale(s.wave,vmath.vector3(.52+wave*(.55+.24*tier),.52+wave*(.43+.12*tier),1))
    gui.set_color(s.wave,tint(c,(1-wave)*(.36+.16*tier)))
    local halo=.72+.12*tier+.16*crown
    gui.set_scale(s.halo,vmath.vector3(halo,halo,1))
    gui.set_color(s.halo,tint(c,burst*(.15+.09*tier)))
    local size=.72+.17*tier+.26*crown
    gui.set_scale(s.star,vmath.vector3(size,size,1))
    -- Легендарная циста даёт второй мягкий выброс, а не только больше лучей.
    local second=tier==3 and smooth(.46,.79,age)*(1-smooth(.98,1.65,age)) or 0
    if second>0 then
        gui.set_enabled(s.flash,true)
        gui.set_scale(s.flash,vmath.vector3(.94+.7*crown,.72+.5*crown,1))
        gui.set_color(s.flash,tint(light,second*.61))
    end
    local sx,sy=ui.horizontal_scale,ui.vertical_scale*.61
    local uniform=math.min(ui.horizontal_scale,ui.vertical_scale)
    for i=1,24 do
        local ray,p=s.rays[i],s.particles[i]
        gui.set_enabled(ray,i<=n)
        gui.set_enabled(p,i<=n)
        if i<=n then
            local delay=(i%5)*.035
            local travel=smooth(delay,.66+delay,age)
            local drift=smooth(delay,1.65+delay,age)
            local angle=i*2*math.pi/n+.27*math.sin(i*5.7)+drift*.42*math.sin(i*2.9)
            local x,y=math.cos(angle),math.sin(angle)
            local length=(80+29*tier+29*(i%3)+35*crown)*(.35+.65*travel)
            local r=86+length*.5+30*drift
            move(ray,x*r,y*r*.61,math.deg(math.atan2(y*sy,x*sx)))
            gui.set_size(ray,vmath.vector3(length*math.sqrt((x*sx)^2+(y*sy)^2),uniform*(34+7*tier+6*(i%3)),0))
            local fade=1-.55*smooth(.58,1.75,age)
            gui.set_color(ray,tint(i%4==0 and light or c,(.58+.1*(i%3))*travel*fade))
            local distance=82+(115+40*tier+26*(i%4))*travel+53*drift
            local curl=.13*math.sin(i*1.9+age*2.2)
            move(p,math.cos(angle+curl)*distance,math.sin(angle+curl)*distance*.55,math.deg(angle+curl))
            local flicker=.72+.28*math.sin(age*9+i)^2
            local drop=(.64+(i%4)*.20)*(1-.32*drift)
            gui.set_scale(p,vmath.vector3(drop*(1+.65*travel),drop,1))
            gui.set_color(p,tint(i%3==0 and light or c,.96*travel*flicker*fade))
        end
    end
    if t>=2.2+.22*tier+(tier==3 and .28 or 0) then app:reward(true) end
end
return M
