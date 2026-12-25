#!/usr/bin/env python3
"""WS5-Audio Assets: Prototype Remake 44.1kHz Stereo CC0 + DSP Sound Bank Builder.

Combines verified CC0 1.0 OpenGameArt audio stems (cached strictly in
`.tmp/cc0_cache/ws5_audio/`) with procedural 44.1kHz studio DSP layering to build
all 40 mastered 16-bit stereo PCM `.wav` assets under `assets/audio/`:
  - assets/audio/sfx/powers/     (15 files)
  - assets/audio/sfx/locomotion/ (8 files)
  - assets/audio/sfx/combat/     (14 files)
  - assets/audio/ambience/       (3 seamless loops)

Run via:
  uv run --python 3.13 --with numpy --with scipy tools/remodel_assets/build_audio.py
"""

from __future__ import annotations

import math
import subprocess
import time
import urllib.request
import wave
import zipfile
from pathlib import Path

import numpy as np
from scipy import signal
from scipy.io import wavfile

ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / ".tmp" / "cc0_cache" / "ws5_audio"
STEMS_DIR = CACHE_DIR / "stems_wav"
OUT_ROOT = ROOT / "assets" / "audio"
UA = "BlacklightAudioBuilder/1.0"

SR = 44100
TARGET_PEAK = 10.0 ** (-1.0 / 20.0)  # Exact -1.0 dBFS (0.89125)

OGA_SOURCES: dict[str, str] = {
    "oga_explosion.wav": "https://opengameart.org/sites/default/files/explosion.wav",
    "oga_synth_explosion.mp3": "https://opengameart.org/sites/default/files/synthetic_explosion_1.flac_.mp3",
    "oga_distant_explosion.wav": "https://opengameart.org/sites/default/files/NenadSimic%20-%20Muffled%20Distant%20Explosion.wav",
    "oga_guns.mp3": "https://opengameart.org/sites/default/files/guns.mp3",
    "oga_siren.mp3": "https://opengameart.org/sites/default/files/storm_3_siren.mp3",
    "oga_helicopter.mp3": "https://opengameart.org/sites/default/files/helicopter.mp3",
    "oga_zombie_pain.wav": "https://opengameart.org/sites/default/files/zombie_pain.wav",
    "oga_monster2.mp3": "https://opengameart.org/sites/default/files/monster2.mp3",
    "oga_crash.mp3": "https://opengameart.org/sites/default/files/qubodup-crash.mp3",
    "oga_wind.zip": "https://opengameart.org/sites/default/files/wind.zip",
}


