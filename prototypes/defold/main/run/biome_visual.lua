-- Визуальный профиль существующих условий мира. Не меняет симуляцию.
local M={}
local profiles={
    [0]={kelp_stretch=1.34,coral_stretch=.92,growth=1.16,wind=.65,frequency=.80,pulse=1.25,light=.94,scatter=1.32,viscosity=0},
    [1]={kelp_stretch=1.12,coral_stretch=.78,growth=.94,wind=.40,frequency=.48,pulse=.80,light=.86,scatter=.78,viscosity=1},
    [2]={kelp_stretch=1.24,coral_stretch=1.04,growth=1.03,wind=.76,frequency=1.05,pulse=1.80,light=1.00,scatter=1.00,viscosity=0},
}
function M.profile(condition) return profiles[condition] or profiles[0] end
function M.test()
    local a,b,c=M.profile(0),M.profile(1),M.profile(2)
    assert(a.growth>b.growth and a.scatter>c.scatter and b.wind<c.wind
        and b.frequency<a.frequency and c.pulse>a.pulse,"Distinct environmental visual profiles")
    for i=0,2 do
        local p=M.profile(i)
        assert(p.light>=.8 and p.light<=1 and p.wind>=0 and p.wind<=2
            and p.growth>=.8 and p.growth<=1.2 and p.frequency>0 and p.frequency<=2
            and p.kelp_stretch>=1.12 and p.kelp_stretch<=1.34
            and p.coral_stretch>=.78 and p.coral_stretch<=1.04)
    end
end
return M
