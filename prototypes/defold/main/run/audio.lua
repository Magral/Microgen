local Audio = {}
Audio.__index = Audio

local VOICE_CAP = 6
local GLOBAL_INTERVAL = 0.4
local PRIORITY = {"miniboss", "danger", "hurt", "level_up", "organ", "heal", "reward", "nest", "biome"}
local MENU_CUE = {level_up = true, organ = true, heal = true, reward = true, reward_rare = true}
local WEIGHT = {melee=5,attack_warning=100,miniboss=90,danger=80,hurt=70,level_up=60,organ=50,heal=40,reward=30,nest=20,biome=10,absorb=1}
local PENDING_KIND = {}
for _, kind in ipairs(PRIORITY) do PENDING_KIND[kind] = true end
local CUE = {
    melee = "/audio#melee",
    miniboss = "/audio#miniboss",
    danger = "/audio#danger",
    hurt = "/audio#hurt",
    hurt_projectile = "/audio#hurt_projectile",
    hurt_toxin = "/audio#hurt_toxin",
    attack_warning = "/audio#attack_warning",
    level_up = "/audio#level_up",
    organ = "/audio#organ",
    heal = "/audio#heal",
    nest = "/audio#nest",
    biome = "/audio#biome",
    reward = "/audio#reward",
    reward_rare = "/audio#reward_rare",
    absorb = "/audio#absorb",
    movement = "/audio#movement",
}
local INTERVAL = {
    melee = .19,
    warning = 1.4, attack_warning = 0.85, hurt = 0.85, reward = 1.2, absorb = 0.65,
    level_up = 0.6, organ = 0.6, heal = 0.7, nest = 1.0, biome = 3.0,
}
-- Компенсируем измеренную разницу RMS исходных PCM без изменения файлов.
local CLIP_GAIN = {hurt_projectile=.21, hurt_toxin=.28}
local ABSORB_SPEED={.96,1.02,1.06}
local GAIN = {
    melee = .31,
    warning = .28, attack_warning = .38, hurt = .35, reward = .22, absorb = .16,
    level_up = .34, organ = .29, heal = .29, nest = .32, biome = .25,
}

function Audio.new(backend)
    backend = backend or {play=sound.play,stop=sound.stop,pause=sound.pause,post=msg.post}
    local mixer = setmetatable({
        backend=backend, clock = -1, last_global = -100, last = {}, pending = {}, voices = {},
        paused = false, movement_gain = 0, sent_gain = 0, sent_rate = 0,
        absorb_serial=0, duck_until=0,
    }, Audio)
    for i = 1, VOICE_CAP do mixer.voices[i] = {} end
    mixer.on_sound_finished = function(_, _, message)
        for _, voice in ipairs(mixer.voices) do
            if voice.id == message.play_id then
                voice.id = nil
                return
            end
        end
    end
    return mixer
end

local function stop_movement(self)
    if self.sent_gain > 0 then
        self.backend.post("/audio#movement_driver", "movement_sound", {gain = 0})
        self.sent_gain = 0
    end
end

local function stop_sounds(self)
    for _, voice in ipairs(self.voices) do
        if voice.id then
            self.backend.stop(voice.url, {play_id = voice.id})
            voice.id = nil
        end
    end
    stop_movement(self)
    self.paused, self.movement_gain = false, 0
    self.duck_until=0
    for kind in pairs(self.pending) do self.pending[kind] = nil end
end

function Audio:stop()
    stop_sounds(self)
    self.clock, self.elapsed, self.run_id, self.last_global = -1, nil, nil, -100
    self.absorb_serial=0
    for kind in pairs(self.last) do self.last[kind] = nil end
end

local function set_paused(self, paused)
    if paused == self.paused then return end
    for kind, url in pairs(CUE) do
        if not MENU_CUE[kind] then self.backend.pause(url, paused) end
    end
    if paused then
        stop_movement(self)
        self.movement_gain=0
    end
    self.paused = paused
end

local function update_movement(self, sim, dt)
    local velocity = sim.player_velocity
    local speed = math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y)
    local target = speed > 3 and 0.24 * math.min(speed / 110, 1) or 0
    if self.clock<self.duck_until then target=target*.50 end
    local gain = self.movement_gain + (target - self.movement_gain) * (1 - math.exp(-dt * 8))
    self.movement_gain = gain
    if gain < 0.002 and target == 0 then
        stop_movement(self)
        return
    end
    local rate = math.max(0.72, math.min(1.25, 1.07 - sim:body_radius() * 0.003 + speed * 0.001))
    if self.sent_gain == 0 or math.abs(gain - self.sent_gain) >= 0.001 or math.abs(rate - self.sent_rate) >= 0.005 then
        self.backend.post("/audio#movement_driver", "movement_sound", {gain = gain, rate = rate})
        self.sent_gain, self.sent_rate = gain, rate
    end
