#!/usr/bin/env python3
"""WS4 Manhattan Environment, HDRI, PBR Texture & Prop Remodeling Pipeline.

Run via:
    uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_env_props.py

Caches all raw CC0 Poly Haven / AmbientCG archives strictly under `.tmp/cc0_cache/ws4/`
(NEVER inside `res://assets/`). Exports:
  - assets/hdri/manhattan_overcast.hdr
  - assets/hdri/manhattan_infected_smog.hdr
  - assets/textures/pbr/{asphalt_nyc,sidewalk_nyc,rooftop_tar,facade_brick_nyc,
                         facade_limestone_nyc,facade_curtainwall_nyc,biomass_tissue}_{albedo,normal,roughness}.png
  - assets/remodeled/props/*.glb (18 Prototype-faithful Manhattan, Red Zone Hive & Checkpoint props)
  - assets/remodeled/props/LICENSE_NOTES.md
"""

from __future__ import annotations

import argparse
import io
import json
import math
import os
import random
import shutil
import struct
import sys
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / ".tmp" / "cc0_cache" / "ws4"
REMASTER_CACHE_DIR = ROOT / ".tmp" / "cc0_cache" / "remaster_world"
STUDIO_SRC_DIR = REMASTER_CACHE_DIR / "studio_sources"
HDRI_OUT_DIR = ROOT / "assets" / "hdri"
PBR_OUT_DIR = ROOT / "assets" / "textures" / "pbr"
PROPS_OUT_DIR = ROOT / "assets" / "remodeled" / "props"
LOCAL_PROPS_DIR = ROOT / "assets" / "models" / "props"
TEX_CACHE_DIR = REMASTER_CACHE_DIR / "derived_tex"

USER_AGENT = "BlacklightWS4Remodeler/1.0"

PH_HDRIS = {
    "manhattan_overcast.hdr": "kloofendal_overcast_puresky",
    "manhattan_infected_smog.hdr": "wasteland_clouds_puresky",
}

PH_TEXTURES = [
    "asphalt_04",
    "concrete_pavement_02",
    "brick_wall_005",
    "concrete_wall_008",
    "rusty_metal_02",
    "corrugated_iron_02",
    "metal_plate_02",
    "bark_platanus",
    "brown_mud_02",
    "gravel_road",
]

ACG_TEXTURES = [
    "Ground093A",
    "Asphalt031",
    "Concrete048",
    "Bricks097",
]

PH_MODELS = [
    "tree_small_02",
    "island_tree_01",
    "modular_fire_escape",
    "exterior_aircon_unit",
    "modular_airduct_circular_01",
    "street_lamp_01",
    "old_military_crate",
    "ammo_box",
    "boulder_01",
    "concrete_road_barrier",
    "cement_bag",
    "flood_lights",
    "modular_chainlink_fence",
]


# ---------------------------------------------------------------------------
# Download & CC0 Cache Helpers
# ---------------------------------------------------------------------------

def fetch_bytes(url: str, retries: int = 4, timeout: float = 45.0) -> bytes:
    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, OSError) as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(1.5 * attempt)
    raise RuntimeError(f"Failed to download {url}: {last_err}")


def fetch_json(url: str) -> dict[str, Any]:
    return json.loads(fetch_bytes(url, timeout=25.0).decode("utf-8"))


def download_file(url: str, dest: Path, force: bool = False) -> bool:
    if not force and dest.exists() and dest.stat().st_size > 0:
        return False
    dest.parent.mkdir(parents=True, exist_ok=True)
    data = fetch_bytes(url, timeout=90.0)
    tmp = dest.with_suffix(dest.suffix + ".part")
    tmp.write_bytes(data)
    tmp.replace(dest)
    return True


def fetch_hdris(force: bool = False) -> None:
    print("\n=== [Stage 1] Fetching CC0 Daylight Overcast & Infected Smog HDRIs ===")
    HDRI_OUT_DIR.mkdir(parents=True, exist_ok=True)
    for out_name, ph_id in PH_HDRIS.items():
        dest = HDRI_OUT_DIR / out_name
        if not force and dest.exists() and dest.stat().st_size > 0:
            print(f"  [HDRI] cached: {dest.relative_to(ROOT)} ({dest.stat().st_size // 1024} KB)")
            continue
        meta = fetch_json(f"https://api.polyhaven.com/files/{ph_id}")
        url = meta["hdri"]["2k"]["hdr"]["url"]
        changed = download_file(url, dest, force=force)
        tag = "downloaded" if changed else "cached"
        print(f"  [HDRI] {tag}: {dest.relative_to(ROOT)} ({dest.stat().st_size // 1024} KB)")


def _pick_ph_map_url(section: dict[str, Any], preferred_res: str = "1k") -> tuple[str, str]:
    block = section.get(preferred_res) or section.get("2k")
    if not block:
        raise KeyError(f"Missing {preferred_res} block in Poly Haven texture metadata")
    for fmt in ("png", "jpg"):
        if fmt in block and "url" in block[fmt]:
            return fmt, block[fmt]["url"]
    raise KeyError(f"No png/jpg url found in {list(block.keys())}")


def fetch_cc0_texture_sources(force: bool = False) -> None:
    print("\n=== [Stage 2A] Caching CC0 Poly Haven & AmbientCG PBR Sources ===")
    ph_tex_root = CACHE_DIR / "polyhaven_tex"
    for tid in PH_TEXTURES:
        tdir = ph_tex_root / tid
        if not force and all((tdir / f"{ch}.jpg").exists() or (tdir / f"{ch}.png").exists() for ch in ("albedo", "normal", "roughness")):
            print(f"  [PH TEX] cached: {tid}")
            continue
        meta = fetch_json(f"https://api.polyhaven.com/files/{tid}")
        for local_ch, ph_ch in (("albedo", "Diffuse"), ("normal", "nor_gl"), ("roughness", "Rough")):
            ext, url = _pick_ph_map_url(meta[ph_ch], "1k")
            download_file(url, tdir / f"{local_ch}.{ext}", force=force)
        print(f"  [PH TEX] ready: {tid}")

    acg_root = CACHE_DIR / "ambientcg"
    for aid in ACG_TEXTURES:
        adir = acg_root / aid
        marker = adir / ".extracted"
        if not force and marker.exists():
            print(f"  [ACG TEX] cached: {aid}")
            continue
        zpath = acg_root / f"{aid}_1K-PNG.zip"
        url = f"https://ambientcg.com/get?file={aid}_1K-PNG.zip"
        download_file(url, zpath, force=force)
        adir.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(zpath, "r") as zf:
            for member in zf.namelist():
                if member.lower().endswith((".png", ".jpg")):
                    out_p = adir / Path(member).name
                    out_p.write_bytes(zf.read(member))
        marker.write_text("ok", encoding="utf-8")
        print(f"  [ACG TEX] extracted: {aid}")


def fetch_ph_model(model_id: str, force: bool = False) -> Path:
    # Prefer existing local repo Poly Haven glTF if already present (read-only reuse!)
    local_gltf = LOCAL_PROPS_DIR / model_id / f"{model_id}_1k.gltf"
    if local_gltf.exists():
        return local_gltf

    mdir = CACHE_DIR / "polyhaven_models" / model_id
    gltf_path = mdir / f"{model_id}_1k.gltf"
    marker = mdir / ".complete"
    if not force and gltf_path.exists() and marker.exists():
        return gltf_path

    meta = fetch_json(f"https://api.polyhaven.com/files/{model_id}")
    g1k = meta["gltf"]["1k"]["gltf"]
    download_file(g1k["url"], gltf_path, force=force)
    for rel_path, inc_meta in g1k.get("include", {}).items():
        download_file(inc_meta["url"], mdir / rel_path, force=force)
    marker.write_text("ok", encoding="utf-8")
    print(f"  [PH MODEL] cached: {model_id}")
    return gltf_path


# ---------------------------------------------------------------------------
# Seamless 1024x1024 PBR Texture Grading & Synthesis
# ---------------------------------------------------------------------------

def _load_rgb(path: Path, size: int = 1024) -> np.ndarray:
    img = Image.open(path).convert("RGB").resize((size, size), Image.Resampling.LANCZOS)
    return np.asarray(img, dtype=np.float32) / 255.0


def _load_gray(path: Path, size: int = 1024) -> np.ndarray:
    img = Image.open(path).convert("L").resize((size, size), Image.Resampling.LANCZOS)
    return np.asarray(img, dtype=np.float32) / 255.0


def _find_ph_ch(tid: str, ch: str) -> Path:
    tdir = CACHE_DIR / "polyhaven_tex" / tid
    for ext in ("png", "jpg"):
        p = tdir / f"{ch}.{ext}"
        if p.exists():
            return p
    raise FileNotFoundError(f"Missing Poly Haven cached texture {tid}/{ch}")


def _find_acg_ch(aid: str, suffix_tokens: tuple[str, ...]) -> Path:
    adir = CACHE_DIR / "ambientcg" / aid
    for p in sorted(adir.iterdir()):
        low = p.name.lower()
        if any(tok in low for tok in suffix_tokens):
            return p
    raise FileNotFoundError(f"Missing AmbientCG map {aid} matching {suffix_tokens}")


