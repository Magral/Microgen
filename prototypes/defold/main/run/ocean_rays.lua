-- Локальный фоновой свет Visual-Core. Один GUI-узел, без новых частиц
-- и проходов. Не является боевым сигналом или физическим освещением.
local Effects=require "visual_core.effects"
local BiomeVisual=require "main.run.biome_visual"
local M={}
function M.parameters(world,x,y,w,h,time,dense)
    if dense then return 0,0,0,0,0 end
    local zone=world:biome(x,y)
    local profile=BiomeVisual.profile(world.conditions[zone])
    local seed=world.seed_value%997
    -- Верхняя свободная область между HUD и миникартой. Не накладываем
    -- источник лучей на панели и не увеличиваем яркость.
    local side=seed%2==0 and .46 or .54
    local cx=w*(side+.018*math.sin(time*.12+seed))
    local cy=h*.77
    return cx,cy,w*.30,h*.42,math.min(.30,.24*profile.scatter)
end
function M.new()
    local node=gui.new_box_node(vmath.vector3(),vmath.vector3())
    gui.set_layer(node,"water_rays")
    Effects.apply(node,"atmosphere",0,0,5,0)
    gui.set_enabled(node,false)
    local profile_disabled=sys.get_config_string("microgen.visual_capture","0")=="1"
        and sys.get_config_string("microgen.mg22_profile","0")=="1"
        and sys.get_config_string("microgen.mg22_light","1")=="0"
    return {node=node,enabled=false,profile_disabled=profile_disabled}
end
function M.hide(state)
    if state.enabled then gui.set_enabled(state.node,false) end
    state.enabled=false
    state.world=nil
end
function M.update(state,world,x,y,w,h,time,tick,dense)
    -- Скрываем немедленно; не даём фоновому слою конкурировать с MG-21.
    if dense or state.profile_disabled then M.hide(state);return end
    local zone=world:biome(x,y)
    if state.enabled and state.world==world and state.zone==zone and tick%6~=0 then return end
    local cx,cy,width,height,strength=M.parameters(world,x,y,w,h,time,false)
    gui.set_position(state.node,vmath.vector3(cx,cy,0))
    gui.set_size(state.node,vmath.vector3(width,height,0))
    Effects.update(state.node,time,strength,5,world.seed_value)
    if not state.enabled then gui.set_enabled(state.node,true) end
    state.enabled,state.world,state.zone=true,world,zone
end
function M.test()
    local world={seed_value=147,conditions={0,1},biome=function(_,x) return x<0 and 1 or 2 end}
    local x,y,w,h,a=M.parameters(world,-1,0,2460,1080,3,false)
    local _,_,_,_,b=M.parameters(world,1,0,2460,1080,3,false)
    assert(a>b and a<=.30 and b>0,"Rays must vary by biome and stay subtle")
    assert(w*h<=2460*1080*.126001 and x-w/2>=2460*.29 and x+w/2<=2460*.71
        and y-h/2>=1080*.55 and y+h/2<=1080,
        "Rays must stay within a local background rectangle")
    local _,_,_,_,off=M.parameters(world,0,0,2460,1080,3,true)
    assert(off==0,"Dense combat must disable decorative light")
end
return M