# ---------------------------------------------------------------------------
# 1. Idempotent CC0 Stem Downloader & CoreAudio Decoder
# ---------------------------------------------------------------------------
def ensure_cc0_stems() -> dict[str, np.ndarray]:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    STEMS_DIR.mkdir(parents=True, exist_ok=True)

    for fn, url in OGA_SOURCES.items():
        dest = CACHE_DIR / fn
        if not (dest.exists() and dest.stat().st_size > 0):
            for attempt in range(1, 5):
                try:
                    req = urllib.request.Request(url, headers={"User-Agent": UA})
                    data = urllib.request.urlopen(req, timeout=45).read()
                    tmp = dest.with_suffix(dest.suffix + ".part")
                    tmp.write_bytes(data)
                    tmp.replace(dest)
                    print(f"[DL] {fn} ({len(data)//1024} KB)")
                    break
                except Exception as exc:
                    if attempt == 4:
                        raise RuntimeError(f"Failed downloading {url}: {exc}") from exc
                    time.sleep(1.5 * attempt)

    wind_dir = CACHE_DIR / "wind_extract"
    if (CACHE_DIR / "oga_wind.zip").exists() and not wind_dir.exists():
        wind_dir.mkdir(exist_ok=True)
        with zipfile.ZipFile(CACHE_DIR / "oga_wind.zip") as zf:
            zf.extractall(wind_dir)

    # Decode mp3/wav/m4a to canonical 44.1kHz stereo 16-bit PCM WAV via macOS afconvert
    decode_targets: list[tuple[Path, Path]] = []
    for src in sorted(CACHE_DIR.glob("oga_*.*")):
        if src.suffix.lower() in (".wav", ".mp3"):
            decode_targets.append((src, STEMS_DIR / f"{src.stem}.wav"))
    if wind_dir.exists():
        for src in sorted(wind_dir.rglob("*.m4a")):
            decode_targets.append((src, STEMS_DIR / f"oga_{src.stem}.wav"))

    for src, dst in decode_targets:
        if not (dst.exists() and dst.stat().st_size > 44):
            res = subprocess.run(
                ["afconvert", "-f", "WAVE", "-d", "LEI16@44100", "-c", "2", str(src), str(dst)],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode != 0:
                raise RuntimeError(f"afconvert failed for {src}: {res.stderr}")

    stems: dict[str, np.ndarray] = {}
    for p in sorted(STEMS_DIR.glob("*.wav")):
        sr, data = wavfile.read(p)
        arr = data.astype(np.float64) / 32768.0
        if arr.ndim == 1:
            arr = np.stack([arr, arr], axis=1)
        if sr != SR:
            n_new = int(round(len(arr) * SR / sr))
            arr = signal.resample(arr, n_new, axis=0)
        stems[p.stem] = arr
    return stems


# ---------------------------------------------------------------------------
# 2. Studio DSP Primitives (44.1kHz Stereo float64)
# ---------------------------------------------------------------------------
def _rng(seed: int) -> np.random.Generator:
    return np.random.default_rng(seed)


def stereo(mono: np.ndarray, pan: float = 0.0) -> np.ndarray:
    """Equal-power pan (-1 left .. +1 right) of mono signal into (N, 2)."""
    p = (np.clip(pan, -1.0, 1.0) + 1.0) * 0.25 * math.pi
    return np.stack([mono * math.cos(p), mono * math.sin(p)], axis=1)


def stereo_noise(n: int, seed: int) -> np.ndarray:
    g = _rng(seed)
    return g.uniform(-1.0, 1.0, size=(n, 2))


def filt(x: np.ndarray, kind: str, freq: float | tuple[float, float], order: int = 4) -> np.ndarray:
    nyq = SR * 0.5
    if isinstance(freq, tuple):
        wn = (max(20.0, freq[0]) / nyq, min(nyq * 0.96, freq[1]) / nyq)
        if wn[0] >= wn[1]:
            return x.copy()
    else:
        wn = min(max(20.0, freq), nyq * 0.96) / nyq
    sos = signal.butter(order, wn, btype=kind, output="sos")
    return signal.sosfilt(sos, x, axis=0)


def pitch_shift_resample(x: np.ndarray, ratio: float) -> np.ndarray:
    """Resamples audio by pitch ratio (<1 darker/slower, >1 brighter/faster)."""
    n_out = max(16, int(round(len(x) / ratio)))
    idx = np.linspace(0.0, len(x) - 1.0, n_out)
    out = np.empty((n_out, x.shape[1]), dtype=np.float64)
    base = np.arange(len(x))
    for ch in range(x.shape[1]):
        out[:, ch] = np.interp(idx, base, x[:, ch])
    return out


def extract_peak_slice(stem: np.ndarray, dur_sec: float, lead_sec: float = 0.015, skip_start_sec: float = 0.0) -> np.ndarray:
    """Finds the loudest active segment of a CC0 stem and slices dur_sec with smooth edge fades."""
    start_min = int(skip_start_sec * SR)
    sub = stem[start_min:]
    mono = np.mean(np.abs(sub), axis=1)
    win = max(1, int(0.04 * SR))
    # Boxcar RMS envelope
    kernel = np.ones(win) / win
    env = np.convolve(mono, kernel, mode="same")
    pk_idx = int(np.argmax(env)) + start_min
    s0 = max(0, pk_idx - int(lead_sec * SR))
    n_want = int(round(dur_sec * SR))
    out = np.zeros((n_want, 2), dtype=np.float64)
    avail = min(n_want, len(stem) - s0)
    if avail > 0:
        out[:avail] = stem[s0 : s0 + avail]
    # Normalize slice to unit peak for predictable mixing
    pk = float(np.max(np.abs(out)))
    if pk > 1e-6:
        out /= pk
    fade_in = min(int(0.004 * SR), n_want // 8)
    fade_out = min(int(0.030 * SR), n_want // 4)
    if fade_in > 0:
        out[:fade_in] *= np.linspace(0.0, 1.0, fade_in)[:, None]
    if fade_out > 0:
        out[-fade_out:] *= np.linspace(1.0, 0.0, fade_out)[:, None]
    return out


def extract_steady_slice(stem: np.ndarray, start_sec: float, dur_sec: float) -> np.ndarray:
    n_want = int(round(dur_sec * SR))
    s0 = int(round(start_sec * SR)) % max(1, len(stem) - n_want)
    out = np.zeros((n_want, 2), dtype=np.float64)
    if len(stem) >= n_want:
        out[:] = stem[s0 : s0 + n_want]
    else:
        reps = int(math.ceil(n_want / len(stem)))
        out[:] = np.tile(stem, (reps, 1))[:n_want]
    pk = float(np.max(np.abs(out)))
    if pk > 1e-6:
        out /= pk
    return out


def mix_at(dst: np.ndarray, src: np.ndarray, offset_sec: float = 0.0, gain: float = 1.0) -> None:
    i0 = int(round(offset_sec * SR))
    if i0 >= len(dst):
        return
    src_start = 0
    if i0 < 0:
        src_start = -i0
        i0 = 0
    n = min(len(dst) - i0, len(src) - src_start)
    if n > 0:
        dst[i0 : i0 + n] += src[src_start : src_start + n] * gain


def swept_bandpass_noise(n: int, f_start: float, f_end: float, bw_ratio: float, seed: int, q_curve: float = 1.0) -> np.ndarray:
    """Block-smoothed resonant swept bandpass noise for visceral air tears, whips, and morph whooshes."""
    raw = stereo_noise(n, seed)
    # Chunked overlap-add 64-slice sweep for smooth artifact-free frequency glide
    n_blocks = 36
    blk = max(256, n // n_blocks)
    hop = blk // 2
    out = np.zeros((n, 2), dtype=np.float64)
    win = np.hanning(blk)[:, None]
    norm = np.zeros((n, 1), dtype=np.float64)
    pos = 0
    while pos < n:
        end = min(pos + blk, n)
        seg = raw[pos:end]
        if len(seg) < 64:
            break
        frac = (pos / max(n - 1, 1)) ** q_curve
        fc = f_start * ((f_end / max(f_start, 20.0)) ** frac)
        lo = max(35.0, fc * (1.0 - bw_ratio * 0.5))
        hi = min(SR * 0.46, fc * (1.0 + bw_ratio * 0.5))
        if hi <= lo + 25.0:
            hi = min(SR * 0.46, lo + 80.0)
        fseg = filt(seg, "bandpass", (lo, hi), order=2)
        w = win[: len(seg)]
        out[pos:end] += fseg * w
        norm[pos:end] += w
        pos += hop
    out /= np.maximum(norm, 1e-4)
    return out


def synth_sine_sweep(n: int, f0: float, f1: float, curve: float = 0.5, phase0: float = 0.0) -> np.ndarray:
    t = np.linspace(0.0, 1.0, n)
    freq = f0 + (f1 - f0) * (t ** curve)
    phase = phase0 + np.cumsum(math.tau * freq / SR)
    return np.sin(phase)


def synth_wet_biomass(n: int, density: int, seed: int, pitch_scale: float = 1.0, crunch: float = 0.5) -> np.ndarray:
    """Signature Prototype wet sinew squelch + chitin snap texture generator."""
    g = _rng(seed)
    out = np.zeros((n, 2), dtype=np.float64)
    dur = n / SR
    for _ in range(density):
        t0 = float(g.uniform(0.0, max(0.01, dur - 0.05)))
        gdur = float(g.uniform(0.014, 0.065))
        gn = max(64, int(gdur * SR))
        gt = np.linspace(0.0, gdur, gn)
        pan = float(g.uniform(-0.75, 0.75))
        is_chitin = g.random() < crunch
        if is_chitin:
            # Crisp sharp chitin/bone lock click
            f0 = float(g.uniform(1400.0, 4800.0)) * pitch_scale
            grain = g.uniform(-1.0, 1.0, gn)
            grain = filt(grain[:, None], "bandpass", (f0 * 0.75, min(SR * 0.45, f0 * 1.35)), order=2)[:, 0]
            env = np.exp(-gt * float(g.uniform(75.0, 180.0)))
            amp = float(g.uniform(0.25, 0.75))
            mix_at(out, stereo(grain * env * amp, pan), t0)
        else:
            # Wet organic squelch bubble/sinew rip (FM pitch-chirped droplet)
            f0 = float(g.uniform(220.0, 950.0)) * pitch_scale
            f1 = f0 * float(g.uniform(0.45, 2.1))
            w = synth_sine_sweep(gn, f0, f1, curve=0.7) * 0.6 + g.uniform(-1.0, 1.0, gn) * 0.4
            w = filt(w[:, None], "bandpass", (max(120.0, min(f0, f1) * 0.7), min(SR * 0.45, max(f0, f1) * 1.5)), order=2)[:, 0]
            env = (1.0 - np.exp(-gt * 280.0)) * np.exp(-gt * float(g.uniform(25.0, 65.0)))
            amp = float(g.uniform(0.28, 0.80))
            mix_at(out, stereo(w * env * amp, pan), t0)
    return out


def urban_reverb(x: np.ndarray, wet: float = 0.28, decay: float = 0.55) -> np.ndarray:
    """Stereo Manhattan street canyon early-reflection + damped tail reverb."""
    taps_l = [(0.019, 0.55), (0.043, 0.42), (0.079, 0.34), (0.131, 0.25), (0.197, 0.17), (0.283, 0.11)]
    taps_r = [(0.023, 0.52), (0.051, 0.40), (0.089, 0.32), (0.149, 0.23), (0.223, 0.16), (0.311, 0.10)]
    rev = np.zeros_like(x)
    damped = filt(x, "lowpass", 3400.0, order=2)
    for delay_s, g in taps_l:
        d = int(delay_s * SR)
        if d < len(x):
            rev[d:, 0] += damped[:-d, 0] * (g * decay)
            rev[d:, 0] += damped[:-d, 1] * (g * decay * 0.35)
    for delay_s, g in taps_r:
        d = int(delay_s * SR)
        if d < len(x):
            rev[d:, 1] += damped[:-d, 1] * (g * decay)
            rev[d:, 1] += damped[:-d, 0] * (g * decay * 0.35)
    return x * (1.0 - wet * 0.35) + rev * wet


def make_seamless_loop(x: np.ndarray, target_sec: float, xfade_sec: float = 0.55) -> np.ndarray:
    """Equal-power crossfade loop fold so end wraps seamlessly into sample 0 with zero click."""
    n_target = int(round(target_sec * SR))
    n_xf = min(int(round(xfade_sec * SR)), n_target // 3)
    need = n_target + n_xf
    if len(x) < need:
        reps = int(math.ceil(need / len(x)))
        x = np.tile(x, (reps, 1))
    body = x[:n_target].copy()
    tail = x[n_target : n_target + n_xf]
    t = np.linspace(0.0, 1.0, n_xf)[:, None]
    fade_in = np.sin(t * math.pi * 0.5)
    fade_out = np.cos(t * math.pi * 0.5)
    body[:n_xf] = body[:n_xf] * fade_in + tail * fade_out
    return body


def master_and_save(
    x: np.ndarray,
    out_path: Path,
    drive: float = 1.15,
    is_loop: bool = False,
    fade_out_sec: float = 0.025,
) -> dict:
    """DC-block, gentle soft-saturation, exact -1.0 dBFS peak normalization, 44.1kHz stereo PCM16 WAV."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    y = np.nan_to_num(x.astype(np.float64), nan=0.0, posinf=0.0, neginf=0.0)
    if y.ndim == 1:
        y = np.stack([y, y], axis=1)

    # Remove DC offset cleanly
    y -= np.mean(y, axis=0, keepdims=True)
    if not is_loop:
        y = filt(y, "highpass", 22.0, order=2)

    # Gentle soft-clip warmth
    if drive > 1.0:
        pre_pk = float(np.max(np.abs(y)))
        if pre_pk > 1e-6:
            y = np.tanh((y / pre_pk) * drive) / math.tanh(drive)

    if not is_loop:
        fi = min(int(0.002 * SR), len(y) // 16)
        fo = min(int(fade_out_sec * SR), len(y) // 4)
        if fi > 0:
            y[:fi] *= np.linspace(0.0, 1.0, fi)[:, None]
        if fo > 0:
            y[-fo:] *= np.linspace(1.0, 0.0, fo)[:, None]

    # Exact -1.0 dBFS peak normalization (0.89125, strictly zero clipping!)
    pk = float(np.max(np.abs(y)))
    if pk < 1e-6:
        raise RuntimeError(f"Silent output detected for {out_path}")
    y = y * (TARGET_PEAK / pk)

    pcm16 = np.clip(np.round(y * 32767.0), -32768, 32767).astype("<i2")
    with wave.open(str(out_path), "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(pcm16.tobytes())

    return {
        "path": out_path,
        "frames": len(pcm16),
        "dur": len(pcm16) / SR,
        "is_loop": is_loop,
    }


# ---------------------------------------------------------------------------
# 3. Sound Bank Generators (All 40 Mastered Prototype WAVs)
# ---------------------------------------------------------------------------
def build_powers_sfx(stems: dict[str, np.ndarray]) -> list[dict]:
    pdir = OUT_ROOT / "sfx" / "powers"
    results: list[dict] = []

    # 1. morph_shift.wav (0.76s): wet sinew rip + chitin lock + dark visceral swell
    n = int(0.76 * SR)
    t = np.linspace(0.0, 0.76, n)
    out = synth_wet_biomass(n, density=36, seed=1001, pitch_scale=1.0, crunch=0.42) * 0.85
    whoosh = swept_bandpass_noise(n, 220.0, 1650.0, 0.75, seed=1002, q_curve=0.7) * (np.exp(-((t - 0.24) ** 2) / 0.035)[:, None])
    sub = stereo(synth_sine_sweep(n, 52.0, 118.0, curve=0.6) * np.sin(math.pi * t / 0.76) * np.exp(-t * 2.2), 0.0)
    out += whoosh * 0.70 + sub * 0.55
    results.append(master_and_save(urban_reverb(out, 0.18), pdir / "morph_shift.wav", drive=1.25))

    # 2-4. claw_slash_{1,2,3}.wav
    claw_cfg = [
        ("claw_slash_1.wav", 0.34, 2400.0, 520.0, 1101, -0.22, 1.05),
        ("claw_slash_2.wav", 0.32, 2900.0, 640.0, 1102, 0.22, 1.18),
        ("claw_slash_3.wav", 0.42, 2100.0, 340.0, 1103, 0.0, 0.88),
    ]
    for fn, dur, f0, f1, seed, pan, pscale in claw_cfg:
        n = int(dur * SR)
        t = np.linspace(0.0, dur, n)
        env = (1.0 - np.exp(-t * 95.0)) * np.exp(-t * (8.5 if dur < 0.38 else 6.2))
        sw = swept_bandpass_noise(n, f0, f1, 0.55, seed=seed, q_curve=0.55) * env[:, None]
        # Metallic chitin harmonic whistle
        ring = synth_sine_sweep(n, f0 * 0.85, f1 * 0.9, curve=0.6) * np.exp(-t * 14.0) * 0.22
        wet = synth_wet_biomass(n, density=14, seed=seed + 50, pitch_scale=pscale, crunch=0.65) * 0.45
        punch = synth_sine_sweep(n, 175.0, 55.0, 0.4) * np.exp(-t * 24.0) * 0.48
        mix = sw * 0.95 + stereo(ring + punch, pan) + wet
        results.append(master_and_save(urban_reverb(mix, 0.16), pdir / fn, drive=1.35))

    # 5-6. blade_cleave_{1,2}.wav
    for idx, (dur, f0, f1, seed) in enumerate([(0.54, 1850.0, 240.0, 1201), (0.60, 1550.0, 195.0, 1202)], start=1):
        n = int(dur * SR)
        t = np.linspace(0.0, dur, n)
        env = (1.0 - np.exp(-t * 65.0)) * np.exp(-t * 4.8)
        air = swept_bandpass_noise(n, f0, f1, 0.65, seed=seed, q_curve=0.5) * env[:, None]
        # Obsidian-steel blade resonance
        metal = (
            synth_sine_sweep(n, 640.0 * (1.0 + 0.08 * idx), 420.0, 0.7) * 0.32
            + synth_sine_sweep(n, 1480.0, 980.0, 0.7) * 0.18
        ) * np.exp(-t * 6.5)
        sub = synth_sine_sweep(n, 145.0, 38.0, 0.42) * np.exp(-t * 11.0) * 0.72
        chitin = synth_wet_biomass(n, density=16, seed=seed + 30, pitch_scale=0.82, crunch=0.72) * 0.40
        mix = air * 0.95 + stereo(metal + sub, 0.08 if idx == 1 else -0.08) + chitin
        results.append(master_and_save(urban_reverb(mix, 0.24), pdir / f"blade_cleave_{idx}.wav", drive=1.40))

    # 7. hammer_slam.wav (0.92s)
    n = int(0.92 * SR)
    t = np.linspace(0.0, 0.92, n)
    out = np.zeros((n, 2), dtype=np.float64)
    exp_stem = extract_peak_slice(stems["oga_explosion"], 0.85, lead_sec=0.008)
    crash_stem = extract_peak_slice(stems["oga_crash"], 0.45, lead_sec=0.005)
    mix_at(out, filt(exp_stem, "lowpass", 1100.0, order=3), 0.0, 0.82)
    mix_at(out, filt(crash_stem, "bandpass", (280.0, 4200.0), order=2), 0.012, 0.55)
    sub = synth_sine_sweep(n, 138.0, 26.0, 0.35) * np.exp(-t * 4.4)
    out += stereo(sub, 0.0) * 0.95
    out += synth_wet_biomass(n, density=22, seed=1301, pitch_scale=0.72, crunch=0.80) * np.exp(-t * 3.8)[:, None] * 0.45
    results.append(master_and_save(urban_reverb(out, 0.32, 0.65), pdir / "hammer_slam.wav", drive=1.45))

    # 8. whip_lash.wav (0.50s)
    n = int(0.50 * SR)
    t = np.linspace(0.0, 0.50, n)
    out = np.zeros((n, 2), dtype=np.float64)
    # Windup zip 0.00..0.16s -> supersonic crack at 0.16s -> barbed chain tail
    zip_n = int(0.18 * SR)
    zip_s = swept_bandpass_noise(zip_n, 380.0, 3200.0, 0.45, seed=1401, q_curve=1.3) * np.linspace(0.1, 1.0, zip_n)[:, None]
    mix_at(out, zip_s, 0.0, 0.72)
    crack_n = int(0.16 * SR)
    ct = np.linspace(0.0, 0.16, crack_n)
    crack_raw = stereo_noise(crack_n, 1402)
    crack = filt(crack_raw, "bandpass", (1600.0, 9500.0), order=2) * np.exp(-ct * 46.0)[:, None]
    crack += stereo(synth_sine_sweep(crack_n, 1100.0, 180.0, 0.3) * np.exp(-ct * 35.0), 0.0) * 0.65
    mix_at(out, crack, 0.15, 1.15)
    tail = synth_wet_biomass(int(0.32 * SR), density=18, seed=1403, pitch_scale=1.35, crunch=0.78)
    mix_at(out, tail, 0.16, 0.55)
    results.append(master_and_save(urban_reverb(out, 0.22), pdir / "whip_lash.wav", drive=1.35))

    # 9. devastator_charge.wav (1.20s)
    n = int(1.20 * SR)
    t = np.linspace(0.0, 1.20, n)
    rise = (t / 1.20) ** 1.45
    drone = (
        synth_sine_sweep(n, 36.0, 142.0, curve=1.5) * 0.75
        + np.tanh(synth_sine_sweep(n, 72.0, 284.0, curve=1.5) * 2.2) * 0.35
    ) * rise * (1.0 - np.exp(-t * 10.0))
    swirl = swept_bandpass_noise(n, 180.0, 2600.0, 0.6, seed=1501, q_curve=1.4) * rise[:, None] * 0.75
    bio = synth_wet_biomass(n, density=55, seed=1502, pitch_scale=1.1, crunch=0.55) * (0.3 + 0.9 * rise)[:, None]
    out = stereo(drone, 0.0) + swirl + bio * 0.75
    # Brief tension vacuum dip in final 40ms
    results.append(master_and_save(urban_reverb(out, 0.25), pdir / "devastator_charge.wav", drive=1.35, fade_out_sec=0.04))

    # 10. devastator_groundspike.wav (1.90s)
    n = int(1.90 * SR)
    t = np.linspace(0.0, 1.90, n)
    out = np.zeros((n, 2), dtype=np.float64)
    exp1 = extract_peak_slice(stems["oga_explosion"], 1.0, lead_sec=0.005)
    exp2 = extract_peak_slice(stems["oga_synth_explosion"], 1.15, lead_sec=0.005)
    exp3 = extract_peak_slice(stems["oga_distant_explosion"], 1.85, lead_sec=0.01)
    mix_at(out, exp1, 0.0, 0.90)
    mix_at(out, pitch_shift_resample(exp2, 0.78), 0.03, 0.75)
    mix_at(out, exp3, 0.08, 0.55)
    # 14 staggered obsidian spike bursts ripping out of asphalt over 0.05..0.55s
    g = _rng(1601)
    for k in range(14):
        st = 0.04 + k * 0.036 + float(g.uniform(-0.01, 0.01))
        sn = int(0.24 * SR)
        st_t = np.linspace(0.0, 0.24, sn)
        spk = swept_bandpass_noise(sn, 2600.0, 420.0, 0.5, seed=1610 + k, q_curve=0.6) * np.exp(-st_t * 14.0)[:, None]
        spk += stereo(synth_sine_sweep(sn, 210.0, 48.0, 0.35) * np.exp(-st_t * 18.0), float(g.uniform(-0.8, 0.8))) * 0.45
        mix_at(out, spk, st, 0.38)
    sub = synth_sine_sweep(n, 115.0, 24.0, 0.32) * np.exp(-t * 2.1)
    out += stereo(sub, 0.0) * 0.95
    out += synth_wet_biomass(n, density=42, seed=1650, pitch_scale=0.80, crunch=0.82) * np.exp(-t * 1.8)[:, None] * 0.42
    results.append(master_and_save(urban_reverb(out, 0.38, 0.72), pdir / "devastator_groundspike.wav", drive=1.50, fade_out_sec=0.12))

    # 11. consume_grab.wav (0.44s)
    n = int(0.44 * SR)
    t = np.linspace(0.0, 0.44, n)
    thud = synth_sine_sweep(n, 165.0, 44.0, 0.35) * np.exp(-t * 14.0) * 0.95
    bio = synth_wet_biomass(n, density=26, seed=1701, pitch_scale=0.88, crunch=0.35) * np.exp(-t * 3.8)[:, None]
    slap = filt(stereo_noise(n, 1702), "bandpass", (320.0, 1800.0), order=2) * np.exp(-t * 26.0)[:, None] * 0.65
    results.append(master_and_save(urban_reverb(stereo(thud, 0.0) + bio + slap, 0.16), pdir / "consume_grab.wav", drive=1.30))

    # 12. consume_absorb.wav (1.18s)
    n = int(1.18 * SR)
    t = np.linspace(0.0, 1.18, n)
    # Intense organic engulfing -> inward suction -> dark harmonic DNA memory absorption tone
    bio = synth_wet_biomass(n, density=72, seed=1801, pitch_scale=0.95, crunch=0.28) * (np.maximum(np.sin(math.pi * t / 1.18), 0.0) ** 0.7)[:, None]
    vortex = swept_bandpass_noise(n, 1400.0, 180.0, 0.7, seed=1802, q_curve=0.9) * np.exp(-((t - 0.55) ** 2) / 0.08)[:, None]
    # Iconic dark harmonic swell (D2 + A2 + F3 eerie organic resonance)
    ch_env = np.exp(-((t - 0.76) ** 2) / 0.055)
    dna_chord = (
        np.sin(math.tau * 73.42 * t) * 0.55
        + np.sin(math.tau * 110.00 * t) * 0.40
        + np.sin(math.tau * 174.61 * t) * 0.25
        + np.sin(math.tau * 293.66 * t) * 0.18
    ) * ch_env
    out = bio * 0.92 + vortex * 0.72 + stereo(dna_chord, 0.0) * 0.70
    results.append(master_and_save(urban_reverb(out, 0.30, 0.62), pdir / "consume_absorb.wav", drive=1.25, fade_out_sec=0.08))

    # 13. disguise_shift.wav (0.68s)
    n = int(round(0.68 * SR))
    t = np.linspace(0.0, 0.68, n)
    env = np.maximum(np.sin(math.pi * t / 0.68), 0.0) ** 0.85
    wash = swept_bandpass_noise(n, 280.0, 2400.0, 0.65, seed=1901, q_curve=0.8) * env[:, None]
    bio = synth_wet_biomass(n, density=24, seed=1902, pitch_scale=1.22, crunch=0.30) * env[:, None]
    settle = filt(stereo_noise(n, 1903), "bandpass", (900.0, 3200.0), order=2) * np.exp(-((t - 0.52) ** 2) / 0.002)[:, None] * 0.45
    results.append(master_and_save(urban_reverb(wash * 0.75 + bio * 0.65 + settle, 0.20), pdir / "disguise_shift.wav", drive=1.20))

    # 14. shield_block.wav (0.46s)
    n = int(0.46 * SR)
    t = np.linspace(0.0, 0.46, n)
    out = np.zeros((n, 2), dtype=np.float64)
    crash = extract_peak_slice(stems["oga_crash"], 0.36, lead_sec=0.004)
    mix_at(out, filt(crash, "bandpass", (320.0, 5200.0), order=2), 0.0, 0.82)
    clang = (np.sin(math.tau * 318.0 * t) * 0.5 + np.sin(math.tau * 587.0 * t) * 0.35 + np.sin(math.tau * 912.0 * t) * 0.20) * np.exp(-t * 14.0)
    thud = synth_sine_sweep(n, 155.0, 48.0, 0.4) * np.exp(-t * 16.0) * 0.85
    out += stereo(clang * 0.55 + thud, 0.0)
    results.append(master_and_save(urban_reverb(out, 0.22), pdir / "shield_block.wav", drive=1.35))

    # 15. armor_equip.wav (0.94s)
    n = int(0.94 * SR)
    t = np.linspace(0.0, 0.94, n)
    out = synth_wet_biomass(n, density=30, seed=2001, pitch_scale=0.72, crunch=0.85) * 0.72
    # Cascading heavy obsidian carapace plates locking shut (5 staggered slams)
    for k, dt in enumerate((0.06, 0.19, 0.32, 0.46, 0.62)):
        pn = int(0.24 * SR)
        pt = np.linspace(0.0, 0.24, pn)
        plate = (
            synth_sine_sweep(pn, 190.0 - k * 18.0, 52.0 - k * 4.0, 0.38) * np.exp(-pt * 18.0) * 0.75
            + np.sin(math.tau * (420.0 + k * 65.0) * pt) * np.exp(-pt * 28.0) * 0.28
        )
        clack = filt(stereo_noise(pn, 2010 + k), "bandpass", (900.0, 4200.0), order=2) * np.exp(-pt * 42.0)[:, None] * 0.55
        mix_at(out, stereo(plate, (k - 2) * 0.22) + clack, dt, 0.70 + k * 0.08)
    results.append(master_and_save(urban_reverb(out, 0.26), pdir / "armor_equip.wav", drive=1.35))

    return results


def build_locomotion_sfx(stems: dict[str, np.ndarray]) -> list[dict]:
    ldir = OUT_ROOT / "sfx" / "locomotion"
    results: list[dict] = []

    # 1. heavy_land_impact.wav (0.95s)
    n = int(0.95 * SR)
    t = np.linspace(0.0, 0.95, n)
    out = np.zeros((n, 2), dtype=np.float64)
    exp_s = extract_peak_slice(stems["oga_explosion"], 0.85, lead_sec=0.005)
    crash_s = extract_peak_slice(stems["oga_crash"], 0.42, lead_sec=0.004)
    mix_at(out, filt(exp_s, "lowpass", 920.0, order=3), 0.0, 0.85)
    mix_at(out, filt(crash_s, "bandpass", (400.0, 5600.0), order=2), 0.008, 0.52)
    sub = synth_sine_sweep(n, 128.0, 28.0, 0.36) * np.exp(-t * 4.6)
    gravel = filt(stereo_noise(n, 2101), "bandpass", (850.0, 6200.0), order=2) * np.exp(-t * 7.5)[:, None] * 0.42
    out += stereo(sub, 0.0) * 0.95 + gravel
    results.append(master_and_save(urban_reverb(out, 0.30, 0.60), ldir / "heavy_land_impact.wav", drive=1.45))

    # 2. super_jump_launch.wav (0.58s)
    n = int(0.58 * SR)
    t = np.linspace(0.0, 0.58, n)
    kick = synth_sine_sweep(n, 135.0, 42.0, 0.35) * np.exp(-t * 14.0) * 0.85
    whoosh = swept_bandpass_noise(n, 160.0, 1450.0, 0.72, seed=2201, q_curve=0.75) * (1.0 - np.exp(-t * 50.0))[:, None] * np.exp(-t * 4.5)[:, None]
    grit = filt(stereo_noise(n, 2202), "bandpass", (1200.0, 5400.0), order=2) * np.exp(-t * 22.0)[:, None] * 0.35
    results.append(master_and_save(urban_reverb(stereo(kick, 0.0) + whoosh * 0.92 + grit, 0.22), ldir / "super_jump_launch.wav", drive=1.30))

    # 3. air_dash_burst.wav (0.40s)
    n = int(0.40 * SR)
    t = np.linspace(0.0, 0.40, n)
    env = (1.0 - np.exp(-t * 95.0)) * np.exp(-t * 7.8)
    jet = swept_bandpass_noise(n, 1950.0, 180.0, 0.65, seed=2301, q_curve=0.45) * env[:, None]
    punch = synth_sine_sweep(n, 220.0, 52.0, 0.38) * np.exp(-t * 16.0) * 0.75
    bio = synth_wet_biomass(n, density=10, seed=2302, pitch_scale=1.15, crunch=0.5) * env[:, None] * 0.30
    results.append(master_and_save(urban_reverb(jet * 0.95 + stereo(punch, 0.0) + bio, 0.18), ldir / "air_dash_burst.wav", drive=1.35))

    # 4. glide_whoosh_loop.wav (3.20s seamless loop)
    wind_stem = extract_steady_slice(stems["oga_Wind"], 0.8, 4.0)
    n_raw = int(4.0 * SR)
    t_raw = np.linspace(0.0, 4.0, n_raw)
    rush = filt(stereo_noise(n_raw, 2401), "bandpass", (140.0, 1150.0), order=3)
    mod = (0.82 + 0.18 * np.sin(math.tau * t_raw * 0.625))[:, None]
    combined = filt(wind_stem, "bandpass", (90.0, 1900.0), order=2) * 0.65 + rush * mod * 0.55
    looped = make_seamless_loop(combined, target_sec=3.20, xfade_sec=0.60)
    results.append(master_and_save(looped, ldir / "glide_whoosh_loop.wav", drive=1.10, is_loop=True))

    # 5-6. wall_run_step_{1,2}.wav
    for idx, (f0, f1, seed) in enumerate([(150.0, 52.0, 2501), (168.0, 58.0, 2502)], start=1):
        n = int(0.19 * SR)
        t = np.linspace(0.0, 0.19, n)
        thud = synth_sine_sweep(n, f0, f1, 0.35) * np.exp(-t * 28.0) * 0.92
        scuff = filt(stereo_noise(n, seed), "bandpass", (650.0, 4200.0), order=2) * np.exp(-t * 32.0)[:, None] * 0.58
        results.append(master_and_save(urban_reverb(stereo(thud, 0.0) + scuff, 0.14), ldir / f"wall_run_step_{idx}.wav", drive=1.30))

    # 7. throw_whoosh.wav (0.46s)
    n = int(0.46 * SR)
    t = np.linspace(0.0, 0.46, n)
    env = (1.0 - np.exp(-t * 45.0)) * np.exp(-t * 6.2)
    sw = swept_bandpass_noise(n, 720.0, 140.0, 0.68, seed=2601, q_curve=0.65) * env[:, None]
    grunt_sub = synth_sine_sweep(n, 140.0, 58.0, 0.5) * np.exp(-t * 14.0) * 0.52
    results.append(master_and_save(urban_reverb(sw * 0.95 + stereo(grunt_sub, 0.0), 0.18), ldir / "throw_whoosh.wav", drive=1.25))

    # 8. car_crash_impact.wav (1.08s)
    n = int(1.08 * SR)
    t = np.linspace(0.0, 1.08, n)
    out = np.zeros((n, 2), dtype=np.float64)
    crash = extract_peak_slice(stems["oga_crash"], 0.60, lead_sec=0.004)
    exp_low = extract_peak_slice(stems["oga_explosion"], 0.72, lead_sec=0.006)
    mix_at(out, crash, 0.0, 0.95)
    mix_at(out, filt(exp_low, "lowpass", 420.0, order=3), 0.005, 0.75)
    # Shattered windshield glass tinkles
    g = _rng(2701)
    for k in range(24):
        gt0 = float(g.uniform(0.02, 0.48))
        gn = int(0.055 * SR)
        gt = np.linspace(0.0, 0.055, gn)
        f_gl = float(g.uniform(3200.0, 8800.0))
        tink = np.sin(math.tau * f_gl * gt) * np.exp(-gt * float(g.uniform(55.0, 120.0)))
        mix_at(out, stereo(tink * 0.16, float(g.uniform(-0.85, 0.85))), gt0)
    results.append(master_and_save(urban_reverb(out, 0.30, 0.62), ldir / "car_crash_impact.wav", drive=1.40, fade_out_sec=0.08))

    return results


def build_combat_sfx(stems: dict[str, np.ndarray]) -> list[dict]:
    cdir = OUT_ROOT / "sfx" / "combat"
    results: list[dict] = []

    # 1. rifle_burst.wav (0.54s): Crisp 3-round M4A1 tactical burst layered from CC0 oga_guns
    n = int(0.54 * SR)
    out = np.zeros((n, 2), dtype=np.float64)
    shot = extract_peak_slice(stems["oga_guns"], 0.24, lead_sec=0.003, skip_start_sec=1.0)
    for k, dt in enumerate((0.0, 0.092, 0.184)):
        var_shot = pitch_shift_resample(shot, 0.98 + k * 0.025)
        mix_at(out, var_shot, dt, 0.90)
        # Sharp supersonic muzzle crack + bolt clack
        sn = int(0.08 * SR)
        st = np.linspace(0.0, 0.08, sn)
        crack = filt(stereo_noise(sn, 3001 + k), "bandpass", (1400.0, 7500.0), order=2) * np.exp(-st * 65.0)[:, None]
        punch = synth_sine_sweep(sn, 260.0, 75.0, 0.3) * np.exp(-st * 48.0)
        mix_at(out, crack * 0.62 + stereo(punch * 0.55, (k - 1) * 0.08), dt)
    results.append(master_and_save(urban_reverb(out, 0.32, 0.60), cdir / "rifle_burst.wav", drive=1.40))

    # 2. tank_cannon.wav (1.38s)
    n = int(1.38 * SR)
    t = np.linspace(0.0, 1.38, n)
    out = np.zeros((n, 2), dtype=np.float64)
    exp1 = extract_peak_slice(stems["oga_explosion"], 0.95, lead_sec=0.004)
    dist = extract_peak_slice(stems["oga_distant_explosion"], 1.32, lead_sec=0.01)
    mix_at(out, exp1, 0.0, 0.95)
    mix_at(out, dist, 0.04, 0.65)
    # 120mm muzzle whip crack + steel barrel ring + sub pressure wave
    crack = filt(stereo_noise(int(0.14 * SR), 3101), "highpass", 950.0, order=2) * np.exp(-np.linspace(0, 0.14, int(0.14 * SR)) * 38.0)[:, None]
    mix_at(out, crack, 0.0, 0.85)
    sub = synth_sine_sweep(n, 145.0, 25.0, 0.30) * np.exp(-t * 3.1)
    breech = np.sin(math.tau * 395.0 * t) * np.exp(-t * 14.0) * 0.18
    out += stereo(sub * 0.95 + breech, 0.0)
    results.append(master_and_save(urban_reverb(out, 0.40, 0.72), cdir / "tank_cannon.wav", drive=1.50, fade_out_sec=0.10))

    # 3. heli_rocket.wav (0.84s)
    n = int(0.84 * SR)
    t = np.linspace(0.0, 0.84, n)
    pop = synth_sine_sweep(int(0.09 * SR), 240.0, 62.0, 0.35) * np.exp(-np.linspace(0, 0.09, int(0.09 * SR)) * 42.0)
    env = (1.0 - np.exp(-t * 45.0)) * np.exp(-t * 3.0)
    exhaust = swept_bandpass_noise(n, 2200.0, 380.0, 0.85, seed=3201, q_curve=0.65) * env[:, None]
    hiss = filt(stereo_noise(n, 3202), "bandpass", (1800.0, 8200.0), order=2) * env[:, None] * 0.45
    out = exhaust * 0.95 + hiss
    mix_at(out, stereo(pop, 0.0), 0.0, 0.85)
    results.append(master_and_save(urban_reverb(out, 0.24), cdir / "heli_rocket.wav", drive=1.35))

    # 4. heli_rotor_loop.wav (3.00s seamless loop): CC0 oga_helicopter + rhythmic Apache 4-blade chop
    heli_stem = extract_steady_slice(stems["oga_helicopter"], 8.0, 3.8)
    n_raw = len(heli_stem)
    t_raw = np.linspace(0.0, n_raw / SR, n_raw)
    # 18.67 Hz blade-pass rhythmic thump (exact integer 56 cycles in 3.00s!)
    blade_hz = 56.0 / 3.0
    chop = np.power(0.5 + 0.5 * np.sin(math.tau * blade_hz * t_raw), 2.5)[:, None]
    thump_noise = filt(stereo_noise(n_raw, 3301), "lowpass", 240.0, order=3) * chop
    turbine = stereo(np.sin(math.tau * 380.0 * t_raw) * 0.06 + np.sin(math.tau * 760.0 * t_raw) * 0.03, 0.0)
    raw_heli = heli_stem * 0.72 + thump_noise * 0.85 + turbine
    looped = make_seamless_loop(raw_heli, target_sec=3.00, xfade_sec=0.50)
    results.append(master_and_save(looped, cdir / "heli_rotor_loop.wav", drive=1.20, is_loop=True))

    # 5. tank_engine_loop.wav (3.20s seamless loop): Abrams turbine whine + heavy diesel/track rumble
    n_raw = int(4.0 * SR)
    t_raw = np.linspace(0.0, 4.0, n_raw)
    # Exact harmonic ratios for clean seamless wrap
    idle_lfo = 0.88 + 0.12 * np.sin(math.tau * 1.25 * t_raw)
    diesel = (
        np.sin(math.tau * 37.5 * t_raw) * 0.65
        + np.tanh(np.sin(math.tau * 75.0 * t_raw) * 2.4) * 0.45
        + np.sin(math.tau * 112.5 * t_raw) * 0.22
    ) * idle_lfo
    turbine = np.sin(math.tau * 460.0 * t_raw) * 0.07 + np.sin(math.tau * 920.0 * t_raw) * 0.03
    track_rattle = filt(stereo_noise(n_raw, 3401), "bandpass", (85.0, 480.0), order=3) * (0.7 + 0.3 * np.sin(math.tau * 12.5 * t_raw))[:, None]
    raw_tank = stereo(diesel * 0.75 + turbine, 0.0) + track_rattle * 0.65
    looped = make_seamless_loop(raw_tank, target_sec=3.20, xfade_sec=0.55)
    results.append(master_and_save(looped, cdir / "tank_engine_loop.wav", drive=1.25, is_loop=True))

    # 6. explosion_heavy.wav (1.75s)
    n = int(1.75 * SR)
    t = np.linspace(0.0, 1.75, n)
    out = np.zeros((n, 2), dtype=np.float64)
    exp1 = extract_peak_slice(stems["oga_explosion"], 1.0, lead_sec=0.004)
    exp2 = extract_peak_slice(stems["oga_synth_explosion"], 1.20, lead_sec=0.005)
    dist = extract_peak_slice(stems["oga_distant_explosion"], 1.70, lead_sec=0.01)
    mix_at(out, exp1, 0.0, 0.92)
    mix_at(out, pitch_shift_resample(exp2, 0.82), 0.025, 0.78)
    mix_at(out, dist, 0.06, 0.60)
    sub = synth_sine_sweep(n, 118.0, 24.0, 0.30) * np.exp(-t * 2.2)
    fire_crackle = filt(stereo_noise(n, 3501), "bandpass", (600.0, 4600.0), order=2) * np.exp(-t * 2.6)[:, None] * 0.35
    out += stereo(sub, 0.0) * 0.95 + fire_crackle
    results.append(master_and_save(urban_reverb(out, 0.38, 0.72), cdir / "explosion_heavy.wav", drive=1.50, fade_out_sec=0.14))

    # 7. explosion_distant.wav (2.40s)
    n = int(2.40 * SR)
    t = np.linspace(0.0, 2.40, n)
    out = np.zeros((n, 2), dtype=np.float64)
    dist = extract_peak_slice(stems["oga_distant_explosion"], 2.35, lead_sec=0.015)
    mix_at(out, filt(dist, "lowpass", 680.0, order=3), 0.0, 0.95)
    sub = synth_sine_sweep(n, 78.0, 24.0, 0.35) * np.exp(-t * 1.55)
    out += stereo(sub, 0.0) * 0.55
    results.append(master_and_save(urban_reverb(out, 0.45, 0.82), cdir / "explosion_distant.wav", drive=1.25, fade_out_sec=0.18))

    # 8. hunter_roar.wav (1.48s): Pitch-dropped CC0 oga_monster2 + guttural sub growl + wet rasp
    n = int(1.48 * SR)
    t = np.linspace(0.0, 1.48, n)
    out = np.zeros((n, 2), dtype=np.float64)
    m_slice = extract_peak_slice(stems["oga_monster2"], 1.12, lead_sec=0.02)
    m_deep = pitch_shift_resample(m_slice, 0.78)
    mix_at(out, m_deep, 0.0, 0.95)
    mix_at(out, filt(pitch_shift_resample(m_slice, 0.56), "lowpass", 420.0, order=2), 0.02, 0.65)
    # Guttural chest sub-bellow
    env = (1.0 - np.exp(-t * 14.0)) * np.exp(-t * 1.85)
    growl_f = 95.0 - 38.0 * (t / 1.48) + 12.0 * np.sin(math.tau * 22.0 * t)
    growl = np.tanh(np.sin(np.cumsum(math.tau * growl_f / SR)) * 2.8) * env * 0.42
    out += stereo(growl, 0.0)
    results.append(master_and_save(urban_reverb(out, 0.34, 0.68), cdir / "hunter_roar.wav", drive=1.40, fade_out_sec=0.10))

    # 9. walker_groan.wav (1.18s): CC0 oga_zombie_pain darkened + necrotic rasp
    n = int(1.18 * SR)
    t = np.linspace(0.0, 1.18, n)
    z_slice = extract_peak_slice(stems["oga_zombie_pain"], 1.05, lead_sec=0.02)
    z_dark = pitch_shift_resample(z_slice, 0.88)
    out = np.zeros((n, 2), dtype=np.float64)
    mix_at(out, filt(z_dark, "lowpass", 2800.0, order=2), 0.0, 0.95)
    rasp = filt(stereo_noise(n, 3601), "bandpass", (280.0, 1100.0), order=2) * np.sin(math.pi * t / 1.18)[:, None] * 0.14
    out += rasp
    results.append(master_and_save(urban_reverb(out, 0.24, 0.50), cdir / "walker_groan.wav", drive=1.20, fade_out_sec=0.08))

    # 10. alert_siren.wav (2.20s): Layered CC0 oga_siren + military quarantine wail
    n = int(2.20 * SR)
    t = np.linspace(0.0, 2.20, n)
    out = np.zeros((n, 2), dtype=np.float64)
    s_slice = extract_peak_slice(stems["oga_siren"], 2.15, lead_sec=0.10, skip_start_sec=4.0)
    mix_at(out, filt(s_slice, "bandpass", (240.0, 2800.0), order=2), 0.0, 0.58)
    # Iconic military quarantine sweep siren
    wail_f = 420.0 + 260.0 * np.sin(math.tau * 0.55 * t - 0.5)
    ph = np.cumsum(math.tau * wail_f / SR)
    horn = (np.sin(ph) * 0.65 + np.sin(2.0 * ph) * 0.25 + np.sin(3.0 * ph) * 0.12)
    env = (1.0 - np.exp(-t * 8.0)) * np.minimum(1.0, (2.20 - t) / 0.25)
    out += stereo(horn * env * 0.65, 0.0)
    results.append(master_and_save(urban_reverb(out, 0.36, 0.70), cdir / "alert_siren.wav", drive=1.25, fade_out_sec=0.15))

    # 11. strike_team_klaxon.wav (1.85s): Urgent dual-pulse Blackwatch military klaxon + radio static
    n = int(1.85 * SR)
    t = np.linspace(0.0, 1.85, n)
    out = np.zeros((n, 2), dtype=np.float64)
    for dt in (0.04, 0.62, 1.20):
        pn = int(0.42 * SR)
        pt = np.linspace(0.0, 0.42, pn)
        penv = (1.0 - np.exp(-pt * 65.0)) * np.minimum(1.0, (0.42 - pt) / 0.05)
        # Dual dissonant brassy military horn (392 Hz + 494 Hz)
        tone = (
            np.tanh(np.sin(math.tau * 392.0 * pt) * 2.2) * 0.55
            + np.tanh(np.sin(math.tau * 493.88 * pt) * 2.0) * 0.42
            + np.sin(math.tau * 196.0 * pt) * 0.35
        ) * penv
        mix_at(out, stereo(tone, 0.0), dt, 0.78)
    # Subtle tactical radio squelch burst at start
    sq_n = int(0.08 * SR)
    sq = filt(stereo_noise(sq_n, 3701), "bandpass", (1200.0, 4200.0), order=2) * np.hanning(sq_n)[:, None] * 0.32
    mix_at(out, sq, 0.0, 1.0)
    results.append(master_and_save(urban_reverb(out, 0.28, 0.55), cdir / "strike_team_klaxon.wav", drive=1.30, fade_out_sec=0.08))

    # 12. ui_wheel_tick.wav (0.09s): Crisp tactile organic-mechanical click
    n = int(0.09 * SR)
    t = np.linspace(0.0, 0.09, n)
    click = (
        synth_sine_sweep(n, 880.0, 210.0, 0.3) * np.exp(-t * 95.0) * 0.75
        + np.sin(math.tau * 1950.0 * t) * np.exp(-t * 140.0) * 0.32
    )
    snap = filt(stereo_noise(n, 3801), "bandpass", (1600.0, 5200.0), order=2) * np.exp(-t * 110.0)[:, None] * 0.40
    results.append(master_and_save(stereo(click, 0.0) + snap, cdir / "ui_wheel_tick.wav", drive=1.15, fade_out_sec=0.015))

    # 13. ui_upgrade_unlock.wav (0.88s): Dark DNA-evolution harmonic swell + crisp lock
    n = int(0.88 * SR)
    t = np.linspace(0.0, 0.88, n)
    hit = synth_sine_sweep(n, 165.0, 55.0, 0.4) * np.exp(-t * 9.5) * 0.75
    chord_env = (1.0 - np.exp(-t * 18.0)) * np.exp(-t * 3.1)
    # Dark D-minor-9 viral tech resonance
    chord = (
        np.sin(math.tau * 146.83 * t) * 0.50
        + np.sin(math.tau * 220.00 * t) * 0.38
        + np.sin(math.tau * 293.66 * t) * 0.26
        + np.sin(math.tau * 329.63 * t) * 0.16
        + np.sin(math.tau * 587.33 * t) * 0.12 * np.exp(-t * 5.0)
    ) * chord_env
    bio = synth_wet_biomass(n, density=14, seed=3901, pitch_scale=1.35, crunch=0.75) * np.exp(-t * 4.5)[:, None] * 0.28
    results.append(master_and_save(urban_reverb(stereo(hit + chord, 0.0) + bio, 0.28, 0.60), cdir / "ui_upgrade_unlock.wav", drive=1.18, fade_out_sec=0.08))

    # 14. mission_complete.wav (2.15s): Dark cinematic Prototype resolution brass/sub sting
    n = int(2.15 * SR)
    t = np.linspace(0.0, 2.15, n)
    # Two-beat dark percussive hit + low brooding brassy D-minor-add9 pad
    out = np.zeros((n, 2), dtype=np.float64)
    for dt, f_hit in ((0.0, 110.0), (0.28, 82.4)):
        hn = int(0.45 * SR)
        ht = np.linspace(0.0, 0.45, hn)
        drum = synth_sine_sweep(hn, f_hit, 32.0, 0.38) * np.exp(-ht * 7.5)
        mix_at(out, stereo(drum, 0.0), dt, 0.85)
    pad_env = (1.0 - np.exp(-t * 4.5)) * np.exp(-t * 1.15)
    l_pad = (
        np.tanh(np.sin(math.tau * 73.42 * t) * 1.6) * 0.55
        + np.sin(math.tau * 146.83 * t) * 0.35
        + np.sin(math.tau * 220.00 * t) * 0.26
        + np.sin(math.tau * 261.63 * t) * 0.18
    ) * pad_env
    r_pad = (
        np.tanh(np.sin(math.tau * 73.60 * t) * 1.6) * 0.55
        + np.sin(math.tau * 147.10 * t) * 0.35
        + np.sin(math.tau * 220.40 * t) * 0.26
        + np.sin(math.tau * 329.63 * t) * 0.16
    ) * pad_env
    out += np.stack([l_pad, r_pad], axis=1) * 0.72
    results.append(master_and_save(urban_reverb(out, 0.38, 0.75), cdir / "mission_complete.wav", drive=1.22, fade_out_sec=0.20))

    return results


def build_ambience_loops(stems: dict[str, np.ndarray]) -> list[dict]:
    adir = OUT_ROOT / "ambience"
    results: list[dict] = []

    # 1. manhattan_green_city_loop.wav (8.00s seamless loop): overcast wind + urban traffic wash + faint distant siren
    raw_sec = 9.2
    n_raw = int(round(raw_sec * SR))
    t_raw = np.linspace(0.0, raw_sec, n_raw)
    wind = extract_steady_slice(stems["oga_Wind"], 0.6, raw_sec)[:n_raw]
    traffic = filt(stereo_noise(n_raw, 4001), "bandpass", (55.0, 380.0), order=3) * (0.78 + 0.22 * np.sin(math.tau * t_raw / 4.0))[:, None]
    air = filt(stereo_noise(n_raw, 4002), "bandpass", (260.0, 1200.0), order=2) * 0.20
    out = filt(wind, "bandpass", (80.0, 1600.0), order=2) * 0.62 + traffic * 0.58 + air
    # Faint distant echoing NYC siren tucked into background
    siren_far = extract_peak_slice(stems["oga_siren"], 3.2, lead_sec=0.3, skip_start_sec=6.0)
    mix_at(out, filt(siren_far, "bandpass", (320.0, 1400.0), order=2), 2.2, 0.16)
    looped = make_seamless_loop(urban_reverb(out, 0.35, 0.70), target_sec=8.00, xfade_sec=1.00)
    results.append(master_and_save(looped, adir / "manhattan_green_city_loop.wav", drive=1.10, is_loop=True))

    # 2. manhattan_red_infected_loop.wav (8.00s seamless loop): eerie smog wind + distant skirmish/roar + hive sub-pulse
    raw_sec = 9.2
    n_raw = int(round(raw_sec * SR))
    t_raw = np.linspace(0.0, raw_sec, n_raw)
    wind2 = pitch_shift_resample(extract_steady_slice(stems["oga_Wind2"], 0.6, raw_sec), 0.76)[:n_raw]
    if len(wind2) < n_raw:
        wind2 = np.pad(wind2, ((0, n_raw - len(wind2)), (0, 0)))
    # Sub-audible pulsing organic Hive heartbeat drone (0.75 Hz = exact 6 cycles in 8.0s)
    hive_pulse = (0.55 + 0.45 * np.sin(math.tau * 0.75 * t_raw)) * np.sin(math.tau * 44.0 * t_raw)
    out = filt(wind2, "lowpass", 1100.0, order=2) * 0.58 + stereo(hive_pulse * 0.32, 0.0)
    # Distant muffled battle texture: far gunfire + far boom + far monster howl
    far_boom = filt(extract_peak_slice(stems["oga_distant_explosion"], 2.2, lead_sec=0.05), "lowpass", 420.0, order=3)
    far_gun = filt(extract_peak_slice(stems["oga_guns"], 0.55, lead_sec=0.02, skip_start_sec=3.0), "bandpass", (280.0, 1500.0), order=2)
    far_roar = filt(pitch_shift_resample(extract_peak_slice(stems["oga_monster2"], 1.3, lead_sec=0.05), 0.74), "bandpass", (140.0, 950.0), order=2)
    mix_at(out, far_boom, 1.3, 0.34)
    mix_at(out, far_gun, 3.8, 0.22)
    mix_at(out, far_roar, 5.4, 0.26)
    looped = make_seamless_loop(urban_reverb(out, 0.45, 0.78), target_sec=8.00, xfade_sec=1.00)
    results.append(master_and_save(looped, adir / "manhattan_red_infected_loop.wav", drive=1.15, is_loop=True))

    # 3. combat_tension_loop.wav (6.00s exact 120 BPM = 12 beats seamless dark Prototype percussive pulse)
    dur = 6.00
    n_raw = int(6.80 * SR)
    t_raw = np.linspace(0.0, 6.80, n_raw)
    out = np.zeros((n_raw, 2), dtype=np.float64)
    # Brooding D1 (36.71 Hz) + A1 (55.0 Hz) distorted tension bass pulse locked to 120 BPM
    bass_env = 0.55 + 0.45 * np.power(0.5 + 0.5 * np.sin(math.tau * 2.0 * t_raw - 0.4), 2.0)
    bass = (
        np.tanh(np.sin(math.tau * 36.71 * t_raw) * 2.0) * 0.50
        + np.sin(math.tau * 73.42 * t_raw) * 0.24
        + np.sin(math.tau * 110.0 * t_raw) * 0.12
    ) * bass_env
    out += stereo(bass * 0.62, 0.0)
    # Dark taiko/toms & industrial percussion pattern (16th-note grid @ 120 BPM = 0.125s step)
    step = 0.125
    kick_steps = {0, 3, 6, 8, 10, 14}
    tom_steps = {2, 7, 11, 15}
    for bar in range(4):
        for s in range(16):
            tt = (bar * 16 + s) * step
            if tt >= 6.6:
                break
            if s in kick_steps:
                kn = int(0.18 * SR)
                kt = np.linspace(0.0, 0.18, kn)
                k_sig = synth_sine_sweep(kn, 115.0, 36.0, 0.35) * np.exp(-kt * 16.0)
                mix_at(out, stereo(k_sig, 0.0), tt, 0.78 if s in (0, 8) else 0.55)
            if s in tom_steps:
                tn = int(0.14 * SR)
                tt_a = np.linspace(0.0, 0.14, tn)
                tom = synth_sine_sweep(tn, 175.0 if s % 2 == 0 else 148.0, 68.0, 0.4) * np.exp(-tt_a * 20.0)
                mix_at(out, stereo(tom, -0.35 if s in (2, 11) else 0.35), tt, 0.48)
            # Tight dark metallic tick on every 8th note
            if s % 2 == 0:
                hn = int(0.045 * SR)
                ht = np.linspace(0.0, 0.045, hn)
                tick = filt(stereo_noise(hn, 4100 + bar * 16 + s), "bandpass", (2400.0, 7200.0), order=2) * np.exp(-ht * 85.0)[:, None]
                mix_at(out, tick, tt, 0.24 if s % 4 == 0 else 0.14)
    # Fold exact 6.000s (beat-aligned 0.50s xfade = 1 beat!)
    looped = make_seamless_loop(urban_reverb(out, 0.22, 0.50), target_sec=dur, xfade_sec=0.50)
    results.append(master_and_save(looped, adir / "combat_tension_loop.wav", drive=1.22, is_loop=True))

    return results


# ---------------------------------------------------------------------------
# 4. Strict Automated WAV Validation Suite
# ---------------------------------------------------------------------------
def validate_wav(entry: dict) -> tuple[bool, str]:
    p: Path = entry["path"]
    is_loop: bool = entry["is_loop"]
    with wave.open(str(p), "rb") as wf:
        ch = wf.getnchannels()
        sw = wf.getsampwidth()
        sr = wf.getframerate()
        frames = wf.getnframes()
        raw = wf.readframes(frames)

    arr = np.frombuffer(raw, dtype="<i2").reshape(-1, ch).astype(np.float64) / 32768.0
    dur = frames / float(sr)
    peak = float(np.max(np.abs(arr)))
    peak_db = 20.0 * math.log10(max(peak, 1e-9))
    rms = float(np.sqrt(np.mean(arr ** 2)))
    rms_db = 20.0 * math.log10(max(rms, 1e-9))
    has_nan = bool(np.any(~np.isfinite(arr)))
    clipped = int(np.sum(np.abs(np.frombuffer(raw, dtype="<i2")) >= 32767))
    loop_jump = float(np.max(np.abs(arr[0] - arr[-1]))) if is_loop else 0.0

    ok = (
        sr == SR
        and ch == 2
        and sw == 2
        and frames > 1000
        and not has_nan
        and clipped == 0
        and (-1.3 <= peak_db <= -0.7)
        and rms > 0.02
        and (not is_loop or loop_jump < 0.08)
    )
    tag = "PASS" if ok else "FAIL"
    loop_str = f" loop_jmp={loop_jump:.4f}" if is_loop else ""
    rel = str(p.relative_to(ROOT))
    line = f"[{tag}] {rel:52s} | {dur:5.2f}s | {sr}Hz {ch}ch | pk={peak_db:+5.2f}dB rms={rms_db:+5.1f}dB clip={clipped}{loop_str}"
    return ok, line


def main() -> int:
    stems = ensure_cc0_stems()
    built: list[dict] = []
    built.extend(build_powers_sfx(stems))
    built.extend(build_locomotion_sfx(stems))
    built.extend(build_combat_sfx(stems))
    built.extend(build_ambience_loops(stems))

    print(f"\n=== WS5 AUDIO VALIDATION REPORT ({len(built)} WAV FILES) ===")
    all_ok = True
    for entry in built:
        ok, line = validate_wav(entry)
        print(line)
        if not ok:
            all_ok = False
    print(f"SUMMARY: {sum(1 for e in built if validate_wav(e)[0])}/{len(built)} PASSED")
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