def _save_rgb(arr: np.ndarray, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    clamped = np.clip(arr * 255.0, 0.0, 255.0).astype(np.uint8)
    Image.fromarray(clamped, mode="RGB").save(path, format="PNG", optimize=True)


def _save_gray(arr: np.ndarray, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    clamped = np.clip(arr * 255.0, 0.0, 255.0).astype(np.uint8)
    Image.fromarray(clamped, mode="L").save(path, format="PNG", optimize=True)


def _tileable_fbm(size: int, seed: int, octaves: list[tuple[int, float]]) -> np.ndarray:
    """Periodic multi-octave value noise that wraps cleanly across [0, size)."""
    rng = np.random.default_rng(seed)
    out = np.zeros((size, size), dtype=np.float32)
    total_w = 0.0
    yy, xx = np.mgrid[0:size, 0:size]
    for freq, amp in octaves:
        grid = rng.random((freq, freq), dtype=np.float32)
        u = (xx.astype(np.float32) / size) * freq
        v = (yy.astype(np.float32) / size) * freq
        x0 = np.floor(u).astype(np.int32) % freq
        y0 = np.floor(v).astype(np.int32) % freq
        x1 = (x0 + 1) % freq
        y1 = (y0 + 1) % freq
        fx = u - np.floor(u)
        fy = v - np.floor(v)
        sx = fx * fx * (3.0 - 2.0 * fx)
        sy = fy * fy * (3.0 - 2.0 * fy)
        n00 = grid[y0, x0]
        n10 = grid[y0, x1]
        n01 = grid[y1, x0]
        n11 = grid[y1, x1]
        nx0 = n00 * (1.0 - sx) + n10 * sx
        nx1 = n01 * (1.0 - sx) + n11 * sx
        out += (nx0 * (1.0 - sy) + nx1 * sy) * amp
        total_w += amp
    return out / max(total_w, 1e-6)


def _height_to_normal(height: np.ndarray, strength: float = 2.2) -> np.ndarray:
    """Periodic Sobel height->OpenGL tangent-space normal map in [0, 1]."""
    gx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * strength
    gy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * strength
    nx = -gx
    ny = gy  # OpenGL +Y up
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    return np.stack([(nx * inv_len) * 0.5 + 0.5, (ny * inv_len) * 0.5 + 0.5, (nz * inv_len) * 0.5 + 0.5], axis=-1)


def _blend_normals(n1: np.ndarray, n2: np.ndarray, weight2: float = 0.5) -> np.ndarray:
    v1 = n1 * 2.0 - 1.0
    v2 = n2 * 2.0 - 1.0
    v = np.stack([
        v1[..., 0] + v2[..., 0] * weight2,
        v1[..., 1] + v2[..., 1] * weight2,
        np.maximum(v1[..., 2], 0.1),
    ], axis=-1)
    norm = np.linalg.norm(v, axis=-1, keepdims=True) + 1e-8
    return np.clip((v / norm) * 0.5 + 0.5, 0.0, 1.0)


def _desaturate(rgb: np.ndarray, keep_sat: float) -> np.ndarray:
    lum = rgb[..., 0:1] * 0.299 + rgb[..., 1:2] * 0.587 + rgb[..., 2:3] * 0.114
    return lum * (1.0 - keep_sat) + rgb * keep_sat


def _box_blur_periodic(arr: np.ndarray, radius: int) -> np.ndarray:
    """Fast separable periodic box blur on 2D float32 array (wraps seamlessly across edges)."""
    if radius <= 0:
        return arr.copy()
    k = 2 * radius + 1
    # Horizontal
    p = np.pad(arr, ((0, 0), (radius, radius)), mode="wrap")
    cs = np.cumsum(np.pad(p, ((0, 0), (1, 0)), mode="constant"), axis=1)
    h = (cs[:, k:] - cs[:, :-k]) / float(k)
    # Vertical
    p2 = np.pad(h, ((radius, radius), (0, 0)), mode="wrap")
    cs2 = np.cumsum(np.pad(p2, ((1, 0), (0, 0)), mode="constant"), axis=0)
    return ((cs2[k:, :] - cs2[:-k, :]) / float(k)).astype(np.float32)


def _multiscale_normal(height: np.ndarray, fine_s: float = 2.6, mid_s: float = 1.8, broad_s: float = 1.1) -> np.ndarray:
    """Multi-scale periodic Sobel tangent-space OpenGL normal map for photorealistic relief."""
    n_fine = _height_to_normal(height, fine_s)
    n_mid = _height_to_normal(_box_blur_periodic(height, 2), mid_s)
    n_broad = _height_to_normal(_box_blur_periodic(height, 6), broad_s)
    return _blend_normals(_blend_normals(n_fine, n_mid, 0.55), n_broad, 0.40)


def _extract_ao(height: np.ndarray, strength: float = 0.65) -> np.ndarray:
    """Cavity ambient occlusion derived from multi-scale local height depression."""
    broad = _box_blur_periodic(height, 12)
    mid = _box_blur_periodic(height, 4)
    cav = np.clip((broad - height) * 1.4 + (mid - height) * 0.9, 0.0, 1.0)
    return np.clip(1.0 - cav * strength, 0.30, 1.0).astype(np.float32)


def _make_seamless_organic(rgb: np.ndarray, blend_band: float = 0.14) -> np.ndarray:
    """Eliminates edge seams on organic/ground photos via half-shifted cosine cross-fade."""
    h, w, _ = rgb.shape
    shifted = np.roll(np.roll(rgb, h // 2, axis=0), w // 2, axis=1)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    dx = np.minimum(xx, w - 1 - xx) / max(w * blend_band, 1.0)
    dy = np.minimum(yy, h - 1 - yy) / max(h * blend_band, 1.0)
    wx = np.clip(dx, 0.0, 1.0)
    wy = np.clip(dy, 0.0, 1.0)
    # Smooth cosine falloff near borders (0 at border -> 1 inside)
    wx = 0.5 - 0.5 * np.cos(wx * math.pi)
    wy = 0.5 - 0.5 * np.cos(wy * math.pi)
    mask = (wx * wy)[..., None]
    return (rgb * mask + shifted * (1.0 - mask)).astype(np.float32)


def _make_seamless_edge_strip(rgb: np.ndarray, px_x: int = 10, px_y: int = 12) -> np.ndarray:
    """Gently cross-fades ONLY the narrow outer border strip so architectural bays stay razor-sharp."""
    out = rgb.copy()
    h, w, _ = out.shape
    if px_x > 1:
        for i in range(px_x):
            t = 0.5 * (1.0 - math.cos((i / float(px_x)) * math.pi)) * 0.5
            left = out[:, i, :].copy()
            right = out[:, w - 1 - i, :].copy()
            out[:, i, :] = left * (1.0 - t) + right * t
            out[:, w - 1 - i, :] = right * (1.0 - t) + left * t
    if px_y > 1:
        for j in range(px_y):
            t = 0.5 * (1.0 - math.cos((j / float(px_y)) * math.pi)) * 0.5
            top = out[j, :, :].copy()
            bot = out[h - 1 - j, :, :].copy()
            out[j, :, :] = top * (1.0 - t) + bot * t
            out[h - 1 - j, :, :] = bot * (1.0 - t) + top * t
    return out


def _find_studio_src(fname: str) -> Path | None:
    p = STUDIO_SRC_DIR / fname
    if p.exists():
        return p
    return None


def build_pbr_texture_sets() -> None:
    print("\n=== [Stage 2B] Generating AAA 1024x1024 Seamless Studio Nano Banana + CC0 PBR Sets ===")
    PBR_OUT_DIR.mkdir(parents=True, exist_ok=True)
    TEX_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    S = 1024
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / S

    # ------------------------------------------------------------------
    # 1. Gritty NYC Cracked Asphalt (Studio Nano Banana #3 -> seamless 1024 PBR + AO)
    # ------------------------------------------------------------------
    a2 = _load_rgb(_find_ph_ch("asphalt_04", "albedo"))
    n2 = _load_rgb(_find_ph_ch("asphalt_04", "normal"))
    r2 = _load_gray(_find_ph_ch("asphalt_04", "roughness"))

    studio_asph = _find_studio_src("nyc_asphalt.jpg")
    if studio_asph is not None:
        raw_asph = _load_rgb(studio_asph, S)
        asph_alb = _make_seamless_organic(raw_asph, blend_band=0.13)
        lum_a = asph_alb[..., 0] * 0.299 + asph_alb[..., 1] * 0.587 + asph_alb[..., 2] * 0.114
        # Detect dark tar-sealed cracks & deep fissures
        local_bg = _box_blur_periodic(lum_a, 10)
        crack_mask = np.clip((local_bg - lum_a - 0.04) * 7.5, 0.0, 1.0)
        asph_h = np.clip(lum_a * 0.85 - crack_mask * 0.42, 0.0, 1.0)
        asph_nrm = _blend_normals(_multiscale_normal(asph_h, fine_s=3.4, mid_s=2.2, broad_s=1.0), n2, 0.22)
        asph_ao = _extract_ao(asph_h, strength=0.62)
        # Tar sealant cracks are slightly smoother (~0.52); weathered aggregate tarmac is gritty matte (0.78..0.92)
        asph_rgh = np.clip(0.84 - (lum_a - 0.28) * 0.25 - crack_mask * 0.28 + (r2 - 0.5) * 0.08, 0.50, 0.94)
        asph_alb = np.clip(asph_alb * (0.90 + 0.10 * asph_ao[..., None]), 0.0, 1.0)
        print("  [PBR] asphalt_nyc ← Nano Banana studio NYC cracked asphalt (seamless 1024 + AO)")
    else:
        a1 = _load_rgb(_find_acg_ch("Asphalt031", ("_color",)))
        n1 = _load_rgb(_find_acg_ch("Asphalt031", ("normalgl",)))
        r1 = _load_gray(_find_acg_ch("Asphalt031", ("roughness",)))
        asph_alb = _desaturate(a1 * 0.58 + a2 * 0.42, 0.30) * np.array([0.80, 0.81, 0.83], dtype=np.float32)
        asph_nrm = _blend_normals(n1, n2, 0.45)
        asph_rgh = np.clip((r1 * 0.55 + r2 * 0.45) * 0.28 + 0.68, 0.54, 0.94)
        asph_ao = np.ones((S, S), dtype=np.float32)
    _save_rgb(asph_alb, PBR_OUT_DIR / "asphalt_nyc_albedo.png")
    _save_rgb(asph_nrm, PBR_OUT_DIR / "asphalt_nyc_normal.png")
    _save_gray(asph_rgh, PBR_OUT_DIR / "asphalt_nyc_roughness.png")
    _save_gray(asph_ao, PBR_OUT_DIR / "asphalt_nyc_ao.png")

    # ------------------------------------------------------------------
    # 2. Weathered NYC Concrete Sidewalk Slabs (gritty 2x2 flagstone seams + urban grime)
    # ------------------------------------------------------------------
    s1 = _load_rgb(_find_ph_ch("concrete_pavement_02", "albedo"))
    sn1 = _load_rgb(_find_ph_ch("concrete_pavement_02", "normal"))
    sr1 = _load_gray(_find_ph_ch("concrete_pavement_02", "roughness"))
    c1 = _load_rgb(_find_acg_ch("Concrete048", ("_color",)))
    cn1 = _load_rgb(_find_acg_ch("Concrete048", ("normalgl",)))
    cr1 = _load_gray(_find_acg_ch("Concrete048", ("roughness",)))
    seam_x = np.minimum(np.abs((xx * 2.0) % 1.0), 1.0 - np.abs((xx * 2.0) % 1.0))
    seam_y = np.minimum(np.abs((yy * 2.0) % 1.0), 1.0 - np.abs((yy * 2.0) % 1.0))
    seam_mask = np.clip(1.0 - np.minimum(seam_x, seam_y) / 0.012, 0.0, 1.0)
    grime = _tileable_fbm(S, 203, [(4, 0.5), (12, 0.35), (28, 0.15)])
    sw_alb = _desaturate(s1 * 0.55 + c1 * 0.45, 0.28) * np.array([0.74, 0.73, 0.70], dtype=np.float32)
    sw_alb *= (0.80 + 0.30 * grime[..., None]) * (1.0 - seam_mask[..., None] * 0.55)
    sw_nrm = _blend_normals(_blend_normals(sn1, cn1, 0.45), _height_to_normal(-seam_mask, 4.6), 0.88)
    sw_rgh = np.clip((sr1 * 0.55 + cr1 * 0.45) * 0.24 + 0.74 + seam_mask * 0.12, 0.70, 0.96)
    _save_rgb(sw_alb, PBR_OUT_DIR / "sidewalk_nyc_albedo.png")
    _save_rgb(sw_nrm, PBR_OUT_DIR / "sidewalk_nyc_normal.png")
    _save_gray(sw_rgh, PBR_OUT_DIR / "sidewalk_nyc_roughness.png")
    print("  [PBR] sidewalk_nyc_{albedo,normal,roughness}.png")

    # ------------------------------------------------------------------
    # 3. Tar-and-gravel Manhattan Rooftop (gritty dark bitumen + membrane seams)
    # ------------------------------------------------------------------
    g1 = _load_rgb(_find_ph_ch("gravel_road", "albedo"))
    gn1 = _load_rgb(_find_ph_ch("gravel_road", "normal"))
    gr1 = _load_gray(_find_ph_ch("gravel_road", "roughness"))
    roof_n = _tileable_fbm(S, 304, [(4, 0.55), (10, 0.3), (24, 0.15)])
    membrane_seam = np.clip(1.0 - np.minimum(np.abs((yy * 4.0) % 1.0), 1.0 - np.abs((yy * 4.0) % 1.0)) / 0.015, 0.0, 1.0)
    roof_alb = _desaturate(g1 * 0.55 + a2 * 0.45, 0.22) * np.array([0.36, 0.35, 0.34], dtype=np.float32)
    roof_alb *= (0.78 + 0.36 * roof_n[..., None])
    roof_alb = roof_alb * (1.0 - membrane_seam[..., None] * 0.42) + np.array([0.07, 0.07, 0.075]) * membrane_seam[..., None] * 0.42
    roof_nrm = _blend_normals(_blend_normals(gn1, n2, 0.4), _height_to_normal(membrane_seam * 0.5, 3.0), 0.75)
    roof_rgh = np.clip((gr1 * 0.5 + r2 * 0.5) * 0.24 + 0.74 - membrane_seam * 0.16, 0.60, 0.96)
    _save_rgb(roof_alb, PBR_OUT_DIR / "rooftop_tar_albedo.png")
    _save_rgb(roof_nrm, PBR_OUT_DIR / "rooftop_tar_normal.png")
    _save_gray(roof_rgh, PBR_OUT_DIR / "rooftop_tar_roughness.png")
    print("  [PBR] rooftop_tar_{albedo,normal,roughness}.png")

    # ------------------------------------------------------------------
    # 4A. Studio Nano Banana #1 Full Brick Facade Sheet (6 cols x 4 rows, glossy 0.06 glass!)
    # ------------------------------------------------------------------
    studio_brick = _find_studio_src("nyc_brownstone_brick_facade.jpg")
    if studio_brick is not None:
        raw_b = _load_rgb(studio_brick, S)
        # Shift horizontally by half a bay (~85px) so building corners fall on brick piers, never slicing windows!
        raw_b = np.roll(raw_b, 85, axis=1)
        bsheet_alb = _make_seamless_edge_strip(raw_b, px_x=8, px_y=10)
        lum_b = bsheet_alb[..., 0] * 0.299 + bsheet_alb[..., 1] * 0.587 + bsheet_alb[..., 2] * 0.114
        # Detect dark neutral-cool window glass panes (low R-B redness + darker than brick/stone!)
        redness = bsheet_alb[..., 0] - bsheet_alb[..., 2]
        # Build clean periodic window-glass mask aligned to the 6x4 bays + color threshold
        col_f = (xx * 6.0) % 1.0
        row_f = (yy * 4.0) % 1.0
        in_win_zone = ((col_f > 0.25) & (col_f < 0.75) & (row_f > 0.21) & (row_f < 0.79)).astype(np.float32)
        dark_neutral = np.clip((0.065 - redness) * 24.0, 0.0, 1.0) * np.clip((0.52 - lum_b) * 6.0, 0.0, 1.0)
        glass_mask_b = np.clip(in_win_zone * dark_neutral, 0.0, 1.0)
        glass_mask_b = _box_blur_periodic(glass_mask_b, 1)
        # Normal: crisp brick/lintel/sill relief, FLAT mirror normal on glass panes!
        brick_h = np.clip(lum_b * (1.0 - glass_mask_b * 0.65), 0.0, 1.0)
        raw_nrm_b = _multiscale_normal(brick_h, fine_s=4.0, mid_s=2.6, broad_s=1.4)
        flat_n = np.array([0.5, 0.5, 1.0], dtype=np.float32)
        bsheet_nrm = raw_nrm_b * (1.0 - glass_mask_b[..., None]) + flat_n * glass_mask_b[..., None]
        # Roughness: ultra-glossy 0.06 on glass panes, weathered matte 0.84..0.93 on brick & stone sills!
        bsheet_rgh = np.clip(0.87 - lum_b * 0.10, 0.76, 0.94) * (1.0 - glass_mask_b) + 0.065 * glass_mask_b
        bsheet_ao = _extract_ao(brick_h, strength=0.52)
        _save_rgb(bsheet_alb, PBR_OUT_DIR / "facade_brick_sheet_albedo.png")
        _save_rgb(bsheet_nrm, PBR_OUT_DIR / "facade_brick_sheet_normal.png")
        _save_gray(bsheet_rgh, PBR_OUT_DIR / "facade_brick_sheet_roughness.png")
        _save_gray(bsheet_ao, PBR_OUT_DIR / "facade_brick_sheet_ao.png")
        print("  [PBR] facade_brick_sheet ← Nano Banana #1 (6x4 seamless bays, 0.06 glass mask)")

        # Also create darker soot-grimed industrial loft variant cached in derived_tex
        loft_alb = _desaturate(bsheet_alb, 0.72) * np.array([0.74, 0.68, 0.65], dtype=np.float32)
        _save_rgb(loft_alb, TEX_CACHE_DIR / "facade_loft_sheet_albedo.png")

    # ------------------------------------------------------------------
    # 4B. Pure Seamless NYC Brick Masonry (color/soot matched to Nano Banana #1, ZERO baked windows!)
    # ------------------------------------------------------------------
    b1 = _load_rgb(_find_acg_ch("Bricks097", ("_color",)))
    bn1 = _load_rgb(_find_acg_ch("Bricks097", ("normalgl",)))
    br1 = _load_gray(_find_acg_ch("Bricks097", ("roughness",)))
    b2 = _load_rgb(_find_ph_ch("brick_wall_005", "albedo"))
    bn2 = _load_rgb(_find_ph_ch("brick_wall_005", "normal"))
    br2 = _load_gray(_find_ph_ch("brick_wall_005", "roughness"))
    soot = _tileable_fbm(S, 405, [(3, 0.45), (9, 0.35), (24, 0.20)])
    rain_st = _tileable_fbm(S, 409, [(18, 0.6), (48, 0.4)]) * 0.5 + 0.5
    # Match Nano Banana #1's deep aged Manhattan brownstone-brick tone (~[0.32, 0.21, 0.17])
    brick_alb = b1 * 0.54 + b2 * 0.46
    brick_alb = _desaturate(brick_alb, 0.56) * np.array([0.66, 0.47, 0.39], dtype=np.float32)
    brick_alb *= (0.72 + 0.38 * soot[..., None]) * (0.86 + 0.20 * rain_st[..., None])
    brick_nrm = _blend_normals(bn1, bn2, 0.48)
    brick_rgh = np.clip((br1 * 0.5 + br2 * 0.5) * 0.22 + 0.76, 0.74, 0.96)
    brick_ao = _extract_ao(brick_alb.mean(axis=-1), strength=0.45)
    _save_rgb(brick_alb, PBR_OUT_DIR / "facade_brick_nyc_albedo.png")
    _save_rgb(brick_nrm, PBR_OUT_DIR / "facade_brick_nyc_normal.png")
    _save_gray(brick_rgh, PBR_OUT_DIR / "facade_brick_nyc_roughness.png")
    _save_gray(brick_ao, PBR_OUT_DIR / "facade_brick_nyc_ao.png")
    print("  [PBR] facade_brick_nyc_{albedo,normal,roughness,ao}.png (pure masonry, Nano Banana #1 graded)")

    # ------------------------------------------------------------------
    # 5A. Studio Nano Banana #2 Full Art Deco Limestone Sheet (cropped 2 triple-bays x 3 rows!)
    # ------------------------------------------------------------------
    studio_deco = _find_studio_src("manhattan_art_deco_facade.jpg")
    if studio_deco is not None:
        im_d = Image.open(studio_deco).convert("RGB")
        # Exact symmetrical fluted-pier crop: x=[146..878] (2 full triple bays), y=[145..875] (3 complete window floors)
        crop_d = im_d.crop((146, 145, 878, 875)).resize((S, S), Image.Resampling.LANCZOS)
        raw_d = np.asarray(crop_d, dtype=np.float32) / 255.0
        dsheet_alb = _make_seamless_edge_strip(raw_d, px_x=8, px_y=12)
        lum_d = dsheet_alb[..., 0] * 0.299 + dsheet_alb[..., 1] * 0.587 + dsheet_alb[..., 2] * 0.114
        # Segment patinated verdigris bronze spandrels (distinct teal-green tint) & dark reflective glass panes!
        bronze_mask = np.clip(((dsheet_alb[..., 1] - dsheet_alb[..., 0]) - 0.012) * 28.0, 0.0, 1.0)
        col_d = (xx * 2.0) % 1.0
        in_bay_x = ((col_d > 0.16) & (col_d < 0.84)).astype(np.float32)
        # Cover full window glass pane including lighter blinds behind glass (exclude bright stone spandrels)
        neutral_pane = np.clip((0.045 - np.abs(dsheet_alb[..., 0] - dsheet_alb[..., 2])) * 30.0, 0.0, 1.0)
        glass_mask_d = np.clip(in_bay_x * np.clip((0.46 - lum_d) * 6.5, 0.0, 1.0) * neutral_pane * (1.0 - bronze_mask), 0.0, 1.0)
        glass_mask_d = _box_blur_periodic(glass_mask_d, 1)
        deco_h = np.clip(lum_d * (1.0 - glass_mask_d * 0.60), 0.0, 1.0)
        raw_nrm_d = _multiscale_normal(deco_h, fine_s=3.8, mid_s=2.6, broad_s=1.4)
        flat_n = np.array([0.5, 0.5, 1.0], dtype=np.float32)
        dsheet_nrm = raw_nrm_d * (1.0 - glass_mask_d[..., None]) + flat_n * glass_mask_d[..., None]
        # Roughness: 0.06 glossy glass, 0.38 patinated bronze, 0.82 weathered limestone!
        dsheet_rgh = np.clip(0.84 - lum_d * 0.08, 0.74, 0.92)
        dsheet_rgh = dsheet_rgh * (1.0 - bronze_mask) + 0.38 * bronze_mask
        dsheet_rgh = dsheet_rgh * (1.0 - glass_mask_d) + 0.06 * glass_mask_d
        dsheet_ao = _extract_ao(deco_h, strength=0.50)
        _save_rgb(dsheet_alb, PBR_OUT_DIR / "facade_artdeco_sheet_albedo.png")
        _save_rgb(dsheet_nrm, PBR_OUT_DIR / "facade_artdeco_sheet_normal.png")
        _save_gray(dsheet_rgh, PBR_OUT_DIR / "facade_artdeco_sheet_roughness.png")
        _save_gray(dsheet_ao, PBR_OUT_DIR / "facade_artdeco_sheet_ao.png")
        print("  [PBR] facade_artdeco_sheet ← Nano Banana #2 (2 triple-bays x 3 floors, 0.06 glass + bronze)")

    # ------------------------------------------------------------------
    # 5B. Pure Seamless Art Deco Limestone Masonry (color/soot matched to Nano Banana #2, ZERO windows!)
    # ------------------------------------------------------------------
    cw = _load_rgb(_find_ph_ch("concrete_wall_008", "albedo"))
    cwn = _load_rgb(_find_ph_ch("concrete_wall_008", "normal"))
    cwr = _load_gray(_find_ph_ch("concrete_wall_008", "roughness"))
    course_row = np.floor(yy * 6.0)
    ash_y = np.minimum(np.abs((yy * 6.0) % 1.0), 1.0 - np.abs((yy * 6.0) % 1.0))
    stagger_x = (xx * 3.0 + (course_row % 2.0) * 0.5) % 1.0
    ash_x = np.minimum(stagger_x, 1.0 - stagger_x)
    ash_seam = np.clip(1.0 - np.minimum(ash_y, ash_x * 1.4) / 0.020, 0.0, 1.0)
    lime_var = _tileable_fbm(S, 506, [(4, 0.55), (12, 0.30), (24, 0.15)])
    # Match Nano Banana #2's authentic weathered NYC limestone (~[0.52, 0.50, 0.46])
    lime_alb = _desaturate(c1 * 0.58 + cw * 0.42, 0.30) * np.array([0.74, 0.71, 0.65], dtype=np.float32)
    lime_alb *= (0.80 + 0.28 * lime_var[..., None]) * (1.0 - ash_seam[..., None] * 0.34)
    lime_nrm = _blend_normals(_blend_normals(cn1, cwn, 0.5), _height_to_normal(-ash_seam, 3.6), 0.78)
    lime_rgh = np.clip((cr1 * 0.55 + cwr * 0.45) * 0.24 + 0.74 + ash_seam * 0.10, 0.72, 0.95)
    lime_ao = np.clip(1.0 - ash_seam * 0.45, 0.45, 1.0)
    _save_rgb(lime_alb, PBR_OUT_DIR / "facade_limestone_nyc_albedo.png")
    _save_rgb(lime_nrm, PBR_OUT_DIR / "facade_limestone_nyc_normal.png")
    _save_gray(lime_rgh, PBR_OUT_DIR / "facade_limestone_nyc_roughness.png")
    _save_gray(lime_ao, PBR_OUT_DIR / "facade_limestone_nyc_ao.png")
    print("  [PBR] facade_limestone_nyc_{albedo,normal,roughness,ao}.png (pure masonry, Nano Banana #2 graded)")

    # ------------------------------------------------------------------
    # 6. Upgraded Dark Glossy Midtown Steel & Smoked-Glass Curtain Wall (4 cols x 3 rows!)
    # Eliminates flat pale-blue grid -> deep reflective smoked glass + varied blinds/interior depth!
    # ------------------------------------------------------------------
    mp = _load_rgb(_find_ph_ch("metal_plate_02", "albedo"))
    mpn = _load_rgb(_find_ph_ch("metal_plate_02", "normal"))
    mpr = _load_gray(_find_ph_ch("metal_plate_02", "roughness"))
    gx_u = (xx * 4.0) % 1.0
    gy_v = (yy * 3.0) % 1.0
    is_spandrel = ((gy_v < 0.28) | (gy_v > 0.94)).astype(np.float32)
    is_mullion = ((gx_u < 0.065) | (gx_u > 0.935) | (np.abs(gx_u - 0.5) < 0.022)).astype(np.float32)
    is_frame = np.clip(np.maximum(is_spandrel, is_mullion), 0.0, 1.0)
    col_id = np.floor(xx * 4.0)
    row_id = np.floor(yy * 3.0)
    rng_pane = np.sin(col_id * 12.9898 + row_id * 78.233) * 43758.5453
    pane_hash = rng_pane - np.floor(rng_pane)
    pane_hash2 = np.sin(col_id * 39.346 + row_id * 11.135) * 24634.6345
    pane_hash2 = pane_hash2 - np.floor(pane_hash2)

    # Dark gunmetal anodized aluminum frame & weathered spandrel glass
    spandrel_rib = 0.88 + 0.12 * np.sin(yy * 3.0 * 14.0 * math.tau)
    frame_col = _desaturate(mp, 0.22) * np.array([0.16, 0.18, 0.20], dtype=np.float32) * spandrel_rib[..., None]

    # Deep smoked NYC office glass: varied dark interiors, cool overcast sky reflection gradient, varied blinds!
    sky_grad = (0.58 + 0.42 * (1.0 - gy_v))[..., None]
    base_dark_glass = np.array([0.115, 0.155, 0.190], dtype=np.float32) * sky_grad
    # Varied office interior silhouettes (some dim cool ceiling bays, a few subtle warm desk tones — zero neon!)
    warm_room = (pane_hash > 0.78).astype(np.float32)[..., None]
    interior_col = (
        np.array([0.085, 0.115, 0.145], dtype=np.float32) * (0.65 + 0.7 * pane_hash[..., None])
        + np.array([0.18, 0.15, 0.10], dtype=np.float32) * warm_room * (0.4 + 0.6 * (1.0 - gy_v[..., None]))
    )
    # Horizontal venetian blinds pulled down to different heights per office window!
    blind_cut = 0.34 + pane_hash2 * 0.48
    has_blind = ((pane_hash2 > 0.28) & (gy_v > blind_cut)).astype(np.float32)
    slat_pat = 0.72 + 0.28 * np.sin(gy_v * 95.0)
    blind_col = np.array([0.17, 0.185, 0.195], dtype=np.float32) * slat_pat[..., None]
    glass_col = base_dark_glass * 0.52 + interior_col * 0.48
    glass_col = glass_col * (1.0 - has_blind[..., None] * 0.55) + blind_col * (has_blind[..., None] * 0.55)
    # Subtle recessed mullion AO shadow around window perimeter
    win_ao = np.clip(np.minimum(np.minimum(gx_u - 0.065, 0.935 - gx_u), np.minimum(gy_v - 0.28, 0.94 - gy_v)) * 18.0, 0.35, 1.0)
    glass_col *= win_ao[..., None]

    curt_alb = glass_col * (1.0 - is_frame[..., None]) + frame_col * is_frame[..., None]
    curt_nrm = _blend_normals(
        mpn * is_frame[..., None] + np.array([0.5, 0.5, 1.0], dtype=np.float32) * (1.0 - is_frame[..., None]),
        _height_to_normal(is_frame * 0.85, 4.0),
        0.72,
    )
    # Ultra-glossy glass roughness 0.055..0.08 vs satin anodized steel frame 0.38..0.52
    curt_rgh = np.clip((0.055 + 0.025 * pane_hash) * (1.0 - is_frame) + (mpr * 0.22 + 0.36) * is_frame, 0.05, 0.68)
    curt_ao = np.clip(win_ao * (1.0 - is_frame) + 0.85 * is_frame, 0.35, 1.0)
    _save_rgb(curt_alb, PBR_OUT_DIR / "facade_curtainwall_nyc_albedo.png")
    _save_rgb(curt_nrm, PBR_OUT_DIR / "facade_curtainwall_nyc_normal.png")
    _save_gray(curt_rgh, PBR_OUT_DIR / "facade_curtainwall_nyc_roughness.png")
    _save_gray(curt_ao, PBR_OUT_DIR / "facade_curtainwall_nyc_ao.png")
    print("  [PBR] facade_curtainwall_nyc_{albedo,normal,roughness,ao}.png (dark glossy reflective glass)")

    # ------------------------------------------------------------------
    # 7. Red Zone Viral Biomass Wall Crust & Arterial Tendons (Studio Nano Banana #4!)
    # ------------------------------------------------------------------
    studio_bio = _find_studio_src("red_zone_biomass_wall.jpg")
    if studio_bio is not None:
        raw_bio = _load_rgb(studio_bio, S)
        bio_alb = _make_seamless_organic(raw_bio, blend_band=0.14)
        # Segment wet dark-crimson/obsidian arterial tendons vs dry cracked concrete pores!
        # Tendons are darker & redder (R - B > 0.035 or very dark wet obsidian crevices)
        red_excess = bio_alb[..., 0] - bio_alb[..., 2]
        lum_bio = bio_alb[..., 0] * 0.299 + bio_alb[..., 1] * 0.587 + bio_alb[..., 2] * 0.114
        tendon_mask = np.clip(red_excess * 11.0 + np.clip((0.20 - lum_bio) * 5.0, 0.0, 1.0), 0.0, 1.0)
        # Height: tendons protrude prominently ABOVE the cracked concrete pores!
        bio_h = np.clip(tendon_mask * 0.72 + lum_bio * 0.38, 0.0, 1.0)
        bio_nrm = _multiscale_normal(bio_h, fine_s=4.5, mid_s=3.4, broad_s=1.8)
        bio_ao = _extract_ao(bio_h, strength=0.68)
        # Wet glossy chitinous arterial sinew (0.16..0.28) vs dry cracked stone backdrop (0.76..0.88)!
        bio_rgh = np.clip(0.84 * (1.0 - tendon_mask) + (0.20 + lum_bio * 0.16) * tendon_mask, 0.15, 0.90)
        print("  [PBR] biomass_tissue ← Nano Banana #4 Red Zone arterial web + cracked stone (seamless 1024 + AO)")
    else:
        bio_a = _load_rgb(_find_acg_ch("Ground093A", ("_color",)))
        bio_n = _load_rgb(_find_acg_ch("Ground093A", ("normalgl",)))
        bio_r = _load_gray(_find_acg_ch("Ground093A", ("roughness",)))
        bio_alb = bio_a * np.array([0.35, 0.14, 0.12], dtype=np.float32)
        bio_nrm = bio_n
        bio_rgh = np.clip(bio_r * 0.3 + 0.22, 0.16, 0.55)
        bio_ao = np.ones((S, S), dtype=np.float32)
    _save_rgb(bio_alb, PBR_OUT_DIR / "biomass_tissue_albedo.png")
    _save_rgb(bio_nrm, PBR_OUT_DIR / "biomass_tissue_normal.png")
    _save_gray(bio_rgh, PBR_OUT_DIR / "biomass_tissue_roughness.png")
    _save_gray(bio_ao, PBR_OUT_DIR / "biomass_tissue_ao.png")

    # ------------------------------------------------------------------
    # Derived Prop & Building Detail Textures (cached in .tmp/cc0_cache/remaster_world/derived_tex/)
    # ------------------------------------------------------------------
    # A. Weathered cedar wood staves for NYC water tower
    bk = _load_rgb(_find_ph_ch("bark_platanus", "albedo"))
    bkn = _load_rgb(_find_ph_ch("bark_platanus", "normal"))
    bkr = _load_gray(_find_ph_ch("bark_platanus", "roughness"))
    stave_seam = np.clip(1.0 - np.minimum((xx * 18.0) % 1.0, 1.0 - ((xx * 18.0) % 1.0)) / 0.05, 0.0, 1.0)
    wood_alb = _desaturate(bk, 0.55) * np.array([0.74, 0.58, 0.44], dtype=np.float32) * (1.0 - stave_seam[..., None] * 0.45)
    _save_rgb(wood_alb, TEX_CACHE_DIR / "wood_stave_albedo.png")
    _save_rgb(_blend_normals(bkn, _height_to_normal(-stave_seam, 3.0), 0.7), TEX_CACHE_DIR / "wood_stave_normal.png")
    _save_gray(np.clip(bkr * 0.2 + 0.76, 0.72, 0.95), TEX_CACHE_DIR / "wood_stave_roughness.png")

    # B. Military concrete hazard stripe for Jersey barricade
    bar_c = _load_rgb(_find_ph_ch("concrete_wall_008", "albedo"))
    bar_alb = _desaturate(bar_c, 0.30) * np.array([0.66, 0.65, 0.62], dtype=np.float32)
    diag = (((xx * 10.0 + yy * 10.0) % 1.0) > 0.5).astype(np.float32)
    band = ((yy > 0.40) & (yy < 0.58)).astype(np.float32)
    wear = _tileable_fbm(S, 808, [(8, 0.5), (24, 0.5)])
    paint_m = band * np.clip(wear * 1.4, 0.25, 0.92)
    stripe_col = np.array([0.66, 0.52, 0.14], dtype=np.float32) * diag[..., None] + np.array([0.08, 0.08, 0.085], dtype=np.float32) * (1.0 - diag[..., None])
    bar_alb = bar_alb * (1.0 - paint_m[..., None]) + stripe_col * paint_m[..., None]
    _save_rgb(bar_alb, TEX_CACHE_DIR / "barricade_hazard_albedo.png")

    # C. Weathered burlap sandbag texture
    weave = (np.sin(xx * S * 0.65) * 0.5 + 0.5) * 0.5 + (np.sin(yy * S * 0.65) * 0.5 + 0.5) * 0.5
    burlap_alb = _desaturate(cw, 0.25) * np.array([0.56, 0.52, 0.42], dtype=np.float32) * (0.86 + 0.22 * weave[..., None])
    _save_rgb(burlap_alb, TEX_CACHE_DIR / "burlap_albedo.png")
    _save_rgb(_blend_normals(cwn, _height_to_normal(weave, 1.8), 0.55), TEX_CACHE_DIR / "burlap_normal.png")

    # D. Weathered NYC Storefront Signboard Atlas (dark weathered painted metal signs, ZERO neon!)
    sign_im = Image.new("RGB", (1024, 256), (26, 28, 30))
    sdraw = ImageDraw.Draw(sign_im)
    # 4 distinct gritty Manhattan storefront sign panels stacked/horizontal
    sign_specs = [
        (0, 0, 512, 128, (22, 42, 32), (210, 202, 180), "MIDTOWN DELI & GROCERY"),
        (512, 0, 1024, 128, (54, 22, 22), (218, 206, 185), "MANHATTAN PHARMACY"),
        (0, 128, 512, 256, (26, 34, 48), (205, 202, 192), "HARDWARE & SUPPLY CO."),
        (512, 128, 1024, 256, (44, 38, 22), (214, 182, 72), "QUARANTINE ZONE // CURFEW"),
    ]
    for x0, y0, x1, y1, bg_c, fg_c, txt in sign_specs:
        sdraw.rectangle([x0 + 4, y0 + 4, x1 - 4, y1 - 4], fill=bg_c, outline=(120, 116, 108), width=4)
        sdraw.rectangle([x0 + 12, y0 + 12, x1 - 12, y1 - 12], outline=fg_c, width=2)
        # Bold block lettering bars + readable centered text
        sdraw.text((x0 + 42, y0 + 48), txt, fill=fg_c)
        sdraw.line([(x0 + 36, y0 + 86), (x1 - 36, y0 + 86)], fill=fg_c, width=2)
    s_arr = np.asarray(sign_im, dtype=np.float32) / 255.0
    s_grime = _tileable_fbm(256, 911, [(6, 0.5), (18, 0.5)])
    s_grime_w = np.tile(s_grime, (1, 4))
    s_arr *= (0.65 + 0.42 * s_grime_w[..., None])
    _save_rgb(s_arr, TEX_CACHE_DIR / "nyc_storefront_signs.png")

    # E. Weathered NYC Canvas Awning Stripes (dark forest green & weathered burgundy, gritty grime!)
    for aname, c_a, c_b in (
        ("awning_green", (0.09, 0.16, 0.11), (0.14, 0.21, 0.15)),
        ("awning_burgundy", (0.22, 0.08, 0.08), (0.14, 0.06, 0.06)),
        ("awning_charcoal", (0.13, 0.14, 0.15), (0.19, 0.20, 0.21)),
    ):
        stripe = (((xx * 10.0) % 1.0) > 0.5).astype(np.float32)[..., None]
        aw_g = _tileable_fbm(S, 920 + hash(aname) % 97, [(6, 0.5), (20, 0.5)])
        aw_arr = (np.array(c_a, dtype=np.float32) * (1.0 - stripe) + np.array(c_b, dtype=np.float32) * stripe)
        aw_arr *= (0.72 + 0.34 * aw_g[..., None]) * (0.76 + 0.24 * (1.0 - yy[..., None]))
        _save_rgb(aw_arr, TEX_CACHE_DIR / f"{aname}_albedo.png")

    # F. Scorched & Charred Wrecked Car Hulk Texture (burnt dull crimson/charcoal + heavy rust & soot!)
    rust_a = _load_rgb(_find_ph_ch("rusty_metal_02", "albedo"))
    rust_n = _load_rgb(_find_ph_ch("rusty_metal_02", "normal"))
    rust_r = _load_gray(_find_ph_ch("rusty_metal_02", "roughness"))
    scorch_n = _tileable_fbm(S, 955, [(4, 0.45), (12, 0.35), (32, 0.20)])
    # Peeling burnt dark-red sedan paint (matching street_wallrun.jpg's wrecked car!) charred black around hood/roof
    base_car = np.array([0.28, 0.085, 0.070], dtype=np.float32) * (0.75 + 0.40 * scorch_n[..., None])
    char_m = np.clip((scorch_n - 0.42) * 3.2, 0.0, 0.85)[..., None]
    rust_m = np.clip((0.52 - scorch_n) * 2.4, 0.0, 0.55)[..., None]
    wreck_alb = base_car * (1.0 - rust_m) + (rust_a * 0.48) * rust_m
    wreck_alb = wreck_alb * (1.0 - char_m) + np.array([0.045, 0.042, 0.040], dtype=np.float32) * char_m
    _save_rgb(wreck_alb, TEX_CACHE_DIR / "wrecked_car_albedo.png")
    _save_rgb(rust_n, TEX_CACHE_DIR / "wrecked_car_normal.png")
    _save_gray(np.clip(rust_r * 0.25 + 0.72 + char_m[..., 0] * 0.14, 0.65, 0.96), TEX_CACHE_DIR / "wrecked_car_roughness.png")

    # G. Volcanic Dark-Ember Organic Hive Pod Texture (80% charred black-crimson crust + 20% glowing ember veins!)
    # Matches the dark glowing volcanic pods on the Red Zone building in docs/references/street_wallrun.jpg!
    pod_f1 = _tileable_fbm(S, 971, [(5, 0.45), (14, 0.35), (36, 0.20)])
    pod_f2 = _tileable_fbm(S, 972, [(8, 0.50), (22, 0.30), (54, 0.20)])
    # Sharp jagged volcanic magma fissures only in narrow dark valleys!
    fissure1 = np.clip(1.0 - np.abs(pod_f1 * 2.0 - 1.0) * 6.5, 0.0, 1.0) ** 2.4
    fissure2 = np.clip(1.0 - np.abs(pod_f2 * 2.0 - 1.0) * 7.5, 0.0, 1.0) ** 2.8
    ember_veins = np.clip(fissure1 * 0.85 + fissure2 * 0.65, 0.0, 1.0)
    # Dark charred necrotic crust over most of the pod; deep volcanic burnt-amber ONLY inside narrow cracks!
    pod_crust = np.array([0.095, 0.028, 0.022], dtype=np.float32) * (0.70 + 0.65 * pod_f2[..., None])
    pod_flesh = np.array([0.34, 0.068, 0.032], dtype=np.float32)
    pod_ember_col = np.array([0.96, 0.28, 0.04], dtype=np.float32)
    pod_alb = pod_crust * (1.0 - ember_veins[..., None] * 0.80) + pod_flesh * (ember_veins[..., None] * 0.80)
    pod_alb = np.clip(pod_alb + pod_ember_col * (ember_veins[..., None] ** 2.0) * 0.65, 0.0, 1.0)
    # Emission map is PITCH BLACK everywhere except the deepest narrow volcanic magma veins!
    pod_em = pod_ember_col * ((ember_veins[..., None] ** 2.2) * 0.95)
    pod_nrm = _multiscale_normal(np.clip((1.0 - ember_veins * 0.85) * 0.65 + pod_f2 * 0.35, 0.0, 1.0), fine_s=4.5, mid_s=3.0, broad_s=1.5)
    # Matte-damp organic roughness 0.50..0.78 (NO metallic gold tinsel glare!)
    pod_rgh = np.clip(0.52 + (1.0 - ember_veins) * 0.26, 0.48, 0.82)
    _save_rgb(pod_alb, TEX_CACHE_DIR / "hive_pod_albedo.png")
    _save_rgb(pod_em, TEX_CACHE_DIR / "hive_pod_emission.png")
    _save_rgb(pod_nrm, TEX_CACHE_DIR / "hive_pod_normal.png")
    _save_gray(pod_rgh, TEX_CACHE_DIR / "hive_pod_roughness.png")
    print("  [PBR] Derived textures (wood staves, signs, awnings, wrecked car, volcanic hive pods) ready.")


# ---------------------------------------------------------------------------
# Headless Blender (bpy) Remodeling Helpers & 18 Prop Builders
# ---------------------------------------------------------------------------

def _init_bpy_helpers():
    import bpy
    import bmesh
    from mathutils import Euler, Matrix, Vector

    class BpyEnv:
        @staticmethod
        def clear_scene() -> None:
            bpy.ops.wm.read_factory_settings(use_empty=True)

        @staticmethod
        def make_pbr_mat(
            name: str,
            base_color: tuple[float, float, float] = (0.5, 0.5, 0.5),
            roughness: float = 0.78,
            metallic: float = 0.0,
            albedo_path: Path | None = None,
            normal_path: Path | None = None,
            roughness_path: Path | None = None,
            uv_scale: float = 1.0,
            normal_strength: float = 0.9,
            emission_color: tuple[float, float, float] | None = None,
            emission_strength: float = 0.0,
            emission_path: Path | None = None,
            coat_weight: float = 0.0,
            coat_roughness: float = 0.2,
            tint: tuple[float, float, float] | None = None,
        ):
            mat = bpy.data.materials.new(name=name)
            mat.use_nodes = True
            nt = mat.node_tree
            nt.nodes.clear()
            out = nt.nodes.new("ShaderNodeOutputMaterial")
            bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
            nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

            bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
            bsdf.inputs["Roughness"].default_value = roughness
            bsdf.inputs["Metallic"].default_value = metallic
            if "Coat Weight" in bsdf.inputs:
                bsdf.inputs["Coat Weight"].default_value = coat_weight
                bsdf.inputs["Coat Roughness"].default_value = coat_roughness
            if emission_color is not None and emission_strength > 0.0:
                bsdf.inputs["Emission Color"].default_value = (*emission_color, 1.0)
                bsdf.inputs["Emission Strength"].default_value = emission_strength
            elif emission_path is not None and emission_strength > 0.0:
                bsdf.inputs["Emission Strength"].default_value = emission_strength
            else:
                bsdf.inputs["Emission Strength"].default_value = 0.0

            tc = nt.nodes.new("ShaderNodeTexCoord")
            mp = nt.nodes.new("ShaderNodeMapping")
            mp.inputs["Scale"].default_value = (uv_scale, uv_scale, uv_scale)
            nt.links.new(tc.outputs["UV"], mp.inputs["Vector"])

            if emission_path and emission_path.exists() and emission_strength > 0.0:
                etex = nt.nodes.new("ShaderNodeTexImage")
                eimg = bpy.data.images.load(str(emission_path), check_existing=True)
                eimg.pack()
                etex.image = eimg
                nt.links.new(mp.outputs["Vector"], etex.inputs["Vector"])
                nt.links.new(etex.outputs["Color"], bsdf.inputs["Emission Color"])

            if albedo_path and albedo_path.exists():
                tex = nt.nodes.new("ShaderNodeTexImage")
                img = bpy.data.images.load(str(albedo_path), check_existing=True)
                img.pack()
                tex.image = img
                nt.links.new(mp.outputs["Vector"], tex.inputs["Vector"])
                if tint is not None:
                    mix = nt.nodes.new("ShaderNodeMix")
                    mix.data_type = "RGBA"
                    mix.blend_type = "MULTIPLY"
                    mix.inputs["Factor"].default_value = 1.0
                    mix.inputs[7].default_value = (*tint, 1.0)
                    nt.links.new(tex.outputs["Color"], mix.inputs[6])
                    nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
                else:
                    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])

            if roughness_path and roughness_path.exists():
                rtex = nt.nodes.new("ShaderNodeTexImage")
                rimg = bpy.data.images.load(str(roughness_path), check_existing=True)
                rimg.colorspace_settings.name = "Non-Color"
                rimg.pack()
                rtex.image = rimg
                nt.links.new(mp.outputs["Vector"], rtex.inputs["Vector"])
                nt.links.new(rtex.outputs["Color"], bsdf.inputs["Roughness"])

            if normal_path and normal_path.exists():
                ntex = nt.nodes.new("ShaderNodeTexImage")
                nimg = bpy.data.images.load(str(normal_path), check_existing=True)
                nimg.colorspace_settings.name = "Non-Color"
                nimg.pack()
                ntex.image = nimg
                nmap = nt.nodes.new("ShaderNodeNormalMap")
                nmap.inputs["Strength"].default_value = normal_strength
                nt.links.new(mp.outputs["Vector"], ntex.inputs["Vector"])
                nt.links.new(ntex.outputs["Color"], nmap.inputs["Color"])
                nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

            return mat

        @staticmethod
        def import_clean_meshes(gltf_path: Path) -> list:
            before = set(bpy.data.objects)
            bpy.ops.import_scene.gltf(filepath=str(gltf_path))
            added = [o for o in bpy.data.objects if o not in before]
            meshes = []
            # Bake world transforms into meshes and strip empties/colliders/lights/cameras
            for o in added:
                low = o.name.lower()
                if o.type != "MESH" or "-col" in low or "collid" in low or "collision" in low:
                    continue
                bpy.context.view_layer.update()
                world_m = o.matrix_world.copy()
                o.parent = None
                o.matrix_world = world_m
                meshes.append(o)
            for o in added:
                if o not in meshes:
                    bpy.data.objects.remove(o, do_unlink=True)
            # Make every mesh single-user before applying transforms (fixes multi-user Poly Haven kits like old_military_crate!)
            for o in meshes:
                if o.data and o.data.users > 1:
                    o.data = o.data.copy()
            # Apply transforms so geometry is in world space
            bpy.ops.object.select_all(action="DESELECT")
            for o in meshes:
                o.select_set(True)
            if meshes:
                bpy.context.view_layer.objects.active = meshes[0]
                bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
            return meshes

        @staticmethod
        def join_objects(objs: list, name: str):
            objs = [o for o in objs if o is not None and o.type == "MESH"]
            if not objs:
                raise RuntimeError(f"No mesh objects to join for {name}")
            bpy.ops.object.select_all(action="DESELECT")
            for o in objs:
                o.select_set(True)
            bpy.context.view_layer.objects.active = objs[0]
            if len(objs) > 1:
                bpy.ops.object.join()
            active = bpy.context.view_layer.objects.active
            active.name = name
            return active

        @staticmethod
        def count_tris(obj) -> int:
            mesh = obj.data
            return sum(max(len(p.vertices) - 2, 1) for p in mesh.polygons)

        @staticmethod
        def decimate_to(obj, target_tris: int, weld_dist: float = 0.003) -> None:
            cur = BpyEnv.count_tris(obj)
            if cur <= target_tris or cur == 0:
                return
            # Weld glTF split seam vertices so COLLAPSE decimate can freely reduce high-poly Poly Haven scans!
            if weld_dist > 0.0:
                bm = bmesh.new()
                bm.from_mesh(obj.data)
                bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=weld_dist)
                bm.to_mesh(obj.data)
                bm.free()
                obj.data.validate(verbose=False)
            for pass_i in range(4):
                cur = BpyEnv.count_tris(obj)
                if cur <= target_tris or cur == 0:
                    return
                # Slightly tighter target ratio to account for preserved UV borders
                ratio = max(min((float(target_tris) * 0.94) / float(cur), 0.95), 0.001)
                mod = obj.modifiers.new("Decimate", "DECIMATE")
                mod.decimate_type = "COLLAPSE"
                mod.ratio = ratio
                mod.use_collapse_triangulate = True
                bpy.ops.object.select_all(action="DESELECT")
                obj.select_set(True)
                bpy.context.view_layer.objects.active = obj
                bpy.ops.object.modifier_apply(modifier=mod.name)
                obj.data.validate(verbose=False)
                if pass_i >= 1 and BpyEnv.count_tris(obj) > target_tris:
                    # Fallback weld cleanup if collapse plateaued
                    bm = bmesh.new()
                    bm.from_mesh(obj.data)
                    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=weld_dist * (2.5 ** pass_i))
                    bm.to_mesh(obj.data)
                    bm.free()
                    obj.data.validate(verbose=False)

        @staticmethod
        def world_bounds(objs: list) -> tuple[Vector, Vector]:
            mins = Vector((1e9, 1e9, 1e9))
            maxs = Vector((-1e9, -1e9, -1e9))
            for o in objs:
                if o.type != "MESH":
                    continue
                mw = o.matrix_world
                if len(o.data.vertices) > 0:
                    for v in o.data.vertices:
                        p = mw @ v.co
                        mins.x = min(mins.x, p.x)
                        mins.y = min(mins.y, p.y)
                        mins.z = min(mins.z, p.z)
                        maxs.x = max(maxs.x, p.x)
                        maxs.y = max(maxs.y, p.y)
                        maxs.z = max(maxs.z, p.z)
                else:
                    for corner in o.bound_box:
                        p = mw @ Vector(corner)
                        mins.x = min(mins.x, p.x)
                        mins.y = min(mins.y, p.y)
                        mins.z = min(mins.z, p.z)
                        maxs.x = max(maxs.x, p.x)
                        maxs.y = max(maxs.y, p.y)
                        maxs.z = max(maxs.z, p.z)
            return mins, maxs

        @staticmethod
        def normalize_and_ground(
            objs: list,
            target_height: float | None = None,
            center_xy: bool = True,
            align_back_y_zero: bool = False,
            rot_z_deg: float = 0.0,
        ) -> None:
            bpy.context.view_layer.update()
            if abs(rot_z_deg) > 1e-4:
                rm = Matrix.Rotation(math.radians(rot_z_deg), 4, "Z")
                for o in objs:
                    o.matrix_world = rm @ o.matrix_world
                bpy.context.view_layer.update()

            mins, maxs = BpyEnv.world_bounds(objs)
            size = maxs - mins
            s = 1.0
            if target_height is not None and size.z > 1e-5:
                s = target_height / size.z
            cx = (mins.x + maxs.x) * 0.5 if center_xy else 0.0
            cy = maxs.y if align_back_y_zero else ((mins.y + maxs.y) * 0.5 if center_xy else 0.0)
            cz = mins.z

            for o in objs:
                # Translate to origin then scale uniformly
                t1 = Matrix.Translation((-cx, -cy, -cz))
                sc = Matrix.Diagonal((s, s, s, 1.0))
                o.matrix_world = sc @ t1 @ o.matrix_world

            bpy.ops.object.select_all(action="DESELECT")
            for o in objs:
                o.select_set(True)
            if objs:
                bpy.context.view_layer.objects.active = objs[0]
                bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

        @staticmethod
        def box_uv(obj, scale: float = 1.0) -> None:
            """Triplanar-style clean box UV projection directly in bmesh (zero UI context issues)."""
            bm = bmesh.new()
            bm.from_mesh(obj.data)
            uv_layer = bm.loops.layers.uv.verify()
            for f in bm.faces:
                n = f.normal
                ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
                for loop in f.loops:
                    co = loop.vert.co
                    if az >= ax and az >= ay:
                        loop[uv_layer].uv = (co.x * scale, co.y * scale)
                    elif ax >= ay:
                        loop[uv_layer].uv = (co.y * scale, co.z * scale)
                    else:
                        loop[uv_layer].uv = (co.x * scale, co.z * scale)
            bm.to_mesh(obj.data)
            bm.free()

        @staticmethod
        def add_box(name: str, size: tuple[float, float, float], pos: tuple[float, float, float], mat, rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0), bevel: float = 0.0):
            bm = bmesh.new()
            bmesh.ops.create_cube(bm, size=1.0)
            bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
            if bevel > 0.0:
                bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel, segments=1, affect="EDGES", clamp_overlap=True)
            mesh = bpy.data.meshes.new(name)
            bm.to_mesh(mesh)
            bm.free()
            obj = bpy.data.objects.new(name, mesh)
            bpy.context.collection.objects.link(obj)
            obj.location = Vector(pos)
            obj.rotation_euler = Euler(tuple(math.radians(a) for a in rot_deg), "XYZ")
            obj.data.materials.append(mat)
            BpyEnv.box_uv(obj, 0.5)
            return obj

        @staticmethod
        def add_cyl(name: str, r1: float, r2: float, h: float, segs: int, pos: tuple[float, float, float], mat, rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0)):
            bm = bmesh.new()
            bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r1, radius2=r2, depth=h)
            mesh = bpy.data.meshes.new(name)
            bm.to_mesh(mesh)
            bm.free()
            obj = bpy.data.objects.new(name, mesh)
            bpy.context.collection.objects.link(obj)
            obj.location = Vector(pos)
            obj.rotation_euler = Euler(tuple(math.radians(a) for a in rot_deg), "XYZ")
            obj.data.materials.append(mat)
            BpyEnv.box_uv(obj, 0.5)
            return obj

        @staticmethod
        def add_tube_along_curve(name: str, points: list[Vector], radii: list[float], mat, sides: int = 7, twist: float = 0.0):
            bm = bmesh.new()
            rings = []
            for idx, (pt, r) in enumerate(zip(points, radii)):
                if idx == 0:
                    tangent = (points[1] - points[0]).normalized()
                elif idx == len(points) - 1:
                    tangent = (points[-1] - points[-2]).normalized()
                else:
                    tangent = (points[idx + 1] - points[idx - 1]).normalized()
                up = Vector((0, 0, 1)) if abs(tangent.z) < 0.92 else Vector((1, 0, 0))
                right = tangent.cross(up).normalized()
                bi = right.cross(tangent).normalized()
                ring = []
                for s in range(sides):
                    ang = (s / sides) * math.tau + twist * idx
                    # Subtle organic ribbing
                    rib = 1.0 + 0.12 * math.sin(ang * 3.0 + idx * 0.9)
                    vpos = pt + (right * math.cos(ang) + bi * math.sin(ang)) * (r * rib)
                    ring.append(bm.verts.new(vpos))
                rings.append(ring)

            for i in range(len(rings) - 1):
                r0, r1 = rings[i], rings[i + 1]
                for s in range(sides):
                    sn = (s + 1) % sides
                    bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            # Cap ends
            bm.faces.new(list(reversed(rings[0])))
            bm.faces.new(rings[-1])
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
            mesh = bpy.data.meshes.new(name)
            bm.to_mesh(mesh)
            bm.free()
            obj = bpy.data.objects.new(name, mesh)
            bpy.context.collection.objects.link(obj)
            obj.data.materials.append(mat)
            BpyEnv.box_uv(obj, 0.8)
            return obj

        @staticmethod
        def pack_all_images() -> None:
            for img in bpy.data.images:
                if img.source == "FILE" and not img.packed_file:
                    try:
                        img.pack()
                    except Exception:
                        pass

        @staticmethod
        def export_glb(objs: list, out_path: Path, keep_alpha: bool = False) -> None:
            out_path.parent.mkdir(parents=True, exist_ok=True)
            BpyEnv.pack_all_images()
            bpy.ops.object.select_all(action="DESELECT")
            for o in objs:
                o.select_set(True)
            bpy.context.view_layer.objects.active = objs[0]
            bpy.ops.export_scene.gltf(
                filepath=str(out_path),
                export_format="GLB",
                use_selection=True,
                export_apply=True,
                export_materials="EXPORT",
                export_image_format="AUTO" if keep_alpha else "JPEG",
                export_image_quality=86,
                export_texcoords=True,
                export_normals=True,
                export_yup=True,
            )

    return bpy, bmesh, Vector, Euler, Matrix, BpyEnv


