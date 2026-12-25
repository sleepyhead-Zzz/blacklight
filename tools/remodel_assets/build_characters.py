#!/usr/bin/env python3
"""WS2 Prototype Remake Character Art Remodeler (Headless Blender 5.x `bpy`).

Builds all 11 Prototype-faithful CC0-derived character & weapon GLBs under
`assets/remodeled/characters/`:
  - blackwatch/blackwatch_trooper.glb      (1.82m)
  - blackwatch/blackwatch_commander.glb    (1.84m)
  - blackwatch/blackwatch_heavy.glb        (1.90m)
  - blackwatch/blackwatch_rifle.glb        (~0.84m M4A1 carbine prop)
  - hunter/hunter_brawler.glb              (2.65m hunched mutant)
  - walker/walker_civilian.glb             (1.76m infected civilian)
  - walker/walker_hazmat.glb               (1.82m infected hazmat from OGA CC0)
  - civilian/civilian_m1.glb               (1.80m male commuter overcoat)
  - civilian/civilian_m2.glb               (1.78m male worker hoodie/vest)
  - civilian/civilian_f1.glb               (1.68m female trench coat/jeans)
  - civilian/civilian_f2.glb               (1.66m female jacket/slacks)

Run via:
  uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_characters.py
  uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_characters.py --render-sheet /path/to/out_dir
"""

from __future__ import annotations

import argparse
import json
import math
import os
import struct
import sys
import time
import urllib.request
import zipfile
from pathlib import Path

import bpy
import bmesh
import mathutils
from mathutils import Euler, Matrix, Vector
import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / ".tmp" / "cc0_cache" / "ws2"
TEX_CACHE = CACHE_DIR / "baked_tex"
OUT_ROOT = ROOT / "assets" / "remodeled" / "characters"
UAL_GLTF = ROOT / "assets" / "dropin" / "animations" / "AnimationLibrary_Godot_Standard.gltf"
UA = "BlacklightCharBuilder/1.0"

CANONICAL_HEIGHT = 1.8292


# ---------------------------------------------------------------------------
# 1. Idempotent CC0 Asset Fetcher (caches strictly in .tmp/cc0_cache/ws2/)
# ---------------------------------------------------------------------------
def _fetch_bytes(url: str, retries: int = 5, timeout: float = 90.0) -> bytes:
    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except Exception as exc:
            last_err = exc
            time.sleep(1.5 * attempt)
    raise RuntimeError(f"Failed to download {url}: {last_err}")


def _download(url: str, dest: Path) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    data = _fetch_bytes(url)
    part = dest.with_suffix(dest.suffix + ".part")
    part.write_bytes(data)
    part.replace(dest)
    print(f"[DL] {dest.relative_to(ROOT)} ({len(data) // 1024} KB)")
    return dest


def ensure_cc0_sources() -> None:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    TEX_CACHE.mkdir(parents=True, exist_ok=True)

    # Blender Foundation CC0 realistic human base meshes
    for fn in (
        "human_base_meshes__body-realistic-male.blend",
        "human_base_meshes__body-realistic-female.blend",
    ):
        _download(
            f"https://projects.blender.org/blender/blender-assets/media/branch/main/ready/online/base_meshes/{fn}",
            CACHE_DIR / "blender" / fn,
        )

    # OpenGameArt CC0 hazmat zombie
    _download(
        "https://opengameart.org/sites/default/files/hazmat.blend",
        CACHE_DIR / "oga" / "hazmat.blend",
    )

    # Poly Haven CC0 bolt_action_rifle_7_62
    rifle_dir = CACHE_DIR / "polyhaven" / "bolt_action_rifle_7_62"
    if not (rifle_dir / "bolt_action_rifle_7_62_1k.gltf").exists() or not (rifle_dir / "bolt_action_rifle_7_62.bin").exists():
        meta = json.loads(_fetch_bytes("https://api.polyhaven.com/files/bolt_action_rifle_7_62", timeout=30.0).decode())
        g1k = meta["gltf"]["1k"]["gltf"]
        _download(g1k["url"], rifle_dir / "bolt_action_rifle_7_62_1k.gltf")
        for rel, inc in g1k.get("include", {}).items():
            _download(inc["url"], rifle_dir / rel)

    # Poly Haven CC0 PBR textures
    for tid in ("denim_fabric", "fabric_leather_01", "fabric_pattern_05", "metal_plate_02", "rusty_metal_02", "brown_mud_02"):
        tdir = CACHE_DIR / "polyhaven" / "textures" / tid
        if (tdir / "normal.jpg").exists() and (tdir / "roughness.jpg").exists():
            continue
        meta = json.loads(_fetch_bytes(f"https://api.polyhaven.com/files/{tid}", timeout=30.0).decode())
        for local_ch, ph_ch in (("albedo", "Diffuse"), ("normal", "nor_gl"), ("roughness", "Rough")):
            if ph_ch not in meta:
                continue
            rblk = meta[ph_ch].get("1k", {})
            for fmt in ("jpg", "png"):
                if fmt in rblk and "url" in rblk[fmt]:
                    _download(rblk[fmt]["url"], tdir / f"{local_ch}.{fmt}")
                    break

    # AmbientCG CC0 Ground093A (organic tissue/flesh displacement & normal maps)
    acg_dir = CACHE_DIR / "ambientcg" / "Ground093A"
    if not (acg_dir / "extracted.ok").exists():
        z = acg_dir / "Ground093A_1K-JPG.zip"
        _download("https://ambientcg.com/get?file=Ground093A_1K-JPG.zip", z)
        with zipfile.ZipFile(z) as zf:
            zf.extractall(acg_dir)
        (acg_dir / "extracted.ok").write_text("ok")


# ---------------------------------------------------------------------------
# 2. Procedural + Real CC0 PBR Texture Compositor (PIL + numpy)
# ---------------------------------------------------------------------------
def _load_rgb(path: Path, size: int = 512) -> np.ndarray:
    img = Image.open(path).convert("RGB").resize((size, size), Image.Resampling.BILINEAR)
    return np.asarray(img, dtype=np.float32) / 255.0


def _load_gray(path: Path, size: int = 512) -> np.ndarray:
    img = Image.open(path).convert("L").resize((size, size), Image.Resampling.BILINEAR)
    return np.asarray(img, dtype=np.float32) / 255.0


