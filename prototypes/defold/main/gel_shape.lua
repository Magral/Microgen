-- Общая визуальная форма: восемь пар Фурье аппроксимируют объединение
-- центральной ткани и наклонённых эллиптических псевдоподий.
-- Скруглённые эллиптические концы и мягкое объединение вместо острых гауссовых пиков.
-- Длинные ведущие отростки чередуются с короткими боковыми долями.
-- У каждой лопасти различаются ширина склонов, длина и угол; между ними глубокие мягкие впадины.
-- Не используется в физике. Коэффициенты не расходуют RNG забега.
local M={}
-- Доминирующая гармоника задаёт различимые морфотипы: три широкие доли,
-- вытянутая клетка, односторонний серп, четыре ветви, пять долей и радиальная.
-- Мелкие асимметрии наследуются от прежнего генома.
local profiles={
    {.8,.025,.01,.04,-.015,.235,0,0,.015,0,0,0,0,0,0,0,0},
    {.8,.035,0,.27,0,0,.025,-.03,0,0,0,0,0,0,0,0,0},
    {.815,.24,0,-.055,0,.045,.02,0,0,0,0,0,0,0,0,0,0},
    {.8,.04,.015,.025,0,0,.025,.245,0,0,0,0,0,0,0,0,0},
    {.8,.025,.015,0,.015,0,0,0,0,.245,0,.025,0,0,0,0,0},
    {.8,.02,0,0,.015,0,0,0,0,.025,0,0,0,.235,0,0,0},
}
local cache=setmetatable({},{__mode="k"})
local fallback={}
local visual_cache=setmetatable({},{__mode="k"})
local form_family={predator=2,toxic=1,colony=4}
-- У игрока полное округлое тело. Основные доли различают формы,
-- а мелкое движение поверхности по-прежнему задаёт тканевый шейдер.
local player_profiles={
    [1]={.875,.012,0,.068,0,.008,.016,-.009,0,0,0,0,0,0,0,0,0},
    [2]={.88,.038,0,-.017,0,.026,.008,0,0,0,0,0,0,0,0,0,0},
    [4]={.88,.008,.006,.008,0,0,.009,0,0,.031,0,0,0,0,0,0,0},
}
local neutral={.88,.012,0,.021,0,.026,.008,0,0,0,0,0,0,0,0,0,0}
function M.visual_genome(genome,form)
    if not genome then return end
    local family=form_family[form] or genome.family
    if genome.player_contour and genome.family==family then return genome end
    local visual=visual_cache[genome]
    if not visual or visual.family~=family then
        visual={}
        for key,value in pairs(genome) do visual[key]=value end
        visual.family=family
        visual.player_contour=true
        visual_cache[genome]=visual
    end
    return visual
end
local function make(family,phase,asymmetry,variation,nuclei,tissue,player)
    local p=player and (player_profiles[family] or neutral) or profiles[family+1] or profiles[1]
    if player then
        asymmetry=asymmetry*.4
        variation=variation*.4
    end
    local shape={}
    local front=p[1]
    for i=1,4 do
        local h=i*2-1
        local a,b,c,d=p[2*h],p[2*h+1],p[2*h+2],p[2*h+3]
        local ca,sa=math.cos(h*phase),math.sin(h*phase)
        local cb,sb=math.cos((h+1)*phase),math.sin((h+1)*phase)
        a,b=a*ca-b*sa,a*sa+b*ca
        c,d=c*cb-d*sb,c*sb+d*cb
        if i==1 then a=a+asymmetry*.22;b=b-asymmetry*.12 end
        -- Вариация ширины долей в пределах одного семейства.
        if variation and i==2 then a=a+.019*variation;d=d+.014*variation end
        -- Разная длина соседних отростков: сохраняем доминирующий
        -- морфотип, но уменьшаем геометрическую симметрию.
        if variation and i==1 and family>=3 then
            c=c+.016*math.sin(phase*6+family)
            d=d+.018*variation
        end
        front=front+a+c
        shape[i]=vmath.vector4(a,b,c,d)
    end
    -- Два свободных канала той же константы: число ядер и тип ткани.
    shape[5]=vmath.vector4(p[1],front,nuclei or 1,tissue or 0)
    return shape
end
function M.for_genome(genome,frame)
    if genome then
        local s=cache[genome]
        if not s then
            local phase=.20*math.sin(genome.phase or 0)
            local variation=math.max(-1,math.min(1,((genome.lobes or 5)-5)*.5))
            s=make(genome.family or 0,phase,genome.asymmetry or 0,variation,
                math.max(1,math.min(3,genome.nuclei or 1)),math.max(0,math.min(2,genome.tissue or 0)),genome.player_contour)
            cache[genome]=s
        end
        return s
    end
    local key=frame or "body_0"
    if not fallback[key] then
        local family=tonumber(key:match("body_(%d+)"))
        local actor=tonumber(key:match("actor_(%d+)")) or 0
        fallback[key]=make(family or actor%6,.16*math.sin(actor*2.39),0)
    end
    return fallback[key]
end
function M.radius(shape,angle)
    local radius=shape[5].x
    for i=1,4 do
        local v,h=shape[i],i*2-1
        radius=radius+v.x*math.cos(angle*h)+v.y*math.sin(angle*h)
            +v.z*math.cos(angle*(h+1))+v.w*math.sin(angle*(h+1))
    end
    return radius
end
return M
