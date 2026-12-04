#!/usr/bin/env bash
# Одинаковая фиксированная сцена, один бинарник, один Xvfb.
# Размер устанавливается до прогрева; никаких скриншотов в окне замера.
set -euo pipefail
binary="$(realpath "$1")"
out="$(realpath -m "$2")"
mkdir -p "$out"
cd "$(dirname "$binary")"
glxinfo -B | tee "$out/profile-renderer.log"
lscpu > "$out/profile-cpu.log"
pid=
cleanup() {
    if [[ -n "$pid" ]]; then
        kill -KILL "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
        pid=
    fi
}
trap cleanup EXIT
for spec in full-hi-a:full:1:2460:1080 frozen-hi:frozen:1:2460:1080 control-hi:full:2:2460:1080 nooptics-hi:full:0:2460:1080 full-lo:full:1:1230:540 full-hi-b:full:1:2460:1080; do
    IFS=: read -r name mode optics width height <<< "$spec"
    log="$out/profile-$name.log"
    mkdir -p "$out/home-$name"
    HOME="$out/home-$name" ALSOFT_DRIVERS=null "$binary" --graphics-adapter=opengl \
        --config=display.width=2460 --config=display.height=1080 \
        --config=display.window_width="$width" --config=display.window_height="$height" \
        --config=microgen.visual_capture=1 --config=microgen.visual_capture_scene=dense_combat \
        --config=microgen.visual_capture_phase=0 --config=microgen.gel_optics="$optics" \
        --config=microgen.mg21_profile="$mode" \
        --config=microgen.mg21_width="$width" --config=microgen.mg21_height="$height" > "$log" 2>&1 &
    pid=$!
    ready=0
    for attempt in {1..160}; do
        kill -0 "$pid"
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
        if grep -Fq 'MICROGEN DENSE COMBAT READY' "$log"; then ready=1; break; fi
        sleep .25
    done
    test "$ready" -eq 1
    window_id=$(xdotool search --onlyvisible --name '^Microgen Defold$' | head -n 1)
    eval "$(xdotool getwindowgeometry --shell "$window_id")"
    if [[ "$WIDTH" -ne "$width" || "$HEIGHT" -ne "$height" ]]; then
        xdotool windowsize --sync "$window_id" "$width" "$height"
        eval "$(xdotool getwindowgeometry --shell "$window_id")"
    fi
    # В bash set -e не гарантирует остановку при ошибке первого test в &&.
    # Проверяем каждое измерение отдельно.
    test "$WIDTH" -eq "$width"
    test "$HEIGHT" -eq "$height"
    printf 'MICROGEN MG21 FIXED WINDOW case=%s pixels=%sx%s\n' "$name" "$WIDTH" "$HEIGHT"
    for attempt in {1..160}; do
        kill -0 "$pid"
        if grep -Eq 'ERROR:(SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL' "$log"; then cat "$log"; exit 1; fi
        if [[ $(grep -c 'MICROGEN MG21 PROFILE' "$log" || true) -ge 3 ]]; then break; fi
        sleep .25
    done
    test "$(grep -c 'MICROGEN MG21 PROFILE' "$log" || true)" -ge 3
    eval "$(xdotool getwindowgeometry --shell "$window_id")"
    test "$WIDTH" -eq "$width"
    test "$HEIGHT" -eq "$height"
    grep -Fq "MICROGEN MG21 MEASUREMENT START pixels=${width}x${height}" "$log"
    grep -F 'MICROGEN MG21 FRAMEBUFFER pixels=' "$log" | tail -n 1 | grep -F "pixels=${width}x${height}"
    grep -F 'MICROGEN MG21 PROFILE' "$log" | head -n 3
    cleanup
done
python3 - "$out" <<'PY'
import pathlib, re, statistics, sys
out = pathlib.Path(sys.argv[1])
names = ('full-hi-a', 'frozen-hi', 'control-hi', 'nooptics-hi', 'full-lo', 'full-hi-b')
pattern = re.compile(r'MICROGEN MG21 PROFILE mode=(\w+) optics=(\d+) sample=(\d+) fps=([\d.]+) p95_ms=([\d.]+) scene_wall_ms=([\d.]+) pixels=(\d+)x(\d+)')
rows = ['case\tmode\toptics\twidth\theight\tfps_median\tp95_ms_median\tscene_wall_ms_median']
for name in names:
    samples = pattern.findall((out / f'profile-{name}.log').read_text())[:3]
    assert len(samples) == 3 and [s[2] for s in samples] == ['1', '2', '3'], name
    assert all(0 < float(s[3]) <= 62 and float(s[4]) > 0 and float(s[5]) >= 0 for s in samples), name
    mode, optics = samples[0][:2]
    expected = ('frozen', '1') if name == 'frozen-hi' else ('full', '2' if name == 'control-hi' else '0' if name == 'nooptics-hi' else '1')
    assert all(s[:2] == expected for s in samples), name
    width, height = (1230, 540) if name == 'full-lo' else (2460, 1080)
    assert all((int(s[6]), int(s[7])) == (width, height) for s in samples), (name, samples)
    # Отчёт берёт размеры из реально измеренных окон, не из параметра запуска.
    width, height = map(int, samples[0][6:8])
    medians = [statistics.median(float(s[i]) for s in samples) for i in (3, 4, 5)]
    rows.append('\t'.join([name, mode, optics, str(width), str(height), *(f'{x:.3f}' for x in medians)]))
report = '\n'.join(rows) + '\n'
(out / 'profile-summary.tsv').write_text(report)
print(report, end='')
print('MICROGEN MG21 PROFILE COMPARISON READY cases=6 samples=3')
PY
