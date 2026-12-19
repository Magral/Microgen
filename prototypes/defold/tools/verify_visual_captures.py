"""Приёмка полного набора реальных кадров MG-11 (каталог CI или ZIP)."""
import argparse
import hashlib
from pathlib import Path
import re
import struct
import zipfile

SCENES = (
    "run", "organism", "nests", "colonies", "bosses", "mutations",
    "body_menu", "inventory", "colony_menu", "evolution",
    "ultimate_predator", "ultimate_toxic", "ultimate_colony", "ecology",
    "boss_phase1", "boss_phase2", "boss_phase3", "research", "imprints", "family_goals",
    "food_guard", "food_lure", "food_bypass",
)
PROFILES = {
    "standard": (2460, 1080), "wide": (2800, 1080),
    "taller": (2400, 1200), "narrow": (2000, 1080),
}
PHASE_SCENES = {"organism", "ultimate_predator", "ultimate_toxic", "ultimate_colony", "ecology"}
ERROR = re.compile(r"ERROR:(?:SCRIPT|GAMESYS|RENDER|GAMEOBJECT)|FATAL")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def verify(names, read, evolution_textures, legacy=False, legacy_56=False, legacy_68=False, legacy_76=False, legacy_80=False):
    scenes = tuple(scene for scene in SCENES
                   if not ((legacy or legacy_56) and scene.startswith("boss_phase"))
                   and not (legacy and scene == "ecology")
                   and not ((legacy or legacy_56 or legacy_68) and scene in {"research", "imprints"})
                   and not ((legacy or legacy_56 or legacy_68 or legacy_76) and scene == "family_goals")
                   and not ((legacy or legacy_56 or legacy_68 or legacy_76 or legacy_80)
                            and scene in {"food_guard", "food_lure", "food_bypass"}))
    expected = {f"visual-{scene}-{profile}" for scene in scenes for profile in PROFILES}
    actual = {Path(name).stem for name in names if name.startswith("visual-") and name.endswith(".png")}
    require(actual == expected, f"Неверный набор PNG: отсутствуют {sorted(expected - actual)}, лишние {sorted(actual - expected)}")
    for scene in scenes:
        for profile, (width, height) in PROFILES.items():
            stem = f"visual-{scene}-{profile}"
            image = read(stem + ".png")
            log = read(stem + ".log").decode("utf-8")
            require(len(image) >= 33 and image[:8] == b"\x89PNG\r\n\x1a\n"
                    and image[12:16] == b"IHDR", f"{stem}: не PNG")
            require(struct.unpack(">II", image[16:24]) == (width, height), f"{stem}: размеры")
            require(not ERROR.search(log), f"{stem}: ошибка runtime")
            require(f"MICROGEN VISUAL CAPTURE READY scene={scene} seed=147 stage=4 level=41 " in log,
                    f"{stem}: нет маркера готовности")
            digest = hashlib.sha256(image).hexdigest()
            marker = (f"MICROGEN VISUAL IMAGE READY scene={scene} profile={profile} "
                      f"logical={width // 2}x{height // 2} pixels={width}x{height} sha={digest}")
            require(marker in log, f"{stem}: контрольная сумма/размер не совпадают с журналом")
            if scene in PHASE_SCENES:
                require(f"MICROGEN TISSUE PHASE READY scene={scene} time=0.60" in log,
                        f"{stem}: фаза ткани не зафиксирована")
            if scene == "ecology":
                require("representatives=8 roles=3 zones=2" in log,
                        f"{stem}: нет подтверждения видимости экосистемы")
            if scene.startswith("boss_phase"):
                phase = int(scene[-1])
                rays = (12, 3, 7)[phase - 1]
                require(f"boss=1 phase={phase} rays={rays} telegraphs=ready" in log,
                        f"{stem}: нет подтверждения рисунка атаки")
            if scene in {"research", "imprints"}:
                require("legacy=ready focus=colony pending=2" in log, f"{stem}: нет подтверждения наследия")
            if scene == "family_goals":
                require("goals=4 progress=2,5,1,3" in log, f"{stem}: нет подтверждения целей семьи")
            if scene in {"food_guard", "food_lure"}:
                require("food=6 guard=true" in log, f"{stem}: нет охранника или набора пищи")
            if scene == "food_bypass":
                require("food=0 guard=false" in log, f"{stem}: обход активировал encounter")
            if scene == "evolution":
                match = re.search(r"MICROGEN MENU PROFILE scene=evolution .*?builds=(\d+)\b", log)
                require(match and int(match.group(1)) == evolution_textures,
                        f"{stem}: неверное число готовых изображений результата")
    print(f"MICROGEN VISUAL ARCHIVE VERIFIED frames={len(expected)} profiles={len(PROFILES)} evolution_textures={evolution_textures}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--evolution-textures", type=int, choices=(2, 3), default=3,
                        help="2 — исторический архив до добавления результата; 3 — текущая приёмка")
    history = parser.add_mutually_exclusive_group()
    history.add_argument("--legacy-52", action="store_true", help="Историческая матрица MG-11 без экосистемы")
    history.add_argument("--legacy-56", action="store_true", help="Историческая матрица MG-13 без фаз боссов")
    history.add_argument("--legacy-68", action="store_true", help="Историческая матрица MG-14 без наследия")
    history.add_argument("--legacy-76", action="store_true", help="Историческая матрица MG-15 без целей семейства")
    history.add_argument("--legacy-80", action="store_true", help="Историческая матрица MG-15 без пищевых encounter")
    args = parser.parse_args()
    if args.source.is_dir():
        verify([entry.name for entry in args.source.iterdir() if entry.is_file()],
               lambda name: (args.source / name).read_bytes(), args.evolution_textures, args.legacy_52, args.legacy_56, args.legacy_68, args.legacy_76, args.legacy_80)
    else:
        with zipfile.ZipFile(args.source) as archive:
            names = archive.namelist()
            require(len(names) == len(set(names)), "Повторяющиеся имена в архиве")
            verify(names, archive.read, args.evolution_textures, args.legacy_52, args.legacy_56, args.legacy_68, args.legacy_76, args.legacy_80)


if __name__ == "__main__":
    main()
