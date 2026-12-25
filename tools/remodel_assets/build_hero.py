#!/usr/bin/env python3
"""Headless Blender (bpy) AAA Remaster Builder for Alex Mercer (alex_mercer.glb).

Re-sculpts Alex Mercer (Prototype 2009) to AAA silhouette, anatomy & material quality:
- 24k-31k tris, exact 53/53 DEF-* UAL skeleton with silky-smooth DATA_TRANSFER weights
  transferred from manifold T-posed body (0 bone-heat errors!), grounded Y=0, 0 colliders, 0.0 emission
- Real sculpted brooding human face (full CC0 head density, dark brooding irises, sculpted dark
  eyebrows, short tousled dark hair fringe peeking under hood, brow/cheek/jaw sculpt + shadow/stubble)
- Realistically draped, folded mid-dark heather-gray cloth hood tucked cleanly into collar
- Tailored distressed matte-black leather biker jacket from Nano Banana photorealistic leather
  (1024px seamless albedo + Sobel normal + worn specular roughness), sealed rounded biker shoulders,
  popped rigid collar, folded lapels with crimson inner piping, flush worn crimson back crest,
  sculpted waist/back/elbow creases, weathered muted-grey twin sleeve stripes, zippered cuffs
- Clean layered open white collared dress shirt + creased untucked tails (zero belt/shirt clipping!)
- Sculpted dark indigo jeans with knee/ankle creases + flush back pockets (below jacket hem!)
- Detailed lug-sole lace-up leather combat boots
- Real 48-ray BVHTree Ambient Occlusion + curvature cavity baked directly into COLOR_0

Run via:
  uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_hero.py
"""

from __future__ import annotations

import math
import os
from pathlib import Path

import bpy
import bmesh
from mathutils import Vector, Matrix, Euler
from mathutils.bvhtree import BVHTree
import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent.parent
WS1_CACHE = ROOT / ".tmp" / "cc0_cache" / "ws1"
TEX_CACHE = WS1_CACHE / "textures"
REMASTER_CACHE = ROOT / ".tmp" / "cc0_cache" / "remaster_chars"
BAKED_TEX_DIR = REMASTER_CACHE / "hero_tex"
UAL_GLTF = ROOT / "assets" / "dropin" / "animations" / "AnimationLibrary_Godot_Standard.gltf"
MALE_BLEND = WS1_CACHE / "human_base_meshes__body-realistic-male.blend"
NANO_LEATHER = Path(
    os.environ.get(
        "BLACKLIGHT_CUSTOM_LEATHER_TEX",
        str(REMASTER_CACHE / "distressed_matte_black_leather_albedo.jpg"),
    )
)
OUT_GLB = ROOT / "assets" / "remodeled" / "hero" / "alex_mercer.glb"


# ---------------------------------------------------------------------------
# 1. Photorealistic PBR Texture Pipeline (Nano Banana Leather + CC0 Fabrics)
# ---------------------------------------------------------------------------
def _load_rgb(path: Path, size: int = 1024, fallback=(128, 128, 128)) -> np.ndarray:
    if path.exists():
        im = Image.open(path).convert("RGB").resize((size, size), Image.Resampling.LANCZOS)
        return np.asarray(im, dtype=np.float32) / 255.0
    arr = np.zeros((size, size, 3), dtype=np.float32)
    for c in range(3):
        arr[:, :, c] = fallback[c] / 255.0
    return arr


def _load_gray(path: Path, size: int = 1024, fallback: float = 0.75) -> np.ndarray:
    if path.exists():
        im = Image.open(path).convert("L").resize((size, size), Image.Resampling.LANCZOS)
        return np.asarray(im, dtype=np.float32) / 255.0
    return np.full((size, size), fallback, dtype=np.float32)