def _save_rgb(arr: np.ndarray, path: Path, quality: int = 88) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    u8 = np.clip(arr * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(u8, mode="RGB").save(path, format="JPEG", quality=quality)
    return path


def _save_gray(arr: np.ndarray, path: Path, quality: int = 88) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    u8 = np.clip(arr * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(u8, mode="L").save(path, format="JPEG", quality=quality)
    return path


def _fbm_2d(size: int, seed: int, octaves: int = 4) -> np.ndarray:
    rng = np.random.default_rng(seed)
    acc = np.zeros((size, size), dtype=np.float32)
    amp = 0.5
    freq = 8
    for _ in range(octaves):
        grid = rng.random((freq, freq), dtype=np.float32)
        im = Image.fromarray((grid * 255).astype(np.uint8), mode="L").resize((size, size), Image.Resampling.BICUBIC)
        acc += (np.asarray(im, dtype=np.float32) / 255.0) * amp
        amp *= 0.5
        freq = min(freq * 2, size)
    acc -= acc.min()
    if acc.max() > 1e-5:
        acc /= acc.max()
    return acc


def build_pbr_texture_bank(size: int = 512) -> dict[str, dict[str, Path]]:
    """Generates Prototype-graded CC0-derived PBR albedo/normal/roughness sets."""
    ph = CACHE_DIR / "polyhaven" / "textures"
    acg = CACHE_DIR / "ambientcg" / "Ground093A"

    denim_a = _load_rgb(ph / "denim_fabric" / "albedo.jpg", size)
    denim_n = _load_rgb(ph / "denim_fabric" / "normal.jpg", size)
    denim_r = _load_gray(ph / "denim_fabric" / "roughness.jpg", size)

    leather_a = _load_rgb(ph / "fabric_leather_01" / "albedo.jpg", size)
    leather_n = _load_rgb(ph / "fabric_leather_01" / "normal.jpg", size)
    leather_r = _load_gray(ph / "fabric_leather_01" / "roughness.jpg", size)

    fab_n = _load_rgb(ph / "fabric_pattern_05" / "normal.jpg", size)
    fab_r = _load_gray(ph / "fabric_pattern_05" / "roughness.jpg", size)

    metal_a = _load_rgb(ph / "metal_plate_02" / "albedo.jpg", size)
    metal_n = _load_rgb(ph / "metal_plate_02" / "normal.jpg", size)
    metal_r = _load_gray(ph / "metal_plate_02" / "roughness.jpg", size)

    rust_a = _load_rgb(ph / "rusty_metal_02" / "albedo.jpg", size)
    mud_a = _load_rgb(ph / "brown_mud_02" / "albedo.jpg", size)
    mud_n = _load_rgb(ph / "brown_mud_02" / "normal.jpg", size)
    mud_r = _load_gray(ph / "brown_mud_02" / "roughness.jpg", size)

    org_a = _load_rgb(acg / "Ground093A_1K-JPG_Color.jpg", size)
    org_n = _load_rgb(acg / "Ground093A_1K-JPG_NormalGL.jpg", size)
    org_r = _load_gray(acg / "Ground093A_1K-JPG_Roughness.jpg", size)
    org_ao = _load_gray(acg / "Ground093A_1K-JPG_AmbientOcclusion.jpg", size)

    grime = _fbm_2d(size, seed=101, octaves=4)
    vein_n = _fbm_2d(size, seed=202, octaves=5)
    vein_ridge = np.power(np.clip(1.0 - np.abs(vein_n * 2.0 - 1.0), 0.0, 1.0), 6.0)

    # Tileable muscle striation lines for Hunter
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32) / float(size)
    striation = 0.5 + 0.5 * np.sin((xx * 28.0 + grime * 3.5) * math.tau)
    striation = np.power(striation, 1.4)

    def tint_fabric(base_color: tuple[float, float, float], grime_amt: float = 0.22, use_denim: bool = False) -> np.ndarray:
        src = denim_a if use_denim else leather_a
        lum = 0.299 * src[..., 0] + 0.587 * src[..., 1] + 0.114 * src[..., 2]
        lum_norm = np.clip(lum / max(float(lum.mean()), 0.1), 0.65, 1.35)
        col = np.zeros((size, size, 3), dtype=np.float32)
        for c in range(3):
            col[..., c] = base_color[c] * lum_norm
        dirt = mud_a * np.array([0.55, 0.52, 0.48], dtype=np.float32)
        mask = np.clip((grime - 0.35) * 1.6, 0.0, 1.0)[..., None] * grime_amt
        return np.clip(col * (1.0 - mask) + dirt * mask, 0.0, 1.0)

    bank: dict[str, dict[str, Path]] = {}

    def register(name: str, alb: np.ndarray, nrm: np.ndarray, rgh: np.ndarray) -> None:
        bank[name] = {
            "albedo": _save_rgb(alb, TEX_CACHE / f"{name}_alb.jpg"),
            "normal": _save_rgb(nrm, TEX_CACHE / f"{name}_nrm.jpg"),
            "roughness": _save_gray(rgh, TEX_CACHE / f"{name}_rgh.jpg"),
        }

    # --- Blackwatch Military ---
    # Ripstop subtle tactical grid on olive-slate BDU (distinct contrast against charcoal-black MOLLE armor)
    rip = 0.94 + 0.06 * (((np.arange(size)[:, None] % 8 == 0) | (np.arange(size)[None, :] % 8 == 0)).astype(np.float32))
    bw_bdu = tint_fabric((0.225, 0.248, 0.215), grime_amt=0.26) * rip[..., None]
    register("bw_bdu", bw_bdu, fab_n, np.clip(fab_r * 0.25 + 0.74, 0.70, 0.94))

    bw_armor = tint_fabric((0.088, 0.095, 0.092), grime_amt=0.20)
    edge_scuff = np.clip((metal_a.mean(axis=2) - 0.52) * 0.65, 0.0, 0.28)[..., None]
    bw_armor = np.clip(bw_armor + edge_scuff * 0.40, 0.0, 1.0)
    register("bw_armor", bw_armor, leather_n, np.clip(leather_r * 0.30 + 0.50, 0.44, 0.78))

    bw_helmet = np.clip(metal_a * np.array([0.22, 0.25, 0.22], dtype=np.float32) * (0.85 + 0.3 * grime[..., None]), 0.0, 1.0)
    register("bw_helmet", bw_helmet, metal_n, np.clip(metal_r * 0.32 + 0.42, 0.38, 0.72))

    bw_accent = tint_fabric((0.40, 0.105, 0.100), grime_amt=0.16)
    register("bw_accent", bw_accent, fab_n, np.clip(fab_r * 0.2 + 0.76, 0.72, 0.92))

    bw_gunmetal = np.clip(
        metal_a * np.array([0.24, 0.25, 0.265], dtype=np.float32) * 0.86
        + rust_a * np.array([0.16, 0.15, 0.14], dtype=np.float32) * 0.14 * grime[..., None],
        0.0,
        1.0,
    )
    register("bw_gunmetal", bw_gunmetal, metal_n, np.clip(metal_r * 0.35 + 0.26, 0.22, 0.58))

    bw_polymer = tint_fabric((0.080, 0.084, 0.088), grime_amt=0.14)
    register("bw_polymer", bw_polymer, leather_n, np.clip(leather_r * 0.25 + 0.54, 0.48, 0.78))

    # --- Hunter Raw Sinew Flesh + Dark Chitin Carapace ---
    org_lum = np.clip((0.3 * org_a[..., 0] + 0.59 * org_a[..., 1] + 0.11 * org_a[..., 2]) / max(float(org_a.mean()), 0.1), 0.5, 1.5)
    raw_flesh = np.zeros((size, size, 3), dtype=np.float32)
    raw_flesh[..., 0] = 0.40 * org_lum * (0.72 + 0.45 * striation)
    raw_flesh[..., 1] = 0.175 * org_lum * (0.68 + 0.42 * striation)
    raw_flesh[..., 2] = 0.145 * org_lum * (0.65 + 0.35 * striation)
    # Mottled charcoal-brown necrotic hide contrast + deep recessed dark crimson veins (matches rooftop_whip.jpg!)
    hide_patch = np.clip((grime - 0.42) * 2.7, 0.0, 1.0)[..., None]
    dark_hide = np.array([0.13, 0.105, 0.095], dtype=np.float32) * org_ao[..., None]
    hunter_flesh = raw_flesh * (1.0 - hide_patch * 0.76) + dark_hide * (hide_patch * 0.76)
    hunter_flesh = hunter_flesh * (0.58 + 0.42 * org_ao[..., None])
    hunter_flesh = np.clip(hunter_flesh * (1.0 - vein_ridge[..., None] * 0.55) + np.array([0.22, 0.032, 0.030], dtype=np.float32) * vein_ridge[..., None] * 0.55, 0.0, 1.0)
    register("hunter_flesh", hunter_flesh, org_n, np.clip(org_r * 0.35 + 0.28, 0.24, 0.64))

    # Wet glossy black-charcoal dorsal chitin carapace (zero neon!)
    carapace = np.clip(org_a * np.array([0.09, 0.08, 0.082], dtype=np.float32) + vein_ridge[..., None] * np.array([0.06, 0.012, 0.012], dtype=np.float32), 0.0, 1.0)
    register("hunter_carapace", carapace, org_n, np.clip(org_r * 0.22 + 0.15, 0.13, 0.34))

    # --- Infected Walkers ---
    walker_skin = np.zeros((size, size, 3), dtype=np.float32)
    w_base = np.array([0.46, 0.44, 0.39], dtype=np.float32)
    for c in range(3):
        walker_skin[..., c] = w_base[c] * (0.76 + 0.36 * grime) * (0.75 + 0.25 * org_ao)
    # Dark venous lesions + dried crimson stains
    lesion = np.clip(vein_ridge * 0.85 + np.clip((grime - 0.65) * 2.8, 0.0, 1.0) * 0.5, 0.0, 1.0)[..., None]
    walker_skin = np.clip(walker_skin * (1.0 - lesion * 0.72) + np.array([0.22, 0.06, 0.06], dtype=np.float32) * (lesion * 0.72), 0.0, 1.0)
    register("walker_skin", walker_skin, np.clip(org_n * 0.55 + np.array([0.5, 0.5, 1.0]) * 0.45, 0.0, 1.0), np.clip(org_r * 0.28 + 0.48, 0.42, 0.78))

    w_coat = tint_fabric((0.24, 0.23, 0.21), grime_amt=0.48)
    blood_stain = np.clip((vein_n - 0.62) * 3.0, 0.0, 1.0)[..., None]
    w_coat = np.clip(w_coat * (1.0 - blood_stain * 0.55) + np.array([0.19, 0.04, 0.035], dtype=np.float32) * blood_stain * 0.55, 0.0, 1.0)
    register("walker_coat", w_coat, fab_n, np.clip(fab_r * 0.25 + 0.74, 0.70, 0.94))

    w_jeans = tint_fabric((0.15, 0.17, 0.21), grime_amt=0.50, use_denim=True)
    register("walker_jeans", w_jeans, denim_n, np.clip(denim_r * 0.20 + 0.76, 0.72, 0.94))

    # --- NYC Civilians (Muted Overcast Manhattan Palette) ---
    for tag, col in (
        ("civ_skin_light", (0.64, 0.51, 0.43)),
        ("civ_skin_tan", (0.54, 0.41, 0.33)),
        ("civ_skin_med", (0.43, 0.31, 0.24)),
        ("civ_skin_fair", (0.68, 0.55, 0.48)),
    ):
        sk = np.zeros((size, size, 3), dtype=np.float32)
        for c in range(3):
            sk[..., c] = col[c] * (0.93 + 0.12 * grime)
        register(tag, np.clip(sk, 0.0, 1.0), np.clip(leather_n * 0.18 + np.array([0.5, 0.5, 1.0]) * 0.82, 0.0, 1.0), np.full((size, size), 0.62, dtype=np.float32))

    register("civ_overcoat", tint_fabric((0.20, 0.215, 0.24), grime_amt=0.14), fab_n, np.clip(fab_r * 0.22 + 0.76, 0.72, 0.92))
    register("civ_shirt", tint_fabric((0.62, 0.63, 0.65), grime_amt=0.08), fab_n, np.clip(fab_r * 0.18 + 0.78, 0.74, 0.90))
    register("civ_hoodie", tint_fabric((0.18, 0.22, 0.27), grime_amt=0.22), fab_n, np.clip(fab_r * 0.22 + 0.78, 0.74, 0.94))
    register("civ_vest", tint_fabric((0.27, 0.26, 0.21), grime_amt=0.28), leather_n, np.clip(leather_r * 0.22 + 0.70, 0.66, 0.88))
    register("civ_trench", tint_fabric((0.39, 0.36, 0.30), grime_amt=0.16), fab_n, np.clip(fab_r * 0.20 + 0.72, 0.68, 0.88))
    register("civ_jacket_f", tint_fabric((0.29, 0.18, 0.17), grime_amt=0.14), leather_n, np.clip(leather_r * 0.25 + 0.62, 0.56, 0.82))
    register("civ_sweater", tint_fabric((0.50, 0.49, 0.46), grime_amt=0.10), fab_n, np.clip(fab_r * 0.20 + 0.80, 0.75, 0.94))
    register("civ_denim", tint_fabric((0.17, 0.22, 0.29), grime_amt=0.20, use_denim=True), denim_n, np.clip(denim_r * 0.18 + 0.78, 0.74, 0.92))
    register("civ_slacks", tint_fabric((0.16, 0.17, 0.19), grime_amt=0.12), fab_n, np.clip(fab_r * 0.20 + 0.78, 0.74, 0.92))
    register("civ_boots", tint_fabric((0.12, 0.10, 0.085), grime_amt=0.26), leather_n, np.clip(leather_r * 0.28 + 0.56, 0.48, 0.82))
    register("civ_hair_dark", tint_fabric((0.09, 0.08, 0.075), grime_amt=0.06), fab_n, np.full((size, size), 0.72, dtype=np.float32))
    register("civ_hair_brown", tint_fabric((0.21, 0.145, 0.105), grime_amt=0.06), fab_n, np.full((size, size), 0.68, dtype=np.float32))

    # --- Hazmat Weathered Grime Suit (derived directly from OGA hazmat.blend packed texture) ---
    # We'll composite directly once hazmat.blend image is extracted if needed, plus fallback
    hz_alb = tint_fabric((0.46, 0.43, 0.19), grime_amt=0.45)
    hz_alb = np.clip(hz_alb * (1.0 - blood_stain * 0.48) + np.array([0.16, 0.045, 0.04], dtype=np.float32) * blood_stain * 0.48, 0.0, 1.0)
    register("hazmat_suit", hz_alb, mud_n, np.clip(mud_r * 0.30 + 0.44, 0.38, 0.76))

    return bank


def make_pbr_mat(
    name: str,
    tex_entry: dict[str, Path] | None = None,
    base_color: tuple[float, float, float, float] = (0.3, 0.3, 0.3, 1.0),
    metallic: float = 0.0,
    roughness: float = 0.75,
    normal_strength: float = 0.75,
    uv_scale: float = 2.0,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    if mat.node_tree is None:
        mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    # Strictly ZERO emission (ART_BIBLE.md compliance)
    bsdf.inputs["Base Color"].default_value = base_color
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = 0.0
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)

    if tex_entry is not None:
        tc = nt.nodes.new("ShaderNodeTexCoord")
        mp = nt.nodes.new("ShaderNodeMapping")
        mp.inputs["Scale"].default_value = (uv_scale, uv_scale, uv_scale)
        nt.links.new(tc.outputs["UV"], mp.inputs["Vector"])

        if "albedo" in tex_entry and tex_entry["albedo"].exists():
            img = bpy.data.images.load(str(tex_entry["albedo"]), check_existing=True)
            img.colorspace_settings.name = "sRGB"
            img.pack()
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            nt.links.new(mp.outputs["Vector"], tex.inputs["Vector"])
            nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])

        if "roughness" in tex_entry and tex_entry["roughness"].exists():
            img_r = bpy.data.images.load(str(tex_entry["roughness"]), check_existing=True)
            img_r.colorspace_settings.name = "Non-Color"
            img_r.pack()
            tex_r = nt.nodes.new("ShaderNodeTexImage")
            tex_r.image = img_r
            nt.links.new(mp.outputs["Vector"], tex_r.inputs["Vector"])
            nt.links.new(tex_r.outputs["Color"], bsdf.inputs["Roughness"])

        if "normal" in tex_entry and tex_entry["normal"].exists():
            img_n = bpy.data.images.load(str(tex_entry["normal"]), check_existing=True)
            img_n.colorspace_settings.name = "Non-Color"
            img_n.pack()
            tex_n = nt.nodes.new("ShaderNodeTexImage")
            tex_n.image = img_n
            nmap = nt.nodes.new("ShaderNodeNormalMap")
            nmap.inputs["Strength"].default_value = normal_strength
            nt.links.new(mp.outputs["Vector"], tex_n.inputs["Vector"])
            nt.links.new(tex_n.outputs["Color"], nmap.inputs["Color"])
            nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


# ---------------------------------------------------------------------------
# 3. Canonical 53-Bone UAL Armature & Clean A-Pose -> T-Pose Kernel
# ---------------------------------------------------------------------------
def reset_scene_with_ual_rig() -> tuple[bpy.types.Object, dict[str, tuple[Vector, Vector]]]:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(UAL_GLTF))
    rig = bpy.data.objects["Rig"]
    # Clear any imported custom bone shape (Icosphere) so it never leaks into exported GLB bounds
    for pb in rig.pose.bones:
        pb.custom_shape = None
    for obj in list(bpy.data.objects):
        if obj != rig:
            bpy.data.objects.remove(obj, do_unlink=True)
    for m in list(bpy.data.meshes):
        if m.users == 0:
            bpy.data.meshes.remove(m)
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    if rig.animation_data:
        rig.animation_data_clear()

    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    canon_bones = {eb.name: (eb.head.copy(), eb.tail.copy()) for eb in rig.data.edit_bones}
    bpy.ops.object.mode_set(mode="OBJECT")
    return rig, canon_bones


def _rotate_edit_subtree(arm_data: bpy.types.Armature, root_name: str, pivot: Vector, rot_mat: Matrix) -> None:
    eb_root = arm_data.edit_bones[root_name]
    queue = [eb_root]
    while queue:
        b = queue.pop(0)
        b.head = pivot + rot_mat @ (b.head - pivot)
        b.tail = pivot + rot_mat @ (b.tail - pivot)
        queue.extend(list(b.children))