def _build_botanical_leaf_cluster_rgba(out_path: Path, src_leaf_paths: list[Path], tint_rgb: tuple[float, float, float], seed: int) -> Path:
    """Composites real Poly Haven CC0 leaf textures into a crisp 512x512 RGBA botanical leafy-twig cluster card."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    S = 512
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    rng = random.Random(seed)

    # Sample authentic leaf color/texture patches from Poly Haven cached tree leaf texture if available
    leaf_tex_arr = None
    for p in src_leaf_paths:
        if p.exists():
            try:
                im = Image.open(p).convert("RGBA")
                arr = np.asarray(im, dtype=np.float32) / 255.0
                if arr.shape[2] == 4 and (arr[..., 3] > 0.5).sum() > 200:
                    leaf_tex_arr = arr
                    break
            except Exception:
                pass

    # Draw dark woody branching twig skeleton radiating from center-bottom
    cx, cy = S // 2, int(S * 0.86)
    twig_col = (58, 48, 38, 255)
    branches = [
        ((cx, cy), (cx, int(S * 0.22)), 6),
        ((cx, int(S * 0.68)), (int(S * 0.24), int(S * 0.42)), 4),
        ((cx, int(S * 0.64)), (int(S * 0.76), int(S * 0.38)), 4),
        ((cx, int(S * 0.44)), (int(S * 0.28), int(S * 0.22)), 3),
        ((cx, int(S * 0.42)), (int(S * 0.74), int(S * 0.20)), 3),
    ]
    for p0, p1, w in branches:
        draw.line([p0, p1], fill=twig_col, width=w)

    # Populate dense overlapping naturalistic serrated oval NYC plane/elm leaves along the twigs
    # Desaturated overcast Prototype olive-green / dusty autumn foliage palette
    base_r, base_g, base_b = [int(c * 255) for c in tint_rgb]
    if leaf_tex_arr is not None:
        mask = leaf_tex_arr[..., 3] > 0.5
        mean_rgb = leaf_tex_arr[mask, :3].mean(axis=0)
        # Blend Poly Haven botanical pigment with Prototype overcast olive tint
        base_r = int(np.clip((mean_rgb[0] * 0.45 + tint_rgb[0] * 0.55) * 235, 35, 165))
        base_g = int(np.clip((mean_rgb[1] * 0.45 + tint_rgb[1] * 0.55) * 235, 45, 175))
        base_b = int(np.clip((mean_rgb[2] * 0.45 + tint_rgb[2] * 0.55) * 235, 25, 125))

    for _ in range(115):
        # Pick random point along one of the twig segments with radial spread
        p0, p1, _ = rng.choice(branches)
        t = rng.uniform(0.08, 1.05)
        lx = p0[0] + (p1[0] - p0[0]) * t + rng.uniform(-78, 78)
        ly = p0[1] + (p1[1] - p0[1]) * t + rng.uniform(-72, 62)
        if lx < 36 or lx > S - 36 or ly < 32 or ly > S - 32:
            continue
        ang = rng.uniform(0, math.tau)
        rx = rng.uniform(16, 30)
        ry = rng.uniform(9, 17)
        shade = rng.uniform(0.72, 1.20)
        autumn_shift = rng.uniform(-10, 14)
        col = (
            int(np.clip(base_r * shade + autumn_shift, 25, 195)),
            int(np.clip(base_g * shade + autumn_shift * 0.3, 30, 195)),
            int(np.clip(base_b * shade - 4, 18, 145)),
            255,
        )
        # Pointed botanical leaf polygon (8 vertices)
        pts = []
        for k in range(8):
            a = (k / 8.0) * math.tau
            px = math.cos(a) * rx
            py = math.sin(a) * ry * (1.0 - 0.25 * abs(math.cos(a)))
            # Rotate
            wx = lx + px * math.cos(ang) - py * math.sin(ang)
            wy = ly + px * math.sin(ang) + py * math.cos(ang)
            pts.append((wx, wy))
        draw.polygon(pts, fill=col)
        # Subtle darker midrib vein
        v0 = (lx - rx * 0.7 * math.cos(ang), ly - rx * 0.7 * math.sin(ang))
        v1 = (lx + rx * 0.7 * math.cos(ang), ly + rx * 0.7 * math.sin(ang))
        draw.line([v0, v1], fill=(max(col[0] - 24, 15), max(col[1] - 24, 18), max(col[2] - 18, 12), 255), width=1)

    canvas.save(out_path, format="PNG", optimize=True)
    return out_path


def _build_realistic_nyc_tree(bpy, bmesh, Vector, Euler, BpyEnv, bark_a: Path, bark_n: Path, bark_r: Path, leaf_rgba_path: Path, target_h: float, seed: int, wide_canopy: bool) -> list:
    """Builds a lush, realistic branched NYC deciduous street tree (<= 2,200 tris):
    - Forked organic trunk + primary & secondary limbs (Poly Haven bark_platanus PBR)
    - ~160 crossed botanical alpha-cutout leafy-twig cards clustered around outer branch tips
    Zero SphereMesh blobs and zero spiky decimation artifacts."""
    rng = random.Random(seed)
    bark_mat = BpyEnv.make_pbr_mat(
        "NYCTreeBark", (0.34, 0.30, 0.26), 0.90, 0.0,
        bark_a, bark_n, bark_r, uv_scale=1.5,
    )
    # Alpha-cutout foliage material using our botanical leafy-twig RGBA card
    leaf_mat = bpy.data.materials.new("NYCTreeFoliage")
    leaf_mat.use_nodes = True
    nt = leaf_mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    bsdf.inputs["Roughness"].default_value = 0.82
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Emission Strength"].default_value = 0.0
    tex = nt.nodes.new("ShaderNodeTexImage")
    img = bpy.data.images.load(str(leaf_rgba_path), check_existing=True)
    img.pack()
    tex.image = img
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    if hasattr(leaf_mat, "blend_method"):
        leaf_mat.blend_method = "CLIP"
    if hasattr(leaf_mat, "alpha_threshold"):
        leaf_mat.alpha_threshold = 0.45

    bark_parts = []
    # Main trunk rising from Y=0 (Blender Z=0) with slight natural organic crook up to crown fork (~2.4m)
    fork_z = 2.35 if not wide_canopy else 2.15
    lean_x = rng.uniform(-0.14, 0.14)
    lean_y = rng.uniform(-0.14, 0.14)
    trunk_pts = [
        Vector((0.0, 0.0, 0.0)),
        Vector((lean_x * 0.3, lean_y * 0.3, fork_z * 0.35)),
        Vector((lean_x * 0.7, lean_y * 0.7, fork_z * 0.72)),
        Vector((lean_x, lean_y, fork_z)),
        Vector((lean_x * 0.85, lean_y * 0.85, fork_z + 1.45)),
    ]
    trunk_r = [0.24, 0.19, 0.16, 0.14, 0.06]
    bark_parts.append(BpyEnv.add_tube_along_curve("Trunk", trunk_pts, trunk_r, bark_mat, sides=7))

    # 6 primary limbs + 12 secondary limbs spreading naturally into full urban canopy
    canopy_anchors: list[tuple[Vector, float]] = []
    n_limbs = 6 if not wide_canopy else 7
    spread_mul = 1.0 if not wide_canopy else 1.24
    for li in range(n_limbs):
        ang = (li / n_limbs) * math.tau + rng.uniform(-0.22, 0.22)
        start_z = fork_z + rng.uniform(-0.15, 0.65)
        p0 = Vector((lean_x * 0.9, lean_y * 0.9, start_z))
        reach = rng.uniform(1.45, 2.05) * spread_mul
        rise = rng.uniform(1.65, 2.45)
        p1 = p0 + Vector((math.cos(ang) * reach * 0.48, math.sin(ang) * reach * 0.48, rise * 0.55))
        p2 = p0 + Vector((math.cos(ang) * reach, math.sin(ang) * reach, rise))
        bark_parts.append(BpyEnv.add_tube_along_curve(f"Limb_{li}", [p0, p1, p2], [0.095, 0.055, 0.025], bark_mat, sides=5))
        canopy_anchors.append((p2, rng.uniform(1.15, 1.55)))
        canopy_anchors.append(((p1 + p2) * 0.5, rng.uniform(1.0, 1.35)))
        # 2 forked sub-branches per primary limb
        for sub_s in (-1.0, 1.0):
            s_ang = ang + sub_s * rng.uniform(0.45, 0.78)
            sp2 = p1 + Vector((math.cos(s_ang) * reach * 0.62, math.sin(s_ang) * reach * 0.62, rise * 0.52))
            bark_parts.append(BpyEnv.add_tube_along_curve(f"SubLimb_{li}_{int(sub_s)}", [p1, sp2], [0.048, 0.018], bark_mat, sides=4))
            canopy_anchors.append((sp2, rng.uniform(1.05, 1.45)))

    # Crown top anchor
    canopy_anchors.append((Vector((lean_x * 0.8, lean_y * 0.8, fork_z + 2.95)), 1.55))
    canopy_anchors.append((Vector((lean_x * 0.5, lean_y * 0.5, fork_z + 2.25)), 1.45))

    trunk_obj = BpyEnv.join_objects(bark_parts, "TreeTrunk")
    for p in trunk_obj.data.polygons:
        p.use_smooth = True

    # Build lush crossed botanical alpha-card clusters around every limb tip (~640 quads = 1,280 tris)
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.verify()
    card_count = 0
    for anchor, c_rad in canopy_anchors:
        # 10 varied tilted crossed cards per anchor for rich 360-degree silhouette with zero gaps
        for ci in range(10):
            if card_count >= 310:
                break
            off = Vector((
                rng.uniform(-c_rad * 0.55, c_rad * 0.55),
                rng.uniform(-c_rad * 0.55, c_rad * 0.55),
                rng.uniform(-c_rad * 0.38, c_rad * 0.45),
            ))
            pos = anchor + off
            card_sz = rng.uniform(0.92, 1.42)
            # Random 3D orientation biased slightly outward from canopy center
            rot = Euler((
                rng.uniform(-0.85, 0.85),
                rng.uniform(-0.85, 0.85),
                rng.uniform(0.0, math.tau),
            ), "XYZ").to_matrix()
            hs = card_sz * 0.5
            local_pts = [
                Vector((-hs, 0.0, -hs)),
                Vector((hs, 0.0, -hs)),
                Vector((hs, 0.0, hs)),
                Vector((-hs, 0.0, hs)),
            ]
            # Add front & back (two-sided card so visible from all angles regardless of backface culling)
            vs = [bm.verts.new(pos + rot @ lp) for lp in local_pts]
            uvs = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
            f_front = bm.faces.new(vs)
            for loop, uv in zip(f_front.loops, uvs):
                loop[uv_layer].uv = uv
            vs_b = [bm.verts.new(pos + rot @ lp + rot @ Vector((0, 0.002, 0))) for lp in reversed(local_pts)]
            f_back = bm.faces.new(vs_b)
            for loop, uv in zip(f_back.loops, reversed(uvs)):
                loop[uv_layer].uv = uv
            card_count += 1

    leaf_mesh = bpy.data.meshes.new("TreeCanopy")
    bm.to_mesh(leaf_mesh)
    bm.free()
    leaf_obj = bpy.data.objects.new("TreeCanopy", leaf_mesh)
    bpy.context.collection.objects.link(leaf_obj)
    leaf_obj.data.materials.append(leaf_mat)

    objs = [trunk_obj, leaf_obj]
    BpyEnv.normalize_and_ground(objs, target_height=target_h, center_xy=True)
    return objs


def build_all_props(only_props: set[str] | None = None) -> None:
    print("\n=== [Stage 3] Building 18 Remodeled NYC, Hive & Checkpoint Props ===")
    bpy, bmesh, Vector, Euler, Matrix, BpyEnv = _init_bpy_helpers()
    PROPS_OUT_DIR.mkdir(parents=True, exist_ok=True)

    def want(stem: str) -> bool:
        return only_props is None or stem in only_props

    # Common cached PBR paths
    p_rust_a = _find_ph_ch("rusty_metal_02", "albedo")
    p_rust_n = _find_ph_ch("rusty_metal_02", "normal")
    p_rust_r = _find_ph_ch("rusty_metal_02", "roughness")
    p_corr_a = _find_ph_ch("corrugated_iron_02", "albedo")
    p_corr_n = _find_ph_ch("corrugated_iron_02", "normal")
    p_corr_r = _find_ph_ch("corrugated_iron_02", "roughness")
    p_met_a = _find_ph_ch("metal_plate_02", "albedo")
    p_met_n = _find_ph_ch("metal_plate_02", "normal")
    p_met_r = _find_ph_ch("metal_plate_02", "roughness")
    p_conc_a = _find_ph_ch("concrete_wall_008", "albedo")
    p_conc_n = _find_ph_ch("concrete_wall_008", "normal")
    p_conc_r = _find_ph_ch("concrete_wall_008", "roughness")

    p_bio_a = PBR_OUT_DIR / "biomass_tissue_albedo.png"
    p_bio_n = PBR_OUT_DIR / "biomass_tissue_normal.png"
    p_bio_r = PBR_OUT_DIR / "biomass_tissue_roughness.png"
    p_brick_a = PBR_OUT_DIR / "facade_brick_nyc_albedo.png"
    p_brick_n = PBR_OUT_DIR / "facade_brick_nyc_normal.png"
    p_brick_r = PBR_OUT_DIR / "facade_brick_nyc_roughness.png"
    p_wood_a = TEX_CACHE_DIR / "wood_stave_albedo.png"
    p_wood_n = TEX_CACHE_DIR / "wood_stave_normal.png"
    p_wood_r = TEX_CACHE_DIR / "wood_stave_roughness.png"
    p_haz_a = TEX_CACHE_DIR / "barricade_hazard_albedo.png"
    p_bur_a = TEX_CACHE_DIR / "burlap_albedo.png"
    p_bur_n = TEX_CACHE_DIR / "burlap_normal.png"

    # ------------------------------------------------------------------
    # 1. nyc_tree_01.glb (Branched NYC Street Tree w/ CC0 Poly Haven bark + botanical leaf cards <= 2,500 tris)
    # Use JPEG-encoded 512px bark maps so keep_alpha=True packs crisp RGBA PNG leaves + compact JPEG bark!
    p_bark_a = TEX_CACHE_DIR / "bark_512_albedo.jpg"
    p_bark_n = TEX_CACHE_DIR / "bark_512_normal.jpg"
    p_bark_r = TEX_CACHE_DIR / "bark_512_roughness.jpg"
    for src_ch, dst_p, mode in (
        ("albedo", p_bark_a, "RGB"),
        ("normal", p_bark_n, "RGB"),
        ("roughness", p_bark_r, "L"),
    ):
        if not dst_p.exists():
            Image.open(_find_ph_ch("bark_platanus", src_ch)).convert(mode).resize((512, 512), Image.Resampling.LANCZOS).save(dst_p, format="JPEG", quality=85)

    if want("nyc_tree_01"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("tree_small_02")
        ph_leaves = list((src.parent / "textures").glob("*leaf*")) if (src.parent / "textures").exists() else []
        card_png = TEX_CACHE_DIR / "nyc_leaf_cluster_01.png"
        if not card_png.exists():
            card_png = CACHE_DIR / "prop_tex" / "nyc_leaf_cluster_01.png"
            if not card_png.exists():
                _build_botanical_leaf_cluster_rgba(card_png, ph_leaves, (0.36, 0.42, 0.25), seed=101)
        objs = _build_realistic_nyc_tree(bpy, bmesh, Vector, Euler, BpyEnv, p_bark_a, p_bark_n, p_bark_r, card_png, target_h=6.2, seed=101, wide_canopy=False)
        BpyEnv.export_glb(objs, PROPS_OUT_DIR / "nyc_tree_01.glb", keep_alpha=True)
        print(f"  [PROP] nyc_tree_01.glb ({sum(BpyEnv.count_tris(o) for o in objs)} tris)")

    # ------------------------------------------------------------------
    # 2. nyc_tree_02.glb (Wider NYC Elm/Plane Street Tree <= 2,500 tris)
    # ------------------------------------------------------------------
    if want("nyc_tree_02"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("island_tree_01")
        ph_leaves = list((src.parent / "textures").glob("*leaf*")) if (src.parent / "textures").exists() else []
        card_png = TEX_CACHE_DIR / "nyc_leaf_cluster_02.png"
        if not card_png.exists():
            card_png = CACHE_DIR / "prop_tex" / "nyc_leaf_cluster_02.png"
            if not card_png.exists():
                _build_botanical_leaf_cluster_rgba(card_png, ph_leaves, (0.39, 0.38, 0.22), seed=202)
        objs = _build_realistic_nyc_tree(bpy, bmesh, Vector, Euler, BpyEnv, p_bark_a, p_bark_n, p_bark_r, card_png, target_h=6.8, seed=202, wide_canopy=True)
        BpyEnv.export_glb(objs, PROPS_OUT_DIR / "nyc_tree_02.glb", keep_alpha=True)
        print(f"  [PROP] nyc_tree_02.glb ({sum(BpyEnv.count_tris(o) for o in objs)} tris)")

    # ------------------------------------------------------------------
    # 3. nyc_water_tower.glb (Classic NYC wooden barrel + lattice steel tower)
    # ------------------------------------------------------------------
    if want("nyc_water_tower"):
        BpyEnv.clear_scene()
        wood_mat = BpyEnv.make_pbr_mat("WoodStave", (0.42, 0.31, 0.21), 0.89, 0.0, p_wood_a, p_wood_n, p_wood_r, uv_scale=1.0, normal_strength=1.15, tint=(0.56, 0.44, 0.34))
        steel_mat = BpyEnv.make_pbr_mat("LatticeSteel", (0.14, 0.145, 0.15), 0.66, 0.58, p_rust_a, p_rust_n, p_rust_r, tint=(0.28, 0.27, 0.26))
        roof_mat = BpyEnv.make_pbr_mat("TowerRoof", (0.17, 0.18, 0.19), 0.72, 0.42, p_met_a, p_met_n, p_met_r, tint=(0.34, 0.35, 0.36))

        parts = []
        leg_h = 3.6
        bot_off = 1.48
        top_off = 1.18
        # 4 splayed corner legs + center riser pipe
        for sx in (-1, 1):
            for sy in (-1, 1):
                p0 = Vector((sx * bot_off, sy * bot_off, 0.0))
                p1 = Vector((sx * top_off, sy * top_off, leg_h))
                parts.append(BpyEnv.add_tube_along_curve("Leg", [p0, p1], [0.09, 0.08], steel_mat, sides=4))
                # Foot plate
                parts.append(BpyEnv.add_box("FootPlate", (0.34, 0.34, 0.06), (p0.x, p0.y, 0.03), steel_mat))
        # Horizontal tie beams & X cross-bracing on all 4 sides
        for z_frac in (0.48, 0.96):
            r_off = bot_off + (top_off - bot_off) * z_frac
            z = leg_h * z_frac
            for s in (-1, 1):
                parts.append(BpyEnv.add_box("TieX", (r_off * 2.0, 0.09, 0.11), (0.0, s * r_off, z), steel_mat))
                parts.append(BpyEnv.add_box("TieY", (0.09, r_off * 2.0, 0.11), (s * r_off, 0.0, z), steel_mat))
        # X diagonal braces (lower + upper bays)
        for z0_f, z1_f in ((0.03, 0.48), (0.48, 0.96)):
            r0 = bot_off + (top_off - bot_off) * z0_f
            r1 = bot_off + (top_off - bot_off) * z1_f
            z0, z1 = leg_h * z0_f, leg_h * z1_f
            for s in (-1, 1):
                parts.append(BpyEnv.add_tube_along_curve("Brace", [Vector((-r0, s * r0, z0)), Vector((r1, s * r1, z1))], [0.035, 0.035], steel_mat, sides=4))
                parts.append(BpyEnv.add_tube_along_curve("Brace", [Vector((r0, s * r0, z0)), Vector((-r1, s * r1, z1))], [0.035, 0.035], steel_mat, sides=4))
                parts.append(BpyEnv.add_tube_along_curve("Brace", [Vector((s * r0, -r0, z0)), Vector((s * r1, r1, z1))], [0.035, 0.035], steel_mat, sides=4))
                parts.append(BpyEnv.add_tube_along_curve("Brace", [Vector((s * r0, r0, z0)), Vector((s * r1, -r1, z1))], [0.035, 0.035], steel_mat, sides=4))

        # Center insulated water supply riser pipe
        parts.append(BpyEnv.add_cyl("RiserPipe", 0.24, 0.24, leg_h, 12, (0.0, 0.0, leg_h * 0.5), wood_mat))
        # Steel deck & wooden dunnage beams
        parts.append(BpyEnv.add_box("Deck", (3.1, 3.1, 0.16), (0.0, 0.0, leg_h + 0.08), steel_mat))
        for bx in (-0.95, -0.32, 0.32, 0.95):
            parts.append(BpyEnv.add_box("Dunnage", (0.14, 2.85, 0.18), (bx, 0.0, leg_h + 0.24), wood_mat))
        # Wooden stave barrel + 7 iron tension hoops
        barrel_base = leg_h + 0.32
        barrel_h = 3.1
        parts.append(BpyEnv.add_cyl("Barrel", 1.38, 1.32, barrel_h, 20, (0.0, 0.0, barrel_base + barrel_h * 0.5), wood_mat))
        for hi in range(7):
            t = 0.06 + (hi / 6.0) * 0.86
            r_h = 1.38 + (1.32 - 1.38) * t + 0.025
            parts.append(BpyEnv.add_cyl("Hoop", r_h, r_h, 0.055, 20, (0.0, 0.0, barrel_base + t * barrel_h), steel_mat))
        # Conical sheet-metal roof + finial
        roof_base = barrel_base + barrel_h
        parts.append(BpyEnv.add_cyl("ConicalRoof", 1.62, 0.07, 1.45, 20, (0.0, 0.0, roof_base + 0.70), roof_mat))
        parts.append(BpyEnv.add_cyl("Finial", 0.05, 0.02, 0.45, 8, (0.0, 0.0, roof_base + 1.58), steel_mat))
        # Side steel access ladder
        for lx in (-0.20, 0.20):
            parts.append(BpyEnv.add_box("LadderRail", (0.045, 0.045, roof_base - 0.2), (lx, -1.56, (roof_base - 0.2) * 0.5), steel_mat))
        for rz in np.linspace(0.35, roof_base - 0.45, 16):
            parts.append(BpyEnv.add_box("Rung", (0.40, 0.03, 0.03), (0.0, -1.56, float(rz)), steel_mat))

        joined = BpyEnv.join_objects(parts, "NYCWaterTower")
        BpyEnv.normalize_and_ground([joined], target_height=8.4, center_xy=True)
        BpyEnv.decimate_to(joined, 3400)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_water_tower.glb")
        print(f"  [PROP] nyc_water_tower.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 4. nyc_fire_escape.glb (Assembled 2-tier Manhattan wrought-iron fire escape, wall-mount back at Z=0)
    # ------------------------------------------------------------------
    if want("nyc_fire_escape"):
        BpyEnv.clear_scene()
        iron_mat = BpyEnv.make_pbr_mat("WroughtIron", (0.11, 0.115, 0.125), 0.56, 0.74, p_rust_a, p_rust_n, p_rust_r, tint=(0.24, 0.24, 0.25))
        parts = []
        w_balc = 4.4
        d_balc = 1.15
        for lv_z in (3.2, 6.4):
            # Cantilevered iron deck + wall support brackets + slatted grate bars
            parts.append(BpyEnv.add_box("DeckFrame", (w_balc, d_balc, 0.08), (0.0, -d_balc * 0.5, lv_z), iron_mat))
            for bx in (-w_balc * 0.44, 0.0, w_balc * 0.44):
                parts.append(BpyEnv.add_tube_along_curve("WallBracket", [Vector((bx, -0.02, lv_z - 0.85)), Vector((bx, -d_balc + 0.08, lv_z - 0.04))], [0.032, 0.032], iron_mat, sides=4))
            # Outer & side guardrails + vertical iron pickets
            parts.append(BpyEnv.add_box("TopRailF", (w_balc, 0.05, 0.05), (0.0, -d_balc, lv_z + 1.02), iron_mat))
            parts.append(BpyEnv.add_box("MidRailF", (w_balc, 0.035, 0.035), (0.0, -d_balc, lv_z + 0.52), iron_mat))
            for sx in (-1.0, 1.0):
                parts.append(BpyEnv.add_box("SideTopRail", (0.05, d_balc, 0.05), (sx * w_balc * 0.5, -d_balc * 0.5, lv_z + 1.02), iron_mat))
                parts.append(BpyEnv.add_box("SideMidRail", (0.035, d_balc, 0.035), (sx * w_balc * 0.5, -d_balc * 0.5, lv_z + 0.52), iron_mat))
                for py in (-0.32, -0.72):
                    parts.append(BpyEnv.add_box("SidePicket", (0.024, 0.024, 1.00), (sx * w_balc * 0.5, py, lv_z + 0.52), iron_mat))
            for px in np.linspace(-w_balc * 0.48, w_balc * 0.48, 17):
                parts.append(BpyEnv.add_box("Picket", (0.024, 0.024, 1.00), (float(px), -d_balc, lv_z + 0.52), iron_mat))

        # Diagonal zig-zag steel stair flight between level 1 (3.2m) & level 2 (6.4m) + handrails + 10 treads
        p_bot = Vector((-1.45, -0.58, 3.24))
        p_top = Vector((1.45, -0.58, 6.38))
        for dy in (-0.26, 0.26):
            parts.append(BpyEnv.add_tube_along_curve("StairStringer", [p_bot + Vector((0, dy, 0)), p_top + Vector((0, dy, 0))], [0.05, 0.05], iron_mat, sides=4))
            parts.append(BpyEnv.add_tube_along_curve("StairHandrail", [p_bot + Vector((0, dy, 0.90)), p_top + Vector((0, dy, 0.90))], [0.024, 0.024], iron_mat, sides=4))
        for ti in range(10):
            t = (ti + 0.5) / 10.0
            tp = p_bot.lerp(p_top, t)
            parts.append(BpyEnv.add_box("Tread", (0.24, 0.52, 0.035), (tp.x, tp.y, tp.z), iron_mat))

        # Lower vertical drop-ladder extending down to Y = 0.0 so fire escape grounds cleanly & looks authentic
        for lx in (-1.92, -1.52):
            parts.append(BpyEnv.add_box("DropRail", (0.038, 0.038, 3.28), (lx, -0.96, 1.64), iron_mat))
        for rz in np.linspace(0.28, 3.02, 10):
            parts.append(BpyEnv.add_box("DropRung", (0.40, 0.024, 0.024), (-1.72, -0.96, float(rz)), iron_mat))

        joined = BpyEnv.join_objects(parts, "NYCFireEscape")
        BpyEnv.normalize_and_ground([joined], target_height=7.45, center_xy=True, align_back_y_zero=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_fire_escape.glb")
        print(f"  [PROP] nyc_fire_escape.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 5. nyc_rooftop_hvac.glb (Poly Haven exterior_aircon_unit + modular_airduct + stair bulkhead)
    # ------------------------------------------------------------------
    if want("nyc_rooftop_hvac"):
        BpyEnv.clear_scene()
        ac_src = fetch_ph_model("exterior_aircon_unit")
        duct_src = fetch_ph_model("modular_airduct_circular_01")
        ac_objs = BpyEnv.import_clean_meshes(ac_src)
        ac = BpyEnv.join_objects(ac_objs, "ACUnit")
        BpyEnv.decimate_to(ac, 1100)
        BpyEnv.normalize_and_ground([ac], target_height=1.25, center_xy=True)
        ac.location = Vector((1.55, 0.15, 0.16))

        duct_objs = BpyEnv.import_clean_meshes(duct_src)
        duct = BpyEnv.join_objects(duct_objs, "Duct")
        BpyEnv.decimate_to(duct, 850)
        BpyEnv.normalize_and_ground([duct], target_height=1.15, center_xy=True)
        duct.location = Vector((0.72, 0.15, 0.55))

        conc_mat = BpyEnv.make_pbr_mat("BulkheadConcrete", (0.24, 0.24, 0.23), 0.92, 0.02, p_conc_a, p_conc_n, p_conc_r, uv_scale=0.6, normal_strength=1.15, tint=(0.46, 0.45, 0.43))
        door_mat = BpyEnv.make_pbr_mat("SteelDoor", (0.14, 0.15, 0.16), 0.58, 0.62, p_met_a, p_met_n, p_met_r, tint=(0.28, 0.29, 0.31))
        galv_mat = BpyEnv.make_pbr_mat("GalvanizedSteel", (0.28, 0.30, 0.32), 0.52, 0.64, p_met_a, p_met_n, p_met_r, tint=(0.44, 0.46, 0.48))
        tar_mat = BpyEnv.make_pbr_mat("BulkheadTarTrim", (0.09, 0.092, 0.096), 0.88, 0.04, p_conc_a, p_conc_n, p_conc_r, uv_scale=0.8, tint=(0.20, 0.20, 0.21))

        extra = [
            # Stair access bulkhead structure with weathered tar flashing base & dark coping
            BpyEnv.add_box("BulkheadWall", (2.4, 2.2, 2.55), (-0.85, 0.0, 1.275), conc_mat, bevel=0.03),
            BpyEnv.add_box("BulkheadTarBase", (2.54, 2.34, 0.22), (-0.85, 0.0, 0.11), tar_mat, bevel=0.015),
            BpyEnv.add_box("BulkheadCap", (2.64, 2.44, 0.18), (-0.85, 0.0, 2.60), tar_mat, bevel=0.02),
            BpyEnv.add_box("DoorFrame", (1.06, 0.12, 2.12), (-0.85, -1.11, 1.06), door_mat),
            BpyEnv.add_box("FireDoor", (0.94, 0.08, 2.02), (-0.85, -1.15, 1.04), door_mat),
            BpyEnv.add_box("DoorHandle", (0.16, 0.08, 0.04), (-0.52, -1.21, 1.02), galv_mat),
            # Steel chiller skid + louvered box unit beside bulkhead + conduit pipe
            BpyEnv.add_box("SkidA", (1.85, 0.12, 0.16), (1.35, -0.50, 0.08), door_mat),
            BpyEnv.add_box("SkidB", (1.85, 0.12, 0.16), (1.35, 0.75, 0.08), door_mat),
            BpyEnv.add_box("VentHousing", (0.95, 0.85, 0.75), (1.45, -0.58, 0.54), galv_mat, bevel=0.02),
            BpyEnv.add_cyl("FanShroud", 0.34, 0.34, 0.16, 14, (1.45, -0.58, 0.96), door_mat),
            BpyEnv.add_box("BridgeDuct", (0.95, 0.42, 0.42), (0.65, -0.55, 0.78), galv_mat),
            BpyEnv.add_cyl("ConduitRiser", 0.045, 0.045, 1.45, 8, (0.36, -1.06, 1.85), door_mat),
            BpyEnv.add_cyl("ConduitRun", 0.045, 0.045, 1.55, 8, (0.36, -0.32, 2.52), door_mat, rot_deg=(90.0, 0.0, 0.0)),
        ]
        all_hvac = [ac, duct] + extra
        BpyEnv.normalize_and_ground(all_hvac, target_height=2.75, center_xy=True)
        total = sum(BpyEnv.count_tris(o) for o in all_hvac)
        BpyEnv.export_glb(all_hvac, PROPS_OUT_DIR / "nyc_rooftop_hvac.glb")
        print(f"  [PROP] nyc_rooftop_hvac.glb ({total} tris)")

    # ------------------------------------------------------------------
    # 6. nyc_street_railing.glb (Manhattan wrought-iron railing matching street_wallrun.jpg)
    # ------------------------------------------------------------------
    if want("nyc_street_railing"):
        BpyEnv.clear_scene()
        iron_mat = BpyEnv.make_pbr_mat("RailIron", (0.09, 0.095, 0.105), 0.50, 0.76, p_rust_a, p_rust_n, p_rust_r, tint=(0.22, 0.22, 0.23))
        stone_mat = BpyEnv.make_pbr_mat("GraniteCurb", (0.48, 0.47, 0.45), 0.86, 0.02, p_conc_a, p_conc_n, p_conc_r, uv_scale=0.8)
        parts = [
            BpyEnv.add_box("StonePlinth", (3.0, 0.24, 0.22), (0.0, 0.0, 0.11), stone_mat, bevel=0.015),
            BpyEnv.add_box("TopRail", (3.0, 0.065, 0.05), (0.0, 0.0, 1.12), iron_mat),
            BpyEnv.add_box("UpperRail", (2.94, 0.045, 0.035), (0.0, 0.0, 0.96), iron_mat),
            BpyEnv.add_box("BottomRail", (2.94, 0.045, 0.035), (0.0, 0.0, 0.28), iron_mat),
        ]
        for px in (-1.46, 0.0, 1.46):
            parts.append(BpyEnv.add_box("Post", (0.085, 0.085, 0.98), (px, 0.0, 0.69), iron_mat))
            parts.append(BpyEnv.add_cyl("PostCap", 0.068, 0.015, 0.09, 4, (px, 0.0, 1.22), iron_mat, rot_deg=(0, 0, 45)))
        for x_picket in np.linspace(-1.32, 1.32, 19):
            if abs(x_picket) < 0.06:
                continue
            parts.append(BpyEnv.add_box("Picket", (0.024, 0.024, 0.84), (float(x_picket), 0.0, 0.70), iron_mat))
        joined = BpyEnv.join_objects(parts, "NYCStreetRailing")
        BpyEnv.normalize_and_ground([joined], target_height=1.26, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_street_railing.glb")
        print(f"  [PROP] nyc_street_railing.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 7. nyc_street_lamp.glb (Remodeled Poly Haven street_lamp_01 -> NYC cobra-head olive steel)
    # ------------------------------------------------------------------
    if want("nyc_street_lamp"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("street_lamp_01")
        objs = BpyEnv.import_clean_meshes(src)
        pole_mat = BpyEnv.make_pbr_mat("NYCLampSteel", (0.18, 0.21, 0.20), 0.52, 0.72, p_met_a, p_met_n, p_met_r, tint=(0.35, 0.39, 0.37))
        lens_mat = BpyEnv.make_pbr_mat("UnlitGlass", (0.68, 0.70, 0.72), 0.22, 0.15)
        joined = BpyEnv.join_objects(objs, "LampBase")
        BpyEnv.decimate_to(joined, 1800)
        joined.data.materials.clear()
        joined.data.materials.append(pole_mat)
        BpyEnv.normalize_and_ground([joined], target_height=7.6, center_xy=True)
        # Add clean NYC cobra-head luminaire accent if needed while preserving real Poly Haven pole silhouette
        arm_parts = [
            joined,
            BpyEnv.add_box("BaseCollar", (0.36, 0.36, 0.24), (0.0, 0.0, 0.12), pole_mat, bevel=0.02),
            BpyEnv.add_box("LensCap", (0.24, 0.36, 0.04), (0.0, -0.45, 7.38), lens_mat),
        ]
        BpyEnv.normalize_and_ground(arm_parts, target_height=7.6, center_xy=True)
        BpyEnv.export_glb(arm_parts, PROPS_OUT_DIR / "nyc_street_lamp.glb")
        print(f"  [PROP] nyc_street_lamp.glb ({sum(BpyEnv.count_tris(o) for o in arm_parts)} tris)")

    # ------------------------------------------------------------------
    # 8. nyc_traffic_light.glb (NYCDOT cantilevered yellow signal gantry)
    # ------------------------------------------------------------------
    if want("nyc_traffic_light"):
        BpyEnv.clear_scene()
        steel_mat = BpyEnv.make_pbr_mat("GantrySteel", (0.20, 0.23, 0.22), 0.52, 0.72, p_met_a, p_met_n, p_met_r, tint=(0.38, 0.42, 0.40))
        yellow_mat = BpyEnv.make_pbr_mat("NYCDOTYellow", (0.68, 0.50, 0.11), 0.50, 0.22, p_met_a, p_met_n, p_met_r, tint=(0.88, 0.66, 0.18))
        visor_mat = BpyEnv.make_pbr_mat("DarkHood", (0.08, 0.085, 0.09), 0.62, 0.35)
        sign_mat = BpyEnv.make_pbr_mat("StreetSignGreen", (0.10, 0.26, 0.16), 0.54, 0.18)
        lens_r = BpyEnv.make_pbr_mat("LensRedUnlit", (0.28, 0.06, 0.05), 0.18, 0.1)
        lens_y = BpyEnv.make_pbr_mat("LensAmberUnlit", (0.34, 0.24, 0.05), 0.18, 0.1)
        lens_g = BpyEnv.make_pbr_mat("LensGreenUnlit", (0.07, 0.26, 0.12), 0.18, 0.1)

        parts = [
            BpyEnv.add_cyl("Foot", 0.28, 0.22, 0.60, 10, (0.0, 0.0, 0.30), steel_mat),
            BpyEnv.add_cyl("Pole", 0.14, 0.095, 6.70, 10, (0.0, 0.0, 3.35), steel_mat),
            BpyEnv.add_cyl("MastArm", 0.085, 0.06, 6.20, 10, (3.10, 0.0, 6.15), steel_mat, rot_deg=(0, 90, 0)),
            BpyEnv.add_box("ArmBracket", (0.55, 0.22, 0.42), (0.30, 0.0, 6.12), steel_mat),
            BpyEnv.add_box("StreetSign", (1.25, 0.04, 0.28), (1.75, 0.0, 6.36), sign_mat),
            BpyEnv.add_box("PedBox", (0.30, 0.26, 0.44), (0.26, 0.0, 3.10), yellow_mat, bevel=0.015),
        ]
        for sx in (3.0, 5.75):
            parts.append(BpyEnv.add_box("DropMount", (0.07, 0.07, 0.45), (sx, 0.0, 5.95), steel_mat))
            parts.append(BpyEnv.add_box("SignalBox", (0.36, 0.32, 1.02), (sx, 0.0, 5.32), yellow_mat, bevel=0.02))
            for dz, lmat in ((0.30, lens_r), (0.0, lens_y), (-0.30, lens_g)):
                parts.append(BpyEnv.add_cyl("Visor", 0.115, 0.11, 0.16, 10, (sx, -0.20, 5.32 + dz), visor_mat, rot_deg=(90, 0, 0)))
                parts.append(BpyEnv.add_cyl("Lens", 0.095, 0.095, 0.03, 10, (sx, -0.16, 5.32 + dz), lmat, rot_deg=(90, 0, 0)))
        joined = BpyEnv.join_objects(parts, "NYCTrafficLight")
        BpyEnv.normalize_and_ground([joined], target_height=6.75, center_xy=False)
        # Keep pole base centered on X=0, Y=0, Z=0
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_traffic_light.glb")
        print(f"  [PROP] nyc_traffic_light.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 9. nyc_hydrant.glb (Single decimated local Poly Haven fire_hydrant: 86k -> <= 2,200 tris)
    # ------------------------------------------------------------------
    if want("nyc_hydrant"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("fire_hydrant")
        objs = BpyEnv.import_clean_meshes(src)
        # Poly Haven fire_hydrant bundles 2 hydrants side by side along X; keep ONLY the single primary hydrant!
        mins_all, maxs_all = BpyEnv.world_bounds(objs)
        mid_x = (mins_all.x + maxs_all.x) * 0.5
        single = []
        for o in objs:
            o_min, o_max = BpyEnv.world_bounds([o])
            if (o_min.x + o_max.x) * 0.5 <= mid_x + 0.02:
                single.append(o)
        if single and len(single) < len(objs):
            for o in objs:
                if o not in single:
                    bpy.data.objects.remove(o, do_unlink=True)
            objs = single
        joined = BpyEnv.join_objects(objs, "NYCHydrant")
        # Poly Haven fire_hydrant is already manifold — decimate with weld_dist=0.0 to preserve crisp round base & flanges!
        BpyEnv.decimate_to(joined, 1950, weld_dist=0.0)
        for mat in joined.data.materials:
            if mat and mat.use_nodes:
                bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
                if bsdf:
                    bsdf.inputs["Emission Strength"].default_value = 0.0
        BpyEnv.normalize_and_ground([joined], target_height=0.88, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_hydrant.glb")
        print(f"  [PROP] nyc_hydrant.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 10. nyc_dumpster.glb (Weathered heavy steel NYC alley dumpster)
    # ------------------------------------------------------------------
    if want("nyc_dumpster"):
        BpyEnv.clear_scene()
        body_mat = BpyEnv.make_pbr_mat("DumpsterSteel", (0.14, 0.21, 0.16), 0.64, 0.52, p_rust_a, p_rust_n, p_rust_r, tint=(0.28, 0.38, 0.30))
        lid_mat = BpyEnv.make_pbr_mat("DumpsterLid", (0.08, 0.085, 0.09), 0.72, 0.06, p_met_a, p_met_n, p_met_r, tint=(0.18, 0.18, 0.19))
        wheel_mat = BpyEnv.make_pbr_mat("CasterRubber", (0.06, 0.06, 0.065), 0.88, 0.05)

        parts = [
            BpyEnv.add_box("BodyMain", (1.96, 1.32, 1.18), (0.0, 0.0, 0.74), body_mat, bevel=0.025),
            BpyEnv.add_box("TopRim", (2.06, 1.40, 0.08), (0.0, 0.0, 1.33), body_mat, bevel=0.015),
            BpyEnv.add_box("BottomSkid", (1.92, 1.28, 0.08), (0.0, 0.0, 0.14), body_mat),
            # Sloped twin polymer lids (right lid slightly propped open)
            BpyEnv.add_box("LidLeft", (0.94, 1.34, 0.07), (-0.49, 0.0, 1.40), lid_mat, rot_deg=(7.0, 0.0, 0.0), bevel=0.015),
            BpyEnv.add_box("LidRight", (0.94, 1.34, 0.07), (0.49, 0.04, 1.46), lid_mat, rot_deg=(14.0, 0.0, 0.0), bevel=0.015),
        ]
        # Vertical reinforcement ribs & forklift pockets
        for rx in (-0.72, -0.24, 0.24, 0.72):
            parts.append(BpyEnv.add_box("RibF", (0.07, 0.06, 1.08), (rx, -0.68, 0.74), body_mat))
            parts.append(BpyEnv.add_box("RibB", (0.07, 0.06, 1.08), (rx, 0.68, 0.74), body_mat))
        for sx in (-1.03, 1.03):
            parts.append(BpyEnv.add_box("ForkSleeve", (0.14, 0.34, 0.22), (sx, 0.0, 0.78), body_mat))
        for wx in (-0.78, 0.78):
            for wy in (-0.48, 0.48):
                parts.append(BpyEnv.add_cyl("Caster", 0.09, 0.09, 0.06, 10, (wx, wy, 0.09), wheel_mat, rot_deg=(0, 90, 0)))

        joined = BpyEnv.join_objects(parts, "NYCDumpster")
        BpyEnv.normalize_and_ground([joined], target_height=1.52, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_dumpster.glb")
        print(f"  [PROP] nyc_dumpster.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 11. nyc_throwable_crate.glb (Remodeled Poly Haven old_military_crate -> <= 1,800 tris)
    # ------------------------------------------------------------------
    if want("nyc_throwable_crate"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("old_military_crate")
        objs = BpyEnv.import_clean_meshes(src)
        # Poly Haven old_military_crate bundles two crates (_a and _b); keep a single clean throwable crate (_a)
        single_a = [o for o in objs if o.name.lower().endswith("_a")]
        if single_a:
            for o in objs:
                if o not in single_a:
                    bpy.data.objects.remove(o, do_unlink=True)
            objs = single_a
        joined = BpyEnv.join_objects(objs, "BlackwatchCrate")
        BpyEnv.decimate_to(joined, 1750)
        for mat in joined.data.materials:
            if mat and mat.use_nodes:
                bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
                if bsdf:
                    bsdf.inputs["Emission Strength"].default_value = 0.0
        BpyEnv.normalize_and_ground([joined], target_height=0.76, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_throwable_crate.glb")
        print(f"  [PROP] nyc_throwable_crate.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 12. hive_wall_growth.glb (AAA ROUND 2: Creeping clotted-crimson arterial web + dark volcanic pods!)
    # Matches docs/references/street_wallrun.jpg — masonry visible between branching tendons, wet organic sheen, zero tan slabs!
    # ------------------------------------------------------------------
    if want("hive_wall_growth"):
        BpyEnv.clear_scene()
        p_pod_a = TEX_CACHE_DIR / "hive_pod_albedo.png"
        p_pod_e = TEX_CACHE_DIR / "hive_pod_emission.png"
        p_pod_n = TEX_CACHE_DIR / "hive_pod_normal.png"
        p_pod_r = TEX_CACHE_DIR / "hive_pod_roughness.png"
        # Deep clotted dried-blood crimson-black arterial webbing with wet mucus sheen (zero bronze/tan wash!)
        web_mat = BpyEnv.make_pbr_mat(
            "HiveArterialWeb", (0.11, 0.026, 0.024), 0.46, 0.0,
            p_bio_a, p_bio_n, None, uv_scale=0.62, normal_strength=1.60,
            tint=(0.34, 0.10, 0.095), coat_weight=0.18, coat_roughness=0.28,
        )
        tendon_mat = BpyEnv.make_pbr_mat(
            "HiveObsidianTendon", (0.08, 0.018, 0.018), 0.36, 0.0,
            p_bio_a, p_bio_n, None, uv_scale=0.95, normal_strength=1.55,
            tint=(0.28, 0.070, 0.065), coat_weight=0.24, coat_roughness=0.24,
        )
        # Distinct dark charred-crimson oval volcanic egg-pods w/ restrained recessed ember fissures
        ember_pod_mat = BpyEnv.make_pbr_mat(
            "HiveVolcanicPod", (0.13, 0.030, 0.022), 0.48, 0.0,
            p_pod_a, p_pod_n, p_pod_r, uv_scale=1.10, normal_strength=1.65,
            emission_path=p_pod_e, emission_strength=0.40,
            coat_weight=0.12, coat_roughness=0.34, tint=(0.56, 0.32, 0.28),
        )

        rng = random.Random(9024)
        parts = []

        # 1. Fractured irregular organic web islands ONLY around pod clusters & ground skirt (masonry breathes between!)
        sheet_specs = [
            (0.0, 2.1, 3.6, 1.9, 0.4),
            (-2.9, 7.4, 2.3, 2.2, 2.1),
            (2.7, 6.1, 2.4, 2.3, 4.3),
            (-0.3, 4.3, 1.8, 1.7, 5.7),
        ]
        for si, (cx, cz, rx, rz, soff) in enumerate(sheet_specs):
            bm = bmesh.new()
            rings_n = 4
            segs_n = 36
            c_v = bm.verts.new(Vector((cx, -0.065, cz)))
            ring_vs = []
            for r_i in range(1, rings_n + 1):
                t = r_i / rings_n
                row = []
                for s_i in range(segs_n):
                    ang = (s_i / segs_n) * math.tau
                    # Jagged creeping star-web silhouette (deep irregular fingers)
                    lobe = (
                        0.68
                        + 0.26 * math.sin(ang * 5.0 + soff)
                        + 0.16 * math.cos(ang * 9.0 - soff * 1.6)
                    )
                    px = cx + math.cos(ang) * rx * t * lobe
                    pz = max(0.02, cz + math.sin(ang) * rz * t * lobe)
                    py = -0.001 if r_i == rings_n else -max(0.006, ((1.0 - t) ** 1.4) * 0.060 + 0.012 * math.sin(px * 2.2 + pz * 1.9 + soff) * (1.0 - t))
                    row.append(bm.verts.new(Vector((px, py, pz))))
                ring_vs.append(row)
            for s_i in range(segs_n):
                sn = (s_i + 1) % segs_n
                bm.faces.new((c_v, ring_vs[0][sn], ring_vs[0][s_i]))
            for r_i in range(len(ring_vs) - 1):
                for s_i in range(segs_n):
                    sn = (s_i + 1) % segs_n
                    bm.faces.new((ring_vs[r_i][s_i], ring_vs[r_i][sn], ring_vs[r_i + 1][sn], ring_vs[r_i + 1][s_i]))
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
            mesh = bpy.data.meshes.new(f"ArterialCrustSheet_{si}")
            bm.to_mesh(mesh)
            bm.free()
            for poly in mesh.polygons:
                poly.use_smooth = True
            obj = bpy.data.objects.new(f"ArterialCrustSheet_{si}", mesh)
            bpy.context.collection.objects.link(obj)
            obj.data.materials.append(web_mat)
            BpyEnv.box_uv(obj, 0.45)
            parts.append(obj)

        # 2. Dense creeping primary & forked secondary arterial vine cords hugging masonry (Y = -0.018..-0.13m)
        branch_seeds = []
        for ti in range(18):
            ang = -0.14 + (ti / 17.0) * (math.pi + 0.28) + rng.uniform(-0.08, 0.08)
            origin_x = rng.uniform(-2.6, 2.6)
            origin_z = rng.uniform(0.35, 3.6)
            reach = rng.uniform(4.8, 7.4)
            pts = []
            rads = []
            for s in range(8):
                t = s / 7.0
                dist = t * reach
                wiggle = math.sin(t * 5.8 + ti * 1.3) * 0.52 * t
                px = max(-6.4, min(6.4, origin_x + math.cos(ang) * dist - math.sin(ang) * wiggle))
                pz = max(0.03, min(10.9, origin_z + math.sin(ang) * dist * 1.08 + math.cos(ang) * wiggle))
                py = -(0.115 * (1.0 - t * 0.78) + 0.016)
                pts.append(Vector((px, py, pz)))
                rads.append(0.115 * (1.0 - t * 0.84) + 0.016)
                if s in (2, 4, 6):
                    branch_seeds.append((pts[-1].copy(), ang, rads[-1]))
            t_obj = BpyEnv.add_tube_along_curve(f"PrimaryVein_{ti}", pts, rads, tendon_mat, sides=5, twist=0.28)
            for v in t_obj.data.vertices:
                v.co.y *= 0.56
            for poly in t_obj.data.polygons:
                poly.use_smooth = True
            parts.append(t_obj)

        for fi, (b_start, parent_ang, parent_r) in enumerate(branch_seeds[:24]):
            fork_ang = parent_ang + (0.58 if fi % 2 == 0 else -0.58) + rng.uniform(-0.22, 0.22)
            f_len = rng.uniform(1.8, 3.4)
            pts = []
            rads = []
            for s in range(5):
                t = s / 4.0
                d = t * f_len
                wig = math.sin(t * 4.5 + fi) * 0.28 * t
                px = max(-6.5, min(6.5, b_start.x + math.cos(fork_ang) * d - math.sin(fork_ang) * wig))
                pz = max(0.03, min(10.9, b_start.z + math.sin(fork_ang) * d + math.cos(fork_ang) * wig))
                py = -max(0.016, abs(b_start.y) * (1.0 - t * 0.74))
                pts.append(Vector((px, py, pz)))
                rads.append(max(0.014, parent_r * 0.70 * (1.0 - t * 0.78)))
            f_obj = BpyEnv.add_tube_along_curve(f"SecondaryVein_{fi}", pts, rads, tendon_mat, sides=4)
            for v in f_obj.data.vertices:
                v.co.y *= 0.56
            for poly in f_obj.data.polygons:
                poly.use_smooth = True
            parts.append(f_obj)

        # 3. Four Distinct Oval Volcanic Ember-Egg Pods flush-embedded on wall (matching street_wallrun.jpg!)
        pod_specs = [
            ((-3.15, -0.05, 7.65), (0.94, 0.34, 1.28)),
            (( 2.80, -0.05, 6.20), (1.02, 0.36, 1.38)),
            ((-0.45, -0.04, 4.10), (0.82, 0.30, 1.12)),
            (( 0.85, -0.04, 8.85), (0.74, 0.28, 1.00)),
        ]
        for pidx, (loc, sc) in enumerate(pod_specs):
            bm_p = bmesh.new()
            bmesh.ops.create_icosphere(bm_p, subdivisions=3, radius=1.0)
            for v in bm_p.verts:
                bump = 1.0 + 0.09 * math.sin(v.co.x * 5.2 + pidx) * math.cos(v.co.z * 4.8)
                v.co.x *= sc[0] * bump
                v.co.y = min(v.co.y * sc[1] * bump, -loc[1] - 0.008)
                v.co.z *= sc[2] * bump
            m_p = bpy.data.meshes.new(f"VolcanicPod_{pidx}")
            bm_p.to_mesh(m_p)
            bm_p.free()
            for poly in m_p.polygons:
                poly.use_smooth = True
            o_p = bpy.data.objects.new(f"VolcanicPod_{pidx}", m_p)
            bpy.context.collection.objects.link(o_p)
            o_p.location = Vector(loc)
            o_p.data.materials.append(ember_pod_mat)
            BpyEnv.box_uv(o_p, 0.65)
            parts.append(o_p)

            for ri in range(5):
                a = (ri / 5.0) * math.tau + pidx * 0.62 + 0.35
                a1 = a + (0.28 if ri % 2 == 0 else -0.28)
                a2 = a1 + (0.24 if ri % 2 == 0 else -0.24)
                rpts = [
                    Vector((loc[0] + math.cos(a) * sc[0] * 0.68, -sc[1] * 0.68, max(0.06, loc[2] + math.sin(a) * sc[2] * 0.68))),
                    Vector((loc[0] + math.cos(a1) * sc[0] * 1.06, -0.10, max(0.05, loc[2] + math.sin(a1) * sc[2] * 1.06))),
                    Vector((loc[0] + math.cos(a2) * sc[0] * 1.65, -0.022, max(0.04, loc[2] + math.sin(a2) * sc[2] * 1.65))),
                ]
                cr_obj = BpyEnv.add_tube_along_curve(f"PodStrap_{pidx}_{ri}", rpts, [0.068, 0.050, 0.014], tendon_mat, sides=4)
                for v in cr_obj.data.vertices:
                    v.co.y *= 0.60
                for poly in cr_obj.data.polygons:
                    poly.use_smooth = True
                parts.append(cr_obj)

        joined = BpyEnv.join_objects(parts, "HiveWallGrowth")
        if BpyEnv.count_tris(joined) > 6200:
            BpyEnv.decimate_to(joined, 6000, weld_dist=0.002)
        for poly in joined.data.polygons:
            poly.use_smooth = True
        BpyEnv.normalize_and_ground([joined], target_height=11.0, center_xy=True, align_back_y_zero=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "hive_wall_growth.glb")
        print(f"  [PROP] hive_wall_growth.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 13. hive_core_spire.glb (AAA ROUND 2: Massive SOLID Organic Viral Hive Citadel Eruption, ~10.2m!)
    # ZERO hollow stick-teepee gaps! Dense charred-fleshy viral monolith + fractured concrete + flared asphalt skirt!
    # ------------------------------------------------------------------
    if want("hive_core_spire"):
        BpyEnv.clear_scene()
        p_pod_a = TEX_CACHE_DIR / "hive_pod_albedo.png"
        p_pod_e = TEX_CACHE_DIR / "hive_pod_emission.png"
        p_pod_n = TEX_CACHE_DIR / "hive_pod_normal.png"
        p_pod_r = TEX_CACHE_DIR / "hive_pod_roughness.png"
        p_asph_a = PBR_OUT_DIR / "asphalt_nyc_albedo.png"
        p_asph_n = PBR_OUT_DIR / "asphalt_nyc_normal.png"
        p_asph_r = PBR_OUT_DIR / "asphalt_nyc_roughness.png"

        # Matte-damp charred dark dried-blood biomass citadel (ZERO bronze/gold metallic shine!)
        citadel_flesh_mat = BpyEnv.make_pbr_mat(
            "HiveCitadelFlesh", (0.14, 0.045, 0.040), 0.66, 0.0,
            p_bio_a, p_bio_n, None, uv_scale=0.50, normal_strength=1.55,
            tint=(0.72, 0.42, 0.38), coat_weight=0.0,
        )
        root_ridge_mat = BpyEnv.make_pbr_mat(
            "HiveRootRidge", (0.09, 0.028, 0.026), 0.58, 0.0,
            p_bio_a, p_bio_n, None, uv_scale=0.68, normal_strength=1.50,
            tint=(0.48, 0.24, 0.22), coat_weight=0.0,
        )
        ruin_conc_mat = BpyEnv.make_pbr_mat(
            "RuinedHiveConcrete", (0.24, 0.23, 0.22), 0.90, 0.02,
            p_conc_a, p_conc_n, p_conc_r, uv_scale=0.55, normal_strength=1.35,
            tint=(0.48, 0.46, 0.44),
        )
        asph_skirt_mat = BpyEnv.make_pbr_mat(
            "InfectedAsphaltSkirt", (0.16, 0.14, 0.13), 0.86, 0.02,
            p_asph_a, p_asph_n, p_asph_r, uv_scale=0.38,
        )
        heart_ember_mat = BpyEnv.make_pbr_mat(
            "HiveHeartFissure", (0.18, 0.045, 0.026), 0.54, 0.0,
            p_pod_a, p_pod_n, p_pod_r, uv_scale=0.95, normal_strength=1.60,
            emission_path=p_pod_e, emission_strength=0.48,
            coat_weight=0.0,
        )

        rng = random.Random(10224)
        parts = []

        # 1. Wide Flared Infected Asphalt & Ruptured Eruption Mound Base (r ~ 5.6m flaring smoothly down to Z=0!)
        bm_sk = bmesh.new()
        rings_s, segs_s = 6, 36
        c_sk = bm_sk.verts.new(Vector((0.0, 0.0, 1.35)))
        sk_vs = []
        for r_i in range(1, rings_s + 1):
            t = r_i / rings_s
            row = []
            for s_i in range(segs_s):
                ang = (s_i / segs_s) * math.tau
                lobe = 0.86 + 0.18 * math.sin(ang * 5.0 + 0.4) + 0.10 * math.cos(ang * 8.0 - 0.7)
                rad = t * 5.6 * lobe
                hz = 0.0 if r_i == rings_s else max(0.02, ((1.0 - t) ** 1.45) * 1.45 + 0.16 * math.sin(ang * 7.0 + t * 5.0) * (1.0 - t))
                row.append(bm_sk.verts.new(Vector((math.cos(ang) * rad, math.sin(ang) * rad, hz))))
            sk_vs.append(row)
        for s_i in range(segs_s):
            sn = (s_i + 1) % segs_s
            bm_sk.faces.new((c_sk, sk_vs[0][s_i], sk_vs[0][sn]))
        for r_i in range(len(sk_vs) - 1):
            for s_i in range(segs_s):
                sn = (s_i + 1) % segs_s
                bm_sk.faces.new((sk_vs[r_i][s_i], sk_vs[r_i + 1][s_i], sk_vs[r_i + 1][sn], sk_vs[r_i][sn]))
        bmesh.ops.recalc_face_normals(bm_sk, faces=bm_sk.faces)
        m_sk = bpy.data.meshes.new("HiveEruptionBase")
        bm_sk.to_mesh(m_sk)
        bm_sk.free()
        for poly in m_sk.polygons:
            poly.use_smooth = True
        o_sk = bpy.data.objects.new("HiveEruptionBase", m_sk)
        bpy.context.collection.objects.link(o_sk)
        o_sk.data.materials.append(citadel_flesh_mat)
        BpyEnv.box_uv(o_sk, 0.28)
        parts.append(o_sk)

        # 2. DENSE SOLID CHARRED-FLESHY VIRAL CORE CITADEL MONOLITH (fills interior 100% — ZERO hollow teepee!)
        bm_core = bmesh.new()
        bmesh.ops.create_icosphere(bm_core, subdivisions=4, radius=1.0)
        for v in bm_core.verts:
            z01 = (v.co.z + 1.0) * 0.5  # 0 at base -> 1 at peak
            ang = math.atan2(v.co.y, v.co.x)
            # Thick monumental volcanic organic hive fortress tapering to a rugged asymmetric spire peak at Z=10.2m!
            base_r = 3.65 * ((1.0 - z01) ** 0.88) + 0.72 * math.sin(z01 * math.pi) + 0.24 * (1.0 - z01 * 0.45)
            flutes = 1.0 + 0.24 * math.sin(ang * 5.0 + z01 * 3.4) + 0.14 * math.cos(ang * 8.0 - z01 * 4.8)
            bulge = 1.0 + 0.12 * math.sin(z01 * 10.5 + ang * 3.0)
            r_xy = base_r * flutes * bulge
            d_xy = math.hypot(v.co.x, v.co.y)
            if d_xy > 1e-5:
                v.co.x = (v.co.x / d_xy) * r_xy * min(1.0, d_xy * 1.15)
                v.co.y = (v.co.y / d_xy) * r_xy * min(1.0, d_xy * 1.15)
            # Slight menacing lean on upper spire crown
            v.co.x += (z01 * z01) * 0.42
            v.co.z = z01 * 10.2
        bmesh.ops.recalc_face_normals(bm_core, faces=bm_core.faces)
        m_core = bpy.data.meshes.new("HiveSolidMassif")
        bm_core.to_mesh(m_core)
        bm_core.free()
        for poly in m_core.polygons:
            poly.use_smooth = True
        o_core = bpy.data.objects.new("HiveSolidMassif", m_core)
        bpy.context.collection.objects.link(o_core)
        o_core.data.materials.append(citadel_flesh_mat)
        BpyEnv.box_uv(o_core, 0.26)
        parts.append(o_core)

        # 3. Embedded Shattered Manhattan Concrete Masonry Slabs & Ruptured Asphalt Blocks bursting out of sides!
        for ci in range(8):
            ang = (ci / 8.0) * math.tau + 0.35
            z_c = 1.2 + (ci % 4) * 1.55
            rad = 2.75 - (z_c / 10.2) * 1.35
            parts.append(BpyEnv.add_box(
                f"EmbeddedConcrete_{ci}",
                (rng.uniform(1.1, 1.8), rng.uniform(0.65, 1.1), rng.uniform(1.2, 2.4)),
                (math.cos(ang) * rad, math.sin(ang) * rad, z_c),
                ruin_conc_mat if ci % 2 == 0 else asph_skirt_mat,
                rot_deg=(rng.uniform(-24, 24), rng.uniform(-24, 24), math.degrees(ang)),
                bevel=0.06,
            ))

        # 4. 7 Thick Sculpted Organic Buttress Ribs FUSED inward into the spire massif (ZERO chopped log tops!)
        for bi in range(7):
            ang0 = (bi / 7.0) * math.tau + rng.uniform(-0.10, 0.10)
            max_z = 9.4 if bi % 2 == 0 else 8.2
            pts = []
            rads = []
            for s in range(9):
                t = s / 8.0
                ang = ang0 + t * 0.52 + math.sin(t * 3.8 + bi) * 0.12
                # Curves tightly inward along the massif skin and merges seamlessly INTO the upper spire!
                rad_xy = 4.45 * ((1.0 - t) ** 1.32) + 0.22 * (1.0 - t * 0.85)
                z = (t ** 0.90) * max_z
                pts.append(Vector((math.cos(ang) * rad_xy + (t * t) * 0.36, math.sin(ang) * rad_xy, z)))
                # Smooth taper down to 0.015m pointed organic tendril tip fused into crown (NO flat pipe caps!)
                rads.append(max(0.015, 0.78 * ((1.0 - t) ** 1.28)))
            arch_obj = BpyEnv.add_tube_along_curve(f"FusedButtress_{bi}", pts, rads, root_ridge_mat, sides=6, twist=0.28)
            for poly in arch_obj.data.polygons:
                poly.use_smooth = True
            parts.append(arch_obj)

        # 5. 10 Large Glowing Dark-Ember Volcanic Blister Cysts embedded around the solid citadel!
        for si in range(10):
            ang = (si / 10.0) * math.tau + 0.25
            z = 1.6 + (si % 4) * 1.75
            rad = 3.15 * ((1.0 - z / 10.2) ** 0.72) + 0.45
            bm = bmesh.new()
            bmesh.ops.create_icosphere(bm, subdivisions=2, radius=rng.uniform(0.72, 1.08))
            for v in bm.verts:
                v.co.z *= 1.30
                v.co *= 1.0 + 0.14 * math.sin(v.co.x * 5.5 + si)
            sm = bpy.data.meshes.new(f"CitadelPod_{si}")
            bm.to_mesh(sm)
            bm.free()
            for poly in sm.polygons:
                poly.use_smooth = True
            so = bpy.data.objects.new(f"CitadelPod_{si}", sm)
            bpy.context.collection.objects.link(so)
            so.location = Vector((math.cos(ang) * rad, math.sin(ang) * rad, z))
            so.data.materials.append(heart_ember_mat)
            BpyEnv.box_uv(so, 0.70)
            parts.append(so)

        # 6. 8 Street-Cracking Basal Surface Roots & Upturned Broken Asphalt Slabs anchoring into tarmac
        for ri in range(8):
            ang = (ri / 8.0) * math.tau + 0.18
            pts = []
            rads = []
            for s in range(5):
                t = s / 4.0
                d = 2.6 + t * rng.uniform(2.6, 3.6)
                wig = math.sin(t * 4.2 + ri) * 0.35
                px = math.cos(ang) * d - math.sin(ang) * wig
                py = math.sin(ang) * d + math.cos(ang) * wig
                pz = max(0.03, (1.0 - t) * 0.45)
                pts.append(Vector((px, py, pz)))
                rads.append(0.36 * (1.0 - t * 0.84))
            r_obj = BpyEnv.add_tube_along_curve(f"StreetRoot_{ri}", pts, rads, root_ridge_mat, sides=5)
            for poly in r_obj.data.polygons:
                poly.use_smooth = True
            parts.append(r_obj)
            # Upturned asphalt slab next to root eruption
            parts.append(BpyEnv.add_box(
                f"HeavedAsphalt_{ri}",
                (1.15, 0.95, 0.18),
                (math.cos(ang + 0.25) * 4.4, math.sin(ang + 0.25) * 4.4, 0.26),
                asph_skirt_mat,
                rot_deg=(math.sin(ang) * 28.0, -math.cos(ang) * 28.0, math.degrees(ang)),
                bevel=0.03,
            ))

        joined = BpyEnv.join_objects(parts, "HiveCoreSpire")
        if BpyEnv.count_tris(joined) > 9400:
            BpyEnv.decimate_to(joined, 9200, weld_dist=0.002)
        BpyEnv.normalize_and_ground([joined], target_height=10.2, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "hive_core_spire.glb")
        print(f"  [PROP] hive_core_spire.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 14. biomass_ground_patch.glb (AAA REBUILD: Razor-flat jagged arterial ground creep + cracked tarmac!)
    # ZERO muddy pancakes! Flat jagged branching arterial vein web hugging asphalt!
    # ------------------------------------------------------------------
    if want("biomass_ground_patch"):
        BpyEnv.clear_scene()
        web_mat = BpyEnv.make_pbr_mat(
            "GroundArterialWeb", (0.13, 0.042, 0.036), 0.68, 0.0,
            p_bio_a, p_bio_n, None, uv_scale=0.55, normal_strength=1.55,
            tint=(0.68, 0.42, 0.38), coat_weight=0.0,
        )
        vein_mat = BpyEnv.make_pbr_mat(
            "GroundArterialVein", (0.08, 0.026, 0.024), 0.60, 0.0,
            p_bio_a, p_bio_n, None, uv_scale=1.1, normal_strength=1.4,
            tint=(0.42, 0.20, 0.18), coat_weight=0.0,
        )
        asph_chunk_mat = BpyEnv.make_pbr_mat(
            "BrokenAsphaltLip", (0.20, 0.20, 0.21), 0.86, 0.02,
            PBR_OUT_DIR / "asphalt_nyc_albedo.png",
            PBR_OUT_DIR / "asphalt_nyc_normal.png",
            PBR_OUT_DIR / "asphalt_nyc_roughness.png",
            uv_scale=0.65,
        )
        rng = random.Random(14149)

        # Razor-low jagged star-shaped arterial creep sheet (h = 0.005..0.09m, NOT a thick pancake!)
        bm = bmesh.new()
        rings_n = 6
        segs_n = 32
        center_v = bm.verts.new(Vector((0.0, 0.0, 0.09)))
        ring_verts = []
        for r_i in range(1, rings_n + 1):
            t = r_i / rings_n
            row = []
            for s_i in range(segs_n):
                ang = (s_i / segs_n) * math.tau
                # Jagged torn spider-web fingers instead of a smooth round blob!
                arm = (
                    0.58
                    + 0.42 * abs(math.sin(ang * 3.5 + 0.3))
                    + 0.26 * math.cos(ang * 7.0 - 0.9)
                    + 0.16 * math.sin(ang * 11.0 + 1.4)
                )
                rad = t * 3.45 * arm
                h = 0.002 if r_i == rings_n else max(0.005, (1.0 - t) * 0.085 + 0.022 * math.sin(rad * 4.5 + ang * 4.0) * (1.0 - t))
                row.append(bm.verts.new(Vector((math.cos(ang) * rad, math.sin(ang) * rad, h))))
            ring_verts.append(row)
        for s_i in range(segs_n):
            sn = (s_i + 1) % segs_n
            bm.faces.new((center_v, ring_verts[0][s_i], ring_verts[0][sn]))
        for r_i in range(len(ring_verts) - 1):
            for s_i in range(segs_n):
                sn = (s_i + 1) % segs_n
                bm.faces.new((ring_verts[r_i][s_i], ring_verts[r_i + 1][s_i], ring_verts[r_i + 1][sn], ring_verts[r_i][sn]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        mesh = bpy.data.meshes.new("ArterialGroundSheet")
        bm.to_mesh(mesh)
        bm.free()
        for poly in mesh.polygons:
            poly.use_smooth = True
        carpet = bpy.data.objects.new("ArterialGroundSheet", mesh)
        bpy.context.collection.objects.link(carpet)
        carpet.data.materials.append(web_mat)
        BpyEnv.box_uv(carpet, 0.42)

        parts = [carpet]
        # 12 primary branching arterial roots + 12 secondary forked capillary tendrils snaking flat along tarmac!
        for ti in range(12):
            ang = (ti / 12.0) * math.tau + rng.uniform(-0.16, 0.16)
            pts = []
            rads = []
            reach = rng.uniform(3.2, 4.4)
            for s in range(6):
                t = s / 5.0
                d = 0.20 + t * reach
                w = math.sin(t * 4.8 + ti) * 0.36 * t
                px = math.cos(ang) * d - math.sin(ang) * w
                py = math.sin(ang) * d + math.cos(ang) * w
                pz = max(0.015, (1.0 - t) * 0.11 + 0.018)
                pts.append(Vector((px, py, pz)))
                rads.append(0.115 * (1.0 - t * 0.84) + 0.012)
            v_obj = BpyEnv.add_tube_along_curve(f"GroundVein_{ti}", pts, rads, vein_mat, sides=5)
            for poly in v_obj.data.polygons:
                poly.use_smooth = True
            parts.append(v_obj)
            # Forked capillary offshoot
            mid_pt = pts[2]
            fang = ang + (0.55 if ti % 2 == 0 else -0.55)
            fpts = [
                mid_pt,
                mid_pt + Vector((math.cos(fang) * 0.85, math.sin(fang) * 0.85, -0.02)),
                mid_pt + Vector((math.cos(fang) * 1.75, math.sin(fang) * 1.75, -0.04)),
            ]
            fpts = [Vector((p.x, p.y, max(0.012, p.z))) for p in fpts]
            f_obj = BpyEnv.add_tube_along_curve(f"Capillary_{ti}", fpts, [0.06, 0.036, 0.012], vein_mat, sides=4)
            for poly in f_obj.data.polygons:
                poly.use_smooth = True
            parts.append(f_obj)

        # 4 upturned broken-asphalt fissure slabs around central eruption (~0.48m height so target_height=0.55 preserves 8m scale!)
        for ci in range(4):
            a = (ci / 4.0) * math.tau + 0.4
            parts.append(BpyEnv.add_box(
                f"BrokenAsphalt_{ci}",
                (0.75, 0.58, 0.14),
                (math.cos(a) * 0.72, math.sin(a) * 0.72, 0.22),
                asph_chunk_mat,
                rot_deg=(math.sin(a) * 32.0, -math.cos(a) * 32.0, math.degrees(a)),
                bevel=0.02,
            ))

        joined = BpyEnv.join_objects(parts, "BiomassGroundPatch")
        if BpyEnv.count_tris(joined) > 3600:
            BpyEnv.decimate_to(joined, 3400, weld_dist=0.002)
        BpyEnv.normalize_and_ground([joined], target_height=0.50, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "biomass_ground_patch.glb")
        print(f"  [PROP] biomass_ground_patch.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 15. checkpoint_barricade.glb (Decimated Poly Haven concrete_road_barrier + hazard stripe + barbed wire)
    # ------------------------------------------------------------------
    if want("checkpoint_barricade"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("concrete_road_barrier")
        objs = BpyEnv.import_clean_meshes(src)
        bar = BpyEnv.join_objects(objs, "JerseyBarrier")
        BpyEnv.decimate_to(bar, 1400)
        haz_mat = BpyEnv.make_pbr_mat("HazardConcrete", (0.55, 0.54, 0.52), 0.86, 0.02, p_haz_a, p_conc_n, p_conc_r, uv_scale=1.0)
        steel_mat = BpyEnv.make_pbr_mat("WireSteel", (0.24, 0.25, 0.26), 0.48, 0.78, p_rust_a, p_rust_n, p_rust_r, tint=(0.45, 0.45, 0.46))
        bar.data.materials.clear()
        bar.data.materials.append(haz_mat)
        BpyEnv.normalize_and_ground([bar], target_height=1.02, center_xy=True)
        mins, maxs = BpyEnv.world_bounds([bar])
        # Orient longer axis along X
        if (maxs.y - mins.y) > (maxs.x - mins.x):
            BpyEnv.normalize_and_ground([bar], target_height=1.02, center_xy=True, rot_z_deg=90.0)
            mins, maxs = BpyEnv.world_bounds([bar])
        # Map planar side UVs cleanly across the barrier height (0..1.02m -> V in 0..1) so hazard band wraps horizontally!
        bm_b = bmesh.new()
        bm_b.from_mesh(bar.data)
        uv_l = bm_b.loops.layers.uv.verify()
        for f in bm_b.faces:
            for loop in f.loops:
                co = loop.vert.co
                loop[uv_l].uv = (co.x * 0.55 + 0.5, co.z / 1.02)
        bm_b.to_mesh(bar.data)
        bm_b.free()

        span_x = maxs.x - mins.x
        parts = [bar]
        # Steel Y-posts + coiled concertina barbed wire along top
        for px in (-span_x * 0.40, 0.0, span_x * 0.40):
            parts.append(BpyEnv.add_box("WirePost", (0.055, 0.055, 0.58), (px, 0.0, 1.24), steel_mat))
            parts.append(BpyEnv.add_box("WireArmL", (0.04, 0.30, 0.04), (px, -0.10, 1.48), steel_mat, rot_deg=(35, 0, 0)))
            parts.append(BpyEnv.add_box("WireArmR", (0.04, 0.30, 0.04), (px, 0.10, 1.48), steel_mat, rot_deg=(-35, 0, 0)))
        # Concertina helical coil
        coil_pts = []
        coil_rads = []
        steps = 54
        for si in range(steps):
            t = si / (steps - 1)
            ang = t * math.tau * 7.5
            x = -span_x * 0.44 + t * (span_x * 0.88)
            y = math.cos(ang) * 0.20
            z = 1.36 + math.sin(ang) * 0.19
            coil_pts.append(Vector((x, y, z)))
            coil_rads.append(0.014)
        parts.append(BpyEnv.add_tube_along_curve("ConcertinaWire", coil_pts, coil_rads, steel_mat, sides=4))

        joined = BpyEnv.join_objects(parts, "CheckpointBarricade")
        BpyEnv.decimate_to(joined, 3100)
        BpyEnv.normalize_and_ground([joined], target_height=1.58, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "checkpoint_barricade.glb")
        print(f"  [PROP] checkpoint_barricade.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 16. checkpoint_sandbags.glb (Staggered bunker wall remodeled from Poly Haven cement_bag)
    # ------------------------------------------------------------------
    if want("checkpoint_sandbags"):
        BpyEnv.clear_scene()
        src = fetch_ph_model("cement_bag")
        objs = BpyEnv.import_clean_meshes(src)
        bag_proto = BpyEnv.join_objects(objs, "SandbagProto")
        BpyEnv.decimate_to(bag_proto, 145)
        burlap_mat = BpyEnv.make_pbr_mat("SandbagBurlap", (0.50, 0.47, 0.38), 0.90, 0.0, p_bur_a, p_bur_n, p_conc_r, uv_scale=1.4)
        bag_proto.data.materials.clear()
        bag_proto.data.materials.append(burlap_mat)
        BpyEnv.normalize_and_ground([bag_proto], target_height=0.26, center_xy=True)
        mins, maxs = BpyEnv.world_bounds([bag_proto])
        if (maxs.y - mins.y) > (maxs.x - mins.x):
            BpyEnv.normalize_and_ground([bag_proto], target_height=0.26, center_xy=True, rot_z_deg=90.0)
            mins, maxs = BpyEnv.world_bounds([bag_proto])
        bag_len = max(maxs.x - mins.x, 0.55)
        bag_h = max(maxs.z - mins.z, 0.24)
        BpyEnv.box_uv(bag_proto, 1.5)

        rng = random.Random(1616)
        bags = []
        # 4 staggered courses in gentle protective arc (6 bags wide x 4 courses = 22 bags)
        for row in range(4):
            n_bags = 6 if row % 2 == 0 else 5
            for bi in range(n_bags):
                u = (bi - (n_bags - 1) * 0.5)
                arc_ang = u * 0.16
                x = math.sin(arc_ang) * 3.8 + rng.uniform(-0.02, 0.02)
                y = (1.0 - math.cos(arc_ang)) * 2.2 + rng.uniform(-0.02, 0.02)
                z = row * (bag_h * 0.84)
                dup = bag_proto.copy()
                dup.data = bag_proto.data.copy()
                bpy.context.collection.objects.link(dup)
                dup.location = Vector((x, y, z))
                dup.rotation_euler = Euler((rng.uniform(-0.04, 0.04), rng.uniform(-0.04, 0.04), -arc_ang + rng.uniform(-0.06, 0.06)), "XYZ")
                dup.scale = Vector((rng.uniform(0.95, 1.06), rng.uniform(0.94, 1.08), rng.uniform(0.94, 1.04)))
                bags.append(dup)
        bpy.data.objects.remove(bag_proto, do_unlink=True)
        joined = BpyEnv.join_objects(bags, "CheckpointSandbags")
        BpyEnv.decimate_to(joined, 3200)
        BpyEnv.normalize_and_ground([joined], target_height=1.08, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "checkpoint_sandbags.glb")
        print(f"  [PROP] checkpoint_sandbags.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 17. checkpoint_watchtower.glb (Blackwatch truss guard tower + sandbag parapet + roof)
    # ------------------------------------------------------------------
    if want("checkpoint_watchtower"):
        BpyEnv.clear_scene()
        steel_mat = BpyEnv.make_pbr_mat("TowerSteel", (0.18, 0.20, 0.18), 0.56, 0.68, p_rust_a, p_rust_n, p_rust_r, tint=(0.36, 0.40, 0.35))
        corr_mat = BpyEnv.make_pbr_mat("ArmorCorrugated", (0.24, 0.26, 0.24), 0.60, 0.58, p_corr_a, p_corr_n, p_corr_r, tint=(0.45, 0.48, 0.44))
        burlap_mat = BpyEnv.make_pbr_mat("TowerSandbag", (0.48, 0.45, 0.36), 0.90, 0.0, p_bur_a, p_bur_n, p_conc_r)
        deck_mat = BpyEnv.make_pbr_mat("TowerDeck", (0.30, 0.25, 0.20), 0.86, 0.08, p_wood_a, p_wood_n, p_wood_r)

        parts = []
        deck_z = 3.85
        roof_z = 6.35
        half_w = 1.28
        # 4 steel main legs + X-bracing bays
        for sx in (-1, 1):
            for sy in (-1, 1):
                parts.append(BpyEnv.add_box("Post", (0.13, 0.13, roof_z), (sx * half_w, sy * half_w, roof_z * 0.5), steel_mat))
                parts.append(BpyEnv.add_box("Foot", (0.34, 0.34, 0.08), (sx * half_w, sy * half_w, 0.04), steel_mat))
        for z_b in (1.90, deck_z):
            for s in (-1, 1):
                parts.append(BpyEnv.add_box("BeamX", (half_w * 2.0, 0.10, 0.12), (0.0, s * half_w, z_b), steel_mat))
                parts.append(BpyEnv.add_box("BeamY", (0.10, half_w * 2.0, 0.12), (s * half_w, 0.0, z_b), steel_mat))
        for z0, z1 in ((0.08, 1.90), (1.90, deck_z)):
            for s in (-1, 1):
                parts.append(BpyEnv.add_tube_along_curve("Br", [Vector((-half_w, s * half_w, z0)), Vector((half_w, s * half_w, z1))], [0.032, 0.032], steel_mat, sides=4))
                parts.append(BpyEnv.add_tube_along_curve("Br", [Vector((half_w, s * half_w, z0)), Vector((-half_w, s * half_w, z1))], [0.032, 0.032], steel_mat, sides=4))
                parts.append(BpyEnv.add_tube_along_curve("Br", [Vector((s * half_w, -half_w, z0)), Vector((s * half_w, half_w, z1))], [0.032, 0.032], steel_mat, sides=4))
                parts.append(BpyEnv.add_tube_along_curve("Br", [Vector((s * half_w, half_w, z0)), Vector((s * half_w, -half_w, z1))], [0.032, 0.032], steel_mat, sides=4))
        # Guard deck + ballistic corrugated waist walls + sandbag collar
        parts.append(BpyEnv.add_box("Deck", (2.92, 2.92, 0.16), (0.0, 0.0, deck_z + 0.08), deck_mat))
        wall_z = deck_z + 0.68
        for s in (-1, 1):
            parts.append(BpyEnv.add_box("ArmorX", (2.76, 0.08, 1.05), (0.0, s * 1.32, wall_z), corr_mat))
            parts.append(BpyEnv.add_box("ArmorY", (0.08, 2.76, 1.05), (s * 1.32, 0.0, wall_z), corr_mat))
            # Sandbag ballistic lip along outer parapet
            parts.append(BpyEnv.add_box("SandLipX", (2.96, 0.24, 0.34), (0.0, s * 1.44, deck_z + 1.06), burlap_mat, bevel=0.06))
            parts.append(BpyEnv.add_box("SandLipY", (0.24, 2.96, 0.34), (s * 1.44, 0.0, deck_z + 1.06), burlap_mat, bevel=0.06))
        # Sloped corrugated canopy roof
        parts.append(BpyEnv.add_box("RoofCanopy", (3.25, 3.25, 0.12), (0.0, 0.0, roof_z + 0.12), corr_mat, rot_deg=(6.0, 0.0, 0.0)))
        # Access ladder on +Y back side
        for lx in (-0.22, 0.22):
            parts.append(BpyEnv.add_box("LadRail", (0.05, 0.05, deck_z + 0.6), (lx, 1.42, (deck_z + 0.6) * 0.5), steel_mat))
        for rz in np.linspace(0.32, deck_z + 0.25, 13):
            parts.append(BpyEnv.add_box("LadRung", (0.44, 0.03, 0.03), (0.0, 1.42, float(rz)), steel_mat))
        # Mounted decimated unlit floodlight housing from Poly Haven flood_lights
        fl_src = fetch_ph_model("flood_lights")
        fl_objs = BpyEnv.import_clean_meshes(fl_src)
        fl = BpyEnv.join_objects(fl_objs, "WatchtowerLamp")
        BpyEnv.decimate_to(fl, 480)
        fl.data.materials.clear()
        fl.data.materials.append(steel_mat)
        BpyEnv.normalize_and_ground([fl], target_height=0.85, center_xy=True)
        fl.location = Vector((1.12, -1.24, deck_z + 1.22))
        parts.append(fl)

        joined = BpyEnv.join_objects(parts, "CheckpointWatchtower")
        BpyEnv.decimate_to(joined, 3750)
        BpyEnv.normalize_and_ground([joined], target_height=6.65, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "checkpoint_watchtower.glb")
        print(f"  [PROP] checkpoint_watchtower.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 18. viral_detector_arch.glb (Blackwatch military bio-scanner gantry, subtle amber LED)
    # ------------------------------------------------------------------
    if want("viral_detector_arch"):
        BpyEnv.clear_scene()
        olive_mat = BpyEnv.make_pbr_mat("BlackwatchOlive", (0.19, 0.22, 0.18), 0.58, 0.56, p_met_a, p_met_n, p_met_r, tint=(0.38, 0.42, 0.35))
        dark_mat = BpyEnv.make_pbr_mat("ScannerGunmetal", (0.11, 0.12, 0.13), 0.48, 0.72, p_rust_a, p_rust_n, p_rust_r, tint=(0.24, 0.25, 0.27))
        haz_mat = BpyEnv.make_pbr_mat("ArchBallast", (0.48, 0.47, 0.44), 0.86, 0.02, p_haz_a, p_conc_n, p_conc_r)
        # Subtle non-neon tactical amber status lens (tiny, muted)
        amber_led = BpyEnv.make_pbr_mat("TacticalAmberLED", (0.72, 0.44, 0.08), 0.25, 0.10, emission_color=(0.75, 0.42, 0.06), emission_strength=0.18)

        parts = []
        arch_w = 4.20
        arch_h = 3.85
        # Concrete ballast footing blocks on left & right
        for sx in (-1, 1):
            px = sx * (arch_w * 0.5)
            parts.append(BpyEnv.add_box("BallastBase", (0.78, 1.35, 0.48), (px, 0.0, 0.24), haz_mat, bevel=0.03))
            # Dual truss vertical columns
            for dy in (-0.34, 0.34):
                parts.append(BpyEnv.add_box("Col", (0.14, 0.14, arch_h - 0.45), (px, dy, 0.45 + (arch_h - 0.45) * 0.5), olive_mat))
            # Column horizontal ties & diagonals
            for zb in (1.2, 2.1, 3.0):
                parts.append(BpyEnv.add_box("ColTie", (0.16, 0.72, 0.09), (px, 0.0, zb), dark_mat))
            # Side vertical bio-scanner sensor bars facing inward
            parts.append(BpyEnv.add_box("SideScanner", (0.18, 0.46, 2.30), (px - sx * 0.16, 0.0, 1.75), dark_mat, bevel=0.02))
            parts.append(BpyEnv.add_box("SideEmitterPlate", (0.05, 0.32, 2.05), (px - sx * 0.25, 0.0, 1.75), olive_mat))
            # Armored power/relay box on outer side
            parts.append(BpyEnv.add_box("RelayBox", (0.28, 0.52, 0.76), (px + sx * 0.22, 0.0, 1.35), olive_mat, bevel=0.02))

        # Overhead horizontal steel gantry truss + sensor pods
        parts.append(BpyEnv.add_box("TopBeamF", (arch_w + 0.56, 0.16, 0.36), (0.0, -0.34, arch_h - 0.18), olive_mat, bevel=0.02))
        parts.append(BpyEnv.add_box("TopBeamB", (arch_w + 0.56, 0.16, 0.36), (0.0, 0.34, arch_h - 0.18), olive_mat, bevel=0.02))
        parts.append(BpyEnv.add_box("TopDeck", (arch_w + 0.42, 0.88, 0.14), (0.0, 0.0, arch_h + 0.04), dark_mat))
        # Central downward-pointing Viral Detector array + radar dish + caution placard
        parts.append(BpyEnv.add_box("SensorArray", (1.65, 0.62, 0.32), (0.0, 0.0, arch_h - 0.42), dark_mat, bevel=0.025))
        for dx in (-0.52, 0.0, 0.52):
            parts.append(BpyEnv.add_cyl("BioLens", 0.14, 0.10, 0.16, 12, (dx, 0.0, arch_h - 0.62), dark_mat))
        # Roof comm dish & antenna whip
        parts.append(BpyEnv.add_cyl("DishMast", 0.06, 0.05, 0.55, 8, (1.15, 0.0, arch_h + 0.36), dark_mat))
        parts.append(BpyEnv.add_cyl("Dish", 0.34, 0.08, 0.16, 14, (1.15, -0.14, arch_h + 0.58), olive_mat, rot_deg=(72, 0, 0)))
        parts.append(BpyEnv.add_cyl("WhipAnt", 0.02, 0.01, 0.95, 6, (-1.25, 0.18, arch_h + 0.56), dark_mat))
        # Tiny muted amber status indicator beacon on gantry front
        parts.append(BpyEnv.add_box("BeaconHousing", (0.18, 0.14, 0.14), (0.0, -0.44, arch_h - 0.18), dark_mat))
        parts.append(BpyEnv.add_cyl("StatusAmberLED", 0.045, 0.045, 0.06, 10, (0.0, -0.50, arch_h - 0.18), amber_led, rot_deg=(90, 0, 0)))

        joined = BpyEnv.join_objects(parts, "ViralDetectorArch")
        BpyEnv.decimate_to(joined, 3200)
        BpyEnv.normalize_and_ground([joined], target_height=4.75, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "viral_detector_arch.glb")
        print(f"  [PROP] viral_detector_arch.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 19. wrecked_car.glb (NEW AAA: Smashed, scorched NYC burnt-out sedan hulk for street battle dressing!)
    # Matches docs/references/street_wallrun.jpg wrecked car silhouette — zero shiny plastic!
    # ------------------------------------------------------------------
    if want("wrecked_car"):
        BpyEnv.clear_scene()
        p_wc_a = TEX_CACHE_DIR / "wrecked_car_albedo.png"
        p_wc_n = TEX_CACHE_DIR / "wrecked_car_normal.png"
        p_wc_r = TEX_CACHE_DIR / "wrecked_car_roughness.png"
        wreck_mat = BpyEnv.make_pbr_mat("ScorchedCarBody", (0.16, 0.06, 0.055), 0.86, 0.18, p_wc_a, p_wc_n, p_wc_r, uv_scale=0.68, normal_strength=1.40, tint=(0.68, 0.56, 0.52))
        char_mat = BpyEnv.make_pbr_mat("CharredEngineMetal", (0.04, 0.038, 0.038), 0.90, 0.42, p_rust_a, p_rust_n, p_rust_r, tint=(0.14, 0.13, 0.12))
        tire_mat = BpyEnv.make_pbr_mat("BurntTireRubber", (0.045, 0.045, 0.048), 0.94, 0.02)
        rim_mat = BpyEnv.make_pbr_mat("ScorchedRim", (0.20, 0.17, 0.15), 0.68, 0.62, p_rust_a, p_rust_n, p_rust_r, tint=(0.44, 0.36, 0.32))

        rng = random.Random(1919)
        parts = []

        # Sculpted crumpled lower sedan body tub with buckled nose & wheel arch cutouts
        bm = bmesh.new()
        hl, hw = 2.25, 0.90
        stations = [
            (-hl,        0.34, 0.78, 0.82),
            (-hl + 0.18, 0.24, 0.84, 0.94),
            (-1.25,      0.22, 0.86, 0.99),
            (-0.75,      0.22, 0.88, 1.00),
            ( 0.78,      0.22, 0.86, 1.00),
            ( 1.35,      0.23, 0.82, 0.97),
            ( hl - 0.16, 0.26, 0.72, 0.90),
            ( hl,        0.36, 0.62, 0.78),
        ]
        rings = []
        for y, zb, zt, wf in stations:
            w = hw * wf
            # Dent front right & right fender slightly for brutal crash realism
            dent_r = -0.14 if y > 1.1 else (-0.06 if y > 0.2 else 0.0)
            drop_r = -0.07 if y > 1.2 else 0.0
            rings.append([
                (0.0, y, zb),
                (w * 0.94 + dent_r, y, zb + 0.05 + drop_r),
                (w + dent_r, y, (zb + zt) * 0.55 + drop_r),
                (w * 0.92 + dent_r, y, zt + drop_r),
                (-w * 0.92, y, zt),
                (-w, y, (zb + zt) * 0.55),
                (-w * 0.94, y, zb + 0.05),
            ])
        v_rings = [[bm.verts.new(Vector(p)) for p in r] for r in rings]
        np_r = len(v_rings[0])
        for i in range(len(v_rings) - 1):
            for j in range(np_r):
                jn = (j + 1) % np_r
                bm.faces.new((v_rings[i][j], v_rings[i][jn], v_rings[i + 1][jn], v_rings[i + 1][j]))
        bm.faces.new(list(reversed(v_rings[0])))
        bm.faces.new(v_rings[-1])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        m_body = bpy.data.meshes.new("WreckLowerBody")
        bm.to_mesh(m_body)
        bm.free()
        for poly in m_body.polygons:
            poly.use_smooth = True
        o_body = bpy.data.objects.new("WreckLowerBody", m_body)
        bpy.context.collection.objects.link(o_body)
        o_body.data.materials.append(wreck_mat)
        BpyEnv.box_uv(o_body, 0.42)
        parts.append(o_body)

        # Open charred greenhouse pillars + caved-in dented roof (SHATTERED missing windows -> realistic hollowed interior!)
        # 6 bent roof pillars (A, B, C left & right)
        pillar_pairs = [
            ((-0.78, 0.74, 0.84), (-0.64, 0.36, 1.38)),
            (( 0.74, 0.72, 0.80), ( 0.60, 0.32, 1.30)),  # right A-pillar slightly crushed down
            ((-0.78, -0.05, 0.86), (-0.66, -0.08, 1.40)),
            (( 0.76, -0.05, 0.84), ( 0.62, -0.08, 1.32)),
            ((-0.78, -0.95, 0.86), (-0.65, -0.68, 1.38)),
            (( 0.76, -0.95, 0.84), ( 0.62, -0.68, 1.34)),
        ]
        for pi, (p0, p1) in enumerate(pillar_pairs):
            parts.append(BpyEnv.add_tube_along_curve(f"Pillar_{pi}", [Vector(p0), Vector(p1)], [0.055, 0.048], wreck_mat, sides=4))

        # Caved-in dented roof panel
        bm_rf = bmesh.new()
        bmesh.ops.create_grid(bm_rf, x_segments=5, y_segments=5, size=1.0)
        for v in bm_rf.verts:
            vx = v.co.x * 0.66
            vy = v.co.y * 0.56 - 0.16
            # Heavy roof crush dent on front-right passenger quadrant
            dent = -0.14 * math.exp(-((vx - 0.28) ** 2 + (vy - 0.18) ** 2) * 5.0)
            crown = 0.04 * (1.0 - v.co.x * v.co.x)
            v.co = Vector((vx, vy, 1.36 + crown + dent))
        bmesh.ops.solidify(bm_rf, geom=list(bm_rf.faces), thickness=0.045)
        bmesh.ops.recalc_face_normals(bm_rf, faces=bm_rf.faces)
        m_rf = bpy.data.meshes.new("CavedRoof")
        bm_rf.to_mesh(m_rf)
        bm_rf.free()
        o_rf = bpy.data.objects.new("CavedRoof", m_rf)
        bpy.context.collection.objects.link(o_rf)
        o_rf.data.materials.append(wreck_mat)
        BpyEnv.box_uv(o_rf, 0.5)
        parts.append(o_rf)

        # Buckled front hood popped open at 15 degrees + charred engine block underneath!
        parts.append(BpyEnv.add_box("BuckledHood", (1.58, 1.30, 0.065), (0.0, 1.48, 0.94), wreck_mat, rot_deg=(15.0, -4.0, 2.0), bevel=0.02))
        parts.append(BpyEnv.add_box("EngineBlock", (0.78, 0.72, 0.42), (0.0, 1.44, 0.62), char_mat, bevel=0.03))
        parts.append(BpyEnv.add_box("RadiatorCore", (1.15, 0.10, 0.34), (0.0, 2.06, 0.56), char_mat, rot_deg=(8.0, 0.0, -6.0)))
        # Mangled dangling front & rear bumpers
        parts.append(BpyEnv.add_box("MangledFrontBumper", (1.74, 0.20, 0.22), (0.06, 2.26, 0.34), char_mat, rot_deg=(6.0, -7.0, -9.0), bevel=0.03))
        parts.append(BpyEnv.add_box("RearBumper", (1.76, 0.22, 0.24), (0.0, -2.26, 0.38), char_mat, rot_deg=(0.0, 3.0, 2.0), bevel=0.03))

        # Flung-open bent driver door (left side, swung 36 deg outward!)
        parts.append(BpyEnv.add_box("OpenDriverDoor", (0.09, 1.02, 0.62), (-1.18, 0.34, 0.56), wreck_mat, rot_deg=(4.0, -5.0, -36.0), bevel=0.02))
        # Hollow charred interior seats + dashboard + steering wheel
        for sx in (-0.36, 0.36):
            parts.append(BpyEnv.add_box("CharredSeatBase", (0.48, 0.48, 0.18), (sx, 0.10, 0.46), char_mat, bevel=0.03))
            parts.append(BpyEnv.add_box("CharredSeatBack", (0.46, 0.14, 0.56), (sx, -0.10, 0.78), char_mat, rot_deg=(-16.0, 0.0, 0.0), bevel=0.03))
        parts.append(BpyEnv.add_box("CharredDash", (1.42, 0.36, 0.26), (0.0, 0.66, 0.74), char_mat, bevel=0.02))
        parts.append(BpyEnv.add_cyl("SteeringWheel", 0.18, 0.18, 0.04, 12, (-0.36, 0.46, 0.80), char_mat, rot_deg=(68.0, 0.0, 0.0)))

        # 3 remaining charred deflated wheels + 1 MISSING front-right wheel (bare brake rotor!)
        for wname, (wx, wy, wz), intact in (
            ("WreckWheel_FL", (-0.84,  1.32, 0.30), True),
            ("WreckWheel_FR", ( 0.80,  1.32, 0.22), False),  # missing tire -> nose tilts!
            ("WreckWheel_RL", (-0.84, -1.32, 0.31), True),
            ("WreckWheel_RR", ( 0.84, -1.32, 0.31), True),
        ):
            if intact:
                parts.append(BpyEnv.add_cyl(wname, 0.31, 0.31, 0.22, 16, (wx, wy, wz), tire_mat, rot_deg=(0.0, 90.0, 0.0)))
                parts.append(BpyEnv.add_cyl(wname + "_Rim", 0.19, 0.19, 0.235, 12, (wx, wy, wz), rim_mat, rot_deg=(0.0, 90.0, 0.0)))
            else:
                # Bare scorched brake hub resting low
                parts.append(BpyEnv.add_cyl("BareHubFR", 0.16, 0.16, 0.14, 12, (wx, wy, wz), rim_mat, rot_deg=(0.0, 90.0, 0.0)))

        joined = BpyEnv.join_objects(parts, "WreckedNYCCar")
        # Slight dramatic crash tilt down toward missing front-right tire!
        joined.rotation_euler = Euler((math.radians(-3.2), math.radians(4.8), 0.0), "XYZ")
        bpy.ops.object.select_all(action="DESELECT")
        joined.select_set(True)
        bpy.context.view_layer.objects.active = joined
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
        BpyEnv.normalize_and_ground([joined], target_height=1.42, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "wrecked_car.glb")
        print(f"  [PROP] wrecked_car.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 20. manhattan_bridge_silhouette.glb (NEW AAA: Iconic Gothic-Arched NYC Suspension Bridge!)
    # Matches docs/references/rooftop_skyline.jpg distant smog suspension bridge landmark!
    # ------------------------------------------------------------------
    if want("manhattan_bridge_silhouette"):
        BpyEnv.clear_scene()
        stone_mat = BpyEnv.make_pbr_mat(
            "BridgeGothicStone", (0.34, 0.37, 0.41), 0.84, 0.04,
            p_conc_a, p_conc_n, p_conc_r, uv_scale=0.12, tint=(0.56, 0.60, 0.66),
        )
        steel_mat = BpyEnv.make_pbr_mat(
            "BridgeSteelTruss", (0.24, 0.27, 0.31), 0.64, 0.42,
            p_met_a, p_met_n, p_met_r, uv_scale=0.25, tint=(0.44, 0.48, 0.54),
        )
        cable_mat = BpyEnv.make_pbr_mat("SuspensionCable", (0.32, 0.35, 0.39), 0.56, 0.50)

        parts = []
        span_half = 148.0   # 296m full monumental bridge silhouette!
        tower_x = 68.0
        deck_z = 26.0
        tower_h = 88.0

        # 1. Monumental Twin Gothic Double-Arch Stone/Steel Towers at x = +/-68m
        for sx in (-1.0, 1.0):
            tx = sx * tower_x
            # Heavy river foundation caisson + pier base below deck
            parts.append(BpyEnv.add_box("Caisson", (14.0, 32.0, 12.0), (tx, 0.0, 6.0), stone_mat))
            parts.append(BpyEnv.add_box("LowerPier", (11.0, 28.0, deck_z - 10.0), (tx, 0.0, 12.0 + (deck_z - 10.0) * 0.5), stone_mat))
            # 3 towering masonry buttress legs framing 2 iconic Gothic pointed-arch portals
            for ly in (-11.2, 0.0, 11.2):
                leg_w = 5.4 if ly == 0.0 else 6.0
                parts.append(BpyEnv.add_box("TowerLeg", (8.2, leg_w, tower_h - deck_z), (tx, ly, deck_z + (tower_h - deck_z) * 0.5), stone_mat))
                # Buttress step-backs
                parts.append(BpyEnv.add_box("ButtressStep", (10.2, leg_w + 0.8, 22.0), (tx, ly, deck_z + 11.0), stone_mat))
            # Gothic pointed-arch lintel spandrels + grand classical cornice entablature at top
            parts.append(BpyEnv.add_box("UpperSpandrel", (8.4, 28.6, 12.0), (tx, 0.0, tower_h - 8.0), stone_mat))
            parts.append(BpyEnv.add_box("TowerCornice", (10.4, 31.0, 3.6), (tx, 0.0, tower_h - 1.2), stone_mat))
            parts.append(BpyEnv.add_box("TowerCrown", (7.6, 27.0, 3.2), (tx, 0.0, tower_h + 2.0), stone_mat))
            # Angled Gothic arch haunches inside each of the 2 tall portals
            for py in (-5.6, 5.6):
                parts.append(BpyEnv.add_box("ArchL", (7.6, 4.2, 7.5), (tx, py - 2.0, tower_h - 18.0), stone_mat, rot_deg=(28.0, 0.0, 0.0)))
                parts.append(BpyEnv.add_box("ArchR", (7.6, 4.2, 7.5), (tx, py + 2.0, tower_h - 18.0), stone_mat, rot_deg=(-28.0, 0.0, 0.0)))
                # Mid-portal cross-truss
                parts.append(BpyEnv.add_box("PortalTie", (5.0, 8.0, 2.2), (tx, py, deck_z + 24.0), steel_mat))
            # Cable saddle caps + subtle mast finials
            for ly in (-11.2, 0.0, 11.2):
                parts.append(BpyEnv.add_cyl("TowerFinial", 0.35, 0.12, 8.5, 6, (tx, ly, tower_h + 7.2), steel_mat))

        # 2. Continuous Double-Deck Steel Roadway & Truss Girder Spanning 296m
        parts.append(BpyEnv.add_box("RoadDeckMain", (span_half * 2.0, 22.0, 2.4), (0.0, 0.0, deck_z), steel_mat))
        parts.append(BpyEnv.add_box("LowerTrussChord", (span_half * 2.0, 20.5, 1.4), (0.0, 0.0, deck_z - 4.2), steel_mat))
        for sy in (-10.2, 10.2):
            parts.append(BpyEnv.add_box("UpperTrussRail", (span_half * 2.0, 0.9, 1.2), (0.0, sy, deck_z + 2.6), steel_mat))
        # Structural vertical & diagonal truss struts along deck
        for tx_s in np.linspace(-span_half + 6.0, span_half - 6.0, 32):
            for sy in (-10.0, 10.0):
                parts.append(BpyEnv.add_box("TrussPost", (0.75, 0.75, 6.8), (float(tx_s), sy, deck_z - 0.8), steel_mat))

        # 3. 4 Sweeping Parabolic Main Suspension Cables + Crisp Vertical Suspender Cables!
        def _cable_z(x: float) -> float:
            ax = abs(x)
            if ax <= tower_x:
                u = ax / tower_x
                return (deck_z + 8.5) + (tower_h - deck_z - 8.0) * (u * u)
            u = (ax - tower_x) / max(span_half - tower_x, 1.0)
            return tower_h - (tower_h - deck_z + 4.0) * (u ** 1.45)

        cable_ys = (-11.0, -3.8, 3.8, 11.0)
        xs_curve = np.linspace(-span_half, span_half, 37)
        for cy in cable_ys:
            c_pts = [Vector((float(x), cy, _cable_z(float(x)))) for x in xs_curve]
            c_rads = [0.68] * len(c_pts)
            parts.append(BpyEnv.add_tube_along_curve("MainCable", c_pts, c_rads, cable_mat, sides=6))

        # Vertical suspender cables every 9.5m on outer cable planes
        for sx_v in np.linspace(-span_half + 12.0, span_half - 12.0, 28):
            if abs(abs(float(sx_v)) - tower_x) < 6.5:
                continue
            cz_top = _cable_z(float(sx_v))
            susp_h = max(cz_top - deck_z, 1.5)
            for cy in (-11.0, 11.0):
                parts.append(BpyEnv.add_box("Suspender", (0.28, 0.28, susp_h), (float(sx_v), cy, deck_z + susp_h * 0.5), cable_mat))

        # Approach anchor piers at both ends
        for sx in (-1.0, 1.0):
            parts.append(BpyEnv.add_box("Anchorage", (18.0, 28.0, deck_z + 6.0), (sx * (span_half - 6.0), 0.0, (deck_z + 6.0) * 0.5), stone_mat))

        joined = BpyEnv.join_objects(parts, "ManhattanBridgeSilhouette")
        BpyEnv.normalize_and_ground([joined], target_height=96.0, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "manhattan_bridge_silhouette.glb")
        print(f"  [PROP] manhattan_bridge_silhouette.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 21. nyc_street_debris.glb (NEW AAA: Jagged fractured concrete rubble, rebar, overturned trash can & gritty barricade!)
    # ------------------------------------------------------------------
    if want("nyc_street_debris"):
        BpyEnv.clear_scene()
        conc_mat = BpyEnv.make_pbr_mat("DebrisConcrete", (0.22, 0.215, 0.205), 0.92, 0.02, p_conc_a, p_conc_n, p_conc_r, uv_scale=0.85, normal_strength=1.25, tint=(0.40, 0.39, 0.37))
        rust_mat = BpyEnv.make_pbr_mat("DebrisMetal", (0.14, 0.10, 0.085), 0.70, 0.64, p_rust_a, p_rust_n, p_rust_r, tint=(0.34, 0.24, 0.20))
        trash_mat = BpyEnv.make_pbr_mat("TrashCanSteel", (0.12, 0.15, 0.13), 0.64, 0.56, p_met_a, p_met_n, p_met_r, tint=(0.24, 0.29, 0.25))
        haz_mat = BpyEnv.make_pbr_mat("ShatteredBarrier", (0.36, 0.34, 0.32), 0.88, 0.02, p_haz_a, p_conc_n, p_conc_r, uv_scale=0.7, tint=(0.76, 0.74, 0.70))
        bag_mat = BpyEnv.make_pbr_mat("SootTrashBag", (0.045, 0.048, 0.052), 0.52, 0.04)

        rng = random.Random(2121)
        parts = []
        # 12 irregular jagged fractured concrete rubble boulders (displaced icospheres — NOT clean cubes!)
        for ci in range(12):
            bm_r = bmesh.new()
            bmesh.ops.create_icosphere(bm_r, subdivisions=2, radius=1.0)
            sx = rng.uniform(0.24, 0.62)
            sy = rng.uniform(0.20, 0.52)
            sz = rng.uniform(0.14, 0.34)
            for v in bm_r.verts:
                chip = 0.72 + 0.42 * abs(math.sin(v.co.x * 4.3 + ci) * math.cos(v.co.y * 5.1 - ci))
                v.co.x *= sx * chip
                v.co.y *= sy * chip
                v.co.z *= sz * chip
            bmesh.ops.recalc_face_normals(bm_r, faces=bm_r.faces)
            mr = bpy.data.meshes.new(f"RubbleRock_{ci}")
            bm_r.to_mesh(mr)
            bm_r.free()
            orock = bpy.data.objects.new(f"RubbleRock_{ci}", mr)
            bpy.context.collection.objects.link(orock)
            orock.location = Vector((rng.uniform(-1.25, 1.25), rng.uniform(-0.85, 0.85), rng.uniform(0.10, 0.26)))
            orock.rotation_euler = Euler((rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5), rng.uniform(0, 6.28)), "XYZ")
            orock.data.materials.append(haz_mat if ci == 0 else conc_mat)
            BpyEnv.box_uv(orock, 0.9)
            parts.append(orock)

        # Protruding twisted rusty rebar rods + broken street-sign pole
        for ri in range(5):
            parts.append(BpyEnv.add_cyl(
                f"Rebar_{ri}", 0.015, 0.015, rng.uniform(0.75, 1.45), 6,
                (rng.uniform(-0.7, 0.7), rng.uniform(-0.4, 0.4), 0.32),
                rust_mat,
                rot_deg=(rng.uniform(45, 85), rng.uniform(-35, 35), rng.uniform(0, 180)),
            ))
        # Overturned dented NYC metal trash can + spilled black trash bags + scattered debris slat
        parts.append(BpyEnv.add_cyl("TrashCan", 0.25, 0.29, 0.78, 14, (-0.92, 0.38, 0.26), trash_mat, rot_deg=(82.0, 14.0, 38.0)))
        parts.append(BpyEnv.add_cyl("TrashBagA", 0.22, 0.14, 0.34, 10, (-0.54, 0.56, 0.16), bag_mat, rot_deg=(12.0, -8.0, 15.0)))
        parts.append(BpyEnv.add_cyl("TrashBagB", 0.19, 0.11, 0.28, 10, (-0.30, 0.44, 0.14), bag_mat, rot_deg=(-8.0, 14.0, 42.0)))
        parts.append(BpyEnv.add_cyl("FallenPole", 0.032, 0.032, 2.25, 8, (0.35, -0.22, 0.20), rust_mat, rot_deg=(78.0, -8.0, -24.0)))
        parts.append(BpyEnv.add_box("BrokenBoard", (1.05, 0.24, 0.05), (0.65, 0.42, 0.12), rust_mat, rot_deg=(10.0, -14.0, 28.0)))

        joined = BpyEnv.join_objects(parts, "NYCStreetDebris")
        BpyEnv.normalize_and_ground([joined], target_height=0.88, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_street_debris.glb")
        print(f"  [PROP] nyc_street_debris.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 22. nyc_elevated_viaduct.glb (NEW P0 AAA: Riveted NYC Elevated Steel-Truss Highway/Rail Viaduct!)
    # Replaces plain BoxMesh overpass with authentic weathered steel I-beams, Warren truss bracing, concrete piers & lamps!
    # ------------------------------------------------------------------
    if want("nyc_elevated_viaduct"):
        BpyEnv.clear_scene()
        steel_mat = BpyEnv.make_pbr_mat(
            "ViaductRivetedSteel", (0.16, 0.18, 0.20), 0.64, 0.68,
            p_rust_a, p_rust_n, p_rust_r, uv_scale=0.22, tint=(0.34, 0.36, 0.39),
        )
        girder_dark = BpyEnv.make_pbr_mat(
            "ViaductDarkIron", (0.11, 0.125, 0.14), 0.58, 0.74,
            p_met_a, p_met_n, p_met_r, uv_scale=0.35, tint=(0.24, 0.26, 0.28),
        )
        pier_conc = BpyEnv.make_pbr_mat(
            "ViaductWeatheredConcrete", (0.34, 0.34, 0.33), 0.90, 0.02,
            p_conc_a, p_conc_n, p_conc_r, uv_scale=0.18, tint=(0.56, 0.55, 0.53),
        )
        deck_asph = BpyEnv.make_pbr_mat(
            "ViaductRoadAsphalt", (0.16, 0.165, 0.172), 0.86, 0.02,
            PBR_OUT_DIR / "asphalt_nyc_albedo.png",
            PBR_OUT_DIR / "asphalt_nyc_normal.png",
            PBR_OUT_DIR / "asphalt_nyc_roughness.png",
            uv_scale=0.14, tint=(0.76, 0.77, 0.80),
        )

        parts = []
        span_w = 136.0
        deck_y_w = 14.0
        deck_z = 12.4

        # 1. Dark Weathered Asphalt Roadway Deck + Riveted Plate-Girder Side Flanges & Stiffener Ribs
        parts.append(BpyEnv.add_box("RoadDeckSlab", (span_w, deck_y_w - 1.2, 0.85), (0.0, 0.0, deck_z + 0.55), deck_asph))
        for sy in (-1.0, 1.0):
            gy = sy * (deck_y_w * 0.5)
            # Upper & lower I-beam steel chords + web girder
            parts.append(BpyEnv.add_box("GirderWeb", (span_w, 0.36, 2.55), (0.0, gy, deck_z), steel_mat))
            parts.append(BpyEnv.add_box("TopFlange", (span_w, 0.85, 0.26), (0.0, gy, deck_z + 1.32), girder_dark))
            parts.append(BpyEnv.add_box("BotFlange", (span_w, 0.85, 0.26), (0.0, gy, deck_z - 1.32), girder_dark))
            # Concrete crash parapet + steel tube safety rail along deck top
            parts.append(BpyEnv.add_box("DeckParapet", (span_w, 0.45, 0.95), (0.0, sy * (deck_y_w * 0.5 - 0.55), deck_z + 1.68), pier_conc))
            parts.append(BpyEnv.add_box("GuardRail", (span_w, 0.14, 0.14), (0.0, sy * (deck_y_w * 0.5 - 0.55), deck_z + 2.48), girder_dark))
            parts.append(BpyEnv.add_box("GuardRailMid", (span_w, 0.10, 0.10), (0.0, sy * (deck_y_w * 0.5 - 0.55), deck_z + 2.22), girder_dark))

            # Vertical girder stiffener ribs + Warren diagonal steel truss cross-bracing along full 136m span!
            bay_xs = np.linspace(-span_w * 0.48, span_w * 0.48, 25)
            for bx in bay_xs:
                parts.append(BpyEnv.add_box("WebStiffener", (0.24, 0.72, 2.52), (float(bx), gy, deck_z), girder_dark))
                parts.append(BpyEnv.add_box("RailPost", (0.14, 0.14, 0.85), (float(bx), sy * (deck_y_w * 0.5 - 0.55), deck_z + 2.15), girder_dark))
            for bi in range(len(bay_xs) - 1):
                x0, x1 = float(bay_xs[bi]), float(bay_xs[bi + 1])
                z_lo, z_hi = deck_z - 1.15, deck_z + 1.15
                if bi % 2 == 0:
                    p0, p1 = Vector((x0, gy + sy * 0.24, z_lo)), Vector((x1, gy + sy * 0.24, z_hi))
                else:
                    p0, p1 = Vector((x0, gy + sy * 0.24, z_hi)), Vector((x1, gy + sy * 0.24, z_lo))
                parts.append(BpyEnv.add_tube_along_curve("WarrenDiag", [p0, p1], [0.14, 0.14], girder_dark, sides=4))

        # 2. Under-Deck Transverse Steel Floor Beams
        for bx in np.linspace(-span_w * 0.46, span_w * 0.46, 17):
            parts.append(BpyEnv.add_box("FloorBeam", (0.48, deck_y_w - 0.4, 0.92), (float(bx), 0.0, deck_z - 0.85), girder_dark))

        # 3. Monumental Riveted-Steel & Weathered-Concrete Portal Pier Bents (strictly outside x = +/-16.8m road!)
        for px in (-48.0, -17.4, 17.4, 48.0):
            # Concrete foundation plinths + transverse concrete pier cap beam
            parts.append(BpyEnv.add_box("PierCapBeam", (2.4, deck_y_w + 0.8, 1.35), (px, 0.0, deck_z - 2.0), pier_conc, bevel=0.08))
            for sy in (-1.0, 1.0):
                cy = sy * (deck_y_w * 0.36)
                parts.append(BpyEnv.add_box("PierPlinth", (2.8, 2.8, 1.8), (px, cy, 0.9), pier_conc, bevel=0.06))
                parts.append(BpyEnv.add_box("SteelColumn", (1.65, 1.65, deck_z - 3.6), (px, cy, 1.8 + (deck_z - 3.6) * 0.5), steel_mat))
                # Column flange ribs
                parts.append(BpyEnv.add_box("ColRib", (1.92, 0.34, deck_z - 3.6), (px, cy, 1.8 + (deck_z - 3.6) * 0.5), girder_dark))
            # Transverse X-bracing between the two pier columns + angled steel knee braces up to main girders!
            parts.append(BpyEnv.add_tube_along_curve("PierX1", [Vector((px, -4.6, 2.4)), Vector((px, 4.6, deck_z - 2.6))], [0.22, 0.22], girder_dark, sides=4))
            parts.append(BpyEnv.add_tube_along_curve("PierX2", [Vector((px, 4.6, 2.4)), Vector((px, -4.6, deck_z - 2.6))], [0.22, 0.22], girder_dark, sides=4))
            for sx_k in (-1.0, 1.0):
                for sy in (-1.0, 1.0):
                    parts.append(BpyEnv.add_tube_along_curve(
                        "KneeBrace",
                        [Vector((px + sx_k * 0.7, sy * 5.0, deck_z - 5.2)), Vector((px + sx_k * 4.4, sy * 5.8, deck_z - 1.35))],
                        [0.24, 0.24], steel_mat, sides=4,
                    ))

        # 4. Iconic Overhead NYC Highway Cobra-Head Light Poles along viaduct deck silhouette
        for lx in (-42.0, -14.0, 14.0, 42.0):
            parts.append(BpyEnv.add_cyl("DeckLampPole", 0.14, 0.09, 5.4, 8, (lx, 0.0, deck_z + 3.6), girder_dark))
            for sy in (-1.0, 1.0):
                parts.append(BpyEnv.add_tube_along_curve(
                    "DeckLampArm",
                    [Vector((lx, 0.0, deck_z + 6.1)), Vector((lx, sy * 2.4, deck_z + 6.6))],
                    [0.07, 0.05], girder_dark, sides=4,
                ))

        joined = BpyEnv.join_objects(parts, "NYCElevatedViaduct")
        BpyEnv.normalize_and_ground([joined], target_height=19.2, center_xy=True)
        BpyEnv.export_glb([joined], PROPS_OUT_DIR / "nyc_elevated_viaduct.glb")
        print(f"  [PROP] nyc_elevated_viaduct.glb ({BpyEnv.count_tris(joined)} tris)")


# ---------------------------------------------------------------------------
# GLB & Asset Validation + License Documentation
# ---------------------------------------------------------------------------

def inspect_glb(glb_path: Path) -> dict[str, Any]:
    data = glb_path.read_bytes()
    magic, version, length = struct.unpack("<4sII", data[:12])
    assert magic == b"glTF" and version == 2, f"Invalid GLB header: {glb_path}"
    chunk_len, chunk_type = struct.unpack("<II", data[12:20])
    assert chunk_type == 0x4E4F534A, f"Missing JSON chunk in {glb_path}"
    g = json.loads(data[20 : 20 + chunk_len].decode("utf-8"))

    tris = 0
    for m in g.get("meshes", []):
        for p in m.get("primitives", []):
            if "indices" in p:
                tris += g["accessors"][p["indices"]]["count"] // 3
            elif "POSITION" in p.get("attributes", {}):
                tris += g["accessors"][p["attributes"]["POSITION"]]["count"] // 3

    # Compute world-space Y/X/Z bounds across all scene nodes
    nodes = g.get("nodes", [])
    def _node_mat(n: dict[str, Any]) -> np.ndarray:
        if "matrix" in n:
            return np.array(n["matrix"], dtype=np.float64).reshape((4, 4), order="F")
        t = n.get("translation", [0.0, 0.0, 0.0])
        s = n.get("scale", [1.0, 1.0, 1.0])
        r = n.get("rotation", [0.0, 0.0, 0.0, 1.0])
        qx, qy, qz, qw = r
        rm = np.array([
            [1 - 2*(qy*qy + qz*qz), 2*(qx*qy - qz*qw), 2*(qx*qz + qy*qw), 0],
            [2*(qx*qy + qz*qw), 1 - 2*(qx*qx + qz*qz), 2*(qy*qz - qx*qw), 0],
            [2*(qx*qz - qy*qw), 2*(qy*qz + qx*qw), 1 - 2*(qx*qx + qy*qy), 0],
            [0, 0, 0, 1],
        ], dtype=np.float64)
        sm = np.diag([s[0], s[1], s[2], 1.0])
        tm = np.eye(4, dtype=np.float64)
        tm[:3, 3] = t
        return tm @ rm @ sm

    min_v = np.array([1e9, 1e9, 1e9], dtype=np.float64)
    max_v = np.array([-1e9, -1e9, -1e9], dtype=np.float64)
    colliders = []

    def _visit(ni: int, parent_m: np.ndarray) -> None:
        nonlocal min_v, max_v
        n = nodes[ni]
        name = n.get("name", "")
        if any(tok in name.lower() for tok in ("-col", "collid", "collision")):
            colliders.append(name)
        m = parent_m @ _node_mat(n)
        if "mesh" in n:
            for p in g["meshes"][n["mesh"]].get("primitives", []):
                acc = g["accessors"][p["attributes"]["POSITION"]]
                if "min" in acc and "max" in acc:
                    lo, hi = acc["min"], acc["max"]
                    for cx in (lo[0], hi[0]):
                        for cy in (lo[1], hi[1]):
                            for cz in (lo[2], hi[2]):
                                wp = (m @ np.array([cx, cy, cz, 1.0]))[:3]
                                min_v = np.minimum(min_v, wp)
                                max_v = np.maximum(max_v, wp)
        for ch in n.get("children", []):
            _visit(ch, m)

    scene_idx = g.get("scene", 0)
    root_nodes = g["scenes"][scene_idx].get("nodes", []) if g.get("scenes") else list(range(len(nodes)))
    for rn in root_nodes:
        _visit(rn, np.eye(4, dtype=np.float64))

    max_emissive = 0.0
    for mat in g.get("materials", []):
        ef = mat.get("emissiveFactor", [0.0, 0.0, 0.0])
        ext = mat.get("extensions", {}).get("KHR_materials_emissive_strength", {})
        strength = float(ext.get("emissiveStrength", 1.0)) if any(c > 0 for c in ef) else 0.0
        max_emissive = max(max_emissive, max(ef) * strength)

    ext_uris = [img.get("uri") for img in g.get("images", []) if "uri" in img]
    return {
        "file": glb_path.name,
        "kb": glb_path.stat().st_size // 1024,
        "tris": tris,
        "size": [round(float(x), 2) for x in (max_v - min_v)],
        "min_y": round(float(min_v[1]), 4),
        "images_packed": len(g.get("images", [])) - len(ext_uris),
        "external_uris": ext_uris,
        "colliders": colliders,
        "max_emissive": round(max_emissive, 3),
    }


def write_props_license_notes() -> None:
    content = """# WS4 Manhattan Environment, HDRI, PBR Textures & Props — CC0 License Notes

