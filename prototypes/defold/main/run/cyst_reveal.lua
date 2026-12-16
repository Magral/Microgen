local Animation=require "visual_core.animation"
local M={}
local smooth=Animation.smoothstep
local names={"Редкая циста","Эпическая циста","Легендарная циста"}
local tones={{0,7,12},{0,4,7,14,16},{0,7,12,16,19,14,24}}
local function tint(c,a) return vmath.vector4(c.x,c.y,c.z,a) end

function M.begin(ui,tier,encounter)
    local s={time=0,tier=tier,notes=0,rays={},particles={},encounter=encounter}
    s.palette=({vmath.vector4(.38,.82,1,1),vmath.vector4(.84,.55,1,1),ui.colors.gold})[tier]
    s.core=ui:image("cells","surge",1230,555,570,570)
    gui.set_color(s.core,vmath.vector4(.52,.9,.82,.50))
    s.wave=ui:image("cells","surge",1230,555,450,450)
    gui.set_enabled(s.wave,false)
    s.halo=ui:image("cells","shield",1230,555,280,280)
    gui.set_enabled(s.halo,false)
    for i=1,24 do
        s.rays[i]=ui:box(1230,555,1,1,vmath.vector4())
        s.particles[i]=ui:image("cells","speck",1230,555,26,26)
        gui.set_enabled(s.particles[i],false)
    end
    s.closed=ui:image("collectibles","cyst_1",1230,555,410,410)
    s.left=ui:image("collectibles","cyst_1_left",1128,555,205,410)
    s.right=ui:image("collectibles","cyst_1_right",1332,555,205,410)
    gui.set_enabled(s.left,false)
    gui.set_enabled(s.right,false)
    -- Ограниченный набор фрагментов мембраны, без RNG забега.
    s.shells={}
    for i=1,12 do
        local node=ui:image("collectibles",i%2==0 and "cyst_1_left" or "cyst_1_right",1230,555,55+i%3*12,85+i%4*12)
        gui.set_enabled(node,false)
        s.shells[i]=node
    end
    s.flash=ui:image("cells","surge",1230,555,490,490)
    gui.set_enabled(s.flash,false)
    s.star=ui:image("collectibles","core",1230,555,156,156)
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
    local open=smooth(.74,1.32,t)
    local decay=1-smooth(1.02,1.66,t)
    gui.set_enabled(s.left,t>=.74 and decay>0)
    gui.set_enabled(s.right,t>=.74 and decay>0)
    local pressure=smooth(.14,.72,t)
    local sway=math.sin(t*23)*5*(1-open)
    move(s.closed,sway,0,0)
    local pulse=math.sin(t*18)*.035*pressure
    gui.set_scale(s.closed,vmath.vector3(1+pressure*.11+pulse,1+pressure*.07-pulse,1))
    local half=102.5*math.min(1,ui.vertical_scale/ui.horizontal_scale)
    move(s.left,-half-146*open+sway,58*open,64*open)
    move(s.right,half+162*open+sway,-39*open,-75*open)
    gui.set_scale(s.left,vmath.vector3(1-.48*open,1-.34*open,1))
    gui.set_scale(s.right,vmath.vector3(1-.48*open,1-.34*open,1))
    gui.set_color(s.left,vmath.vector4(.78,1,.95,decay))
    gui.set_color(s.right,vmath.vector4(.78,1,.95,decay))
    for i,node in ipairs(s.shells) do
        local start=.74+(i%4)*.025
        local travel=smooth(start,start+.78,t)
        local alpha=smooth(start,start+.06,t)*(1-smooth(1.40,2.02,t))
        gui.set_enabled(node,alpha>0)
        if alpha>0 then
            local angle=i*2*math.pi/12+.13*math.sin(i*7)
            local distance=145+(130+i%4*33)*travel
            move(node,math.cos(angle)*distance,math.sin(angle)*distance*.82,math.deg(angle)+travel*(i%2==0 and 105 or -125))
            local scale=1-.58*travel
            gui.set_scale(node,vmath.vector3(scale,scale,1))
            gui.set_color(node,vmath.vector4(.70+i%3*.09,.95,1,alpha*.88))
        end
    end
    local flash=smooth(.74,.82,t)*(1-smooth(.86,1.17,t))
    gui.set_enabled(s.flash,flash>0)
    gui.set_scale(s.flash,vmath.vector3(.6+open,.6+open,1))
    gui.set_color(s.flash,vmath.vector4(.82,1,.96,flash*.82))
    local scale=.9+.15*Animation.pulse(t,.6,0)+open*.25
    gui.set_scale(s.core,vmath.vector3(scale,scale,1))
    if t<.95 then return end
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
    local burst=smooth(0,.42,age)
    local crown=tier==3 and smooth(.68,1.04,age) or 0
    local n=({8,14,24})[tier]
    gui.set_color(s.core,tint(c,.54+.32*burst))
    gui.set_color(s.star,tint(c,burst))
    gui.set_enabled(s.wave,true)
    gui.set_enabled(s.halo,true)
    local wave=smooth(0,1.15,age)
    gui.set_scale(s.wave,vmath.vector3(.5+wave*(.7+.3*tier),.5+wave*(.7+.3*tier),1))
    gui.set_color(s.wave,tint(c,(1-wave)*(.32+.17*tier)))
    local halo=.65+.22*tier+.25*crown
    gui.set_scale(s.halo,vmath.vector3(halo,halo,1))
    gui.set_color(s.halo,tint(c,burst*(.24+.12*tier)))
    local size=.6+.24*tier+.42*crown
    gui.set_scale(s.star,vmath.vector3(size,size,1))
    for i=1,n do
        local angle=i*2*math.pi/n+age*.24
        local x,y=math.cos(angle),math.sin(angle)
        local length=(100+48*tier+50*(i%2)+60*crown)*burst
        local sx,sy=ui.horizontal_scale,ui.vertical_scale*.69
        local r=36+length*.5
        local ray=s.rays[i]
        move(ray,x*r,y*r*.69,math.deg(math.atan2(y*sy,x*sx)))
        gui.set_size(ray,vmath.vector3(length*math.sqrt((x*sx)^2+(y*sy)^2),3+tier+i%4,0))
        gui.set_color(ray,tint(c,(.40+.13*(i%3))*burst))
        local p=s.particles[i]
        gui.set_enabled(p,true)
        local distance=44+length+42*smooth(.05,.95,age)+12*math.sin(3*t+i)
        move(p,x*distance,y*distance*.69,math.deg(angle))
        local flicker=.65+.35*math.sin(age*10+i)^2
        local drop=.85+(i%4)*.22
        gui.set_scale(p,vmath.vector3(drop*(1+.35*burst),drop,1))
        gui.set_color(p,tint(c,.95*burst*flicker*(1-.5*smooth(.9,1.65,age))))
    end
    if t>=2.2+.22*tier then app:reward(true) end
end
return M