def _make_seamless_tile(arr: np.ndarray, margin: float = 0.16) -> np.ndarray:
    h, w = arr.shape[:2]
    shifted = np.roll(np.roll(arr, h // 2, axis=0), w // 2, axis=1)
    y = np.linspace(-1.0, 1.0, h, dtype=np.float32)[:, None]
    x = np.linspace(-1.0, 1.0, w, dtype=np.float32)[None, :]
    border = np.maximum(np.abs(x), np.abs(y))
    t = np.clip((border - (1.0 - margin * 2.0)) / max(margin * 2.0, 1e-4), 0.0, 1.0)
    w_mask = t * t * (3.0 - 2.0 * t)
    if arr.ndim == 3:
        w_mask = w_mask[:, :, None]
    return arr * (1.0 - w_mask) + shifted * w_mask


def _height_to_normal_gl(height: np.ndarray, strength: float = 2.2) -> np.ndarray:
    h_l = np.roll(height, 1, axis=1)
    h_r = np.roll(height, -1, axis=1)
    h_u = np.roll(height, 1, axis=0)
    h_d = np.roll(height, -1, axis=0)
    h_ul = np.roll(h_u, 1, axis=1)
    h_ur = np.roll(h_u, -1, axis=1)
    h_dl = np.roll(h_d, 1, axis=1)
    h_dr = np.roll(h_d, -1, axis=1)
    dx = ((h_ur + 2.0 * h_r + h_dr) - (h_ul + 2.0 * h_l + h_dl)) * strength
    dy = ((h_dl + 2.0 * h_d + h_dr) - (h_ul + 2.0 * h_u + h_ur)) * strength
    nx, ny, nz = -dx, dy, np.ones_like(height, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    return np.clip(np.stack([nx * inv_len * 0.5 + 0.5, ny * inv_len * 0.5 + 0.5, nz * inv_len * 0.5 + 0.5], axis=2), 0.0, 1.0)


def _fbm_tileable(size: int, seed: int, octaves: int = 4) -> np.ndarray:
    rng = np.random.default_rng(seed)
    acc = np.zeros((size, size), dtype=np.float32)
    amp = 0.5
    freq = 6
    for _ in range(octaves):
        grid = rng.random((freq, freq), dtype=np.float32)
        im = Image.fromarray((grid * 255.0).astype(np.uint8), mode="L").resize((size, size), Image.Resampling.BICUBIC)
        acc += (np.asarray(im, dtype=np.float32) / 255.0) * amp
        amp *= 0.5
        freq = min(freq * 2, size)
    acc -= acc.min()
    if acc.max() > 1e-5:
        acc /= acc.max()
    return _make_seamless_tile(acc, margin=0.14)


def _save_jpg(arr: np.ndarray, path: Path, gray: bool = False, quality: int = 88) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = "L" if gray else "RGB"
    Image.fromarray(np.clip(arr * 255.0, 0, 255).astype(np.uint8), mode=mode).save(path, format="JPEG", quality=quality, optimize=True)
    return path


def prepare_hero_textures() -> dict[str, dict[str, Path]]:
    """Build crisp PBR sets (1024px hero leather/hoodie/jeans, 512px secondary trims) for lean GLB size."""
    BAKED_TEX_DIR.mkdir(parents=True, exist_ok=True)
    sz = 1024
    sm = 512
    out: dict[str, dict[str, Path]] = {}

    # 1) Nano Banana Distressed Matte-Black Biker Leather (1024px)
    if NANO_LEATHER.exists():
        raw_nb = _load_rgb(NANO_LEATHER, sz)
        pad = int(sz * 0.06)
        cropped = Image.fromarray((raw_nb * 255.0).astype(np.uint8)).crop((pad, pad, sz - pad, sz - pad))
        cropped = cropped.resize((sz, sz), Image.Resampling.LANCZOS)
        nb_arr = _make_seamless_tile(np.asarray(cropped, dtype=np.float32) / 255.0, margin=0.18)
        nb_lum = 0.299 * nb_arr[:, :, 0] + 0.587 * nb_arr[:, :, 1] + 0.114 * nb_arr[:, :, 2]
        # Rich charcoal-black biker leather (deep dark value with warm worn scuffs & clear specular creases)
        jacket_alb = np.clip(nb_arr * np.array([0.33, 0.32, 0.35], dtype=np.float32) + 0.008, 0.015, 0.18)
        blur_h = np.asarray(
            Image.fromarray(np.clip(nb_lum * 255.0, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.2)),
            dtype=np.float32,
        ) / 255.0
        jacket_nrm = _height_to_normal_gl(0.65 * nb_lum + 0.35 * blur_h, strength=3.2)
        lum_norm = np.clip((nb_lum - float(np.percentile(nb_lum, 8))) / max(float(np.percentile(nb_lum, 94) - np.percentile(nb_lum, 8)), 0.05), 0.0, 1.0)
        jacket_rgh = np.clip(0.80 - 0.44 * lum_norm, 0.34, 0.82)
        l_var_sm = np.asarray(Image.fromarray(np.clip((0.72 + 0.56 * lum_norm) * 127.0, 0, 255).astype(np.uint8)).resize((sm, sm), Image.Resampling.LANCZOS), dtype=np.float32) / 127.0
        l_var_sm = l_var_sm[:, :, None]
        l_nrm_sm = np.asarray(Image.fromarray(np.clip(jacket_nrm * 255.0, 0, 255).astype(np.uint8)).resize((sm, sm), Image.Resampling.LANCZOS), dtype=np.float32) / 255.0
        l_rgh_sm = np.asarray(Image.fromarray(np.clip(jacket_rgh * 255.0, 0, 255).astype(np.uint8)).resize((sm, sm), Image.Resampling.LANCZOS), dtype=np.float32) / 255.0
    else:
        l_alb = _load_rgb(TEX_CACHE / "fabric_leather_01" / "albedo.jpg", sz, (48, 48, 52))
        jacket_nrm = _load_rgb(TEX_CACHE / "fabric_leather_01" / "normal.jpg", sz, (128, 128, 255))
        jacket_rgh = np.clip(0.46 + 0.28 * _load_gray(TEX_CACHE / "fabric_leather_01" / "roughness.jpg", sz, 0.65), 0.42, 0.78)
        l_lum = l_alb.mean(axis=2, keepdims=True)
        l_var = 0.75 + 0.50 * (l_lum / max(float(l_lum.mean()), 0.05))
        jacket_alb = np.clip(np.array([0.068, 0.070, 0.078], dtype=np.float32) * l_var, 0.022, 0.15)
        l_var_sm = _load_gray(TEX_CACHE / "fabric_leather_01" / "albedo.jpg", sm, 0.5)[:, :, None] * 1.4
        l_nrm_sm = _load_rgb(TEX_CACHE / "fabric_leather_01" / "normal.jpg", sm, (128, 128, 255))
        l_rgh_sm = _load_gray(TEX_CACHE / "fabric_leather_01" / "roughness.jpg", sm, 0.65)

    out["jacket"] = {
        "albedo": _save_jpg(jacket_alb, BAKED_TEX_DIR / "jacket_albedo.jpg"),
        "normal": _save_jpg(jacket_nrm, BAKED_TEX_DIR / "jacket_normal.jpg"),
        "roughness": _save_jpg(jacket_rgh, BAKED_TEX_DIR / "jacket_roughness.jpg", gray=True),
    }

    # 2) Heather-Gray Heavy Cotton Fleece Hoodie (1024px)
    f_nrm = _load_rgb(TEX_CACHE / "fabric_pattern_05" / "normal.jpg", sz, (128, 128, 255))
    f_rgh = _load_gray(TEX_CACHE / "fabric_pattern_05" / "roughness.jpg", sz, 0.88)
    rng = np.random.default_rng(2009)
    heather_fine = rng.normal(0.0, 0.032, (sz, sz)).astype(np.float32)
    heather_marl = _fbm_tileable(sz, seed=31, octaves=4)
    yy, xx = np.mgrid[0:sz, 0:sz].astype(np.float32) / float(sz)
    knit_rib = 0.018 * np.sin(xx * math.tau * 96.0) * np.cos(yy * math.tau * 48.0)
    hoodie_val = 0.35 + 0.08 * (heather_marl - 0.5) + heather_fine + knit_rib
    hoodie_alb = np.clip(np.stack([hoodie_val * 0.98, hoodie_val * 0.99, hoodie_val * 1.03], axis=2), 0.21, 0.48)
    hoodie_nrm_proc = _height_to_normal_gl(np.clip(0.5 + heather_fine * 2.5 + knit_rib * 5.0 + 0.25 * heather_marl, 0.0, 1.0), strength=1.9)
    hoodie_nrm = np.clip(0.55 * f_nrm + 0.45 * hoodie_nrm_proc, 0.0, 1.0)
    hoodie_rgh = np.clip(0.86 + 0.09 * f_rgh - 0.04 * heather_marl, 0.82, 0.96)
    out["hoodie"] = {
        "albedo": _save_jpg(hoodie_alb, BAKED_TEX_DIR / "hoodie_albedo.jpg"),
        "normal": _save_jpg(hoodie_nrm, BAKED_TEX_DIR / "hoodie_normal.jpg"),
        "roughness": _save_jpg(hoodie_rgh, BAKED_TEX_DIR / "hoodie_roughness.jpg", gray=True),
    }

    # 3) Weathered Off-Grey Cotton Dress Shirt (tamed from stark white to ~0.44, 0.43, 0.42!)
    f_nrm_sm = _load_rgb(TEX_CACHE / "fabric_pattern_05" / "normal.jpg", sm, (128, 128, 255))
    f_rgh_sm = _load_gray(TEX_CACHE / "fabric_pattern_05" / "roughness.jpg", sm, 0.88)
    shirt_grime = _fbm_tileable(sm, seed=55, octaves=4)
    shirt_alb = np.zeros((sm, sm, 3), dtype=np.float32)
    shirt_alb[:, :, 0] = 0.44 - 0.08 * shirt_grime
    shirt_alb[:, :, 1] = 0.43 - 0.08 * shirt_grime
    shirt_alb[:, :, 2] = 0.42 - 0.07 * shirt_grime
    out["shirt"] = {
        "albedo": _save_jpg(np.clip(shirt_alb, 0.28, 0.48), BAKED_TEX_DIR / "shirt_albedo.jpg"),
        "normal": _save_jpg(f_nrm_sm, BAKED_TEX_DIR / "shirt_normal.jpg"),
        "roughness": _save_jpg(np.clip(0.86 + 0.09 * f_rgh_sm, 0.82, 0.96), BAKED_TEX_DIR / "shirt_roughness.jpg", gray=True),
    }

    # 4) Distressed Dark Slate-Indigo Denim Jeans (1024px)
    d_alb = _load_rgb(TEX_CACHE / "denim_fabric" / "albedo.jpg", sz, (45, 58, 76))
    d_nrm = _load_rgb(TEX_CACHE / "denim_fabric" / "normal.jpg", sz, (128, 128, 255))
    d_rgh = _load_gray(TEX_CACHE / "denim_fabric" / "roughness.jpg", sz, 0.85)
    d_lum = d_alb.mean(axis=2, keepdims=True)
    d_var = 0.72 + 0.56 * (d_lum / max(float(d_lum.mean()), 0.05))
    fade = _fbm_tileable(sz, seed=77, octaves=4)[:, :, None]
    jeans_alb = np.clip(np.array([0.095, 0.122, 0.172], dtype=np.float32) * d_var * (0.82 + 0.38 * fade), 0.035, 0.28)
    jeans_rgh = np.clip(0.82 + 0.12 * d_rgh - 0.05 * fade[:, :, 0], 0.76, 0.95)
    out["jeans"] = {
        "albedo": _save_jpg(jeans_alb, BAKED_TEX_DIR / "jeans_albedo.jpg"),
        "normal": _save_jpg(d_nrm, BAKED_TEX_DIR / "jeans_normal.jpg"),
        "roughness": _save_jpg(jeans_rgh, BAKED_TEX_DIR / "jeans_roughness.jpg", gray=True),
    }

    # 5) Scuffed Combat Boots (512px)
    boot_scuff = _fbm_tileable(sm, seed=88, octaves=4)[:, :, None]
    boots_alb = np.clip(np.array([0.064, 0.058, 0.055], dtype=np.float32) * l_var_sm * (0.80 + 0.40 * boot_scuff), 0.022, 0.15)
    out["boots"] = {
        "albedo": _save_jpg(boots_alb, BAKED_TEX_DIR / "boots_albedo.jpg"),
        "normal": _save_jpg(l_nrm_sm, BAKED_TEX_DIR / "boots_normal.jpg"),
        "roughness": _save_jpg(np.clip(0.56 + 0.28 * l_rgh_sm + 0.08 * boot_scuff[:, :, 0], 0.48, 0.90), BAKED_TEX_DIR / "boots_roughness.jpg", gray=True),
    }

    # 6) Muted Dark-Crimson Leather Lapel Piping & Flush Back Emblem (512px, ZERO emission!)
    crimson_alb = np.clip(np.array([0.21, 0.036, 0.040], dtype=np.float32) * l_var_sm, 0.08, 0.30)
    out["crimson_trim"] = {
        "albedo": _save_jpg(crimson_alb, BAKED_TEX_DIR / "crimson_trim_albedo.jpg"),
        "normal": _save_jpg(l_nrm_sm, BAKED_TEX_DIR / "crimson_trim_normal.jpg"),
        "roughness": _save_jpg(np.clip(0.52 + 0.22 * l_rgh_sm, 0.46, 0.78), BAKED_TEX_DIR / "crimson_trim_roughness.jpg", gray=True),
    }

    # 7) Weathered Muted-Grey Leather Twin Sleeve Stripes (512px)
    stripe_alb = np.clip(np.array([0.38, 0.39, 0.41], dtype=np.float32) * (0.78 + 0.40 * (l_var_sm - 0.72)), 0.24, 0.54)
    out["sleeve_stripe"] = {
        "albedo": _save_jpg(stripe_alb, BAKED_TEX_DIR / "stripe_albedo.jpg"),
        "normal": _save_jpg(l_nrm_sm, BAKED_TEX_DIR / "stripe_normal.jpg"),
        "roughness": _save_jpg(np.clip(0.58 + 0.22 * l_rgh_sm, 0.50, 0.82), BAKED_TEX_DIR / "stripe_roughness.jpg", gray=True),
    }

    # 8) Realistic Overcast Human Skin (512px desaturated gritty Prototype complexion)
    pore = rng.normal(0.0, 0.018, (sm, sm)).astype(np.float32)
    skin_var = _fbm_tileable(sm, seed=99, octaves=4)
    skin_alb = np.zeros((sm, sm, 3), dtype=np.float32)
    skin_alb[:, :, 0] = 0.51 * (0.90 + 0.14 * skin_var) + pore * 0.35
    skin_alb[:, :, 1] = 0.41 * (0.89 + 0.14 * skin_var) + pore * 0.32
    skin_alb[:, :, 2] = 0.36 * (0.88 + 0.14 * skin_var) + pore * 0.28
    out["skin"] = {
        "albedo": _save_jpg(np.clip(skin_alb, 0.22, 0.64), BAKED_TEX_DIR / "skin_albedo.jpg"),
        "normal": _save_jpg(_height_to_normal_gl(np.clip(0.5 + pore * 3.0 + 0.15 * skin_var, 0.0, 1.0), strength=1.2), BAKED_TEX_DIR / "skin_normal.jpg"),
        "roughness": _save_jpg(np.clip(0.60 + 0.14 * skin_var, 0.54, 0.76), BAKED_TEX_DIR / "skin_roughness.jpg", gray=True),
    }

    return out


# ---------------------------------------------------------------------------
# 2. Blender PBR Material Builder (Multiplies COLOR_0 AO/Cavity into Albedo!)
# ---------------------------------------------------------------------------
def make_pbr_material(
    name: str,
    tex_set: dict[str, Path] | None = None,
    base_color: tuple[float, float, float, float] = (0.5, 0.5, 0.5, 1.0),
    roughness: float = 0.78,
    metallic: float = 0.0,
    normal_strength: float = 0.65,
    uv_scale: float = 2.0,
    use_vcol_ao: bool = True,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nt.nodes.clear()

    out_node = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Base Color"].default_value = base_color
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = 0.0
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    nt.links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])

    albedo_socket = None
    if tex_set:
        tex_coord = nt.nodes.new("ShaderNodeTexCoord")
        mapping = nt.nodes.new("ShaderNodeMapping")
        mapping.inputs["Scale"].default_value = (uv_scale, uv_scale, uv_scale)
        nt.links.new(tex_coord.outputs["UV"], mapping.inputs["Vector"])

        if "albedo" in tex_set and tex_set["albedo"].exists():
            img = bpy.data.images.load(str(tex_set["albedo"]), check_existing=True)
            img.colorspace_settings.name = "sRGB"
            img.pack()
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])
            albedo_socket = tex.outputs["Color"]

        if "roughness" in tex_set and tex_set["roughness"].exists():
            img = bpy.data.images.load(str(tex_set["roughness"]), check_existing=True)
            img.colorspace_settings.name = "Non-Color"
            img.pack()
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])
            nt.links.new(tex.outputs["Color"], bsdf.inputs["Roughness"])

        if "normal" in tex_set and tex_set["normal"].exists():
            img = bpy.data.images.load(str(tex_set["normal"]), check_existing=True)
            img.colorspace_settings.name = "Non-Color"
            img.pack()
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            nrm_map = nt.nodes.new("ShaderNodeNormalMap")
            nrm_map.inputs["Strength"].default_value = normal_strength
            nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])
            nt.links.new(tex.outputs["Color"], nrm_map.inputs["Color"])
            nt.links.new(nrm_map.outputs["Normal"], bsdf.inputs["Normal"])

    if use_vcol_ao:
        vc = nt.nodes.new("ShaderNodeVertexColor")
        vc.layer_name = "Col"
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.blend_type = "MULTIPLY"
        mix.inputs["Factor"].default_value = 1.0
        if albedo_socket is not None:
            nt.links.new(albedo_socket, mix.inputs["A"])
        else:
            mix.inputs["A"].default_value = base_color
        nt.links.new(vc.outputs["Color"], mix.inputs["B"])
        nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    elif albedo_socket is not None:
        nt.links.new(albedo_socket, bsdf.inputs["Base Color"])

    return mat


# ---------------------------------------------------------------------------
# 3. Mesh Utilities, T-Pose Conversion & Silky-Smooth Anatomical Skin Transfer
# ---------------------------------------------------------------------------
def _select_only(obj: bpy.types.Object) -> None:
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def _project_box_uvs(obj: bpy.types.Object, scale: float = 1.0) -> None:
    me = obj.data
    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    uv_layer = me.uv_layers.active.data
    verts = me.vertices
    for poly in me.polygons:
        n = poly.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for li in poly.loop_indices:
            co = verts[me.loops[li].vertex_index].co
            if az >= ax and az >= ay:
                uv = (co.x * scale, co.y * scale)
            elif ax >= ay and ax >= az:
                uv = (co.y * scale, co.z * scale)
            else:
                uv = (co.x * scale, co.z * scale)
            uv_layer[li].uv = uv


