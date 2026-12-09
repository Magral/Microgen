#!/usr/bin/env bash
# Два целевых кадра: редкий организм и плотный бой.
set -euo pipefail
binary="$(realpath "$1")"
out="$(realpath -m "$2")"
mkdir -p "$out"
cd "$(dirname "$binary")"
pid=
cleanup() {
    if [[ -n "$pid" ]]; then kill -KILL "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=; fi
}
trap cleanup EXIT
for name in run-standard run-wide; do
        scene="${name%-*}"
        profile="${name##*-}"
        width=2460
        if [[ "$profile" == wide ]]; then width=2800; fi
        height=1080
        approach=0
        if [[ "$profile" == wide ]]; then approach=1; fi
        log="$out/$name.log"
        mkdir -p "$out/home-$name"
        HOME="$out/home-$name" ALSOFT_DRIVERS=null "$binary" --graphics-adapter=opengl \
            --config=display.window_width="$width" --config=display.window_height="$height" \
            --config=microgen.visual_capture=1 --config=microgen.visual_capture_scene="$scene" \
            --config=microgen.mg30_capture=1 --config=microgen.mg30_approach="$approach" > "$log" 2>&1 &
        pid=$!
        marker="MICROGEN MG30 CAPTURE READY scene=$scene approach=$approach"
        for attempt in {1..120}; do
            kill -0 "$pid"
            if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
            if grep -Fq "$marker" "$log"; then break; fi
            sleep .25
        done
        grep -Fq "$marker" "$log"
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
        printf 'MICROGEN MG30 IMAGE READY scene=%s profile=%s pixels=%sx%s\n' "$scene" "$profile" "$WIDTH" "$HEIGHT"
        grep -F "$marker" "$log"
        cleanup
done
test "$(find "$out" -maxdepth 1 -name '*.png' | wc -l)" -eq 2
