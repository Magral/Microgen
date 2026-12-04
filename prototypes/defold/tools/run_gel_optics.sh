#!/usr/bin/env bash
# Три одинаковые сцены и фактический кадр; диагностика по запросу.
set -euo pipefail
binary="$(realpath "$1")"
out="$(realpath -m "$2")"
profile=1
if [[ "${3:-}" == "--visual-only" ]]; then profile=0; fi
mkdir -p "$out"
cd "$(dirname "$binary")"
pid=
cleanup() { if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; }
trap cleanup EXIT
for mode in 0 1 2; do
    log="$out/optics-$mode.log"
    mkdir -p "$out/home-$mode"
    HOME="$out/home-$mode" ALSOFT_DRIVERS=null "$binary" --graphics-adapter=opengl \
        --config=display.width=2460 --config=display.height=1080 \
        --config=display.window_width=2460 --config=display.window_height=1080 \
        --config=microgen.visual_capture=1 --config=microgen.visual_capture_scene=run \
        --config=microgen.visual_capture_phase=0 --config=microgen.gel_optics="$mode" \
        --config=microgen.gel_profile="$profile" > "$log" 2>&1 &
    pid=$!
    for attempt in {1..150}; do
        kill -0 "$pid"
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
        if grep -Fq 'MICROGEN VISUAL CAPTURE READY scene=run' "$log"; then break; fi
        sleep .2
    done
    grep -Fq 'MICROGEN VISUAL CAPTURE READY scene=run' "$log"
    # Xvfb фиксированного размера, без оконного менеджера.
    sleep .5
    scrot -o "$out/optics-$mode.png"
    test "$(identify -format '%wx%h' "$out/optics-$mode.png")" = 2460x1080
    if [[ "$profile" == 1 ]]; then
        for attempt in {1..200}; do
            kill -0 "$pid"
            if [[ $(grep -c 'MICROGEN GEL PROFILE' "$log" || true) -ge 3 ]]; then break; fi
            sleep .2
        done
        test "$(grep -c 'MICROGEN GEL PROFILE' "$log" || true)" -ge 3
    fi
    if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
    cleanup
    pid=
done