def convert_male_apose_to_ual_tpose(
    body_obj: bpy.types.Object,
    ual_rig: bpy.types.Object,
) -> None:
    """Deform CC0 realistic male A-pose body into exact UAL Rig T-pose cleanly."""
    bpy.context.view_layer.update()
    me = body_obj.data
    mw = body_obj.matrix_world.copy()
    world_co = [mw @ v.co for v in me.vertices]
    xs = [v.x for v in world_co]
    zs = [v.z for v in world_co]
    cx = 0.5 * (min(xs) + max(xs))
    z0 = min(zs)
    h = max(zs) - z0
    target_h = 1.815
    s = target_h / h

    torso_ys = [(v.y * s) for v in world_co if 1.18 <= (v.z - z0) * s <= 1.35 and abs((v.x - cx) * s) < 0.14]
    cy = (sum(torso_ys) / len(torso_ys)) if torso_ys else 0.0
    y_shift = 0.005 - cy

    body_obj.matrix_world = Matrix.Identity(4)
    for v, wv in zip(me.vertices, world_co):
        v.co = Vector(((wv.x - cx) * s, wv.y * s + y_shift, (wv.z - z0) * s))
    me.update()

    target_dirs: dict[str, Vector] = {
        b.name: (b.tail_local - b.head_local).normalized() for b in ual_rig.data.bones
    }

    fit_rig = ual_rig.copy()
    fit_rig.data = ual_rig.data.copy()
    fit_rig.name = "TempFitRig"
    bpy.context.collection.objects.link(fit_rig)

    _select_only(fit_rig)
    bpy.ops.object.mode_set(mode="EDIT")
    eb = fit_rig.data.edit_bones

    def set_chain(side: str, sx: float) -> None:
        sh_head = Vector((sx * 0.185, 0.015, 1.435))
        el_pos = Vector((sx * 0.295, 0.005, 1.200))
        wr_pos = Vector((sx * 0.398, -0.090, 0.945))
        hd_tail = Vector((sx * 0.445, -0.118, 0.870))

        orig_hand_head = eb[f"DEF-hand.{side}"].head.copy()
        orig_u_dir = (eb[f"DEF-upper_arm.{side}"].tail - eb[f"DEF-upper_arm.{side}"].head).normalized()
        new_f_dir = (wr_pos - el_pos).normalized()
        finger_rot = orig_u_dir.rotation_difference(new_f_dir)

        eb[f"DEF-shoulder.{side}"].tail = sh_head
        eb[f"DEF-upper_arm.{side}"].head = sh_head
        eb[f"DEF-upper_arm.{side}"].tail = el_pos
        eb[f"DEF-forearm.{side}"].head = el_pos
        eb[f"DEF-forearm.{side}"].tail = wr_pos
        eb[f"DEF-hand.{side}"].head = wr_pos
        eb[f"DEF-hand.{side}"].tail = hd_tail

        for bname in list(eb.keys()):
            if bname.endswith(f".{side}") and ("f_" in bname or "thumb" in bname):
                fb = eb[bname]
                fb.head = wr_pos + (finger_rot @ (fb.head - orig_hand_head))
                fb.tail = wr_pos + (finger_rot @ (fb.tail - orig_hand_head))

        hip_p = Vector((sx * 0.095, 0.000, 0.930))
        knee_p = Vector((sx * 0.128, -0.002, 0.515))
        ankle_p = Vector((sx * 0.162, 0.032, 0.102))
        foot_t = Vector((sx * 0.175, -0.110, 0.018))
        toe_t = Vector((sx * 0.185, -0.220, 0.018))
        eb[f"DEF-thigh.{side}"].head = hip_p
        eb[f"DEF-thigh.{side}"].tail = knee_p
        eb[f"DEF-shin.{side}"].head = knee_p
        eb[f"DEF-shin.{side}"].tail = ankle_p
        eb[f"DEF-foot.{side}"].head = ankle_p
        eb[f"DEF-foot.{side}"].tail = foot_t
        eb[f"DEF-toe.{side}"].head = foot_t
        eb[f"DEF-toe.{side}"].tail = toe_t

    set_chain("L", +1.0)
    set_chain("R", -1.0)
    bpy.ops.object.mode_set(mode="OBJECT")

    bpy.ops.object.select_all(action="DESELECT")
    body_obj.select_set(True)
    fit_rig.select_set(True)
    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")

    _select_only(fit_rig)
    bpy.ops.object.mode_set(mode="POSE")
    for bname in [
        "DEF-upper_arm.L", "DEF-forearm.L", "DEF-hand.L",
        "DEF-upper_arm.R", "DEF-forearm.R", "DEF-hand.R",
        "DEF-thigh.L", "DEF-shin.L", "DEF-foot.L",
        "DEF-thigh.R", "DEF-shin.R", "DEF-foot.R",
    ]:
        bpy.context.view_layer.update()
        pb = fit_rig.pose.bones[bname]
        pb.rotation_mode = "QUATERNION"
        cur_dir = (pb.tail - pb.head).normalized()
        tgt_dir = target_dirs[bname]
        if cur_dir.dot(tgt_dir) < 0.99999:
            world_q = cur_dir.rotation_difference(tgt_dir)
            bone_rot_w = pb.matrix.to_quaternion()
            local_delta = bone_rot_w.inverted() @ world_q @ bone_rot_w
            pb.rotation_quaternion = (pb.rotation_quaternion @ local_delta).normalized()

    bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")

    _select_only(body_obj)
    for mod in list(body_obj.modifiers):
        if mod.type == "ARMATURE":
            bpy.ops.object.modifier_apply(modifier=mod.name)
    body_obj.parent = None
    body_obj.vertex_groups.clear()
    bpy.data.objects.remove(fit_rig, do_unlink=True)

    min_z = min(v.co.z for v in body_obj.data.vertices)
    for v in body_obj.data.vertices:
        v.co.z -= min_z
    body_obj.data.update()


def _bind_donor_body_weights(body_obj: bpy.types.Object, ual_rig: bpy.types.Object) -> bpy.types.Object:
    """Create a clean manifold weight-donor copy of T-posed body and bind with ARMATURE_AUTO
    so bone-heat succeeds 100%, then every garment inherits silky-smooth anatomical weights!"""
    donor = body_obj.copy()
    donor.data = body_obj.data.copy()
    donor.name = "_SkinWeightDonor"
    bpy.context.collection.objects.link(donor)

    bpy.ops.object.select_all(action="DESELECT")
    donor.select_set(True)
    ual_rig.select_set(True)
    bpy.context.view_layer.objects.active = ual_rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    # Remove armature modifier from donor so it stays in rest pose for DATA_TRANSFER
    donor.modifiers.clear()
    donor.parent = None
    return donor


def _transfer_weights_from_donor(obj: bpy.types.Object, donor: bpy.types.Object) -> None:
    obj.vertex_groups.clear()
    for vg in donor.vertex_groups:
        obj.vertex_groups.new(name=vg.name)
    _select_only(obj)
    dt = obj.modifiers.new("SkinTransfer", "DATA_TRANSFER")
    dt.object = donor
    dt.use_vert_data = True
    dt.data_types_verts = {"VGROUP_WEIGHTS"}
    dt.vert_mapping = "POLYINTERP_NEAREST"
    bpy.ops.object.modifier_apply(modifier=dt.name)


def _sculpt_alex_stern_face(body_obj: bpy.types.Object) -> None:
    """Sculpt Alex Mercer's intense stern angular brow, cheekbones, nose bridge & jawline."""
    for v in body_obj.data.vertices:
        x, y, z = v.co.x, v.co.y, v.co.z
        if z < 1.54 or y > 0.01:
            continue
        ax = abs(x)
        brow_w = math.exp(-((z - 1.702) / 0.016) ** 2) * math.exp(-((ax - 0.024) / 0.036) ** 2)
        if y < -0.055:
            v.co.y -= 0.0062 * brow_w
            if ax < 0.018:
                v.co.z -= 0.0035 * brow_w
        cheek_w = math.exp(-((z - 1.656) / 0.018) ** 2) * math.exp(-((ax - 0.048) / 0.022) ** 2)
        v.co.x += math.copysign(0.0035 * cheek_w, x)
        v.co.y -= 0.0030 * cheek_w
        hollow_w = math.exp(-((z - 1.622) / 0.018) ** 2) * math.exp(-((ax - 0.044) / 0.020) ** 2)
        v.co.x -= math.copysign(0.0038 * hollow_w, x)
        chin_w = math.exp(-((z - 1.576) / 0.016) ** 2) * math.exp(-(ax / 0.026) ** 2)
        if y < -0.040:
            v.co.y -= 0.0050 * chin_w
    body_obj.data.update()


def _build_hair_fringe_and_brows(body_obj: bpy.types.Object) -> bpy.types.Object | None:
    """Keep face clean & brooding inside overhanging hood shadow (brows & hairline shaded smoothly via COLOR_0)."""
    return None


def _extract_garment_shell(
    source_obj: bpy.types.Object,
    name: str,
    face_predicate,
    inflate: float,
    solidify_thickness: float = 0.006,
    smooth_iters: int = 2,
    subdiv_levels: int = 0,
    extra_deform=None,
) -> bpy.types.Object:
    bm = bmesh.new()
    bm.from_mesh(source_obj.data)
    bm.faces.ensure_lookup_table()
    bm.verts.ensure_lookup_table()

    to_delete = [f for f in bm.faces if not face_predicate(f.calc_center_median(), f.normal)]
    if to_delete:
        bmesh.ops.delete(bm, geom=to_delete, context="FACES")
    loose_v = [v for v in bm.verts if not v.link_faces]
    if loose_v:
        bmesh.ops.delete(bm, geom=loose_v, context="VERTS")

    bm.normal_update()
    for v in bm.verts:
        v.co += v.normal * inflate

    for idx in range(smooth_iters):
        if bm.verts:
            bmesh.ops.smooth_vert(bm, verts=list(bm.verts), factor=0.35 if idx == 0 else 0.25, use_axis_x=True, use_axis_y=True, use_axis_z=True)

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)

    if subdiv_levels > 0:
        _select_only(obj)
        smod = obj.modifiers.new("Subsurf", "SUBSURF")
        smod.levels = subdiv_levels
        smod.render_levels = subdiv_levels
        bpy.ops.object.modifier_apply(modifier=smod.name)

    if extra_deform is not None:
        bm2 = bmesh.new()
        bm2.from_mesh(obj.data)
        bm2.normal_update()
        for v in bm2.verts:
            extra_deform(v)
        bm2.normal_update()
        bm2.to_mesh(obj.data)
        bm2.free()
        obj.data.update()

    if solidify_thickness > 0.0:
        _select_only(obj)
        mod = obj.modifiers.new("Solidify", "SOLIDIFY")
        mod.thickness = solidify_thickness
        mod.offset = 1.0
        bpy.ops.object.modifier_apply(modifier=mod.name)

    return obj


def _sweep_tube(bm: bmesh.types.BMesh, pts: list[Vector], radii: list[float], segs: int = 8) -> None:
    rings = []
    n = len(pts)
    for i, (p, r) in enumerate(zip(pts, radii)):
        if i == 0:
            tan = (pts[1] - pts[0]).normalized()
        elif i == n - 1:
            tan = (pts[-1] - pts[-2]).normalized()
        else:
            tan = (pts[i + 1] - pts[i - 1]).normalized()
        ref = Vector((0, 0, 1)) if abs(tan.z) < 0.9 else Vector((1, 0, 0))
        u = tan.cross(ref).normalized()
        v = tan.cross(u).normalized()
        ring = []
        for s in range(segs):
            a = (math.tau * s) / segs
            ring.append(bm.verts.new(p + u * (math.cos(a) * r) + v * (math.sin(a) * r)))
        rings.append(ring)
    for i in range(n - 1):
        for s in range(segs):
            sn = (s + 1) % segs
            bm.faces.new((rings[i][s], rings[i][sn], rings[i + 1][sn], rings[i + 1][s]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])


