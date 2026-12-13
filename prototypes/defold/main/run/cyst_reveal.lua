local Animation=require "visual_core.animation"
local M={}
local smooth=Animation.smoothstep
local names={"Редкая циста","Эпическая циста","Легендарная циста"}
local tones={{0,7,12},{0,4,7,14,16},{0,7,12,16,19,14,24}}
local function tint(c,a) return vmath.vector4(c.x,c.y,c.z,a) end

function M.begin(ui,tier,encounter)
    local s={time=0,tier=tier,notes=0,rays={},particles={},encounter=encounter}
    s.palette=({vmath.vector4(.38,.82,1,1),vmath.vector4(.84,.55,1,1),ui.colors.gold})[tier]
    s.core=ui:image("cells","surge",1230,555,400,400)
    gui.set_color(s.core,vmath.vector4(.52,.9,.82,.42))
    for i=1,24 do
        s.rays[i]=ui:box(1230,555,1,1,vmath.vector4())
        s.particles[i]=ui:image("cells","speck",1230,555,26,26)
        gui.set_enabled(s.particles[i],false)
    end
    s.closed=ui:image("collectibles","cyst_1",1230,555,320,320)
    s.left=ui:image("collectibles","cyst_1_left",1150,555,160,320)
    s.right=ui:image("collectibles","cyst_1_right",1310,555,160,320)
    gui.set_enabled(s.left,false)
    gui.set_enabled(s.right,false)
    s.star=ui:image("collectibles","core",1230,555,108,108)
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
    gui.set_enabled(s.left,t>=.74)
    gui.set_enabled(s.right,t>=.74)
    local open=smooth(.74,1.32,t)
    local sway=math.sin(t*23)*5*(1-open)
    move(s.closed,sway,0,0)
    local half=80*math.min(1,ui.vertical_scale/ui.horizontal_scale)
    move(s.left,-half-238*open+sway,30*open,34*open)
    move(s.right,half+238*open+sway,-24*open,-37*open)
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
    gui.set_color(s.core,tint(c,.36+.22*burst))
    gui.set_color(s.star,tint(c,burst))
    local size=.5+.3*tier+.52*crown
    gui.set_scale(s.star,vmath.vector3(size,size,1))
    for i=1,n do
        local angle=i*2*math.pi/n+age*.24
        local x,y=math.cos(angle),math.sin(angle)
        local length=(80+32*tier+36*(i%2)+40*crown)*burst
        local sx,sy=ui.horizontal_scale,ui.vertical_scale*.69
        local r=36+length*.5
        local ray=s.rays[i]
        move(ray,x*r,y*r*.69,math.deg(math.atan2(y*sy,x*sx)))
        gui.set_size(ray,vmath.vector3(length*math.sqrt((x*sx)^2+(y*sy)^2),2+i%4,0))
        gui.set_color(ray,tint(c,(.22+.1*(i%3))*burst))
        local p=s.particles[i]
        gui.set_enabled(p,true)
        local distance=44+length+12*math.sin(3*t+i)
        move(p,x*distance,y*distance*.69,0)
        gui.set_color(p,tint(c,.95*burst))
    end
    if t>=2.2+.22*tier then app:reward(true) end
end
return M
