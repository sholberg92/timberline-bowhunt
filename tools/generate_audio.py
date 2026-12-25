"""Generates crisp procedural wilderness & archery WAV audio effects for Timberline: Bowhunt."""
import math
import os
import random
import struct
import wave

OUT_DIR = r"C:\Users\sholberg\.gemini\antigravity\scratch\timberline-bowhunt\assets\audio"
SR = 22050


def save_wav(name: str, samples: list[float]) -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, f"{name}.wav")
    peak = max((abs(s) for s in samples), default=1.0)
    scale = 0.88 / peak if peak > 0.88 else 1.0
    data = bytearray()
    for s in samples:
        v = max(-1.0, min(1.0, s * scale))
        data.extend(struct.pack("<h", int(v * 32767)))
    with wave.open(path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(bytes(data))


def lpf(samples: list[float], cutoff: float) -> list[float]:
    rc = 1.0 / (2.0 * math.pi * cutoff)
    dt = 1.0 / SR
    a = dt / (rc + dt)
    out = []
    y = 0.0
    for x in samples:
        y = y + a * (x - y)
        out.append(y)
    return out


def hpf(samples: list[float], cutoff: float) -> list[float]:
    rc = 1.0 / (2.0 * math.pi * cutoff)
    dt = 1.0 / SR
    a = rc / (rc + dt)
    out = []
    y = 0.0
    px = 0.0
    for x in samples:
        y = a * (y + x - px)
        px = x
        out.append(y)
    return out


def gen_footstep(dur: float, cutoff: float, thump_freq: float, crunch: float) -> list[float]:
    n = int(SR * dur)
    rng = random.Random(int(cutoff * 13))
    raw = []
    for i in range(n):
        t = i / SR
        env = math.exp(-t * (16.0 / dur * 0.2)) * min(1.0, t / 0.008)
        noise = (rng.random() * 2.0 - 1.0) * crunch
        thump = math.sin(2.0 * math.pi * thump_freq * t * math.exp(-t * 6.0)) * 0.55
        raw.append((noise + thump) * env)
    return lpf(raw, cutoff)


def gen_twig_snap() -> list[float]:
    n = int(SR * 0.28)
    rng = random.Random(42)
    raw = []
    for i in range(n):
        t = i / SR
        # Sharp primary snap + secondary crack 28ms later
        e1 = math.exp(-t * 48.0) if t < 0.1 else 0.0
        e2 = math.exp(-(t - 0.028) * 58.0) if t >= 0.028 else 0.0
        wood_res = math.sin(2.0 * math.pi * 1650.0 * t) * 0.4 + math.sin(2.0 * math.pi * 2900.0 * t) * 0.3
        crack = (rng.random() * 2.0 - 1.0)
        raw.append((crack * 0.85 + wood_res) * (e1 + 0.75 * e2))
    return hpf(lpf(raw, 5500.0), 380.0)


def gen_arrow_pull() -> list[float]:
    n = int(SR * 0.26)
    rng = random.Random(101)
    raw = []
    for i in range(n):
        t = i / SR
        env = math.sin(math.pi * t / 0.26) ** 0.7
        scrape = (rng.random() * 2.0 - 1.0) * 0.45
        feather = math.sin(2.0 * math.pi * (900.0 + 1800.0 * t) * t) * 0.12
        raw.append((scrape + feather) * env)
    return hpf(lpf(raw, 4200.0), 700.0)


def gen_arrow_nock() -> list[float]:
    n = int(SR * 0.12)
    rng = random.Random(102)
    raw = []
    for i in range(n):
        t = i / SR
        env = math.exp(-t * 65.0)
        click = math.sin(2.0 * math.pi * 2400.0 * t) * 0.6 + math.sin(2.0 * math.pi * 4100.0 * t) * 0.3
        noise = (rng.random() * 2.0 - 1.0) * 0.35
        raw.append((click + noise) * env)
    return hpf(raw, 500.0)


def gen_bow_creak() -> list[float]:
    n = int(SR * 0.65)
    rng = random.Random(103)
    raw = []
    for i in range(n):
        t = i / SR
        env = math.sin(math.pi * t / 0.65)
        mod = 0.5 + 0.5 * math.sin(2.0 * math.pi * 11.0 * t)
        wood = math.sin(2.0 * math.pi * (280.0 + 140.0 * t) * t) * 0.4 + math.sin(2.0 * math.pi * (560.0 + 210.0 * t) * t) * 0.25
        fiber = (rng.random() * 2.0 - 1.0) * 0.18
        raw.append((wood * mod + fiber) * env * 0.6)
    return lpf(raw, 1400.0)


def gen_bow_release() -> list[float]:
    n = int(SR * 0.42)
    rng = random.Random(104)
    raw = []
    for i in range(n):
        t = i / SR
        # String twang harmonics + slap
        twang_env = math.exp(-t * 9.5)
        twang = (
            math.sin(2.0 * math.pi * 142.0 * t) * 0.65
            + math.sin(2.0 * math.pi * 284.0 * t) * 0.35
            + math.sin(2.0 * math.pi * 426.0 * t) * 0.18
        ) * twang_env
        whoosh_env = math.exp(-((t - 0.045) / 0.04) ** 2)
        whoosh = (rng.random() * 2.0 - 1.0) * whoosh_env * 0.55
        raw.append(twang + whoosh)
    return lpf(raw, 3600.0)


def gen_arrow_whoosh() -> list[float]:
    n = int(SR * 0.30)
    rng = random.Random(105)
    raw = []
    for i in range(n):
        t = i / SR
        env = math.sin(math.pi * t / 0.30)
        raw.append((rng.random() * 2.0 - 1.0) * env)
    return hpf(lpf(raw, 2800.0), 650.0)


def gen_arrow_hit(base_freq: float, dur: float, crisp: float) -> list[float]:
    n = int(SR * dur)
    rng = random.Random(int(base_freq))
    raw = []
    for i in range(n):
        t = i / SR
        env = math.exp(-t * (18.0 / dur * 0.25))
        thud = math.sin(2.0 * math.pi * base_freq * t * math.exp(-t * 4.0)) * 0.75
        crack = (rng.random() * 2.0 - 1.0) * crisp * math.exp(-t * 50.0)
        raw.append((thud + crack) * env)
    return lpf(raw, 2600.0)


def gen_breath(inhale: bool) -> list[float]:
    dur = 0.55 if inhale else 0.75
    n = int(SR * dur)
    rng = random.Random(201 if inhale else 202)
    raw = []
    for i in range(n):
        t = i / SR
        u = t / dur
        env = math.sin(math.pi * u) ** (0.8 if inhale else 1.2)
        raw.append((rng.random() * 2.0 - 1.0) * env * 0.45)
    return hpf(lpf(raw, 1300.0 if inhale else 950.0), 220.0)


def gen_heartbeat() -> list[float]:
    n = int(SR * 0.38)
    raw = []
    for i in range(n):
        t = i / SR
        lub = math.exp(-((t - 0.05) / 0.025) ** 2) * math.sin(2.0 * math.pi * 62.0 * t)
        dub = math.exp(-((t - 0.19) / 0.022) ** 2) * math.sin(2.0 * math.pi * 52.0 * t) * 0.72
        raw.append(lub + dub)
    return lpf(raw, 180.0)


def gen_deer_snort() -> list[float]:
    n = int(SR * 0.48)
    rng = random.Random(301)
    raw = []
    for i in range(n):
        t = i / SR
        env = min(1.0, t / 0.03) * math.exp(-t * 6.5)
        rasp = math.sin(2.0 * math.pi * 165.0 * t) * 0.35 + math.sin(2.0 * math.pi * 340.0 * t) * 0.2
        air = (rng.random() * 2.0 - 1.0) * 0.75
        raw.append((air + rasp) * env)
    return hpf(lpf(raw, 3400.0), 260.0)


def gen_deer_hooves() -> list[float]:
    n = int(SR * 0.35)
    rng = random.Random(302)
    raw = []
    beats = [0.02, 0.12, 0.23]
    for i in range(n):
        t = i / SR
        s = 0.0
        for b in beats:
            if t >= b:
                dt = t - b
                env = math.exp(-dt * 42.0)
                s += (math.sin(2.0 * math.pi * 115.0 * dt) * 0.7 + (rng.random() * 2.0 - 1.0) * 0.4) * env
        raw.append(s)
    return lpf(raw, 1600.0)


def gen_ui_click(freq: float) -> list[float]:
    n = int(SR * 0.07)
    raw = []
    for i in range(n):
        t = i / SR
        env = math.exp(-t * 68.0)
        raw.append(math.sin(2.0 * math.pi * freq * t) * env)
    return raw


def gen_forest_ambient() -> list[float]:
    dur = 6.0
    n = int(SR * dur)
    rng = random.Random(999)
    wind_raw = [(rng.random() * 2.0 - 1.0) for _ in range(n)]
    wind = lpf(lpf(wind_raw, 420.0), 320.0)
    out = []
    for i in range(n):
        t = i / SR
        # Seamless loop swell
        gust = 0.55 + 0.35 * math.sin(2.0 * math.pi * t / dur) + 0.12 * math.sin(4.0 * math.pi * t / dur)
        s = wind[i] * gust * 0.55
        # Subtle distant bird chirps at 1.4s and 4.1s
        for b_t, b_f in [(1.35, 2950.0), (1.58, 3320.0), (4.10, 2680.0), (4.26, 2980.0)]:
            dt = t - b_t
            if 0.0 <= dt <= 0.11:
                b_env = math.sin(math.pi * dt / 0.11)
                f = b_f + 420.0 * math.sin(math.pi * dt / 0.11)
                s += math.sin(2.0 * math.pi * f * dt) * b_env * 0.045
        out.append(s)
    # Crossfade edges for seamless looping
    xf = int(SR * 0.25)
    for i in range(xf):
        a = i / xf
        out[i] = out[i] * a + out[n - xf + i] * (1.0 - a)
    return out


def main() -> None:
    save_wav("footstep_soft", gen_footstep(0.16, 900.0, 75.0, 0.35))
    save_wav("footstep_walk", gen_footstep(0.19, 1500.0, 95.0, 0.55))
    save_wav("footstep_run", gen_footstep(0.22, 2200.0, 125.0, 0.80))
    save_wav("twig_snap", gen_twig_snap())
    save_wav("arrow_pull", gen_arrow_pull())
    save_wav("arrow_nock", gen_arrow_nock())
    save_wav("bow_creak", gen_bow_creak())
    save_wav("bow_release", gen_bow_release())
    save_wav("arrow_whoosh", gen_arrow_whoosh())
    save_wav("arrow_hit_wood", gen_arrow_hit(210.0, 0.22, 0.65))
    save_wav("arrow_hit_flesh", gen_arrow_hit(110.0, 0.20, 0.35))
    save_wav("arrow_hit_ground", gen_arrow_hit(140.0, 0.24, 0.55))
    save_wav("breath_in", gen_breath(True))
    save_wav("breath_out", gen_breath(False))
    save_wav("heartbeat", gen_heartbeat())
    save_wav("deer_snort", gen_deer_snort())
    save_wav("deer_hooves", gen_deer_hooves())
    save_wav("ui_click", gen_ui_click(760.0))
    save_wav("ui_hover", gen_ui_click(520.0))
    save_wav("forest_ambient", gen_forest_ambient())
    print("Generated all 20 audio files in", OUT_DIR)


if __name__ == "__main__":
    main()
