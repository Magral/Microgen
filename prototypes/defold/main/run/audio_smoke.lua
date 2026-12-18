local Audio=require "main.run.audio"
local M={}

function M.run()
    local calls,stopped,posts,pauses={}, {}, {}, {}
    local backend={
        play=function(url,options,callback)
            local id=#calls+1
            calls[id]={url=url,gain=options.gain,speed=options.speed,callback=callback}
            return id
        end,
        stop=function(url,options) stopped[#stopped+1]={url=url,id=options.play_id} end,
        pause=function(url,paused) pauses[url]=paused end,
        post=function(url,kind,data) posts[#posts+1]={url=url,gain=data.gain} end,
    }
    local audio=Audio.new(backend)
    local sim={run_id="audio-fixture",elapsed=0,player_velocity={x=110,y=0},
        body_radius=function() return 34 end,feedback={}}
    local function step(dt,events,paused,enabled)
        sim.elapsed=sim.elapsed+dt
        sim.feedback=events or {}
        audio:consume(sim,enabled~=false,paused,dt)
    end
    step(.1,{{kind="hurt",source="projectile",amount=8},{kind="hurt",source="toxin",amount=1}})
    assert(calls[1].url=="/audio#hurt_projectile" and calls[1].gain==.21)
    step(.1,{{kind="hurt",source="toxin",amount=3}})
    assert(#calls==1,"Shared damage cooldown must suppress a burst")
    step(.9,{{kind="hurt",source="toxin",amount=3}})
    assert(calls[2].url=="/audio#hurt_toxin" and calls[2].gain==.28)
    step(.9,{{kind="hurt",source="collision",amount=5}})
    assert(calls[3].url=="/audio#hurt" and calls[3].gain==.35)
    step(.5,{{kind="reward",tier=3}})
    assert(calls[4].url=="/audio#reward_rare")
    step(.5,{{kind="absorb"}})
    step(.8,{{kind="absorb"}})
    assert(#calls==6)
    step(.1,{{kind="attack_warning"}})
    assert(#calls==7 and calls[7].url=="/audio#attack_warning" and stopped[1].url=="/audio#absorb",
        "Immediate warning must replace the lowest-priority voice")
    step(.8,{{kind="biome"}})
    step(.7,{{kind="biome"}})
    -- At most one remaining absorb can be replaced; biome cannot evict itself or warnings below its priority.
    assert(#calls<=9 and #audio.voices==6)
    for _,entry in ipairs(stopped) do assert(entry.url~="/audio#attack_warning") end
    assert(#posts>0)
    step(.1,{},true)
    assert(posts[#posts].gain==0 and pauses["/audio#hurt_projectile"] and pauses["/audio#hurt_toxin"])
    step(.5,{{kind="level_up"}},true)
    assert(calls[#calls].url=="/audio#level_up")
    step(.1,{},false,false)
    for _,voice in ipairs(audio.voices) do assert(not voice.id) end
    audio:stop()
    assert(audio.clock==-1 and not next(audio.pending))
    local before=#calls
    step(.1,{{kind="reward",tier=3},{kind="reward",tier=1}},true)
    assert(#calls==before+1 and calls[#calls].url=="/audio#reward_rare",
        "Rare reward must survive coalescing and play in the menu")
    assert(not pauses["/audio#reward_rare"] and not pauses["/audio#reward"])
    local id=#calls
    calls[id].callback(nil,nil,{play_id=id})
    for _,voice in ipairs(audio.voices) do assert(voice.id~=id,"Completion must release the voice") end
    step(.1,{},false,false)
    assert(not next(audio.pending))
    -- Новый изолированный проход: важные сигналы не изменяют высоту тона,
    -- тихое поглощение разнообразнее; движение приглушается и восстанавливается.
    audio:stop()
    for _=1,20 do step(.1) end
    local normal=audio.movement_gain
    step(.1,{{kind="absorb"}});local first=calls[#calls].speed
    step(.8,{{kind="absorb"}});local second=calls[#calls].speed
    assert(first==.96 and second==1.02,"Absorption variants must be bounded and deterministic")
    step(.1,{{kind="attack_warning"}})
    assert(calls[#calls].url=="/audio#attack_warning" and calls[#calls].speed==1)
    for _=1,4 do step(.1) end
    assert(audio.movement_gain<normal*.8 and audio.movement_gain>normal*.4,"Warning must duck movement")
    for _=1,20 do step(.1) end
    assert(audio.movement_gain>normal*.95,"Movement must recover after warning")
    step(.5,{{kind="reward",tier=3}},true)
    assert(calls[#calls].url=="/audio#reward_rare" and calls[#calls].speed==.94)
    audio:stop()
    assert(audio.duck_until==0 and audio.absorb_serial==0 and #audio.voices==6)
    local n=#calls
    local contacts={{kind="hit",amount=6,source="blade"},{kind="hit",amount=15,source="ram"}}
    step(.1,contacts)
    step(.05,contacts)
    step(.3,contacts,true)
    step(.3,contacts,false,false)
    assert(#calls==n+1 and calls[n+1].url=="/audio#melee" and calls[n+1].speed==.76)
    print("MICROGEN MG29 AUDIO POLISH READY variants=3 legendary=1 duck=1 recovery=1")
    print("MICROGEN MG16 AUDIO MIX READY variants=3 voices=6 priority=1 pause=1")
    print("MICROGEN MG16 AUDIO GAIN READY variants=3 reward_menu=1 completion=1")
end

return M
