-- Зафиксированная владельцем выживаемость: контрольные забеги MG-11.
-- be67a38, CI 46685637104. Точные исходы и округлённые значения журнала.
-- Сравнение только контрольного пилота на прежних картах, не критерий навыка игрока.
-- Любое осознанное изменение контрольной матрицы требует согласования.
local M={}
local expected={
    predator={
        [147]={seconds=74.6,hp=0.0,stage=1,level=2,outcome="death"},
        [171]={seconds=96.8,hp=0.0,stage=1,level=1,outcome="death"},
        [247]={seconds=600.0,hp=100.0,stage=1,level=2,outcome="alive"},
        [271]={seconds=112.3,hp=0.0,stage=1,level=3,outcome="death"},
        [347]={seconds=89.3,hp=0.0,stage=1,level=1,outcome="death"},
        [371]={seconds=600.0,hp=100.0,stage=1,level=4,outcome="alive"},
    },
    toxic={
        [147]={seconds=85.5,hp=0.0,stage=1,level=3,outcome="death"},
        [171]={seconds=140.2,hp=0.0,stage=1,level=4,outcome="death"},
        [247]={seconds=173.7,hp=0.0,stage=1,level=4,outcome="death"},
        [271]={seconds=122.0,hp=0.0,stage=1,level=3,outcome="death"},
        [347]={seconds=212.2,hp=0.0,stage=1,level=5,outcome="death"},
        [371]={seconds=314.0,hp=0.0,stage=1,level=4,outcome="death"},
    },
    colony={
        [147]={seconds=66.9,hp=0.0,stage=1,level=2,outcome="death"},
        [171]={seconds=132.9,hp=0.0,stage=1,level=4,outcome="death"},
        [247]={seconds=46.5,hp=0.0,stage=1,level=2,outcome="death"},
        [271]={seconds=56.2,hp=0.0,stage=1,level=1,outcome="death"},
        [347]={seconds=103.3,hp=0.0,stage=1,level=2,outcome="death"},
        [371]={seconds=94.1,hp=0.0,stage=1,level=3,outcome="death"},
    },
}
function M.check(form,seed,result)
    local row=assert(expected[form] and expected[form][seed],"Unknown survival control")
    assert(result.outcome==row.outcome and result.stage==row.stage and result.level==row.level,
        string.format("Survival control outcome/progression changed: %s seed=%d expected=%s/%d/%d/%.1f/%.1f actual=%s/%d/%d/%.3f/%.3f",
            form,seed,row.outcome,row.stage,row.level,row.seconds,row.hp,
            result.outcome,result.stage,result.level,result.seconds,result.hp))
    assert(math.abs(result.seconds-row.seconds)<=.051 and math.abs(result.hp-row.hp)<=.051,
        string.format("Survival control changed: %s seed=%d expected=%.1f/%.1f actual=%.3f/%.3f",
            form,seed,row.seconds,row.hp,result.seconds,result.hp))
end
return M
