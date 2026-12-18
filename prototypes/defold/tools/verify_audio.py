"""Проверка исходных звуковых ресурсов без сторонних зависимостей."""
import hashlib
import math
from pathlib import Path
import re
import struct
import wave

ROOT = Path(__file__).resolve().parents[1]
AUDIO = ROOT / "main/audio"
EXPECTED = {
    "melee", "absorb", "attack_warning", "biome", "danger", "heal", "hurt",
    "hurt_projectile", "hurt_toxin", "level_up", "miniboss", "movement",
    "nest", "organ", "reward", "reward_rare",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def main():
    clips = {path.stem: path for path in AUDIO.glob("*.wav")}
    require(set(clips) == EXPECTED, "Неполный или неожиданный набор WAV")
    mixer = (AUDIO / "mixer.go").read_text(encoding="utf-8")
    component_ids = set(re.findall(r'id: "([^"]+)"', mixer))
    lua = (ROOT / "main/run/audio.lua").read_text(encoding="utf-8")
    cues = set(re.findall(r'"/audio#([a-z_]+)"', lua))
    require(EXPECTED <= component_ids and EXPECTED <= cues, "Не подключён звуковой ресурс")
    hashes = set()
    for name, path in sorted(clips.items()):
        raw = path.read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        require(digest not in hashes, f"{name}: дублирующий файл")
        hashes.add(digest)
        with wave.open(str(path), "rb") as wav:
            channels, width, rate, frames = (wav.getnchannels(), wav.getsampwidth(),
                                            wav.getframerate(), wav.getnframes())
            require((channels, width) == (1, 2) and rate in (22050, 44100),
                    f"{name}: ожидается mono PCM16 22,05/44,1 кГц")
            require(wav.getcomptype() == "NONE", f"{name}: формат")
            samples = tuple(x[0] for x in struct.iter_unpack("<h", wav.readframes(frames)))
        duration = frames / rate
        require(len(samples) == frames and 0.15 <= duration <= 1.10,
                f"{name}: неверная длительность или размер")
        peak = max(abs(x) for x in samples) / 32768
        rms = math.sqrt(sum(x * x for x in samples) / frames) / 32768
        db = 20 * math.log10(max(rms, 1e-12))
        require(0.1 <= peak < 0.85 and -30 <= db <= -10,
                f"{name}: пиковый/RMS уровень вне диапазона")
        if name == "movement":
            require(abs(samples[0] - samples[-1]) <= 256, "movement: скачок на стыке цикла")
        else:
            require(abs(samples[0]) <= 32 and abs(samples[-1]) <= 32,
                    f"{name}: скачок на границе клипа")
        print(f"MICROGEN MG16 WAV {name} seconds={duration:.3f} rate={rate} "
              f"peak={peak:.4f} rms_db={db:.2f} sha={digest}")
    print("MICROGEN MG16 WAV READY clips=16 pcm16=1 clipping=0")


if __name__ == "__main__":
    main()
