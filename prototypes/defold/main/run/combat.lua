local Melee=require "main.run.melee"
local Attack=require "main.run.organ_attack"
local Progression=require "main.run.progression"
local Stagger = require "main.run.boss_stagger"
local Catalog = require("main.run.catalog")
local Stats = require("main.run.combat_stats")
local Size = require("main.run.size_rules")
local V = require("main.run.combat_math")
local Evolution = require("main.run.evolution_rules")
local FoodContest=require "main.run.food_contest"
local Combat = {}

local min, max, exp = math.min, math.max, math.exp
local distance_squared, point, offset = V.distance_squared, V.point, V.offset
local contains = V.contains
local TAU = V.tau

local PATTERNS = {
    { name = "Игольчатый веер", hint = "Уйди вбок от лучей", organ = "spikes", count = 7, spread = 0.18, speed = 210, color = "ffb57c" },
    { name = "Споровое кольцо", hint = "Останься между лучами", organ = "infection", count = 12, spread = TAU / 12, speed = 165, color = "e492ec" },
    { name = "Кислотный поток", hint = "Уйди поперёк потока", organ = "acid", count = 3, spread = 0.10, speed = 250, color = "d8ef8b" },
}

function Combat:boss_ray_angle(angle, pattern, ray)
    return angle + (ray - (pattern.count - 1) * 0.5) * pattern.spread
end