end

local function play(self, kind, now, event)
    local group = (kind == "miniboss" or kind == "danger") and "warning" or kind
    if not event.note and now - (self.last[group] or -100) < INTERVAL[group] then return false end
    local clip = kind
    if kind == "reward" and (event.tier or 1) >= 2 then
        clip = "reward_rare"
    elseif kind=="hurt" then
        if event.source=="projectile" then clip="hurt_projectile"
        elseif event.source=="toxin" then clip="hurt_toxin" end
    end

    local weight=WEIGHT[kind]
    local chosen
    for _, voice in ipairs(self.voices) do
        if not voice.id then chosen=voice;break end
        if not chosen or voice.weight<chosen.weight or
            (voice.weight==chosen.weight and voice.started<chosen.started) then chosen=voice end
    end
    -- Слабый эффект не обрывает уже звучащий телеграф или важную награду.
    if chosen.id and chosen.weight>weight then return false end
    if chosen.id then self.backend.stop(chosen.url, {play_id = chosen.id}) end
    chosen.url, chosen.started, chosen.weight = CUE[clip], now, weight
    local speed=1
    if event.note then speed=2^((event.note-12)/12)
    elseif kind=="melee" then
        speed=event.source=="blade" and 1.24 or (event.source=="ram" and .76 or .96)
    elseif kind=="absorb" then
        self.absorb_serial=self.absorb_serial%#ABSORB_SPEED+1
        speed=ABSORB_SPEED[self.absorb_serial]
    elseif clip=="reward_rare" then speed=(event.tier or 1)>=3 and .94 or 1.04 end
    chosen.id = self.backend.play(chosen.url, {gain = CLIP_GAIN[clip] or GAIN[group],speed=speed}, self.on_sound_finished)
    if kind=="attack_warning" or kind=="miniboss" or kind=="danger" then
        self.duck_until=math.max(self.duck_until,now+.65)
    end
    self.last[group]=now
    if kind~="melee" then self.last_global=now end
    return true
end

-- Мелодия раскрытия использует штатный лимит голосов и меню-канал.
function Audio:cyst_note(semitones)
    return play(self,"reward",self.clock,{note=semitones})
end

-- Read each frame's feedback after simulation, before the caller discards it.
function Audio:consume(sim, enabled, paused, dt)
    if sim.run_id ~= self.run_id or (self.elapsed and sim.elapsed < self.elapsed) then self:stop() end
    local movement_dt = self.elapsed and math.min(sim.elapsed - self.elapsed, 0.1) or 0.016
    local now = math.max(self.clock, 0) + dt
    self.clock, self.elapsed, self.run_id = now, sim.elapsed, sim.run_id
    if not enabled then
        stop_sounds(self)
        return
    end

    local absorb, attack_warning, melee
    for _, event in ipairs(sim.feedback) do
        local kind = event.kind
        if PENDING_KIND[kind] then
            local prior=self.pending[kind]
            -- При серии попаданий не заменяем сильный сигнал слабым.
            if not prior or (kind=="hurt" and (event.amount or 0)>=(prior.event.amount or 0))
                or (kind=="reward" and (event.tier or 1)>=(prior.event.tier or 1))
                or (kind~="hurt" and kind~="reward") then
                self.pending[kind] = {event = event, time = now}
            end
        elseif kind == "attack_warning" then attack_warning = event
        elseif kind=="hit" and event.source and event.source~="" then
            if not melee or event.amount>melee.amount then melee=event end
        elseif kind == "absorb" then absorb = event end
    end
    set_paused(self, not not (paused or sim.paused))
    if not self.paused then
        update_movement(self, sim, movement_dt)
        -- Сигнал должен прозвучать до атаки, поэтому в очередь его не ставим.
        if attack_warning and play(self, "attack_warning", now, attack_warning) then return end
    end
    for _, kind in ipairs(PRIORITY) do
        local pending = self.pending[kind]
        if pending and now - pending.time > 1.5 then self.pending[kind] = nil end
    end
    if melee and not self.paused then play(self,"melee",now,melee) end
    if now - self.last_global < GLOBAL_INTERVAL - 0.000001 then return end
    for _, kind in ipairs(PRIORITY) do
        local pending = self.pending[kind]
        if pending and (not self.paused or MENU_CUE[kind]) and play(self, kind, now, pending.event) then
            self.pending[kind] = nil
            if kind == "miniboss" then self.pending.danger = nil end
            return
        end
    end
    if absorb and not self.paused then play(self, "absorb", now, absorb) end
end

return Audio
