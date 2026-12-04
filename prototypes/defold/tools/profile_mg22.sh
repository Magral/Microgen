#!/usr/bin/env bash
# Одинаковый бинарник, seed, сцена и фактический размер буфера.
# Скриншот снимается после трёх измерений, а не во время них.
set -euo pipefail
binary="$(realpath "$1")"
out="$(realpath -m "$2")"
mkdir -p "$out"
cd "$(dirname "$binary")"
glxinfo -B | tee "$out/mg22-renderer.log"
width=2460
height=1080
pid=
cleanup() {
    if [[ -n "$pid" ]]; then kill -KILL "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=; fi
}
trap cleanup EXIT
for spec in base:run:0:0 curve:run:0:1 light:run:1:0 full:run:1:1 repeat:run:1:1 dense:dense_combat:1:1; do
    IFS=: read -r name scene light curve <<< "$spec"
    log="$out/ab-$name.log"
    mkdir -p "$out/home-ab-$name"
    HOME="$out/home-ab-$name" ALSOFT_DRIVERS=null "$binary" --graphics-adapter=opengl \
        --config=display.width=2460 --config=display.height=1080 \
        --config=display.window_width="$width" --config=display.window_height="$height" \
        --config=microgen.visual_capture=1 --config=microgen.visual_capture_scene="$scene" \
        --config=microgen.visual_capture_phase=0 --config=microgen.mg22_capture=1 \
        --config=microgen.mg22_profile=1 --config=microgen.mg22_light="$light" --config=microgen.mg22_curve="$curve" \
        --config=microgen.mg22_width="$width" --config=microgen.mg22_height="$height" > "$log" 2>&1 &
    pid=$!
    rays="$light"
    if [[ "$scene" == dense_combat ]]; then rays=0; fi
    marker="MICROGEN MG22 CAPTURE READY scene=$scene rays=$rays"
    for attempt in {1..160}; do
        kill -0 "$pid"
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
        if grep -Fq "$marker" "$log"; then break; fi
        sleep .25
    done
    grep -Fq "$marker" "$log"
    id=$(xdotool search --onlyvisible --name '^Microgen Defold$' | head -n 1)
    eval "$(xdotool getwindowgeometry --shell "$id")"
    if [[ "$WIDTH" -ne "$width" || "$HEIGHT" -ne "$height" ]]; then
        xdotool windowsize --sync "$id" "$width" "$height"
        eval "$(xdotool getwindowgeometry --shell "$id")"
    fi
    test "$WIDTH" -eq "$width"
    test "$HEIGHT" -eq "$height"
    for attempt in {1..180}; do
        kill -0 "$pid"
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
        if [[ $(grep -c 'MICROGEN MG22 PROFILE' "$log" || true) -ge 3 ]]; then break; fi
        sleep .25
    done
    test "$(grep -c 'MICROGEN MG22 PROFILE' "$log" || true)" -ge 3
    eval "$(xdotool getwindowgeometry --shell "$id")"
    test "$WIDTH" -eq "$width"
    test "$HEIGHT" -eq "$height"
    grep -Fq "MICROGEN MG22 MEASUREMENT START pixels=${width}x${height}" "$log"
    grep -F 'MICROGEN MG22 FRAMEBUFFER pixels=' "$log" | tail -n 1 | grep -Fx "DEBUG:SCRIPT: MICROGEN MG22 FRAMEBUFFER pixels=${width}x${height}"
    grep -F 'MICROGEN MG22 PROFILE' "$log" | head -n 3
    scrot "$out/ab-root.png"
    convert "$out/ab-root.png" -crop "${WIDTH}x${HEIGHT}+${X}+${Y}" +repage "$out/ab-$name.png"
    rm "$out/ab-root.png"
    test "$(identify -format '%wx%h' "$out/ab-$name.png")" = "${width}x${height}"
    cleanup
done
python3 - "$out" <<'PY'
import pathlib, re, statistics, sys
out = pathlib.Path(sys.argv[1])
cases = {'base': ('run',0,0), 'curve': ('run',0,1), 'light': ('run',1,0), 'full': ('run',1,1), 'repeat': ('run',1,1), 'dense': ('dense_combat',0,1)}
pattern = re.compile(r'MICROGEN MG22 PROFILE scene=(\w+) rays=(\d+) curve=(\d+) ribbons=(\d+) sample=(\d+) fps=([\d.]+) p95_ms=([\d.]+) scene_wall_ms=([\d.]+) pixels=(\d+)x(\d+)')
rows = ['case\tscene\trays\tcurve\tribbons\twidth\theight\tfps_median\tp95_ms_median\tscene_wall_ms_median']
for name, (scene, rays, curve) in cases.items():
    samples = pattern.findall((out / f'ab-{name}.log').read_text())[:3]
    assert len(samples) == 3 and [s[4] for s in samples] == ['1','2','3'], (name,samples)
    assert all((s[0],int(s[1]),int(s[2]))==(scene,rays,curve) for s in samples), (name,samples)
    assert all(s[8:]==('2460','1080') and 0<float(s[5])<=62 and float(s[6])>0 and float(s[7])>=0 for s in samples), (name,samples)
    assert all(s[3]==samples[0][3] and (scene!='run' or int(s[3])>=1) for s in samples), (name,samples)
    medians=[statistics.median(float(s[i]) for s in samples) for i in (5,6,7)]
    rows.append('\t'.join([name,*samples[0][:4],*samples[0][8:],*(f'{v:.3f}' for v in medians)]))
report='\n'.join(rows)+'\n'
(out/'mg22-summary.tsv').write_text(report)
print(report,end='')
print('MICROGEN MG22 PROFILE READY cases=6 samples=3')
PY