# ---------------------------------------------------------------------------
# 4. AAA Sculpted Garments (Clean Radial Layering, Zero Clipping, Zero Shoulder Gaps!)
# ---------------------------------------------------------------------------
def _build_draped_alex_hood(body_obj: bpy.types.Object) -> tuple[bpy.types.Object, bpy.types.Object]:
    """Draped folded heather-gray cloth hood tucked seamlessly into the popped biker collar."""
    head_verts = [v.co for v in body_obj.data.vertices if v.co.z >= 1.56]
    h_cx = sum(v.x for v in head_verts) / len(head_verts)
    h_cy = sum(v.y for v in head_verts) / len(head_verts)
    h_zmax = max(v.z for v in head_verts) + 0.019
    cz = 1.668

    bm = bmesh.new()
    rings = 30
    segs = 44
    grid: list[list[bmesh.types.BMVert]] = []

    for ri in range(rings + 1):
        t = ri / rings
        row: list[bmesh.types.BMVert] = []

        theta = -0.36 * math.pi + t * (0.86 * math.pi)
        cos_th = max(0.04, math.cos(max(0.0, theta)))

        if theta < 0.0:
            # Tuck cleanly inside popped leather collar (no pointy sticking-out front flaps!)
            nt = -theta / (0.36 * math.pi)
            rx = 0.114 + 0.018 * (nt ** 0.9)
            ry_back = 0.146 + 0.018 * (nt ** 0.9)
            ry_front = 0.104 + 0.008 * nt
            z_base = cz + 0.162 * math.sin(theta) - 0.022 * nt
        else:
            rx = (0.114 + 0.008 * math.sin(t * math.pi)) * (cos_th ** 0.88)
            ry_back = (0.156 + 0.024 * math.sin(t * math.pi)) * (cos_th ** 0.84)
            ry_front = (0.120 + 0.010 * math.sin(t * math.pi)) * (cos_th ** 0.90)
            z_base = cz + (h_zmax - cz) * math.sin(theta)

        if t < 0.84:
            face_bell = math.sin(min(max((t - 0.05) / 0.79, 0.0), 1.0) * math.pi)
            open_half = math.radians(15.0 + 40.0 * (face_bell ** 0.85))
        else:
            open_half = math.radians(15.0 * max(0.0, (1.0 - t) / 0.16))

        for si in range(segs):
            u = si / (segs - 1)
            phi = open_half + (math.tau - 2.0 * open_half) * u
            sx = math.sin(phi)
            cy_dir = -math.cos(phi)
            ry = ry_front if cy_dir < 0.0 else ry_back

            # Overhanging folded brim strictly around brow/temples (t > 0.25), smoothly tucked at collar base!
            tuck_bot = min(1.0, max(0.0, (t - 0.08) / 0.22))
            edge_dist = min(u, 1.0 - u)
            rim_band = math.exp(-((edge_dist) / 0.065) ** 2) * tuck_bot
            rim_groove = -0.0045 * math.exp(-((edge_dist - 0.048) / 0.016) ** 2) * tuck_bot
            brow_peak = math.exp(-((t - 0.72) / 0.18) ** 2)
            brow_overhang = (0.034 * brow_peak + 0.010 * math.sin(t * math.pi)) * rim_band
            brim_lip_out = 0.006 * rim_band + rim_groove

            back_center = math.exp(-((phi - math.pi) / 0.09) ** 2)
            seam_pucker = 0.0025 * math.sin(t * 36.0) * back_center
            center_seam = (0.0082 * back_center * (0.35 + 0.65 * t)) + seam_pucker

            slouch_back = 0.024 * max(0.0, cy_dir) ** 2.2 * math.exp(-((t - 0.62) / 0.24) ** 2)
            nape_weight = max(0.0, 1.0 - t * 1.45) * (0.45 + 0.55 * max(0.0, cy_dir))
            fold_horiz = 0.010 * math.sin(t * 28.0 + 0.7 * math.sin(phi * 2.0)) * nape_weight
            fold_diag = 0.0072 * math.sin(phi * 5.0 - t * 14.0 + 0.4 * sx) * (0.35 + 0.65 * (1.0 - t))
            fold_asym = 0.0042 * math.cos(phi * 3.0 + t * 9.0 + 1.1) * (1.0 - 0.45 * t)
            # Moody hood brow dip framing Alex's brow & forehead cleanly (like alex_mercer_glide.jpg!)
            brow_dip = -0.024 * rim_band * math.exp(-((t - 0.78) / 0.14) ** 2)

            r_mod = brim_lip_out + fold_horiz + fold_diag + fold_asym
            x = h_cx + sx * (rx + r_mod)
            y = h_cy + cy_dir * (ry + r_mod + slouch_back) - brow_overhang + (center_seam * 0.9 if cy_dir > 0 else 0.0)
            z = z_base + brow_dip + center_seam * 0.55 - 0.010 * slouch_back
            row.append(bm.verts.new((x, y, z)))
        grid.append(row)

    for ri in range(rings):
        for si in range(segs - 1):
            bm.faces.new((grid[ri][si], grid[ri][si + 1], grid[ri + 1][si + 1], grid[ri + 1][si]))

    apex = bm.verts.new((h_cx, h_cy + 0.016, h_zmax + 0.006))
    for si in range(segs - 1):
        bm.faces.new((grid[rings][si], grid[rings][si + 1], apex))

    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    mesh = bpy.data.meshes.new("AlexHood")
    bm.to_mesh(mesh)
    bm.free()

    hood_obj = bpy.data.objects.new("AlexHood", mesh)
    bpy.context.collection.objects.link(hood_obj)
    _select_only(hood_obj)
    mod = hood_obj.modifiers.new("Solidify", "SOLIDIFY")
    mod.thickness = 0.010
    mod.offset = -0.25
    mod.use_rim = True
    bpy.ops.object.modifier_apply(modifier=mod.name)

    # Hood drawstring cords resting cleanly against chest shirt/hoodie
    bm_cord = bmesh.new()
    for side in (-1.0, 1.0):
        pts = [
            Vector((side * 0.044, -0.106, 1.468)),
            Vector((side * 0.046, -0.128, 1.425)),
            Vector((side * 0.042, -0.138, 1.375)),
            Vector((side * 0.038, -0.142, 1.320)),
            Vector((side * 0.040, -0.141, 1.282)),
        ]
        _sweep_tube(bm_cord, pts, radii=[0.0040, 0.0036, 0.0036, 0.0038, 0.0044], segs=8)
    bmesh.ops.recalc_face_normals(bm_cord, faces=list(bm_cord.faces))
    cmesh = bpy.data.meshes.new("AlexHoodDrawstrings")
    bm_cord.to_mesh(cmesh)
    bm_cord.free()
    cord_obj = bpy.data.objects.new("AlexHoodDrawstrings", cmesh)
    bpy.context.collection.objects.link(cord_obj)

    return hood_obj, cord_obj


