local Reveal=require "main.run.cyst_reveal"
local Simulation=require "main.run.simulation"
local Audio=require "main.run.audio"

return function(app,has_text)
    local audio,enabled,focused,last=app.audio,app.audio_enabled,app.focused,app.last_reveal
    local notes={}
    app.audio=Audio.new({play=function(url,options)
        assert(url=="/audio#reward")
        notes[#notes+1]=options.speed
        return #notes
    end,stop=function() end})
    app.focused=true
    local sim=Simulation.new(147)
    for _,cyst in ipairs(sim.cysts) do assert(cyst.r==29) end
    for tier=1,3 do
        sim.cysts,sim.feedback={},{}
        sim:_spawn_cyst({x=sim.player.x,y=sim.player.y},tier,"neutral"..tier)
        sim:_update_cysts(1)
        assert(sim.reward_queue[tier].tier==tier and sim.feedback[1].kind=="absorb")
        local entry=app.sim.reward_queue[1]
        entry.token,entry.tier="opening"..tier,tier
        app.sim.reward_options={}
        local options=app.sim:prepare_reward()
        app.audio_enabled=tier~=2
        notes={}
        app:reward()
        Reveal.update(app,.9)
        assert(not has_text("симбионт") and not has_text("Легендарная") and #notes==0)
        assert(#app.reveal.petals==6 and not gui.is_enabled(app.reveal.closed))
        assert(gui.is_enabled(app.reveal.petals[1]) and gui.get_color(app.reveal.petals[1]).w>0)
        assert(gui.is_enabled(app.reveal.particles[1]) and not gui.is_enabled(app.reveal.star))
        for _,petal in ipairs(app.reveal.petals) do assert(gui.is_enabled(petal)) end
        assert(not gui.is_enabled(app.reveal.rays[1]))
        if tier==1 then
            app:reward(true)
        else
            for i=1,24 do Reveal.update(app,.05) end
            assert(has_text("Светящийся симбионт") and #notes==(tier==2 and 0 or 7))
            for _,node in ipairs(app.reveal.petals) do assert(not gui.is_enabled(node)) end
            assert(gui.is_enabled(app.reveal.halo) and gui.is_enabled(app.reveal.wave))
            if tier==3 then assert(notes[1]==.5 and notes[7]==2) end
            Reveal.update(app,1.2)
        end
        assert(app.screen=="reward" and app.sim.reward_options==options and app.sim.reward_queue[1]==entry)
    end
    app.audio,app.audio_enabled,app.focused,app.last_reveal=audio,enabled,focused,last
    print("MICROGEN MG35 READY")
end
