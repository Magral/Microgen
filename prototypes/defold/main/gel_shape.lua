-- Общая визуальная форма: восемь пар Фурье из вытянутых несимметричных лопастей.
-- Длинные ведущие отростки чередуются с короткими боковыми долями.
-- У каждой лопасти различаются ширина склонов, длина и угол; между ними глубокие мягкие впадины.
-- Не используется в физике. Коэффициенты не расходуют RNG забега.
local M={}
local profiles={
    {0.73752,0.06968,0.03032,0.0406,-0.04644,0.05201,0.13041,0.01036,0.11784,0.14257,-0.04191,0.01471,0.03203,-0.00611,0.00552,0.01738,0.02927},
    {0.68243,0.01433,0.03436,0.1545,-0.02377,0.01097,0.09561,0.03578,-0.02111,0.03703,0.18389,0.01902,0.02273,0.0328,0.0429,0.00651,0.00035},
    {0.76668,0.02592,0.04422,0.04758,0.0854,-0.04863,-0.01729,-0.10089,0.1469,0.04894,0.07253,-0.06949,0.00418,0.00288,-0.00437,-0.01372,-0.02039},
    {0.77095,0.07501,0.00408,-0.05229,-0.04677,0.12759,0.05657,0.04614,0.07545,0.01858,-0.07885,0.06049,0.12137,0.03207,0.06005,0.00991,-0.02421},
    {0.78837,0.04034,0.04508,0.00335,-0.00863,-0.04638,0.13357,-0.02706,0.04161,-0.00642,0.19377,-0.00518,-0.0079,0.02296,-0.00969,-0.01223,-0.02051},
    {0.76391,0.00419,0.02558,-0.02396,0.04223,0.1459,0.06665,-0.02723,0.02707,-0.00531,0.02126,0.1263,0.11184,0.00424,-0.00323,-0.01947,-0.00033},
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