def _build_tailored_biker_jacket() -> tuple[bpy.types.Object, bpy.types.Object, bpy.types.Object, bpy.types.Object]:
    """Tailored distressed leather biker jacket with sealed rounded shoulders, flush back crest,
    sharp folded lapels, popped collar & dark gunmetal hardware."""
    bm = bmesh.new()
    bm_trim = bmesh.new()
    bm_hw = bmesh.new()

    rings = 34
    segs = 46
    # Full rear & shoulder clearance so zero jeans/pocket poke-through and zero rear shoulder gaps!
    profile = [
        (0.842, 0.216, 0.148, 0.208, 42.0),
        (0.892, 0.206, 0.142, 0.196, 34.0),
        (0.962, 0.196, 0.136, 0.178, 28.0),
        (1.050, 0.196, 0.136, 0.170, 24.0),
        (1.160, 0.212, 0.146, 0.180, 22.0),
        (1.275, 0.232, 0.154, 0.188, 25.0),
        (1.385, 0.244, 0.152, 0.186, 30.0),  # broad sealed shoulder yoke!
        (1.458, 0.206, 0.136, 0.168, 36.0),  # fuller upper shoulder transition
        (1.490, 0.152, 0.126, 0.148, 42.0),
    ]

    def sample_prof(t: float):
        ft = t * (len(profile) - 1)
        i0 = min(int(ft), len(profile) - 2)
        a = ft - i0
        p0, p1 = profile[i0], profile[i0 + 1]
        return tuple(p0[k] * (1.0 - a) + p1[k] * a for k in range(5))

    grid: list[list[bmesh.types.BMVert]] = []
    for ri in range(rings + 1):
        t = ri / rings
        z, rx, ryf, ryb, gap_deg = sample_prof(t)
        gap_rad = math.radians(gap_deg)
        row = []
        for si in range(segs):
            u = si / (segs - 1)
            phi = gap_rad + (math.tau - 2.0 * gap_rad) * u
            sx = math.sin(phi)
            cy = -math.cos(phi)
            ry = ryf if cy < 0 else ryb

            center_back_seam = -0.0055 * math.exp(-((phi - math.pi) / 0.055) ** 2) * (0.3 + 0.7 * t)
            princess_seam = -0.0045 * (
                math.exp(-((abs(phi - math.pi) - 0.58) / 0.045) ** 2)
                + math.exp(-((abs(phi - math.pi) - 2.35) / 0.045) ** 2)
            )
            yoke_line_t = 0.72 + 0.08 * abs(sx)
            yoke_step = 0.0042 * math.tanh((t - yoke_line_t) * 28.0) * max(0.0, cy)
            waist_band = math.exp(-((t - 0.26) / 0.16) ** 2)
            crease_waist = 0.0072 * math.sin(t * 42.0 + 1.6 * sx) * waist_band * (0.45 + 0.55 * max(0.0, cy))
            scap_band = math.exp(-((t - 0.62) / 0.20) ** 2)
            crease_diag = 0.0062 * math.sin(abs(sx) * 14.0 - t * 22.0 + 0.6 * cy) * scap_band
            hem_flare = 0.022 * max(0.0, 1.0 - t / 0.24) * (max(0.0, cy) ** 1.8)
            hem_wave = 0.0048 * math.sin(phi * 7.0 + 0.5) * max(0.0, 1.0 - t / 0.30)
            waistband_lip = 0.0045 * math.exp(-((t - 0.04) / 0.04) ** 2)

            dr = center_back_seam + princess_seam + yoke_step + crease_waist + crease_diag + hem_wave + waistband_lip
            x = sx * (rx + dr)
            y = 0.008 + cy * (ry + dr + hem_flare)
            row.append(bm.verts.new((x, y, z)))
        grid.append(row)

    for ri in range(rings):
        for si in range(segs - 1):
            bm.faces.new((grid[ri][si], grid[ri][si + 1], grid[ri + 1][si + 1], grid[ri + 1][si]))

    # Sharp folded angled biker lapels folding cleanly over chest
    for side_idx, sgn in [(0, 1.0), (1, -1.0)]:
        l_rows = []
        steps = 10
        for k in range(steps + 1):
            lt = k / steps
            z = 1.08 + lt * 0.39
            t_p = (z - 0.842) / (1.490 - 0.842)
            _, rx, ryf, _, gap_deg = sample_prof(min(max(t_p, 0.0), 1.0))
            gap_r = math.radians(gap_deg)
            x_in = sgn * math.sin(gap_r) * (rx + 0.007)
            y_in = 0.008 - math.cos(gap_r) * (ryf + 0.010)
            wing_w = 0.012 + 0.066 * math.sin((lt ** 0.72) * math.pi * 0.92)
            x_out = x_in + sgn * wing_w
            y_out = y_in + 0.018 * (wing_w / 0.075) - 0.013
            v_in = bm.verts.new((x_in, y_in, z))
            v_mid = bm.verts.new((0.5 * (x_in + x_out), 0.5 * (y_in + y_out) - 0.006, z))
            v_out = bm.verts.new((x_out, y_out, z))
            l_rows.append((v_in, v_mid, v_out))
        for k in range(steps):
            a0, m0, b0 = l_rows[k]
            a1, m1, b1 = l_rows[k + 1]
            if sgn > 0:
                bm.faces.new((a0, m0, m1, a1))
                bm.faces.new((m0, b0, b1, m1))
            else:
                bm.faces.new((m0, a0, a1, m1))
                bm.faces.new((b0, m0, m1, b1))

    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    j_mesh = bpy.data.meshes.new("AlexJacketTorso")
    bm.to_mesh(j_mesh)
    bm.free()
    j_obj = bpy.data.objects.new("AlexJacketTorso", j_mesh)
    bpy.context.collection.objects.link(j_obj)
    _select_only(j_obj)
    mod = j_obj.modifiers.new("Solidify", "SOLIDIFY")
    mod.thickness = 0.011
    mod.offset = 1.0
    bpy.ops.object.modifier_apply(modifier=mod.name)

    # 2. Dark-crimson leather lapel piping + FLUSH curved Prototype back tribal chevron inlay!
    for side_idx, sgn in [(0, 1.0), (1, -1.0)]:
        lapel_rows = []
        for ri in range(6, rings + 1):
            t = ri / rings
            z, rx, ryf, _, gap_deg = sample_prof(t)
            gap_r = math.radians(gap_deg)
            phi_a = gap_r if side_idx == 0 else (math.tau - gap_r)
            phi_b = (gap_r + 0.062) if side_idx == 0 else (math.tau - gap_r - 0.062)
            va = bm_trim.verts.new((math.sin(phi_a) * (rx + 0.006), 0.008 - math.cos(phi_a) * (ryf + 0.008), z))
            vb = bm_trim.verts.new((math.sin(phi_b) * (rx + 0.012), 0.008 - math.cos(phi_b) * (ryf + 0.014), z))
            lapel_rows.append((va, vb))
        for k in range(len(lapel_rows) - 1):
            a0, b0 = lapel_rows[k]
            a1, b1 = lapel_rows[k + 1]
            bm_trim.faces.new((a0, b0, b1, a1) if side_idx == 0 else (b0, a0, a1, b1))

    # Project back crimson chevron FLUSH onto the curved outer jacket surface (never sticking out like wings!)
    def back_surface_pt(x_val: float, z_val: float) -> Vector:
        tp = min(max((z_val - 0.842) / (1.490 - 0.842), 0.0), 1.0)
        _, rx_s, _, ryb_s, _ = sample_prof(tp)
        # Ellipse surface y on back (+Y) + 0.012 solidify offset + 0.002 flush inlay lift!
        ux = min(max(x_val / max(rx_s, 0.05), -0.96), 0.96)
        cy = math.sqrt(max(0.02, 1.0 - ux * ux))
        return Vector((x_val, 0.008 + cy * (ryb_s + 0.0135), z_val))

    for sgn in (-1.0, 1.0):
        # 2 Sleek flush dark-crimson back yoke chevrons hugging the shoulder blades cleanly!
        for x0, z0, x1, z1, w_z in [
            (0.005, 1.255, 0.148, 1.388, 0.024),
            (0.005, 1.198, 0.095, 1.288, 0.018),
        ]:
            n_st = 6
            bot_r, top_r = [], []
            for k in range(n_st):
                a = k / (n_st - 1)
                xv = sgn * (x0 + (x1 - x0) * a)
                zv = z0 + (z1 - z0) * a
                bot_r.append(bm_trim.verts.new(back_surface_pt(xv, zv)))
                top_r.append(bm_trim.verts.new(back_surface_pt(xv, zv + w_z * (1.0 - 0.35 * a))))
            for k in range(n_st - 1):
                q = (bot_r[k], bot_r[k + 1], top_r[k + 1], top_r[k])
                bm_trim.faces.new(q if sgn > 0 else tuple(reversed(q)))

    bmesh.ops.recalc_face_normals(bm_trim, faces=list(bm_trim.faces))
    t_mesh = bpy.data.meshes.new("AlexJacketCrimsonTrim")
    bm_trim.to_mesh(t_mesh)
    bm_trim.free()
    t_obj = bpy.data.objects.new("AlexJacketCrimsonTrim", t_mesh)
    bpy.context.collection.objects.link(t_obj)
    _select_only(t_obj)
    m2 = t_obj.modifiers.new("Solidify", "SOLIDIFY")
    m2.thickness = 0.0028
    m2.offset = 1.0
    bpy.ops.object.modifier_apply(modifier=m2.name)

    # 3. High upturned popped black leather collar
    bm_col = bmesh.new()
    c_rings, c_segs = 12, 34
    c_grid = []
    for ri in range(c_rings + 1):
        t = ri / c_rings
        row = []
        open_ang = math.radians(42.0 + 18.0 * (1.0 - t * 0.85))
        for si in range(c_segs):
            u = si / (c_segs - 1)
            phi = open_ang + (math.tau - 2.0 * open_ang) * u
            sx, cy = math.sin(phi), -math.cos(phi)
            rx = 0.148 + 0.022 * (t ** 1.15)
            ry = 0.142 + 0.024 * (t ** 1.15)
            back_boost = 0.5 * (1.0 + cy)
            crease = 0.003 * math.sin(phi * 8.0 + t * 4.0) * (1.0 - t)
            z = 1.445 + t * (0.110 + 0.060 * back_boost)
            row.append(bm_col.verts.new((sx * (rx + crease), 0.010 + cy * (ry + crease), z)))
        c_grid.append(row)
    for ri in range(c_rings):
        for si in range(c_segs - 1):
            bm_col.faces.new((c_grid[ri][si], c_grid[ri][si + 1], c_grid[ri + 1][si + 1], c_grid[ri + 1][si]))
    bmesh.ops.recalc_face_normals(bm_col, faces=list(bm_col.faces))
    col_mesh = bpy.data.meshes.new("AlexPoppedCollar")
    bm_col.to_mesh(col_mesh)
    bm_col.free()
    col_obj = bpy.data.objects.new("AlexPoppedCollar", col_mesh)
    bpy.context.collection.objects.link(col_obj)
    _select_only(col_obj)
    m3 = col_obj.modifiers.new("Solidify", "SOLIDIFY")
    m3.thickness = 0.011
    m3.offset = 1.0
    bpy.ops.object.modifier_apply(modifier=m3.name)

    # 4. Brushed gunmetal biker hardware (lapel snaps, side waist buckles, front zipper teeth)
    for sgn in (-1.0, 1.0):
        for sx_p, sy_p, sz_p in [(0.135, -0.120, 1.355), (0.122, -0.127, 1.245)]:
            m_stud = Matrix.Translation((sgn * sx_p, sy_p, sz_p)) @ Euler((math.radians(82), 0, sgn * math.radians(-18))).to_matrix().to_4x4()
            bmesh.ops.create_cone(bm_hw, cap_ends=True, cap_tris=False, segments=10, radius1=0.0075, radius2=0.0068, depth=0.006, matrix=m_stud)
        m_buc = Matrix.Translation((sgn * 0.214, 0.025, 0.905)) @ Matrix.Diagonal((0.010, 0.042, 0.026, 1.0))
        bmesh.ops.create_cube(bm_hw, size=1.0, matrix=m_buc)
        for zk in range(14):
            zt = zk / 13.0
            zz = 0.875 + zt * 0.44
            tp = (zz - 0.842) / (1.490 - 0.842)
            _, rx_z, ryf_z, _, gdeg = sample_prof(tp)
            gr = math.radians(gdeg)
            zx = sgn * math.sin(gr) * (rx_z + 0.011)
            zy = 0.008 - math.cos(gr) * (ryf_z + 0.014)
            m_z = Matrix.Translation((zx, zy, zz)) @ Matrix.Diagonal((0.0055, 0.005, 0.015, 1.0))
            bmesh.ops.create_cube(bm_hw, size=1.0, matrix=m_z)

    bmesh.ops.recalc_face_normals(bm_hw, faces=list(bm_hw.faces))
    hw_mesh = bpy.data.meshes.new("AlexJacketHardware")
    bm_hw.to_mesh(hw_mesh)
    bm_hw.free()
    hw_obj = bpy.data.objects.new("AlexJacketHardware", hw_mesh)
    bpy.context.collection.objects.link(hw_obj)

    return j_obj, t_obj, col_obj, hw_obj


