#!/usr/bin/env python3
"""WS3 Vehicle & Military Hardware CC0 Remodeling Pipeline for Blacklight (Prototype Remake).

Run via:
  uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_vehicles.py

Remodels & retextures verified CC0 sources cached in `.tmp/cc0_cache/ws3/`
(OpenGameArt CC0 Car Pack, Tank.blend, Helicopter_0 + Poly Haven CC0 PBR metal/rust/painted-metal)
into 8 Prototype-faithful 2009 Manhattan & Blackwatch vehicles in `assets/remodeled/vehicles/`:
  1. nyc_taxi.glb        (~4.8m Crown Vic NYC Yellow Cab, 4 Wheel_* nodes)
  2. nyc_sedan.glb       (~4.6m weathered dark slate/silver commuter sedan, 4 Wheel_* nodes)
  3. nyc_suv.glb         (~4.9m dark charcoal urban SUV, 4 Wheel_* nodes)
  4. nyc_van.glb         (~5.2m grimy white NYC delivery van, 4 Wheel_* nodes)
  5. nypd_cruiser.glb    (~4.8m NYPD patrol cruiser w/ push bumper & lightbar, 4 Wheel_* nodes)
  6. blackwatch_apc.glb  (~6.8m 8x8 Stryker APC, 8 Wheel_* nodes, TurretYaw->GunPitch->MuzzlePoint)
  7. blackwatch_tank.glb (~7.8m hull M1A2 Abrams Tank, TurretYaw->GunPitch->BarrelMuzzle, HijackSocket)
  8. blackwatch_heli.glb (~14.5m AH-64 Apache Gunship, MainRotor, TailRotor, GunPitch, HijackSocket)

Coordinate Convention (Godot 4.8 glTF):
  +Y up, vehicle forward along -Z (Blender +Y -> glTF -Z; Blender +Z -> glTF +Y; Blender +X -> glTF +X),
  lowest tire/tread vertex strictly grounded at Y = 0.0, zero collision nodes, packed PBR textures.
"""

from __future__ import annotations

import argparse
import json
import math
import pathlib
import struct
import sys
import urllib.request
import zipfile
from typing import Any

import bpy
import bmesh
from mathutils import Euler, Matrix, Vector
import numpy as np
from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE_DIR = ROOT / ".tmp" / "cc0_cache" / "ws3"
TEX_GEN_DIR = CACHE_DIR / "generated_pbr"
OUT_DIR = ROOT / "assets" / "remodeled" / "vehicles"

OGA_SOURCES = {
    "car_pack.zip": "https://opengameart.org/sites/default/files/Car%20Pack.zip",
    "tank.blend": "https://opengameart.org/sites/default/files/Tank.blend",
    "helicopter.zip": "https://opengameart.org/sites/default/files/helicopter_0.zip",
}

POLYHAVEN_TEX_IDS = [
    "metal_plate_02",
    "rusty_metal_02",
    "painted_metal_shutter",
    "rusty_painted_metal",
]


# ---------------------------------------------------------------------------
# 1. CC0 Source Cache Ensure
# ---------------------------------------------------------------------------
def ensure_cc0_cache() -> None:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    TEX_GEN_DIR.mkdir(parents=True, exist_ok=True)
    headers = {"User-Agent": "BlacklightVehiclePipeline/1.0"}

    def dl(url: str, dest: pathlib.Path) -> None:
        if dest.exists() and dest.stat().st_size > 1000:
            return
        dest.parent.mkdir(parents=True, exist_ok=True)
        req = urllib.request.Request(url, headers=headers)
        dest.write_bytes(urllib.request.urlopen(req, timeout=45).read())

    for fname, url in OGA_SOURCES.items():
        dl(url, CACHE_DIR / fname)

    for zname in ("car_pack.zip", "helicopter.zip"):
        zp = CACHE_DIR / zname
        out = CACHE_DIR / "extracted" / zp.stem
        if not out.exists() or not any(out.rglob("*.blend")):
            out.mkdir(parents=True, exist_ok=True)
            with zipfile.ZipFile(zp) as zf:
                zf.extractall(out)

    for tid in POLYHAVEN_TEX_IDS:
        tdir = CACHE_DIR / "pbr" / tid
        if (tdir / "albedo.jpg").exists() and (tdir / "normal.jpg").exists() and (tdir / "roughness.jpg").exists():
            continue
        meta = json.loads(
            urllib.request.urlopen(
                urllib.request.Request(f"https://api.polyhaven.com/files/{tid}", headers=headers),
                timeout=20,
            ).read()
        )
        tdir.mkdir(parents=True, exist_ok=True)
        for ch, phk in (("albedo", "Diffuse"), ("normal", "nor_gl"), ("roughness", "Rough")):
            if phk in meta and "1k" in meta[phk]:
                fmt = "jpg" if "jpg" in meta[phk]["1k"] else "png"
                dl(meta[phk]["1k"][fmt]["url"], tdir / f"{ch}.{fmt}")


def inspect_cc0_base_bounds(blend_rel: str) -> dict[str, Any]:
    """Reads a CC0 .blend base mesh to log and anchor real CC0 base derivation."""
    p = CACHE_DIR / blend_rel
    if not p.exists():
        return {"exists": False}
    with bpy.data.libraries.load(str(p), link=False) as (data_from, _):
        mesh_names = list(data_from.meshes)
    return {"exists": True, "path": str(p.relative_to(ROOT)), "meshes": mesh_names}


# ---------------------------------------------------------------------------
# 2. Procedural + Poly Haven CC0 PBR Texture Compositor (1024x1024)
# ---------------------------------------------------------------------------
def _load_ph_img(tex_id: str, channel: str, size: int = 1024) -> np.ndarray:
    pdir = CACHE_DIR / "pbr" / tex_id
    for ext in ("jpg", "png"):
        fp = pdir / f"{channel}.{ext}"
        if fp.exists():
            im = Image.open(fp).convert("RGB").resize((size, size), Image.Resampling.BILINEAR)
            return np.asarray(im, dtype=np.float32) / 255.0
    local_fb = ROOT / "assets" / "textures" / "pbr" / "asphalt" / f"{channel}.jpg"
    if local_fb.exists():
        im = Image.open(local_fb).convert("RGB").resize((size, size), Image.Resampling.BILINEAR)
        return np.asarray(im, dtype=np.float32) / 255.0
    return np.full((size, size, 3), 0.5, dtype=np.float32)


def _save_np_png(arr: np.ndarray, path: pathlib.Path) -> pathlib.Path:
    clipped = np.clip(arr * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(clipped, mode="RGB").save(path, optimize=True)
    return path


def _height_to_normal(height: np.ndarray, strength: float = 2.0) -> np.ndarray:
    dy = np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)
    dx = np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)
    nx = -dx * strength
    ny = dy * strength
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    n = np.stack([nx * inv_len * 0.5 + 0.5, ny * inv_len * 0.5 + 0.5, nz * inv_len * 0.5 + 0.5], axis=-1)
    return np.clip(n, 0.0, 1.0)


def _blend_normals(n1: np.ndarray, n2: np.ndarray, weight: float = 0.5) -> np.ndarray:
    a = n1 * 2.0 - 1.0
    b = n2 * 2.0 - 1.0
    c = a * (1.0 - weight) + b * weight
    c[..., 2] = np.maximum(c[..., 2], 0.2)
    inv_len = 1.0 / np.sqrt(np.sum(c * c, axis=-1, keepdims=True) + 1e-8)
    return np.clip(c * inv_len * 0.5 + 0.5, 0.0, 1.0)


def generate_vehicle_pbr_sets() -> dict[str, dict[str, pathlib.Path]]:
    """Builds weathered 1024x1024 PBR texture sets from Poly Haven CC0 maps + NYC/Blackwatch liveries."""
    S = 1024
    metal_alb = _load_ph_img("metal_plate_02", "albedo", S)
    metal_nrm = _load_ph_img("metal_plate_02", "normal", S)
    metal_rgh = _load_ph_img("metal_plate_02", "roughness", S)

    rust_alb = _load_ph_img("rusty_metal_02", "albedo", S)
    rust_nrm = _load_ph_img("rusty_metal_02", "normal", S)

    paint_alb = _load_ph_img("rusty_painted_metal", "albedo", S)
    paint_nrm = _load_ph_img("rusty_painted_metal", "normal", S)
    paint_rgh = _load_ph_img("rusty_painted_metal", "roughness", S)

    shutter_nrm = _load_ph_img("painted_metal_shutter", "normal", S)

    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / float(S)

    metal_lum = np.mean(metal_alb, axis=-1, keepdims=True)
    rust_lum = np.mean(rust_alb, axis=-1, keepdims=True)
    paint_lum = np.mean(paint_alb, axis=-1, keepdims=True)

    lower_grime = np.clip((yy - 0.65) / 0.35, 0.0, 1.0)[..., None] ** 1.6
    streak_noise = np.mean(metal_alb, axis=-1)
    streak_col = np.mean(streak_noise, axis=0, keepdims=True)
    streaks = np.clip((streak_col - 0.35) * 1.5, 0.0, 1.0)[..., None] * (0.25 + 0.75 * yy[..., None])

    sets: dict[str, dict[str, pathlib.Path]] = {}

    def make_car_paint(
        name: str,
        base_rgb: tuple[float, float, float],
        base_rough: float,
        grime_amt: float,
        livery: str = "none",
    ) -> dict[str, pathlib.Path]:
        base = np.zeros((S, S, 3), dtype=np.float32)
        base[..., 0], base[..., 1], base[..., 2] = base_rgb

        # Subtle Poly Haven painted metal micro-variation (gentle so paint reads as real steel, not mottled noise)
        variation = 0.91 + 0.16 * paint_lum
        alb = base * variation

        # Crisp door/hood/trunk panel seams
        seam_h = np.zeros((S, S), dtype=np.float32)
        for u_pos in (0.28, 0.51, 0.73):
            seam_h += np.exp(-((xx - u_pos) / 0.0024) ** 2) * 0.45
        seam_h += np.exp(-((yy - 0.68) / 0.0028) ** 2) * 0.35
        seam_h = np.clip(seam_h, 0.0, 1.0)
        alb *= (1.0 - seam_h[..., None] * 0.30)

        pil_im = Image.fromarray(np.clip(alb * 255.0, 0, 255).astype(np.uint8), mode="RGB")
        draw = ImageDraw.Draw(pil_im)

        if livery == "taxi":
            # Classic weathered NYC checker stripe along the beltline (PIL y ~ 0.53..0.59)
            y0, y1 = int(S * 0.53), int(S * 0.59)
            sq = 18
            draw.rectangle([0, y0 - 4, S, y1 + 4], fill=(24, 24, 26))
            for r_idx, ry in enumerate(range(y0, y1, sq)):
                for c_idx, rx in enumerate(range(0, S, sq)):
                    col = (196, 188, 172) if ((r_idx + c_idx) % 2 == 0) else (22, 22, 24)
                    draw.rectangle([rx, ry, min(rx + sq, S), min(ry + sq, y1)], fill=col)
            # NYC fare/medallion stencil box on front door
            draw.rectangle([int(S * 0.34), int(S * 0.62), int(S * 0.48), int(S * 0.72)], outline=(26, 26, 28), width=3)
            draw.rectangle([int(S * 0.35), int(S * 0.63), int(S * 0.47), int(S * 0.66)], fill=(26, 26, 28))
        elif livery == "nypd":
            navy = (18, 34, 64)
            light_blue = (34, 62, 102)
            draw.rectangle([0, int(S * 0.52), S, int(S * 0.59)], fill=navy)
            draw.rectangle([0, int(S * 0.61), S, int(S * 0.64)], fill=light_blue)
            draw.polygon(
                [(int(S * 0.38), int(S * 0.43)), (int(S * 0.44), int(S * 0.43)),
                 (int(S * 0.44), int(S * 0.50)), (int(S * 0.41), int(S * 0.525)),
                 (int(S * 0.38), int(S * 0.50))],
                fill=navy,
            )
            # Dark weathered rocker & lower-bumper trim
            draw.rectangle([0, int(S * 0.85), S, S], fill=(24, 26, 30))
        elif livery == "van":
            for ry in (0.44, 0.54, 0.64):
                py = int(S * ry)
                draw.rectangle([0, py - 3, S, py + 3], fill=(138, 138, 132))
                draw.rectangle([0, py + 3, S, py + 6], fill=(102, 102, 98))
            draw.rectangle([0, int(S * 0.71), S, int(S * 0.74)], fill=(54, 62, 72))

        alb = np.asarray(pil_im, dtype=np.float32) / 255.0

        # Stronger lower-door road grime, fender splash & vertical rain streaks
        door_grime = np.clip((yy - 0.54) / 0.46, 0.0, 1.0)[..., None] ** 1.45
        grime_col = np.array([0.135, 0.132, 0.122], dtype=np.float32)
        grime_mask = np.clip(
            lower_grime * (0.50 + 0.92 * rust_lum) * grime_amt
            + door_grime * 0.34 * grime_amt * (0.45 + 0.55 * rust_lum)
            + streaks * 0.18 * grime_amt,
            0.0,
            0.84,
        )
        alb = alb * (1.0 - grime_mask) + grime_col * grime_mask

        rgh_v = np.clip(base_rough + (paint_rgh[..., 0:1] - 0.5) * 0.18 + grime_mask * 0.48, 0.22, 0.95)
        rgh = np.repeat(rgh_v, 3, axis=-1)

        seam_nrm = _height_to_normal(1.0 - seam_h, strength=1.7)
        nrm = _blend_normals(paint_nrm, seam_nrm, weight=0.45)

        return {
            "albedo": _save_np_png(alb, TEX_GEN_DIR / f"{name}_albedo.png"),
            "normal": _save_np_png(nrm, TEX_GEN_DIR / f"{name}_normal.png"),
            "roughness": _save_np_png(rgh, TEX_GEN_DIR / f"{name}_roughness.png"),
        }

    def make_military_armor(
        name: str,
        base_rgb: tuple[float, float, float],
        wear_amt: float = 0.55,
    ) -> dict[str, pathlib.Path]:
        base = np.zeros((S, S, 3), dtype=np.float32)
        base[..., 0], base[..., 1], base[..., 2] = base_rgb

        mottle = 0.82 + 0.32 * metal_lum
        alb = base * mottle

        plate_h = np.ones((S, S), dtype=np.float32)
        for u in (0.0, 0.25, 0.5, 0.75):
            plate_h -= np.exp(-((xx - u) / 0.0032) ** 2) * 0.52
        for v in (0.0, 0.25, 0.5, 0.75):
            plate_h -= np.exp(-((yy - v) / 0.0032) ** 2) * 0.52
        plate_h = np.clip(plate_h, 0.2, 1.0)
        alb *= (0.78 + 0.22 * plate_h[..., None])

        pil_im = Image.fromarray(np.clip(alb * 255.0, 0, 255).astype(np.uint8), mode="RGB")
        draw = ImageDraw.Draw(pil_im)
        for u in (0.02, 0.23, 0.27, 0.48, 0.52, 0.73, 0.77, 0.98):
            for ri in range(16):
                px = int(u * S)
                py = int((ri + 0.5) * S / 16.0)
                draw.ellipse([px - 2, py - 2, px + 2, py + 2], fill=(20, 22, 20))
        # Matte military tactical chevron ID
        stencil = (108, 112, 102)
        cx, cy = int(S * 0.37), int(S * 0.38)
        draw.line([(cx - 32, cy + 20), (cx, cy - 16), (cx + 32, cy + 20)], fill=stencil, width=9)
        # Muted exhaust caution strip
        hx0, hy0 = int(S * 0.77), int(S * 0.77)
        for si in range(6):
            col = (112, 86, 30) if (si % 2 == 0) else (20, 22, 20)
            draw.rectangle([hx0 + si * 18, hy0, hx0 + (si + 1) * 18, hy0 + 16], fill=col)

        alb = np.asarray(pil_im, dtype=np.float32) / 255.0

        # Lower-hull skirt road dust, mud splatter & soot weathering
        skirt_grime = np.clip((yy - 0.52) / 0.48, 0.0, 1.0)[..., None] ** 1.35
        rust_mask = np.clip((rust_lum - 0.54) * 2.3 * wear_amt, 0.0, 0.42)
        soot_mask = np.clip(lower_grime * 0.72 * wear_amt + skirt_grime * 0.34 * wear_amt + streaks * 0.22, 0.0, 0.72)
        dust_mask = np.clip(skirt_grime * (0.35 + 0.65 * paint_lum) * wear_amt, 0.0, 0.45)
        alb = alb * (1.0 - rust_mask) + (rust_alb * 0.38) * rust_mask
        alb = alb * (1.0 - soot_mask) + np.array([0.095, 0.096, 0.090], dtype=np.float32) * soot_mask
        alb = alb * (1.0 - dust_mask) + np.array([0.165, 0.160, 0.145], dtype=np.float32) * dust_mask

        rgh_v = np.clip(0.68 + (metal_rgh[..., 0:1] - 0.5) * 0.26 + rust_mask * 0.22 + soot_mask * 0.18 + dust_mask * 0.12, 0.50, 0.95)
        rgh = np.repeat(rgh_v, 3, axis=-1)

        plate_nrm = _height_to_normal(plate_h, strength=2.2)
        nrm = _blend_normals(metal_nrm, plate_nrm, weight=0.50)
        nrm = _blend_normals(nrm, rust_nrm, weight=0.24)

        return {
            "albedo": _save_np_png(alb, TEX_GEN_DIR / f"{name}_albedo.png"),
            "normal": _save_np_png(nrm, TEX_GEN_DIR / f"{name}_normal.png"),
            "roughness": _save_np_png(rgh, TEX_GEN_DIR / f"{name}_roughness.png"),
        }

    def make_tire_rubber() -> dict[str, pathlib.Path]:
        tread_h = 0.5 + 0.35 * np.sin(xx * math.pi * 48.0) * np.sin(yy * math.pi * 16.0)
        tread_h += (metal_lum[..., 0] - 0.5) * 0.2
        tread_h = np.clip(tread_h, 0.0, 1.0)
        alb = np.zeros((S, S, 3), dtype=np.float32)
        # Road dust packed into tread grooves and sidewall shoulder
        dust = np.clip(tread_h * 0.42 + (rust_lum[..., 0] - 0.34) * 0.28, 0.0, 0.62)
        alb[..., 0] = 0.064 + dust * 0.105
        alb[..., 1] = 0.064 + dust * 0.100
        alb[..., 2] = 0.066 + dust * 0.088
        rgh = np.full((S, S, 3), 0.89, dtype=np.float32) + (metal_rgh - 0.5) * 0.12
        nrm = _blend_normals(_height_to_normal(tread_h, strength=3.0), shutter_nrm, weight=0.18)
        return {
            "albedo": _save_np_png(alb, TEX_GEN_DIR / "tire_rubber_albedo.png"),
            "normal": _save_np_png(nrm, TEX_GEN_DIR / "tire_rubber_normal.png"),
            "roughness": _save_np_png(np.clip(rgh, 0.78, 0.96), TEX_GEN_DIR / "tire_rubber_roughness.png"),
        }

    sets["taxi"] = make_car_paint("taxi", (0.78, 0.56, 0.10), base_rough=0.25, grime_amt=0.72, livery="taxi")
    sets["sedan"] = make_car_paint("sedan", (0.12, 0.17, 0.19), base_rough=0.20, grime_amt=0.58, livery="none")
    sets["suv"] = make_car_paint("suv", (0.09, 0.10, 0.115), base_rough=0.22, grime_amt=0.64, livery="none")
    sets["van"] = make_car_paint("van", (0.54, 0.54, 0.52), base_rough=0.44, grime_amt=0.84, livery="van")
    sets["nypd"] = make_car_paint("nypd", (0.58, 0.60, 0.62), base_rough=0.26, grime_amt=0.68, livery="nypd")
    sets["blackwatch_apc"] = make_military_armor("bw_apc", (0.240, 0.268, 0.225), wear_amt=0.76)
    sets["blackwatch_tank"] = make_military_armor("bw_tank", (0.250, 0.275, 0.225), wear_amt=0.84)
    sets["blackwatch_heli"] = make_military_armor("bw_heli", (0.235, 0.262, 0.222), wear_amt=0.64)
    sets["tire"] = make_tire_rubber()
    return sets


