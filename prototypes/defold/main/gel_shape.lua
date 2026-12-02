-- Общая визуальная форма: восемь пар Фурье из неравномерных мягких выступов.
-- Не используется в физике. Коэффициенты не расходуют RNG забега.
local M={}
local profiles={
    {0.8326,0.00901,0.01786,0.04915,-0.03534,-0.00694,0.05292,-0.01071,0.00762,0.10774,0.08821,0.00621,-0.00635,0.00916,0.00355,-0.00194,0.00858},
    {0.82023,0.0214,0.02938,0.12238,-0.06958,-0.04189,0.03393,0.03896,0.01371,0.11374,0.02747,0.00611,0.00383,0.02952,-0.0002,-0.00827,-0.00092},
    {0.81911,0.00797,0.03635,0.04825,-0.0052,-0.02185,-0.0405,0.00534,0.09749,0.05266,0.06384,-0.02449,0.02703,0.00981,-0.0059,-0.00603,-0.00313},
    {0.83794,0.04642,-0.02138,-0.00929,-0.03295,0.0614,0.0143,-0.0471,-0.01621,0.02157,-0.03002,0.02736,0.10922,0.02797,0.02989,-0.00395,0.00873},
    {0.83627,-0.02709,-0.03601,-0.06416,0.01751,0.00898,0.00539,0.00511,0.01258,-0.0209,0.12133,0.00535,-0.00828,0.00071,-0.00895,-0.00056,-0.00108},
    {0.82502,-0.01625,-0.019,-0.04353,0.02488,0.03033,0.01309,-0.00642,0.01452,-0.02641,0.01353,0.09972,0.00104,0.01032,0.00933,-0.00148,0.00334},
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