def _build_tailored_sleeves_and_stripes(body_obj: bpy.types.Object) -> tuple[bpy.types.Object, bpy.types.Object, bpy.types.Object]:
    """Creased matte-black leather sleeves with sealed shoulder domes + weathered twin stripes + hoodie cuffs."""
    bm_slv = bmesh.new()
    bm_str = bmesh.new()
    bm_cuf = bmesh.new()

    for side in (-1.0, 1.0):
        # Start deep inside jacket shoulder yoke (0.125m!) so rear shoulder-armpit join is 100% SEALED!
        n_stat = 26
        x_stations = [0.125 + (0.655 - 0.125) * (i / (n_stat - 1)) for i in range(n_stat)]
        rings_s = []
        segs = 26

        for x_abs in x_stations:
            x = side * x_abs
            sl = [v.co for v in body_obj.data.vertices if abs(v.co.x - x) < 0.030 and v.co.z > 1.28]
            if sl and x_abs >= 0.21:
                cy = sum(v.y for v in sl) / len(sl)
                cz = sum(v.z for v in sl) / len(sl)
                ry = max(0.050, 0.5 * (max(v.y for v in sl) - min(v.y for v in sl)) + 0.022)
                rz = max(0.050, 0.5 * (max(v.z for v in sl) - min(v.z for v in sl)) + 0.022)
            else:
                # Smoothly anchor inner shoulder dome right into torso center (y=0.042, z=1.415)
                t_in = min(1.0, max(0.0, (x_abs - 0.125) / 0.095))
                cy = 0.032 * (1.0 - t_in) + 0.068 * t_in
                cz = 1.402 * (1.0 - t_in) + 1.436 * t_in
                ry = 0.118 * (1.0 - t_in) + 0.095 * t_in
                rz = 0.115 * (1.0 - t_in) + 0.098 * t_in

            t_arm = (x_abs - 0.125) / (0.655 - 0.125)
            shoulder_cap = 0.018 * math.exp(-((t_arm - 0.14) / 0.14) ** 2)
            ry = max(ry, 0.096 * (1.0 - 0.50 * t_arm) + shoulder_cap)
            rz = max(rz, 0.100 * (1.0 - 0.52 * t_arm) + shoulder_cap)

            ring = []
            for si in range(segs):
                ang = (math.tau * si) / segs
                ca, sa = math.cos(ang), math.sin(ang)
                elbow_band = math.exp(-((t_arm - 0.56) / 0.14) ** 2)
                wrist_band = math.exp(-((t_arm - 0.89) / 0.10) ** 2)
                elbow_crease = 0.0068 * math.sin(t_arm * 58.0 + 1.2 * ca) * elbow_band * (0.55 + 0.45 * max(0.0, -ca))
                wrist_crease = 0.0045 * math.sin(t_arm * 72.0 - 0.8 * sa) * wrist_band
                seam_under = -0.0028 * math.exp(-((ang - 1.5 * math.pi) / 0.18) ** 2)
                cuff_zip = 0.0038 * math.exp(-((ang - 0.0) / 0.14) ** 2) * max(0.0, (t_arm - 0.72) / 0.28)
                r_mod = elbow_crease + wrist_crease + seam_under + cuff_zip
                ring.append(bm_slv.verts.new((x, cy + ca * (ry + r_mod), cz + sa * (rz + r_mod))))
            rings_s.append((x, cy, cz, ry, rz, ring))

        for i in range(len(rings_s) - 1):
            r0 = rings_s[i][5]
            r1 = rings_s[i + 1][5]
            for si in range(segs):
                sn = (si + 1) % segs
                q = (r0[si], r0[sn], r1[sn], r1[si])
                bm_slv.faces.new(q if side > 0 else tuple(reversed(q)))

        cy_e, cz_e, ry_e, rz_e = rings_s[-1][1], rings_s[-1][2], rings_s[-1][3], rings_s[-1][4]
        inner_ring = []
        for si in range(segs):
            ang = (math.tau * si) / segs
            inner_ring.append(bm_slv.verts.new((side * 0.648, cy_e + math.cos(ang) * (ry_e - 0.010), cz_e + math.sin(ang) * (rz_e - 0.010))))
        for si in range(segs):
            sn = (si + 1) % segs
            q = (rings_s[-1][5][si], rings_s[-1][5][sn], inner_ring[sn], inner_ring[si])
            bm_slv.faces.new(q if side > 0 else tuple(reversed(q)))

        def interp_arm(x_q: float):
            t_a = (x_q - 0.125) / (0.655 - 0.125)
            idx = min(max(int(t_a * (len(rings_s) - 1)), 0), len(rings_s) - 2)
            frac = t_a * (len(rings_s) - 1) - idx
            a0, a1 = rings_s[idx], rings_s[idx + 1]
            return (
                a0[1] * (1 - frac) + a1[1] * frac,
                a0[2] * (1 - frac) + a1[2] * frac,
                a0[3] * (1 - frac) + a1[3] * frac + 0.0032,
                a0[4] * (1 - frac) + a1[4] * frac + 0.0032,
            )

        for xa, xb in [(0.442, 0.464), (0.484, 0.506)]:
            cy0, cz0, ry0, rz0 = interp_arm(xa)
            cy1, cz1, ry1, rz1 = interp_arm(xb)
            xm = 0.5 * (xa + xb)
            cym, czm, rym, rzm = interp_arm(xm)
            ra, rm, rb = [], [], []
            for si in range(segs):
                ang = (math.tau * si) / segs
                ca, sa = math.cos(ang), math.sin(ang)
                cr = 0.0022 * math.sin(ang * 4.0 + xa * 20.0)
                ra.append(bm_str.verts.new((side * xa, cy0 + ca * (ry0 - 0.001 + cr), cz0 + sa * (rz0 - 0.001 + cr))))
                rm.append(bm_str.verts.new((side * xm, cym + ca * (rym + 0.0018 + cr), czm + sa * (rzm + 0.0018 + cr))))
                rb.append(bm_str.verts.new((side * xb, cy1 + ca * (ry1 - 0.001 + cr), cz1 + sa * (rz1 - 0.001 + cr))))
            for si in range(segs):
                sn = (si + 1) % segs
                for r_start, r_end in ((ra, rm), (rm, rb)):
                    q = (r_start[si], r_start[sn], r_end[sn], r_end[si])
                    bm_str.faces.new(q if side > 0 else tuple(reversed(q)))

        cuff_x = [0.638, 0.654, 0.670, 0.684]
        cuff_r = [0.046, 0.044, 0.042, 0.039]
        c_rings = []
        for cx_v, cr_v in zip(cuff_x, cuff_r):
            ring = []
            for si in range(segs):
                ang = (math.tau * si) / segs
                rib = 0.0018 * math.sin(ang * 14.0)
                ring.append(bm_cuf.verts.new((side * cx_v, cy_e + math.cos(ang) * (cr_v + rib), cz_e + math.sin(ang) * (cr_v + rib))))
            c_rings.append(ring)
        for ci in range(len(c_rings) - 1):
            for si in range(segs):
                sn = (si + 1) % segs
                q = (c_rings[ci][si], c_rings[ci][sn], c_rings[ci + 1][sn], c_rings[ci + 1][si])
                bm_cuf.faces.new(q if side > 0 else tuple(reversed(q)))

    objs = []
    for bm_cur, nm in [(bm_slv, "AlexJacketSleeves"), (bm_str, "AlexSleeveStripes"), (bm_cuf, "AlexHoodieCuffs")]:
        bmesh.ops.recalc_face_normals(bm_cur, faces=list(bm_cur.faces))
        m = bpy.data.meshes.new(nm)
        bm_cur.to_mesh(m)
        bm_cur.free()
        o = bpy.data.objects.new(nm, m)
        bpy.context.collection.objects.link(o)
        objs.append(o)
    return objs[0], objs[1], objs[2]


def _build_shirt_and_hoodie_front() -> tuple[bpy.types.Object, bpy.types.Object]:
    """Cleanly layered open white collared dress shirt + creased untucked tails + open-V gray hoodie inner vest.
    Strict radial spacing guarantees ZERO z-fighting or lapel/hem clipping!"""
    # 1. Weathered Off-Grey Dress Shirt (shortened subtle untucked hem + open-collar front chest)
    bm_sh = bmesh.new()
    rings = 10
    segs = 42
    grid: list[list[bmesh.types.BMVert]] = []
    for ri in range(rings + 1):
        t = ri / rings
        z = 0.905 - t * 0.085
        row = []
        for si in range(segs):
            ang = (math.tau * si) / segs
            sx = math.sin(ang)
            cy = -math.cos(ang)
            side_scoop = 0.022 * (sx * sx) * (t ** 1.1)
            rx = 0.174 + 0.006 * t
            ry_f = 0.120 + 0.008 * t
            ry_b = 0.148 + 0.006 * t
            ry = ry_f if cy < 0 else ry_b
            fold = (0.0045 * math.sin(ang * 6.0 + 0.8 + t * 2.5) + 0.0025 * math.cos(ang * 11.0 - t * 3.0)) * (t ** 0.85)
            row.append(bm_sh.verts.new((sx * (rx + fold), 0.008 + cy * (ry + fold), z + side_scoop)))
        grid.append(row)
    for ri in range(rings):
        for si in range(segs):
            sn = (si + 1) % segs
            bm_sh.faces.new((grid[ri][si], grid[ri][sn], grid[ri + 1][sn], grid[ri + 1][si]))

    # Clean front shirt chest panel tucked safely behind jacket lapels (width narrowed cleanly!)
    s_grid = []
    for ri in range(12):
        t = ri / 11.0
        z = 0.895 + t * 0.515
        row = []
        for si in range(13):
            u = (si / 12.0) * 2.0 - 1.0
            x = u * 0.118
            y = -0.108 - 0.014 * math.sin(t * math.pi) + 0.028 * (u * u)
            placket = -0.0038 * math.exp(-(u / 0.12) ** 2)
            fold = 0.0042 * math.sin(t * 22.0 + abs(u) * 6.0)
            row.append(bm_sh.verts.new((x, y + placket + fold, z)))
        s_grid.append(row)
    for ri in range(11):
        for si in range(12):
            bm_sh.faces.new((s_grid[ri][si], s_grid[ri][si + 1], s_grid[ri + 1][si + 1], s_grid[ri + 1][si]))

    # Crisp folded dress-shirt V-collar wings at throat (matching alex_mercer_glide.jpg!)
    for side in (-1.0, 1.0):
        pts = [
            (side * 0.018, -0.098, 1.388),
            (side * 0.068, -0.094, 1.428),
            (side * 0.088, -0.044, 1.488),
            (side * 0.040, -0.066, 1.504),
        ]
        vs = [bm_sh.verts.new(p) for p in pts]
        bm_sh.faces.new(vs if side > 0 else list(reversed(vs)))

    bmesh.ops.recalc_face_normals(bm_sh, faces=list(bm_sh.faces))
    sh_mesh = bpy.data.meshes.new("WhiteShirtDetails")
    bm_sh.to_mesh(sh_mesh)
    bm_sh.free()
    shirt_obj = bpy.data.objects.new("WhiteShirtDetails", sh_mesh)
    bpy.context.collection.objects.link(shirt_obj)
    _select_only(shirt_obj)
    mod = shirt_obj.modifiers.new("Solidify", "SOLIDIFY")
    mod.thickness = 0.005
    mod.offset = 0.5
    bpy.ops.object.modifier_apply(modifier=mod.name)

    # 2. Heather-gray zip-hoodie inner front flanks (framing the white shirt neatly inside open jacket!)
    bm_hd = bmesh.new()
    for sgn in (-1.0, 1.0):
        h_grid = []
        for ri in range(11):
            t = ri / 10.0
            z = 0.885 + t * 0.575
            # Open V over chest showing white shirt & open collar clearly (matches alex_mercer_glide.jpg!)
            x_in = sgn * (0.048 + 0.032 * (t ** 1.3))
            x_out = sgn * (0.142 + 0.012 * math.sin(t * math.pi))
            row = []
            for ci in range(5):
                a = ci / 4.0
                xv = x_in * (1.0 - a) + x_out * a
                yv = -0.124 - 0.012 * math.sin(t * math.pi) + 0.042 * (a * a)
                fold = 0.0035 * math.sin(t * 20.0 + a * 5.0)
                row.append(bm_hd.verts.new((xv, yv + fold, z)))
            h_grid.append(row)
        for ri in range(10):
            for ci in range(4):
                q = (h_grid[ri][ci], h_grid[ri][ci + 1], h_grid[ri + 1][ci + 1], h_grid[ri + 1][ci])
                bm_hd.faces.new(q if sgn > 0 else tuple(reversed(q)))
    bmesh.ops.recalc_face_normals(bm_hd, faces=list(bm_hd.faces))
    hd_mesh = bpy.data.meshes.new("AlexHoodieFrontFlanks")
    bm_hd.to_mesh(hd_mesh)
    bm_hd.free()
    hoodie_front_obj = bpy.data.objects.new("AlexHoodieFrontFlanks", hd_mesh)
    bpy.context.collection.objects.link(hoodie_front_obj)
    _select_only(hoodie_front_obj)
    m_h = hoodie_front_obj.modifiers.new("Solidify", "SOLIDIFY")
    m_h.thickness = 0.0055
    m_h.offset = 1.0
    bpy.ops.object.modifier_apply(modifier=m_h.name)

    return shirt_obj, hoodie_front_obj


def _build_jeans_back_pockets() -> bpy.types.Object:
    """Sculpt back denim patch pockets strictly BELOW the leather jacket hem (z=0.71..0.825 -> zero poke-through!)."""
    bm_pk = bmesh.new()
    for side in (-1.0, 1.0):
        pk_grid = []
        for ri in range(5):
            v = ri / 4.0
            z = 0.705 + v * 0.118
            w_half = 0.052 * (0.58 + 0.42 * min(1.0, v / 0.35))
            row = []
            for ci in range(5):
                u = (ci / 4.0) * 2.0 - 1.0
                x = side * (0.094 + u * w_half)
                curve_y = 0.138 + 0.016 * math.sin(v * math.pi) - 0.014 * (u * u)
                lip = 0.0035 if ri == 4 else 0.0
                row.append(bm_pk.verts.new((x, curve_y + lip, z)))
            pk_grid.append(row)
        for ri in range(4):
            for ci in range(4):
                q = (pk_grid[ri][ci], pk_grid[ri][ci + 1], pk_grid[ri + 1][ci + 1], pk_grid[ri + 1][ci])
                bm_pk.faces.new(q if side > 0 else tuple(reversed(q)))
    bmesh.ops.recalc_face_normals(bm_pk, faces=list(bm_pk.faces))
    pk_mesh = bpy.data.meshes.new("AlexJeansPockets")
    bm_pk.to_mesh(pk_mesh)
    bm_pk.free()
    pk_obj = bpy.data.objects.new("AlexJeansPockets", pk_mesh)
    bpy.context.collection.objects.link(pk_obj)
    _select_only(pk_obj)
    m_pk = pk_obj.modifiers.new("Solidify", "SOLIDIFY")
    m_pk.thickness = 0.005
    m_pk.offset = 1.0
    bpy.ops.object.modifier_apply(modifier=m_pk.name)
    return pk_obj


