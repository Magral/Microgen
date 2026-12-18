-- Асинхронный тест реального аудиобэкенда Defold; не меняет профиль.
local Audio=require "main.run.audio"
local M={}
local CUES={
    {"hit","melee","fist"},
    {"miniboss","miniboss"},{"danger","danger"},{"attack_warning","attack_warning"},
    {"hurt","hurt","collision"},{"hurt","hurt_projectile","projectile"},
    {"hurt","hurt_toxin","toxin"},{"level_up","level_up"},{"organ","organ"},
    {"heal","heal"},{"reward","reward",nil,1},{"reward","reward_rare",nil,3},
    {"nest","nest"},{"biome","biome"},{"absorb","absorb"},
}

function M.new()
    local state={index=1,elapsed=0,wait=0,started=false,finished=0,played=0,posts=0,
        sim={run_id="native-audio-fixture",elapsed=0,player_velocity={x=0,y=0},
            body_radius=function() return 34 end,feedback={}}}
    local backend={
        play=function(url,options,callback)
            assert(url=="/audio#"..CUES[state.index][2],"Native audio route mismatch")
            state.played=state.played+1
            local id=sound.play(url,options,function(self,message_id,message,sender)
                callback(self,message_id,message,sender)
                if message_id==hash("sound_done") then
                    assert(message.play_id==state.play_id,"Unexpected native audio completion")
                    state.finished=state.finished+1
                    state.completed=true
                end
            end)
            assert(id~=nil,"Native audio did not return play id")
            state.play_id=id
            return id
        end,
        stop=sound.stop,pause=sound.pause,
        post=function(url,kind,data)
            if data.gain>0 then state.movement_started=true
            elseif state.movement_started then state.movement_stopped=true end
            state.posts=state.posts+1
            msg.post(url,kind,data)
        end,
    }
    state.audio=Audio.new(backend)
    return state
end

function M.step(state,dt)
    local sim=state.sim
    dt=math.min(dt,.1)
    state.elapsed=state.elapsed+dt
    sim.elapsed=sim.elapsed+dt
    sim.feedback={}
    if state.index<=#CUES then
        local cue=CUES[state.index]
        if not state.started then
            -- Каждому клипу свой тестовый запуск: интервал повтора не влияет
            -- на проверку доставки и sound_done, их проверяет audio_smoke.
            sim.run_id="native-audio-fixture-"..state.index
            sim.feedback={{kind=cue[1],source=cue[3],tier=cue[4],amount=8}}
            state.started=true
            state.wait=0
            state.completed=false
        end
        state.audio:consume(sim,true,false,dt)
        state.wait=state.wait+dt
        assert(state.wait<5,"Native sound_done timeout: "..cue[2])
        if state.completed then
            for _,voice in ipairs(state.audio.voices) do
                assert(not voice.id,"Native callback must free the voice")
            end
            print("MICROGEN MG16 NATIVE CUE READY clip="..cue[2])
            state.index=state.index+1
            state.started=false
        end
        return false
    end
    state.movement_time=(state.movement_time or 0)+dt
    sim.player_velocity.x=state.movement_time<.5 and 110 or 0
    state.audio:consume(sim,true,state.movement_time>=.5,dt)
    if state.movement_time<.8 then return false end
    assert(state.finished==#CUES and state.played==#CUES and state.movement_started and state.movement_stopped)
    state.audio:stop()
    print("MICROGEN MG16 NATIVE AUDIO READY clips=15 completion=15 movement=1")
    return true
end

return M
