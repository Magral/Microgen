-- Общая визуальная форма: восемь пар Фурье из вытянутых несимметричных лопастей.
-- У каждой лопасти различаются ширина склонов, длина и угол; между ними глубокие мягкие впадины.
-- Не используется в физике. Коэффициенты не расходуют RNG забега.
local M={}
local profiles={
    {0.76878,0.03678,-0.00737,0.02951,0.03289,0.04132,0.13306,0.00618,0.02264,0.20333,0.07037,-0.0122,-0.01719,-0.0187,0.01232,-0.01213,0.02859},
    {0.74713,-0.00511,0.04521,0.14158,-0.0759,-0.02789,0.03428,0.06052,0.03393,0.12765,0.14071,-0.00705,0.01911,0.05787,0.01248,0.00086,-0.00658},
    {0.79217,0.03694,0.03147,0.04251,0.0539,-0.01717,-0.05065,-0.07987,0.0856,0.07404,0.17874,-0.07518,0.01771,-0.00085,0.02094,0.00655,-0.0234},
    {0.76221,0.01341,-0.00479,0.00019,-0.0298,0.07281,0.09047,-0.02004,0.00482,0.06052,-0.04366,0.07561,0.186,0.05438,0.0015,0.00388,0.00044},
    {0.77314,-0.01055,-0.02167,-0.0511,0.01595,0.05793,0.0971,0.0279,0.00125,-0.10794,0.20175,0.00791,-0.0007,0.00856,-0.00712,-0.02795,-0.00623},
    {0.80278,0.00779,0.00419,-0.02001,0.05213,0.08279,-0.01423,-0.00051,0.03168,-0.02651,0.02745,0.19981,0.07458,-0.01005,0.02575,-0.01287,0.00889},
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