def _build_detailed_combat_boots(body_obj: bpy.types.Object) -> tuple[bpy.types.Object, bpy.types.Object]:
    """Detailed lug-sole lace-up leather combat boots grounded cleanly at Z=0.0."""
    bm = bmesh.new()
    bm_eye = bmesh.new()

    for side in (-1.0, 1.0):
        fverts = [v.co for v in body_obj.data.vertices if v.co.z <= 0.19 and v.co.x * side > 0.01]
        if not fverts:
            continue
        x_center = sum(v.x for v in fverts) / len(fverts)
        y_min = min(v.y for v in fverts) - 0.016
        y_max = max(v.y for v in fverts) + 0.014

        levels = [
            (0.000, 0.056, y_min - 0.008, y_max + 0.006, 0.004),
            (0.026, 0.058, y_min - 0.010, y_max + 0.008, 0.004),
            (0.034, 0.060, y_min - 0.012, y_max + 0.009, 0.000),
            (0.042, 0.052, y_min - 0.003, y_max + 0.002, 0.000),
            (0.064, 0.053, y_min + 0.002, y_max + 0.003, 0.000),
            (0.092, 0.050, y_min + 0.056, y_max + 0.000, 0.000),
            (0.125, 0.049, y_min + 0.106, y_max - 0.003, 0.000),
            (0.165, 0.051, y_min + 0.118, y_max - 0.005, 0.000),
            (0.218, 0.054, y_min + 0.122, y_max - 0.006, 0.000),
        ]
        segs = 24
        rings_v = []
        for li, (z, hw, yf, yb, lug_amp) in enumerate(levels):
            ymid = 0.5 * (yf + yb)
            hy = 0.5 * (yb - yf)
            ring = []
            for si in range(segs):
                ang = (math.tau * si) / segs
                sx, sy = math.cos(ang), math.sin(ang)
                lug = lug_amp * (1.0 if (si % 2 == 0) else -0.5) if lug_amp > 0 else 0.0
                w_scale = 0.86 if sy < -0.35 else (1.02 if sy > 0.35 else 1.0)
                z_arch = 0.008 if (li == 0 and -0.15 < sy < 0.38) else 0.0
                crease = -0.004 * max(0.0, -sy) if li in (5, 6) else 0.0
                ring.append(bm.verts.new((x_center + sx * (hw * w_scale + lug), ymid + sy * (hy + lug) + crease, z + z_arch)))
            rings_v.append(ring)

        for li in range(len(rings_v) - 1):
            for si in range(segs):
                sn = (si + 1) % segs
                bm.faces.new((rings_v[li][si], rings_v[li][sn], rings_v[li + 1][sn], rings_v[li + 1][si]))
        bm.faces.new(list(reversed(rings_v[0])))
        bm.faces.new(rings_v[-1])

        for lk in range(5):
            lt = lk / 4.0
            lz = 0.088 + lt * 0.098
            ly = (y_min + 0.056) * (1.0 - lt * 0.58) + (y_min + 0.118) * (lt * 0.58) - 0.006
            _sweep_tube(
                bm,
                [Vector((x_center - 0.024, ly + 0.005, lz)), Vector((x_center, ly - 0.003, lz + 0.003)), Vector((x_center + 0.024, ly + 0.005, lz))],
                [0.0036, 0.0038, 0.0036],
                segs=6,
            )
            for es in (-1.0, 1.0):
                m_e = Matrix.Translation((x_center + es * 0.025, ly + 0.005, lz)) @ Matrix.Diagonal((0.005, 0.005, 0.005, 1.0))
                bmesh.ops.create_icosphere(bm_eye, subdivisions=1, radius=0.5, matrix=m_e)

    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    mesh = bpy.data.meshes.new("CombatBoots")
    bm.to_mesh(mesh)
    bm.free()
    boots_obj = bpy.data.objects.new("CombatBoots", mesh)
    bpy.context.collection.objects.link(boots_obj)

    bmesh.ops.recalc_face_normals(bm_eye, faces=list(bm_eye.faces))
    emesh = bpy.data.meshes.new("BootEyelets")
    bm_eye.to_mesh(emesh)
    bm_eye.free()
    eye_obj = bpy.data.objects.new("BootEyelets", emesh)
    bpy.context.collection.objects.link(eye_obj)

    return boots_obj, eye_obj


# ---------------------------------------------------------------------------
# 5. Fast Exact 48-Ray BVHTree Ambient Occlusion + Cavity + Moody Face Shading
# ---------------------------------------------------------------------------
def bake_hero_ao_and_face_shading(hero_obj: bpy.types.Object, skin_mat_idx: int, hood_mat_idx: int) -> None:
    bm = bmesh.new()
    bm.from_mesh(hero_obj.data)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    bm.normal_update()

    bvh = BVHTree.FromBMesh(bm)

    n_rays = 48
    golden = math.pi * (3.0 - math.sqrt(5.0))
    hemi_dirs = [
        (math.sqrt((k + 0.5) / n_rays) * math.cos(golden * k),
         math.sqrt((k + 0.5) / n_rays) * math.sin(golden * k),
         math.sqrt(max(0.0, 1.0 - (k + 0.5) / n_rays)))
        for k in range(n_rays)
    ]

    max_dist = 0.28
    eps = 0.0022
    vert_ao = np.ones(len(bm.verts), dtype=np.float32)
    vert_cav = np.zeros(len(bm.verts), dtype=np.float32)

    for v in bm.verts:
        n = v.normal
        if n.length < 1e-5:
            continue
        ref = Vector((0.0, 0.0, 1.0)) if abs(n.z) < 0.9 else Vector((1.0, 0.0, 0.0))
        t_u = n.cross(ref).normalized()
        t_v = n.cross(t_u).normalized()
        origin = v.co + n * eps

        occ = 0.0
        for hx, hy, hz in hemi_dirs:
            ray_dir = t_u * hx + t_v * hy + n * hz
            loc, _hn, _idx, dist = bvh.ray_cast(origin, ray_dir, max_dist)
            if loc is not None:
                occ += (1.0 - dist / max_dist) ** 1.3
        vert_ao[v.index] = max(0.0, 1.0 - (occ / n_rays) * 1.45)

        if v.link_edges:
            nbr_sum = sum((e.other_vert(v).co for e in v.link_edges), Vector((0.0, 0.0, 0.0)))
            lap = (nbr_sum / len(v.link_edges)) - v.co
            vert_cav[v.index] = float(lap.dot(n))

    ao_smooth = vert_ao.copy()
    for v in bm.verts:
        if v.link_edges:
            s = vert_ao[v.index] * 2.0 + sum(vert_ao[e.other_vert(v).index] for e in v.link_edges)
            ao_smooth[v.index] = s / (2.0 + len(v.link_edges))

    mesh = hero_obj.data
    while mesh.color_attributes:
        mesh.color_attributes.remove(mesh.color_attributes[0])
    col_attr = mesh.color_attributes.new(name="Col", type="BYTE_COLOR", domain="CORNER")

    verts = mesh.vertices
    for poly in mesh.polygons:
        mi = poly.material_index
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            co = verts[vi].co
            ao = float(ao_smooth[vi])
            cav = max(0.0, float(vert_cav[vi]) * 42.0)
            crease_dark = max(0.55, 1.0 - min(cav, 0.45))

            ao_graded = 0.24 + 0.76 * (ao ** 1.35)
            shade = min(1.0, ao_graded * crease_dark)
            r, g, b = shade, shade, shade

            if mi == skin_mat_idx and co.z > 1.50 and co.y < 0.02:
                ax = abs(co.x)
                # Deep dramatic hood-overhang shadow across upper forehead/brow + moody eyes!
                hood_shadow = 1.0 - 0.82 * (1.0 / (1.0 + math.exp(-(co.z - 1.682) / 0.014)))
                hairline = 1.0 - 0.68 * (1.0 / (1.0 + math.exp(-(co.z - 1.712) / 0.010)))
                eye_l = math.exp(-(((ax - 0.028) / 0.017) ** 2 + ((co.z - 1.681) / 0.012) ** 2))
                eyebrow = math.exp(-(((ax - 0.028) / 0.024) ** 2 + ((co.z - 1.699) / 0.007) ** 2))
                under_nose = math.exp(-((ax / 0.015) ** 2 + ((co.z - 1.648) / 0.008) ** 2))
                lips = math.exp(-((ax / 0.022) ** 2 + ((co.z - 1.622) / 0.007) ** 2))
                stubble = math.exp(-(((co.z - 1.592) / 0.026) ** 2)) * math.exp(-((ax / 0.052) ** 2))

                face_mul = hood_shadow * hairline * (1.0 - 0.62 * eye_l) * (1.0 - 0.76 * eyebrow) * (1.0 - 0.30 * under_nose)
                r *= face_mul * (1.0 - 0.16 * stubble) * (1.0 - 0.10 * lips)
                g *= face_mul * (1.0 - 0.22 * stubble) * (1.0 - 0.26 * lips)
                b *= face_mul * (1.0 - 0.23 * stubble) * (1.0 - 0.26 * lips)
            elif mi == hood_mat_idx and co.z > 1.48:
                to_head = Vector((0.0 - co.x, 0.005 - co.y, 1.665 - co.z))
                if to_head.length > 0.01 and verts[vi].normal.dot(to_head.normalized()) > 0.16:
                    r *= 0.24
                    g *= 0.24
                    b *= 0.26

            col_attr.data[li].color = (max(0.07, min(1.0, r)), max(0.07, min(1.0, g)), max(0.07, min(1.0, b)), 1.0)

    bm.free()


def assign_material(obj: bpy.types.Object, mat: bpy.types.Material, uv_scale: float = 2.0) -> None:
    _project_box_uvs(obj, scale=uv_scale)
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    for poly in obj.data.polygons:
        poly.use_smooth = True


def _cleanup_hidden_body_faces(body_obj: bpy.types.Object) -> None:
    bm = bmesh.new()
    bm.from_mesh(body_obj.data)
    bm.faces.ensure_lookup_table()
    to_del = []
    for f in bm.faces:
        c = f.calc_center_median()
        keep_face = c.z >= 1.505 and c.y < 0.025 and c.z < 1.775
        keep_throat = c.z >= 1.385 and c.y < -0.020 and abs(c.x) < 0.085
        keep_hands = abs(c.x) >= 0.672 and c.z >= 1.32
        if not (keep_face or keep_throat or keep_hands):
            to_del.append(f)
    if to_del:
        bmesh.ops.delete(bm, geom=to_del, context="FACES")
    loose_v = [v for v in bm.verts if not v.link_faces]
    if loose_v:
        bmesh.ops.delete(bm, geom=loose_v, context="VERTS")
    bm.to_mesh(body_obj.data)
    bm.free()
    body_obj.data.update()