All assets in `assets/remodeled/props/`, `assets/hdri/manhattan_{overcast,infected_smog}.hdr`,
and the new `assets/textures/pbr/*_{nyc,tar,tissue}_*.png` sets were derived exclusively from
**CC0 1.0 Universal (Public Domain)** sources and remodeled/composited via
`tools/remodel_assets/build_env_props.py` (headless Blender `bpy`, Pillow, NumPy).

## HDRI Environments — Poly Haven (CC0 1.0)
- `assets/hdri/manhattan_overcast.hdr` ← https://polyhaven.com/a/kloofendal_overcast_puresky
- `assets/hdri/manhattan_infected_smog.hdr` ← https://polyhaven.com/a/wasteland_clouds_puresky

## PBR Texture Sources — Poly Haven & AmbientCG (CC0 1.0)
- Poly Haven (`https://polyhaven.com/`): `asphalt_04`, `concrete_pavement_02`, `brick_wall_005`,
  `concrete_wall_008`, `rusty_metal_02`, `corrugated_iron_02`, `metal_plate_02`, `bark_platanus`,
  `brown_mud_02`, `gravel_road`
- AmbientCG (`https://ambientcg.com/`): `Ground093A`, `Asphalt031`, `Concrete048`, `Bricks097`

## 3D Prop Base Meshes — Poly Haven (CC0 1.0)
- `nyc_tree_01.glb` ← `tree_small_02` (https://polyhaven.com/a/tree_small_02)
- `nyc_tree_02.glb` ← `island_tree_01` (https://polyhaven.com/a/island_tree_01)
- `nyc_fire_escape.glb` ← `modular_fire_escape` (https://polyhaven.com/a/modular_fire_escape)
- `nyc_rooftop_hvac.glb` ← `exterior_aircon_unit`, `modular_airduct_circular_01`
- `nyc_street_lamp.glb` ← `street_lamp_01` (https://polyhaven.com/a/street_lamp_01)
- `nyc_hydrant.glb` ← `fire_hydrant` (https://polyhaven.com/a/fire_hydrant)
- `nyc_throwable_crate.glb` ← `old_military_crate` (https://polyhaven.com/a/old_military_crate)
- `hive_wall_growth.glb`, `hive_core_spire.glb` ← `boulder_01` + `Ground093A` sculpted biomass
- `checkpoint_barricade.glb` ← `concrete_road_barrier` (https://polyhaven.com/a/concrete_road_barrier)
- `checkpoint_sandbags.glb` ← `cement_bag` (https://polyhaven.com/a/cement_bag)
- `checkpoint_watchtower.glb` ← `flood_lights` + `corrugated_iron_02` / `rusty_metal_02`
- `nyc_water_tower.glb`, `nyc_street_railing.glb`, `nyc_traffic_light.glb`, `nyc_dumpster.glb`,
  `biomass_ground_patch.glb`, `viral_detector_arch.glb` ← Original headless Blender builds textured
  exclusively with the above CC0 Poly Haven / AmbientCG PBR maps.
"""
    (PROPS_OUT_DIR / "LICENSE_NOTES.md").write_text(content, encoding="utf-8")


def validate_outputs() -> bool:
    print("\n=== [Stage 4] Validating WS4 HDRIs, PBR Textures & 18 Prop GLBs ===")
    ok = True
    for h in PH_HDRIS:
        hp = HDRI_OUT_DIR / h
        if not hp.exists() or hp.stat().st_size < 100_000:
            print(f"  [FAIL] HDRI missing/small: {hp}")
            ok = False
        else:
            print(f"  [OK] HDRI {h}: {hp.stat().st_size // 1024} KB")

    tex_stems = [
        "asphalt_nyc", "sidewalk_nyc", "rooftop_tar",
        "facade_brick_nyc", "facade_limestone_nyc", "facade_curtainwall_nyc",
        "biomass_tissue",
    ]
    for stem in tex_stems:
        for ch in ("albedo", "normal", "roughness"):
            tp = PBR_OUT_DIR / f"{stem}_{ch}.png"
            if not tp.exists():
                print(f"  [FAIL] Missing PBR texture: {tp.name}")
                ok = False
            else:
                with Image.open(tp) as im:
                    if im.size != (1024, 1024):
                        print(f"  [FAIL] Wrong size {im.size} on {tp.name}")
                        ok = False
    print(f"  [OK] Verified {len(tex_stems) * 3} 1024x1024 PBR PNG maps.")

    expected_props = {
        "nyc_tree_01.glb": 2500,
        "nyc_tree_02.glb": 2500,
        "nyc_water_tower.glb": 4000,
        "nyc_fire_escape.glb": 4000,
        "nyc_rooftop_hvac.glb": 4000,
        "nyc_street_railing.glb": 4000,
        "nyc_street_lamp.glb": 4000,
        "nyc_traffic_light.glb": 4000,
        "nyc_hydrant.glb": 4000,
        "nyc_dumpster.glb": 4000,
        "nyc_throwable_crate.glb": 4000,
        "hive_wall_growth.glb": 7000,
        "hive_core_spire.glb": 10000,
        "biomass_ground_patch.glb": 4000,
        "checkpoint_barricade.glb": 4000,
        "checkpoint_sandbags.glb": 4000,
        "checkpoint_watchtower.glb": 4000,
        "viral_detector_arch.glb": 4000,
        "wrecked_car.glb": 6000,
        "manhattan_bridge_silhouette.glb": 8000,
        "nyc_street_debris.glb": 3000,
        "nyc_elevated_viaduct.glb": 8000,
    }
    for fname, max_tris in expected_props.items():
        gp = PROPS_OUT_DIR / fname
        if not gp.exists():
            print(f"  [FAIL] Missing GLB: {fname}")
            ok = False
            continue
        info = inspect_glb(gp)
        issues = []
        if info["tris"] > max_tris or info["tris"] == 0:
            issues.append(f"tris={info['tris']} (limit {max_tris})")
        if abs(info["min_y"]) > 0.03:
            issues.append(f"min_y={info['min_y']} != 0")
        if info["colliders"]:
            issues.append(f"colliders={info['colliders']}")
        if info["external_uris"]:
            issues.append(f"unpacked_uris={info['external_uris']}")
        em_cap = 0.50 if fname in ("hive_wall_growth.glb", "hive_core_spire.glb") else (0.25 if fname == "viral_detector_arch.glb" else 0.001)
        if info["max_emissive"] > em_cap:
            issues.append(f"emissive={info['max_emissive']} > {em_cap}")
        status = "OK" if not issues else f"FAIL ({'; '.join(issues)})"
        if issues:
            ok = False
        print(
            f"  [{status}] {fname:32s} | {info['tris']:5d} tris | "
            f"size={info['size']} | minY={info['min_y']:+.3f} | "
            f"imgs={info['images_packed']} | {info['kb']} KB"
        )
    return ok


def render_prop_previews(glb_paths: list[Path], out_dir: Path, sheet_name: str = "props_preview_sheet.png") -> Path:
    """Headless Cycles preview renderer & contact sheet builder for visual QA."""
    import bpy
    from mathutils import Vector

    out_dir.mkdir(parents=True, exist_ok=True)
    rendered: list[tuple[str, Path]] = []
    for gp in glb_paths:
        if not gp.exists():
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(gp))
        scene = bpy.context.scene
        scene.render.engine = "CYCLES"
        scene.cycles.device = "CPU"
        scene.cycles.samples = 16
        scene.cycles.use_denoising = False
        scene.render.resolution_x = 640
        scene.render.resolution_y = 400
        out_png = out_dir / f"preview_{gp.stem}.png"
        scene.render.filepath = str(out_png)

        # Ground reference plane
        bpy.ops.mesh.primitive_plane_add(size=400.0, location=(0.0, 0.0, -0.004))
        gmat = bpy.data.materials.new("GroundPreview")
        gmat.use_nodes = True
        gmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.16, 0.165, 0.175, 1.0)
        gmat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.88
        bpy.context.active_object.data.materials.append(gmat)

        pts = []
        for o in bpy.data.objects:
            if o.type == "MESH" and o.name != "Plane":
                for c in o.bound_box:
                    pts.append(o.matrix_world @ Vector(c))
        if not pts:
            continue
        mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
        mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
        ctr = (mn + mx) * 0.5
        sz = mx - mn
        dist = max(sz.length * 0.92, 2.5)

        cam_d = bpy.data.cameras.new("Cam")
        cam_d.lens = 38.0
        cam_d.clip_end = 2500.0
        cam = bpy.data.objects.new("Cam", cam_d)
        scene.collection.objects.link(cam)
        # Front-3/4 view (for wall_growth face directly toward its protruding -Y side!)
        if "wall_growth" in gp.stem:
            cam.location = ctr + Vector((dist * 0.30, -dist * 0.92, dist * 0.16))
        elif "bridge" in gp.stem:
            cam.location = ctr + Vector((dist * 0.45, -dist * 0.78, dist * 0.24))
        else:
            cam.location = ctr + Vector((dist * 0.72, -dist * 0.76, dist * 0.36))
        cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.camera = cam

        world = bpy.data.worlds.new("Overcast")
        scene.world = world
        world.use_nodes = True
        bg = world.node_tree.nodes.get("Background")
        if bg:
            bg.inputs[0].default_value = (0.46, 0.50, 0.54, 1.0)
            bg.inputs[1].default_value = 0.85

        sun_d = bpy.data.lights.new("Sun", "SUN")
        sun_d.energy = 3.4
        sun_d.color = (1.0, 0.96, 0.90)
        sun = bpy.data.objects.new("Sun", sun_d)
        scene.collection.objects.link(sun)
        sun.rotation_euler = (math.radians(46), math.radians(18), math.radians(-38))

        bpy.ops.render.render(write_still=True)
        rendered.append((gp.stem, out_png))

    cols = min(3, max(1, len(rendered)))
    rows = math.ceil(len(rendered) / cols)
    sheet = Image.new("RGB", (cols * 640, rows * 400), (18, 20, 22))
    for idx, (nm, pp) in enumerate(rendered):
        im = Image.open(pp).convert("RGB")
        dr = ImageDraw.Draw(im)
        dr.rectangle([6, 6, 300, 32], fill=(12, 14, 16))
        dr.text((14, 12), nm, fill=(235, 232, 220))
        sheet.paste(im, ((idx % cols) * 640, (idx // cols) * 400))
    sheet_path = out_dir / sheet_name
    sheet.save(sheet_path)
    print(f"  [PREVIEW] Saved contact sheet: {sheet_path}")
    return sheet_path


def main() -> int:
    parser = argparse.ArgumentParser(description="Build WS4 Manhattan HDRIs, PBR textures & 21 props")
    parser.add_argument("--stages", default="hdris,textures,props,validate", help="Comma-separated stages")
    parser.add_argument("--only", default="", help="Comma-separated prop stems to rebuild")
    parser.add_argument("--force", action="store_true", help="Re-download cached CC0 sources")
    parser.add_argument("--preview-dir", default="", help="Optional Cycles preview output dir")
    args = parser.parse_args()

    stages = {s.strip() for s in args.stages.split(",") if s.strip()}
    only_props = {s.strip() for s in args.only.split(",") if s.strip()} or None

    if "hdris" in stages:
        fetch_hdris(force=args.force)
    if "textures" in stages:
        fetch_cc0_texture_sources(force=args.force)
        build_pbr_texture_sets()
    if "props" in stages:
        # Ensure textures cached before prop build
        if not (PBR_OUT_DIR / "biomass_tissue_albedo.png").exists():
            fetch_cc0_texture_sources(force=args.force)
            build_pbr_texture_sets()
        build_all_props(only_props=only_props)
        write_props_license_notes()
    if "validate" in stages:
        if not validate_outputs():
            return 1
    if args.preview_dir:
        targets = sorted(only_props) if only_props else [
            "hive_wall_growth", "hive_core_spire", "biomass_ground_patch",
            "wrecked_car", "manhattan_bridge_silhouette", "nyc_street_debris",
        ]
        render_prop_previews([PROPS_OUT_DIR / f"{t}.glb" for t in targets], Path(args.preview_dir))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