def _load_and_tpose_blender_human(
    rig: bpy.types.Object,
    canon_bones: dict[str, tuple[Vector, Vector]],
    gender: str = "male",
    decimate_ratio: float = 0.24,
) -> bpy.types.Object:
    blend_path = CACHE_DIR / "blender" / (
        "human_base_meshes__body-realistic-male.blend"
        if gender == "male"
        else "human_base_meshes__body-realistic-female.blend"
    )
    mesh_name = "GEO-body_male_realistic" if gender == "male" else "GEO-body_female_realistic"
    with bpy.data.libraries.load(str(blend_path), link=False) as (_, dt):
        dt.objects = [mesh_name]
    body = dt.objects[0]
    bpy.context.collection.objects.link(body)
    body.modifiers.clear()
    body.parent = None
    body.matrix_world = Matrix.Identity(4)
    body.name = "BodyMesh"

    # Normalize to canonical UAL height (1.8292m), X=0 centered, Z_min=0, torso Y=+0.015
    pts = np.array([list(v.co) for v in body.data.vertices], dtype=np.float32)
    cx = float((pts[:, 0].min() + pts[:, 0].max()) * 0.5)
    zmin = float(pts[:, 2].min())
    h = float(pts[:, 2].max() - zmin)
    s = CANONICAL_HEIGHT / h
    torso_z = (pts[:, 2] - zmin) * s
    torso_mask = (torso_z > 1.0) & (torso_z < 1.45) & (np.abs((pts[:, 0] - cx) * s) < 0.12)
    cy = float(pts[torso_mask, 1].mean() * s) if np.any(torso_mask) else 0.0

    for v in body.data.vertices:
        v.co = Vector(((v.co.x - cx) * s, (v.co.y - cy) * s + 0.015, (v.co.z - zmin) * s))
    body.data.update()

    # Decimate cleanly before binding
    dec = body.modifiers.new("Decimate", "DECIMATE")
    dec.ratio = decimate_ratio
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.modifier_apply(modifier="Decimate")

    # Build FitRig matching source A-pose landmarks
    fit_rig = rig.copy()
    fit_rig.data = rig.data.copy()
    fit_rig.name = "FitRig"
    bpy.context.collection.objects.link(fit_rig)

    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.mode_set(mode="EDIT")

    if gender == "male":
        elbow_pt = (0.315, 0.015, 1.184)
        wrist_pt = (0.413, -0.085, 0.917)
        knee_pt = (0.145, 0.015, 0.520)
        ankle_pt = (0.190, 0.045, 0.095)
        sh_shift = Vector((0.0, -0.045, -0.010))
    else:
        elbow_pt = (0.278, 0.025, 1.178)
        wrist_pt = (0.396, -0.068, 0.917)
        knee_pt = (0.121, 0.015, 0.515)
        ankle_pt = (0.137, 0.035, 0.095)
        sh_shift = Vector((0.0, -0.035, -0.012))

    for side, sgn in (("L", 1.0), ("R", -1.0)):
        ua = fit_rig.data.edit_bones[f"DEF-upper_arm.{side}"]
        q = [ua]
        while q:
            b = q.pop(0)
            b.head += sh_shift
            b.tail += sh_shift
            q.extend(list(b.children))

        ua_old = (ua.tail - ua.head).normalized()
        ua_new = (Vector((sgn * elbow_pt[0], elbow_pt[1], elbow_pt[2])) - ua.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-upper_arm.{side}", ua.head.copy(), ua_old.rotation_difference(ua_new).to_matrix())

        fa = fit_rig.data.edit_bones[f"DEF-forearm.{side}"]
        fa_old = (fa.tail - fa.head).normalized()
        fa_new = (Vector((sgn * wrist_pt[0], wrist_pt[1], wrist_pt[2])) - fa.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-forearm.{side}", fa.head.copy(), fa_old.rotation_difference(fa_new).to_matrix())

        th = fit_rig.data.edit_bones[f"DEF-thigh.{side}"]
        th_old = (th.tail - th.head).normalized()
        th_new = (Vector((sgn * knee_pt[0], knee_pt[1], knee_pt[2])) - th.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-thigh.{side}", th.head.copy(), th_old.rotation_difference(th_new).to_matrix())

        sh = fit_rig.data.edit_bones[f"DEF-shin.{side}"]
        sh_old = (sh.tail - sh.head).normalized()
        sh_new = (Vector((sgn * ankle_pt[0], ankle_pt[1], ankle_pt[2])) - sh.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-shin.{side}", sh.head.copy(), sh_old.rotation_difference(sh_new).to_matrix())

    bpy.ops.object.mode_set(mode="OBJECT")

    # Heat-map auto weights in A-pose
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    fit_rig.select_set(True)
    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")

    for mod in body.modifiers:
        if mod.type == "ARMATURE":
            mod.use_deform_preserve_volume = True

    # Pose FitRig purely rotationally back to canonical T-pose (zero shoulder pop!)
    bpy.ops.object.mode_set(mode="POSE")

    def align_recursive(bname: str) -> None:
        pb = fit_rig.pose.bones[bname]
        c_head, c_tail = canon_bones[bname]
        c_dir = (c_tail - c_head).normalized()
        bpy.context.view_layer.update()
        cur_m = pb.matrix.copy()
        cur_head = cur_m.translation.copy()
        cur_tail = cur_m @ Vector((0.0, pb.bone.length, 0.0))
        cur_dir = (cur_tail - cur_head).normalized()
        if any(k in bname for k in ("upper_arm", "forearm", "hand", "thigh", "shin", "foot", "toe")):
            q_diff = cur_dir.rotation_difference(c_dir)
            new_rot = q_diff.to_matrix().to_4x4() @ cur_m.to_3x3().to_4x4()
            pb.matrix = Matrix.Translation(cur_head) @ new_rot
        for child in pb.children:
            align_recursive(child.name)

    for pb in fit_rig.pose.bones:
        if pb.parent is None:
            align_recursive(pb.name)

    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.context.view_layer.update()

    # Apply armature deform -> crisp canonical T-pose mesh!
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.modifier_apply(modifier="Armature")
    body.parent = None
    bpy.data.objects.remove(fit_rig, do_unlink=True)

    # Smooth subtle shoulder-crease vertices gently & ground Z_min == 0.0
    bm = bmesh.new()
    bm.from_mesh(body.data)
    shoulder_verts = [
        v for v in bm.verts if 1.32 < v.co.z < 1.54 and 0.14 < abs(v.co.x) < 0.27
    ]
    if shoulder_verts:
        bmesh.ops.smooth_vert(bm, verts=shoulder_verts, factor=0.35, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    z_min_now = min(v.co.z for v in bm.verts)
    for v in bm.verts:
        v.co.z -= z_min_now
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()

    # Smooth shade + clean box/smart UVs
    _set_smooth_and_uv(body, cube_size=0.42)
    return body


def _set_smooth_and_uv(obj: bpy.types.Object, cube_size: float = 0.45) -> None:
    if obj.type != "MESH":
        return
    mesh = obj.data
    for p in mesh.polygons:
        p.use_smooth = True
    # Triplanar-style deterministic cubic UV projection in pure bmesh (fast & never hangs headless)
    bm = bmesh.new()
    bm.from_mesh(mesh)
    uv_layer = bm.loops.layers.uv.verify()
    inv = 1.0 / max(cube_size, 0.05)
    for f in bm.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in f.loops:
            co = loop.vert.co
            if az >= ax and az >= ay:
                u, v = co.x * inv, co.y * inv
            elif ax >= ay and ax >= az:
                u, v = co.y * inv, co.z * inv
            else:
                u, v = co.x * inv, co.z * inv
            loop[uv_layer].uv = (u, v)
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()


# ---------------------------------------------------------------------------
# 4. Anatomy-Driven Clothing Extraction & Rigid Tactical Modeling Helpers
# ---------------------------------------------------------------------------
def extract_garment_shell(
    body: bpy.types.Object,
    name: str,
    face_predicate,
    mat: bpy.types.Material,
    inflate: float = 0.012,
    solidify: float = 0.0,
    skirt_z_min: float | None = None,
    skirt_flare: float = 0.0,
    collar_z_boost: float = 0.0,
    smooth_iters: int = 2,
    uv_scale_box: float = 0.40,
) -> bpy.types.Object:
    """Extracts a fitted clothing shell directly from the T-posed anatomical body,
    preserving all 53 DEF-* bone weights smoothly."""
    garment = body.copy()
    garment.data = body.data.copy()
    garment.name = name
    garment.data.materials.clear()
    garment.data.materials.append(mat)
    bpy.context.collection.objects.link(garment)

    bm = bmesh.new()
    bm.from_mesh(garment.data)
    bm.faces.ensure_lookup_table()
    remove_faces = [f for f in bm.faces if not face_predicate(f.calc_center_median())]
    bmesh.ops.delete(bm, geom=remove_faces, context="FACES")

    # Remove loose verts
    loose = [v for v in bm.verts if not v.link_faces]
    if loose:
        bmesh.ops.delete(bm, geom=loose, context="VERTS")

    bm.normal_update()
    # Inflate outward cleanly along vertex normals
    for v in bm.verts:
        out_n = v.normal.copy()
        if out_n.length < 1e-4:
            out_n = Vector((v.co.x, v.co.y, 0.0)).normalized()
        v.co += out_n * inflate

    # Optional coat/trench skirt extension downwards
    if skirt_z_min is not None:
        # Find bottom boundary edge loop on torso/hips (|x| < 0.28)
        border_edges = [
            e for e in bm.edges
            if len(e.link_faces) == 1
            and e.verts[0].co.z < 1.15 and e.verts[1].co.z < 1.15
            and abs(e.verts[0].co.x) < 0.28 and abs(e.verts[1].co.x) < 0.28
        ]
        if border_edges:
            cur_edges = border_edges
            steps = 3
            avg_z = sum(0.5 * (e.verts[0].co.z + e.verts[1].co.z) for e in border_edges) / len(border_edges)
            dz = (skirt_z_min - avg_z) / steps
            for step in range(steps):
                ret = bmesh.ops.extrude_edge_only(bm, edges=cur_edges)
                new_verts = [g for g in ret["geom"] if isinstance(g, bmesh.types.BMVert)]
                new_edges = [g for g in ret["geom"] if isinstance(g, bmesh.types.BMEdge) and len(g.link_faces) == 1]
                frac = (step + 1) / steps
                for v in new_verts:
                    v.co.z += dz
                    rad = Vector((v.co.x, v.co.y - 0.015, 0.0))
                    if rad.length > 0.02:
                        v.co.x += rad.normalized().x * skirt_flare * (1.0 / steps)
                        v.co.y += rad.normalized().y * skirt_flare * (1.0 / steps)
                    # Slight front coat opening gap for overcoat/trench silhouette
                    if v.co.y < -0.05 and abs(v.co.x) < 0.035:
                        v.co.x += (0.014 if v.co.x >= 0 else -0.014) * frac
                cur_edges = new_edges

    if collar_z_boost > 0.0:
        neck_verts = [v for v in bm.verts if v.co.z > 1.44 and abs(v.co.x) < 0.14]
        for v in neck_verts:
            if v.co.y > -0.06:
                v.co.z += collar_z_boost
                v.co.y += 0.008

    if smooth_iters > 0 and len(bm.verts) > 0:
        for _ in range(smooth_iters):
            bmesh.ops.smooth_vert(bm, verts=list(bm.verts), factor=0.28, use_axis_x=True, use_axis_y=True, use_axis_z=True)

    bm.to_mesh(garment.data)
    bm.free()
    garment.data.update()

    if solidify > 0.0005:
        sol = garment.modifiers.new("Solidify", "SOLIDIFY")
        sol.thickness = solidify
        sol.offset = 1.0
        bpy.context.view_layer.objects.active = garment
        bpy.ops.object.modifier_apply(modifier="Solidify")

    # Transfer clean bone weights from T-posed body
    garment.vertex_groups.clear()
    for vg in body.vertex_groups:
        garment.vertex_groups.new(name=vg.name)
    dt = garment.modifiers.new("WeightTransfer", "DATA_TRANSFER")
    dt.object = body
    dt.use_vert_data = True
    dt.data_types_verts = {"VGROUP_WEIGHTS"}
    dt.vert_mapping = "POLYINTERP_NEAREST"
    bpy.context.view_layer.objects.active = garment
    bpy.ops.object.modifier_apply(modifier="WeightTransfer")

    _set_smooth_and_uv(garment, cube_size=uv_scale_box)
    return garment


def cull_hidden_body_faces(body: bpy.types.Object, keep_predicate) -> None:
    """Removes body faces covered by opaque clothing to eliminate poke-through and keep tris lean."""
    bm = bmesh.new()
    bm.from_mesh(body.data)
    remove_faces = [f for f in bm.faces if not keep_predicate(f.calc_center_median())]
    if remove_faces:
        bmesh.ops.delete(bm, geom=remove_faces, context="FACES")
        loose = [v for v in bm.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(bm, geom=loose, context="VERTS")
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()


def make_rigid_part(
    name: str,
    bm: bmesh.types.BMesh,
    mat: bpy.types.Material,
    bone_name: str,
    rig: bpy.types.Object,
    uv_box: float = 0.35,
) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(name)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    # Assign 100% rigid weight to single target bone
    for b in rig.data.bones:
        obj.vertex_groups.new(name=b.name)
    vg = obj.vertex_groups[bone_name]
    vg.add(list(range(len(mesh.vertices))), 1.0, "REPLACE")
    _set_smooth_and_uv(obj, cube_size=uv_box)
    return obj


def _bm_box(bm: bmesh.types.BMesh, size: tuple[float, float, float], center: tuple[float, float, float], rot_deg: tuple[float, float, float] = (0, 0, 0), bevel: float = 0.008) -> list:
    mat = Matrix.Translation(center) @ Euler([math.radians(a) for a in rot_deg]).to_matrix().to_4x4() @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    verts = ret["verts"]
    if bevel > 0.0:
        edges = list({e for v in verts for e in v.link_edges})
        bmesh.ops.bevel(bm, geom=edges, offset=bevel, segments=2, affect="EDGES", clamp_overlap=True)
    return verts


def _bm_cyl(bm: bmesh.types.BMesh, r1: float, r2: float, depth: float, center: tuple[float, float, float], rot_deg: tuple[float, float, float] = (0, 0, 0), segs: int = 12) -> list:
    mat = Matrix.Translation(center) @ Euler([math.radians(a) for a in rot_deg]).to_matrix().to_4x4()
    ret = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r1, radius2=r2, depth=depth, matrix=mat)
    return ret["verts"]


def _bm_sphere(bm: bmesh.types.BMesh, radius: float, scale: tuple[float, float, float], center: tuple[float, float, float], segs: int = 14, rings: int = 10, rot_deg: tuple[float, float, float] = (0, 0, 0)) -> list:
    mat = Matrix.Translation(center) @ Euler([math.radians(a) for a in rot_deg]).to_matrix().to_4x4() @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    ret = bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=radius, matrix=mat)
    return ret["verts"]


def add_pasgt_helmet_and_gasmask(
    parts: list[bpy.types.Object],
    rig: bpy.types.Object,
    helmet_mat: bpy.types.Material,
    armor_mat: bpy.types.Material,
    visor_mat: bpy.types.Material,
    heavy: bool = False,
) -> None:
    # 1. PASGT helmet dome + side ear flares + front rim brow
    bm = bmesh.new()
    s = 1.12 if heavy else 1.0
    _bm_sphere(bm, 0.128 * s, (1.02, 1.14, 1.02), (0.0, -0.004, 1.715), segs=18, rings=12)
    # Trim lower half & sculpt classic PASGT ear flare skirt
    to_del = [f for f in bm.faces if f.calc_center_median().z < 1.665]
    bmesh.ops.delete(bm, geom=to_del, context="FACES")
    for v in bm.verts:
        if v.co.z < 1.705:
            # Slight flared ear rim on sides & rear nape
            if abs(v.co.x) > 0.085 or v.co.y > 0.05:
                v.co.x *= 1.09
                v.co.y *= 1.08
                v.co.z -= 0.032
            elif v.co.y < -0.08:
                # Front brow brim
                v.co.y -= 0.018
                v.co.z -= 0.006
    bm.normal_update()
    # Thicken helmet shell cleanly
    helmet_obj = make_rigid_part("PASGT_Helmet", bm, helmet_mat, "DEF-head", rig)
    sol = helmet_obj.modifiers.new("Sol", "SOLIDIFY")
    sol.thickness = 0.012 if not heavy else 0.018
    bpy.context.view_layer.objects.active = helmet_obj
    bpy.ops.object.modifier_apply(modifier="Sol")
    parts.append(helmet_obj)

    # 2. Tactical Gasmask / Respirator housing + twin filter canisters
    bm_m = bmesh.new()
    # Lower face snout / mask body
    _bm_box(bm_m, (0.125 * s, 0.115 * s, 0.115 * s), (0.0, -0.095, 1.612), rot_deg=(12, 0, 0), bevel=0.022)
    # Front voice emitter grille
    _bm_cyl(bm_m, 0.028 * s, 0.025 * s, 0.035, (0.0, -0.155, 1.590), rot_deg=(84, 0, 0), segs=12)
    # Twin side NBC filter canisters
    for sgn in (-1.0, 1.0):
        _bm_cyl(bm_m, 0.036 * s, 0.036 * s, 0.052, (sgn * 0.078 * s, -0.115, 1.592), rot_deg=(82, 0, sgn * -38), segs=12)
    # Heavy jaw guard & NVG brow mount
    if heavy:
        _bm_box(bm_m, (0.165, 0.110, 0.055), (0.0, -0.100, 1.548), rot_deg=(8, 0, 0), bevel=0.012)
    _bm_box(bm_m, (0.048, 0.040, 0.036), (0.0, -0.145 * s, 1.725), bevel=0.006)
    parts.append(make_rigid_part("GasmaskBody", bm_m, armor_mat, "DEF-head", rig))

    # 3. Dark smoked polycarbonate tactical visor
    bm_v = bmesh.new()
    _bm_sphere(bm_v, 0.112 * s, (1.04, 1.06, 0.56 if heavy else 0.44), (0.0, -0.056, 1.662), segs=16, rings=8)
    del_v = [f for f in bm_v.faces if f.calc_center_median().y > -0.065]
    bmesh.ops.delete(bm_v, geom=del_v, context="FACES")
    parts.append(make_rigid_part("TacticalVisor", bm_v, visor_mat, "DEF-head", rig))


def add_molle_vest_and_gear(
    parts: list[bpy.types.Object],
    rig: bpy.types.Object,
    armor_mat: bpy.types.Material,
    accent_mat: bpy.types.Material,
    heavy: bool = False,
    commander: bool = False,
) -> None:
    # Chest plate carrier + back plate + shoulder straps
    bm = bmesh.new()
    w = 1.16 if heavy else 1.0
    # Front plate
    _bm_box(bm, (0.31 * w, 0.075 * w, 0.36), (0.0, -0.118, 1.245), rot_deg=(-4, 0, 0), bevel=0.016)
    # Back plate
    _bm_box(bm, (0.31 * w, 0.070 * w, 0.38), (0.0, 0.132, 1.255), rot_deg=(4, 0, 0), bevel=0.016)
    # Side cummerbund straps
    for sgn in (-1.0, 1.0):
        _bm_box(bm, (0.055, 0.24, 0.18), (sgn * 0.165 * w, 0.010, 1.155), bevel=0.012)
        # Shoulder straps
        _bm_box(bm, (0.070, 0.23, 0.045), (sgn * 0.115 * w, 0.010, 1.445), bevel=0.010)
    # 4 front M4 mag pouches
    for idx in range(4):
        px = -0.105 + idx * 0.070
        _bm_box(bm, (0.058, 0.050, 0.135), (px, -0.166 * w, 1.155), bevel=0.008)
    # Admin chest pouch
    _bm_box(bm, (0.16, 0.042, 0.085), (0.0, -0.160 * w, 1.335), bevel=0.008)
    # Tactical waist belt + rear utility pouches
    _bm_box(bm, (0.37 * w, 0.27 * w, 0.068), (0.0, 0.010, 1.005), bevel=0.014)
    for sgn in (-1.0, 1.0):
        _bm_box(bm, (0.075, 0.075, 0.11), (sgn * 0.16 * w, 0.08, 0.99), bevel=0.010)
    if heavy:
        # EOD armored neck gorget collar + groin flap
        _bm_cyl(bm, 0.155, 0.135, 0.10, (0.0, 0.005, 1.485), segs=16)
        _bm_box(bm, (0.20, 0.055, 0.16), (0.0, -0.135, 0.935), rot_deg=(8, 0, 0), bevel=0.012)
    parts.append(make_rigid_part("MOLLE_Vest", bm, armor_mat, "DEF-spine.002", rig))

    # Shoulder armor pads + Blackwatch crimson shoulder insignia patch
    for side, sgn in (("L", 1.0), ("R", -1.0)):
        bm_p = bmesh.new()
        pw = 1.28 if heavy else 1.0
        _bm_box(bm_p, (0.16 * pw, 0.16 * pw, 0.11 * pw), (sgn * 0.265, 0.055, 1.472), rot_deg=(0, sgn * 18, 0), bevel=0.022)
        if heavy:
            # Extra lower deltoid armor plate & forearm bracer
            _bm_box(bm_p, (0.14, 0.145, 0.095), (sgn * 0.365, 0.060, 1.452), rot_deg=(0, sgn * 8, 0), bevel=0.016)
        parts.append(make_rigid_part(f"ShoulderPad_{side}", bm_p, armor_mat, f"DEF-upper_arm.{side}", rig))

        # Matte Blackwatch crimson insignia patch on upper arm
        bm_a = bmesh.new()
        _bm_box(bm_a, (0.065, 0.092, 0.024), (sgn * 0.295, 0.058, 1.525 if heavy else 1.512), rot_deg=(0, sgn * 12, 0), bevel=0.004)
        parts.append(make_rigid_part(f"Patch_{side}", bm_a, accent_mat, f"DEF-upper_arm.{side}", rig))

        if heavy:
            bm_fb = bmesh.new()
            _bm_cyl(bm_fb, 0.068, 0.058, 0.20, (sgn * 0.59, 0.065, 1.440), rot_deg=(0, 90, 0), segs=12)
            parts.append(make_rigid_part(f"ForearmBracer_{side}", bm_fb, armor_mat, f"DEF-forearm.{side}", rig))

        # Sculpted tactical knee pads
        bm_k = bmesh.new()
        _bm_box(bm_k, (0.105 * (1.15 if heavy else 1.0), 0.065, 0.135 * (1.2 if heavy else 1.0)), (sgn * 0.092, -0.052, 0.525), bevel=0.020)
        if heavy:
            _bm_box(bm_k, (0.115, 0.055, 0.26), (sgn * 0.092, -0.055, 0.320), bevel=0.016)
        parts.append(make_rigid_part(f"KneePad_{side}", bm_k, armor_mat, f"DEF-shin.{side}", rig))

    # Drop-leg holster on right thigh
    bm_h = bmesh.new()
    _bm_box(bm_h, (0.065, 0.095, 0.16), (-0.175, 0.005, 0.74), bevel=0.012)
    parts.append(make_rigid_part("ThighHolster", bm_h, armor_mat, "DEF-thigh.R", rig))

    # Commander PRC-117 comms backpack + tall whip radio antenna + handset
    if commander:
        bm_c = bmesh.new()
        _bm_box(bm_c, (0.27, 0.145, 0.35), (0.0, 0.215, 1.29), bevel=0.018)
        _bm_box(bm_c, (0.22, 0.055, 0.14), (0.0, 0.295, 1.24), bevel=0.010)
        # Tall whip antenna rising 0.65m above left shoulder (distinct HVT silhouette!)
        _bm_cyl(bm_c, 0.012, 0.010, 0.08, (0.105, 0.225, 1.495), segs=8)
        _bm_cyl(bm_c, 0.006, 0.003, 0.66, (0.105, 0.235, 1.840), rot_deg=(-4, 0, 0), segs=8)
        # Secondary short GPS stub antenna on right
        _bm_cyl(bm_c, 0.010, 0.007, 0.18, (-0.095, 0.225, 1.545), segs=8)
        # Shoulder mic clipped to left chest strap
        _bm_box(bm_c, (0.045, 0.040, 0.075), (0.120, -0.145, 1.405), bevel=0.008)
        parts.append(make_rigid_part("CommsBackpack", bm_c, armor_mat, "DEF-spine.002", rig))


def add_commander_beret_and_shades(
    parts: list[bpy.types.Object],
    rig: bpy.types.Object,
    beret_mat: bpy.types.Material,
    visor_mat: bpy.types.Material,
    metal_mat: bpy.types.Material,
) -> None:
    # Tilted military crimson-maroon officer beret
    bm = bmesh.new()
    _bm_sphere(bm, 0.118, (1.12, 1.18, 0.56), (0.022, 0.002, 1.758), segs=18, rings=10, rot_deg=(6, -18, 0))
    # Headband rim
    _bm_cyl(bm, 0.104, 0.104, 0.026, (0.0, -0.004, 1.724), rot_deg=(6, -6, 0), segs=18)
    parts.append(make_rigid_part("OfficerBeret", bm, beret_mat, "DEF-head", rig))

    # Metallic beret crest flash + tactical headset boom
    bm_m = bmesh.new()
    _bm_box(bm_m, (0.026, 0.014, 0.032), (-0.052, -0.106, 1.745), rot_deg=(0, 0, 18), bevel=0.003)
    _bm_cyl(bm_m, 0.026, 0.026, 0.024, (0.088, 0.002, 1.662), rot_deg=(0, 90, 0), segs=10)
    _bm_cyl(bm_m, 0.005, 0.005, 0.11, (0.062, -0.065, 1.622), rot_deg=(68, 0, 38), segs=6)
    parts.append(make_rigid_part("OfficerHeadset", bm_m, metal_mat, "DEF-head", rig))

    # Dark tactical sunglasses
    bm_s = bmesh.new()
    _bm_box(bm_s, (0.140, 0.032, 0.038), (0.0, -0.098, 1.678), bevel=0.008)
    parts.append(make_rigid_part("OfficerShades", bm_s, visor_mat, "DEF-head", rig))


def add_hair_cap(
    parts: list[bpy.types.Object],
    body: bpy.types.Object,
    rig: bpy.types.Object,
    hair_mat: bpy.types.Material,
    style: str = "short",
) -> None:
    if style == "beanie":
        bm = bmesh.new()
        _bm_sphere(bm, 0.124, (1.04, 1.12, 1.06), (0.0, 0.010, 1.732), segs=16, rings=10)
        to_del = [f for f in bm.faces if f.calc_center_median().z < 1.685]
        bmesh.ops.delete(bm, geom=to_del, context="FACES")
        parts.append(make_rigid_part("KnitBeanie", bm, hair_mat, "DEF-head", rig))
        return

    # Extract scalp hair cleanly from upper head + add styled volume/ponytail
    hair = extract_garment_shell(
        body,
        f"Hair_{style}",
        lambda c: c.z > 1.695 or (c.z > 1.61 and c.y > 0.015),
        hair_mat,
        inflate=0.015 if style == "short" else 0.022,
        solidify=0.0,
        smooth_iters=2,
        uv_scale_box=0.25,
    )
    parts.append(hair)

    if style == "bob":
        bm = bmesh.new()
        # Back shoulder-length bob mass
        _bm_sphere(bm, 0.122, (1.08, 0.96, 1.28), (0.0, 0.032, 1.635), segs=14, rings=10)
        to_del = [f for f in bm.faces if f.calc_center_median().y < -0.025]
        bmesh.ops.delete(bm, geom=to_del, context="FACES")
        parts.append(make_rigid_part("HairBobBack", bm, hair_mat, "DEF-head", rig))
    elif style == "ponytail":
        bm = bmesh.new()
        _bm_cyl(bm, 0.044, 0.022, 0.24, (0.0, 0.125, 1.605), rot_deg=(24, 0, 0), segs=10)
        parts.append(make_rigid_part("HairPonytail", bm, hair_mat, "DEF-head", rig))


# ---------------------------------------------------------------------------
# 5. Finalization & GLB Export (Canonical 53-Bone UAL Rig, Scale on Root)
# ---------------------------------------------------------------------------
def finalize_and_export_character(
    rig: bpy.types.Object,
    mesh_parts: list[bpy.types.Object],
    target_height: float,
    out_path: Path,
    mesh_name: str = "CharacterMesh",
    post_decimate_max_tris: int = 7800,
) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    # Join all mesh parts cleanly into single multi-material skinned mesh
    bpy.ops.object.select_all(action="DESELECT")
    valid = [p for p in mesh_parts if p is not None and p.type == "MESH" and len(p.data.polygons) > 0]
    for p in valid:
        p.select_set(True)
    bpy.context.view_layer.objects.active = valid[0]
    if len(valid) > 1:
        bpy.ops.object.join()
    merged = bpy.context.view_layer.objects.active
    merged.name = mesh_name

    # Ensure every single vertex has valid normalized bone weights
    for b in rig.data.bones:
        if b.name not in merged.vertex_groups:
            merged.vertex_groups.new(name=b.name)
    hip_idx = merged.vertex_groups["DEF-hips"].index
    for v in merged.data.vertices:
        if len(v.groups) == 0:
            merged.vertex_groups[hip_idx].add([v.index], 1.0, "REPLACE")

    # Normalize & limit to 4 weights per vertex (glTF / Godot 4 skinning best practice!)
    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.context.view_layer.objects.active = merged
    bpy.ops.object.vertex_group_limit_total(group_select_mode="ALL", limit=4)
    bpy.ops.object.vertex_group_normalize_all(group_select_mode="ALL", lock_active=False)

    # Enforce tri budget if slightly over
    cur_tris = sum(len(p.vertices) - 2 for p in merged.data.polygons)
    if cur_tris > post_decimate_max_tris:
        dec = merged.modifiers.new("BudgetDec", "DECIMATE")
        dec.ratio = (post_decimate_max_tris * 0.94) / float(cur_tris)
        bpy.ops.object.modifier_apply(modifier="BudgetDec")

    # Re-snap lowest vertex cleanly to Z=0.0 before parenting to Rig
    z_min = min(v.co.z for v in merged.data.vertices)
    if abs(z_min) > 0.0005:
        for v in merged.data.vertices:
            v.co.z -= z_min
        merged.data.update()

    # Validate mesh topology cleanly (prevents glTF exporter warnings on OGA meshes)
    merged.data.validate(clean_customdata=True)

    # Bind to canonical untouched 53-bone Rig!
    merged.modifiers.clear()
    arm_mod = merged.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = rig
    merged.parent = rig

    # Achieve exact world target height relative to canonical head/body height
    # (never shrink body because of tall radio antenna or dorsal spikes!)
    body_z_max = max(
        (v.co.z for v in merged.data.vertices if abs(v.co.x) < 0.14 and abs(v.co.y) < 0.14 and v.co.z < 2.02),
        default=CANONICAL_HEIGHT,
    )
    root_scale = target_height / max(body_z_max, 0.5)
    rig.scale = (root_scale, root_scale, root_scale)
    bpy.context.view_layer.update()

    # Remove any stray non-rig/non-merged objects
    for obj in list(bpy.data.objects):
        if obj not in (rig, merged):
            bpy.data.objects.remove(obj, do_unlink=True)

    bpy.ops.file.pack_all()
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="JPEG",
        export_image_quality=86,
        export_skins=True,
        export_all_influences=False,
        export_def_bones=False,
        export_animations=False,
    )
    final_tris = sum(len(p.vertices) - 2 for p in merged.data.polygons)
    print(f"[BUILT] {out_path.relative_to(ROOT)} | tris={final_tris} | target_h={target_height:.2f}m | root_scale={root_scale:.4f}")


# ---------------------------------------------------------------------------
# 6. Individual Character Builders (All 11 Deliverables)
# ---------------------------------------------------------------------------
def build_blackwatch_variant(tex: dict, variant: str) -> Path:
    rig, canon = reset_scene_with_ual_rig()
    heavy = variant == "heavy"
    commander = variant == "commander"
    body = _load_and_tpose_blender_human(rig, canon, gender="male", decimate_ratio=0.18)

    # Bulk up Heavy silhouette slightly in torso/limbs
    if heavy:
        for v in body.data.vertices:
            if 0.45 < v.co.z < 1.56:
                v.co.x *= 1.07
                v.co.y = (v.co.y - 0.015) * 1.09 + 0.015
        body.data.update()

    mat_bdu = make_pbr_mat("BW_BDU", tex["bw_bdu"], roughness=0.82, normal_strength=0.65, uv_scale=3.0)
    mat_armor = make_pbr_mat("BW_Armor", tex["bw_armor"], metallic=0.14, roughness=0.62, normal_strength=0.70, uv_scale=2.5)
    mat_helmet = make_pbr_mat("BW_Helmet", tex["bw_helmet"], metallic=0.18, roughness=0.52, normal_strength=0.55, uv_scale=2.5)
    mat_visor = make_pbr_mat("BW_Visor", None, base_color=(0.04, 0.055, 0.065, 1.0), metallic=0.45, roughness=0.14)
    mat_accent = make_pbr_mat("BW_Accent", tex["bw_accent"], roughness=0.84, normal_strength=0.50, uv_scale=3.0)
    mat_boots = make_pbr_mat("BW_Boots", tex["civ_boots"], metallic=0.06, roughness=0.64, normal_strength=0.70, uv_scale=2.5)
    mat_skin = make_pbr_mat("BW_Skin", tex["civ_skin_light"], roughness=0.64, normal_strength=0.35, uv_scale=2.0)
    mat_metal = make_pbr_mat("BW_Metal", tex["bw_gunmetal"], metallic=0.72, roughness=0.38, normal_strength=0.55, uv_scale=2.0)

    body.data.materials.clear()
    body.data.materials.append(mat_skin)

    parts: list[bpy.types.Object] = []

    # Tactical BDU jacket (Commander gets longer tactical officer field coat skirt!)
    bdu_top = extract_garment_shell(
        body,
        "BDU_Top",
        lambda c: (0.98 < c.z < 1.56 and abs(c.x) < 0.72),
        mat_bdu,
        inflate=0.016 if not heavy else 0.022,
        skirt_z_min=0.74 if commander else 0.90,
        skirt_flare=0.045 if commander else 0.015,
        collar_z_boost=0.024,
        smooth_iters=2,
    )
    parts.append(bdu_top)

    # Tactical cargo trousers (tucked cleanly inside boots down to z=0.14)
    bdu_pants = extract_garment_shell(
        body,
        "BDU_Pants",
        lambda c: (0.14 < c.z < 1.04 and abs(c.x) < 0.30),
        mat_bdu,
        inflate=0.015 if not heavy else 0.019,
        smooth_iters=2,
    )
    parts.append(bdu_pants)

    # Heavy tactical combat boots (inflated over tucked trouser cuffs, zero ankle peek-through)
    boots = extract_garment_shell(
        body,
        "CombatBoots",
        lambda c: c.z <= 0.245,
        mat_boots,
        inflate=0.023,
        smooth_iters=1,
    )
    parts.append(boots)

    # Tactical gloves on hands
    gloves = extract_garment_shell(
        body,
        "TacticalGloves",
        lambda c: abs(c.x) >= 0.70,
        mat_armor,
        inflate=0.008,
        smooth_iters=1,
    )
    parts.append(gloves)

    # Rigid armor, pouches, pads, helmet/gasmask or commander beret/comms
    add_molle_vest_and_gear(parts, rig, mat_armor, mat_accent, heavy=heavy, commander=commander)
    if commander:
        add_commander_beret_and_shades(parts, rig, mat_accent, mat_visor, mat_metal)
        # Keep only face/neck visible under commander beret & BDU
        cull_hidden_body_faces(body, lambda c: c.z > 1.50 and abs(c.x) < 0.16)
    else:
        add_pasgt_helmet_and_gasmask(parts, rig, mat_helmet, mat_armor, mat_visor, heavy=heavy)
        # Keep balaclava/neck under helmet/mask (re-material body to dark charcoal balaclava)
        body.data.materials[0] = mat_armor
        cull_hidden_body_faces(body, lambda c: c.z > 1.50 and abs(c.x) < 0.16)

    parts.insert(0, body)

    heights = {"trooper": 1.82, "commander": 1.84, "heavy": 1.90}
    out_path = OUT_ROOT / "blackwatch" / f"blackwatch_{variant}.glb"
    finalize_and_export_character(rig, parts, target_height=heights[variant], out_path=out_path, mesh_name=f"Blackwatch_{variant.title()}", post_decimate_max_tris=7600)
    return out_path


def build_blackwatch_rifle(tex: dict) -> Path:
    """Remodels Poly Haven CC0 bolt_action_rifle_7_62 into a Blackwatch M4A1 tactical carbine.
    Grip origin is at (0, 0, 0); barrel points forward along -Z in Godot (+Y in Blender)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    rifle_gltf = CACHE_DIR / "polyhaven" / "bolt_action_rifle_7_62" / "bolt_action_rifle_7_62_1k.gltf"
    bpy.ops.import_scene.gltf(filepath=str(rifle_gltf))

    # Keep receiver/barrel/trigger from CC0 photogrammetry rifle (exclude vintage bolt handle & wrap)
    src_meshes = [
        o for o in bpy.data.objects
        if o.type == "MESH"
        and not any(skip in o.name.lower() for skip in ("bullet", "wrap", "_bolt_a", "_bolt_b", "scope"))
    ]
    bpy.ops.object.select_all(action="DESELECT")
    for o in src_meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = src_meshes[0]
    if len(src_meshes) > 1:
        bpy.ops.object.join()
    base = bpy.context.view_layer.objects.active
    base.name = "BlackwatchM4A1"
    for o in list(bpy.data.objects):
        if o != base:
            bpy.data.objects.remove(o, do_unlink=True)

    # Apply transforms & decimate cleanly to ~1,800 tris
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    dec = base.modifiers.new("Dec", "DECIMATE")
    dec.ratio = 0.22
    bpy.ops.object.modifier_apply(modifier="Dec")

    # Inspect orientation: original bolt_action_rifle_7_62 runs along X (-0.635 butt .. +0.596 muzzle)
    # Rotate +90 deg around Z so muzzle points +Y (exports to -Z forward in Godot!), scale to compact 0.84m M4A1 carbine
    bm = bmesh.new()
    bm.from_mesh(base.data)
    rot_m = Euler((0.0, 0.0, math.pi * 0.5)).to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=rot_m, verts=bm.verts)
    # Trim vintage wooden buttstock tail & compress to modern M4A1 barrel/receiver core
    to_del = [f for f in bm.faces if f.calc_center_median().y < -0.22]
    bmesh.ops.delete(bm, geom=to_del, context="FACES")
    for v in bm.verts:
        v.co.y = (v.co.y + 0.14) * 0.78
        v.co.z += 0.068
        v.co.x *= 1.15
    bm.to_mesh(base.data)
    bm.free()
    base.data.update()

    mat_metal = make_pbr_mat("M4_Gunmetal", tex["bw_gunmetal"], metallic=0.76, roughness=0.34, normal_strength=0.65, uv_scale=3.0)
    mat_poly = make_pbr_mat("M4_Polymer", tex["bw_polymer"], metallic=0.08, roughness=0.62, normal_strength=0.55, uv_scale=3.0)
    mat_lens = make_pbr_mat("M4_OpticLens", None, base_color=(0.05, 0.08, 0.07, 1.0), metallic=0.50, roughness=0.10)

    base.data.materials.clear()
    base.data.materials.append(mat_metal)
    _set_smooth_and_uv(base, cube_size=0.25)

    # Add sculpted M4A1 tactical chassis (quad-rail handguard, flat-top receiver, curved 30rd mag seated cleanly in magwell, grip at origin, crane stock)
    bm_m = bmesh.new()
    # Flat-top upper/lower receiver housing + flared magwell
    _bm_box(bm_m, (0.044, 0.22, 0.076), (0.0, 0.095, 0.076), bevel=0.006)
    _bm_box(bm_m, (0.036, 0.076, 0.042), (0.0, 0.145, 0.032), bevel=0.005)
    # Picatinny top rail teeth
    for i in range(10):
        _bm_box(bm_m, (0.026, 0.012, 0.008), (0.0, 0.02 + i * 0.036, 0.120), bevel=0.001)
    # Quad-rail tactical handguard
    _bm_box(bm_m, (0.052, 0.22, 0.056), (0.0, 0.310, 0.082), bevel=0.008)
    # Heavy barrel + front A-post sight + birdcage flash hider
    _bm_cyl(bm_m, 0.011, 0.011, 0.18, (0.0, 0.485, 0.084), rot_deg=(90, 0, 0), segs=10)
    _bm_box(bm_m, (0.016, 0.028, 0.052), (0.0, 0.455, 0.114), bevel=0.003)
    _bm_cyl(bm_m, 0.015, 0.014, 0.055, (0.0, 0.585, 0.084), rot_deg=(90, 0, 0), segs=10)
    # Curved 30-round STANAG magazine seated flush into magwell
    _bm_box(bm_m, (0.026, 0.064, 0.115), (0.0, 0.145, -0.025), rot_deg=(9, 0, 0), bevel=0.005)
    _bm_box(bm_m, (0.026, 0.062, 0.100), (0.0, 0.166, -0.105), rot_deg=(20, 0, 0), bevel=0.005)
    # Compact ACOG tactical optic body
    _bm_cyl(bm_m, 0.021, 0.018, 0.135, (0.0, 0.095, 0.150), rot_deg=(90, 0, 0), segs=12)
    _bm_box(bm_m, (0.030, 0.075, 0.028), (0.0, 0.095, 0.128), bevel=0.004)
    # Buffer tube
    _bm_cyl(bm_m, 0.016, 0.016, 0.18, (0.0, -0.095, 0.084), rot_deg=(90, 0, 0), segs=10)

    mesh_m = bpy.data.meshes.new("M4_MetalParts")
    bm_m.normal_update()
    bm_m.to_mesh(mesh_m)
    bm_m.free()
    obj_m = bpy.data.objects.new("M4_MetalParts", mesh_m)
    bpy.context.collection.objects.link(obj_m)
    obj_m.data.materials.append(mat_metal)
    _set_smooth_and_uv(obj_m, cube_size=0.22)

    # Polymer pistol grip (centered at origin 0,0,0 for hand attachment), vertical foregrip, collapsible crane stock
    bm_p = bmesh.new()
    _bm_box(bm_p, (0.034, 0.048, 0.115), (0.0, 0.000, -0.002), rot_deg=(-22, 0, 0), bevel=0.008)
    _bm_cyl(bm_p, 0.016, 0.014, 0.105, (0.0, 0.305, 0.008), segs=10)
    # Collapsible M4 buttstock
    _bm_box(bm_p, (0.044, 0.145, 0.125), (0.0, -0.185, 0.056), rot_deg=(8, 0, 0), bevel=0.010)
    _bm_box(bm_p, (0.048, 0.024, 0.135), (0.0, -0.252, 0.050), bevel=0.006)
    mesh_p = bpy.data.meshes.new("M4_PolyParts")
    bm_p.normal_update()
    bm_p.to_mesh(mesh_p)
    bm_p.free()
    obj_p = bpy.data.objects.new("M4_PolyParts", mesh_p)
    bpy.context.collection.objects.link(obj_p)
    obj_p.data.materials.append(mat_poly)
    _set_smooth_and_uv(obj_p, cube_size=0.22)

    # Optic dark lenses
    bm_l = bmesh.new()
    _bm_cyl(bm_l, 0.017, 0.017, 0.008, (0.0, 0.163, 0.148), rot_deg=(90, 0, 0), segs=12)
    mesh_l = bpy.data.meshes.new("M4_Lens")
    bm_l.normal_update()
    bm_l.to_mesh(mesh_l)
    bm_l.free()
    obj_l = bpy.data.objects.new("M4_Lens", mesh_l)
    bpy.context.collection.objects.link(obj_l)
    obj_l.data.materials.append(mat_lens)
    _set_smooth_and_uv(obj_l, cube_size=0.10)

    bpy.ops.object.select_all(action="DESELECT")
    for o in (base, obj_m, obj_p, obj_l):
        o.select_set(True)
    bpy.context.view_layer.objects.active = base
    bpy.ops.object.join()

    out_path = OUT_ROOT / "blackwatch" / "blackwatch_rifle.glb"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.file.pack_all()
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        export_yup=True,
        export_materials="EXPORT",
        export_image_format="JPEG",
        export_image_quality=86,
        export_animations=False,
    )
    tris = sum(len(p.vertices) - 2 for p in base.data.polygons)
    print(f"[BUILT] {out_path.relative_to(ROOT)} | tris={tris} | M4A1 tactical carbine (grip at origin, barrel -Z)")
    return out_path


def build_hunter_brawler(tex: dict) -> Path:
    """Sculpts the ~2.65m Prototype Hunter mutant from Blender CC0 realistic male + AmbientCG Ground093A.
    Matches docs/references/alex_mercer_rooftop_whip.jpg silhouette: massive hunched traps/shoulders,
    hypertrophied clawed forearms, ridged split-brow head, raw sinew dark-flesh & dorsal obsidian chitin."""
    rig, canon = reset_scene_with_ual_rig()
    body = _load_and_tpose_blender_human(rig, canon, gender="male", decimate_ratio=0.36)

    mat_flesh = make_pbr_mat("Hunter_SinewFlesh", tex["hunter_flesh"], metallic=0.05, roughness=0.44, normal_strength=1.15, uv_scale=2.8)
    mat_chitin = make_pbr_mat("Hunter_DorsalChitin", tex["hunter_carapace"], metallic=0.22, roughness=0.24, normal_strength=0.95, uv_scale=2.4)
    body.data.materials.clear()
    body.data.materials.append(mat_flesh)

    # Load AmbientCG Ground093A displacement map for organic sinew surface ripples
    disp_path = CACHE_DIR / "ambientcg" / "Ground093A" / "Ground093A_1K-JPG_Displacement.jpg"
    disp_arr = _load_gray(disp_path, 256)

    # Sculpt signature Prototype Hunter anatomy while keeping joint pivots aligned to canonical UAL bones!
    bm = bmesh.new()
    bm.from_mesh(body.data)
    bm.normal_update()

    for v in bm.verts:
        x, y, z = v.co.x, v.co.y, v.co.z
        ax = abs(x)
        # 1. Massive sloping trapezius & hulking hunched upper torso (Z in 1.05..1.60)
        if 0.95 < z < 1.65 and ax < 0.34:
            t = max(0.0, 1.0 - abs(z - 1.36) / 0.34)
            v.co.x *= 1.0 + 0.34 * t
            # Broad thick gorilla chest & arched dorsal hump
            v.co.y = (y - 0.015) * (1.0 + 0.38 * t) + 0.015
            if y > 0.02 and z > 1.24:
                # Dorsal muscle hump rising toward head
                v.co.z += 0.095 * t * min(1.0, (y - 0.02) / 0.12)
                v.co.y += 0.055 * t
            elif y < -0.02:
                # Forward-jutting sinewy ribcage/pectorals
                v.co.y -= 0.045 * t

        # 2. Iconic Hunter thick hooded brow & split jaw maw (broad brutal silhouette matching rooftop_whip.jpg, no pointy cone!)
        if z >= 1.50 and ax < 0.24:
            ht = min(1.0, (z - 1.50) / 0.28)
            # Massive sloping gorilla traps engulfing the neck
            if z < 1.68:
                v.co.x *= 1.52
                v.co.y = (v.co.y - 0.01) * 1.42 + 0.01
            # Hunched forward jut + broad thick muscular cranial brow
            v.co.y -= 0.056 * ht
            if z > 1.72:
                v.co.z = 1.72 + (z - 1.72) * 1.12  # thick heavy crown, not a pointy spike
                v.co.x *= 1.06
            # Vertical split brow ridge & sunken jaw maw
            if 1.56 < z < 1.72 and y < -0.055 and ax < 0.052:
                v.co.y += 0.036 * (1.0 - ax / 0.052)

        # 3. Enormous hypertrophied forearms & battering-ram clawed fists (smooth deltoid transition, zero armpit step!)
        if ax > 0.17 and 1.18 < z < 1.68:
            # Smooth Hermite ramp from ax=0.17..0.34 so deltoid seamlessly blends into massive forearms
            rt = min(1.0, max(0.0, (ax - 0.17) / 0.17))
            smooth_ramp = rt * rt * (3.0 - 2.0 * rt)
            arm_t = min(1.0, max(0.0, (ax - 0.22) / 0.56))
            dy = v.co.y - 0.065
            dz = v.co.z - 1.441
            bulk = 1.0 + smooth_ramp * (0.30 + 0.58 * arm_t)
            v.co.y = 0.065 + dy * bulk
            v.co.z = 1.441 + dz * bulk
            if ax > 0.70:
                v.co.x = math.copysign(0.70 + (ax - 0.70) * 1.48, x)

        # 4. Powerful hunched thighs, thick calves & splayed brutal feet
        if z < 0.96:
            lt = max(0.0, 1.0 - z / 0.96)
            # Expand around each leg centerline (x = +/-0.09)
            leg_cx = math.copysign(0.092, x)
            leg_scale = 1.24 if z > 0.14 else 1.36
            v.co.x = leg_cx + (x - leg_cx) * leg_scale
            v.co.y = (y - 0.01) * (1.20 + 0.16 * lt) + 0.01

        # 5. Organic gnarled sinew micro-displacement sampled from AmbientCG Ground093A
        ui = int((v.co.x * 1.8 + v.co.z * 1.4) * 128) % 256
        vi = int((v.co.y * 1.8 + v.co.z * 1.9) * 128) % 256
        d_val = (float(disp_arr[vi, ui]) - 0.5) * 0.022
        v.co += v.normal * d_val

    bm.normal_update()
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()
    _set_smooth_and_uv(body, cube_size=0.45)

    parts: list[bpy.types.Object] = [body]

    # 6. Jagged wet-obsidian dorsal chitin spine ridges & shoulder/forearm bone spurs
    bm_sp = bmesh.new()
    # Twin rows of curved dorsal spikes along upper spine & shoulder blades
    spine_specs = [
        (0.0, 0.175, 1.56, 0.036, 0.19, (68, 0, 0)),
        (0.0, 0.195, 1.44, 0.042, 0.22, (74, 0, 0)),
        (0.0, 0.185, 1.32, 0.036, 0.17, (78, 0, 0)),
        (0.0, 0.165, 1.20, 0.028, 0.13, (82, 0, 0)),
    ]
    for sx, sy, sz, rad, ln, rot in spine_specs:
        _bm_cyl(bm_sp, rad, 0.004, ln, (sx, sy + ln * 0.35, sz + ln * 0.18), rot_deg=rot, segs=7)
    for sgn in (-1.0, 1.0):
        for off_y, off_z, rad, ln, tilt in (
            (0.145, 1.55, 0.034, 0.17, 26),
            (0.165, 1.43, 0.038, 0.19, 32),
            (0.155, 1.31, 0.030, 0.14, 36),
        ):
            _bm_cyl(bm_sp, rad, 0.004, ln, (sgn * 0.125, off_y + ln * 0.25, off_z + ln * 0.20), rot_deg=(62, sgn * -tilt, 0), segs=7)
    parts.append(make_rigid_part("Hunter_DorsalSpines", bm_sp, mat_chitin, "DEF-spine.003", rig))

    # Forearm chitin ridge spurs & massive hand claws on both arms
    for side, sgn in (("L", 1.0), ("R", -1.0)):
        bm_fa = bmesh.new()
        for fx, fz, rad, ln in (
            (0.54, 1.515, 0.028, 0.15),
            (0.64, 1.518, 0.032, 0.17),
            (0.72, 1.510, 0.024, 0.13),
        ):
            _bm_cyl(bm_fa, rad, 0.004, ln, (sgn * fx, 0.115, fz), rot_deg=(28, sgn * -44, 0), segs=7)
        parts.append(make_rigid_part(f"Hunter_ArmSpurs_{side}", bm_fa, mat_chitin, f"DEF-forearm.{side}", rig))

        bm_cl = bmesh.new()
        for ci, (cy_off, cz_off, clen) in enumerate((
            (-0.042, 0.015, 0.165),
            (-0.014, 0.024, 0.195),
            (0.016, 0.018, 0.185),
            (0.044, 0.004, 0.155),
        )):
            _bm_cyl(
                bm_cl,
                0.016,
                0.002,
                clen,
                (sgn * (0.94 + clen * 0.35), 0.065 + cy_off, 1.430 + cz_off),
                rot_deg=(0, sgn * 96, sgn * (ci - 1.5) * 6),
                segs=6,
            )
        parts.append(make_rigid_part(f"Hunter_Claws_{side}", bm_cl, mat_chitin, f"DEF-hand.{side}", rig))

    out_path = OUT_ROOT / "hunter" / "hunter_brawler.glb"
    finalize_and_export_character(rig, parts, target_height=2.65, out_path=out_path, mesh_name="HunterBrawler", post_decimate_max_tris=9600)
    return out_path


def build_walker_civilian(tex: dict) -> Path:
    rig, canon = reset_scene_with_ual_rig()
    body = _load_and_tpose_blender_human(rig, canon, gender="male", decimate_ratio=0.22)

    # Subtle gaunt hunched viral deformation
    for v in body.data.vertices:
        # Slight gaunt cheek/rib thinning + subtle asymmetric shoulder droop
        if 1.05 < v.co.z < 1.55 and abs(v.co.x) < 0.24:
            v.co.x *= 0.94
        if v.co.z > 1.38:
            t = min(1.0, (v.co.z - 1.38) / 0.40)
            v.co.y -= 0.032 * t  # hunched neck/head forward
        if v.co.x > 0.12 and v.co.z > 1.25:
            v.co.z -= 0.018  # asymmetric slack left shoulder
    body.data.update()

    mat_skin = make_pbr_mat("Walker_InfectedSkin", tex["walker_skin"], roughness=0.58, normal_strength=0.90, uv_scale=2.6)
    mat_coat = make_pbr_mat("Walker_TornCoat", tex["walker_coat"], roughness=0.84, normal_strength=0.75, uv_scale=3.0)
    mat_jeans = make_pbr_mat("Walker_TornJeans", tex["walker_jeans"], roughness=0.84, normal_strength=0.70, uv_scale=3.0)
    mat_boots = make_pbr_mat("Walker_Shoes", tex["civ_boots"], roughness=0.74, normal_strength=0.65, uv_scale=2.5)
    mat_hair = make_pbr_mat("Walker_Hair", tex["civ_hair_dark"], roughness=0.82)

    body.data.materials.clear()
    body.data.materials.append(mat_skin)

    # Torn jacket (missing right sleeve below elbow & jagged lower hem so infected skin shows through!)
    coat = extract_garment_shell(
        body,
        "Walker_TornJacket",
        lambda c: (
            (0.95 + 0.05 * math.sin(c.x * 24.0 + c.y * 18.0)) < c.z < 1.52
            and c.x > -0.44  # right sleeve ripped off at elbow
            and c.x < 0.64   # left sleeve tattered above wrist
        ),
        mat_coat,
        inflate=0.014,
        skirt_z_min=0.84,
        skirt_flare=0.025,
        smooth_iters=1,
    )

    # Tattered bloodstained jeans (one leg torn mid-calf)
    jeans = extract_garment_shell(
        body,
        "Walker_TornJeans",
        lambda c: (
            (0.28 if c.x > 0 else 0.18) + 0.04 * math.cos(c.y * 22.0) < c.z < 1.03
            and abs(c.x) < 0.30
        ),
        mat_jeans,
        inflate=0.013,
        smooth_iters=1,
    )

    shoes = extract_garment_shell(body, "Walker_Shoes", lambda c: c.z <= 0.145, mat_boots, inflate=0.011, smooth_iters=1)

    parts = [body, coat, jeans, shoes]
    add_hair_cap(parts, body, rig, mat_hair, style="short")

    # Cull only fully covered core torso/upper thighs so exposed infected forearms/neck/calf remain visible!
    cull_hidden_body_faces(
        body,
        lambda c: (
            c.z > 1.46
            or abs(c.x) > 0.40
            or (0.12 < c.z < 0.34)
            or (c.z > 1.05 and c.y < -0.07 and abs(c.x) < 0.06)
        ),
    )

    out_path = OUT_ROOT / "walker" / "walker_civilian.glb"
    finalize_and_export_character(rig, parts, target_height=1.76, out_path=out_path, mesh_name="WalkerCivilian", post_decimate_max_tris=6800)
    return out_path


def build_walker_hazmat(tex: dict) -> Path:
    """Remodels OpenGameArt CC0 `hazmat.blend` into a gritty Prototype infected quarantine hazmat walker,
    cleanly re-posed into canonical UAL T-pose and rigged to the exact 53-joint `DEF-*` armature."""
    rig, canon = reset_scene_with_ual_rig()

    # Extract OGA hazmat.blend packed texture into cache & grime-grade it with PIL/numpy!
    hz_blend = CACHE_DIR / "oga" / "hazmat.blend"
    with bpy.data.libraries.load(str(hz_blend), link=False) as (_, dt):
        dt.objects = ["hazmat"]
    hz = dt.objects[0]
    bpy.context.collection.objects.link(hz)
    hz.modifiers.clear()
    hz.parent = None
    hz.matrix_world = Matrix.Identity(4)
    hz.name = "HazmatBody"

    # Extract packed gasmask_zombie.png + Plastic009_1K_NormalGL.png from OGA blend and weather/desaturate for Prototype
    hz_alb_path = TEX_CACHE / "oga_hazmat_weathered_alb.jpg"
    hz_nrm_path = TEX_CACHE / "oga_hazmat_nrm.jpg"
    hz_rgh_path = tex["hazmat_suit"]["roughness"]
    extracted_alb = None
    extracted_nrm = None
    for img in list(bpy.data.images):
        if "gasmask_zombie" in img.name.lower():
            raw_p = TEX_CACHE / "oga_raw_hazmat_alb.png"
            img.filepath_raw = str(raw_p)
            img.file_format = "PNG"
            img.save()
            extracted_alb = raw_p
        elif "plastic009" in img.name.lower():
            raw_n = TEX_CACHE / "oga_raw_hazmat_nrm.png"
            img.filepath_raw = str(raw_n)
            img.file_format = "PNG"
            img.save()
            extracted_nrm = raw_n

    if extracted_alb and extracted_alb.exists():
        # Heavily weather & desaturate OGA hazmat suit into Prototype's grimy olive-ochre biohazard aesthetic
        orig = _load_rgb(extracted_alb, 512)
        mud = _load_rgb(CACHE_DIR / "polyhaven" / "textures" / "brown_mud_02" / "albedo.jpg", 512)
        grime = _fbm_2d(512, seed=404, octaves=4)
        blood = _fbm_2d(512, seed=505, octaves=5)
        gray = (0.299 * orig[..., 0] + 0.587 * orig[..., 1] + 0.114 * orig[..., 2])[..., None]
        desat = orig * 0.52 + gray * 0.48
        weathered = desat * np.array([0.74, 0.70, 0.52], dtype=np.float32)
        mask = np.clip((grime - 0.28) * 1.9, 0.0, 0.62)[..., None]
        final_alb = weathered * (1.0 - mask) + mud * 0.40 * mask
        bmask = np.clip((blood - 0.64) * 3.0, 0.0, 0.55)[..., None]
        final_alb = np.clip(final_alb * (1.0 - bmask) + np.array([0.16, 0.04, 0.035], dtype=np.float32) * bmask, 0.0, 1.0)
        _save_rgb(final_alb, hz_alb_path)
    else:
        hz_alb_path = tex["hazmat_suit"]["albedo"]

    if extracted_nrm and extracted_nrm.exists():
        _save_rgb(_load_rgb(extracted_nrm, 512), hz_nrm_path)
    else:
        hz_nrm_path = tex["hazmat_suit"]["normal"]

    # Normalize OGA hazmat mesh to canonical UAL height (1.8292m), X=0 centered, Z_min=0
    pts = np.array([list(v.co) for v in hz.data.vertices], dtype=np.float32)
    cx = float((pts[:, 0].min() + pts[:, 0].max()) * 0.5)
    zmin = float(pts[:, 2].min())
    h = float(pts[:, 2].max() - zmin)
    s = CANONICAL_HEIGHT / h
    for v in hz.data.vertices:
        v.co = Vector(((v.co.x - cx) * s, v.co.y * s + 0.015, (v.co.z - zmin) * s))
    hz.data.update()

    # Subdivide once cleanly (1,074 -> ~4,300 tris!) so silhouette is smooth & meets 4k-8k budget
    sub = hz.modifiers.new("Subsurf", "SUBSURF")
    sub.levels = 1
    sub.render_levels = 1
    bpy.context.view_layer.objects.active = hz
    bpy.ops.object.modifier_apply(modifier="Subsurf")

    # FitRig A-pose -> T-pose transfer specifically matched to OGA hazmat landmarks
    fit_rig = rig.copy()
    fit_rig.data = rig.data.copy()
    fit_rig.name = "FitRig"
    bpy.context.collection.objects.link(fit_rig)

    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.mode_set(mode="EDIT")
    for side, sgn in (("L", 1.0), ("R", -1.0)):
        ua = fit_rig.data.edit_bones[f"DEF-upper_arm.{side}"]
        ua_old = (ua.tail - ua.head).normalized()
        ua_new = (Vector((sgn * 0.364, 0.035, 1.181)) - ua.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-upper_arm.{side}", ua.head.copy(), ua_old.rotation_difference(ua_new).to_matrix())

        fa = fit_rig.data.edit_bones[f"DEF-forearm.{side}"]
        fa_old = (fa.tail - fa.head).normalized()
        fa_new = (Vector((sgn * 0.510, -0.015, 0.954)) - fa.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-forearm.{side}", fa.head.copy(), fa_old.rotation_difference(fa_new).to_matrix())

        th = fit_rig.data.edit_bones[f"DEF-thigh.{side}"]
        th_old = (th.tail - th.head).normalized()
        th_new = (Vector((sgn * 0.112, 0.045, 0.511)) - th.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-thigh.{side}", th.head.copy(), th_old.rotation_difference(th_new).to_matrix())

        sh = fit_rig.data.edit_bones[f"DEF-shin.{side}"]
        sh_old = (sh.tail - sh.head).normalized()
        sh_new = (Vector((sgn * 0.135, 0.055, 0.111)) - sh.head).normalized()
        _rotate_edit_subtree(fit_rig.data, f"DEF-shin.{side}", sh.head.copy(), sh_old.rotation_difference(sh_new).to_matrix())
    bpy.ops.object.mode_set(mode="OBJECT")

    bpy.ops.object.select_all(action="DESELECT")
    hz.select_set(True)
    fit_rig.select_set(True)
    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    for mod in hz.modifiers:
        if mod.type == "ARMATURE":
            mod.use_deform_preserve_volume = True

    bpy.ops.object.mode_set(mode="POSE")

    def align_rec(bname: str) -> None:
        pb = fit_rig.pose.bones[bname]
        c_head, c_tail = canon[bname]
        c_dir = (c_tail - c_head).normalized()
        bpy.context.view_layer.update()
        cur_m = pb.matrix.copy()
        cur_head = cur_m.translation.copy()
        cur_tail = cur_m @ Vector((0.0, pb.bone.length, 0.0))
        cur_dir = (cur_tail - cur_head).normalized()
        if any(k in bname for k in ("upper_arm", "forearm", "hand", "thigh", "shin", "foot", "toe")):
            q_diff = cur_dir.rotation_difference(c_dir)
            new_rot = q_diff.to_matrix().to_4x4() @ cur_m.to_3x3().to_4x4()
            pb.matrix = Matrix.Translation(cur_head) @ new_rot
        for ch in pb.children:
            align_rec(ch.name)

    for pb in fit_rig.pose.bones:
        if pb.parent is None:
            align_rec(pb.name)

    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.context.view_layer.update()

    bpy.ops.object.select_all(action="DESELECT")
    hz.select_set(True)
    bpy.context.view_layer.objects.active = hz
    bpy.ops.object.modifier_apply(modifier="Armature")
    hz.parent = None
    bpy.data.objects.remove(fit_rig, do_unlink=True)

    # Preserve original UV layout of hazmat.blend! Apply our weathered CC0 PBR material
    mat_hz = make_pbr_mat(
        "Walker_HazmatSuit",
        {"albedo": hz_alb_path, "normal": hz_nrm_path, "roughness": hz_rgh_path},
        roughness=0.58,
        normal_strength=0.80,
        uv_scale=1.0,
    )
    mat_tank = make_pbr_mat("Hazmat_AirTank", tex["bw_helmet"], metallic=0.35, roughness=0.48, normal_strength=0.60, uv_scale=2.0)
    mat_visor = make_pbr_mat("Hazmat_CrackedVisor", None, base_color=(0.07, 0.08, 0.07, 1.0), metallic=0.30, roughness=0.22)
    mat_lesion = make_pbr_mat("Hazmat_ExposedFlesh", tex["hunter_flesh"], roughness=0.50, normal_strength=0.85, uv_scale=3.0)

    hz.data.materials.clear()
    hz.data.materials.append(mat_hz)
    for p in hz.data.polygons:
        p.use_smooth = True

    parts = [hz]

    # Add sculpted biohazard SCBA oxygen tank snugly on back + corrugated hose + cracked visor & filter
    bm_t = bmesh.new()
    _bm_cyl(bm_t, 0.068, 0.068, 0.40, (0.0, 0.182, 1.25), segs=14)
    _bm_sphere(bm_t, 0.068, (1.0, 1.0, 0.85), (0.0, 0.182, 1.45), segs=12, rings=8)
    _bm_box(bm_t, (0.19, 0.048, 0.34), (0.0, 0.130, 1.26), bevel=0.012)
    # Corrugated breathing hose looping over right shoulder
    for i in range(7):
        ang = i / 6.0 * math.pi
        hx = -0.090 - math.sin(ang) * 0.025
        hy = 0.175 - math.cos(ang) * 0.14
        hz_z = 1.46 + math.sin(ang) * 0.08
        _bm_sphere(bm_t, 0.016, (1.0, 1.0, 1.0), (hx, hy, hz_z), segs=8, rings=6)
    parts.append(make_rigid_part("Hazmat_SCBA", bm_t, mat_tank, "DEF-spine.002", rig))

    # Cracked dark biohazard visor rim & front respirator filter seated cleanly to actual head surface
    head_front_y = min((v.co.y for v in hz.data.vertices if 1.60 < v.co.z < 1.72 and abs(v.co.x) < 0.08), default=-0.12)
    bm_v = bmesh.new()
    _bm_box(bm_v, (0.128, 0.026, 0.072), (0.0, head_front_y - 0.004, 1.662), bevel=0.010)
    parts.append(make_rigid_part("Hazmat_Visor", bm_v, mat_visor, "DEF-head", rig))

    bm_f = bmesh.new()
    _bm_cyl(bm_f, 0.036, 0.032, 0.044, (0.0, head_front_y - 0.028, 1.585), rot_deg=(78, 0, 0), segs=12)
    parts.append(make_rigid_part("Hazmat_Filter", bm_f, mat_tank, "DEF-head", rig))

    # Flush organic chest tear lesion tucked right against suit chest (zero floating protrusion)
    chest_front_y = min((v.co.y for v in hz.data.vertices if 1.24 < v.co.z < 1.38 and abs(v.co.x - 0.05) < 0.05), default=-0.10)
    bm_l = bmesh.new()
    _bm_box(bm_l, (0.095, 0.014, 0.068), (0.055, chest_front_y + 0.004, 1.31), rot_deg=(0, 14, -14), bevel=0.005)
    parts.append(make_rigid_part("Hazmat_TearLesion", bm_l, mat_lesion, "DEF-spine.003", rig))

    out_path = OUT_ROOT / "walker" / "walker_hazmat.glb"
    finalize_and_export_character(rig, parts, target_height=1.82, out_path=out_path, mesh_name="WalkerHazmat", post_decimate_max_tris=6800)
    return out_path


def build_civilian_variant(tex: dict, variant: str) -> Path:
    rig, canon = reset_scene_with_ual_rig()
    is_female = variant.startswith("f")
    body = _load_and_tpose_blender_human(rig, canon, gender="female" if is_female else "male", decimate_ratio=0.20)

    skin_map = {
        "m1": "civ_skin_light",
        "m2": "civ_skin_tan",
        "f1": "civ_skin_fair",
        "f2": "civ_skin_med",
    }
    mat_skin = make_pbr_mat(f"Civ_Skin_{variant}", tex[skin_map[variant]], roughness=0.62, normal_strength=0.30, uv_scale=2.0)
    mat_boots = make_pbr_mat(f"Civ_Shoes_{variant}", tex["civ_boots"], roughness=0.62, normal_strength=0.55, uv_scale=2.5)
    mat_hair = make_pbr_mat(f"Civ_Hair_{variant}", tex["civ_hair_dark" if variant in ("m1", "f2") else "civ_hair_brown"], roughness=0.72, normal_strength=0.45, uv_scale=2.5)

    body.data.materials.clear()
    body.data.materials.append(mat_skin)
    parts: list[bpy.types.Object] = [body]

    if variant == "m1":
        # Male Commuter: Tailored charcoal wool overcoat + crisp collared shirt & dark tie + sculpted coat lapels + dark slacks
        mat_coat = make_pbr_mat("CivM1_Overcoat", tex["civ_overcoat"], roughness=0.82, normal_strength=0.60, uv_scale=3.0)
        mat_shirt = make_pbr_mat("CivM1_Shirt", tex["civ_shirt"], roughness=0.80, normal_strength=0.45, uv_scale=3.0)
        mat_slacks = make_pbr_mat("CivM1_Slacks", tex["civ_slacks"], roughness=0.80, normal_strength=0.55, uv_scale=3.0)
        mat_tie = make_pbr_mat("CivM1_Tie", tex["bw_accent"], roughness=0.72, normal_strength=0.40, uv_scale=3.0)

        coat = extract_garment_shell(
            body, "M1_Overcoat",
            lambda c: (1.02 < c.z < 1.54 and abs(c.x) < 0.72),
            mat_coat, inflate=0.017, skirt_z_min=0.70, skirt_flare=0.048, collar_z_boost=0.032, smooth_iters=2,
        )
        # Clean tailored V-neck shirt insert + dark tie + symmetric coat lapels (zero jagged face cutouts!)
        bm_sh = bmesh.new()
        _bm_box(bm_sh, (0.092, 0.040, 0.22), (0.0, -0.106, 1.415), rot_deg=(-12, 0, 0), bevel=0.008)
        parts.append(make_rigid_part("M1_ShirtFront", bm_sh, mat_shirt, "DEF-spine.003", rig))
        bm_ti = bmesh.new()
        _bm_box(bm_ti, (0.024, 0.016, 0.19), (0.0, -0.128, 1.402), rot_deg=(-12, 0, 0), bevel=0.004)
        parts.append(make_rigid_part("M1_Tie", bm_ti, mat_tie, "DEF-spine.003", rig))
        bm_lp = bmesh.new()
        for sgn in (-1.0, 1.0):
            _bm_box(bm_lp, (0.048, 0.026, 0.24), (sgn * 0.068, -0.118, 1.405), rot_deg=(-10, sgn * -14, sgn * 16), bevel=0.006)
        parts.append(make_rigid_part("M1_Lapels", bm_lp, mat_coat, "DEF-spine.003", rig))

        slacks = extract_garment_shell(body, "M1_Slacks", lambda c: 0.11 < c.z < 1.04 and abs(c.x) < 0.30, mat_slacks, inflate=0.014, smooth_iters=2)
        shoes = extract_garment_shell(body, "M1_Shoes", lambda c: c.z <= 0.175, mat_boots, inflate=0.020, smooth_iters=1)
        parts.extend([coat, slacks, shoes])
        add_hair_cap(parts, body, rig, mat_hair, style="short")
        cull_hidden_body_faces(body, lambda c: c.z > 1.50 or abs(c.x) > 0.70)
        target_h = 1.80

    elif variant == "m2":
        # Male Worker: Muted navy hoodie + rugged olive utility vest + worn denim jeans + work boots + knit beanie
        mat_hoodie = make_pbr_mat("CivM2_Hoodie", tex["civ_hoodie"], roughness=0.84, normal_strength=0.60, uv_scale=3.0)
        mat_vest = make_pbr_mat("CivM2_Vest", tex["civ_vest"], roughness=0.76, normal_strength=0.65, uv_scale=2.8)
        mat_denim = make_pbr_mat("CivM2_Denim", tex["civ_denim"], roughness=0.82, normal_strength=0.65, uv_scale=3.2)

        hoodie = extract_garment_shell(body, "M2_Hoodie", lambda c: 0.96 < c.z < 1.54 and abs(c.x) < 0.72, mat_hoodie, inflate=0.015, skirt_z_min=0.89, collar_z_boost=0.025, smooth_iters=2)
        vest = extract_garment_shell(body, "M2_UtilityVest", lambda c: 0.99 < c.z < 1.50 and abs(c.x) < 0.23, mat_vest, inflate=0.024, smooth_iters=2)
        jeans = extract_garment_shell(body, "M2_Denim", lambda c: 0.13 < c.z < 1.02 and abs(c.x) < 0.30, mat_denim, inflate=0.015, smooth_iters=2)
        boots = extract_garment_shell(body, "M2_Boots", lambda c: c.z <= 0.225, mat_boots, inflate=0.022, smooth_iters=1)
        parts.extend([hoodie, vest, jeans, boots])
        # Lowered hood collar resting behind neck
        bm_hd = bmesh.new()
        _bm_sphere(bm_hd, 0.115, (1.18, 0.85, 0.52), (0.0, 0.085, 1.515), segs=14, rings=8)
        parts.append(make_rigid_part("M2_DownHood", bm_hd, mat_hoodie, "DEF-spine.003", rig))
        add_hair_cap(parts, body, rig, mat_hoodie, style="beanie")
        cull_hidden_body_faces(body, lambda c: c.z > 1.50 or abs(c.x) > 0.70)
        target_h = 1.78

    elif variant == "f1":
        # Female Trench Coat + Denim Jeans + Ankle Boots + Bob Hair
        mat_trench = make_pbr_mat("CivF1_Trench", tex["civ_trench"], roughness=0.78, normal_strength=0.58, uv_scale=3.0)
        mat_denim = make_pbr_mat("CivF1_Denim", tex["civ_denim"], roughness=0.82, normal_strength=0.65, uv_scale=3.2)

        trench = extract_garment_shell(
            body, "F1_TrenchCoat",
            lambda c: 1.00 < c.z < 1.53 and abs(c.x) < 0.71,
            mat_trench, inflate=0.021, skirt_z_min=0.62, skirt_flare=0.105, collar_z_boost=0.030, smooth_iters=2,
        )
        jeans = extract_garment_shell(body, "F1_Jeans", lambda c: 0.13 < c.z < 0.80 and abs(c.x) < 0.28, mat_denim, inflate=0.011, smooth_iters=2)
        boots = extract_garment_shell(body, "F1_Boots", lambda c: c.z <= 0.20, mat_boots, inflate=0.019, smooth_iters=1)
        # Wrap continuous trench coat waist belt snugly around actual trench coat contour at Z=1.08
        belt_pts = [v.co for v in trench.data.vertices if 1.04 < v.co.z < 1.12]
        bx_r = max((abs(p.x) for p in belt_pts), default=0.17) + 0.014
        by_min = min((p.y for p in belt_pts), default=-0.13) - 0.014
        by_max = max((p.y for p in belt_pts), default=0.14) + 0.014
        by_c = 0.5 * (by_min + by_max)
        by_r = 0.5 * (by_max - by_min)
        bm_b = bmesh.new()
        mat_belt = Matrix.Translation((0.0, by_c, 1.08)) @ Matrix.Diagonal((bx_r, by_r, 0.048, 1.0))
        bmesh.ops.create_cone(bm_b, cap_ends=True, cap_tris=False, segments=22, radius1=1.0, radius2=1.0, depth=1.0, matrix=mat_belt)
        _bm_box(bm_b, (0.042, 0.018, 0.056), (0.0, by_min - 0.004, 1.08), bevel=0.004)
        belt = make_rigid_part("F1_Belt", bm_b, mat_boots, "DEF-spine.001", rig)
        parts.extend([trench, jeans, boots, belt])
        add_hair_cap(parts, body, rig, mat_hair, style="bob")
        cull_hidden_body_faces(body, lambda c: c.z > 1.49 or abs(c.x) > 0.69)
        target_h = 1.68

    else:
        # f2: Female Urban Jacket + Tailored Lapels + Ribbed Sweater + Dark Slacks + Scarf + Ponytail
        mat_jkt = make_pbr_mat("CivF2_Jacket", tex["civ_jacket_f"], roughness=0.68, normal_strength=0.62, uv_scale=3.0)
        mat_sw = make_pbr_mat("CivF2_Sweater", tex["civ_sweater"], roughness=0.86, normal_strength=0.55, uv_scale=3.2)
        mat_sl = make_pbr_mat("CivF2_Slacks", tex["civ_slacks"], roughness=0.80, normal_strength=0.55, uv_scale=3.0)

        jacket = extract_garment_shell(
            body, "F2_Jacket",
            lambda c: (1.02 < c.z < 1.53 and abs(c.x) < 0.71),
            mat_jkt, inflate=0.018, skirt_z_min=0.88, skirt_flare=0.052, collar_z_boost=0.020, smooth_iters=2,
        )
        # Clean symmetric front sweater panel + jacket lapels (no ragged face cutout)
        bm_sw = bmesh.new()
        _bm_box(bm_sw, (0.088, 0.042, 0.25), (0.0, -0.104, 1.355), rot_deg=(-8, 0, 0), bevel=0.010)
        parts.append(make_rigid_part("F2_SweaterPanel", bm_sw, mat_sw, "DEF-spine.003", rig))
        bm_lp = bmesh.new()
        for sgn in (-1.0, 1.0):
            _bm_box(bm_lp, (0.042, 0.024, 0.24), (sgn * 0.062, -0.114, 1.365), rot_deg=(-8, sgn * -12, sgn * 14), bevel=0.006)
        parts.append(make_rigid_part("F2_Lapels", bm_lp, mat_jkt, "DEF-spine.003", rig))

        slacks = extract_garment_shell(body, "F2_Slacks", lambda c: 0.10 < c.z < 0.94 and abs(c.x) < 0.28, mat_sl, inflate=0.012, smooth_iters=2)
        shoes = extract_garment_shell(body, "F2_Shoes", lambda c: c.z <= 0.16, mat_boots, inflate=0.018, smooth_iters=1)
        # Neck scarf
        bm_sc = bmesh.new()
        _bm_cyl(bm_sc, 0.095, 0.105, 0.068, (0.0, 0.002, 1.532), segs=16)
        scarf = make_rigid_part("F2_Scarf", bm_sc, mat_sw, "DEF-neck", rig)
        parts.extend([jacket, slacks, shoes, scarf])
        add_hair_cap(parts, body, rig, mat_hair, style="ponytail")
        cull_hidden_body_faces(body, lambda c: c.z > 1.49 or abs(c.x) > 0.69)
        target_h = 1.66

    out_path = OUT_ROOT / "civilian" / f"civilian_{variant}.glb"
    finalize_and_export_character(rig, parts, target_height=target_h, out_path=out_path, mesh_name=f"Civilian_{variant.upper()}", post_decimate_max_tris=7000)
    return out_path


# ---------------------------------------------------------------------------
# 7. GLB Validator & Visual Contact Sheet Renderer
# ---------------------------------------------------------------------------
def inspect_glb(glb_path: Path, expected_bones: list[str] | None) -> dict:
    raw = glb_path.read_bytes()
    assert raw[:4] == b"glTF", f"Invalid GLB header: {glb_path}"
    json_len, json_type = struct.unpack("<II", raw[12:20])
    assert json_type == 0x4E4F534A
    g = json.loads(raw[20 : 20 + json_len].decode("utf-8"))

    # Triangle count
    tris = 0
    accessors = g.get("accessors", [])
    for m in g.get("meshes", []):
        for p in m.get("primitives", []):
            if "indices" in p:
                tris += accessors[p["indices"]]["count"] // 3
            elif "POSITION" in p.get("attributes", {}):
                tris += accessors[p["attributes"]["POSITION"]]["count"] // 3

    # Check bones
    nodes = g.get("nodes", [])
    skins = g.get("skins", [])
    joints = [nodes[j].get("name", "") for j in skins[0]["joints"]] if skins else []
    bones_ok = True
    if expected_bones is not None:
        bones_ok = set(expected_bones) == set(joints) and len(joints) == len(expected_bones)

    # Check zero collision nodes
    bad_nodes = [
        n.get("name", "")
        for n in nodes
        if any(k in n.get("name", "").lower() for k in ("-col", "collider", "collision", "staticbody", "rigidbody"))
    ]

    # Check zero emission & packed images
    max_emissive = 0.0
    for mat in g.get("materials", []):
        ef = mat.get("emissiveFactor", [0.0, 0.0, 0.0])
        max_emissive = max(max_emissive, max(float(x) for x in ef))
        if "emissiveTexture" in mat:
            max_emissive = max(max_emissive, 1.0)
    images = g.get("images", [])
    packed_imgs = sum(1 for im in images if "bufferView" in im)
    external_imgs = sum(1 for im in images if "uri" in im)

    # Measure exact world bounding box of visible scene mesh objects ONLY (exclude Blender custom bone shape Icosphere!)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(glb_path))
    mins = Vector((1e9, 1e9, 1e9))
    maxs = Vector((-1e9, -1e9, -1e9))
    for obj in bpy.context.scene.objects:
        if obj.type == "MESH" and obj.name != "Icosphere":
            for c in obj.bound_box:
                wc = obj.matrix_world @ Vector(c)
                mins.x, mins.y, mins.z = min(mins.x, wc.x), min(mins.y, wc.y), min(mins.z, wc.z)
                maxs.x, maxs.y, maxs.z = max(maxs.x, wc.x), max(maxs.y, wc.y), max(maxs.z, wc.z)
    # In Blender Z-up, height is Z; in Godot Y-up, Blender Z == Godot Y!
    size = maxs - mins

    return {
        "file": str(glb_path.relative_to(ROOT)),
        "kb": glb_path.stat().st_size // 1024,
        "tris": tris,
        "joints": len(joints),
        "bones_exact_match": bones_ok,
        "height_m": round(size.z, 3),
        "width_m": round(size.x, 3),
        "depth_m": round(size.y, 3),
        "ground_y_min": round(mins.z, 4),
        "materials": len(g.get("materials", [])),
        "packed_images": packed_imgs,
        "external_images": external_imgs,
        "max_emissive": max_emissive,
        "bad_collider_nodes": bad_nodes,
    }


def render_contact_sheet(glbs: list[Path], out_dir: Path) -> list[Path]:
    """Renders neutral overcast daylight front AND 3/4-back inspection sheets into scratch dir."""
    out_dir.mkdir(parents=True, exist_ok=True)
    out_sheets: list[Path] = []

    for view_tag, cam_mul in (("front", (0.42, -1.62, 0.10)), ("back", (-0.65, 1.55, 0.14))):
        thumbs: list[tuple[str, Path]] = []
        for glb in glbs:
            bpy.ops.wm.read_factory_settings(use_empty=True)
            bpy.ops.import_scene.gltf(filepath=str(glb))

            mins = Vector((1e9, 1e9, 1e9))
            maxs = Vector((-1e9, -1e9, -1e9))
            for obj in bpy.context.scene.objects:
                if obj.type == "MESH" and obj.name != "Icosphere":
                    for c in obj.bound_box:
                        wc = obj.matrix_world @ Vector(c)
                        mins.x, mins.y, mins.z = min(mins.x, wc.x), min(mins.y, wc.y), min(mins.z, wc.z)
                        maxs.x, maxs.y, maxs.z = max(maxs.x, wc.x), max(maxs.y, wc.y), max(maxs.z, wc.z)
            center = (mins + maxs) * 0.5
            span = max((maxs - mins).z, (maxs - mins).y, 0.8)

            world = bpy.data.worlds.new("Overcast")
            bpy.context.scene.world = world
            bg = world.node_tree.nodes.get("Background")
            if bg:
                bg.inputs["Color"].default_value = (0.38, 0.40, 0.43, 1.0)
                bg.inputs["Strength"].default_value = 1.15

            sun_d = bpy.data.lights.new("Sun", "SUN")
            sun_d.energy = 2.6
            sun = bpy.data.objects.new("Sun", sun_d)
            bpy.context.collection.objects.link(sun)
            sun.rotation_euler = (0.75, 0.18, 0.55 if view_tag == "front" else -2.5)

            cam_d = bpy.data.cameras.new("Cam")
            cam_d.lens = 50.0
            cam = bpy.data.objects.new("Cam", cam_d)
            bpy.context.collection.objects.link(cam)
            bpy.context.scene.camera = cam

            is_rifle = "rifle" in glb.name
            if is_rifle:
                sgn = 1.0 if view_tag == "front" else -1.0
                cam.location = center + Vector((sgn * span * 1.25, -span * 0.25, span * 0.18))
            else:
                cam.location = center + Vector((span * cam_mul[0], span * cam_mul[1], span * cam_mul[2]))
            direction = center - cam.location
            cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()

            bpy.context.scene.render.engine = "CYCLES"
            bpy.context.scene.cycles.device = "CPU"
            bpy.context.scene.cycles.samples = 10
            bpy.context.scene.render.resolution_x = 384
            bpy.context.scene.render.resolution_y = 384
            tp = out_dir / f"thumb_{view_tag}_{glb.stem}.png"
            bpy.context.scene.render.filepath = str(tp)
            bpy.ops.render.render(write_still=True)
            thumbs.append((f"{glb.stem} ({view_tag})", tp))

        cols, rows = 4, 3
        cell = 384
        sheet = Image.new("RGB", (cols * cell, rows * cell), (32, 34, 38))
        draw = ImageDraw.Draw(sheet)
        for idx, (label, tp) in enumerate(thumbs):
            r, c = divmod(idx, cols)
            im = Image.open(tp).convert("RGB")
            sheet.paste(im, (c * cell, r * cell))
            draw.rectangle([c * cell, r * cell, c * cell + 310, r * cell + 24], fill=(15, 16, 18))
            draw.text((c * cell + 8, r * cell + 5), label, fill=(235, 235, 235))
        sheet_path = out_dir / f"ws2_characters_{view_tag}_sheet.png"
        sheet.save(sheet_path)
        print(f"[SHEET] Saved visual inspection sheet: {sheet_path}")
        out_sheets.append(sheet_path)
    return out_sheets


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", type=str, default="", help="Comma-separated subset to build (e.g. hunter,trooper)")
    parser.add_argument("--render-sheet", type=str, default="", help="Optional output directory for preview contact sheet")
    args = parser.parse_args()

    ensure_cc0_sources()
    tex = build_pbr_texture_bank(size=512)

    all_tasks: list[tuple[str, callable]] = [
        ("trooper", lambda: build_blackwatch_variant(tex, "trooper")),
        ("commander", lambda: build_blackwatch_variant(tex, "commander")),
        ("heavy", lambda: build_blackwatch_variant(tex, "heavy")),
        ("rifle", lambda: build_blackwatch_rifle(tex)),
        ("hunter", lambda: build_hunter_brawler(tex)),
        ("walker_civilian", lambda: build_walker_civilian(tex)),
        ("walker_hazmat", lambda: build_walker_hazmat(tex)),
        ("civilian_m1", lambda: build_civilian_variant(tex, "m1")),
        ("civilian_m2", lambda: build_civilian_variant(tex, "m2")),
        ("civilian_f1", lambda: build_civilian_variant(tex, "f1")),
        ("civilian_f2", lambda: build_civilian_variant(tex, "f2")),
    ]
    filter_set = {s.strip() for s in args.only.split(",") if s.strip()}
    built: list[Path] = []
    for key, fn in all_tasks:
        if filter_set and key not in filter_set:
            continue
        built.append(fn())

    # Validate against exact UAL 53-bone schema
    ual_json = json.loads(UAL_GLTF.read_text())
    ual_nodes = ual_json["nodes"]
    ual_bones = [ual_nodes[j]["name"] for j in ual_json["skins"][0]["joints"]]

    print("\n=== WS2 CHARACTER GLB VALIDATION REPORT ===")
    all_ok = True
    for p in built:
        is_rifle = "rifle" in p.name
        rep = inspect_glb(p, None if is_rifle else ual_bones)
        tri_ok = (rep["tris"] <= 10000 and rep["tris"] >= (1500 if is_rifle else 3500))
        ok = (
            rep["bones_exact_match"]
            and rep["max_emissive"] == 0.0
            and rep["external_images"] == 0
            and rep["packed_images"] > 0
            and len(rep["bad_collider_nodes"]) == 0
            and tri_ok
            and (is_rifle or abs(rep["ground_y_min"]) < 0.03)
        )
        if not ok:
            all_ok = False
        status = "PASS" if ok else "WARN"
        print(
            f"[{status}] {rep['file']:56s} | {rep['kb']:4d}KB | tris={rep['tris']:5d} | "
            f"bones={rep['joints']:2d}({rep['bones_exact_match']}) | H={rep['height_m']:.2f}m Ymin={rep['ground_y_min']:+.3f} | "
            f"imgs={rep['packed_images']}p/{rep['external_images']}e | em={rep['max_emissive']}"
        )

    if args.render_sheet:
        render_contact_sheet(built, Path(args.render_sheet))

    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
