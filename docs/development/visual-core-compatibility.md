# Интеграция Defold Visual Core — Microgen

**Проект:** Defold 1.14.1, Android ARM64, 60 FPS.  
**Зависимость:** `Magral/Defold-Visual-Core`, commit `6871883c623aa29a0fac904751778e8d479629c2`.

## Подключённые компоненты

- `visual_core.jelly_motion` — общий детерминированный spring motion; `main/jelly_motion.lua` остаётся тонким compatibility entry point для прежних импортов.
- `visual_core.organic_motion` — общие дыхание, реакция на урон и траектория поглощения. Специализированная анатомия и tissue shader остаются в Microgen.
- `visual_core.gui_pool` — общий runtime-пул для стен, грунта, landmark-объектов, организмов, фрагментов, эффектов и подписей.
- `visual_core.dynamic_texture` — единый контролируемый upload исследуемой карты.
- `visual_core.screen_layout` — общий расчёт safe bounds и вписывания адаптивного интерфейса.

## Что остаётся проектным

В Microgen остаются уникальные правила симуляции, геном, анатомия, `tissue.fp`, тканевая деформация, океан, боевые телеграфы, визуальные атласы, карта 52×38 клеток и её fog-of-war. Общая библиотека не подменяет эти системы и не меняет игровой баланс.

## CI и ограничения выпуска

Bob 1.14.1 сначала выполняет `resolve` отдельно для Android ARM64 и Linux runtime, затем компилирует соответствующую цель. Это исключает уже выявленную ошибку `Missing libraries folder`. Android preview workflow сохраняет только внутренние артефакты CI; в рамках интеграции не создаются публичные APK, AAB или релизы.

Приёмка: Lua/syntax checks, Android ARM64 archive, signed preview build, Linux runtime smoke, 20 PNG (5 сцен × 4 профиля) и сравнение с визуальным baseline. Физический FPS на Poco X8 Pro не считается подтверждённым до отдельного теста на устройстве.
