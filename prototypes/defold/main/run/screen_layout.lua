local M = {}

local function safe_bounds(window_width, window_height, scene_width, scene_height, area, margin_x, margin_y)
    margin_x = margin_x or 42
    margin_y = margin_y or 33
    if not area or window_width <= 0 or window_height <= 0
        or scene_width <= 0 or scene_height <= 0 then
        return margin_x, scene_width - margin_x, scene_height - margin_y, margin_y
    end

    -- Координаты GUI могут растягиваться независимо по осям. Переводим
    -- экранные отступы в координаты сцены с соответствующим масштабом оси.
    local scale_x = window_width / scene_width
    local scale_y = window_height / scene_height
    local left = margin_x + math.max(0, area.inset_left or 0) / scale_x
    local right = scene_width - margin_x - math.max(0, area.inset_right or 0) / scale_x
    local top = scene_height - margin_y - math.max(0, area.inset_top or 0) / scale_y
    local bottom = margin_y + math.max(0, area.inset_bottom or 0) / scale_y

    if right < left then left, right = scene_width / 2, scene_width / 2 end
    if top < bottom then bottom, top = scene_height / 2, scene_height / 2 end
    return left, right, top, bottom
end

M.safe_bounds = safe_bounds

-- Дополнительная область фона за пределами вписанной логической сцены.
-- Не растягивает GUI, организмы или координаты мира.
function M.cover_size(scene_width,scene_height,window_width,window_height)
    if window_width<=0 or window_height<=0 or scene_width<=0 or scene_height<=0 then
        return scene_width,scene_height
    end
    local fit=math.min(window_width/scene_width,window_height/scene_height)
    return math.max(scene_width,window_width/fit),math.max(scene_height,window_height/fit)
end



-- Слот между паузой и верхними кнопками. При экстремальных отступах скрываем
-- его вместо наложения на карту, организм, награду или системную область.
function M.ability_slot(left,right,top,bottom)
    if right-left < 600 or top-bottom < 530 then return nil end
    return right-144,bottom+174,288,118
end

-- Защитная способность располагается слева, атакующая способность формы — справа.
function M.defensive_slot(left,right,top,bottom)
    if right-left < 600 or top-bottom < 530 then return nil end
    return left+144,bottom+174,288,118
end

function M.test()
    local function near(actual, expected)
        assert(math.abs(actual - expected) < 0.001,
            ("screen layout mismatch: %.4f ~= %.4f"):format(actual, expected))
    end

    local left, right, top, bottom = safe_bounds(1230, 540, 2460, 1080,
        {inset_left=24,inset_right=36,inset_top=20,inset_bottom=16})
    near(left, 90)
    near(right, 2346)
    near(top, 1007)
    near(bottom, 65)

    -- Wide landscape: horizontal and vertical pixel scales differ.
    left, right, top, bottom = safe_bounds(2800, 1080, 2460, 1080,
        {inset_left=40,inset_right=60,inset_top=24,inset_bottom=16})
    near(left, 42 + 40 / (2800 / 2460))
    near(right, 2418 - 60 / (2800 / 2460))
    near(top, 1023)
    near(bottom, 49)

    -- Taller landscape: vertical inset conversion must not reuse X scale.
    left, right, top, bottom = safe_bounds(2400, 1200, 2460, 1080,
        {inset_left=30,inset_right=40,inset_top=44,inset_bottom=22})
    near(left, 42 + 30 / (2400 / 2460))
    near(right, 2418 - 40 / (2400 / 2460))
    near(top, 1047 - 44 / (1200 / 1080))
    near(bottom, 33 + 22 / (1200 / 1080))

    -- Narrow landscape: horizontal inset conversion uses the narrower X scale.
    left, right, top, bottom = safe_bounds(1920, 1080, 2460, 1080,
        {inset_left=32,inset_right=48,inset_top=18,inset_bottom=12})
    near(left, 42 + 32 / (1920 / 2460))
    near(right, 2418 - 48 / (1920 / 2460))
    near(top, 1029)
    near(bottom, 45)

    -- Insets that consume the available area collapse safely to its center.
    left, right, top, bottom = safe_bounds(1230, 540, 2460, 1080,
        {inset_left=700,inset_right=700,inset_top=400,inset_bottom=400})
    near(left, 1230)
    near(right, 1230)
    near(top, 540)
    near(bottom, 540)

    -- Missing platform safe-area data keeps the ordinary scene margins.
    left, right, top, bottom = safe_bounds(1230, 540, 2460, 1080, nil)
    near(left, 42)
    near(right, 2418)
    near(top, 1047)
    near(bottom, 33)

    -- Фон покрывает фактическое окно, сохраняя исходный масштаб мира.
    local cover_w,cover_h=M.cover_size(2460,1080,2460,1080)
    near(cover_w,2460); near(cover_h,1080)
    cover_w,cover_h=M.cover_size(2460,1080,2800,1080)
    near(cover_w,2800); near(cover_h,1080)
    cover_w,cover_h=M.cover_size(2460,1080,2400,1200)
    near(cover_w,2460); near(cover_h,1230)
    cover_w,cover_h=M.cover_size(2460,1080,2000,1080)
    near(cover_w,2460); near(cover_h,1328.4)
    cover_w,cover_h=M.cover_size(2460,1080,0,0)
    near(cover_w,2460); near(cover_h,1080)

    local x,y,w,h = M.ability_slot(90,2346,1007,65)
    assert(x+w/2<=2346 and y-h/2>65+85 and y+h/2<1007-291,"Attack ability slot overlaps HUD")
    local dx,dy,dw,dh = M.defensive_slot(90,2346,1007,65)
    assert(dx-dw/2>=90 and dy-dh/2>65+85 and dy+dh/2<1007-291,
        "Defensive ability slot must stay on the left inside the safe area")
    assert(not M.ability_slot(1230,1230,540,540),"Collapsed area must hide ability")
    assert(not M.defensive_slot(1230,1230,540,540),"Collapsed area must hide defensive ability")
    return true
end

return M
