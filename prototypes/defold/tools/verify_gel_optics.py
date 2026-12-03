"""Приёмка настоящего преломления на детерминированных кадрах Defold."""
import argparse
import json
from pathlib import Path
import re
import statistics
import subprocess

WIDTH, HEIGHT = 2460, 1080
PIXELS = WIDTH * HEIGHT
PROFILE = re.compile(r"MICROGEN GEL PROFILE scene=run mode=(\d+) fps=([\d.]+) p95_ms=([\d.]+)")

def read_rgb(path):
    raw = subprocess.check_output(["convert", str(path), "-alpha", "off", "-depth", "8", "rgb:-"])
    if len(raw) != PIXELS * 3:
        raise ValueError(f"Неверный размер кадра {path}")
    return raw

def diff(a, b):
    changed3 = changed10 = 0
    for i in range(0, len(a), 3):
        value = max(abs(a[i]-b[i]), abs(a[i+1]-b[i+1]), abs(a[i+2]-b[i+2]))
        changed3 += value > 3
        changed10 += value > 10
    return {"pixels_gt3": changed3, "pixels_gt10": changed10}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("--visual-only", action="store_true", help="Сравнить кадры без измерений FPS/P95")
    args = parser.parse_args()
    frames, profiles = [], {}
    for mode in range(3):
        log = (args.directory / f"optics-{mode}.log").read_text()
        if not args.visual_only:
            samples = [(float(fps), float(p95)) for m,fps,p95 in PROFILE.findall(log) if int(m) == mode]
            if len(samples) < 3 or any(fps <= 0 or p95 <= 0 for fps,p95 in samples):
                raise ValueError(f"Недостаточно замеров режима {mode}")
            profiles[str(mode)] = {"fps_median": statistics.median(x[0] for x in samples[:3]),
                                   "p95_ms_median": statistics.median(x[1] for x in samples[:3]),
                                   "samples": samples[:3]}
        frames.append(read_rgb(args.directory / f"optics-{mode}.png"))
    shift = diff(frames[1],frames[2])
    control = diff(frames[0],frames[2])
    # Режимы 1 и 2 имеют одинаковые слои, буфер и смешивание.
    # Различие локализовано в телах, а не во всём экране.
    if not (1000 < shift["pixels_gt3"] < PIXELS * .15 and shift["pixels_gt10"] > 100):
        raise ValueError(f"Смещение фоновых деталей не подтверждено: {shift}")
    result = {"shift_1_vs_2": shift, "control_0_vs_2": control}
    if not args.visual_only:
        result["software_renderer_profiles"] = profiles
    (args.directory / "optics-report.json").write_text(json.dumps(result, indent=2) + "\n")
    print("MICROGEN GEL OPTICS READY", json.dumps(result))
    # FPS программного GPU не является мобильным порогом приёмки.

if __name__ == "__main__":
    main()