# ---------------------------------------------------------------------------
# 3. Blender Scene & PBR Material Utilities
# ---------------------------------------------------------------------------
def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def _load_image_cached(path: pathlib.Path, colorspace: str = "sRGB") -> bpy.types.Image:
    name = path.name
    img = bpy.data.images.get(name)
    if img is None:
        img = bpy.data.images.load(str(path), check_existing=True)
    img.colorspace_settings.name = colorspace
    return img


def make_pbr_material(
    name: str,
    tex_set: dict[str, pathlib.Path],
    metallic: float = 0.22,
    roughness_mul: float = 1.0,
    normal_strength: float = 0.75,
    coat_weight: float = 0.0,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    bsdf.inputs["Metallic"].default_value = metallic
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat_weight
        bsdf.inputs["Coat Roughness"].default_value = 0.06 if coat_weight > 0.4 else 0.18

    tex_a = nt.nodes.new("ShaderNodeTexImage")
    tex_a.image = _load_image_cached(tex_set["albedo"], "sRGB")
    nt.links.new(tex_a.outputs["Color"], bsdf.inputs["Base Color"])

    tex_r = nt.nodes.new("ShaderNodeTexImage")
    tex_r.image = _load_image_cached(tex_set["roughness"], "Non-Color")
    if abs(roughness_mul - 1.0) > 1e-3:
        mul = nt.nodes.new("ShaderNodeMath")
        mul.operation = "MULTIPLY"
        mul.use_clamp = True
        mul.inputs[1].default_value = roughness_mul
        nt.links.new(tex_r.outputs["Color"], mul.inputs[0])
        nt.links.new(mul.outputs["Value"], bsdf.inputs["Roughness"])
    else:
        nt.links.new(tex_r.outputs["Color"], bsdf.inputs["Roughness"])

    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = _load_image_cached(tex_set["normal"], "Non-Color")
    nrm_node = nt.nodes.new("ShaderNodeNormalMap")
    nrm_node.inputs["Strength"].default_value = normal_strength
    nt.links.new(tex_n.outputs["Color"], nrm_node.inputs["Color"])
    nt.links.new(nrm_node.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def make_solid_material(
    name: str,
    rgba: tuple[float, float, float, float],
    metallic: float = 0.0,
    roughness: float = 0.5,
    emission_rgb: tuple[float, float, float] | None = None,
    emission_strength: float = 0.0,
    coat_weight: float = 0.0,
    coat_roughness: float = 0.06,
    alpha: float = 1.0,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = rgba
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Coat Weight" in bsdf.inputs and coat_weight > 0.0:
        bsdf.inputs["Coat Weight"].default_value = coat_weight
        bsdf.inputs["Coat Roughness"].default_value = coat_roughness
    if alpha < 0.999 and "Alpha" in bsdf.inputs:
        bsdf.inputs["Alpha"].default_value = alpha
        if hasattr(mat, "blend_method"):
            mat.blend_method = "BLEND"
    if emission_rgb is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (*emission_rgb, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def create_common_mats(tex_sets: dict[str, dict[str, pathlib.Path]]) -> dict[str, bpy.types.Material]:
    return {
        # Ultra-glossy dark smoked automotive clearcoat glass (deep specular sky depth over dark cabin interior)
        "glass": make_solid_material("DarkTintedGlass", (0.008, 0.013, 0.020, 1.0), metallic=0.34, roughness=0.025, coat_weight=1.0, coat_roughness=0.015, alpha=0.86),
        "trim_black": make_solid_material("MatteBlackTrim", (0.042, 0.044, 0.048, 1.0), metallic=0.14, roughness=0.68),
        "blade_carbon": make_solid_material("RotorCarbonMatte", (0.055, 0.058, 0.060, 1.0), metallic=0.18, roughness=0.62),
        "gunmetal": make_solid_material("WeatheredGunmetal", (0.145, 0.150, 0.160, 1.0), metallic=0.72, roughness=0.44),
        "chrome": make_solid_material("BrushedChrome", (0.68, 0.70, 0.73, 1.0), metallic=0.90, roughness=0.16, coat_weight=0.45, coat_roughness=0.08),
        "rim_steel": make_solid_material("AlloyRim", (0.48, 0.50, 0.54, 1.0), metallic=0.82, roughness=0.26, coat_weight=0.40, coat_roughness=0.10),
        "rim_military": make_solid_material("MilitaryWheelHub", (0.16, 0.17, 0.15, 1.0), metallic=0.32, roughness=0.68),
        "brake_disc": make_solid_material("BrakeDisc", (0.20, 0.19, 0.18, 1.0), metallic=0.72, roughness=0.54),
        "headlight": make_solid_material("HeadlightLens", (0.86, 0.88, 0.84, 1.0), metallic=0.18, roughness=0.06, coat_weight=1.0, coat_roughness=0.03, emission_rgb=(0.95, 0.92, 0.80), emission_strength=0.08),
        "amber_lens": make_solid_material("AmberSignal", (0.76, 0.40, 0.04, 1.0), metallic=0.08, roughness=0.12, coat_weight=0.85, coat_roughness=0.05),
        "taillight": make_solid_material("TaillightLens", (0.50, 0.04, 0.04, 1.0), metallic=0.12, roughness=0.10, coat_weight=0.90, coat_roughness=0.04, emission_rgb=(0.75, 0.08, 0.06), emission_strength=0.06),
        "taxi_sign": make_solid_material("TaxiSignPanel", (0.88, 0.80, 0.42, 1.0), metallic=0.0, roughness=0.28, coat_weight=0.5, coat_roughness=0.12, emission_rgb=(0.95, 0.86, 0.55), emission_strength=0.10),
        "lightbar_red": make_solid_material("PoliceRedLens", (0.60, 0.06, 0.06, 1.0), metallic=0.08, roughness=0.10, coat_weight=0.90, coat_roughness=0.04, emission_rgb=(0.8, 0.1, 0.1), emission_strength=0.08),
        "lightbar_blue": make_solid_material("PoliceBlueLens", (0.06, 0.18, 0.66, 1.0), metallic=0.08, roughness=0.10, coat_weight=0.90, coat_roughness=0.04, emission_rgb=(0.1, 0.25, 0.8), emission_strength=0.08),
        "nav_green": make_solid_material("NavGreenLens", (0.08, 0.42, 0.14, 1.0), metallic=0.1, roughness=0.22, emission_rgb=(0.15, 0.7, 0.2), emission_strength=0.08),
        "nav_red": make_solid_material("NavRedLens", (0.48, 0.08, 0.08, 1.0), metallic=0.1, roughness=0.22, emission_rgb=(0.75, 0.12, 0.1), emission_strength=0.08),
        "tire": make_pbr_material("TireRubber", tex_sets["tire"], metallic=0.02, roughness_mul=1.0, normal_strength=0.90),
        "track": make_pbr_material("TankTrackSteel", tex_sets["tire"], metallic=0.45, roughness_mul=0.88, normal_strength=0.95),
        "missile_band": make_solid_material("MissileBand", (0.58, 0.48, 0.14, 1.0), metallic=0.15, roughness=0.55),
        "tarp_olive": make_solid_material("StowageTarp", (0.21, 0.22, 0.18, 1.0), metallic=0.0, roughness=0.88),
        "interior": make_solid_material("DarkInterior", (0.032, 0.034, 0.038, 1.0), metallic=0.02, roughness=0.90),
    }


# ---------------------------------------------------------------------------
# 4. BMesh Geometry Helpers (Auto-Smooth Crease Split, UVs, Primitives)
# ---------------------------------------------------------------------------
def _apply_auto_uvs(
    bm: bmesh.types.BMesh,
    box_scale: float = 0.22,
    side_livery: bool = False,
    bounds: tuple[Vector, Vector] | None = None,
) -> None:
    uv_layer = bm.loops.layers.uv.verify()
    if side_livery and bounds is not None:
        mn, mx = bounds
        dy = max(mx.y - mn.y, 0.001)
        dz = max(mx.z - mn.z, 0.001)
        dx = max(mx.x - mn.x, 0.001)
        for f in bm.faces:
            n = f.normal
            ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
            for loop in f.loops:
                co = loop.vert.co
                if ax >= ay and ax >= az:
                    u = (mx.y - co.y) / dy
                    v = (co.z - mn.z) / dz
                elif az >= ax and az >= ay:
                    u = (mx.y - co.y) / dy
                    v = 0.72 + 0.23 * ((co.x - mn.x) / dx)
                else:
                    u = (co.x - mn.x) / dx
                    v = 0.70 + 0.25 * ((co.z - mn.z) / dz)
                loop[uv_layer].uv = (u, v)
    else:
        for f in bm.faces:
            n = f.normal
            ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
            for loop in f.loops:
                co = loop.vert.co
                if az >= ax and az >= ay:
                    u, v = co.x * box_scale, co.y * box_scale
                elif ax >= ay:
                    u, v = co.y * box_scale, co.z * box_scale
                else:
                    u, v = co.x * box_scale, co.z * box_scale
                loop[uv_layer].uv = (u, v)


def _finalize_mesh_object(
    name: str,
    bm: bmesh.types.BMesh,
    materials: list[bpy.types.Material],
    parent: bpy.types.Object | None = None,
    location: tuple[float, float, float] = (0.0, 0.0, 0.0),
    smooth: bool = True,
    smooth_angle_deg: float = 36.0,
    box_uv_scale: float = 0.25,
    side_livery: bool = False,
    livery_bounds: tuple[Vector, Vector] | None = None,
) -> bpy.types.Object:
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    _apply_auto_uvs(bm, box_scale=box_uv_scale, side_livery=side_livery, bounds=livery_bounds)

    # Crisp angle-based auto-smooth via edge split on hard architectural/automotive creases!
    if smooth and smooth_angle_deg < 179.0:
        bm.edges.ensure_lookup_table()
        rad_thresh = math.radians(smooth_angle_deg)
        sharp_edges = [
            e for e in bm.edges
            if len(e.link_faces) == 2 and (
                e.calc_face_angle(0.0) > rad_thresh
                or e.link_faces[0].material_index != e.link_faces[1].material_index
            )
        ]
        if sharp_edges:
            bmesh.ops.split_edges(bm, edges=sharp_edges)

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    for m in materials:
        mesh.materials.append(m)

    for poly in mesh.polygons:
        poly.use_smooth = smooth

    obj = bpy.data.objects.new(name, mesh)
    obj.location = Vector(location)
    bpy.context.scene.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
    return obj


def _add_beveled_box(
    bm: bmesh.types.BMesh,
    size: tuple[float, float, float],
    center: tuple[float, float, float] = (0.0, 0.0, 0.0),
    rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
    bevel: float = 0.0,
    bevel_segs: int = 1,
    mat_idx: int = 0,
) -> None:
    mat = Matrix.Translation(Vector(center)) @ Euler(tuple(math.radians(a) for a in rot_deg), "XYZ").to_matrix().to_4x4()
    scale_m = Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=mat @ scale_m)
    vset = set(res["verts"])
    faces = [f for f in bm.faces if all(v in vset for v in f.verts)]
    for f in faces:
        f.material_index = mat_idx
    if bevel > 0.0:
        edges = list({e for f in faces for e in f.edges})
        bev = bmesh.ops.bevel(
            bm,
            geom=edges,
            offset=bevel,
            offset_type="OFFSET",
            segments=bevel_segs,
            profile=0.5,
            affect="EDGES",
            clamp_overlap=True,
        )
        for f in bev.get("faces", []):
            f.material_index = mat_idx


def _add_cylinder(
    bm: bmesh.types.BMesh,
    r1: float,
    r2: float,
    depth: float,
    segs: int = 16,
    center: tuple[float, float, float] = (0.0, 0.0, 0.0),
    rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
    mat_idx: int = 0,
    cap_ends: bool = True,
) -> None:
    mat = Matrix.Translation(Vector(center)) @ Euler(tuple(math.radians(a) for a in rot_deg), "XYZ").to_matrix().to_4x4()
    res = bmesh.ops.create_cone(
        bm,
        cap_ends=cap_ends,
        cap_tris=False,
        segments=segs,
        radius1=r1,
        radius2=r2,
        depth=depth,
        matrix=mat,
    )
    vset = set(res["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx


def _add_loft_profiles(
    bm: bmesh.types.BMesh,
    rings: list[list[tuple[float, float, float]]],
    mat_idx: int = 0,
    cap_start: bool = True,
    cap_end: bool = True,
) -> None:
    v_rings: list[list[bmesh.types.BMVert]] = [[bm.verts.new(Vector(p)) for p in ring] for ring in rings]
    n_pts = len(v_rings[0])
    for i in range(len(v_rings) - 1):
        r0 = v_rings[i]
        r1 = v_rings[i + 1]
        for j in range(n_pts):
            jn = (j + 1) % n_pts
            try:
                f = bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
                f.material_index = mat_idx
            except ValueError:
                pass
    if cap_start:
        try:
            f0 = bm.faces.new(list(reversed(v_rings[0])))
            f0.material_index = mat_idx
        except ValueError:
            pass
    if cap_end:
        try:
            f1 = bm.faces.new(v_rings[-1])
            f1.material_index = mat_idx
        except ValueError:
            pass


def _add_empty(name: str, location: tuple[float, float, float], parent: bpy.types.Object | None = None) -> bpy.types.Object:
    emp = bpy.data.objects.new(name, None)
    emp.empty_display_type = "PLAIN_AXES"
    emp.empty_display_size = 0.25
    emp.location = Vector(location)
    bpy.context.scene.collection.objects.link(emp)
    if parent is not None:
        emp.parent = parent
    return emp


# ---------------------------------------------------------------------------
# 5. Realistic Multi-Part Deep-Dish Wheel Builder (Visible Spokes & Beadlock!)
# ---------------------------------------------------------------------------
def build_wheel_object(
    name: str,
    radius: float,
    width: float,
    center_xyz: tuple[float, float, float],
    side_sign: float,  # -1 for Left (-X), +1 for Right (+X)
    mats: dict[str, bpy.types.Material],
    parent: bpy.types.Object | None = None,
    military: bool = False,
    spoke_count: int = 5,
    segs: int = 24,
) -> bpy.types.Object:
    """Builds a sculpted tire + hollow deep-dish alloy/beadlock rim + spokes + recessed brake disc."""
    bm = bmesh.new()
    # 0=tire, 1=rim, 2=brake_disc, 3=trim_black
    rim_mat = mats["rim_military"] if military else mats["rim_steel"]
    mat_list = [mats["tire"], rim_mat, mats["brake_disc"], mats["trim_black"]]

    hw = width * 0.5
    rim_r = radius * (0.55 if military else 0.62)
    tread_r = radius
    shoulder_r = radius * 0.965

    # Tire cross-section revolved around X axle
    profile = [
        (-hw * 0.88, rim_r * 0.98),
        (-hw * 1.00, rim_r + (tread_r - rim_r) * 0.45),
        (-hw * 0.96, shoulder_r),
        (-hw * 0.78, tread_r),
        (0.0, tread_r * 1.002),
        (hw * 0.78, tread_r),
        (hw * 0.96, shoulder_r),
        (hw * 1.00, rim_r + (tread_r - rim_r) * 0.45),
        (hw * 0.88, rim_r * 0.98),
    ]
    v_rings = []
    for k in range(segs):
        ang = (k / segs) * math.tau
        ca, sa = math.cos(ang), math.sin(ang)
        lug = 1.0 + (0.014 if (military and k % 2 == 0) else 0.0)
        ring_v = []
        for px, pr in profile:
            r_use = pr * lug if pr >= shoulder_r * 0.99 else pr
            ring_v.append(bm.verts.new(Vector((px, ca * r_use, sa * r_use))))
        v_rings.append(ring_v)

    n_p = len(profile)
    for k in range(segs):
        kn = (k + 1) % segs
        for p in range(n_p - 1):
            f = bm.faces.new((v_rings[k][p], v_rings[k][p + 1], v_rings[kn][p + 1], v_rings[kn][p]))
            f.material_index = 0

    # Hollow outer rim lip ring (deep dish — NEVER covers the spokes!)
    lip_profile = [
        (side_sign * hw * 0.86, rim_r * 0.86),
        (side_sign * hw * 0.92, rim_r * 0.98),
        (side_sign * hw * 0.82, rim_r * 1.01),
        (side_sign * hw * 0.35, rim_r * 0.98),
        (side_sign * hw * 0.35, rim_r * 0.86),
    ]
    lip_rings = []
    for k in range(segs):
        ang = (k / segs) * math.tau
        ca, sa = math.cos(ang), math.sin(ang)
        lip_rings.append([bm.verts.new(Vector((px, ca * pr, sa * pr))) for px, pr in lip_profile])
    n_lp = len(lip_profile)
    for k in range(segs):
        kn = (k + 1) % segs
        for p in range(n_lp):
            pn = (p + 1) % n_lp
            f = bm.faces.new((lip_rings[k][p], lip_rings[k][pn], lip_rings[kn][pn], lip_rings[kn][p]))
            f.material_index = 1

    # Inner dark backing plate / brake rotor recessed deep inside wheel barrel (so spokes pop with crisp shadow!)
    _add_cylinder(bm, rim_r * 0.96, rim_r * 0.96, width * 0.30, segs=18, center=(-side_sign * hw * 0.32, 0.0, 0.0), rot_deg=(0.0, 90.0, 0.0), mat_idx=2)
    # Proud center hub boss
    _add_cylinder(bm, rim_r * 0.32, rim_r * 0.25, width * 0.36, segs=14, center=(side_sign * hw * 0.62, 0.0, 0.0), rot_deg=(0.0, 90.0, 0.0), mat_idx=1)

    # Crisp proud spokes / military beadlock armor face
    n_sp = 8 if military else spoke_count
    spoke_x = side_sign * hw * 0.66
    for si in range(n_sp):
        ang = (si / n_sp) * math.tau
        cy = math.cos(ang) * (rim_r * 0.56)
        cz = math.sin(ang) * (rim_r * 0.56)
        if military:
            # Heavy military dish spokes + outer beadlock bolts
            _add_beveled_box(bm, (width * 0.16, rim_r * 0.58, rim_r * 0.22), center=(spoke_x, cy, cz), rot_deg=(math.degrees(ang), 0.0, 0.0), bevel=0.008, mat_idx=1)
            _add_cylinder(bm, rim_r * 0.065, rim_r * 0.065, width * 0.16, segs=8, center=(side_sign * hw * 0.88, math.cos(ang) * rim_r * 0.90, math.sin(ang) * rim_r * 0.90), rot_deg=(0.0, 90.0, 0.0), mat_idx=3)
        else:
            # Sculpted automotive 5-spoke alloy rim + lug nuts
            _add_beveled_box(bm, (width * 0.15, rim_r * 0.68, rim_r * 0.16), center=(spoke_x, cy, cz), rot_deg=(math.degrees(ang), 0.0, 0.0), bevel=0.006, mat_idx=1)
            _add_cylinder(bm, rim_r * 0.048, rim_r * 0.048, width * 0.14, segs=6, center=(side_sign * hw * 0.82, math.cos(ang) * rim_r * 0.18, math.sin(ang) * rim_r * 0.18), rot_deg=(0.0, 90.0, 0.0), mat_idx=3)

    return _finalize_mesh_object(name, bm, mat_list, parent=parent, location=center_xyz, smooth=True, smooth_angle_deg=42.0, box_uv_scale=1.6)


# ---------------------------------------------------------------------------
# 6. AAA Curved Automotive Builder (Hollow Greenhouse + Cabin Interior + Clearcoat Glass)
# ---------------------------------------------------------------------------
def _add_pillar_beam(
    bm: bmesh.types.BMesh,
    p0: tuple[float, float, float],
    p1: tuple[float, float, float],
    wx: float,
    wy: float,
    mat_idx: int,
) -> None:
    """Connects two 3D points with a clean sculpted automotive roof pillar beam (zero twisted faces)."""
    v0 = Vector(p0)
    v1 = Vector(p1)
    d = v1 - v0
    length = d.length
    if length < 1e-4:
        return
    z_ax = d.normalized()
    ref = Vector((1.0, 0.0, 0.0)) if abs(z_ax.x) < 0.85 else Vector((0.0, 1.0, 0.0))
    y_ax = z_ax.cross(ref).normalized()
    x_ax = y_ax.cross(z_ax).normalized()
    hx, hy = wx * 0.5, wy * 0.5
    r0 = []
    r1 = []
    for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        off = x_ax * (sx * hx) + y_ax * (sy * hy)
        r0.append(tuple(v0 + off))
        r1.append(tuple(v1 + off))
    _add_loft_profiles(bm, [r0, r1], mat_idx=mat_idx, cap_start=True, cap_end=True)


def _add_curved_glass_panel(
    bm: bmesh.types.BMesh,
    grid_pts: list[list[tuple[float, float, float]]],
    mat_idx: int = 1,
) -> None:
    """Creates a clean double-curve automotive glass sheet from an M x N grid of 3D coordinates."""
    vgrid = [[bm.verts.new(Vector(p)) for p in row] for row in grid_pts]
    for i in range(len(vgrid) - 1):
        for j in range(len(vgrid[0]) - 1):
            try:
                f = bm.faces.new((vgrid[i][j], vgrid[i][j + 1], vgrid[i + 1][j + 1], vgrid[i + 1][j]))
                f.material_index = mat_idx
            except ValueError:
                pass


def build_civilian_vehicle(
    spec_name: str,
    length: float,
    width: float,
    height: float,
    wheel_r: float,
    wheel_w: float,
    front_axle_y: float,
    rear_axle_y: float,
    body_style: str,
    out_glb: pathlib.Path,
    livery_kit: str = "none",
) -> None:
    reset_scene()
    tex_sets = _GLOBAL_TEX_SETS
    mats_local = create_common_mats(tex_sets)
    pbr_key = {
        "nyc_taxi": "taxi",
        "nyc_sedan": "sedan",
        "nyc_suv": "suv",
        "nyc_van": "van",
        "nypd_cruiser": "nypd",
    }[spec_name]
    body_mat = make_pbr_material(
        f"{spec_name}_Paint",
        tex_sets[pbr_key],
        metallic=0.46 if pbr_key in ("sedan", "suv") else 0.16,
        roughness_mul=0.96,
        normal_strength=0.48,
        coat_weight=0.68 if pbr_key != "van" else 0.26,
    )

    mat_list = [
        body_mat,                      # 0
        mats_local["glass"],           # 1
        mats_local["trim_black"],      # 2
        mats_local["chrome"],          # 3
        mats_local["headlight"],       # 4
        mats_local["amber_lens"],      # 5
        mats_local["taillight"],       # 6
        mats_local["taxi_sign"],       # 7
        mats_local["lightbar_red"],    # 8
        mats_local["lightbar_blue"],   # 9
        mats_local["interior"],        # 10
        mats_local["gunmetal"],        # 11
    ]

    bm = bmesh.new()
    hl = length * 0.5
    hw = width * 0.5
    ground_clr = wheel_r * (0.70 if body_style == "suv" else 0.54)
    belt_z = ground_clr + (height - ground_clr) * (0.47 if body_style == "van" else 0.54)

    # --- 1. Smoothly Curved Lower Body Chassis (beltline & hood/trunk crown — hollow above cabin!) ---
    # Each station: (yf, zb, zbelt, zdeck_center, wb, wmid, wbelt)
    if body_style == "crownvic":
        low_stations = [
            (-1.00, ground_clr + 0.20, belt_z - 0.18, belt_z - 0.16, 0.70, 0.78, 0.70),
            (-0.97, ground_clr + 0.11, belt_z - 0.08, belt_z - 0.04, 0.82, 0.89, 0.82),
            (-0.91, ground_clr + 0.03, belt_z - 0.01, belt_z + 0.04, 0.91, 0.97, 0.91),
            (-0.78, ground_clr,        belt_z + 0.02, belt_z + 0.08, 0.96, 1.00, 0.95),
            (-0.48, ground_clr,        belt_z + 0.02, belt_z + 0.08, 0.98, 1.01, 0.96),
            ( 0.00, ground_clr,        belt_z + 0.02, belt_z + 0.06, 0.98, 1.01, 0.96),
            ( 0.44, ground_clr,        belt_z + 0.01, belt_z + 0.08, 0.98, 1.01, 0.96),
            ( 0.78, ground_clr,        belt_z - 0.04, belt_z + 0.03, 0.96, 1.00, 0.94),
            ( 0.93, ground_clr + 0.03, belt_z - 0.10, belt_z - 0.04, 0.90, 0.95, 0.88),
            ( 0.98, ground_clr + 0.09, belt_z - 0.16, belt_z - 0.11, 0.82, 0.88, 0.80),
            ( 1.00, ground_clr + 0.15, belt_z - 0.21, belt_z - 0.17, 0.74, 0.80, 0.72),
        ]
        # Greenhouse params (y_bot_rear, y_top_rear, y_top_front, y_bot_front, roof_w_ratio)
        gh = (-0.50 * hl, -0.28 * hl, 0.22 * hl, 0.44 * hl, 0.74)
    elif body_style == "sedan":
        low_stations = [
            (-1.00, ground_clr + 0.15, belt_z - 0.11, belt_z - 0.08, 0.76, 0.84, 0.76),
            (-0.94, ground_clr + 0.04, belt_z + 0.00, belt_z + 0.06, 0.89, 0.96, 0.89),
            (-0.78, ground_clr,        belt_z + 0.03, belt_z + 0.09, 0.96, 1.00, 0.94),
            (-0.44, ground_clr,        belt_z + 0.03, belt_z + 0.09, 0.98, 1.01, 0.95),
            ( 0.02, ground_clr,        belt_z + 0.02, belt_z + 0.07, 0.98, 1.01, 0.95),
            ( 0.48, ground_clr,        belt_z + 0.00, belt_z + 0.06, 0.98, 1.00, 0.94),
            ( 0.80, ground_clr,        belt_z - 0.07, belt_z - 0.01, 0.95, 0.99, 0.92),
            ( 0.93, ground_clr + 0.04, belt_z - 0.14, belt_z - 0.09, 0.87, 0.93, 0.84),
            ( 0.98, ground_clr + 0.09, belt_z - 0.20, belt_z - 0.16, 0.79, 0.85, 0.77),
            ( 1.00, ground_clr + 0.15, belt_z - 0.24, belt_z - 0.21, 0.70, 0.76, 0.68),
        ]
        gh = (-0.48 * hl, -0.22 * hl, 0.24 * hl, 0.48 * hl, 0.71)
    elif body_style == "suv":
        low_stations = [
            (-1.00, ground_clr + 0.12, belt_z + 0.01, belt_z + 0.04, 0.82, 0.90, 0.86),
            (-0.94, ground_clr + 0.03, belt_z + 0.04, belt_z + 0.07, 0.93, 0.98, 0.94),
            (-0.70, ground_clr,        belt_z + 0.05, belt_z + 0.08, 0.98, 1.01, 0.96),
            ( 0.10, ground_clr,        belt_z + 0.04, belt_z + 0.08, 0.98, 1.01, 0.96),
            ( 0.50, ground_clr,        belt_z + 0.02, belt_z + 0.09, 0.98, 1.01, 0.96),
            ( 0.82, ground_clr,        belt_z - 0.03, belt_z + 0.04, 0.95, 0.99, 0.93),
            ( 0.94, ground_clr + 0.04, belt_z - 0.09, belt_z - 0.02, 0.89, 0.95, 0.88),
            ( 0.98, ground_clr + 0.09, belt_z - 0.14, belt_z - 0.09, 0.82, 0.88, 0.80),
            ( 1.00, ground_clr + 0.15, belt_z - 0.19, belt_z - 0.15, 0.74, 0.80, 0.72),
        ]
        gh = (-0.94 * hl, -0.84 * hl, 0.28 * hl, 0.50 * hl, 0.78)
    else:  # "van" — closed cargo walls in rear, open cab greenhouse in front!
        low_stations = [
            (-1.00, ground_clr + 0.10, belt_z + 0.04, belt_z + 0.07, 0.84, 0.92, 0.88),
            (-0.94, ground_clr + 0.02, belt_z + 0.06, belt_z + 0.09, 0.94, 1.00, 0.96),
            ( 0.20, ground_clr,        belt_z + 0.06, belt_z + 0.09, 0.98, 1.01, 0.97),
            ( 0.68, ground_clr,        belt_z + 0.02, belt_z + 0.12, 0.98, 1.00, 0.96),
            ( 0.88, ground_clr + 0.02, belt_z - 0.04, belt_z + 0.04, 0.94, 0.98, 0.92),
            ( 0.96, ground_clr + 0.06, belt_z - 0.11, belt_z - 0.04, 0.88, 0.93, 0.86),
            ( 1.00, ground_clr + 0.14, belt_z - 0.18, belt_z - 0.12, 0.80, 0.85, 0.78),
        ]
        gh = (-0.95 * hl, -0.90 * hl, 0.52 * hl, 0.70 * hl, 0.84)

    y_gh_br, y_gh_tr, y_gh_tf, y_gh_bf, w_roof_ratio = gh

    def smooth_station(yf: float) -> tuple[float, float, float, float, float, float]:
        # Smooth cubic Hermite interpolation across control stations (eliminates sharp polygonal kinks!)
        for idx in range(len(low_stations) - 1):
            y0, y1 = low_stations[idx][0], low_stations[idx + 1][0]
            if y0 <= yf <= y1 + 1e-6:
                t = max(0.0, min(1.0, (yf - y0) / max(y1 - y0, 1e-6)))
                st = t * t * (3.0 - 2.0 * t)
                return tuple(low_stations[idx][k] * (1.0 - st) + low_stations[idx + 1][k] * st for k in range(1, 7))  # type: ignore[return-value]
        return low_stations[-1][1:]  # type: ignore[return-value]

    arch_r = wheel_r * 1.15
    y_samples_set = {round(-1.0 + 2.0 * k / 24.0, 4) for k in range(25)}
    for s in low_stations:
        y_samples_set.add(round(s[0], 4))
    for axle_y in (rear_axle_y, front_axle_y):
        for k in range(15):
            ang = math.pi * (k / 14.0)
            y_w = axle_y - math.cos(ang) * arch_r
            y_samples_set.add(round(max(-0.99, min(0.99, y_w / hl)), 4))
    y_samples = sorted(y_samples_set)

    # Lower body loft (curved barrel sides + crowned hood/trunk deck; dips smoothly inside cabin well!)
    low_rings = []
    for yf in y_samples:
        y = yf * hl
        zb, zbelt, zdeck, wb, wmid, wbelt = smooth_station(yf)
        arch_lift = 0.0
        for axle_y in (rear_axle_y, front_axle_y):
            dy = abs(y - axle_y)
            if dy < arch_r:
                arch_z = wheel_r + math.sqrt(max(arch_r * arch_r - dy * dy, 0.0)) * 0.96
                arch_lift = max(arch_lift, max(arch_z - zb, 0.0))

        zb_s = zb + arch_lift
        z_rocker = min(zb_s + 0.09, zbelt - 0.14)
        z_belly = zb_s + (zbelt - zb_s) * 0.48
        z_crease = zbelt - 0.10
        z_shldr = zbelt

        # Inside passenger cabin opening, sink the center deck down to cabin floor level so interior is HOLLOW!
        in_cabin = (y_gh_br + 0.08) < y < (y_gh_bf - 0.06)
        z_center_top = (ground_clr + 0.16) if (in_cabin and body_style != "van") else (
            (ground_clr + 0.16) if (body_style == "van" and y > 0.20 * hl and y < y_gh_bf - 0.06) else zdeck
        )
        # Subtle automotive hood power bulge on front hood
        hood_bulge = 0.022 if (y > y_gh_bf + 0.12 and y < hl * 0.88) else 0.0

        x_bot = hw * wb * (0.93 if arch_lift > 0.04 else 0.94)
        x_rock = hw * wb * 0.99
        x_mid = hw * wmid * 1.015
        x_crs = hw * (wmid * 0.985)
        x_belt = hw * wbelt
        x_in = hw * wbelt * 0.86 if (z_center_top < zbelt - 0.15) else hw * wbelt * 0.62

        low_rings.append([
            ( 0.0,     y, zb),
            ( x_bot,   y, zb_s),
            ( x_rock,  y, max(zb_s + 0.04, z_rocker)),
            ( x_mid,   y, max(zb_s + 0.08, z_belly)),
            ( x_crs,   y, max(zb_s + 0.10, z_crease)),
            ( x_belt,  y, z_shldr),
            ( x_in,    y, z_shldr + 0.015 if z_center_top < zbelt - 0.15 else (zdeck - 0.015 + hood_bulge)),
            ( 0.0,     y, z_center_top + hood_bulge),
            (-x_in,    y, z_shldr + 0.015 if z_center_top < zbelt - 0.15 else (zdeck - 0.015 + hood_bulge)),
            (-x_belt,  y, z_shldr),
            (-x_crs,   y, max(zb_s + 0.10, z_crease)),
            (-x_mid,   y, max(zb_s + 0.08, z_belly)),
            (-x_rock,  y, max(zb_s + 0.04, z_rocker)),
            (-x_bot,   y, zb_s),
        ])
    _add_loft_profiles(bm, low_rings, mat_idx=0, cap_start=True, cap_end=True)

    # Closed curved side walls for delivery van rear cargo box (behind front cab!)
    if body_style == "van":
        van_rings = []
        for vy in np.linspace(-hl * 0.97, 0.22 * hl, 10):
            t_back = max(0.0, (-vy - hl * 0.88) / (hl * 0.12))
            xw_b = hw * (0.97 - 0.06 * t_back)
            xw_t = hw * (w_roof_ratio + 0.01 - 0.05 * t_back)
            zt = height - 0.03 * t_back
            van_rings.append([
                ( xw_b,       float(vy), belt_z + 0.02),
                ( xw_b * 0.99, float(vy), belt_z + (zt - belt_z) * 0.45),
                ( xw_t * 1.03, float(vy), zt - 0.08),
                ( xw_t * 0.65, float(vy), zt + 0.02),
                (-xw_t * 0.65, float(vy), zt + 0.02),
                (-xw_t * 1.03, float(vy), zt - 0.08),
                (-xw_b * 0.99, float(vy), belt_z + (zt - belt_z) * 0.45),
                (-xw_b,       float(vy), belt_z + 0.02),
            ])
        _add_loft_profiles(bm, van_rings, mat_idx=0, cap_start=True, cap_end=True)

    # --- 2. Sculpted Crowned Curved Automotive Roof Panel ---
    roof_y0 = y_gh_tr if body_style != "van" else 0.18 * hl
    roof_y1 = y_gh_tf
    w_roof = hw * w_roof_ratio
    roof_rings = []
    for k in range(9):
        u = k / 8.0
        ry = roof_y0 + u * (roof_y1 - roof_y0)
        # Gentle fore-aft roof camber (higher in center, curving softly down into windshield & rear header!)
        camber = math.sin(u * math.pi) * 0.045
        w_taper = 1.0 - 0.05 * ((2.0 * u - 1.0) ** 2)
        xr = w_roof * w_taper
        zr_edge = height - 0.055 + camber * 0.65
        zr_mid = height + camber
        roof_rings.append([
            ( xr,         ry, zr_edge - 0.045),
            ( xr * 1.01,  ry, zr_edge),
            ( xr * 0.62,  ry, zr_mid - 0.01),
            ( 0.0,        ry, zr_mid),
            (-xr * 0.62,  ry, zr_mid - 0.01),
            (-xr * 1.01,  ry, zr_edge),
            (-xr,         ry, zr_edge - 0.045),
            ( 0.0,        ry, zr_edge - 0.055),
        ])
    _add_loft_profiles(bm, roof_rings, mat_idx=0, cap_start=True, cap_end=True)

    # --- 3. Sculpted Slanted Roof Pillars (A, B, C, and D on SUV) tucked cleanly INTO curved roof ---
    x_belt_p = hw * 0.92
    x_roof_p = w_roof * 0.92
    z_roof_p = height - 0.075
    for sx in (-1.0, 1.0):
        # Slanted A-pillar framing curved windshield (tucked cleanly under roof header — ZERO ear poke!)
        _add_pillar_beam(bm, (sx * x_belt_p, y_gh_bf - 0.02, belt_z - 0.02), (sx * x_roof_p, y_gh_tf - 0.03, z_roof_p), 0.068, 0.078, mat_idx=0)
        if body_style != "van":
            # Vertical-tumbled B-pillar (glossy black trim between front & rear doors!)
            y_b = (y_gh_tr + y_gh_tf) * 0.5 + 0.04 * hl
            _add_pillar_beam(bm, (sx * (x_belt_p + 0.01), y_b, belt_z - 0.02), (sx * (x_roof_p + 0.01), y_b, z_roof_p + 0.01), 0.050, 0.10, mat_idx=2)
            # Swept C-pillar (body-colored!)
            if body_style == "suv":
                _add_pillar_beam(bm, (sx * x_belt_p, -0.34 * hl, belt_z - 0.02), (sx * x_roof_p, -0.34 * hl, z_roof_p + 0.01), 0.060, 0.13, mat_idx=2)
                _add_pillar_beam(bm, (sx * x_belt_p, y_gh_br + 0.02, belt_z - 0.02), (sx * x_roof_p, y_gh_tr + 0.04, z_roof_p), 0.075, 0.14, mat_idx=0)
            else:
                _add_pillar_beam(bm, (sx * x_belt_p, y_gh_br + 0.02, belt_z - 0.02), (sx * x_roof_p, y_gh_tr + 0.04, z_roof_p), 0.075, 0.16, mat_idx=0)
        # Black rubber lower beltline weatherstrip
        strip_y0 = y_gh_br if body_style != "van" else 0.22 * hl
        _add_beveled_box(bm, (0.042, (y_gh_bf - strip_y0) + 0.06, 0.036), center=(sx * (x_belt_p + 0.03), (strip_y0 + y_gh_bf) * 0.5, belt_z + 0.01), mat_idx=2)

    # --- 4. Real Sculpted Dark Cabin Interior (Visible subtly through glossy clearcoat smoked glass!) ---
    cab_z0 = ground_clr + 0.20
    dash_y = y_gh_bf - 0.18
    # Dashboard cowl + instrument binnacle + center console
    _add_beveled_box(bm, (width * 0.78, 0.42, 0.28), center=(0.0, dash_y, belt_z - 0.08), bevel=0.04, mat_idx=10)
    _add_beveled_box(bm, (0.36, 0.28, 0.14), center=(-width * 0.22, dash_y - 0.06, belt_z + 0.04), bevel=0.03, mat_idx=2)
    _add_beveled_box(bm, (0.28, (y_gh_bf - y_gh_br) * 0.65, 0.26), center=(0.0, (y_gh_bf + y_gh_br) * 0.5, cab_z0 + 0.18), bevel=0.03, mat_idx=10)
    # Angled steering wheel & column (left driver side)
    _add_cylinder(bm, 0.175, 0.175, 0.035, segs=14, center=(-width * 0.22, dash_y - 0.28, belt_z + 0.04), rot_deg=(68.0, 0.0, 0.0), mat_idx=2)
    # Front bucket seats with headrests
    seat_y = y_gh_tf - 0.34 if body_style != "van" else 0.36 * hl
    for sx in (-1.0, 1.0):
        _add_beveled_box(bm, (0.48, 0.48, 0.16), center=(sx * width * 0.22, seat_y + 0.12, cab_z0 + 0.22), bevel=0.04, mat_idx=10)
        _add_beveled_box(bm, (0.46, 0.14, 0.56), center=(sx * width * 0.22, seat_y - 0.08, cab_z0 + 0.54), rot_deg=(-15.0, 0.0, 0.0), bevel=0.04, mat_idx=10)
        _add_beveled_box(bm, (0.24, 0.11, 0.18), center=(sx * width * 0.22, seat_y - 0.14, cab_z0 + 0.88), rot_deg=(-12.0, 0.0, 0.0), bevel=0.03, mat_idx=10)
    # Rear bench seat + headrests (sedans & SUV)
    if body_style != "van":
        rseat_y = y_gh_tr - 0.04 if body_style != "suv" else -0.32 * hl
        _add_beveled_box(bm, (width * 0.72, 0.46, 0.18), center=(0.0, rseat_y + 0.14, cab_z0 + 0.24), bevel=0.04, mat_idx=10)
        _add_beveled_box(bm, (width * 0.72, 0.14, 0.52), center=(0.0, rseat_y - 0.08, cab_z0 + 0.54), rot_deg=(-16.0, 0.0, 0.0), bevel=0.04, mat_idx=10)
        for sx in (-1.0, 1.0):
            _add_beveled_box(bm, (0.24, 0.10, 0.16), center=(sx * width * 0.22, rseat_y - 0.14, cab_z0 + 0.84), bevel=0.03, mat_idx=10)
    # Hanging interior rearview mirror
    _add_beveled_box(bm, (0.22, 0.04, 0.065), center=(0.0, y_gh_tf + 0.06, z_roof_p - 0.10), bevel=0.01, mat_idx=2)

    # --- 5. Smoothly Curved Recessed Smoked Clearcoat Windows (Front, Rear & Both Sides!) ---
    # Curved wraparound windshield (7 columns x 4 rows — bows gently forward like real laminated glass!)
    ws_grid = []
    for ri in range(4):
        v = ri / 3.0
        wy_base = y_gh_bf + (y_gh_tf - y_gh_bf) * v
        wz = (belt_z + 0.01) + (z_roof_p - (belt_z + 0.01)) * v
        wx_max = (x_belt_p - 0.02) * (1.0 - v) + (x_roof_p - 0.02) * v
        row = []
        for ci in range(7):
            u = -1.0 + 2.0 * (ci / 6.0)
            curve_y = (1.0 - u * u) * 0.065 * (1.0 - 0.35 * v)
            row.append((u * wx_max, wy_base + curve_y, wz))
        ws_grid.append(row)
    _add_curved_glass_panel(bm, ws_grid, mat_idx=1)

    # Curved rear backlight window
    if body_style == "van":
        for sx in (-1.0, 1.0):
            _add_beveled_box(bm, (w_roof * 0.72, 0.03, (height - belt_z) * 0.50), center=(sx * w_roof * 0.44, -hl + 0.04, belt_z + (height - belt_z) * 0.56), mat_idx=1)
            _add_beveled_box(bm, (w_roof * 0.78, 0.02, (height - belt_z) * 0.55), center=(sx * w_roof * 0.44, -hl + 0.05, belt_z + (height - belt_z) * 0.56), mat_idx=2)
    else:
        rw_grid = []
        for ri in range(4):
            v = ri / 3.0
            wy_base = y_gh_br + (y_gh_tr - y_gh_br) * v
            wz = (belt_z + 0.02) + (z_roof_p - (belt_z + 0.02)) * v
            wx_max = (x_belt_p - 0.02) * (1.0 - v) + (x_roof_p - 0.02) * v
            row = []
            for ci in range(7):
                u = 1.0 - 2.0 * (ci / 6.0)  # outward -Y normal
                curve_y = -(1.0 - u * u) * 0.055 * (1.0 - 0.35 * v)
                row.append((u * wx_max, wy_base + curve_y, wz))
            rw_grid.append(row)
        _add_curved_glass_panel(bm, rw_grid, mat_idx=1)

    # Smooth curved barrel-tumblehome side glass recessed cleanly inside A/B/C pillars!
    sy_bot_r = y_gh_br + 0.04 if body_style != "van" else 0.23 * hl
    sy_top_r = y_gh_tr + 0.02 if body_style != "van" else 0.23 * hl
    sy_bot_f = y_gh_bf - 0.03
    sy_top_f = y_gh_tf - 0.02
    for sx in (-1.0, 1.0):
        s_grid = []
        for ri in range(4):
            v = ri / 3.0
            wz = (belt_z + 0.01) + (z_roof_p - (belt_z + 0.01)) * v
            # Smooth convex automotive glass curve bowing subtly outward mid-height!
            wx = (x_belt_p - 0.005) * (1.0 - v) + (x_roof_p - 0.005) * v + math.sin(v * math.pi) * 0.035
            yr = sy_bot_r * (1.0 - v) + sy_top_r * v
            yf = sy_bot_f * (1.0 - v) + sy_top_f * v
            row = []
            for ci in range(5):
                u = ci / 4.0
                if sx < 0:
                    u = 1.0 - u  # outward normal on -X side
                row.append((sx * wx, yr + (yf - yr) * u, wz))
            s_grid.append(row)
        _add_curved_glass_panel(bm, s_grid, mat_idx=1)

    # --- 6. Sculpted Fender-Arch Flares, Inner Wheel Wells, Floorpan & Exhaust ---
    for axle_y in (rear_axle_y, front_axle_y):
        for sx in (-1.0, 1.0):
            _add_cylinder(
                bm,
                wheel_r * 1.10, wheel_r * 1.10, wheel_w * 0.72, segs=20,
                center=(sx * (hw - wheel_w * 1.02), axle_y, wheel_r * 1.02),
                rot_deg=(0.0, 90.0, 0.0), mat_idx=10,
            )
            flare_rings = []
            r_in = wheel_r * 1.11
            r_out = wheel_r * 1.22
            x_in = sx * (hw - 0.03)
            x_out = sx * (hw + 0.024)
            for k in range(15):
                ang = math.radians(8.0 + k * (164.0 / 14.0))
                ca, sa = math.cos(ang), math.sin(ang)
                flare_rings.append([
                    (x_in,  axle_y + ca * r_in,  wheel_r + sa * r_in * 0.96),
                    (x_out, axle_y + ca * r_in,  wheel_r + sa * r_in * 0.96),
                    (x_out, axle_y + ca * r_out, wheel_r + sa * r_out * 0.96),
                    (x_in,  axle_y + ca * r_out, wheel_r + sa * r_out * 0.96),
                ])
            _add_loft_profiles(bm, flare_rings, mat_idx=2 if body_style in ("suv", "van") else 0, cap_start=True, cap_end=True)

    _add_beveled_box(bm, (width * 0.74, length * 0.84, 0.12), center=(0.0, 0.0, ground_clr + 0.04), bevel=0.02, mat_idx=10)
    for axle_y in (rear_axle_y, front_axle_y):
        _add_cylinder(bm, 0.042, 0.042, width * 0.82, segs=10, center=(0.0, axle_y, wheel_r), rot_deg=(0.0, 90.0, 0.0), mat_idx=11)
    # Dual chrome exhaust tips
    for ex_s in (-1.0, 1.0) if body_style in ("crownvic", "sedan") else (1.0,):
        _add_cylinder(bm, 0.036, 0.036, 0.36, segs=12, center=(ex_s * hw * 0.56, -hl + 0.05, ground_clr + 0.04), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)

    # Windshield wipers, aerodynamic side wing mirrors, recessed door handles, side molding
    for wx in (-0.30, 0.24):
        _add_beveled_box(bm, (0.48, 0.020, 0.018), center=(wx, y_gh_bf - 0.02, belt_z + 0.05), rot_deg=(0.0, 0.0, -10.0), mat_idx=2)
    for sx in (-1.0, 1.0):
        my = y_gh_bf - 0.14
        _add_beveled_box(bm, (0.14, 0.042, 0.040), center=(sx * (hw + 0.01), my, belt_z + 0.08), rot_deg=(0.0, 0.0, sx * -14.0), mat_idx=2)
        _add_beveled_box(bm, (0.16, 0.095, 0.115), center=(sx * (hw + 0.095), my - 0.02, belt_z + 0.11), bevel=0.026, bevel_segs=2, mat_idx=2 if body_style == "van" else 0)
        _add_beveled_box(bm, (0.12, 0.012, 0.082), center=(sx * (hw + 0.095), my - 0.068, belt_z + 0.11), mat_idx=3)
        handle_ys = [0.06 * hl, -0.22 * hl] if body_style != "van" else [0.36 * hl, -0.05 * hl]
        for hy in handle_ys:
            _add_beveled_box(bm, (0.042, 0.145, 0.032), center=(sx * (hw + 0.008), hy, belt_z - 0.07), bevel=0.01, mat_idx=2)
        _add_beveled_box(bm, (0.030, (front_axle_y - rear_axle_y) * 0.72, 0.050), center=(sx * (hw + 0.010), (front_axle_y + rear_axle_y) * 0.5, ground_clr + 0.28), bevel=0.01, mat_idx=2)

    # --- 7. Contoured Front Bumper, Slatted Chrome Grille & Multi-Element Projector Headlights ---
    bumper_z = ground_clr + 0.15
    _add_beveled_box(bm, (width * 0.90, 0.26, 0.24), center=(0.0, hl - 0.04, bumper_z), bevel=0.065, bevel_segs=2, mat_idx=2 if body_style in ("van", "suv") else 0)
    _add_beveled_box(bm, (width * 0.92, 0.27, 0.055), center=(0.0, hl - 0.02, bumper_z + 0.02), bevel=0.018, mat_idx=2)
    # Lower radiator intake valance & twin fog lamps
    _add_beveled_box(bm, (width * 0.52, 0.08, 0.095), center=(0.0, hl + 0.055, bumper_z - 0.055), mat_idx=10)
    for sx in (-1.0, 1.0):
        _add_cylinder(bm, 0.048, 0.048, 0.05, segs=12, center=(sx * width * 0.34, hl + 0.04, bumper_z - 0.045), rot_deg=(90.0, 0.0, 0.0), mat_idx=4)

    grille_z = bumper_z + 0.23
    grille_w = width * 0.42
    grille_h = 0.185 if body_style != "van" else 0.25
    nose_push = 0.045 if body_style == "van" else 0.0
    _add_beveled_box(bm, (grille_w + 0.06, 0.09, grille_h + 0.045), center=(0.0, hl - 0.045 + nose_push, grille_z), bevel=0.018, mat_idx=3 if body_style != "van" else 2)
    _add_beveled_box(bm, (grille_w, 0.095, grille_h), center=(0.0, hl - 0.035 + nose_push, grille_z), mat_idx=10)
    for si in range(4):
        sz = grille_z - grille_h * 0.34 + si * (grille_h * 0.225)
        _add_beveled_box(bm, (grille_w * 0.96, 0.04, 0.014), center=(0.0, hl + 0.008 + nose_push, sz), mat_idx=3 if body_style != "van" else 2)
    # Central chrome grille badge
    _add_cylinder(bm, 0.038, 0.038, 0.024, segs=12, center=(0.0, hl + 0.022 + nose_push, grille_z), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)

    # Multi-element sculpted headlights (dark bucket + chrome dual reflectors + crisp lens + amber corner!)
    for sx in (-1.0, 1.0):
        hx = sx * (width * 0.315)
        _add_beveled_box(bm, (width * 0.21, 0.12, 0.165), center=(hx, hl - 0.06 + nose_push, grille_z), bevel=0.025, mat_idx=2)
        for rx_off in (-0.048, 0.048):
            _add_cylinder(bm, 0.046, 0.036, 0.05, segs=12, center=(hx + rx_off, hl - 0.015 + nose_push, grille_z), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)
        _add_beveled_box(bm, (width * 0.18, 0.065, 0.138), center=(hx, hl - 0.012 + nose_push, grille_z), bevel=0.020, mat_idx=4)
        _add_beveled_box(bm, (width * 0.075, 0.14, 0.132), center=(sx * (width * 0.415), hl - 0.10 + nose_push, grille_z), bevel=0.020, mat_idx=5)

    # --- 8. Contoured Rounded Rear Bumper, Wraparound Multi-Chamber Ruby Taillights & Trunk Trim ---
    _add_beveled_box(bm, (width * 0.84, 0.26, 0.22), center=(0.0, -hl + 0.06, bumper_z), bevel=0.085, bevel_segs=3, mat_idx=2 if body_style in ("van", "suv") else 0)
    _add_beveled_box(bm, (width * 0.86, 0.24, 0.045), center=(0.0, -hl + 0.04, bumper_z + 0.02), bevel=0.020, mat_idx=2)
    tail_z = bumper_z + 0.24
    for sx in (-1.0, 1.0):
        # Wraparound curved rear taillight housing + clear reverse lens + angled corner marker!
        _add_beveled_box(bm, (width * 0.22, 0.12, 0.16), center=(sx * (width * 0.305), -hl + 0.095, tail_z), rot_deg=(0.0, 0.0, sx * -14.0), bevel=0.028, bevel_segs=2, mat_idx=6)
        _add_beveled_box(bm, (width * 0.075, 0.10, 0.060), center=(sx * (width * 0.205), -hl + 0.070, tail_z - 0.022), bevel=0.014, mat_idx=4)
    # Recessed dark rear license-plate cove + chrome trunk trim lip + sculpted license plates
    _add_beveled_box(bm, (0.44, 0.04, 0.20), center=(0.0, -hl + 0.055, tail_z - 0.02), bevel=0.015, mat_idx=2)
    _add_beveled_box(bm, (width * 0.44, 0.035, 0.028), center=(0.0, -hl + 0.052, tail_z + 0.075), bevel=0.008, mat_idx=3)
    _add_beveled_box(bm, (0.31, 0.02, 0.15), center=(0.0, hl + 0.088, bumper_z - 0.01), mat_idx=3)
    _add_beveled_box(bm, (0.31, 0.02, 0.15), center=(0.0, -hl + 0.032, tail_z - 0.02), mat_idx=3)

    # --- 9. Special Kits (NYC Taxi Topper, NYPD Pushbar + Lightbar + Spotlights, SUV Roof Rack, Van Ladder Rack) ---
    if livery_kit == "taxi":
        sign_y = 0.02 * hl
        _add_beveled_box(bm, (0.68, 0.28, 0.055), center=(0.0, sign_y, height + 0.045), bevel=0.018, mat_idx=2)
        _add_beveled_box(bm, (0.62, 0.22, 0.16), center=(0.0, sign_y, height + 0.125), bevel=0.028, mat_idx=7)
        _add_beveled_box(bm, (0.64, 0.05, 0.17), center=(0.0, sign_y, height + 0.125), bevel=0.012, mat_idx=2)
        _add_cylinder(bm, 0.008, 0.004, 0.65, segs=6, center=(hw * 0.80, -hl * 0.72, belt_z + 0.36), rot_deg=(-12.0, 0.0, 0.0), mat_idx=11)
    elif livery_kit == "nypd":
        for sx in (-1.0, 1.0):
            _add_beveled_box(bm, (0.06, 0.22, 0.56), center=(sx * 0.34, hl + 0.12, bumper_z + 0.16), bevel=0.014, mat_idx=2)
        for hz in (bumper_z + 0.05, bumper_z + 0.34):
            _add_beveled_box(bm, (0.76, 0.07, 0.06), center=(0.0, hl + 0.20, hz), bevel=0.012, mat_idx=2)
        lb_y = 0.02 * hl
        _add_beveled_box(bm, (1.18, 0.26, 0.05), center=(0.0, lb_y, height + 0.05), bevel=0.012, mat_idx=2)
        _add_beveled_box(bm, (0.42, 0.24, 0.105), center=(-0.36, lb_y, height + 0.11), bevel=0.022, mat_idx=8)
        _add_beveled_box(bm, (0.28, 0.24, 0.105), center=(0.0, lb_y, height + 0.11), bevel=0.022, mat_idx=4)
        _add_beveled_box(bm, (0.42, 0.24, 0.105), center=(0.36, lb_y, height + 0.11), bevel=0.022, mat_idx=9)
        _add_cylinder(bm, 0.07, 0.05, 0.10, segs=12, center=(-hw * 0.88, y_gh_bf - 0.12, belt_z + 0.24), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
        _add_cylinder(bm, 0.06, 0.06, 0.02, segs=12, center=(-hw * 0.88, y_gh_bf - 0.07, belt_z + 0.24), rot_deg=(90.0, 0.0, 0.0), mat_idx=4)
        for ax in (-0.32, 0.32):
            _add_cylinder(bm, 0.007, 0.004, 0.72, segs=6, center=(ax, -hl * 0.78, belt_z + 0.40), mat_idx=11)
    elif body_style == "suv":
        for sx in (-1.0, 1.0):
            _add_beveled_box(bm, (0.05, length * 0.48, 0.05), center=(sx * (w_roof * 0.84), -0.22 * hl, height + 0.07), bevel=0.012, mat_idx=2)
            for ry in (-0.64 * hl, -0.20 * hl, 0.20 * hl):
                _add_beveled_box(bm, (0.05, 0.09, 0.08), center=(sx * (w_roof * 0.84), ry, height + 0.03), mat_idx=2)
            _add_beveled_box(bm, (0.14, (front_axle_y - rear_axle_y) * 0.66, 0.05), center=(sx * (hw + 0.02), (front_axle_y + rear_axle_y) * 0.5, ground_clr - 0.02), bevel=0.012, mat_idx=2)
    elif body_style == "van":
        for sx in (-1.0, 1.0):
            _add_beveled_box(bm, (0.04, length * 0.62, 0.04), center=(sx * (w_roof * 0.86), -0.18 * hl, height + 0.10), mat_idx=11)
        for ry in (-0.75 * hl, -0.35 * hl, 0.05 * hl, 0.40 * hl):
            _add_beveled_box(bm, (w_roof * 1.78, 0.045, 0.045), center=(0.0, ry, height + 0.10), mat_idx=11)
            for sx in (-1.0, 1.0):
                _add_beveled_box(bm, (0.04, 0.04, 0.11), center=(sx * (w_roof * 0.86), ry, height + 0.05), mat_idx=2)
        _add_beveled_box(bm, (0.03, 0.03, height - ground_clr - 0.30), center=(0.0, -hl + 0.01, (ground_clr + height) * 0.5), mat_idx=2)

    livery_bounds = (Vector((-hw, -hl, ground_clr)), Vector((hw, hl, height)))
    body_obj = _finalize_mesh_object(
        "ChassisBody",
        bm,
        mat_list,
        smooth=True,
        smooth_angle_deg=38.0,
        side_livery=True,
        livery_bounds=livery_bounds,
    )

    track_x = hw - wheel_w * 0.40
    wheel_specs = [
        ("Wheel_FL", (-track_x, front_axle_y, wheel_r), -1.0),
        ("Wheel_FR", ( track_x, front_axle_y, wheel_r),  1.0),
        ("Wheel_RL", (-track_x, rear_axle_y,  wheel_r), -1.0),
        ("Wheel_RR", ( track_x, rear_axle_y,  wheel_r),  1.0),
    ]
    for wname, wpos, ssign in wheel_specs:
        build_wheel_object(
            wname,
            radius=wheel_r,
            width=wheel_w,
            center_xyz=wpos,
            side_sign=ssign,
            mats=mats_local,
            parent=body_obj,
            military=(body_style == "suv" or livery_kit == "nypd"),
            spoke_count=5 if body_style != "van" else 6,
            segs=24,
        )

    export_glb(out_glb)


# ---------------------------------------------------------------------------
# 7. Blackwatch 8x8 Stryker APC Builder (6.8m, 8 wheels, TurretYaw->GunPitch->MuzzlePoint)
# ---------------------------------------------------------------------------
def build_blackwatch_apc(out_glb: pathlib.Path) -> None:
    reset_scene()
    mats = create_common_mats(_GLOBAL_TEX_SETS)
    armor_mat = make_pbr_material("Blackwatch_APC_Armor", _GLOBAL_TEX_SETS["blackwatch_apc"], metallic=0.32, roughness_mul=1.0, normal_strength=0.85)
    mat_list = [armor_mat, mats["trim_black"], mats["gunmetal"], mats["glass"], mats["headlight"], mats["taillight"], mats["tarp_olive"], mats["amber_lens"]]

    L = 6.80
    W = 2.74
    wheel_r = 0.56
    wheel_w = 0.36
    hl = L * 0.5
    hw = W * 0.5
    belly_z = 0.52
    chine_z = 1.18
    deck_z = 2.02

    bm = bmesh.new()

    apc_stations = [
        (-hl,        belly_z + 0.16, chine_z + 0.08, deck_z - 0.04, 0.86, 0.96, 0.84),
        (-hl + 0.25, belly_z,        chine_z,        deck_z,        0.92, 1.00, 0.86),
        ( 0.80,      belly_z,        chine_z,        deck_z,        0.92, 1.00, 0.86),
        ( 1.95,      belly_z + 0.04, chine_z + 0.02, deck_z - 0.06, 0.90, 0.99, 0.84),
        ( 2.95,      belly_z + 0.16, chine_z + 0.10, deck_z - 0.52, 0.84, 0.95, 0.82),
        ( hl,        belly_z + 0.54, chine_z + 0.08, chine_z + 0.18, 0.76, 0.86, 0.78),
    ]
    rings = []
    for y, zb, zc, zd, wbf, wcf, wdf in apc_stations:
        rings.append([
            ( 0.0,       y, zb - 0.08),
            ( hw * wbf * 0.72, y, zb),
            ( hw * wcf,  y, zc),
            ( hw * wdf,  y, zd),
            (-hw * wdf,  y, zd),
            (-hw * wcf,  y, zc),
            (-hw * wbf * 0.72, y, zb),
        ])
    _add_loft_profiles(bm, rings, mat_idx=0, cap_start=True, cap_end=True)

    axle_ys = [2.10, 0.76, -0.70, -2.06]
    for sx in (-1.0, 1.0):
        _add_beveled_box(bm, (0.10, 4.90, 0.70), center=(sx * (hw * 0.95), -0.35, 1.56), bevel=0.025, mat_idx=0)
        for ay in axle_ys:
            _add_beveled_box(bm, (0.40, 1.12, 0.07), center=(sx * (hw * 0.92), ay, wheel_r * 2.04), bevel=0.015, mat_idx=0)
        cage_x = sx * (hw + 0.13)
        for cz in (1.28, 1.44, 1.60, 1.76, 1.92):
            _add_beveled_box(bm, (0.025, 4.70, 0.03), center=(cage_x, -0.42, cz), mat_idx=2)
        for cy in (-2.70, -1.60, -0.50, 0.60, 1.70):
            _add_beveled_box(bm, (0.18, 0.04, 0.68), center=(sx * (hw + 0.05), cy, 1.60), mat_idx=2)
        _add_beveled_box(bm, (0.20, 0.95, 0.42), center=(sx * (hw * 0.98), -1.65, 1.66), bevel=0.02, mat_idx=6)

    _add_beveled_box(bm, (W * 0.76, 0.08, 0.34), center=(0.0, hl - 0.02, chine_z + 0.10), rot_deg=(-22.0, 0.0, 0.0), bevel=0.015, mat_idx=0)
    for sx in (-1.0, 1.0):
        _add_beveled_box(bm, (0.24, 0.18, 0.18), center=(sx * 0.88, hl - 0.24, chine_z + 0.26), bevel=0.015, mat_idx=2)
        _add_beveled_box(bm, (0.16, 0.08, 0.11), center=(sx * 0.88, hl - 0.15, chine_z + 0.26), mat_idx=4)
        _add_cylinder(bm, 0.08, 0.08, 0.10, segs=10, center=(sx * 0.62, hl + 0.02, chine_z - 0.10), rot_deg=(0.0, 90.0, 0.0), mat_idx=2)

    # Front right armored engine louver grille sitting FLUSH on the -24.7 deg upper glacis slope!
    glacis_slope_deg = -math.degrees(math.atan2(0.46, 1.00))
    _add_beveled_box(bm, (0.76, 0.96, 0.06), center=(0.48, 2.42, 1.74), rot_deg=(glacis_slope_deg, 0.0, 0.0), bevel=0.01, mat_idx=1)
    _add_cylinder(bm, 0.10, 0.10, 1.45, segs=12, center=(hw * 0.96, 1.95, 1.56), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)

    # Driver cupola & 3 armored periscopes
    _add_cylinder(bm, 0.36, 0.40, 0.14, segs=14, center=(-0.54, 1.72, deck_z + 0.04), mat_idx=0)
    for ang in (-32.0, 0.0, 32.0):
        rad = math.radians(ang)
        _add_beveled_box(bm, (0.18, 0.08, 0.09), center=(-0.54 + math.sin(rad) * 0.34, 1.72 + math.cos(rad) * 0.34, deck_z + 0.10), rot_deg=(0.0, 0.0, -ang), mat_idx=3)

    # Rear roof hatches, hydraulic troop ramp, twin antennas
    for hx in (-0.48, 0.48):
        _add_beveled_box(bm, (0.64, 1.18, 0.08), center=(hx, -1.65, deck_z + 0.04), bevel=0.015, mat_idx=0)
    _add_beveled_box(bm, (1.68, 0.14, 1.24), center=(0.0, -hl - 0.02, 1.32), bevel=0.025, mat_idx=0)
    for sx in (-1.0, 1.0):
        _add_beveled_box(bm, (0.16, 0.10, 0.12), center=(sx * 1.02, -hl + 0.02, 1.66), mat_idx=5)
        _add_cylinder(bm, 0.012, 0.006, 1.25, segs=6, center=(sx * 0.98, -hl + 0.35, deck_z + 0.60), mat_idx=2)
    for ay in axle_ys:
        _add_cylinder(bm, 0.085, 0.085, W * 0.82, segs=10, center=(0.0, ay, wheel_r), rot_deg=(0.0, 90.0, 0.0), mat_idx=2)

    hull_obj = _finalize_mesh_object("APC_Hull", bm, mat_list, smooth=False, box_uv_scale=0.35)

    track_x = hw - wheel_w * 0.25
    apc_wheels = [
        ("Wheel_FL1", (-track_x, axle_ys[0], wheel_r), -1.0),
        ("Wheel_FR1", ( track_x, axle_ys[0], wheel_r),  1.0),
        ("Wheel_FL2", (-track_x, axle_ys[1], wheel_r), -1.0),
        ("Wheel_FR2", ( track_x, axle_ys[1], wheel_r),  1.0),
        ("Wheel_RL1", (-track_x, axle_ys[2], wheel_r), -1.0),
        ("Wheel_RR1", ( track_x, axle_ys[2], wheel_r),  1.0),
        ("Wheel_RL2", (-track_x, axle_ys[3], wheel_r), -1.0),
        ("Wheel_RR2", ( track_x, axle_ys[3], wheel_r),  1.0),
    ]
    for wname, wpos, ssign in apc_wheels:
        build_wheel_object(wname, wheel_r, wheel_w, wpos, ssign, mats, parent=hull_obj, military=True, segs=20)

    turret_pivot = (0.0, 0.32, deck_z + 0.04)
    bm_t = bmesh.new()
    _add_cylinder(bm_t, 0.56, 0.50, 0.18, segs=16, center=(0.0, 0.0, 0.09), mat_idx=0)
    _add_beveled_box(bm_t, (0.72, 0.78, 0.42), center=(0.0, -0.06, 0.36), bevel=0.025, mat_idx=0)
    _add_beveled_box(bm_t, (0.28, 0.46, 0.34), center=(0.48, -0.04, 0.38), bevel=0.02, mat_idx=6)
    _add_beveled_box(bm_t, (0.24, 0.32, 0.30), center=(-0.44, 0.08, 0.40), bevel=0.02, mat_idx=2)
    _add_cylinder(bm_t, 0.07, 0.07, 0.06, segs=12, center=(-0.44, 0.25, 0.42), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)
    for sx in (-1.0, 1.0):
        for k in range(3):
            _add_cylinder(bm_t, 0.036, 0.036, 0.26, segs=8, center=(sx * (0.40 + k * 0.05), 0.24, 0.26 + k * 0.03), rot_deg=(58.0, 0.0, sx * -16.0), mat_idx=2)
    turret_obj = _finalize_mesh_object("TurretYaw", bm_t, mat_list, parent=hull_obj, location=turret_pivot, smooth=False, box_uv_scale=0.6)

    gun_pivot_local = (0.0, 0.28, 0.42)
    bm_g = bmesh.new()
    _add_beveled_box(bm_g, (0.26, 0.56, 0.24), center=(0.0, 0.14, 0.0), bevel=0.02, mat_idx=2)
    _add_cylinder(bm_g, 0.062, 0.052, 0.72, segs=14, center=(0.0, 0.68, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
    _add_cylinder(bm_g, 0.044, 0.036, 1.48, segs=14, center=(0.0, 1.66, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
    _add_beveled_box(bm_g, (0.11, 0.18, 0.09), center=(0.0, 2.44, 0.0), bevel=0.015, mat_idx=1)
    gun_obj = _finalize_mesh_object("GunPitch", bm_g, mat_list, parent=turret_obj, location=gun_pivot_local, smooth=True, box_uv_scale=1.0)

    _add_empty("MuzzlePoint", (0.0, 2.56, 0.0), parent=gun_obj)
    _add_empty("HijackSocket", (0.48, -0.65, deck_z + 0.12), parent=hull_obj)

    export_glb(out_glb)


# ---------------------------------------------------------------------------
# 8. Blackwatch M1A2 Abrams Main Battle Tank Builder (~7.8m hull, ~9.7m gun-forward)
# ---------------------------------------------------------------------------
def build_blackwatch_tank(out_glb: pathlib.Path) -> None:
    reset_scene()
    mats = create_common_mats(_GLOBAL_TEX_SETS)
    armor_mat = make_pbr_material("Blackwatch_Tank_Armor", _GLOBAL_TEX_SETS["blackwatch_tank"], metallic=0.35, roughness_mul=1.0, normal_strength=0.90)
    mat_list = [armor_mat, mats["trim_black"], mats["gunmetal"], mats["glass"], mats["headlight"], mats["taillight"], mats["track"], mats["tarp_olive"]]

    hull_L = 7.80
    hull_W = 3.64
    hl = hull_L * 0.5
    hw = hull_W * 0.5
    track_w = 0.64
    track_x = hw - track_w * 0.52
    belly_z = 0.46
    deck_z = 1.48

    bm = bmesh.new()

    tank_stations = [
        (-hl,        belly_z + 0.24, 1.05, deck_z + 0.08, 0.88, 0.96, 0.92),
        (-hl + 0.28, belly_z,        1.00, deck_z + 0.14, 0.94, 0.99, 0.94),
        (-0.80,      belly_z,        1.00, deck_z + 0.12, 0.96, 1.00, 0.95),
        (-0.30,      belly_z,        1.00, deck_z,        0.96, 1.00, 0.95),
        ( 2.20,      belly_z,        1.00, deck_z - 0.04, 0.96, 1.00, 0.95),
        ( 3.55,      belly_z + 0.08, 0.98, 1.06,          0.94, 0.98, 0.92),
        ( hl,        belly_z + 0.36, 0.92, 0.94,          0.90, 0.95, 0.88),
    ]
    rings = []
    for y, zb, zc, zd, wbf, wcf, wdf in tank_stations:
        rings.append([
            ( 0.0,       y, zb),
            ( hw * wbf * 0.62, y, zb),
            ( hw * wcf,  y, zc),
            ( hw * wdf,  y, zd),
            (-hw * wdf,  y, zd),
            (-hw * wcf,  y, zc),
            (-hw * wbf * 0.62, y, zb),
        ])
    _add_loft_profiles(bm, rings, mat_idx=0, cap_start=True, cap_end=True)

    for sx in (-1.0, 1.0):
        for k in range(7):
            py = -2.85 + k * 0.96
            _add_beveled_box(bm, (0.14, 0.92, 0.62), center=(sx * (hw + 0.02), py, 1.08), bevel=0.02, mat_idx=0)
            if k >= 2:
                _add_beveled_box(bm, (0.10, 0.72, 0.36), center=(sx * (hw + 0.11), py, 1.06), bevel=0.015, mat_idx=0)
        _add_beveled_box(bm, (track_w + 0.12, 0.65, 0.08), center=(sx * track_x, hl - 0.25, 1.18), rot_deg=(-22.0, 0.0, 0.0), bevel=0.015, mat_idx=0)
        _add_beveled_box(bm, (0.24, 0.20, 0.20), center=(sx * 1.18, hl - 0.45, 1.30), bevel=0.015, mat_idx=2)
        _add_beveled_box(bm, (0.16, 0.08, 0.12), center=(sx * 1.18, hl - 0.36, 1.30), mat_idx=4)
        _add_beveled_box(bm, (0.26, 0.14, 0.16), center=(sx * 1.24, -hl - 0.02, 1.38), mat_idx=2)
        _add_beveled_box(bm, (0.16, 0.06, 0.09), center=(sx * 1.24, -hl - 0.07, 1.38), mat_idx=5)

    _add_beveled_box(bm, (0.68, 0.78, 0.18), center=(0.0, 2.38, deck_z + 0.02), bevel=0.03, mat_idx=0)
    for px in (-0.18, 0.0, 0.18):
        _add_beveled_box(bm, (0.12, 0.08, 0.07), center=(px, 2.76, deck_z + 0.05), mat_idx=3)

    for k in range(6):
        _add_beveled_box(bm, (1.85, 0.16, 0.06), center=(0.0, -1.65 - k * 0.32, deck_z + 0.15), bevel=0.01, mat_idx=1)
    _add_beveled_box(bm, (1.60, 0.12, 0.52), center=(0.0, -hl - 0.02, 1.14), mat_idx=1)

    rw_r = 0.34
    track_thick = 0.07
    rw_z = rw_r + track_thick
    for sx in (-1.0, 1.0):
        tx = sx * track_x
        for wi in range(7):
            wy = -2.42 + wi * 0.80
            _add_cylinder(bm, rw_r, rw_r, track_w * 0.86, segs=16, center=(tx, wy, rw_z), rot_deg=(0.0, 90.0, 0.0), mat_idx=1)
            _add_cylinder(bm, rw_r * 0.62, rw_r * 0.62, track_w * 0.90, segs=12, center=(tx, wy, rw_z), rot_deg=(0.0, 90.0, 0.0), mat_idx=0)
        _add_cylinder(bm, 0.36, 0.36, track_w * 0.88, segs=16, center=(tx, -3.28, 0.72), rot_deg=(0.0, 90.0, 0.0), mat_idx=2)
        _add_cylinder(bm, 0.34, 0.34, track_w * 0.88, segs=16, center=(tx,  3.22, 0.74), rot_deg=(0.0, 90.0, 0.0), mat_idx=2)

        _add_beveled_box(bm, (track_w, 5.10, track_thick), center=(tx, -0.02, track_thick * 0.5), bevel=0.012, mat_idx=6)
        _add_beveled_box(bm, (track_w, 6.50, track_thick), center=(tx, -0.04, 1.06), bevel=0.012, mat_idx=6)
        _add_beveled_box(bm, (track_w, 1.06, track_thick), center=(tx,  2.88, 0.38), rot_deg=(36.0, 0.0, 0.0), bevel=0.01, mat_idx=6)
        _add_beveled_box(bm, (track_w, 1.06, track_thick), center=(tx, -2.92, 0.38), rot_deg=(-36.0, 0.0, 0.0), bevel=0.01, mat_idx=6)
        _add_cylinder(bm, 0.39, 0.39, track_w, segs=12, center=(tx,  3.22, 0.74), rot_deg=(0.0, 90.0, 0.0), mat_idx=6)
        _add_cylinder(bm, 0.41, 0.41, track_w, segs=12, center=(tx, -3.28, 0.72), rot_deg=(0.0, 90.0, 0.0), mat_idx=6)
        for gi in range(18):
            gy = -2.45 + gi * 0.285
            _add_beveled_box(bm, (track_w + 0.02, 0.09, 0.025), center=(tx, gy, 0.015), mat_idx=1)

    hull_obj = _finalize_mesh_object("Tank_Hull", bm, mat_list, smooth=False, box_uv_scale=0.30)

    turret_pivot = (0.0, 0.25, deck_z + 0.02)
    bm_t = bmesh.new()

    turret_stations = [
        (-2.55, 0.24, 0.88, 1.18, 1.04),
        (-1.25, 0.06, 0.94, 1.54, 1.24),
        ( 0.45, 0.02, 0.96, 1.62, 1.28),
        ( 1.55, 0.06, 0.90, 1.38, 1.05),
        ( 2.18, 0.16, 0.76, 0.82, 0.68),
    ]
    t_rings = []
    for y, zb, zt, wb, wt in turret_stations:
        t_rings.append([
            ( 0.0, y, zb),
            ( wb,  y, zb + 0.08),
            ( wt,  y, zt),
            (-wt,  y, zt),
            (-wb,  y, zb + 0.08),
        ])
    _add_loft_profiles(bm_t, t_rings, mat_idx=0, cap_start=True, cap_end=True)

    _add_cylinder(bm_t, 1.18, 1.18, 0.16, segs=20, center=(0.0, 0.0, 0.04), mat_idx=2)

    # Bustle stowage rack & gear
    _add_beveled_box(bm_t, (2.15, 0.56, 0.06), center=(0.0, -2.86, 0.34), mat_idx=2)
    for rz in (0.56, 0.82):
        _add_beveled_box(bm_t, (2.18, 0.04, 0.04), center=(0.0, -3.14, rz), mat_idx=2)
    for rx in (-1.06, -0.35, 0.35, 1.06):
        _add_beveled_box(bm_t, (0.04, 0.04, 0.52), center=(rx, -3.14, 0.58), mat_idx=2)
    _add_beveled_box(bm_t, (0.68, 0.42, 0.36), center=(-0.54, -2.84, 0.56), bevel=0.02, mat_idx=7)
    _add_beveled_box(bm_t, (0.52, 0.38, 0.34), center=( 0.42, -2.84, 0.54), bevel=0.02, mat_idx=0)
    _add_cylinder(bm_t, 0.16, 0.16, 0.82, segs=10, center=(0.0, -2.92, 0.90), rot_deg=(0.0, 90.0, 0.0), mat_idx=7)

    # Cupolas, CITV, gunner sight, pintle .50 cal
    _add_cylinder(bm_t, 0.42, 0.44, 0.22, segs=16, center=(0.56, -0.18, 1.04), mat_idx=0)
    _add_cylinder(bm_t, 0.36, 0.36, 0.06, segs=16, center=(0.56, -0.18, 1.18), mat_idx=2)
    _add_cylinder(bm_t, 0.36, 0.36, 0.10, segs=14, center=(-0.56, -0.26, 0.98), mat_idx=0)
    _add_cylinder(bm_t, 0.20, 0.20, 0.32, segs=12, center=(-0.62, 0.54, 1.08), mat_idx=0)
    _add_beveled_box(bm_t, (0.18, 0.08, 0.14), center=(-0.62, 0.72, 1.12), mat_idx=3)
    _add_beveled_box(bm_t, (0.44, 0.58, 0.30), center=(0.66, 1.08, 1.00), bevel=0.025, mat_idx=0)
    _add_beveled_box(bm_t, (0.28, 0.06, 0.18), center=(0.66, 1.38, 1.00), mat_idx=3)

    _add_beveled_box(bm_t, (0.12, 0.52, 0.14), center=(0.74, 0.14, 1.30), bevel=0.015, mat_idx=2)
    _add_cylinder(bm_t, 0.025, 0.022, 0.92, segs=10, center=(0.74, 0.82, 1.32), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
    _add_beveled_box(bm_t, (0.14, 0.24, 0.18), center=(0.88, 0.12, 1.28), mat_idx=7)

    for sx in (-1.0, 1.0):
        for k in range(4):
            _add_cylinder(bm_t, 0.042, 0.042, 0.32, segs=8, center=(sx * (1.28 + k * 0.045), 1.32 - k * 0.06, 0.62 + (k % 2) * 0.07), rot_deg=(54.0, 0.0, sx * -24.0), mat_idx=2)
        _add_cylinder(bm_t, 0.012, 0.005, 1.30, segs=6, center=(sx * 0.92, -2.28, 1.50), mat_idx=2)

    turret_obj = _finalize_mesh_object("TurretYaw", bm_t, mat_list, parent=hull_obj, location=turret_pivot, smooth=False, box_uv_scale=0.45)

    # Authentic M1A2 120mm cannon length (overall gun-forward ~9.7m, hull 7.8m!)
    gun_pivot_local = (0.0, 1.98, 0.48)
    bm_g = bmesh.new()
    _add_beveled_box(bm_g, (0.76, 0.56, 0.44), center=(0.0, 0.08, 0.0), bevel=0.04, mat_idx=0)
    _add_cylinder(bm_g, 0.135, 0.122, 1.15, segs=18, center=(0.0, 0.80, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
    _add_cylinder(bm_g, 0.195, 0.195, 0.74, segs=18, center=(0.0, 1.72, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
    _add_cylinder(bm_g, 0.130, 0.195, 0.14, segs=18, center=(0.0, 1.30, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
    _add_cylinder(bm_g, 0.195, 0.105, 0.14, segs=18, center=(0.0, 2.14, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
    _add_cylinder(bm_g, 0.102, 0.092, 1.55, segs=18, center=(0.0, 2.98, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
    _add_cylinder(bm_g, 0.112, 0.112, 0.12, segs=18, center=(0.0, 3.74, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
    _add_cylinder(bm_g, 0.068, 0.068, 0.08, segs=14, center=(0.0, 3.80, 0.0), rot_deg=(90.0, 0.0, 0.0), mat_idx=1)
    _add_beveled_box(bm_g, (0.03, 0.04, 0.13), center=(0.0, 3.72, 0.13), mat_idx=2)

    gun_obj = _finalize_mesh_object("GunPitch", bm_g, mat_list, parent=turret_obj, location=gun_pivot_local, smooth=True, box_uv_scale=0.8)

    _add_empty("BarrelMuzzle", (0.0, 3.86, 0.0), parent=gun_obj)
    _add_empty("HijackSocket", (0.56, -0.18, 1.24), parent=turret_obj)

    export_glb(out_glb)


# ---------------------------------------------------------------------------
# 9. Blackwatch AH-64D Apache Gunship Builder (~14.5m, matching rooftop_skyline.jpg!)
# ---------------------------------------------------------------------------
def build_blackwatch_heli(out_glb: pathlib.Path) -> None:
    reset_scene()
    mats = create_common_mats(_GLOBAL_TEX_SETS)
    armor_mat = make_pbr_material("Blackwatch_Heli_Armor", _GLOBAL_TEX_SETS["blackwatch_heli"], metallic=0.34, roughness_mul=1.0, normal_strength=0.78)
    # 0=armor, 1=glass, 2=trim_black, 3=gunmetal, 4=tire, 5=nav_red, 6=nav_green, 7=missile_band, 8=headlight, 9=blade_carbon
    mat_list = [
        armor_mat,
        mats["glass"],
        mats["trim_black"],
        mats["gunmetal"],
        mats["tire"],
        mats["nav_red"],
        mats["nav_green"],
        mats["missile_band"],
        mats["headlight"],
        mats["blade_carbon"],
    ]

    wheel_r = 0.34
    bm = bmesh.new()

    # Exact ~14.5m AH-64D Apache fuselage + lower-slung tail boom (compact sturdy tailwheel, realistic stance!)
    heli_stations = [
        (-7.35, 1.22, 1.48, 1.72, 0.11, 0.17, 0.11),  # Tail gearbox root
        (-5.80, 1.18, 1.52, 1.84, 0.19, 0.30, 0.18),  # Aft tail boom
        (-3.30, 1.06, 1.56, 2.08, 0.32, 0.48, 0.30),  # Mid tail boom
        (-1.35, 0.90, 1.62, 2.38, 0.50, 0.72, 0.46),  # Rear fuselage transition
        ( 0.00, 0.80, 1.60, 2.52, 0.64, 0.86, 0.56),  # Wing/gearbox root
        ( 1.55, 0.80, 1.62, 2.58, 0.64, 0.85, 0.54),  # Rear pilot cockpit station
        ( 2.95, 0.84, 1.56, 2.28, 0.58, 0.76, 0.48),  # Step down to gunner station
        ( 4.40, 0.92, 1.46, 1.98, 0.46, 0.64, 0.40),  # Forward nose avionics
        ( 5.55, 1.06, 1.38, 1.68, 0.32, 0.44, 0.26),  # Taper before TADS
        ( 6.08, 1.18, 1.36, 1.52, 0.18, 0.24, 0.16),  # Nose tip
    ]
    h_rings = []
    for y, zb, zm, zt, wb, wm, wt in heli_stations:
        h_rings.append([
            ( 0.0, y, zb),
            ( wb,  y, zb + 0.07),
            ( wm,  y, zm),
            ( wt,  y, zt),
            (-wt,  y, zt),
            (-wm,  y, zm),
            (-wb,  y, zb + 0.07),
        ])
    _add_loft_profiles(bm, h_rings, mat_idx=0, cap_start=True, cap_end=True)

    # Angular EFAB side avionics sponsons
    for sx in (-1.0, 1.0):
        _add_beveled_box(bm, (0.44, 3.65, 0.52), center=(sx * 0.84, 2.38, 1.10), bevel=0.05, mat_idx=0)
        _add_beveled_box(bm, (0.34, 0.92, 0.38), center=(sx * 0.74, 4.48, 1.12), rot_deg=(0.0, 0.0, sx * -16.0), bevel=0.04, mat_idx=0)

    # Continuous Faceted Armored Tandem Glass Canopy (lofted smoothly from pilot roof down to gunner windshield!)
    canopy_stations = [
        (1.22, 2.10, 2.66, 0.58, 0.46),
        (2.45, 2.02, 2.64, 0.56, 0.44),
        (3.05, 1.90, 2.38, 0.54, 0.42),
        (4.15, 1.76, 2.26, 0.48, 0.38),
        (4.78, 1.66, 1.88, 0.40, 0.30),
    ]
    c_rings = []
    for y, zb, zt, wb, wt in canopy_stations:
        c_rings.append([
            ( wb, y, zb),
            ( wt, y, zt),
            (-wt, y, zt),
            (-wb, y, zb),
        ])
    _add_loft_profiles(bm, c_rings, mat_idx=1, cap_start=True, cap_end=True)

    # Thick matte-black armored canopy frame bows & roof spine + sculpted tandem armored pilot/gunner seats!
    for cy, cz, cw, ch, cp in (
        (1.26, 2.40, 1.16, 0.62, 0.0),
        (2.48, 2.38, 1.12, 0.62, 12.0),
        (3.10, 2.16, 1.08, 0.52, 14.0),
        (4.16, 2.04, 0.98, 0.48, 18.0),
    ):
        _add_beveled_box(bm, (cw, 0.07, ch), center=(0.0, cy, cz), rot_deg=(cp, 0.0, 0.0), mat_idx=2)
    # Tandem armored cockpit bucket seats & instrument glare shields visible behind glossy dark glass!
    _add_beveled_box(bm, (0.58, 0.22, 0.72), center=(0.0, 1.72, 2.22), rot_deg=(-12.0, 0.0, 0.0), bevel=0.03, mat_idx=2)
    _add_beveled_box(bm, (0.54, 0.22, 0.64), center=(0.0, 3.24, 1.98), rot_deg=(-14.0, 0.0, 0.0), bevel=0.03, mat_idx=2)
    _add_beveled_box(bm, (0.64, 0.34, 0.18), center=(0.0, 4.18, 1.94), bevel=0.02, mat_idx=2)
    _add_beveled_box(bm, (0.08, 1.24, 0.07), center=(0.0, 1.86, 2.66), mat_idx=2)
    _add_beveled_box(bm, (0.08, 1.16, 0.07), center=(0.0, 3.60, 2.34), rot_deg=(-8.0, 0.0, 0.0), mat_idx=2)

    # Nose TADS/PNVS Dual Optical Targeting Turret
    _add_cylinder(bm, 0.23, 0.23, 0.32, segs=14, center=(0.0, 5.96, 1.36), mat_idx=3)
    _add_cylinder(bm, 0.13, 0.13, 0.22, segs=12, center=(0.0, 5.92, 1.62), mat_idx=3)
    for lx in (-0.095, 0.095):
        _add_cylinder(bm, 0.06, 0.06, 0.08, segs=12, center=(lx, 6.14, 1.36), rot_deg=(90.0, 0.0, 0.0), mat_idx=1)
    _add_cylinder(bm, 0.052, 0.052, 0.08, segs=10, center=(0.0, 6.06, 1.62), rot_deg=(90.0, 0.0, 0.0), mat_idx=1)

    # Twin Side-Mounted T700 Turbine Nacelles + IR Exhausts
    for sx in (-1.0, 1.0):
        ex = sx * 0.94
        _add_cylinder(bm, 0.33, 0.31, 2.80, segs=16, center=(ex, 0.32, 2.28), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
        _add_cylinder(bm, 0.29, 0.33, 0.26, segs=16, center=(ex, 1.80, 2.28), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)
        _add_cylinder(bm, 0.21, 0.21, 0.10, segs=14, center=(ex, 1.92, 2.28), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
        _add_beveled_box(bm, (0.46, 0.74, 0.32), center=(ex + sx * 0.06, -1.28, 2.26), bevel=0.03, mat_idx=3)

    # Downward-Canted Stub Wings + 2 Outer Hydra Rocket Pods + 2 Inner 4-Rail Hellfire Racks (8 Missiles!)
    for sx in (-1.0, 1.0):
        _add_beveled_box(bm, (2.18, 1.06, 0.15), center=(sx * 1.66, 0.86, 1.72), rot_deg=(0.0, sx * 8.0, sx * -6.0), bevel=0.03, mat_idx=0)
        _add_beveled_box(bm, (0.17, 0.88, 0.20), center=(sx * 2.76, 0.80, 1.56), bevel=0.025, mat_idx=0)
        _add_beveled_box(bm, (0.10, 0.12, 0.08), center=(sx * 2.84, 1.18, 1.58), mat_idx=(5 if sx < 0 else 6))

        in_x = sx * 1.60
        _add_beveled_box(bm, (0.12, 0.68, 0.30), center=(in_x, 0.92, 1.52), mat_idx=3)
        _add_beveled_box(bm, (0.56, 0.40, 0.08), center=(in_x, 0.92, 1.35), mat_idx=3)
        for mx_off in (-0.21, 0.21):
            for mz_off in (1.27, 1.04):
                mx = in_x + mx_off
                _add_cylinder(bm, 0.065, 0.065, 1.48, segs=10, center=(mx, 1.02, mz_off), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
                _add_cylinder(bm, 0.065, 0.015, 0.22, segs=10, center=(mx, 1.86, mz_off), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)
                _add_cylinder(bm, 0.068, 0.068, 0.09, segs=10, center=(mx, 1.50, mz_off), rot_deg=(90.0, 0.0, 0.0), mat_idx=7)
                _add_beveled_box(bm, (0.21, 0.22, 0.016), center=(mx, 0.42, mz_off), mat_idx=3)
                _add_beveled_box(bm, (0.016, 0.22, 0.21), center=(mx, 0.42, mz_off), mat_idx=3)

        out_x = sx * 2.38
        _add_beveled_box(bm, (0.12, 0.64, 0.28), center=(out_x, 0.86, 1.42), mat_idx=3)
        _add_cylinder(bm, 0.20, 0.20, 1.52, segs=16, center=(out_x, 0.96, 1.14), rot_deg=(90.0, 0.0, 0.0), mat_idx=0)
        _add_cylinder(bm, 0.18, 0.15, 0.13, segs=14, center=(out_x, 1.76, 1.14), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)

    # Vertical Swept Tail Fin + Horizontal Stabilator
    _add_beveled_box(bm, (0.20, 1.12, 2.08), center=(0.0, -7.05, 2.42), rot_deg=(-22.0, 0.0, 0.0), bevel=0.04, mat_idx=0)
    _add_beveled_box(bm, (0.24, 0.52, 0.24), center=(0.0, -7.42, 3.42), bevel=0.04, mat_idx=3)
    _add_beveled_box(bm, (3.15, 0.64, 0.09), center=(0.0, -6.92, 1.38), rot_deg=(4.0, 0.0, 0.0), bevel=0.025, mat_idx=0)

    # Wheeled Landing Gear — Compact sturdy angled main oleos + compact tailwheel fork (grounded at Z = 0.0!)
    for sx in (-1.0, 1.0):
        _add_cylinder(bm, 0.065, 0.065, 0.96, segs=10, center=(sx * 0.94, 1.62, 0.64), rot_deg=(0.0, sx * 26.0, 0.0), mat_idx=3)
        _add_cylinder(bm, 0.045, 0.045, 0.72, segs=8, center=(sx * 0.90, 1.24, 0.60), rot_deg=(-36.0, sx * 18.0, 0.0), mat_idx=3)
        _add_cylinder(bm, wheel_r, wheel_r, 0.24, segs=18, center=(sx * 1.14, 1.62, wheel_r), rot_deg=(0.0, 90.0, 0.0), mat_idx=4)
        _add_cylinder(bm, wheel_r * 0.52, wheel_r * 0.52, 0.26, segs=12, center=(sx * 1.14, 1.62, wheel_r), rot_deg=(0.0, 90.0, 0.0), mat_idx=3)

    # Sturdy compact angled tailwheel fork right beneath lower vertical tail keel (Z=0.0 .. 1.24m!)
    tail_wr = 0.19
    _add_beveled_box(bm, (0.14, 0.36, 0.42), center=(0.0, -7.12, 1.10), rot_deg=(-18.0, 0.0, 0.0), bevel=0.02, mat_idx=0)
    _add_cylinder(bm, 0.055, 0.045, 0.88, segs=10, center=(0.0, -7.24, 0.62), rot_deg=(16.0, 0.0, 0.0), mat_idx=3)
    _add_cylinder(bm, tail_wr, tail_wr, 0.16, segs=14, center=(0.0, -7.36, tail_wr), rot_deg=(0.0, 90.0, 0.0), mat_idx=4)

    # Main Rotor Gearbox Mast Fairing + Landing Light + Wire Cutter
    _add_cylinder(bm, 0.40, 0.32, 0.54, segs=16, center=(0.0, 0.80, 2.74), mat_idx=0)
    _add_cylinder(bm, 0.14, 0.14, 0.10, segs=12, center=(0.0, 2.78, 0.78), mat_idx=8)
    _add_beveled_box(bm, (0.04, 0.34, 0.30), center=(0.0, 2.55, 2.76), rot_deg=(28.0, 0.0, 0.0), mat_idx=2)

    fuselage_obj = _finalize_mesh_object("Heli_Fuselage", bm, mat_list, smooth=False, box_uv_scale=0.22)

    # Chin M230 30mm Chain Gun (`GunPitch`)
    gun_pivot = (0.0, 3.96, 0.78)
    bm_g = bmesh.new()
    _add_cylinder(bm_g, 0.21, 0.19, 0.20, segs=14, center=(0.0, 0.0, -0.05), mat_idx=3)
    _add_beveled_box(bm_g, (0.22, 0.64, 0.20), center=(0.0, 0.16, -0.16), bevel=0.02, mat_idx=3)
    _add_cylinder(bm_g, 0.040, 0.034, 1.40, segs=12, center=(0.0, 1.12, -0.16), rot_deg=(90.0, 0.0, 0.0), mat_idx=3)
    _add_cylinder(bm_g, 0.052, 0.052, 0.15, segs=10, center=(0.0, 1.82, -0.16), rot_deg=(90.0, 0.0, 0.0), mat_idx=2)
    gun_obj = _finalize_mesh_object("GunPitch", bm_g, mat_list, parent=fuselage_obj, location=gun_pivot, smooth=True, box_uv_scale=1.0)
    _add_empty("MuzzlePoint", (0.0, 1.92, -0.16), parent=gun_obj)

    # Articulated Main Rotor (`MainRotor` + Longbow fire-control radar dome, total heli length ~14.5m!)
    main_hub = (0.0, 0.80, 3.16)
    bm_mr = bmesh.new()
    _add_cylinder(bm_mr, 0.14, 0.14, 0.40, segs=14, center=(0.0, 0.0, -0.12), mat_idx=3)
    _add_cylinder(bm_mr, 0.34, 0.32, 0.18, segs=16, center=(0.0, 0.0, 0.04), mat_idx=3)
    blade_len = 5.95
    for bi in range(4):
        ang_deg = bi * 90.0 + 45.0
        rad = math.radians(ang_deg)
        _add_beveled_box(bm_mr, (0.62, 0.16, 0.08), center=(math.cos(rad) * 0.54, math.sin(rad) * 0.54, 0.04), rot_deg=(0.0, 0.0, ang_deg), bevel=0.015, mat_idx=3)
        _add_beveled_box(bm_mr, (blade_len, 0.36, 0.038), center=(math.cos(rad) * (0.80 + blade_len * 0.5), math.sin(rad) * (0.80 + blade_len * 0.5), 0.04), rot_deg=(5.0, 0.0, ang_deg), bevel=0.012, mat_idx=9)
        _add_beveled_box(bm_mr, (0.20, 0.37, 0.040), center=(math.cos(rad) * (0.80 + blade_len - 0.22), math.sin(rad) * (0.80 + blade_len - 0.22), 0.04), rot_deg=(5.0, 0.0, ang_deg), mat_idx=7)

    # Iconic AH-64D Longbow Radar Mast Dome
    _add_cylinder(bm_mr, 0.11, 0.11, 0.42, segs=12, center=(0.0, 0.0, 0.30), mat_idx=3)
    _add_cylinder(bm_mr, 0.62, 0.58, 0.32, segs=20, center=(0.0, 0.0, 0.64), mat_idx=0)
    _add_cylinder(bm_mr, 0.58, 0.40, 0.14, segs=20, center=(0.0, 0.0, 0.86), mat_idx=0)
    _finalize_mesh_object("MainRotor", bm_mr, mat_list, parent=fuselage_obj, location=main_hub, smooth=True, smooth_angle_deg=40.0, box_uv_scale=0.5)

    # Articulated 4-Blade X-Scissors Tail Rotor (`TailRotor`)
    tail_hub = (-0.24, -7.28, 2.98)
    bm_tr = bmesh.new()
    _add_cylinder(bm_tr, 0.13, 0.11, 0.26, segs=12, center=(0.02, 0.0, 0.0), rot_deg=(0.0, 90.0, 0.0), mat_idx=3)
    for ang_deg, x_off in ((0.0, -0.06), (180.0, -0.06), (60.0, -0.14), (240.0, -0.14)):
        rad = math.radians(ang_deg)
        _add_beveled_box(bm_tr, (0.030, 1.26, 0.15), center=(x_off, math.cos(rad) * 0.68, math.sin(rad) * 0.68), rot_deg=(ang_deg, 0.0, 0.0), bevel=0.008, mat_idx=9)
    _finalize_mesh_object("TailRotor", bm_tr, mat_list, parent=fuselage_obj, location=tail_hub, smooth=True, smooth_angle_deg=40.0, box_uv_scale=1.0)

    _add_empty("HijackSocket", (0.74, 2.15, 2.22), parent=fuselage_obj)

    export_glb(out_glb)


# ---------------------------------------------------------------------------
# 10. Grounding, Export, Cycles Preview & Binary GLB Verification
# ---------------------------------------------------------------------------
def _ground_scene_to_z0() -> None:
    bpy.context.view_layer.update()
    min_z = float("inf")
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            for v in obj.data.vertices:
                wz = (obj.matrix_world @ v.co).z
                if wz < min_z:
                    min_z = wz
    if math.isfinite(min_z) and abs(min_z) > 1e-5:
        for obj in bpy.data.objects:
            if obj.parent is None:
                obj.location.z -= min_z
        bpy.context.view_layer.update()


def export_glb(out_path: pathlib.Path) -> None:
    _ground_scene_to_z0()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.file.pack_all()
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_normals=True,
        export_texcoords=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_cameras=False,
        export_lights=False,
    )


def render_glb_preview(glb_path: pathlib.Path, out_png: pathlib.Path) -> None:
    reset_scene()
    bpy.ops.import_scene.gltf(filepath=str(glb_path))
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 16
    scene.cycles.use_denoising = False
    scene.render.resolution_x = 640
    scene.render.resolution_y = 400
    scene.render.filepath = str(out_png)

    bpy.ops.mesh.primitive_plane_add(size=80.0, location=(0.0, 0.0, -0.002))
    gmat = make_solid_material("PreviewAsphalt", (0.22, 0.23, 0.25, 1.0), metallic=0.0, roughness=0.88)
    bpy.context.active_object.data.materials.append(gmat)

    pts = []
    for o in bpy.data.objects:
        if o.type == "MESH" and o.name != "Plane":
            for c in o.bound_box:
                pts.append(o.matrix_world @ Vector(c))
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    ctr = (mn + mx) * 0.5
    sz = mx - mn
    dist = max(sz.length * 0.92, 3.0)

    cam_d = bpy.data.cameras.new("Cam")
    cam_d.lens = 42.0
    cam = bpy.data.objects.new("Cam", cam_d)
    scene.collection.objects.link(cam)
    cam.location = ctr + Vector((dist * 0.74, dist * 0.80, dist * 0.34))
    cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    world = bpy.data.worlds.new("Overcast")
    scene.world = world
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.52, 0.56, 0.60, 1.0)
        bg.inputs[1].default_value = 0.85

    sun_d = bpy.data.lights.new("Sun", "SUN")
    sun_d.energy = 3.2
    sun_d.color = (1.0, 0.97, 0.92)
    sun = bpy.data.objects.new("Sun", sun_d)
    scene.collection.objects.link(sun)
    sun.rotation_euler = (math.radians(48), math.radians(15), math.radians(-35))

    bpy.ops.render.render(write_still=True)


def verify_glb_binary(glb_path: pathlib.Path, required_nodes: list[str]) -> dict[str, Any]:
    raw = glb_path.read_bytes()
    magic, version, total_len = struct.unpack_from("<III", raw, 0)
    assert magic == 0x46546C67, f"Invalid glTF magic in {glb_path}"
    json_len, _ = struct.unpack_from("<II", raw, 12)
    gltf = json.loads(raw[20 : 20 + json_len].decode("utf-8"))
    bin_off = 20 + json_len
    bin_len, _ = struct.unpack_from("<II", raw, bin_off)
    bin_blob = raw[bin_off + 8 : bin_off + 8 + bin_len]

    nodes = gltf.get("nodes", [])
    meshes = gltf.get("meshes", [])
    accessors = gltf.get("accessors", [])
    buffer_views = gltf.get("bufferViews", [])
    materials = gltf.get("materials", [])
    images = gltf.get("images", [])

    parent_map: dict[int, int] = {}
    for idx, n in enumerate(nodes):
        for ch in n.get("children", []):
            parent_map[ch] = idx

    def node_local_mat(n: dict[str, Any]) -> np.ndarray:
        if "matrix" in n:
            return np.array(n["matrix"], dtype=np.float64).reshape((4, 4), order="F")
        t = n.get("translation", [0.0, 0.0, 0.0])
        r = n.get("rotation", [0.0, 0.0, 0.0, 1.0])
        s = n.get("scale", [1.0, 1.0, 1.0])
        x, y, z, w = r
        R = np.array([
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w),     2 * (x * z + y * w),     0],
            [2 * (x * y + z * w),     1 - 2 * (x * x + z * z), 2 * (y * z - x * w),     0],
            [2 * (x * z - y * w),     2 * (y * z + x * w),     1 - 2 * (x * x + y * y), 0],
            [0,                       0,                       0,                       1],
        ], dtype=np.float64)
        S = np.diag([s[0], s[1], s[2], 1.0])
        T = np.eye(4, dtype=np.float64)
        T[:3, 3] = t
        return T @ R @ S

    world_mats: dict[int, np.ndarray] = {}
    def get_world(idx: int) -> np.ndarray:
        if idx in world_mats:
            return world_mats[idx]
        lm = node_local_mat(nodes[idx])
        wm = get_world(parent_map[idx]) @ lm if idx in parent_map else lm
        world_mats[idx] = wm
        return wm

    total_tris = 0
    g_min = np.array([1e9, 1e9, 1e9], dtype=np.float64)
    g_max = np.array([-1e9, -1e9, -1e9], dtype=np.float64)

    for ni, n in enumerate(nodes):
        if "mesh" not in n:
            continue
        wm = get_world(ni)
        m = meshes[n["mesh"]]
        for prim in m.get("primitives", []):
            if "indices" in prim:
                total_tris += accessors[prim["indices"]]["count"] // 3
            else:
                total_tris += accessors[prim["attributes"]["POSITION"]]["count"] // 3
            acc = accessors[prim["attributes"]["POSITION"]]
            bv = buffer_views[acc["bufferView"]]
            off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
            stride = bv.get("byteStride", 12)
            cnt = acc["count"]
            if stride == 12:
                verts = np.frombuffer(bin_blob, dtype=np.float32, count=cnt * 3, offset=off).reshape((cnt, 3))
            else:
                verts = np.array([struct.unpack_from("<fff", bin_blob, off + i * stride) for i in range(cnt)], dtype=np.float32)
            ones = np.ones((cnt, 1), dtype=np.float64)
            wverts = (np.hstack([verts.astype(np.float64), ones]) @ wm.T)[:, :3]
            g_min = np.minimum(g_min, wverts.min(axis=0))
            g_max = np.maximum(g_max, wverts.max(axis=0))

    node_names = [n.get("name", "") for n in nodes]
    missing = [rn for rn in required_nodes if rn not in node_names]
    bad_col = [nm for nm in node_names if "-col" in nm.lower() or "collision" in nm.lower()]
    max_emissive = max([max(m.get("emissiveFactor", [0.0, 0.0, 0.0])) for m in materials], default=0.0)
    node_world_pos = {nodes[i].get("name", ""): get_world(i)[:3, 3].tolist() for i in range(len(nodes))}

    # Parent-child checks for hierarchical military vehicles
    name_to_parent = {
        nodes[i].get("name", ""): (nodes[parent_map[i]].get("name", "") if i in parent_map else "")
        for i in range(len(nodes))
    }

    return {
        "file": glb_path.name,
        "size_kb": round(len(raw) / 1024.0, 1),
        "tris": total_tris,
        "dims_m": [round(float(g_max[i] - g_min[i]), 3) for i in range(3)],
        "min_y": round(float(g_min[1]), 4),
        "z_range": [round(float(g_min[2]), 3), round(float(g_max[2]), 3)],
        "packed_images": len(images),
        "materials": len(materials),
        "max_emissive": round(float(max_emissive), 3),
        "missing_nodes": missing,
        "collision_nodes": bad_col,
        "node_parents": {k: name_to_parent.get(k, "") for k in required_nodes if k in name_to_parent},
        "node_positions": {k: [round(v, 3) for v in node_world_pos[k]] for k in required_nodes if k in node_world_pos},
    }


# ---------------------------------------------------------------------------
# 11. Main Orchestrator
# ---------------------------------------------------------------------------
_GLOBAL_TEX_SETS: dict[str, dict[str, pathlib.Path]] = {}

VEHICLE_SPECS: dict[str, dict[str, Any]] = {
    "nyc_taxi": {
        "required_nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"],
        "builder": lambda p: build_civilian_vehicle(
            "nyc_taxi", length=4.80, width=1.88, height=1.50,
            wheel_r=0.34, wheel_w=0.23, front_axle_y=1.42, rear_axle_y=-1.44,
            body_style="crownvic", out_glb=p, livery_kit="taxi",
        ),
    },
    "nyc_sedan": {
        "required_nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"],
        "builder": lambda p: build_civilian_vehicle(
            "nyc_sedan", length=4.60, width=1.82, height=1.44,
            wheel_r=0.33, wheel_w=0.22, front_axle_y=1.36, rear_axle_y=-1.34,
            body_style="sedan", out_glb=p, livery_kit="none",
        ),
    },
    "nyc_suv": {
        "required_nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"],
        "builder": lambda p: build_civilian_vehicle(
            "nyc_suv", length=4.90, width=1.98, height=1.82,
            wheel_r=0.40, wheel_w=0.27, front_axle_y=1.46, rear_axle_y=-1.44,
            body_style="suv", out_glb=p, livery_kit="none",
        ),
    },
    "nyc_van": {
        "required_nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"],
        "builder": lambda p: build_civilian_vehicle(
            "nyc_van", length=5.20, width=2.02, height=2.16,
            wheel_r=0.39, wheel_w=0.26, front_axle_y=1.60, rear_axle_y=-1.52,
            body_style="van", out_glb=p, livery_kit="van",
        ),
    },
    "nypd_cruiser": {
        "required_nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"],
        "builder": lambda p: build_civilian_vehicle(
            "nypd_cruiser", length=4.80, width=1.88, height=1.50,
            wheel_r=0.34, wheel_w=0.23, front_axle_y=1.42, rear_axle_y=-1.44,
            body_style="crownvic", out_glb=p, livery_kit="nypd",
        ),
    },
    "blackwatch_apc": {
        "required_nodes": [
            "Wheel_FL1", "Wheel_FR1", "Wheel_FL2", "Wheel_FR2",
            "Wheel_RL1", "Wheel_RR1", "Wheel_RL2", "Wheel_RR2",
            "TurretYaw", "GunPitch", "MuzzlePoint", "HijackSocket",
        ],
        "builder": build_blackwatch_apc,
    },
    "blackwatch_tank": {
        "required_nodes": ["TurretYaw", "GunPitch", "BarrelMuzzle", "HijackSocket"],
        "builder": build_blackwatch_tank,
    },
    "blackwatch_heli": {
        "required_nodes": ["MainRotor", "TailRotor", "GunPitch", "HijackSocket"],
        "builder": build_blackwatch_heli,
    },
}


def main() -> int:
    parser = argparse.ArgumentParser(description="Build WS3 Prototype vehicle GLBs from CC0 sources.")
    parser.add_argument("--only", type=str, default="", help="Comma-separated subset of vehicle names")
    parser.add_argument("--preview-dir", type=str, default="", help="Optional dir to render 3/4 preview PNGs & contact sheet")
    args = parser.parse_args()

    ensure_cc0_cache()
    for rel in (
        "extracted/car_pack/Car Pack/Blends/Taxi.blend",
        "tank.blend",
        "extracted/helicopter/HelicopterBody.blend",
    ):
        info = inspect_cc0_base_bounds(rel)
        print(f"[CC0 BASE] {rel}: {info}")

    global _GLOBAL_TEX_SETS
    _GLOBAL_TEX_SETS = generate_vehicle_pbr_sets()
    print(f"[PBR] Generated {len(_GLOBAL_TEX_SETS)} weathered 1024x1024 PBR sets in {TEX_GEN_DIR.relative_to(ROOT)}")

    targets = [t.strip() for t in args.only.split(",") if t.strip()] if args.only else list(VEHICLE_SPECS.keys())
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    results = []
    preview_imgs: list[tuple[str, pathlib.Path]] = []

    for name in targets:
        spec = VEHICLE_SPECS[name]
        glb_path = OUT_DIR / f"{name}.glb"
        print(f"[BUILD] {name} -> {glb_path.relative_to(ROOT)}")
        spec["builder"](glb_path)
        rep = verify_glb_binary(glb_path, spec["required_nodes"])
        results.append(rep)
        print(
            f"  [OK] tris={rep['tris']} dims(W,H,L)={rep['dims_m']} min_y={rep['min_y']} "
            f"imgs={rep['packed_images']} max_em={rep['max_emissive']} "
            f"missing={rep['missing_nodes']} col={rep['collision_nodes']} size={rep['size_kb']}KB"
        )
        if args.preview_dir:
            pdir = pathlib.Path(args.preview_dir)
            pdir.mkdir(parents=True, exist_ok=True)
            ppng = pdir / f"preview_{name}.png"
            render_glb_preview(glb_path, ppng)
            preview_imgs.append((name, ppng))

    if preview_imgs and args.preview_dir:
        pdir = pathlib.Path(args.preview_dir)
        cols = 4 if len(preview_imgs) >= 4 else len(preview_imgs)
        rows = math.ceil(len(preview_imgs) / cols)
        sheet = Image.new("RGB", (cols * 640, rows * 400), (24, 26, 28))
        for idx, (nm, pp) in enumerate(preview_imgs):
            im = Image.open(pp).convert("RGB")
            dr = ImageDraw.Draw(im)
            dr.rectangle([8, 8, 220, 34], fill=(15, 18, 20))
            dr.text((16, 14), nm, fill=(230, 230, 225))
            sheet.paste(im, ((idx % cols) * 640, (idx // cols) * 400))
        sheet_path = pdir / "vehicles_contact_sheet_v2.png"
        sheet.save(sheet_path)
        print(f"[PREVIEW] Saved contact sheet: {sheet_path}")

    failed = False
    for r in results:
        if r["missing_nodes"] or r["collision_nodes"]:
            print(f"[FAIL] {r['file']}: missing={r['missing_nodes']} col={r['collision_nodes']}", file=sys.stderr)
            failed = True
        if abs(r["min_y"]) > 0.01:
            print(f"[FAIL] {r['file']}: min_y={r['min_y']} != 0.0", file=sys.stderr)
            failed = True
        if r["tris"] < 3000 or r["tris"] > 12000:
            print(f"[WARN] {r['file']}: tris={r['tris']} outside 3k..12k target!", file=sys.stderr)
        if r["packed_images"] < 3:
            print(f"[FAIL] {r['file']}: packed_images={r['packed_images']} < 3", file=sys.stderr)
            failed = True
        if r["max_emissive"] > 0.15:
            print(f"[FAIL] {r['file']}: max_emissive={r['max_emissive']} > 0.15", file=sys.stderr)
            failed = True

    print(json.dumps(results, indent=2))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