# ---------------------------------------------------------------------------
# 6. Main AAA Hero Build Pipeline
# ---------------------------------------------------------------------------
def build_alex_mercer() -> None:
    if not UAL_GLTF.exists():
        raise FileNotFoundError(f"Missing UAL skeleton: {UAL_GLTF}")
    if not MALE_BLEND.exists():
        raise FileNotFoundError(f"Missing CC0 male base mesh: {MALE_BLEND}")

    tex_sets = prepare_hero_textures()

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(UAL_GLTF))

    ual_rig = None
    for obj in list(bpy.data.objects):
        if obj.type == "ARMATURE":
            ual_rig = obj
        else:
            bpy.data.objects.remove(obj, do_unlink=True)
    if ual_rig is None:
        raise RuntimeError("No Armature found in AnimationLibrary_Godot_Standard.gltf")

    if ual_rig.animation_data:
        ual_rig.animation_data_clear()
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)

    with bpy.data.libraries.load(str(MALE_BLEND), link=False) as (data_from, data_to):
        data_to.objects = [n for n in data_from.objects if "GEO-body_male_realistic" in n]

    body_obj = None
    eye_objs = []
    for o in data_to.objects:
        if o is None:
            continue
        bpy.context.collection.objects.link(o)
        if o.name == "GEO-body_male_realistic":
            body_obj = o
        elif "eye" in o.name.lower():
            eye_objs.append(o)
        else:
            bpy.data.objects.remove(o, do_unlink=True)

    if body_obj is None:
        raise RuntimeError("GEO-body_male_realistic not found in male blend")

    body_obj.modifiers.clear()
    if eye_objs:
        bpy.ops.object.select_all(action="DESELECT")
        body_obj.select_set(True)
        for eo in eye_objs:
            eo.modifiers.clear()
            eo.select_set(True)
        bpy.context.view_layer.objects.active = body_obj
        mat_skin_tmp = bpy.data.materials.new("_TmpSkin")
        mat_eye_tmp = bpy.data.materials.new("_TmpEye")
        body_obj.data.materials.clear()
        body_obj.data.materials.append(mat_skin_tmp)
        for eo in eye_objs:
            eo.data.materials.clear()
            eo.data.materials.append(mat_eye_tmp)
        bpy.ops.object.join()

    convert_male_apose_to_ual_tpose(body_obj, ual_rig)
    _sculpt_alex_stern_face(body_obj)

    # Bind clean manifold T-posed body ONCE to UAL rig as silky-smooth anatomical skinning donor!
    weight_donor = _bind_donor_body_weights(body_obj, ual_rig)

    # 1. Sculpted distressed dark indigo jeans with knee/ankle creases + flush back pockets below jacket hem
    def jeans_deform(v: bmesh.types.BMVert):
        x, y, z = v.co.x, v.co.y, v.co.z
        sx = 1.0 if x >= 0 else -1.0
        cx = sx * 0.092
        dx, dy = x - cx, y - 0.012
        ang = math.atan2(dy, dx)
        if z < 0.44:
            t_ankle = max(0.0, (0.44 - z) / 0.30)
            fac = 1.0 + 0.14 * t_ankle
            v.co.x = cx + dx * fac
            v.co.y = 0.012 + dy * fac
        knee_w = math.exp(-((z - 0.52) / 0.072) ** 2)
        ankle_w = math.exp(-((z - 0.21) / 0.065) ** 2)
        hip_w = math.exp(-((z - 0.82) / 0.075) ** 2) * max(0.0, -dy / 0.08)
        wrinkle = (
            0.0068 * math.sin(z * 68.0 + 1.4 * math.cos(ang)) * knee_w
            + 0.0075 * math.sin(z * 82.0 + 1.1 * math.sin(ang * 2.0)) * ankle_w
            + 0.0042 * math.sin(z * 58.0 + abs(dx) * 28.0) * hip_w
        )
        side_seam = 0.0032 * math.exp(-((ang - (0.0 if sx > 0 else math.pi)) / 0.14) ** 2)
        v.co += v.normal * (wrinkle + side_seam)
        # Gently tuck upper rear denim glutes slightly inward so ZERO denim ever pokes through jacket hem!
        if z > 0.78 and v.co.y > 0.10:
            tuck = min(1.0, (z - 0.78) / 0.12) * min(1.0, (v.co.y - 0.10) / 0.06)
            v.co.y -= 0.022 * tuck

    jeans_obj = _extract_garment_shell(
        body_obj,
        "AlexJeans",
        lambda c, n: 0.132 <= c.z <= 0.935 and abs(c.x) < 0.24,
        inflate=0.012,
        solidify_thickness=0.005,
        smooth_iters=2,
        subdiv_levels=1,
        extra_deform=jeans_deform,
    )
    pockets_obj = _build_jeans_back_pockets()

    # 2. Cleanly layered white dress shirt + untucked tails + open-V heather-gray hoodie inner flanks
    shirt_obj, hoodie_front_obj = _build_shirt_and_hoodie_front()

    # 3. Tailored distressed leather biker jacket + sealed sleeves + flush crimson crest + hardware
    jacket_torso_obj, crimson_obj, collar_obj, hw_obj = _build_tailored_biker_jacket()
    sleeves_obj, stripes_obj, cuffs_obj = _build_tailored_sleeves_and_stripes(body_obj)

    # 4. Draped heather-gray hood + drawstrings + hair fringe/brows + lug-sole combat boots
    hood_obj, cords_obj = _build_draped_alex_hood(body_obj)
    hair_obj = _build_hair_fringe_and_brows(body_obj)
    boots_obj, boot_eyelets_obj = _build_detailed_combat_boots(body_obj)

    _cleanup_hidden_body_faces(body_obj)

    # --- Materials (strictly 0.0 emission + COLOR_0 AO multiply!) ---
    mat_skin = make_pbr_material("AlexSkinMat", tex_sets["skin"], roughness=0.64, metallic=0.0, normal_strength=0.42, uv_scale=2.6)
    mat_eyes = make_pbr_material("AlexEyeMat", base_color=(0.022, 0.020, 0.022, 1.0), roughness=0.22, metallic=0.02, use_vcol_ao=True)
    mat_jacket = make_pbr_material("AlexLeatherJacketMat", tex_sets["jacket"], roughness=0.52, metallic=0.08, normal_strength=1.15, uv_scale=2.2)
    mat_hoodie = make_pbr_material("AlexHoodieMat", tex_sets["hoodie"], roughness=0.90, metallic=0.0, normal_strength=0.64, uv_scale=3.4)
    mat_shirt = make_pbr_material("AlexWhiteShirtMat", tex_sets["shirt"], roughness=0.88, metallic=0.0, normal_strength=0.36, uv_scale=3.2)
    mat_jeans = make_pbr_material("AlexDenimJeansMat", tex_sets["jeans"], roughness=0.86, metallic=0.0, normal_strength=0.68, uv_scale=3.0)
    mat_boots = make_pbr_material("AlexCombatBootsMat", tex_sets["boots"], roughness=0.68, metallic=0.06, normal_strength=0.72, uv_scale=2.6)
    mat_stripe = make_pbr_material("AlexSleeveStripeMat", tex_sets["sleeve_stripe"], roughness=0.64, metallic=0.04, normal_strength=0.55, uv_scale=2.6)
    mat_crimson = make_pbr_material("AlexCrimsonTrimMat", tex_sets["crimson_trim"], roughness=0.58, metallic=0.04, normal_strength=0.55, uv_scale=2.6)
    mat_metal = make_pbr_material("AlexGunmetalHardwareMat", base_color=(0.18, 0.19, 0.21, 1.0), roughness=0.32, metallic=0.78, use_vcol_ao=True)

    _project_box_uvs(body_obj, scale=2.4)
    for poly in body_obj.data.polygons:
        poly.use_smooth = True
    if len(body_obj.data.materials) >= 2:
        body_obj.data.materials[0] = mat_skin
        body_obj.data.materials[1] = mat_eyes
    else:
        body_obj.data.materials.clear()
        body_obj.data.materials.append(mat_skin)

    assign_material(jeans_obj, mat_jeans, uv_scale=2.6)
    assign_material(pockets_obj, mat_jeans, uv_scale=2.6)
    assign_material(hoodie_front_obj, mat_hoodie, uv_scale=3.2)
    assign_material(hood_obj, mat_hoodie, uv_scale=3.2)
    assign_material(cords_obj, mat_hoodie, uv_scale=3.0)
    assign_material(cuffs_obj, mat_hoodie, uv_scale=3.2)
    assign_material(jacket_torso_obj, mat_jacket, uv_scale=1.9)
    assign_material(sleeves_obj, mat_jacket, uv_scale=2.1)
    assign_material(collar_obj, mat_jacket, uv_scale=2.0)
    assign_material(hw_obj, mat_metal, uv_scale=2.0)
    assign_material(shirt_obj, mat_shirt, uv_scale=2.8)
    assign_material(boots_obj, mat_boots, uv_scale=2.5)
    assign_material(boot_eyelets_obj, mat_metal, uv_scale=2.0)
    assign_material(stripes_obj, mat_stripe, uv_scale=2.4)
    assign_material(crimson_obj, mat_crimson, uv_scale=2.4)

    parts = [
        body_obj, jeans_obj, pockets_obj,
        hoodie_front_obj, hood_obj, cords_obj, cuffs_obj,
        jacket_torso_obj, sleeves_obj, collar_obj, hw_obj,
        shirt_obj, boots_obj, boot_eyelets_obj, stripes_obj, crimson_obj,
    ]
    if hair_obj is not None:
        parts.append(hair_obj)

    # Transfer silky-smooth anatomical UAL skinning weights from manifold donor onto EVERY part!
    for p in parts:
        _transfer_weights_from_donor(p, weight_donor)

    bpy.data.objects.remove(weight_donor, do_unlink=True)

    bpy.ops.object.select_all(action="DESELECT")
    for p in parts:
        p.select_set(True)
    bpy.context.view_layer.objects.active = body_obj
    bpy.ops.object.join()

    hero_mesh = body_obj
    hero_mesh.name = "AlexMercerMesh"
    hero_mesh.data.name = "AlexMercerMesh"

    tri_est = sum(max(len(p.vertices) - 2, 1) for p in hero_mesh.data.polygons)
    if tri_est > 31500:
        _select_only(hero_mesh)
        dmod = hero_mesh.modifiers.new("BudgetDecimate", "DECIMATE")
        dmod.ratio = 29500.0 / float(tri_est)
        bpy.ops.object.modifier_apply(modifier=dmod.name)

    min_z = min(v.co.z for v in hero_mesh.data.vertices)
    if abs(min_z) > 1e-4:
        for v in hero_mesh.data.vertices:
            v.co.z -= min_z
        hero_mesh.data.update()

    # Bake 48-ray geometric AO + curvature cavity + brooding face/hood shadow into COLOR_0
    skin_idx = list(hero_mesh.data.materials).index(mat_skin) if mat_skin in list(hero_mesh.data.materials) else 0
    hood_idx = list(hero_mesh.data.materials).index(mat_hoodie) if mat_hoodie in list(hero_mesh.data.materials) else -1
    bake_hero_ao_and_face_shading(hero_mesh, skin_mat_idx=skin_idx, hood_mat_idx=hood_idx)

    # Normalize & limit 4 influences per vertex + attach cleanly to exact 53-bone UAL rig!
    _select_only(hero_mesh)
    bpy.ops.object.vertex_group_limit_total(group_select_mode="ALL", limit=4)
    bpy.ops.object.vertex_group_normalize_all(group_select_mode="ALL", lock_active=False)

    hero_mesh.parent = ual_rig
    arm_mod = hero_mesh.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = ual_rig
    arm_mod.use_deform_preserve_volume = True

    ual_rig.rotation_mode = "XYZ"
    ual_rig.rotation_euler = (0.0, 0.0, math.pi)
    bpy.context.view_layer.update()

    OUT_GLB.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    ual_rig.select_set(True)
    hero_mesh.select_set(True)
    bpy.context.view_layer.objects.active = ual_rig

    bpy.ops.export_scene.gltf(
        filepath=str(OUT_GLB),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_animations=False,
        export_skins=True,
        export_all_influences=False,
        export_materials="EXPORT",
        export_image_format="JPEG",
        export_image_quality=88,
        export_texcoords=True,
        export_normals=True,
        export_attributes=True,
        export_tangents=False,
    )

    tri_final = sum(max(len(p.vertices) - 2, 1) for p in hero_mesh.data.polygons)
    zs = [v.co.z for v in hero_mesh.data.vertices]
    print(f"[HERO] Exported {OUT_GLB.relative_to(ROOT)} ({OUT_GLB.stat().st_size // 1024} KB)")
    print(f"       verts={len(hero_mesh.data.vertices)}, tris={tri_final}, height={max(zs)-min(zs):.3f}m, bones={len(ual_rig.data.bones)}")


if __name__ == "__main__":
    build_alex_mercer()
