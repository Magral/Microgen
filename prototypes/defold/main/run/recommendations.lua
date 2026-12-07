local Catalog = require "main.run.catalog"
local M = {}

function M.missing_support(build, synergy_id, proposed)
    local function present(id) return id==proposed or build:stored_rank(id)>0 end
    if synergy_id == "shared_shell" and not present("division") then
        return "нужно деление"
    end
    if synergy_id == "enzyme_target" and not present("devour") then
        return "нужна пасть"
    end
    if synergy_id == "acid_bite" and not present("acid")
        and not present("infection") and not present("trail") then
        return "нужен источник яда"
    end
end

-- Рекомендация не меняет пул, порядок и доступность наград.
function M.score(build, form, item)
    local id, kind = item.id, item.kind or "mutation"
    local signature = Catalog.signature_organ(form)
    local grade = item.grade or item.quality or 0
    if kind == "biomass" then return 0 end
    if kind == "evolution" then
        for _, candidate in ipairs(build:evolution_candidates()) do
            if candidate==id then
                if id==signature then return 120, "Высшая эволюция твоей формы" end
                return 65, "Развитие установленного органа"
            end
        end
        return 0
    end
    if kind == "temporary" then
        if not build:can_apply_temporary_mutation(id,grade) then return 0 end
        local data = Catalog.temporary_mutation(id)
        local count = 0
        -- Гибридные мутации могут усиливать дальность/длительность без DPS.
        -- Для них учитываем оба связанных органа, старые оценки не меняем.
        if data.offer_needs then
            for _,target in ipairs(data.offer_needs) do
                if build:stored_rank(target)>0 then count=count+1 end
            end
            if count>0 then return 48+count*8,"Усиливает гибридные органы" end
            return 0
        end
        for target in pairs(data.power_targets or {}) do
            if build:stored_rank(target)>0 then count=count+1 end
        end
        if count>0 then return 48+count*8, "Усиливает установленные органы" end
        if next(data.passive_bonuses or {}) then return 25, "Повышает выживаемость" end
        return 0
    end
    local organ = Catalog.ORGANS[id]
    if not organ and not Catalog.ADAPTATIONS[id] then return 0 end
    local rank=build:stored_rank(id)
    if rank>=Catalog.max_rank(id) and grade<=build:quality(id) then return 0 end
    -- Не советовать новичку замену существующих органов или адаптаций.
    if not build:can_fit(id,"") then return 0 end
    local score, reason = 0, nil
    if organ and organ.branch==form then
        score,reason=60,"Подходит твоей форме"
        if id==signature then
            local partner = ({predator="devour",toxic="acid",colony="division"})[form]
            if partner and build:stored_rank(partner)>0 then score,reason=90,"Орган твоей формы"
            else score,reason=45,"Орган твоей формы" end
        end
    elseif id=="armor" or id=="regen" or id=="speed" then score,reason=30,"Повышает выживаемость" end
    if rank>0 then
        score=math.max(score,40)+10
        if not reason then reason="Усиливает установленный орган" end
        if organ and build.specializations and Catalog.has_specialization(id,build.specializations[id]) then
            score=score+8
            if score<90 then reason="Усиливает специализированный орган" end
        end
    end
    for _, sid in ipairs(Catalog.SYNERGY_IDS) do
        local synergy=Catalog.SYNERGIES[sid]
        local a,b=synergy.needs[1],synergy.needs[2]
        local partner=id==a and b or id==b and a or nil
        if partner and build:stored_rank(partner)>0 and not M.missing_support(build,sid,id) then
            if rank==0 then score=math.max(score,64)+22;reason="Откроет синергию: "..synergy.name
            else score=score+6 end
        elseif rank==0 and build:stored_rank(a)>0 and build:stored_rank(b)>0
            and M.missing_support(build,sid) and not M.missing_support(build,sid,id) then
            score=math.max(score,86);reason="Запустит эффект: "..synergy.name
        end
    end
    if score>0 then score=score+math.min(3,grade) end
    return score,reason
end

function M.mark(build,form,choices)
    local best, best_score, reason=nil,0,nil
    for _,item in ipairs(choices) do
        item.recommended=nil
        item.recommendation=nil
        local score,why=M.score(build,form,item)
        if score>best_score then best,best_score,reason=item,score,why end
    end
    if best then best.recommended=true;best.recommendation=reason end
    return best
end
return M
