local M = {}

function M.safe_bounds(window_width, window_height, scene_width, scene_height, area, margin_x, margin_y)
    margin_x = margin_x or 0
    margin_y = margin_y or 0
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

return M
