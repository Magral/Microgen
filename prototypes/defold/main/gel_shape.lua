-- Общая визуальная форма: восемь пар Фурье аппроксимируют объединение
-- центральной ткани и наклонённых эллиптических псевдоподий.
-- Скруглённые эллиптические концы и мягкое объединение вместо острых гауссовых пиков.
-- Длинные ведущие отростки чередуются с короткими боковыми долями.
-- У каждой лопасти различаются ширина склонов, длина и угол; между ними глубокие мягкие впадины.
-- Не используется в физике. Коэффициенты не расходуют RNG забега.
local M={}
local profiles={
    {0.77526,0.0119,0.0044,0.06207,-0.0661,-0.00918,0.07602,0.0325,0.04839,0.2,0.11074,-0.00959,0.0021,0.00659,-0.00955,-0.00703,0.00932},
    {0.75519,0.0114,0.00064,0.09792,-0.05287,0.02513,0.03862,0.00813,-0.03492,0.1,0.18692,0.02393,0.02046,0.02583,0.00854,-0.0136,0.02033},
    {0.74942,0.01108,-0.02546,0.04479,0.04781,0.00175,-0.01695,-0.07145,0.16565,0.05655,0.10568,-0.08704,-0.00292,0.01168,-0.01192,-0.02598,-0.02382},
    {0.76442,0.01791,-0.01228,-0.01037,-0.02839,0.11657,0.06356,0.03408,0.01251,0.0485,-0.0702,0.03487,0.15251,0.02701,0.0478,0.01031,-0.0082},
    {0.76052,0.0361,-0.0115,0.06335,-0.0291,-0.0468,0.07087,0.00753,0.03761,-0.03474,0.2222,0.01073,-0.00279,-0.01317,0.01371,0.00184,-0.03031},
    {0.7636,0.01512,-0.00325,-0.02173,0.01884,0.12324,0.04281,0.00988,0.04335,-0.01696,-0.01657,0.09927,0.13808,0.01906,0.02854,-0.02843,-0.01142},
}
local cache=setmetatable({},{__mode="k"})
local fallback={}
local function make(family,phase,asymmetry)
    local p=profiles[family+1] or profiles[1]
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
        front=front+a+c
        shape[i]=vmath.vector4(a,b,c,d)
    end
    shape[5]=vmath.vector4(p[1],front,0,0)
    return shape
end
function M.for_genome(genome,frame)
    if genome then
        local s=cache[genome]
        if not s then
            local phase=.20*math.sin(genome.phase or 0)
            s=make(genome.family or 0,phase,genome.asymmetry or 0)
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
