#!/usr/bin/env bash
# Экраны развития в стандартном и широком форматах.
set -euo pipefail
script="$(realpath "$0")"
binary="$(realpath "$1")"
out="$(realpath -m "$2")"
mkdir -p "$out"
cd "$(dirname "$binary")"
pid=
cleanup() {
    if [[ -n "$pid" ]]; then kill -KILL "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=; fi
}
trap cleanup EXIT
scenes=(research-standard research-wide body_menu-standard body_menu-wide)
if [[ "${3:-}" == contour ]]; then
    scenes=(colony-standard predator-standard toxic-standard colony-wide colony-narrow field_pause-standard)
elif [[ "${3:-}" == mg45 ]]; then
    scenes=(field_pause-standard field_route-standard field_combat-wide field_collection-standard field_synergy-wide field_route-taller field_combat-narrow)
elif [[ "${3:-}" == mg36 ]]; then
    scenes=(arm_low-standard arm_high-standard arm_windup-standard arm_return-standard spike_low-wide spike_high-wide spike_contact-wide bite_open-standard bite_closed-standard melee_low-standard melee_high-standard melee_evolved-standard melee_fist-narrow melee_ram-wide field_pause-standard)
elif [[ "${3:-}" == mg35 ]]; then
    scenes=(cyst_wait-standard cyst_break-standard cyst_rare-standard cyst_epic-wide cyst_legend_peak-wide cyst_legend-wide morphotypes-wide boss_trophy-standard)
elif [[ "${3:-}" == mg34 ]]; then
    scenes=(boss_weak-standard boss_stun-wide)
elif [[ "${3:-}" == mg33 ]]; then
    scenes=(burst_predator-standard burst_toxic-wide burst_colony-standard)
elif [[ "${3:-}" == mg81 ]]; then
    scenes=(skills_common-standard skills_branch-standard skills_branch-wide skills_chain-taller skills_chain-narrow field_pause-standard body_menu-standard body_menu-narrow research-standard research-wide upgrades-standard run-standard cyst_legend-wide boss_trophy-standard)
    # Каждый кадр независим: сохраняем успешные PNG и логи даже при сбое одного экрана.
    failed=0
    for name in "${scenes[@]}"; do
        if ! bash "$script" "$binary" "$out" single "$name"; then failed=1; fi
    done
    exit "$failed"
elif [[ "${3:-}" == single ]]; then
    scenes=("$4")
elif [[ "${3:-}" == mg32 ]]; then
    scenes=(research-standard research-wide stats-standard stats-wide upgrades-standard upgrades-wide)
fi
for name in "${scenes[@]}"; do
        scene="${name%-*}"
        profile="${name##*-}"
        form=predator
        case "$scene" in
            predator|toxic|colony) form="$scene"; scene=organism ;;
        esac
        width=2460
        if [[ "$profile" == wide ]]; then width=2800; fi
        height=1080
        if [[ "$profile" == taller ]]; then width=2400; height=1200; fi
        if [[ "$profile" == narrow ]]; then width=2000; fi
        log="$out/$name.log"
        mkdir -p "$out/home-$name"
        HOME="$out/home-$name" ALSOFT_DRIVERS=null "$binary" --graphics-adapter=opengl \
            --config=display.window_width="$width" --config=display.window_height="$height" \
            --config=microgen.capture_form="$form" --config=microgen.visual_capture=1 --config=microgen.visual_capture_scene="$scene" > "$log" 2>&1 &
        pid=$!
        marker="MICROGEN VISUAL CAPTURE READY scene=${scene}([[:space:]]|$)"
        for attempt in {1..120}; do
            kill -0 "$pid"
            if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
            if grep -Eq "$marker" "$log"; then break; fi
            sleep .25
        done
        grep -Eq "$marker" "$log"
        if [[ "$scene" == organism ]]; then grep -Fq "MICROGEN PLAYER CONTOUR form=$form" "$log"; fi
        id=$(xdotool search --onlyvisible --name '^Microgen Defold$' | head -n 1)
        xdotool windowsize --sync "$id" "$width" "$height"
        sleep 2
        kill -0 "$pid"
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
        eval "$(xdotool getwindowgeometry --shell "$id")"
        test "$WIDTH" -eq "$width"
        test "$HEIGHT" -eq "$height"
        scrot "$out/root.png"
        convert "$out/root.png" -crop "${WIDTH}x${HEIGHT}+${X}+${Y}" +repage "$out/$name.png"
        rm "$out/root.png"
        test "$(identify -format '%wx%h' "$out/$name.png")" = "${width}x${height}"
        deviation=$(identify -format '%[standard-deviation]' "$out/$name.png")
        awk -v value="$deviation" 'BEGIN { exit !(value > 0.01) }'
        printf 'MICROGEN DEVELOPMENT IMAGE READY scene=%s profile=%s pixels=%sx%s\n' "$scene" "$profile" "$WIDTH" "$HEIGHT"
        grep -E "$marker" "$log"
        cleanup
done
if [[ "${3:-}" == single ]]; then
    test -s "$out/${scenes[0]}.png"
else
    test "$(find "$out" -maxdepth 1 -name '*.png' | wc -l)" -eq "${#scenes[@]}"
fi