function Combat:boss_attack(index, seed)
    seed = seed and seed >= 0 and seed or self.world.seed_value
    index = index and index > 0 and index or self.stage_index
    return PATTERNS[(seed + index) % #PATTERNS + 1]
end

-- Только поздние стадии: фаза не откатывается из-за регенерации.
-- Новый шаблон выбирается исключительно в начале заряда.
function Combat:boss_phase(enemy)
    if self.stage_index < 4 then return 1 end
    local ratio = enemy.hp / max(1, enemy.max_hp)
    local phase = ratio <= .35 and 3 or ratio <= .70 and 2 or 1
    local previous = enemy.boss_phase
    if previous == 2 or previous == 3 then phase = max(phase, previous) end
    return phase
end

function Combat:boss_charged_attack(enemy)
    -- Сохранение старой версии или визуальная фикстура без нового поля:
    -- не меняем рисунок уже объявленной атаки.
    return PATTERNS[enemy.boss_pattern] or self:boss_attack()
end

-- Крупные обычные амёбы оставляют больше времени для выхода из контакта.
-- Урон мини-боссов и боссов сохраняет исходный множитель.
function Combat:contact_impact(rules, elite)
    if elite then return rules.impact * 1.2 end
    local reduction = 0.25 * Size.smoothstep(1.25, 2.4, rules.ratio)
    local evolution = self:form_evolution()
    -- Высшие формы получают защиту от обычных крупных амёб; элитные столкновения не меняются.
    -- Железистая мембрана достигает 45%, коллективная — 55% при отношении радиусов 2.4.
    if evolution and rules.ratio > 1.08 then
        if evolution.id == "collective_mind" then
            reduction = 0.20 + 0.35 * Size.smoothstep(1.08, 2.4, rules.ratio)
        elseif evolution.id == "living_reactor" then
            reduction = 0.15 + 0.30 * Size.smoothstep(1.08, 2.4, rules.ratio)
        end
    elseif self.run_loadout.form == "colony" and rules.ratio > 1.25 then
        -- Ранней колонии нужна заметная защита от контакта с крупными амёбами:
        -- 16% на пороге крупного размера, плавный рост до 35%.
        reduction = max(reduction, 0.16 + 0.19 * Size.smoothstep(1.25, 2.4, rules.ratio))
    elseif self.run_loadout.form == "toxic" and rules.ratio > 1.08 then
        -- Токсичная форма часто погибает от серии контактов до накопления яда.
        -- Даём ей 12–30% защиты только от крупных обычных амёб.
        reduction = max(reduction, 0.12 + 0.18 * Size.smoothstep(1.08, 2.4, rules.ratio))
    end
    return rules.impact * (1 - reduction)
end

-- Обычные враги получают полное замедление катаклизма, элитные сохраняют сопротивление.
function Combat:rupture_speed_multiplier(enemy)
    if (enemy.rupture_slow or 0) <= 0 then return 1 end
    local elite = enemy.kind == "boss" or enemy.kind == "miniboss"
    return 1 - min(elite and .20 or .40, max(0, enemy.rupture_strength or .15))
end

function Combat:_enemy_label(enemy)
    if enemy.kind == "boss" then return enemy.title or "Архицит" end
    if enemy.kind == "miniboss" then return enemy.title or "Минибосс" end
    if enemy.food_guard then return "Страж пищи" end
    if enemy.kind == "spitter" then return "Плюющая амёба" end
    return enemy.r > self:body_radius() * 1.08 and "Крупная амёба" or "Враждебная амёба"
end

local function spread_infection(sim,source,radius,limit,duration)
    local candidates={}
    for _,other in ipairs(sim.enemies) do
        if other.id~=source.id and other.hp>0 and not other.captured
            and distance_squared(other.pos,source.pos)<=radius*radius then
            candidates[#candidates+1]={enemy=other,distance=distance_squared(other.pos,source.pos)}
        end
    end
    table.sort(candidates,function(a,b)
        if a.distance==b.distance then return a.enemy.id<b.enemy.id end
        return a.distance<b.distance
    end)
    for i=1,min(limit,#candidates) do
        local target=candidates[i].enemy
        target.infect=max(target.infect or 0,duration)
        sim:_effect("infection",source.pos,target.r,.56,{["end"]=target.pos,color="ff9dad"})
    end
end

function Combat:hit_enemy(enemy, amount, source, maximum_damage, strike)
    if enemy.hp <= 0 or enemy.captured then return 0 end
    source = source or "unknown"
    local build = self.build
    local form=self.run_loadout.form
    local acid_bite = source=="devour" and contains(build:active_synergies(),"acid_bite") and self:_player_poisoned(enemy)
    local raw = max(0, amount) * (1 + build:passive("catalysis")) * build:power(source)
    raw=raw*(1+self:skill_effect("damage"))
    local form_specialization=Catalog.form_specialization(form)
    if self.class_tree_enabled and self.skill_branch~=""
        and self:skill_rank(form.."_"..self.skill_branch.."_ultimate")>0
        and form_specialization.attack and form_specialization.attack.sources[source] then
        raw=raw*1.20
    end
    if strike then raw=raw*(1+self:skill_effect("impact")) end
    -- Каждая форма усиливает именно свой базовый атакующий механизм.
    local form_attack = Catalog.form_specialization(self.run_loadout.form).attack
    local form_attack_multiplier = 1
    if form_attack and form_attack.sources and form_attack.sources[source] then
        form_attack_multiplier = max(0.01, form_attack.damage_multiplier or 1)
        raw = raw * form_attack_multiplier
    end
    if source == "devour" then
        raw = raw * self:marked_bite_multiplier(enemy)
        if self.form_action.kind~="dash" and (self.cooldowns.predator_frenzy_active or 0)>0 then
            raw = raw * (Catalog.FORM_SPECIALIZATIONS.predator.ability.frenzy_multiplier or 1)
        end
    elseif source == "division" and (self.cooldowns.colony_swarm_active or 0) > 0 then
        raw = raw * (Catalog.FORM_SPECIALIZATIONS.colony.ability.clone_damage_multiplier or 1)
    end
    if form=="crusher" and self.skill_branch=="flurry" and source=="tentacle"
        and self:skill_rank("crusher_flurry_signature")>0 then
        self.crusher_combo_count=(self.crusher_combo_count or 0)+1
        local chance=min(.30,.08+self:skill_effect("crit"))
        local interval=max(2,math.floor(1/chance+.5))
        if self.crusher_combo_count>=interval then
            raw=raw*1.6
            strike="ram"
            self.crusher_combo_count=0
            self:_effect("impact",enemy.pos,enemy.r,.24,{critical=true,color="ffd280"})
        end
    end
    local exposed = (enemy.boss_exposed or 0) > 0
    local ratio = enemy.r / self:body_radius()
    local giant = enemy.kind == "boss" or ratio >= 1.6
    local weak = exposed or (enemy.enzyme_time or 0) > 0
    local piercing = (source == "spikes" and (build.specializations.spikes == "spikes_piercer" or (not giant and build:rank("spikes") >= 3)))
        or (source == "devour" and build:rank("devour") >= 2 and self:mouth_contact(enemy))
    if giant and not (weak or piercing or enemy.fractured) then return 0 end
    if exposed then raw = raw * 1.6 end
    local budget = enemy.tissue_budget or enemy.max_hp * 0.01
    -- Общий тканевой лимит раньше обрезал усиленные атаки колонии до прежнего
    -- значения: частые попадания копий исчерпывали бюджет раньше, чем сказывался
    -- множитель формы. Для division масштабируем доступную долю бюджета тем же
    -- коэффициентом и списываем его пропорционально фактически нанесённому урону.
    -- Так усиление работает и при высокой частоте попаданий, не меняя лимит
    -- для атак других форм и источников.
    local budget_multiplier = source == "division" and form_attack_multiplier or 1
    local damage_budget = budget * budget_multiplier
    local damage_cap = maximum_damage and max(0, maximum_damage) or math.huge
    local dealt = min(enemy.hp, raw, damage_budget, damage_cap)
    enemy.tissue_budget = max(0, budget - dealt / budget_multiplier)
    enemy.hp = enemy.hp - dealt
    if dealt <= 0 then return 0 end
    if form=="toxic" and self.skill_branch=="infection"
        and self:skill_rank("toxic_infection_signature")>0
        and (source=="acid" or source=="enzymes") then
        enemy.infect=max(enemy.infect or 0,2.4+self:skill_effect("duration")*8)
    end
    if form=="toxic" and self.skill_branch=="infection"
        and self:skill_rank("toxic_infection_signature")>0 and (enemy.infect or 0)>0
        and enemy.hp>0 and (enemy.infection_emit_at or 0)<=self.elapsed then
        enemy.infection_emit_at=self.elapsed+1.0
        local radius=150*(1+self:skill_effect("radius"))
        local targets=min(5,1+math.floor(self:skill_effect("spread")*10))
        spread_infection(self,enemy,radius,targets,1.8+self:skill_effect("duration")*5)
    end
    if form=="toxic" and self.skill_branch=="catalyst"
        and self:skill_rank("toxic_catalyst_signature")>0
        and source=="electric" and (enemy.infect or 0)>0 and not self._skill_reaction_active then
        self._skill_reaction_active=true
        enemy.catalyst_reaction=true
        local radius=100*(1+self:skill_effect("radius"))
        self:_effect("electric",enemy.pos,radius,.65,{color="8edfff"})
        local candidates={}
        for _,other in ipairs(self.enemies) do
            local d=distance_squared(other.pos,enemy.pos)
            if other.id~=enemy.id and other.hp>0 and not other.captured and d<=radius*radius then
                candidates[#candidates+1]={enemy=other,distance=d}
            end
        end
        table.sort(candidates,function(a,b)
            if a.distance==b.distance then return a.enemy.id<b.enemy.id end
            return a.distance<b.distance
        end)
        local reaction_targets=min(6,3+math.floor(self:skill_effect("spread")*10))
        for i=1,min(reaction_targets,#candidates) do
            local other=candidates[i].enemy
            other.infect=max(other.infect or 0,1.8)
            self:hit_enemy(other,dealt*.30,"electric")
        end
        enemy.catalyst_reaction=nil
        self._skill_reaction_active=nil
    end
    if form=="toxic" and self.skill_branch=="chain"
        and self:skill_rank("toxic_chain_signature")>0 and source=="electric"
        and not self._skill_chain_active then
        self._skill_chain_active=true
        local remaining=min(5,1+math.floor(self:skill_effect("chain")))
        local arc_radius=190*(1+math.min(.50,self:skill_effect("range")))
        local origin=enemy
        local visited={[enemy.id]=true}
        for _=1,remaining do
            local next_target,next_distance
            for _,candidate in ipairs(self.enemies) do
                if candidate.hp>0 and not candidate.captured and not visited[candidate.id] then
                    local d=distance_squared(candidate.pos,origin.pos)
                    if d<=arc_radius*arc_radius and (not next_distance or d<next_distance) then
                        next_target,next_distance=candidate,d
                    end
                end
            end
            if not next_target then break end
            visited[next_target.id]=true
            self:_effect("electric",origin.pos,72,.42,{["end"]=next_target.pos})
            self:hit_enemy(next_target,dealt*.48*(1+min(.40,self:skill_effect("chain_damage"))),"electric")
            origin=next_target
        end
        self._skill_chain_active=nil
    end
    if form=="toxic" and self.skill_branch=="infection"
        and self:skill_rank("toxic_infection_signature")>0 and enemy.hp<=0
        and not enemy.infection_spread_triggered then
        enemy.infection_spread_triggered=true
        local radius=150*(1+self:skill_effect("radius"))
        local spread=min(5,2+math.floor(self:skill_effect("spread")*10))
        spread_infection(self,enemy,radius,spread,2.4+self:skill_effect("duration")*8)
    end
    if enemy.hp > 0 and piercing and ratio >= 0.9 and not enemy.fractured and (weak or enemy.hp <= enemy.max_hp * 0.48) then
        self:_fracture_membrane(enemy)
    end
    enemy.last_damage_source = source
    Stats.record_damage(self.combat_stats, source, dealt)
    if acid_bite then self:_acid_bite_refund() end
    if source == "acid" or source == "infection" or source == "trail" then self:_vacuole_charge(enemy) end
    local style=strike or (source=="devour" and "devour") or (source=="tentacle" and "tentacle")
    if style then Melee.contact(self,enemy,style,exposed or strike=="ram") end
    self:_feedback("hit", enemy.pos, dealt,style or "")
    enemy.popup_damage = (enemy.popup_damage or 0) + dealt
    if self.elapsed - (enemy.popup_at or -1) >= 0.24 and enemy.popup_damage >= 0.8 then
        self:_effect("damage", enemy.pos, 0, 0.75, { amount = enemy.popup_damage, player = false })
        enemy.popup_damage, enemy.popup_at = 0, self.elapsed
    end
    return dealt
end

function Combat:healing_amount(amount)
    return amount * (self:has_trait("folds") and 0.9 or 1) * (self.lineage_healing or 1)
end

function Combat:heal_player(amount)
    local actual = max(0, min(self.max_hp - self.hp, self:healing_amount(amount)))
    if actual <= 0 then return end
    self.hp = self.hp + actual
    Stats.record_heal(self.combat_stats, actual)
    for _, effect in ipairs(self.effects) do
        if effect.type == "heal" and effect.life > 0.65 then
            effect.amount = (effect.amount or 0) + actual
            return
        end
    end
    self:_effect("heal", self.player, 0, 1.15, { amount = actual })
end

function Combat:barrier_capacity()
    local rank = self.build:rank("barrier")
    if rank <= 0 then return 0 end
    local capacity=Catalog.scaled_damage(8+rank*6,rank)*self.build:power("barrier")
    if contains(self.build:active_synergies(),"shared_shell") then
        local cfg=Catalog.SYNERGIES.shared_shell
        capacity=capacity*(1+min(cfg.cap,cfg.per_clone*self:active_clone_count()))
    end
    return capacity
end

-- Остаток хранится долей ёмкости: смена ранга, копий или экипировки
-- меняет максимум, но не восстанавливает уже израсходованную долю.
function Combat:barrier_status()
    local capacity=self:barrier_capacity()
    local cooldown=max(0,self.cooldowns.barrier or 0)
    local fraction=self.barrier_fraction or 1
    return cooldown>0 and 0 or capacity*fraction,capacity,cooldown
end

-- Применяется только к исчерпанному щиту, в том числе синергией импульса.
function Combat:advance_barrier(seconds)
    local cooldown=self.cooldowns.barrier or 0
    if cooldown<=0 then return end
    self.cooldowns.barrier=max(0,cooldown-seconds)
    if self.cooldowns.barrier<=0 then self.barrier_fraction=1 end
end

-- Форма определяется стартовым комплектом, а не веткой предложений или органами.
function Combat:form_passive()
    return Catalog.form_specialization(self.run_loadout.form).passive or {}
end

function Combat:_feast()
    local passive = self:form_passive()
    if passive.id ~= "feast" or self.hp <= 0 or self.hp >= self.max_hp
        or not self:_ready("form_feast") then return end
    self.cooldowns.form_feast = passive.cooldown
    self:heal_player(min(self.max_hp * passive.heal_fraction, passive.heal_cap))
end

-- Проверяем только действующий яд игрока, а не собственные ядовитые признаки
-- врага, вражеские облака или истёкшие поля. Ферменты сами по себе не яд.
function Combat:_player_poisoned(enemy)
    if not enemy or enemy.hp <= 0 or enemy.captured then return false end
    if (enemy.infect or 0) > 0 then return true end
    local rank = self.build:rank("acid")
    if rank > 0 then
        local reach = (75 + rank * 9) * self.build:specialization_value("acid", "radius_mult") * self:ability_scale()
        if distance_squared(self.player, enemy.pos) < self:_attack_reach(enemy, reach)^2 then return true end
    end
    for _, field in ipairs(self.fields) do
        if not field.hostile and field.life > 0 and field.damage > 0
            and (field.kind == "poison" or field.kind == "spore" or field.kind == "mantle" or field.kind == "acid_arc" or field.kind == "rupture")
            and distance_squared(field.pos, enemy.pos) < (field.r + enemy.r * 0.5)^2 then
            return true
        end
    end
    return false
end

function Combat:active_clone_count()
    local rank = self.build:rank("division")
    if rank <= 0 then return 0 end
    local bonus=self.run_loadout.form=="colony" and self.skill_branch=="swarm"
        and self:skill_rank("colony_swarm_signature")>0 and min(1,math.floor(self:skill_effect("targets"))) or 0
    local tree_swarm=self.class_tree_enabled and (self.cooldowns.colony_swarm_active or 0)>0
    if tree_swarm then
        bonus=bonus+2
    end
    local limit=tree_swarm and 8 or 6
    return min(limit, Catalog.clone_count(rank) + self.build:specialization_bonus("division", "clone_bonus") + bonus)
end

-- Сигнатурные органы принадлежат сборке, а не выбранной форме.
function Combat:chemoreceptor_parameters()
    local id, cfg = "chemoreceptor_ridge", Catalog.SIGNATURE_ORGANS.chemoreceptor_ridge
    local rank = self.build:rank(id)
    return cfg.search_radius * self.build:specialization_value(id,"search_radius_mult"),
        (rank >= 3 and cfg.rank_three_mark_duration or cfg.mark_duration) + self.build:specialization_bonus(id,"mark_duration_bonus"),
        rank >= 6 and cfg.rank_six_bite_bonus or cfg.bite_bonus
end

function Combat:is_chemoreceptor_marked(enemy)
    return self.build:rank("chemoreceptor_ridge") > 0 and enemy.hp > 0 and not enemy.captured
        and self.signature_mark_id == enemy.id and (self.signature_mark_until or 0) > self.elapsed
end

function Combat:marked_bite_multiplier(enemy)
    if not self:is_chemoreceptor_marked(enemy) then return 1 end
    local _,_,bonus = self:chemoreceptor_parameters()
    return 1 + bonus
end

function Combat:_update_chemoreceptor()
    if self.build:rank("chemoreceptor_ridge") <= 0 then
        self.signature_mark_id,self.signature_mark_until = nil,nil
        return
    end
    if not self:_ready("chemoreceptor_mark") then return end
    local radius,duration = self:chemoreceptor_parameters()
    local function candidate(e) return not e.captured and e.kind ~= "boss" end
    local target = self:_nearest(radius,function(e) return candidate(e) and self:_can_be_absorbed(e) end)
    if not target then
        target = self:_nearest(radius,function(e)
            return candidate(e) and e.r < self:body_radius()*1.6 and e.hp <= e.max_hp*.65
        end)
    end
    if target then
        self.signature_mark_id,self.signature_mark_until = target.id,self.elapsed+duration
        self.cooldowns.chemoreceptor_mark = Catalog.SIGNATURE_ORGANS.chemoreceptor_ridge.retarget_interval
    end
end

function Combat:vacuole_parameters()
    local id,cfg = "osmotic_vacuole",Catalog.SIGNATURE_ORGANS.osmotic_vacuole
    local rank=self.build:rank(id)
    return rank>=6 and cfg.rank_six_max_charges or cfg.max_charges,
        (rank>=3 and cfg.rank_three_charge_lifetime or cfg.charge_lifetime)+self.build:specialization_bonus(id,"charge_lifetime_bonus")
end

function Combat:vacuole_charge_count()
    local charges = self.vacuole_charges
    if self.build:rank("osmotic_vacuole")<=0 then self.vacuole_charges={};return 0 end
    local cap = self:vacuole_parameters()
    for i=#charges,1,-1 do
        local expires=charges[i]
        if type(expires)~="number" or expires~=expires or expires<=self.elapsed or expires>self.elapsed+26 then table.remove(charges,i) end
    end
    while #charges>cap do table.remove(charges) end
    return #charges
end

function Combat:_vacuole_charge(enemy)
    if self.build:rank("osmotic_vacuole")<=0 then return end
    local cfg=Catalog.SIGNATURE_ORGANS.osmotic_vacuole
    local cap,lifetime=self:vacuole_parameters()
    if self:vacuole_charge_count()>=cap or (enemy.vacuole_next or 0)>self.elapsed then return end
    enemy.vacuole_next=self.elapsed+cfg.charge_target_interval
    self.vacuole_charges[#self.vacuole_charges+1]=self.elapsed+lifetime
end

function Combat:synaptic_parameters()
    local id,cfg="synaptic_node",Catalog.SIGNATURE_ORGANS.synaptic_node
    local rank=self.build:rank(id)
    return cfg.coordination_radius*(rank>=3 and cfg.rank_three_radius_multiplier or 1)
        *self.build:specialization_value(id,"coordination_radius_mult"),
        rank>=6 and cfg.rank_six_max_bonus or cfg.max_bonus
end

function Combat:_synaptic_hit(enemy,amount,index)
    local colony_branch=self.run_loadout.form=="colony" and self.skill_branch
    if colony_branch=="focus" and self:skill_rank("colony_focus_signature")>0 then
        local focused
        for _,candidate in ipairs(self.enemies) do
            if candidate.id==self.colony_focus_target_id and candidate.hp>0 and not candidate.captured
                and (self.colony_focus_until or 0)>self.elapsed then focused=candidate;break end
        end
        if not focused then
            self.colony_focus_target_id=enemy.id
            self.colony_focus_until=self.elapsed+4
            focused=enemy
            self:_effect("electric",self.player,34,.38,{["end"]=enemy.pos,color="c59ae9"})
        end
        if focused.id==enemy.id then amount=amount*(1+min(.40,.12+self:skill_effect("focus"))) end
    end
    local dealt
    if self.build:rank("synaptic_node")<=0 then
        dealt=self:hit_enemy(enemy,amount,"division")
    else
        local radius,cap=self:synaptic_parameters()
        if distance_squared(self.player,enemy.pos)>radius^2 then
            dealt=self:hit_enemy(enemy,amount,"division")
        else
            local cfg=Catalog.SIGNATURE_ORGANS.synaptic_node
            local sync=enemy.synaptic
            if type(sync)~="table" or (sync.until_time or 0)<=self.elapsed then
                sync={start=self.elapsed,until_time=self.elapsed+cfg.coordination_window,seen={},count=0}
                enemy.synaptic=sync
            end
            local key=tostring(index)
            local fresh=not sync.seen[key] and self.elapsed<=sync.start+cfg.coordination_window
            local count=sync.count+(fresh and 1 or 0)
            local bonus=min(cap,max(0,count-1)*cfg.bonus_per_clone)
            dealt=self:hit_enemy(enemy,amount*(1+bonus),"division")
            if dealt>0 and fresh then
                sync.seen[key],sync.count=true,count
                if count==2 then sync.until_time=self.elapsed+cfg.followup_window end
            end
        end
    end
    if dealt>0 and colony_branch=="swarm" and self:skill_rank("colony_swarm_signature")>0
        and index==1 and (self.cooldowns.colony_swarm_echo or 0)<=0 then
        local target=self:_nearest(190,function(other) return other.id~=enemy.id and not other.captured end)
        if target then
            self.cooldowns.colony_swarm_echo=.65
            self:hit_enemy(target,dealt*.30,"division")
            self:_effect("division",enemy.pos,40,.38,{["end"]=target.pos,color="c59ae9"})
        end
    end
    if dealt>0 and colony_branch=="brood" and (self.cooldowns.colony_brood_active or 0)>0
        and (self.cooldowns.colony_brood_heal or 0)<=0 then
        self.cooldowns.colony_brood_heal=1.1
        self:heal_player(min(self.max_hp*.012*(1+min(.35,self:skill_effect("healing"))),dealt*.08))
    end
    return dealt
end

function Combat:_acid_bite_refund()
    local cfg=Catalog.SYNERGIES.acid_bite
    local cd=self.cooldowns.special_attack or 0
    if not self:form_ability().id or cd<=0 or not self:_ready("acid_bite") then return end
    self.cooldowns.special_attack=max(0,cd-cfg.cooldown_refund)
    self.cooldowns.acid_bite=cfg.interval
end

function Combat:_apply_enzymes(enemy,duration)
    if contains(self.build:active_synergies(),"enzyme_target") and self:is_chemoreceptor_marked(enemy) then
        duration=duration*Catalog.SYNERGIES.enzyme_target.duration_multiplier
    end
    enemy.enzyme_time=max(enemy.enzyme_time or 0,duration)
end

function Combat:damage_reduction(source)
    local passive = self:form_passive()
    local bonus = 0
    if passive.id == "toxic_regulation" and source.kind == "collision" then
        local kind = source.enemy and source.enemy.kind
        local elite = kind == "boss" or kind == "miniboss"
        bonus = elite and (passive.base_boss_contact_reduction or 0)
            or (passive.base_enemy_contact_reduction or 0)
        if self:_player_poisoned(source.enemy) then
            bonus = bonus + (elite and passive.boss_contact_reduction or passive.enemy_contact_reduction)
        end
    elseif passive.id == "shared_membrane" then
        local cap=passive.maximum_reduction
        local per_clone=passive.reduction_per_clone
        if self:form_evolution() then
            cap=self:form_evolution().maximum_reduction or cap
            per_clone=cap/passive.maximum_clones
        end
        bonus=min(cap,min(passive.maximum_clones,self:active_clone_count())*per_clone)
    elseif passive.id=="crusher_bracing" then
        bonus=passive.damage_reduction or 0
    end
    if self.build:rank("synaptic_node")>0 and self:active_clone_count()>0 then
        bonus=bonus+self.build:specialization_bonus("synaptic_node","passive_protection_bonus")
    end
    bonus=bonus+self:skill_effect("damage_reduction")
    local passive_reduction = min(0.60, self.build:passive("armor") + bonus)
    -- Поздний Живой реактор устойчив к чужим токсинам, но не к снарядам.
    -- Относительное снижение оставшегося урона; общий предел брони прежний.
    if passive.id=="toxic_regulation" and self.stage_index>=4 and source.kind=="toxin" then
        local evolution=self:form_evolution()
        if evolution then
            passive_reduction=min(.60,1-(1-passive_reduction)*(1-(evolution.late_toxin_resistance or 0)))
        end
    end
    if (self.cooldowns.toxic_cocoon_active or 0) > 0 then
        return max(passive_reduction, Catalog.FORM_SPECIALIZATIONS.toxic.defense.damage_reduction)
    end
    if (self.cooldowns.crusher_guard_active or 0)>0 then
        return max(passive_reduction,Catalog.FORM_SPECIALIZATIONS.crusher.defense.damage_reduction)
    end
    return passive_reduction
end

function Combat:form_defense()
    local specialization=Catalog.form_specialization(self.run_loadout.form)
    local defense=V.copy(specialization.defense or {})
    if self.class_tree_enabled then
        local form,branch=self.run_loadout.form,self.skill_branch or ""
        if branch=="" or self:skill_rank(form.."_"..branch.."_secondary")<=0 then return {} end
        local names={predator={venom="Споровый выдох",bleed="Кровавый росчерк",breach="Пробивной рывок"},
            toxic={infection="Споровое облако",chain="Перепрыгивающая дуга",catalyst="Каталитическая вспышка"},
            colony={swarm="Роевой залп",focus="Синаптический сигнал",brood="Питающий выводок"},
            crusher={flurry="Каскад ударов",colossus="Сокрушительный замах",pulse="Кольцевой импульс"}}
        local descriptions={predator={venom="Разносит яд от ближайшей цели по сгрудившимся врагам.",bleed="Наносит ближайшей цели глубокую кровоточащую рану.",breach="Резко сближается и проламывает цель перед собой."},
            toxic={infection="Создаёт видимое облако и заражает врагов вокруг.",chain="Пускает разряд по ближайшим целям.",catalyst="Поджигает заражённых врагов и распространяет реакцию."},
            colony={swarm="Сателлиты совершают быстрый совместный залп.",focus="Отмечает цель, по которой сателлиты усиливают попадания.",brood="Выводок цепляется к врагу и возвращает часть нанесённого урона."},
            crusher={flurry="Бьёт ближайшую цель короткой серией щупалец.",colossus="Тяжёлый замах проламывает панцирь и прерывает цель.",pulse="Разбивает ближнюю зону импульсом и замедляет врагов."}}
        defense.id=form.."_secondary"
        defense.name=names[form] and names[form][branch] or "Классовый приём"
        local secondary_desc=descriptions[form] and descriptions[form][branch] or "Второй активный приём специализации."
        defense.desc=secondary_desc.." "..(defense.desc or "")..
            " При здоровье до 25% включается неуязвимость на 1,5 секунды."
        defense.cooldown=60*Progression.architect_factor(self.upgrades)*(1-math.min(.20,self:skill_effect("cooldown")))
        return defense
    end
    if not self:form_evolution() then return {} end
    if defense.cooldown then defense.cooldown=defense.cooldown*Progression.architect_factor(self.upgrades) end
    return defense
end

function Combat:form_defense_ready()
    local defense=self:form_defense()
    if not defense.id or self.hp<=0 or self.paused or self.stage_transition or self.outcome~="" then return false end
    if defense.id=="colony_living_bastion" and self:active_clone_count()<=0 then return false end
    return (self.cooldowns.special_defense or 0)<=0
end

function Combat:_activate_class_secondary(form,branch)
    local target=self:_nearest(260,function(enemy) return enemy.hp>0 and not enemy.captured end,true)
    local rank=self:skill_rank(form.."_"..branch.."_secondary")
    if form=="predator" and branch=="venom" then
        if target then
            target.hound_venom_time=max(target.hound_venom_time or 0,3.2+self:skill_effect("duration")*8)
            local spread=min(5,math.floor(self:skill_effect("spread")*10))
            for _,other in ipairs(self.enemies) do
                if spread<=0 then break end
                if other.id~=target.id and other.hp>0 and not other.captured
                    and distance_squared(other.pos,target.pos)<=180*180 then
                    other.hound_venom_time=max(other.hound_venom_time or 0,target.hound_venom_time*.72)
                    self:_effect("infection",target.pos,other.r,.56,{["end"]=other.pos,color="ff9dad"})
                    spread=spread-1
                end
            end
        end
    elseif form=="predator" and branch=="bleed" then
        if target then target.hound_bleed_time=max(target.hound_bleed_time or 0,3.8+self:skill_effect("duration")*8) end
    elseif form=="predator" and branch=="breach" then
        if target then
            target.fractured=true;target.hound_fracture=true
            target.hound_breach_time=max(target.hound_breach_time or 0,4)
            self:hit_enemy(target,Catalog.scaled_damage(10+rank*7,rank),"devour",nil,"ram")
        end
    elseif form=="toxic" and branch=="infection" then
        local radius=170*(1+self:skill_effect("radius"))
        self:_field(self.player,radius,5,3.2,"spore")
        local count=min(6,2+math.floor(self:skill_effect("spread")*10))
        for _,enemy in ipairs(self.enemies) do
            if count<=0 then break end
            if enemy.hp>0 and not enemy.captured and distance_squared(enemy.pos,self.player)<=radius*radius then
                enemy.infect=max(enemy.infect or 0,3.2+self:skill_effect("duration")*8)
                self:_effect("infection",self.player,enemy.r,.56,{["end"]=enemy.pos,color="ff9dad"})
                count=count-1
            end
        end
    elseif form=="toxic" and branch=="chain" then
        self:_electric(max(1,self.build:rank("electric")),self:ability_scale(),self.build:active_synergies())
    elseif form=="toxic" and branch=="catalyst" then
        local count=min(5,1+math.floor(self:skill_effect("spread")*10))
        for _,enemy in ipairs(self.enemies) do
            if count<=0 then break end
            if enemy.hp>0 and not enemy.captured and (enemy.infect or 0)>0
                and distance_squared(enemy.pos,self.player)<=230^2 then
                self:hit_enemy(enemy,Catalog.scaled_damage(8+rank*4,rank),"electric")
                count=count-1
            end
        end
        self:_effect("electric",self.player,230,.65,{color="8edfff"})
    elseif form=="colony" and branch=="swarm" then
        self.cooldowns.colony_swarm_active=6*(1+self:skill_effect("duration"))
        self:_effect("pulse",self.player,self:body_radius()*2.5,.75,{color="c59ae9"})
    elseif form=="colony" and branch=="focus" then
        if target then
            self.colony_focus_target_id=target.id
            self.colony_focus_until=self.elapsed+4*(1+self:skill_effect("duration"))
            self:_effect("electric",self.player,40,.5,{["end"]=target.pos,color="c59ae9"})
        end
    elseif form=="colony" and branch=="brood" then
        self.cooldowns.colony_brood_active=5*(1+self:skill_effect("duration"))
        if target then
            self:hit_enemy(target,Catalog.scaled_damage(10+rank*5,rank),"division")
            self:_effect("infection",self.player,target.r,.65,{["end"]=target.pos,color="c59ae9"})
        end
    elseif form=="crusher" and branch=="flurry" then
        if target then for _=1,3 do self:hit_enemy(target,Catalog.scaled_damage(5+rank*3,rank),"tentacle",nil,"blade") end end
    elseif form=="crusher" and branch=="colossus" then
        if target then
            target.fractured=true
            self:hit_enemy(target,Catalog.scaled_damage(14+rank*9,rank),"tentacle",nil,"ram")
            target.crusher_fracture_time=max(target.crusher_fracture_time or 0,2.4*(1+self:skill_effect("stagger")))
        end
    elseif form=="crusher" and branch=="pulse" then
        local radius=210*(1+self:skill_effect("radius"))
        self:_effect("pulse",self.player,radius,.58,{color="efa66d"})
        for _,enemy in ipairs(self.enemies) do
            if enemy.hp>0 and not enemy.captured and distance_squared(enemy.pos,self.player)<=radius*radius then
                self:hit_enemy(enemy,Catalog.scaled_damage(7+rank*4,rank),"pulse",nil,"ram")
                enemy.slow=max(enemy.slow or 0,1.4*(1+min(.40,self:skill_effect("slow"))))
            end
        end
    end
end

function Combat:activate_form_defense()
    if not self:form_defense_ready() then return false end
    local critical=self.hp<=self.max_hp*.25
    local defense=self:form_defense()
    local form=self.run_loadout.form
    -- Классовый приём дополняет защиту, а не заменяет её.
    if self.class_tree_enabled then
        self:_activate_class_secondary(form,self.skill_branch)
    end
    if form=="predator" then
        self:heal_player(self.max_hp*defense.heal_fraction)
        self.cooldowns.predator_escape_active=defense.duration
        self:_effect("pulse",self.player,self:body_radius()*2.2,.9)
    elseif form=="toxic" then
        self.cooldowns.toxic_cocoon_active=defense.duration
        local radius=self:body_radius()*defense.clear_radius_multiplier
        for i=#self.fields,1,-1 do
            local field=self.fields[i]
            local poison=field.kind=="enemy_toxin" or field.kind=="enemy_spore"
            if field.hostile and poison and distance_squared(field.pos,self.player)<(radius+field.r)^2 then
                table.remove(self.fields,i)
            end
        end
        self:_effect("barrier_block",self.player,radius,.9)
    elseif form=="colony" then
        self.cooldowns.colony_bastion_active=defense.duration
        self.colony_bastion_hp=self.max_hp*defense.capacity_fraction
        self:_effect("barrier_block",self.player,self:body_radius()*2.8,.9)
    elseif form=="crusher" then
        self.cooldowns.crusher_guard_active=defense.duration
        self:_effect("barrier_block",self.player,self:body_radius()*1.8,.65)
    else
        return false
    end
    if critical then self.cooldowns.rescue=1.5 end
    self.cooldowns.special_defense=defense.cooldown
    self:_feedback("synergy",self.player)
    return true
end

function Combat:hurt_player(amount, source)
    if self.hp <= 0 or (self.cooldowns.rescue or 0)>0 then return end
    source = source or {}
    local kind, origin = source.kind or "unknown", source.pos or self.player
    local label = source.name or "Неизвестный источник"
    local incoming = max(0, amount) * (kind == "collision" and self:has_trait("elastic") and 1.08 or 1)
    if kind=="collision" then incoming=incoming*(self.lineage_contact or 1) end
    local damage = incoming * (1 - self:damage_reduction(source))
    if damage>0 and (self.cooldowns.colony_bastion_active or 0)>0 and (self.colony_bastion_hp or 0)>0 then
        local absorbed=min(damage*Catalog.FORM_SPECIALIZATIONS.colony.defense.damage_absorption,self.colony_bastion_hp)
        damage=damage-absorbed
        self.colony_bastion_hp=max(0,self.colony_bastion_hp-absorbed)
        self:_effect("barrier_block",self.player,self:body_radius()*2.6,.35)
        if self.colony_bastion_hp<=0 then self.cooldowns.colony_bastion_active=0 end
    end
    if damage > 0 and self.build:rank("barrier") > 0 then
        local remaining,capacity=self:barrier_status()
        if remaining>0 and capacity>0 then
            local absorbed=min(damage,remaining)
            damage=damage-absorbed
            self.barrier_fraction=max(0,(remaining-absorbed)/capacity)
            if self.barrier_fraction<=1e-9 then
                self.barrier_fraction=0
                self.cooldowns.barrier=8
            end
            self:_effect("barrier_block", self.player, self:body_radius() * 1.2, 0.45)
            self:_feedback("synergy", self.player)
        end
    end
    if incoming > 0 and kind == "collision" and self.build:evolved("acid") and self:_ready("mantle") then
        self.cooldowns.mantle = 2
        local p = self:_membrane_anchor(V.angle(origin.x - self.player.x, origin.y - self.player.y), 0.95)
        local rank = self.build:rank("acid")
        self:_field(p, self:body_radius() * 0.8, Catalog.scaled_damage(3 + rank * 1.5, rank), 1.2, "mantle")
        self:_effect("mantle", self.player, self:body_radius(), 0.65, { ["end"] = p })
    end
    local actual = min(self.hp, damage)
    local entry = Stats.record_taken(self.combat_stats, self.elapsed, actual, incoming - damage, kind, label, origin, source.id or 0)
    if actual <= 0 then return end
    self.hp, self.last_damage = self.hp - actual, entry
    self:_feedback("hurt", origin, actual, kind)
    local marked = false
    for _, marker in ipairs(self.damage_markers) do
        if marker.kind == kind and marker.name == label and distance_squared(marker.pos, origin) < 10000 then
            marker.amount, marker.life, marker.pos = marker.amount + actual, 1.5, origin
            marked = true
            break
        end
    end
    if not marked then
        if #self.damage_markers >= 6 then table.remove(self.damage_markers, 1) end
        self.damage_markers[#self.damage_markers + 1] = { pos = origin, kind = kind, name = label, amount = actual, life = 1.5, max = 1.5 }
    end
    for _, effect in ipairs(self.effects) do
        if effect.type == "damage" and effect.player and effect.life > 0.5 then
            effect.amount = effect.amount + actual
            return
        end
    end
    self:_effect("damage", self.player, 0, 0.75, { amount = actual, player = true })
end

function Combat:mouth_contact(enemy)
    if self.build:rank("devour") <= 0 then return false end
    local x, y, distance = V.normal(enemy.pos.x - self.player.x, enemy.pos.y - self.player.y)
    local reach=self.world.layout and self.run_loadout.form=="predator" and 1.42 or 1.18
    if distance > self:body_radius() * reach + enemy.r then return false end
    return distance < 0.1 or x * math.cos(self.facing) + y * math.sin(self.facing) >= math.cos(0.7)
end

function Combat:interaction(enemy)
    local build = self.build
    return Size.profile(self:body_radius(), enemy.r, enemy.hp / max(1, enemy.max_hp),
        build:rank("magnet") + ((enemy.grasp or 0) > 0 and 1 or 0), build:rank("devour"), self:mouth_contact(enemy))
end

function Combat:_can_be_absorbed(enemy, radius)
    radius = radius or self:body_radius()
    if enemy.hp <= 0 or enemy.kind == "boss" or enemy.r >= radius * 1.6 then return false end
    if enemy.kind == "miniboss" and enemy.hp > enemy.max_hp * 0.15 then return false end
    return self:interaction(enemy).eligible
end

function Combat:_is_engulfing(enemy)
    if enemy.captured then return true end
    return self:_can_be_absorbed(enemy) and self:_touches(enemy.pos, enemy.r * 1.17)
end

function Combat:_blocks_body(enemy, radius)
    if enemy.hp <= 0 or enemy.captured then return false end
    if enemy.kind == "boss" or enemy.r >= radius * 1.6 then return true end
    if enemy.kind == "miniboss" and enemy.hp > enemy.max_hp * 0.15 then return true end
    return enemy.r > radius * 0.72 and not self:interaction(enemy).eligible
end

function Combat:_contact_radius(enemy, radius)
    return radius * 0.78 + enemy.r * (enemy.fractured and 0.68 or 0.78)
end

function Combat:_limit_body_motion(dx, dy, radius, slide)
    local distance = math.sqrt(dx * dx + dy * dy)
    for _, enemy in ipairs(self.enemies) do
        local contact = self:_contact_radius(enemy, radius)
        if distance_squared(self.player, enemy.pos) <= (contact + distance)^2 and self:_blocks_body(enemy, radius) then
            dx, dy = Size.slide_contact(self.player, dx, dy, enemy.pos, contact, slide)
        end
    end
    for _, resident in ipairs(self.residents) do
        if not (resident.active or resident.dead) then
            local contact = (radius + resident.r) * 0.78
            if distance_squared(self.player, resident.pos) <= (contact + distance)^2 then
                dx, dy = Size.slide_contact(self.player, dx, dy, resident.pos, contact, slide)
            end
        end
    end
    return dx, dy
end

function Combat:terrain_radius()
    return min(26,self:body_radius() * 0.65)
end

function Combat:_move_player_against_bodies(dx, dy)
    local radius, p = self:body_radius(), self.player
    local terrain_radius = self:terrain_radius()
    local x, y = self.world:move_body(p.x, p.y, dx, dy, terrain_radius)
    dx, dy = x - p.x, y - p.y
    if dx == 0 and dy == 0 then return p end
    local adjusted_x, adjusted_y = self:_limit_body_motion(dx, dy, radius, true)
    if adjusted_x == dx and adjusted_y == dy then return point(x, y) end
    x, y = self.world:move_body(p.x, p.y, adjusted_x, adjusted_y, terrain_radius)
    dx, dy = self:_limit_body_motion(x - p.x, y - p.y, radius, false)
    x, y = p.x + dx, p.y + dy
    return self.world:walkable(x, y, terrain_radius) and point(x, y) or p
end

function Combat:_boss_windup(enemy, dt)
    if Stagger.tick(enemy,dt) then return end
    enemy.boss_exposed = max(0, (enemy.boss_exposed or 0) - dt)
    if (enemy.boss_windup or 0) > 0 then
        enemy.boss_windup = max(0, enemy.boss_windup - dt)
        if enemy.boss_windup == 0 then
            local attack = self:boss_charged_attack(enemy)
            for ray = 0, attack.count - 1 do
                local heading = self:boss_ray_angle(enemy.boss_angle, attack, ray)
                self:_shot(enemy.pos, offset(point(), heading, attack.speed), 13, true, "enemy", self:_enemy_label(enemy) .. " · " .. attack.name, enemy.id)
            end
            Stagger.volley(self,enemy)
            enemy.boss_exposed = 1.5
            enemy.shot_cd = enemy.hp < enemy.max_hp * 0.35 and 1.8 or 3
        end
        return
    end
    enemy.shot_cd = max(0, enemy.shot_cd - dt)
    if enemy.shot_cd > 0 or distance_squared(enemy.pos, self.player) > 460^2 or self:_safe_zone(self.player) then return end
    enemy.boss_phase = self:boss_phase(enemy)
    enemy.boss_pattern = (self.world.seed_value + self.stage_index + enemy.boss_phase - 1) % #PATTERNS + 1
    enemy.boss_angle = V.angle(self.player.x - enemy.pos.x, self.player.y - enemy.pos.y)
    enemy.boss_windup = 1.1
    Stagger.charge(self,enemy)
    self:_feedback("attack_warning", enemy.pos)
end

local MINI_PATTERNS = {
    fan = {name="Токсичный веер",hint="Уйди вбок",count=5,spread=.32,speed=100,color="d8ef8b"},
    ring = {name="Споровый залп",hint="Останься между лучами",count=5,spread=TAU/5,speed=100,color="ddadfb"},
}

function Combat:miniboss_charged_attack(enemy)
    return MINI_PATTERNS[enemy.mini_pattern] or MINI_PATTERNS.ring
end

function Combat:_miniboss_windup(enemy, dt, distance)
    if self.stage_index < 4 then
        -- Исходное поведение первых трёх стадий.
        enemy.shot_cd = enemy.shot_cd - dt
        if enemy.shot_cd <= 0 and distance < 850 then
            enemy.shot_cd = 1.5
            for n = 0, 4 do
                self:_shot(enemy.pos, offset(point(), n * TAU / 5 + self.elapsed, 100), 7,
                    true, "enemy", self:_enemy_label(enemy), enemy.id)
            end
        end
        return
    end
    if (enemy.mini_windup or 0) > 0 then
        enemy.mini_windup = max(0, enemy.mini_windup - dt)
        if distance >= 850 then
            enemy.mini_windup, enemy.shot_cd = 0, 0
            return
        end
        if enemy.mini_windup == 0 then
            local attack = self:miniboss_charged_attack(enemy)
            for ray = 0, attack.count - 1 do
                local angle = self:boss_ray_angle(enemy.mini_angle, attack, ray)
                self:_shot(enemy.pos, offset(point(), angle, attack.speed), 7,
                    true, "enemy", self:_enemy_label(enemy), enemy.id)
            end
            enemy.shot_cd = 1.5
        end
        return
    end
    enemy.shot_cd = max(0, (enemy.shot_cd or 0) - dt)
    if enemy.shot_cd > .65 or distance >= 850 then return end
    enemy.mini_pattern = contains(enemy.traits or {}, "toxic") and "fan" or "ring"
    enemy.mini_angle = V.angle(self.player.x - enemy.pos.x, self.player.y - enemy.pos.y)
    enemy.mini_windup = .65
    self:_feedback("attack_warning", enemy.pos)
end

function Combat:_spitter_windup(enemy, dt, distance)
    if (enemy.spit_windup or 0) > 0 then
        enemy.spit_windup = max(0, enemy.spit_windup - dt)
        if enemy.spit_windup == 0 then
            self:_shot(enemy.pos, offset(point(), enemy.spit_angle, 155), 8, true,
                "enemy", self:_enemy_label(enemy), enemy.id)
            enemy.shot_cd = 2
        end
        return
    end
    enemy.shot_cd = max(0, (enemy.shot_cd or 0) - dt)
    if enemy.shot_cd > 0 or distance >= 850 then return end
    enemy.spit_angle = V.angle(self.player.x - enemy.pos.x, self.player.y - enemy.pos.y)
    enemy.spit_windup = 0.65
    self:_feedback("attack_warning", enemy.pos)
end

function Combat:_update_enemy_status(enemy, dt, radius)
    local build = self.build
    local elite = enemy.kind == "boss" or enemy.kind == "miniboss"
    local rate = Size.damage_rate(enemy.r / radius, elite)
    if enemy.kind == "boss" and (enemy.boss_exposed or 0) > 0 then rate = rate * 1.6 end
    enemy.tissue_budget = min(enemy.max_hp * 0.06, (enemy.tissue_budget or 0) + enemy.max_hp * rate * dt)
    enemy.slow = max(0, enemy.slow - dt)
    enemy.rupture_slow = max(0, (enemy.rupture_slow or 0) - dt)
    enemy.grasp = max(0, (enemy.grasp or 0) - dt)
    enemy.crown_time = max(0, (enemy.crown_time or 0) - dt)
    if enemy.crown_time > 0 then
        local eligible = build:evolved("tentacle") and Evolution.crown_eligible(radius, enemy, build:rank("magnet"))
            and distance_squared(enemy.pos, self.player) <= (Evolution.crown_reach(radius, build:rank("tentacle")) + 15)^2
        if eligible then
            enemy.crown_age = (enemy.crown_age or 0) + dt
            if enemy.crown_age > 0.18 then
                local acid = build:rank("acid")
                if acid > 0 then self:hit_enemy(enemy, Catalog.scaled_damage(1 + acid, acid) * dt, "acid") end
                if build:rank("infection") > 0 then enemy.infect = max(enemy.infect, 1) end
            end
        else
            enemy.crown_time = 0
        end
    end
    if enemy.infect > 0 then
        enemy.infect = enemy.infect - dt
        local rank = math.max(build:rank("infection"),
            self.run_loadout.form=="toxic" and self.skill_branch=="infection"
                and self:skill_rank("toxic_infection_signature") or 0)
        self:hit_enemy(enemy, Catalog.scaled_damage(4 + rank * 3, rank) * dt, "infection")
    end
    if (enemy.hound_venom_time or 0)>0 then
        enemy.hound_venom_time=max(0,enemy.hound_venom_time-dt)
        self:hit_enemy(enemy,4*dt,"infection")
    end
    if (enemy.hound_bleed_time or 0)>0 then
        enemy.hound_bleed_time=max(0,enemy.hound_bleed_time-dt)
        self:hit_enemy(enemy,5*dt,"devour")
    end
    if (enemy.hound_breach_time or 0)>0 then
        enemy.hound_breach_time=max(0,enemy.hound_breach_time-dt)
        if enemy.hound_breach_time<=0 and enemy.hound_fracture then
            enemy.hound_fracture=nil
            enemy.fractured=nil
        end
    end
    if (enemy.crusher_fracture_time or 0)>0 then
        enemy.crusher_fracture_time=max(0,enemy.crusher_fracture_time-dt)
        if enemy.crusher_fracture_time<=0 and not enemy.hound_fracture then
            enemy.fractured=nil
        end
    end
    if enemy.kind ~= "miniboss" and contains(enemy.traits, "regen") and not Stagger.active(enemy) then
        -- Главный босс не должен полностью нивелировать стабильный урон колонии.
        -- Обычные амёбы сохраняют прежнюю регенерацию; у босса она вдвое ниже.
        local regen_rate = enemy.kind == "boss" and 0.006 or 0.012
        enemy.hp = min(enemy.max_hp, enemy.hp + enemy.max_hp * regen_rate * dt)
    end
    if (enemy.enzyme_time or 0) > 0 then
        enemy.enzyme_time = max(0, enemy.enzyme_time - dt)
        local rank = build:rank("enzymes")
        self:hit_enemy(enemy, Catalog.scaled_damage(3 + rank * 2, rank) * dt, "enzymes")
    end
    if contains(enemy.traits, "toxic") then
        enemy.emission_cd = enemy.emission_cd - dt
        if enemy.emission_cd <= 0 then
            enemy.emission_cd = 2.5
            self:_field(enemy.pos, 48, 6, 2.8, "enemy_toxin", true, self:_enemy_label(enemy) .. " · токсин", enemy.id)
        end
    end
end

-- MG-14: тактическое разнообразие поздних встреч без новых параметров
-- здоровья, скорости или RNG. Маленькие охотники сохраняют уклонение.
function Combat:enemy_maneuver(enemy, radius, distance, safe)
    if self.stage_index < 4 or safe then return nil end
    if enemy.kind=="hunter" and not enemy.resident_id and enemy.r>=radius*.82
        and distance>=300 and distance<=650 and contains(enemy.traits or {}, "swift") then
        return "flank"
    end
    if enemy.kind=="spitter" and distance>=320 and distance<=600
        and (enemy.spit_windup or 0)<=0 then return "orbit" end
    return nil
end

function Combat:enemy_steering(enemy, radius, distance, safe, x, y)
    local mode=self:enemy_maneuver(enemy,radius,distance,safe)
    if not mode then return x,y end
    local side=(enemy.id or 0)%2==0 and 1 or -1
    -- Сохраняем единичную длину и положительную радиальную составляющую.
    local forward=mode=="flank" and .8660254037844386 or .6
    local lateral=mode=="flank" and .5 or .8
    return x*forward-y*side*lateral,y*forward+x*side*lateral
end

function Combat:_update_enemy(i, dt, radius, safe)
    local enemy = self.enemies[i]
    if enemy.hp > 0 then self:_update_enemy_status(enemy, dt, radius) end
    if enemy.hp <= 0 then self:_die(i, false); return end
    if enemy.kind=="boss" then
        if Stagger.tick(enemy,dt) then return end
        if enemy.camp_origin and distance_squared(self.player,enemy.camp_origin)>Stagger.camp_radius^2 then
            enemy.camp_origin,enemy.camp_count=nil,0
        end
    end
    local x, y, distance = V.normal(self.player.x - enemy.pos.x, self.player.y - enemy.pos.y)
    local elite = enemy.kind == "boss" or enemy.kind == "miniboss"
    if distance > 1600 and not elite and not enemy.resident_id and not enemy.food_guard then
        table.remove(self.enemies, i)
        return
    end
    local rules = self:interaction(enemy)
    if self:_is_engulfing(enemy) then
        if not enemy.captured then
            enemy.entry_angle, enemy.entry_distance = V.angle(-x, -y), distance
            enemy.captured, enemy.via_mouth = true, self:mouth_contact(enemy)
            enemy.meal_infected, enemy.digest_duration = enemy.infect > 0, rules.duration
        end
        enemy.engulf = min(1, enemy.engulf + dt / enemy.digest_duration)
        local decay = exp(-dt / 0.18)
        enemy.vel = point(enemy.vel.x * decay, enemy.vel.y * decay)
        enemy.pos = offset(self.player, enemy.entry_angle, radius * 0.35)
        if enemy.engulf >= 1 then self:_die(i, true) end
        return
    end
    enemy.engulf = max(0, enemy.engulf - dt * 0.12)
    local dx, dy = x, y
    if enemy.r < radius * 0.82 then
        if distance < 180 + radius then dx, dy = -x, -y
        else
            local c, s = math.cos(enemy.phase), math.sin(enemy.phase)
            dx, dy = x * c - y * s, x * s + y * c
        end
    end
    if enemy.kind == "spitter" and distance < 300 then dx, dy = -dx * 0.3, -dy * 0.3 end
    if self:enemy_maneuver(enemy,radius,distance,safe) then
        dx,dy=self:enemy_steering(enemy,radius,distance,safe,x,y)
    end
    if safe and enemy.kind ~= "prey" then dx, dy = -dx, -dy end
    local speed = enemy.speed * rules.speed * min(enemy.slow > 0 and 0.35 or 1, self:rupture_speed_multiplier(enemy)) * (contains(enemy.traits, "swift") and 1.2 or 1)
    dx, dy = dx * speed, dy * speed
    local pull_range = self:attraction_radius()
    if enemy.grasp > 0 then
        local build = self.build
        pull_range = max(pull_range, (165 + build:rank("tentacle") * 12) * build:specialization_value("tentacle", "reach_mult") * self:ability_scale())
    end
    if enemy.crown_time > 0 then
        local p = self:_crown_destination()
        local mx, my = V.normal(p.x - enemy.pos.x, p.y - enemy.pos.y)
        dx, dy = dx * 0.25 + mx * rules.pull * 1.35, dy * 0.25 + my * rules.pull * 1.35
    elseif distance < pull_range and rules.pull > 0 then
        dx, dy = dx + x * rules.pull, dy + y * rules.pull
    end
    if enemy.food_guard then
        local mode=FoodContest.mode(enemy,self.player)
        if mode=="return" then
            dx,dy=V.normal(enemy.guard_pos.x-enemy.pos.x,enemy.guard_pos.y-enemy.pos.y)
            dx,dy=dx*speed,dy*speed
        elseif mode=="stay" then dx,dy=0,0 end
    end
    if enemy.impulse then
        local decay = exp(-dt / 0.25)
        enemy.impulse = point(enemy.impulse.x * decay, enemy.impulse.y * decay)
        dx, dy = dx + enemy.impulse.x, dy + enemy.impulse.y
    end
    if enemy.kind == "boss" and (enemy.boss_windup or 0) > 0 then
        enemy.vel = point()
    else
        local response = exp(-dt / 0.28)
        local old_x, old_y = enemy.vel.x - dx, enemy.vel.y - dy
        enemy.vel = point(dx + old_x * response, dy + old_y * response)
        dx, dy = dx * dt + old_x * 0.28 * (1 - response), dy * dt + old_y * 0.28 * (1 - response)
        local contact = self:_contact_radius(enemy, radius)
        if distance <= contact + math.sqrt(dx * dx + dy * dy) and self:_blocks_body(enemy, radius) then
            dx, dy = Size.slide_contact(enemy.pos, dx, dy, self.player, contact)
        end
        enemy.pos = point(self.world:move_body(enemy.pos.x, enemy.pos.y, dx, dy, min(26, enemy.r * 0.6)))
    end
    if enemy.kind == "boss" then
        self.boss_marker = enemy.pos
        self:_boss_windup(enemy, dt)
    elseif enemy.kind == "spitter" then
        self:_spitter_windup(enemy, dt, distance)
    elseif enemy.kind == "miniboss" then
        self:_miniboss_windup(enemy, dt, distance)
    end
    if distance < enemy.r + radius * 0.75 and rules.impact > 0 and self.invuln <= 0 and not safe
        and not self:_can_be_absorbed(enemy, radius) then
        self:hurt_player(self:contact_impact(rules, elite), { kind = "collision", name = self:_enemy_label(enemy), pos = enemy.pos, id = enemy.id, enemy = enemy })
        -- Масса хищника раздвигает мелких преследователей. Элиту оттолкнуть нельзя.
        local impulse=24
        if self.world.layout and not elite then
            local momentum=self.run_loadout.form=="predator" and 210 or 125
            impulse=impulse+momentum*min(1,radius/enemy.r)
        end
        self.invuln, enemy.impulse = 0.65, point(-x * impulse, -y * impulse)
        self:_effect("hurt", self.player, 45, 0.3)
    end
end

function Combat:_update_enemies(dt)
    local safe = self:_safe_zone(self.player)
    for i = #self.enemies, 1, -1 do
        self:_update_enemy(i, dt, self:body_radius(), safe)
        if self.stage_transition or self.hp <= 0 then return end
    end
end

local function damage(rank, base, scale)
    return Catalog.scaled_damage(base + rank * scale, rank)
end

function Combat:_attack_reach(enemy, reach)
    reach=reach*(1+self:skill_effect("reach")+self:skill_effect("range"))
    if enemy.kind == "boss" or enemy.r >= self:body_radius() * 1.6 then return reach + enemy.r * 0.78 end
    return reach
end

function Combat:_nearest(radius, accept, directed)
    local nearest, best = nil, math.huge
    for _, enemy in ipairs(self.enemies) do
        local distance = distance_squared(self.player, enemy.pos)
        if enemy.hp > 0 and distance < radius^2 and (not accept and not self:_is_engulfing(enemy) or accept and accept(enemy)) then
            local score=directed and Attack.score(self,enemy) or distance
            if score<best then nearest,best=enemy,score end
        end
    end
    return nearest
end

function Combat:form_evolution()
    local form=self.run_loadout.form
    local specialization=Catalog.form_specialization(form)
    local evolution=specialization.evolution
    if self.class_tree_enabled then
        local branch=self.skill_branch
        return branch~="" and self:skill_rank(form.."_"..branch.."_signature")>0 and evolution or nil
    end
    return evolution and self.build:evolved(evolution.organ) and evolution or nil
end

function Combat:form_ability()
    local specialization=Catalog.form_specialization(self.run_loadout.form)
    local evo=self:form_evolution()
    if evo and specialization.ability and self.class_tree_enabled then
        local ability=V.copy(specialization.ability)
        local names={
            predator={venom="Разрыв с отравлением",bleed="Кровавый наскок",breach="Пробивной разгон"},
            toxic={infection="Эпидемический выброс",chain="Цепной биоразряд",catalyst="Каталитическая вспышка"},
            colony={swarm="Волна выводка",focus="Синаптический фокус",brood="Пожирающий выводок"},
            crusher={flurry="Серия рассечения",colossus="Колоссальный пролом",pulse="Сдвиг течения"},
        }
        ability.name=names[self.run_loadout.form] and names[self.run_loadout.form][self.skill_branch] or ability.name
        ability.cooldown=ability.cooldown*Progression.architect_factor(self.upgrades)
            *(1-math.min(.20,self:skill_effect("cooldown")))
        if self.run_loadout.form~="predator" and ability.duration then
            ability.duration=ability.duration*(1+math.min(.50,self:skill_effect("duration")))
        end
        if self.run_loadout.form=="colony" and self.skill_branch=="focus" then
            ability.desc="Отмечает ближайшую цель. Сателлиты сходятся на ней и усиливают согласованные удары."
        elseif self.run_loadout.form=="colony" and self.skill_branch=="brood" then
            ability.desc="Выводок цепляется за добычу и возвращает небольшую долю нанесённого урона здоровьем."
        elseif self.run_loadout.form=="toxic" and self.skill_branch=="infection" then
            ability.desc="Кислотный выброс оставляет споровое облако и заражает врагов в его радиусе."
        elseif self.run_loadout.form=="toxic" and self.skill_branch=="chain" then
            ability.desc="Сильный биоразряд перескакивает между ближайшими целями."
        elseif self.run_loadout.form=="toxic" and self.skill_branch=="catalyst" then
            ability.desc="Взрыв катализатора поджигает заражённые цели и разносит реакцию по группе."
        end
        if self:skill_rank(self.run_loadout.form.."_"..self.skill_branch.."_ultimate")>0 then
            local ultimates={predator={venom="Эпидемический разрыв",bleed="Охота на израненных",breach="Сокрушительный разгон"},
                toxic={infection="Цепная эпидемия",chain="Грозовой симбиоз",catalyst="Синтез вспышки"},
                colony={swarm="Волна выводка",focus="Общий разум",brood="Поглощение выводка"},
                crusher={flurry="Рассечение роя",colossus="Колоссальный пролом",pulse="Сдвиг течения"}}
            ability.name=ultimates[self.run_loadout.form] and ultimates[self.run_loadout.form][self.skill_branch] or ability.name
            ability.cooldown=ability.cooldown*.90
            ability.desc=ability.desc.."\nФинальный узел: классовый урон +20%, перезарядка этого приёма −10%."
        end
        return ability
    end
    if not evo or not specialization.ability then return {} end
    local ability=V.copy(specialization.ability)
    ability.cooldown=ability.cooldown*Progression.architect_factor(self.upgrades)
    if evo.duration_bonus then ability.duration=ability.duration+evo.duration_bonus end
    ability.slow=evo.slow or ability.slow
    return ability
end

function Combat:_rally_target(radius)
    return self:_nearest(radius, function(enemy)
        return enemy.hp > 0 and not enemy.captured and not self:_is_engulfing(enemy)
    end)
end

function Combat:form_ability_ready()
    local ability=self:form_ability()
    if not ability.id or self.hp<=0 or self.paused or self.stage_transition or self.outcome~=""
        or not self:_ready("special_attack") or self.form_action.kind then return false end
    if ability.id=="predator_primordial_rage" then return self.build:rank("devour")>0 end
    if ability.id=="toxic_cataclysm" then return self.build:rank("acid")>0 end
    if ability.id=="colony_great_swarm" then
        if self:active_clone_count()<=0 then return false end
        return self.skill_branch~="focus" or self:_rally_target(850)~=nil
    end
    if ability.id=="crusher_groundbreaker" then
        return self.skill_branch~="" and self:skill_rank("crusher_"..self.skill_branch.."_signature")>0
    end
    return false
end

local bursts={
    predator={radius=210,source="devour"},
    toxic={radius=270,source="acid"},
    colony={radius=240,source="division"},
    crusher={radius=210,source="tentacle"},
}

function Combat:_ultimate_burst()
    local burst=bursts[self.run_loadout.form]
    local radius=burst.radius+self:body_radius()
    self:_effect("pulse",self.player,radius,.55)
    for i=#self.enemies,1,-1 do
        local enemy=self.enemies[i]
        -- Удар по мелочи не затрагивает элиту и не изменяет общий тканевой бюджет.
        if (enemy.kind=="prey" or enemy.kind=="hunter" or enemy.kind=="spitter")
            and not enemy.captured and enemy.hp>0 and enemy.r<=30 and enemy.hp<=max(55,self:body_radius()*1.6)
            and distance_squared(enemy.pos,self.player)<=radius^2 then
            Stats.record_damage(self.combat_stats,burst.source,enemy.hp)
            enemy.hp,enemy.burst,enemy.last_damage_source=0,true,burst.source
            self:_die(i,false)
        end
    end
end

function Combat:activate_form_ability(x,y)
    if not self:form_ability_ready() then return false end
    local ability=self:form_ability()
    if ability.id=="predator_primordial_rage" then
        local dx,dy,length=V.normal(x or 0,y or 0)
        if length<.05 then dx,dy=math.cos(self.facing),math.sin(self.facing) end
        self.facing=V.angle(dx,dy)
        self.form_action={kind="dash",dx=dx,dy=dy,age=0,hit=false}
        self.cooldowns.predator_frenzy_active=ability.frenzy_duration
    elseif ability.id=="toxic_cataclysm" then
        local rank=self.build:rank("acid")
        local radius=(75+rank*9)*self.build:specialization_value("acid","radius_mult")*self:ability_scale()
        local charges=self:vacuole_charge_count()
        local cfg=Catalog.SIGNATURE_ORGANS.osmotic_vacuole
        local field_radius=radius*ability.radius_multiplier*(1+charges*cfg.radius_per_charge)
        field_radius=field_radius*self.build:specialization_value("osmotic_vacuole","field_radius_mult",1)
        local duration=ability.duration+charges*cfg.duration_per_charge
        local infection=self.skill_branch=="infection"
        self:_field(self.player,field_radius,damage(rank,4,3)*ability.damage_multiplier,duration,
            infection and "spore" or "rupture")
        if not infection then self.fields[#self.fields].rupture_strength=ability.slow end
        if infection then
            local max_targets=min(5,2+math.floor(self:skill_effect("spread")*10))
            local candidates={}
            for _,enemy in ipairs(self.enemies) do
                if enemy.hp>0 and not enemy.captured and distance_squared(enemy.pos,self.player)<=field_radius^2 then
                    candidates[#candidates+1]={enemy=enemy,distance=distance_squared(enemy.pos,self.player)}
                end
            end
            table.sort(candidates,function(a,b)
                if a.distance==b.distance then return a.enemy.id<b.enemy.id end
                return a.distance<b.distance
            end)
            for i=1,min(max_targets,#candidates) do
                local enemy=candidates[i].enemy
                enemy.infect=max(enemy.infect or 0,duration)
                self:_effect("infection",self.player,enemy.r,.6,{["end"]=enemy.pos,color="ff9dad"})
            end
        elseif self.skill_branch=="chain" then
            self:_electric(max(1,self.build:rank("electric")),self:ability_scale(),self.build:active_synergies())
        elseif self.skill_branch=="catalyst" then
            local target=self:_nearest(field_radius,function(enemy) return not enemy.captured end,true)
            if target then
                target.infect=max(target.infect or 0,duration*.55)
                self:hit_enemy(target,damage(rank,4,3),"electric")
            end
        end
        self.vacuole_charges={}
        self:_effect("pulse",self.player,field_radius,.9)
    elseif ability.id=="colony_great_swarm" then
        if self.skill_branch=="focus" then
            local target=self:_rally_target(850)
            if target then
                self.colony_focus_target_id=target.id
                self.colony_focus_until=self.elapsed+ability.duration
                self:_effect("electric",self.player,44,.7,{["end"]=target.pos,color="c59ae9"})
            end
        elseif self.skill_branch=="brood" then
            self.cooldowns.colony_brood_active=ability.duration
            self:_effect("infection",self.player,self:body_radius()*2.2,1,{color="c59ae9"})
        else
            self.cooldowns.colony_swarm_active=ability.duration
            self:_effect("pulse",self.player,self:body_radius()*3.2,1.1)
        end
        self:_feedback("synergy",self.player)
    elseif ability.id=="crusher_groundbreaker" then
        local rank=self:skill_rank("crusher_"..self.skill_branch.."_signature")
        local radius=(ability.radius+self:body_radius())*(1+min(.45,self:skill_effect("radius")))
        local factor=(self.skill_branch=="colossus" and 1.65 or self.skill_branch=="flurry" and .72 or 1)
            *(self:skill_rank("crusher_"..self.skill_branch.."_ultimate")>0 and 1.20 or 1)
        self:_effect("pulse",self.player,radius,.58,{color="efa66d"})
        for _,enemy in ipairs(self.enemies) do
            if enemy.hp>0 and not enemy.captured and distance_squared(enemy.pos,self.player)<=radius*radius then
                if self.skill_branch=="colossus" then enemy.fractured=true end
                self:hit_enemy(enemy,Catalog.scaled_damage(12+rank*7,rank)*factor,"tentacle",nil,"ram")
                if self.skill_branch=="colossus" then
                    enemy.fractured=true
                    enemy.crusher_fracture_time=math.max(enemy.crusher_fracture_time or 0,
                        min(5,3.2*(1+self:skill_effect("stagger"))))
                elseif self.skill_branch=="pulse" then
                    enemy.slow=math.max(enemy.slow or 0,1.4)
                end
            end
        end
    else
        return false
    end
    self:_ultimate_burst()
    self.cooldowns.special_attack=ability.cooldown
    return true
end

local function bite_contact(self,target,dealt)
    if dealt>0 then
        local angle=V.angle(target.pos.x-self.player.x,target.pos.y-self.player.y)
        self:_effect("bite",offset(self.player,angle,self:body_radius()*.78),self:body_radius()*.55,.3,
            {heading=angle})
    end
end

-- Подшаги рывка проходят штатные проверки рельефа и тел.
function Combat:_advance_dash(dt)
    local action, ability = self.form_action, self:form_ability()
    local travel = min(dt, max(0, ability.duration - action.age)) * ability.distance / ability.duration
    local steps = max(1, math.ceil(travel / 8))
    local origin = self.player
    for i = 1, steps do
        self.player = self:_move_player_against_bodies(action.dx * travel / steps, action.dy * travel / steps)
        if not action.hit then
            local target = self:_nearest(math.huge, function(enemy)
                return not enemy.captured and self:mouth_contact(enemy)
            end)
            if target then
                local rank = self.build:rank("devour")
                if rank > 0 then
                    local bio = contains(self.build:active_synergies(), "enzyme_bite")
                    local dealt=self:hit_enemy(target, damage(rank, 7, 5) * (bio and 1.25 or 1) * ability.damage_multiplier, "devour",nil,"ram")
                    if bio then self:_apply_enzymes(target,3) end
                    if target.kind ~= "boss" and target.hp > 0 and (ability.refund_window or 0)>0 then
                        target.form_dash_until = self.elapsed + ability.refund_window
                    end
                    self.bite_flash = 1
                    self.cooldowns.bite = 0.45 * self.build:specialization_value("devour", "bite_cooldown_mult")
                    bite_contact(self,target,dealt)
                end
                action.hit = true
            end
        end
    end
    if distance_squared(origin, self.player) > 1 then
        self:_effect("cilia", origin, self:body_radius(), .28, {["end"] = self.player})
    end
    action.age = action.age + dt
    if action.age >= ability.duration - .000001 then self.form_action = {} end
end

function Combat:_advance_rally(dt)
    local action, ability = self.form_action, self:form_ability()
    local target
    for _, enemy in ipairs(self.enemies) do
        if enemy.id == action.target_id and enemy.hp > 0 and not enemy.captured then target = enemy; break end
    end
    if not action.hit and target then action.pos = V.copy(target.pos) end
    action.age = action.age + dt
    if not action.hit and action.age >= ability.approach_time then
        action.hit = true
        if target and not self:_is_engulfing(target) and distance_squared(self.player, target.pos) <= (ability.radius + 60)^2 then
            local rank, count = self.build:rank("division"), self:active_clone_count()
            if rank > 0 and count > 0 then
                -- Один условный удар равен секундному контактному урону копии.
                local amount = damage(rank, 8, 4) * min(ability.maximum_clone_hit_equivalents, count * ability.clone_damage_multiplier)
                local dealt=self:hit_enemy(target,amount,"division")
                if ability.second_wave_delay and dealt>0 then
                    self.rally_echo={target_id=target.id,due=self.elapsed+ability.second_wave_delay,
                        amount=amount*ability.second_wave_multiplier,limit=dealt*ability.second_wave_multiplier}
                end
                self:_effect("pulse", target.pos, target.r + 20, .5)
            end
        end
    end
    if action.age >= ability.approach_time + ability.return_time then self.form_action = {} end
end

-- Отдельное состояние волны сохраняется, не задерживая возврат копий.
function Combat:_advance_rally_echo()
    local echo=self.rally_echo
    if not echo then return end
    if not self:form_evolution() or self:active_clone_count()<=0 then self.rally_echo=nil;return end
    if self.elapsed<echo.due then return end
    self.rally_echo=nil
    local ability=self:form_ability()
    local target
    for _,enemy in ipairs(self.enemies) do
        if enemy.id==echo.target_id and enemy.hp>0 and not enemy.captured and not self:_is_engulfing(enemy)
            and distance_squared(self.player,enemy.pos)<=(ability.radius+60)^2 then
            target=enemy
            break
        end
    end
    -- Если первая волна уничтожила цель или та ушла, вторая выбирает
    -- ближайшую доступную цель в том же радиусе, не теряя всю способность.
    if not target then target=self:_rally_target(ability.radius+60) end
    if target then
        self:hit_enemy(target,echo.amount,"division",echo.limit)
        self:_effect("pulse",target.pos,target.r+20,.5)
    end
end

function Combat:_bite(combos)
    local rank = self.build:rank("devour")
    if rank <= 0 or self.form_action.kind == "dash" or not self:_ready("bite") then return end
    local target = self:_nearest(math.huge, function(enemy) return not enemy.captured and self:mouth_contact(enemy) end,true)
    if not target then return end
    self.cooldowns.bite = 0.45 * self.build:specialization_value("devour", "bite_cooldown_mult")
    self.bite_flash = 1
    local bio = contains(combos, "enzyme_bite")
    local charged=self.run_loadout.form=="predator" and (self.hound_charge or 0)>=1
        and self.hound_target_id==target.id
    if charged then
        self.hound_charge,self.hound_target_id=0,nil
        self.hound_hit_flash=1
        if self.skill_branch=="venom" then
            target.hound_venom_time=max(target.hound_venom_time or 0,3.2+self:skill_effect("duration")*8)
            local spread=min(5,math.floor(self:skill_effect("spread")*10))
            if spread>0 then
                local candidates={}
                local radius=150*(1+self:skill_effect("radius"))
                for _,other in ipairs(self.enemies) do
                    if other.id~=target.id and other.hp>0 and not other.captured
                        and distance_squared(other.pos,target.pos)<=radius*radius then
                        candidates[#candidates+1]={enemy=other,distance=distance_squared(other.pos,target.pos)}
                    end
                end
                table.sort(candidates,function(a,b)
                    if a.distance==b.distance then return a.enemy.id<b.enemy.id end
                    return a.distance<b.distance
                end)
                for i=1,min(spread,#candidates) do
                    local other=candidates[i].enemy
                    other.hound_venom_time=max(other.hound_venom_time or 0,target.hound_venom_time*.72)
                    self:_effect("infection",target.pos,other.r,.56,{["end"]=other.pos,color="ff9dad"})
                end
            end
        elseif self.skill_branch=="bleed" then
            target.hound_bleed_time=max(target.hound_bleed_time or 0,3.8+self:skill_effect("duration")*8)
        elseif self.skill_branch=="breach" then
            target.fractured=true
            target.hound_fracture=true
            target.hound_breach_time=max(target.hound_breach_time or 0,4)
        end
    end
    Stagger.contact(self,target,"predator",self.player,1/3)
    local multiplier=charged and 1.8 or 1
    local dealt=self:hit_enemy(target, damage(rank, 7, 5) * (bio and 1.25 or 1) * multiplier,
        "devour",nil,charged and "ram" or nil)
    if bio then
        self:_apply_enzymes(target,3)
        self:_effect("enzyme_bite", self.player, self:body_radius(), 0.7, { ["end"] = target.pos })
    end
    bite_contact(self,target,dealt)
end

function Combat:_tentacle(rank, scale, metabolic, combos)
    local reach = Attack.lash_reach(self,rank)
    local targets = {}
    for _, enemy in ipairs(self.enemies) do
        if enemy.hp > 0 and not enemy.captured and distance_squared(enemy.pos, self.player) < self:_attack_reach(enemy, reach)^2 then
            targets[#targets + 1] = enemy
        end
    end
    if #targets == 0 then return end
    table.sort(targets, function(a, b)
        local da, db = Attack.score(self,a), Attack.score(self,b)
        if da == db then return a.id < b.id end
        return da < db
    end)
    local tentacle_cooldown=.85
    if self.run_loadout.form=="crusher" then
        if self.skill_branch=="flurry" then tentacle_cooldown=.64
        elseif self.skill_branch=="colossus" then tentacle_cooldown=1.18 end
    end
    self.cooldowns.tentacle = tentacle_cooldown * metabolic
    local count = Catalog.tentacle_count(rank)
    for _, enemy in ipairs(self.enemies) do
        enemy.was_crown = (enemy.crown_time or 0) > 0
        enemy.crown_time = 0
    end
    local crown, ordinary = {}, {}
    local evolved, magnet = self.build:evolved("tentacle"), self.build:rank("magnet")
    for _, enemy in ipairs(targets) do
        if evolved and #crown < min(2, count) and Evolution.crown_eligible(self:body_radius(), enemy, magnet) then
            enemy.crown_time, enemy.crown_limbs = 1.1, {}
            if not enemy.was_crown then enemy.crown_age = 0 end
            crown[#crown + 1] = enemy
        else
            ordinary[#ordinary + 1] = enemy
        end
    end
    local crown_limbs = #crown > 0 and min(count, max(#crown, math.floor(count / 2))) or 0
    -- Все свободные конечности складываются в один короткий кулак.
    local fist=#targets==1 and crown_limbs==0 and
        distance_squared(self.player,targets[1].pos)<=(self:body_radius()+targets[1].r+reach*.28)^2
    local portions, grasp = {}, contains(combos, "acid_grasp")
    for limb = 0, count - 1 do
        local target = targets[limb % #targets + 1]
        if limb < crown_limbs then target = crown[limb % #crown + 1]
        elseif #ordinary > 0 then target = ordinary[(limb - crown_limbs) % #ordinary + 1] end
        if target.crown_time > 0 then target.crown_limbs[#target.crown_limbs + 1] = limb end
        portions[target.id] = (portions[target.id] or 0) + 1
        if not fist then
            self:_effect("lash", self.player, reach, Attack.release, { ["end"] = target.pos, limb = limb, count = count })
        end
        if grasp then target.slow, target.grasp = 1.3, 1.3 end
    end
    for _, target in ipairs(targets) do
        if portions[target.id] then
            local heavy=self.run_loadout.form=="crusher" and self.skill_branch=="colossus"
            local strike=heavy and "ram" or fist and "fist" or nil
            local can_pierce=heavy and self:skill_rank("crusher_colossus_signature")>0
            local was_fractured=target.fractured
            if can_pierce then target.fractured=true end
            self:hit_enemy(target, damage(rank, 9, 7) * portions[target.id] / count, "tentacle",nil,strike)
            if can_pierce then
                target.fractured=true
                target.crusher_fracture_time=max(target.crusher_fracture_time or 0,
                    1.5*(1+min(.50,self:skill_effect("stagger"))))
            elseif target.crusher_fracture_time and target.crusher_fracture_time>0 then
                target.fractured=true
            elseif not was_fractured then
                target.fractured=nil
            end
            if self.run_loadout.form=="crusher" and self.skill_branch=="pulse"
                and self:skill_rank("crusher_pulse_signature")>0 then
                target.slow=max(target.slow or 0,1.0*(1+min(.40,self:skill_effect("slow"))))
            end
        end
    end
    if grasp then self:_effect("acid_grasp", self.player, 30, 0.65, { ["end"] = targets[1].pos }) end
end

function Combat:_electric(rank, scale, combos)
    local range_multiplier=self.run_loadout.form=="toxic" and self.skill_branch=="chain"
        and (1+math.min(.50,self:skill_effect("range"))) or 1
    local reach = 280 * scale * range_multiplier
    if not self:_nearest(reach) then return end
    local previous, visited = self.player, {}
    local count = min(7, Catalog.electric_targets(rank) + self.build:specialization_bonus("electric", "target_bonus"))
    if self.run_loadout.form=="toxic" and self.skill_branch=="chain"
        and self:skill_rank("toxic_chain_signature")>0 then count=1 end
    for _ = 1, count do
        local target, best = nil, reach^2
        for _, enemy in ipairs(self.enemies) do
            local distance = distance_squared(previous, enemy.pos)
            if not visited[enemy.id] and not enemy.captured and enemy.hp > 0 and distance < best then
                target, best = enemy, distance
            end
        end
        if not target then break end
        visited[target.id] = true
        self:hit_enemy(target, damage(rank, 12, 6), "electric")
        self:_effect("electric", previous, 20, 0.35, { ["end"] = target.pos })
        if contains(combos, "conductive_bath") then
            target.slow = 1.2
            self:_effect("conductive_bath", previous, target.r + 25, 0.7, { ["end"] = target.pos })
            self:_field(target.pos, 30, 3, 1, "acid_arc")
        end
        previous = target.pos
    end
    self.cooldowns.electric = 2.6
end

function Combat:_cilia(rank, scale, combos)
    local touched = false
    local reach = (100 + rank * 10) * self.build:specialization_value("cilia", "reach_mult") * scale
    for _, enemy in ipairs(self.enemies) do
        local x, y, distance = V.normal(enemy.pos.x - self.player.x, enemy.pos.y - self.player.y)
        if not enemy.captured and distance <= self:_attack_reach(enemy, reach) and x * math.cos(self.facing) + y * math.sin(self.facing) >= 0.5 then
            self:hit_enemy(enemy, damage(rank, 10, 6), "cilia",nil,"blade")
            touched = true
        end
    end
    if not touched then return end
    self.cooldowns.cilia = 1.4
    local radius = reach
    local finish = offset(self.player, self.facing, radius)
    self:_effect("blades",self.player,reach,.32,{heading=self.facing,power=math.min(8,rank)/8,
        evolved=self.build:evolved("cilia")})
    if contains(combos, "barbed_cilia") then
        self:_effect("barbed_cilia", self.player, radius, 0.8, { ["end"] = finish })
        local spike_rank = self.build:rank("spikes")
        for i = -1, 1 do self:_shot(self.player, offset(point(), self.facing + i * 0.35, 300), damage(spike_rank, 12, 5), false) end
    end
end

function Combat:_pulse(rank, scale, metabolic, combos)
    self.cooldowns.pulse = 3.2 * metabolic
    if contains(combos, "shield_pulse") then
        self:advance_barrier(2)
        self:_effect("shield_pulse", self.player, self:body_radius() * 2.4, 1)
    end
    local radius = (130 + rank * 18) * self.build:specialization_value("pulse", "radius_mult") * scale
    for _, enemy in ipairs(self.enemies) do
        if not self:_is_engulfing(enemy) and distance_squared(self.player, enemy.pos) < self:_attack_reach(enemy, radius)^2 then
            self:hit_enemy(enemy, damage(rank, 12, 8), "pulse")
            local x, y = V.normal(enemy.pos.x - self.player.x, enemy.pos.y - self.player.y)
            local impulse = enemy.impulse or point()
            enemy.impulse = point(impulse.x + x * 100, impulse.y + y * 100)
        end
    end
    self:_effect("pulse", self.player, radius, 0.55)
    if contains(combos, "spike_pulse") then
        self:_effect("spike_pulse", self.player, radius, 0.8)
        local spike_rank = self.build:rank("spikes")
        for i = 0, 7 do self:_shot(self.player, offset(point(), i * TAU / 8, 370), damage(spike_rank, 18, 4), false) end
    end
end

function Combat:clone_positions()
    local result = {}
    local count = self:active_clone_count()
    if not self.class_tree_enabled and (self.cooldowns.colony_swarm_active or 0)>0 then
        count=min(8,count+(Catalog.FORM_SPECIALIZATIONS.colony.ability.extra_clones or 0))
    end
    local action = self.form_action
    for i = 0, count - 1 do
        local angle = self.elapsed * 1.6 + i * TAU / count
        local p = offset(self.player, angle, 105)
        if action.kind == "rally" then
            local a = self:form_ability()
            local t = action.age <= a.approach_time and action.age / a.approach_time
                or max(0, 1 - (action.age - a.approach_time) / a.return_time)
            t = Size.smoothstep(0, 1, t)
            local q = offset(action.pos, angle, 12)
            p = point(p.x + (q.x-p.x)*t, p.y + (q.y-p.y)*t)
        end
        result[#result + 1] = p
    end
    return result
end

function Combat:_attack(dt)
    local build = self.build
    local combos, scale, metabolic = build:active_synergies(), self:ability_scale(), self:cooldown_factor()
    self:_update_chemoreceptor()
    self:vacuole_charge_count()
    self:_bite(combos)
    local rank = build:rank("cilia")
    if rank > 0 and self:_ready("cilia") then self:_cilia(rank, scale, combos) end
    rank = build:rank("enzymes")
    if rank > 0 and self:_ready("enzymes") then
        local target = self:_nearest(230 * scale)
        if target then
            self:_apply_enzymes(target,4 * build:specialization_value("enzymes", "duration_mult"))
            self.cooldowns.enzymes = 2
            self:_effect("enzymes", self.player, target.r, 0.5, { ["end"] = target.pos })
        end
    end
    rank = build:rank("electric")
    if rank > 0 and self:_ready("electric") then self:_electric(rank, scale, combos) end
    if contains(combos, "metabolic_colony") and self:_ready("colony_visual") and self.hp < self.max_hp then
        self.cooldowns.colony_visual = 2
        self:_effect("metabolic_colony", self.player, self:body_radius() * 2.5, 1.4)
    end
    rank = build:rank("tentacle")
    if rank > 0 and self:_ready("tentacle") then self:_tentacle(rank, scale, metabolic, combos) end
    rank = build:rank("acid")
    if rank > 0 then
        local reach = Attack.acid_reach(self,rank)
        for _, enemy in ipairs(self.enemies) do
            if not self:_is_engulfing(enemy) and distance_squared(self.player, enemy.pos) < self:_attack_reach(enemy, reach)^2 then
                Stagger.contact(self,enemy,"toxic",self.player,dt/2)
                self:hit_enemy(enemy, damage(rank, 4, 3) * dt, "acid")
            end
        end
    end
    rank = build:rank("spikes")
    if rank > 0 and self:_ready("spikes") then
        local target = self:_nearest(650,nil,true)
        if target then
            self.cooldowns.spikes = 1.3 * metabolic
            local heading = V.angle(target.pos.x - self.player.x, target.pos.y - self.player.y)
            local count = Attack.volley(self,rank)
            self.spike_heading,self.spike_time=heading,self.elapsed
            for i = 0, count - 1 do
                local angle = heading + (i - (count - 1) / 2) * 0.13
                self:_shot(self.player, offset(point(), angle, 450), damage(rank, 12, 5), false)
            end
        end
    end
    rank = build:rank("pulse")
    if rank > 0 and self:_ready("pulse") then self:_pulse(rank, scale, metabolic, combos) end
    rank = build:rank("infection")
    if rank > 0 and self:_ready("infection") then
        local target = self:_nearest(420 * scale,nil,true)
        if target then
            target.infect = 4.5 * build:specialization_value("infection", "duration_mult")
            self:_effect("infection", self.player, target.r, 0.85, { ["end"] = target.pos })
            self.cooldowns.infection = 1.6 * metabolic
        end
    end
    rank = build:rank("trail")
    if rank > 0 and self:_ready("trail") then
        local duration = build:specialization_value("trail", "duration_mult")
        self.cooldowns.trail = 0.6
        self:_field(self.player, 50 + rank * 6, damage(rank, 5, 3), 3 * duration, "poison")
        if contains(combos, "toxic_colony") then
            for _, p in ipairs(self:clone_positions()) do self:_field(p, 40, damage(rank, 3, 1.5), 2 * duration, "poison") end
            self:_effect("toxic_colony", self.player, 105, 0.65)
        end
    end
    rank = build:rank("division")
    if rank > 0 and self.form_action.kind ~= "rally" then
        for index, p in ipairs(self:clone_positions()) do
            for _, enemy in ipairs(self.enemies) do
                if not self:_is_engulfing(enemy) and distance_squared(p, enemy.pos) < (enemy.r + 18)^2 then
                    Stagger.contact(self,enemy,"colony",p,dt/0.75)
                    self:_synaptic_hit(enemy, damage(rank, 8, 4) * dt, index)
                end
            end
        end
    end
end

function Combat:_shot(pos, vel, amount, hostile, source, name, id)
    if #self.shots >= 200 then return end
    self.shots[#self.shots + 1] = {
        pos = pos, vel = vel, damage = amount, hostile = hostile, life = 2,
        source = source or "spikes", origin = pos, actor_name = name, actor_id = id,
    }
end

local function projectile_hit(shot, enemies)
    for _, enemy in ipairs(enemies) do
        if enemy.hp > 0 and not enemy.captured and distance_squared(shot.pos, enemy.pos) < (enemy.r + 8)^2 then return enemy end
    end
end

function Combat:_update_shots(dt)
    if #self.shots == 0 then return end
    local buckets, wide = {}, {}
    for _, shot in ipairs(self.shots) do
        if not shot.hostile then
            for _, enemy in ipairs(self.enemies) do
                if enemy.r + 8 > 100 then
                    wide[#wide + 1] = enemy
                else
                    local key = math.floor(enemy.pos.y / 100) * 1024 + math.floor(enemy.pos.x / 100)
                    if not buckets[key] then buckets[key] = {} end
                    buckets[key][#buckets[key] + 1] = enemy
                end
            end
            break
        end
    end
    local safe = self:_safe_zone(self.player)
    for i = #self.shots, 1, -1 do
        local shot = self.shots[i]
        shot.life = shot.life - dt
        shot.pos = point(shot.pos.x + shot.vel.x * dt, shot.pos.y + shot.vel.y * dt)
        local hit
        if shot.hostile then
            hit = distance_squared(shot.pos, self.player) < (self:body_radius() * 0.78 + 3)^2
            if hit and self.invuln <= 0 and not safe then
                self:hurt_player(shot.damage, { kind = "projectile", name = shot.actor_name or "Вражеский снаряд", pos = shot.origin, id = shot.actor_id })
                self.invuln = 0.4
            end
        else
            local enemy = projectile_hit(shot, wide)
            local key = math.floor(shot.pos.y / 100) * 1024 + math.floor(shot.pos.x / 100)
            for y = -1, 1 do
                if enemy then break end
                for x = -1, 1 do
                    if enemy then break end
                    local bucket = buckets[key + y * 1024 + x]
                    if bucket then enemy = projectile_hit(shot, bucket) end
                end
            end
            if enemy then
                local dealt=self:hit_enemy(enemy, shot.damage, shot.source)
                if shot.source=="spikes" and dealt>0 then
                    self:_effect("spike_hit",shot.pos,14,.18,{heading=V.angle(shot.vel.x,shot.vel.y)})
                end
                hit = true
            end
        end
        if hit or shot.life <= 0 or not self.world:walkable(shot.pos.x, shot.pos.y) then table.remove(self.shots, i) end
    end
end

function Combat:_field(pos, radius, amount, life, kind, hostile, name, id)
    if not hostile and kind == "poison" and contains(self.build:active_synergies(), "ferment_cloud") then
        amount = amount * 1.25
        if self:_ready("ferment_visual") then
            self.cooldowns.ferment_visual = 1.2
            self:_effect("ferment_cloud", pos, radius * 1.25, 1.2)
        end
    end
    if kind == "spore" then self:_effect("spore_feast", pos, radius, 1.4) end
    if #self.fields >= 80 then table.remove(self.fields, 1) end
    self.fields[#self.fields + 1] = {
        pos = pos, r = radius, damage = amount, life = life, max = life, kind = kind, hostile = hostile,
        source = ({ spore = "infection", mantle = "acid", acid_arc = "electric", rupture = "acid" })[kind] or "trail",
        actor_name = name, actor_id = id,
    }
end

function Combat:_update_fields(dt)
    if #self.fields == 0 then return end
    local ferment = contains(self.build:active_synergies(), "ferment_cloud")
    local fields, pending = self.fields, {}
    local safe = self:_safe_zone(self.player)
    -- A mantle pulse may append a field while an enemy field hurts the player.
    -- Keep original references so a capacity eviction cannot shift loop indices.
    for i = 1, #fields do pending[i] = fields[i] end
    -- Один противник не суммирует урон собственных перекрывающихся облаков.
    -- Независимые источники и старые поля без идентификатора сохраняют прежнее поведение.
    local strongest = {}
    local function covers_player(field)
        return distance_squared(field.pos, self.player) < (field.r + self:body_radius() * 0.65)^2
    end
    if not safe then
        for i = #pending, 1, -1 do
            local field = pending[i]
            local id = field.actor_id
            if field.hostile and id and id ~= 0 and covers_player(field) then
                if not strongest[id] or field.damage > strongest[id].damage then strongest[id] = field end
            end
        end
    end
    -- На поздних стадиях несколько независимых облаков не должны мгновенно
    -- растворять крупный организм. Одиночное поле сохраняет полный урон;
    -- перекрытие добавляет не более 50% от сильнейшего воздействия.
    -- Масштаб одинаков для всех форм, до их штатных защит.
    local hostile_scale = 1
    if self.stage_index >= 4 and not safe then
        local total, peak = 0, 0
        for i = #pending, 1, -1 do
            local field = pending[i]
            local id = field.actor_id
            if field.hostile and covers_player(field) and (not id or id == 0 or strongest[id] == field) then
                local amount = field.damage * min(dt, max(0, field.life))
                total, peak = total + amount, max(peak, amount)
            end
        end
        if total > 0 then hostile_scale = min(1, peak * 1.5 / total) end
    end
    local player_hits = {}
    for i = #pending, 1, -1 do
        local field = pending[i]
        local active_dt = min(dt, max(0, field.life))
        field.life = field.life - dt
        if field.hostile then
            local id = field.actor_id
            if not safe and covers_player(field) and (not id or id == 0 or strongest[id] == field) then
                local amount = field.damage * dt
                if self.stage_index >= 4 then amount = field.damage * active_dt * hostile_scale end
                if amount > 0 then self:hurt_player(amount, {
                    kind = "toxin", name = field.actor_name or (field.kind == "enemy_spore" and "Вражеские споры" or "Ядовитое облако"),
                    pos = field.pos, id = field.actor_id,
                }) end
            end
        elseif active_dt > 0 then
            for _, enemy in ipairs(self.enemies) do
                if enemy.hp > 0 and not enemy.captured and distance_squared(field.pos, enemy.pos) < (field.r + enemy.r * 0.5)^2 then
                    local amount = field.damage * active_dt
                    local effective = amount * self.build:power(field.source)
                    local previous = player_hits[enemy]
                    if not previous or effective > previous.effective then
                        player_hits[enemy] = { amount = amount, effective = effective, source = field.source }
                    end
                    if field.kind == "rupture" then
                        local strength=min(.40,max(0,field.rupture_strength or .15))
                        enemy.rupture_strength=max((enemy.rupture_slow or 0)>0 and (enemy.rupture_strength or .15) or 0,strength)
                        enemy.rupture_slow=max(enemy.rupture_slow or 0,Catalog.FORM_SPECIALIZATIONS.toxic.ability.slow_duration)
                    end
                    if ferment then self:_apply_enzymes(enemy,2) end
                end
            end
        end
    end
    -- Все поля игрока имеют один источник: только сильнейшее воздействие за такт.
    -- Порядок врагов сохраняется для воспроизводимости симуляции.
    for _, enemy in ipairs(self.enemies) do
        local hit = player_hits[enemy]
        if hit then self:hit_enemy(enemy, hit.amount, hit.source) end
    end
    for i = #fields, 1, -1 do if fields[i].life <= 0 then table.remove(fields, i) end end
end

return Combat
