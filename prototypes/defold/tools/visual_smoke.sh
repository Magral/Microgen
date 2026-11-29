#!/usr/bin/env bash
set -euo pipefail

smoke_profile() {
    local app="$1" report="$2" dimensions="$3"
    local log="$report/${dimensions/:/-}.log"
    local profile_home="$report/home-${dimensions/:/-}"
    mkdir -p "$profile_home"
    HOME="$profile_home" ALSOFT_DRIVERS=null "$app" --graphics-adapter=opengl \
        --config=display.window_width="${dimensions%:*}" --config=display.window_height="${dimensions#*:}" \
        --config=microgen.smoke_run=1 --config=microgen.smoke_cards=1 > "$log" 2>&1 &
    local pid=$!
    trap "kill $pid 2>/dev/null || true; wait $pid 2>/dev/null || true" EXIT

    for attempt in {1..200}; do
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GRAPHICS)|FATAL' "$log"; then
            cat "$log"
            return 1
        fi
        if grep -Fq 'MICROGEN MEMBRANE HIT RESPONSE READY' "$log"; then break; fi
        if ! kill -0 "$pid" 2>/dev/null; then cat "$log"; return 1; fi
        sleep .2
    done
    for check in 'PREVIEW READY' 'FORM ABILITY HUD READY' 'ORGANISM BREATHING READY' \
        'ABSORPTION ANIMATION READY' 'SPITTER TELEGRAPH READY' 'TISSUE FRACTURE READY' \
        'MAP CONTROLS READY' 'MEMBRANE HIT RESPONSE READY'; do
        if ! grep -Fq "MICROGEN $check" "$log"; then cat "$log"; return 1; fi
    done
}

if [[ "$1" == --profile ]]; then
    smoke_profile "${@:2}"
    exit
fi

script="$(realpath "$0")"
app="$(realpath "$1")"
report="$(realpath -m "$2")"
mkdir -p "$report"
cd "$(dirname "$app")"

for dimensions in 1230:540 1400:540 1200:600 1000:540; do
    xvfb-run -a -s '-screen 0 1600x900x24' bash "$script" --profile "$app" "$report" "$dimensions"
done
