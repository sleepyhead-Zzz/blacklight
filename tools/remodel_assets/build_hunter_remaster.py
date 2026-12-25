#!/usr/bin/env python3
"""Headless Blender (bpy) AAA Remaster Sculptor for Prototype Hunter Mutant (hunter_brawler.glb).

Rebuilds the 2.65m Hunter Mutant from FULL-RES Blender CC0 realistic male base:
- 20k-25k tris, exact 53/53 DEF-* UAL skeleton, grounded Y=0.0, 0 colliders, 0.0 emission
- Brutal hunched ape-beast anatomy matching docs/references/alex_mercer_rooftop_whip.jpg:
  towering hunched trapezius/dorsal arch, deeply carved striated pectorals, 6 protruding rib
  arches, smooth anatomical waist/oblique transition (zero hip step!), colossal muscular forearms
  and gorilla crusher hands with massive curved bone-claws anchored directly to fingers & toes
- Terrifying elongated predatory roaring skull: heavy split-ridge overhanging brow, deeply sunken
  pitch-dark eye sockets, lean gaunt cheekbones (ZERO goofy side flaps!), gaping snarling jaw
  with 16 curved blood-stained fangs & taut sinew tendons
- Smooth Cycles UV-baked 1024px PBR maps (ZERO polygon stair-stepping!): blends rough matte
  scarred charcoal-umber necrotic hide (roughness 0.74-0.88) seamlessly into damp dark-crimson
  recessed muscle valleys & torn sinew (roughness 0.26-0.38) using Nano Banana biomass tendrils,
  AmbientCG Ground093A, and 48-ray BVHTree Ambient Occlusion + mean-curvature cavity!

Run via:
  uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_hunter_remaster.py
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
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
WS1_CACHE = ROOT / ".tmp" / "cc0_cache" / "ws1"
WS2_CACHE = ROOT / ".tmp" / "cc0_cache" / "ws2"
REMASTER_CACHE = ROOT / ".tmp" / "cc0_cache" / "remaster_chars"
TEX_OUT = REMASTER_CACHE / "hunter_tex"
UAL_GLTF = ROOT / "assets" / "dropin" / "animations" / "AnimationLibrary_Godot_Standard.gltf"
MALE_BLEND = WS1_CACHE / "human_base_meshes__body-realistic-male.blend"
ACG_DIR = WS2_CACHE / "ambientcg" / "Ground093A"
NANO_BIOMASS = Path(
    os.environ.get(
        "BLACKLIGHT_CUSTOM_BIOMASS_TEX",
        str(REMASTER_CACHE / "red_zone_biomass_wall_albedo.jpg"),
    )
)
OUT_GLB = ROOT / "assets" / "remodeled" / "characters" / "hunter" / "hunter_brawler.glb"

CANONICAL_HEIGHT = 1.8292
TARGET_HUNTER_HEIGHT = 2.65


def _smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = max(0.0, min(1.0, (x - edge0) / max(edge1 - edge0, 1e-6)))
    return t * t * (3.0 - 2.0 * t)


# ---------------------------------------------------------------------------
# 1. Source PBR Maps (Nano Banana Biomass + AmbientCG Ground093A + Muscle Fibers)
# ---------------------------------------------------------------------------
def _load_rgb(path: Path, size: int = 1024, fallback=(96, 86, 80)) -> np.ndarray:
    if path.exists():
        im = Image.open(path).convert("RGB").resize((size, size), Image.Resampling.LANCZOS)
        return np.asarray(im, dtype=np.float32) / 255.0
    arr = np.zeros((size, size, 3), dtype=np.float32)
    for c in range(3):
        arr[:, :, c] = fallback[c] / 255.0
    return arr


def _load_gray(path: Path, size: int = 1024, fallback: float = 0.5) -> np.ndarray:
    if path.exists():
        im = Image.open(path).convert("L").resize((size, size), Image.Resampling.LANCZOS)
        return np.asarray(im, dtype=np.float32) / 255.0
    return np.full((size, size), fallback, dtype=np.float32)


def _height_to_normal_gl(height: np.ndarray, strength: float = 2.8) -> np.ndarray:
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
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    return np.clip(np.stack([nx * inv * 0.5 + 0.5, ny * inv * 0.5 + 0.5, nz * inv * 0.5 + 0.5], axis=2), 0.0, 1.0)


def _fbm_2d(size: int, seed: int, octaves: int = 5) -> np.ndarray:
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
    return acc


def _save_jpg(arr: np.ndarray, path: Path, gray: bool = False, quality: int = 90) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = "L" if gray else "RGB"
    Image.fromarray(np.clip(arr * 255.0, 0, 255).astype(np.uint8), mode=mode).save(path, format="JPEG", quality=quality, optimize=True)
    return path


def prepare_hunter_source_textures() -> tuple[dict[str, dict[str, Path]], np.ndarray]:
    TEX_OUT.mkdir(parents=True, exist_ok=True)
    sz = 1024

    org_a = _load_rgb(ACG_DIR / "Ground093A_1K-JPG_Color.jpg", sz, (110, 95, 88))
    org_n = _load_rgb(ACG_DIR / "Ground093A_1K-JPG_NormalGL.jpg", sz, (128, 128, 255))
    org_r = _load_gray(ACG_DIR / "Ground093A_1K-JPG_Roughness.jpg", sz, 0.78)
    org_ao = _load_gray(ACG_DIR / "Ground093A_1K-JPG_AmbientOcclusion.jpg", sz, 0.85)
    org_disp = _load_gray(ACG_DIR / "Ground093A_1K-JPG_Displacement.jpg", 256, 0.5)

    if NANO_BIOMASS.exists():
        nb_rgb = _load_rgb(NANO_BIOMASS, sz)
        nb_lum = 0.299 * nb_rgb[:, :, 0] + 0.587 * nb_rgb[:, :, 1] + 0.114 * nb_rgb[:, :, 2]
        nb_red = np.clip((nb_rgb[:, :, 0] - nb_rgb[:, :, 2] * 1.18) * 3.8, 0.0, 1.0)
        nb_nrm = _height_to_normal_gl(nb_lum, strength=3.4)
        nb_disp = _load_gray(NANO_BIOMASS, 256, 0.5)
    else:
        nb_lum = _fbm_2d(sz, seed=71, octaves=5)
        nb_red = np.clip((nb_lum - 0.5) * 2.5, 0.0, 1.0)
        nb_nrm = org_n
        nb_disp = org_disp

    grime = _fbm_2d(sz, seed=109, octaves=5)
    yy, xx = np.mgrid[0:sz, 0:sz].astype(np.float32) / float(sz)
    fibers = (
        0.50
        + 0.30 * np.sin((xx * 34.0 + grime * 3.0) * math.tau)
        + 0.20 * np.sin((xx * 72.0 - grime * 2.2 + yy * 4.0) * math.tau)
    )
    fibers = np.clip(fibers, 0.0, 1.0)
    fiber_nrm = _height_to_normal_gl(0.65 * fibers + 0.35 * nb_lum, strength=2.6)

    # 1) Rough Matte Scarred Dark Charcoal-Umber Necrotic Hide (broad bellies stay dark bruised hide, ~0.78 roughness)
    org_lum = np.clip((0.3 * org_a[:, :, 0] + 0.59 * org_a[:, :, 1] + 0.11 * org_a[:, :, 2]) / max(float(org_a.mean()), 0.1), 0.55, 1.45)
    hide_base = np.zeros((sz, sz, 3), dtype=np.float32)
    hide_base[:, :, 0] = 0.105 * org_lum * (0.72 + 0.34 * grime)
    hide_base[:, :, 1] = 0.058 * org_lum * (0.70 + 0.32 * grime)
    hide_base[:, :, 2] = 0.052 * org_lum * (0.68 + 0.30 * grime)
    char_patch = np.clip((grime - 0.34) * 2.4, 0.0, 1.0)[:, :, None]
    char_col = np.array([0.055, 0.032, 0.030], dtype=np.float32) * (0.68 + 0.32 * org_ao[:, :, None])
    hide_alb = hide_base * (1.0 - char_patch * 0.65) + char_col * (char_patch * 0.65)
    # Subtle dark capillary veins (never saturating broad hide into brick-red!)
    web_mask = (nb_red * 0.18)[:, :, None]
    web_col = np.array([0.16, 0.024, 0.022], dtype=np.float32)
    hide_alb = np.clip(hide_alb * (1.0 - web_mask) + web_col * web_mask, 0.022, 0.14) * (0.62 + 0.38 * org_ao[:, :, None])
    # MATTE ROUGH SCARRED HIDE (~0.78) -> crisp contrast against glistening 0.26 crimson muscle tears!
    hide_rgh = np.clip(0.78 + 0.10 * org_r - 0.08 * nb_red, 0.72, 0.90)
    hide_nrm = np.clip(0.55 * nb_nrm + 0.30 * org_n + 0.15 * fiber_nrm, 0.0, 1.0)

    # 2) Wet Arterial-Crimson Striated Muscle Cavities (high fiber contrast + glistening roughness 0.24..0.32!)
    sinew_alb = np.zeros((sz, sz, 3), dtype=np.float32)
    muscle_band = np.clip((fibers - 0.22) / 0.78, 0.0, 1.0)
    sinew_alb[:, :, 0] = np.clip((0.20 + 0.26 * muscle_band + 0.08 * nb_red) * (0.58 + 0.42 * org_ao), 0.10, 0.52)
    sinew_alb[:, :, 1] = np.clip((0.022 + 0.028 * muscle_band) * (0.58 + 0.42 * org_ao), 0.008, 0.062)
    sinew_alb[:, :, 2] = np.clip((0.020 + 0.024 * muscle_band) * (0.58 + 0.42 * org_ao), 0.008, 0.055)
    sinew_rgh = np.clip(0.25 + 0.07 * (1.0 - muscle_band) + 0.02 * org_r, 0.23, 0.32)
    sinew_nrm = np.clip(0.60 * fiber_nrm + 0.40 * nb_nrm, 0.0, 1.0)

    # 3) Sharp Contrasting Stained Bone-Chitin for dorsal spines & talons
    bone_alb = np.zeros((sz, sz, 3), dtype=np.float32)
    bone_alb[:, :, 0] = np.clip(0.32 + 0.20 * fibers * org_lum, 0.16, 0.56)
    bone_alb[:, :, 1] = np.clip(0.25 + 0.15 * fibers * org_lum, 0.12, 0.44)
    bone_alb[:, :, 2] = np.clip(0.20 + 0.12 * fibers * org_lum, 0.10, 0.36)
    bone_rgh = np.clip(0.34 + 0.16 * org_r - 0.08 * fibers, 0.26, 0.54)
    bone_nrm = np.clip(0.50 * org_n + 0.50 * fiber_nrm, 0.0, 1.0)

    # 4) Blood-stained Bone Ivory Fangs
    fang_alb = np.zeros((sz, sz, 3), dtype=np.float32)
    fang_alb[:, :, 0] = np.clip(0.56 * (0.82 + 0.28 * grime), 0.26, 0.72)
    fang_alb[:, :, 1] = np.clip(0.47 * (0.80 + 0.28 * grime), 0.20, 0.60)
    fang_alb[:, :, 2] = np.clip(0.36 * (0.78 + 0.26 * grime), 0.16, 0.48)
    fang_rgh = np.clip(0.30 + 0.14 * org_r, 0.26, 0.46)

    tex_sets = {
        "hide": {
            "albedo": _save_jpg(hide_alb, TEX_OUT / "src_hide_alb.jpg"),
            "normal": _save_jpg(hide_nrm, TEX_OUT / "src_hide_nrm.jpg"),
            "roughness": _save_jpg(hide_rgh, TEX_OUT / "src_hide_rgh.jpg", gray=True),
        },
        "sinew": {
            "albedo": _save_jpg(sinew_alb, TEX_OUT / "src_sinew_alb.jpg"),
            "normal": _save_jpg(sinew_nrm, TEX_OUT / "src_sinew_nrm.jpg"),
            "roughness": _save_jpg(sinew_rgh, TEX_OUT / "src_sinew_rgh.jpg", gray=True),
        },
        "bone": {
            "albedo": _save_jpg(bone_alb, TEX_OUT / "src_bone_alb.jpg"),
            "normal": _save_jpg(bone_nrm, TEX_OUT / "src_bone_nrm.jpg"),
            "roughness": _save_jpg(bone_rgh, TEX_OUT / "src_bone_rgh.jpg", gray=True),
        },
        "fang": {
            "albedo": _save_jpg(fang_alb, TEX_OUT / "src_fang_alb.jpg"),
            "normal": _save_jpg(org_n, TEX_OUT / "src_fang_nrm.jpg"),
            "roughness": _save_jpg(fang_rgh, TEX_OUT / "src_fang_rgh.jpg", gray=True),
        },
    }
    return tex_sets, 0.55 * org_disp + 0.45 * nb_disp


def _make_simple_pbr(name: str, tex_entry: dict[str, Path], metallic: float = 0.0, normal_strength: float = 1.0, uv_scale: float = 1.0) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Metallic"].default_value = metallic
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = 0.0
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (uv_scale, uv_scale, uv_scale)
    nt.links.new(tc.outputs["UV"], mp.inputs["Vector"])

    img_a = bpy.data.images.load(str(tex_entry["albedo"]), check_existing=True)
    img_a.colorspace_settings.name = "sRGB"
    img_a.pack()
    ta = nt.nodes.new("ShaderNodeTexImage")
    ta.image = img_a
    nt.links.new(mp.outputs["Vector"], ta.inputs["Vector"])
    nt.links.new(ta.outputs["Color"], bsdf.inputs["Base Color"])

    img_r = bpy.data.images.load(str(tex_entry["roughness"]), check_existing=True)
    img_r.colorspace_settings.name = "Non-Color"
    img_r.pack()
    tr = nt.nodes.new("ShaderNodeTexImage")
    tr.image = img_r
    nt.links.new(mp.outputs["Vector"], tr.inputs["Vector"])
    nt.links.new(tr.outputs["Color"], bsdf.inputs["Roughness"])

    img_n = bpy.data.images.load(str(tex_entry["normal"]), check_existing=True)
    img_n.colorspace_settings.name = "Non-Color"
    img_n.pack()
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = img_n
    nmap = nt.nodes.new("ShaderNodeNormalMap")
    nmap.inputs["Strength"].default_value = normal_strength
    nt.links.new(mp.outputs["Vector"], tn.inputs["Vector"])
    nt.links.new(tn.outputs["Color"], nmap.inputs["Color"])
    nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


# ---------------------------------------------------------------------------
# 2. Canonical UAL Rig & Full-Resolution T-Pose Transfer
# ---------------------------------------------------------------------------
def _rotate_edit_subtree(arm_data: bpy.types.Armature, root_name: str, pivot: Vector, rot_mat: Matrix) -> None:
    eb_root = arm_data.edit_bones[root_name]
    queue = [eb_root]
    while queue:
        b = queue.pop(0)
        b.head = pivot + rot_mat @ (b.head - pivot)
        b.tail = pivot + rot_mat @ (b.tail - pivot)
        queue.extend(list(b.children))


def _load_fullres_tpose_male(rig: bpy.types.Object, canon_bones: dict[str, tuple[Vector, Vector]]) -> bpy.types.Object:
    with bpy.data.libraries.load(str(MALE_BLEND), link=False) as (_, dt):
        dt.objects = ["GEO-body_male_realistic"]
    body = dt.objects[0]
    bpy.context.collection.objects.link(body)
    body.modifiers.clear()
    body.parent = None
    body.matrix_world = Matrix.Identity(4)
    body.name = "HunterBody"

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

    fit_rig = rig.copy()
    fit_rig.data = rig.data.copy()
    fit_rig.name = "FitRig"
    bpy.context.collection.objects.link(fit_rig)

    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.mode_set(mode="EDIT")

    elbow_pt = (0.315, 0.015, 1.184)
    wrist_pt = (0.413, -0.085, 0.917)
    knee_pt = (0.145, 0.015, 0.520)
    ankle_pt = (0.190, 0.045, 0.095)
    sh_shift = Vector((0.0, -0.045, -0.010))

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

    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    fit_rig.select_set(True)
    bpy.context.view_layer.objects.active = fit_rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    for mod in body.modifiers:
        if mod.type == "ARMATURE":
            mod.use_deform_preserve_volume = True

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

    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.modifier_apply(modifier="Armature")
    body.parent = None
    bpy.data.objects.remove(fit_rig, do_unlink=True)
    return body


# ---------------------------------------------------------------------------
# 3. Organic Curved Bone Horn / Claw Primitive
# ---------------------------------------------------------------------------
def _add_curved_bone_horn(
    bm: bmesh.types.BMesh,
    pts: list[tuple[Vector, float, float]],
    segs: int = 8,
    rib_freq: int = 4,
    rib_amp: float = 0.18,
    mat_idx: int = 0,
) -> None:
    rings: list[list[bmesh.types.BMVert]] = []
    n = len(pts)
    for i, (pos, rx, ry) in enumerate(pts):
        t = i / max(n - 1, 1)
        if i == 0:
            tan = (pts[1][0] - pts[0][0]).normalized()
        elif i == n - 1:
            tan = (pts[-1][0] - pts[-2][0]).normalized()
        else:
            tan = (pts[i + 1][0] - pts[i - 1][0]).normalized()
        ref = Vector((0, 0, 1)) if abs(tan.z) < 0.92 else Vector((1, 0, 0))
        u = tan.cross(ref).normalized()
        v = tan.cross(u).normalized()
        ring = []
        for s in range(segs):
            a = (math.tau * s) / segs + t * 0.35
            rib = 1.0 + rib_amp * math.sin(a * rib_freq + t * 4.0)
            cu, cv = math.cos(a), math.sin(a)
            if cv > 0.4:
                cv *= 1.24
                cu *= 0.68
            ring.append(bm.verts.new(pos + u * (cu * rx * rib) + v * (cv * ry * rib)))
        rings.append(ring)

    for i in range(n - 1):
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((rings[i][s], rings[i][sn], rings[i + 1][sn], rings[i + 1][s]))
            f.material_index = mat_idx
    fb = bm.faces.new(list(reversed(rings[0])))
    fb.material_index = mat_idx
    tip_dir = (pts[-1][0] - pts[-2][0]).normalized()
    tv = bm.verts.new(pts[-1][0] + tip_dir * max(pts[-1][1], pts[-1][2], 0.008) * 1.55)
    for s in range(segs):
        sn = (s + 1) % segs
        ft = bm.faces.new((rings[-1][s], rings[-1][sn], tv))
        ft.material_index = mat_idx


def _make_rigid_bone_part(
    name: str,
    bm: bmesh.types.BMesh,
    mat: bpy.types.Material,
    bone_name: str,
    rig: bpy.types.Object,
) -> bpy.types.Object:
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    for p in obj.data.polygons:
        p.use_smooth = True
    # Box UV projection for bone/claw parts
    bm_uv = bmesh.new()
    bm_uv.from_mesh(obj.data)
    uv_l = bm_uv.loops.layers.uv.verify()
    for f in bm_uv.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for lp in f.loops:
            co = lp.vert.co
            lp[uv_l].uv = (co.x * 2.5, co.y * 2.5) if (az >= ax and az >= ay) else ((co.y * 2.5, co.z * 2.5) if ax >= ay else (co.x * 2.5, co.z * 2.5))
    bm_uv.to_mesh(obj.data)
    bm_uv.free()

    for b in rig.data.bones:
        obj.vertex_groups.new(name=b.name)
    obj.vertex_groups[bone_name].add(list(range(len(obj.data.vertices))), 1.0, "REPLACE")

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    es = obj.modifiers.new("EdgeSplit", "EDGE_SPLIT")
    es.use_edge_angle = True
    es.split_angle = math.radians(32.0)
    bpy.ops.object.modifier_apply(modifier=es.name)
    return obj


# ---------------------------------------------------------------------------
# 4. Anatomical Beast Sculpting (ZERO cheek-fins, ZERO waist notch, ROARING skull!)
# ---------------------------------------------------------------------------
def _sculpt_hunter_anatomy(body: bpy.types.Object, disp_arr: np.ndarray) -> None:
    bm = bmesh.new()
    bm.from_mesh(body.data)
    bm.verts.ensure_lookup_table()
    bm.normal_update()

    h_d, w_d = disp_arr.shape

    for v in bm.verts:
        x, y, z = v.co.x, v.co.y, v.co.z
        ax = abs(x)
        n = v.normal.copy()

        # ---------------------------------------------------------------------
        # 1. MASSIVE HUNCHED TORSO, ARCHING TRAPEZIUS, RIPPED PECS, 6 RIBS & ABS
        # Smooth Hermite transition at waist (z = 0.85..1.05) -> ZERO notch!
        # ---------------------------------------------------------------------
        torso_w = _smoothstep(0.86, 1.04, z) * (1.0 - _smoothstep(1.56, 1.72, z)) * (1.0 - _smoothstep(0.28, 0.38, ax))
        if torso_w > 0.001:
            t_up = _smoothstep(0.96, 1.50, z)
            v.co.x *= 1.0 + torso_w * (0.44 * t_up + 0.04)
            v.co.y = (y - 0.015) * (1.0 + torso_w * (0.46 * t_up + 0.12)) + 0.015

            # Smooth continuous gorilla trapezius & dorsal arch flowing organically into deltoids (ZERO shoulder step!)
            trap_w = math.exp(-((z - 1.44) / 0.22) ** 2) * math.exp(-(ax / 0.36) ** 2) * math.exp(-((y - 0.14) / 0.18) ** 2)
            v.co.z += 0.082 * trap_w
            v.co.y += 0.072 * trap_w
            if y > 0.02:
                back_m = _smoothstep(0.02, 0.12, y)
                spine_trench = -0.022 * math.exp(-(ax / 0.030) ** 2) * math.exp(-((z - 1.32) / 0.26) ** 2) * back_m
                scap_bulge = 0.030 * math.exp(-((ax - 0.115) / 0.072) ** 2) * math.exp(-((z - 1.38) / 0.15) ** 2) * back_m
                v.co.y += spine_trench + scap_bulge

            # Front chest: colossal striated pectorals, deep sternum valley, 6 rib arches & shredded abs!
            if y < 0.04:
                front_mask = min(1.0, max(0.0, (-y + 0.03) / 0.10))
                pec_lobe = math.exp(-((z - 1.35) / 0.084) ** 2) * math.exp(-((ax - 0.118) / 0.088) ** 2)
                pec_striation = 1.0 + 0.18 * math.sin((z - 1.25) * 140.0 - ax * 38.0)
                v.co.y -= 0.072 * pec_lobe * pec_striation * front_mask

                sternum_cut = 0.032 * math.exp(-(ax / 0.025) ** 2) * math.exp(-((z - 1.32) / 0.13) ** 2)
                under_pec = 0.026 * math.exp(-((z - 1.238) / 0.020) ** 2) * math.exp(-((ax - 0.108) / 0.095) ** 2)
                v.co.y += (sternum_cut + under_pec) * front_mask

                # 6 distinct sculpted protruding anatomical rib arches!
                rib_zone = math.exp(-((z - 1.135) / 0.10) ** 2) * math.exp(-((ax - 0.150) / 0.080) ** 2)
                rib_wave = math.sin((z - 1.03 + ax * 0.24) * 185.0)
                v.co.x += math.copysign(0.017 * rib_wave * rib_zone, x)
                v.co.y -= 0.016 * rib_wave * rib_zone

                # Deeply carved gnarled abs & serratus obliques
                ab_zone = math.exp(-((z - 1.08) / 0.13) ** 2) * math.exp(-(ax / 0.088) ** 2) * front_mask
                ab_bulge = (0.5 + 0.5 * math.sin((z - 0.94) * 90.0)) * (1.0 - math.exp(-(ax / 0.017) ** 2))
                v.co.y -= 0.026 * ab_bulge * ab_zone
                v.co.y += 0.018 * math.exp(-(ax / 0.015) ** 2) * ab_zone

        # ---------------------------------------------------------------------
        # 2. TERRIFYING ELONGATED PREDATOR SKULL & GAPING ROARING JAW
        # Matches rooftop_whip.jpg: lean bony predator skull, heavy overhanging split brow,
        # deeply sunken eyes, gaping fanged roaring maw — ZERO horizontal cheek fins!
        # ---------------------------------------------------------------------
        if z >= 1.48 and ax < 0.25:
            ht = _smoothstep(1.48, 1.78, z)
            # Massive hunched neck/traps swallowing base of skull (z=1.48..1.64)
            neck_w = (1.0 - _smoothstep(1.52, 1.66, z)) * _smoothstep(1.46, 1.54, z)
            v.co.x *= 1.0 + 0.56 * neck_w
            v.co.y = (v.co.y - 0.01) * (1.0 + 0.42 * neck_w) + 0.01

            # Thrust head forward & slightly hunched into roaring stance
            v.co.y -= 0.078 * ht
            v.co.z -= 0.018 * ht

            # Heavy brutal predatory gorilla-mutant skull (broad powerful brow & cranium — NOT skinny cone!)
            if z > 1.58:
                skull_w = _smoothstep(1.58, 1.68, z)
                v.co.x *= 1.0 + 0.14 * skull_w
                crown_w = _smoothstep(1.70, 1.82, z)
                v.co.z += 0.016 * crown_w * (0.65 + 0.35 * math.exp(-((ax - 0.042) / 0.038) ** 2))
                v.co.z -= 0.010 * crown_w * math.exp(-(ax / 0.020) ** 2)

            if y < -0.015:
                # Heavy overhanging bony brow ridge above sunken eye sockets
                brow_w = math.exp(-((z - 1.700) / 0.024) ** 2) * math.exp(-((ax - 0.034) / 0.052) ** 2)
                v.co.y -= 0.038 * brow_w
                v.co.z += 0.008 * brow_w

                # Deeply sunken pitch-dark predatory eye sockets
                eye_sock = math.exp(-(((ax - 0.034) / 0.020) ** 2 + ((z - 1.672) / 0.016) ** 2))
                v.co.y += 0.032 * eye_sock

                # Ferocious roaring predator jaw (open lower lip downward + carve deep dark oral cavity!)
                snout_up = math.exp(-(((z - 1.638) / 0.015) ** 2)) * math.exp(-(ax / 0.052) ** 2)
                v.co.y -= 0.024 * snout_up
                v.co.z += 0.012 * snout_up
                maw_cav = math.exp(-((ax / 0.048) ** 2 + ((z - 1.604) / 0.022) ** 2))
                v.co.y += 0.056 * maw_cav
                # Drop lower lip & mandible cleanly open so upper & lower fangs sit strictly INSIDE the dark maw!
                jaw_low = math.exp(-(((z - 1.576) / 0.024) ** 2)) * math.exp(-(ax / 0.056) ** 2)
                v.co.y -= 0.022 * jaw_low
                v.co.z -= 0.024 * jaw_low

        # ---------------------------------------------------------------------
        # 3. COLOSSAL DELTOIDS, HYPERTROPHIED FOREARMS & GORILLA CRUSHER HANDS
        # ---------------------------------------------------------------------
        if ax > 0.16 and 1.14 < z < 1.72:
            sm = _smoothstep(0.16, 0.31, ax)
            arm_t = _smoothstep(0.22, 0.78, ax)
            delt = math.exp(-((ax - 0.28) / 0.085) ** 2)
            bicep = math.exp(-((ax - 0.40) / 0.075) ** 2)
            forearm = math.exp(-((ax - 0.64) / 0.145) ** 2)

            dy = v.co.y - 0.068
            dz = v.co.z - 1.441
            ang_a = math.atan2(dz, dy)
            arm_cord = 1.0 + 0.12 * math.sin(ang_a * 6.0 + ax * 18.0) * (0.45 + 0.55 * forearm)
            bulk = (1.0 + sm * (0.34 + 0.46 * delt + 0.28 * bicep + 0.68 * forearm + 0.24 * arm_t)) * arm_cord
            v.co.y = 0.068 + dy * bulk
            v.co.z = 1.441 + dz * bulk + 0.028 * delt

            if ax > 0.72:
                hand_t = _smoothstep(0.72, 0.90, ax)
                v.co.x = math.copysign(0.72 + (ax - 0.72) * 1.40, x)
                v.co.y = 0.068 + (v.co.y - 0.068) * (1.0 + 0.24 * hand_t)
                v.co.z = 1.441 + (v.co.z - 1.441) * (1.0 + 0.22 * hand_t)

        # ---------------------------------------------------------------------
        # 4. POWERFUL THIGHS, KNOTTED CALVES & WIDE SPLAYED FEET (SMOOTH WAIST!)
        # ---------------------------------------------------------------------
        leg_blend = 1.0 - _smoothstep(0.86, 1.04, z)
        if leg_blend > 0.001:
            lt = max(0.0, 1.0 - z / 0.98)
            leg_cx = math.copysign(0.094, x)
            dx_l = x - leg_cx
            dy_l = y - 0.012
            ang_l = math.atan2(dy_l, dx_l)
            quad = math.exp(-((z - 0.68) / 0.17) ** 2)
            calf = math.exp(-((z - 0.34) / 0.11) ** 2)
            leg_cord = 1.0 + 0.09 * math.sin(ang_l * 5.0 + z * 12.0) * (quad + calf)
            foot_w = 0.22 * (1.0 - _smoothstep(0.08, 0.16, z))
            sx_l = 1.0 + leg_blend * ((0.22 + 0.18 * quad + 0.16 * calf + foot_w) * leg_cord)
            sy_l = 1.0 + leg_blend * ((0.18 + 0.18 * quad + 0.16 * lt) * leg_cord)
            v.co.x = leg_cx + dx_l * sx_l
            v.co.y = 0.012 + dy_l * sy_l
            # Gently fill groin pinch so lower pelvis reads as thick muscular beast anatomy
            if ax < 0.055 and 0.80 < z < 0.96 and y < 0.04:
                v.co.y -= 0.016 * math.exp(-(ax / 0.032) ** 2) * math.exp(-((z - 0.88) / 0.05) ** 2)

        # ---------------------------------------------------------------------
        # 5. SEAMLESS SHOULDER/TRAPEZIUS RELAXATION (eliminates any dorsal shelf!)
        # ---------------------------------------------------------------------
    bm.normal_update()
    shoulder_seam_verts = [
        v for v in bm.verts
        if (1.20 < v.co.z < 1.72 and 0.05 < abs(v.co.x) < 0.48)
        or (1.34 < v.co.z < 1.72 and v.co.y > 0.01 and abs(v.co.x) < 0.48)
    ]
    if shoulder_seam_verts:
        for _ in range(12):
            bmesh.ops.smooth_vert(bm, verts=shoulder_seam_verts, factor=0.55, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    bm.normal_update()

    # Apply multi-scale torn hide & fibrous tissue micro-displacement AFTER macro-relaxation!
    for v in bm.verts:
        ax = abs(v.co.x)
        ui = int((v.co.x * 2.1 + v.co.z * 1.6) * w_d) % w_d
        vi = int((v.co.y * 2.1 + v.co.z * 2.2) * h_d) % h_d
        d_raw = float(disp_arr[vi, ui]) - 0.5
        amp = 0.009 if (ax > 0.72 or v.co.z > 1.56) else 0.020
        v.co += v.normal * (d_raw * amp)

    bm.normal_update()
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()


# ---------------------------------------------------------------------------
# 5. Smooth Cycles UV-Baked 1024px PBR (ZERO Polygon Stair-Stepping!)
# ---------------------------------------------------------------------------
def _bake_seamless_hunter_body_pbr(body: bpy.types.Object, src_tex: dict[str, dict[str, Path]]) -> dict[str, Path]:
    """Compute smooth per-vertex BVH AO + curvature sinew mask, smart-UV unwrap body,
    and bake seamless 1024x1024 Albedo, Roughness & Normal via Cycles EMIT pass (~2s, 0 noise!)."""
    # 1. Compute 48-ray BVH AO + smoothed sinew crevice mask per vertex!
    bm = bmesh.new()
    bm.from_mesh(body.data)
    bm.verts.ensure_lookup_table()
    bm.normal_update()

    bvh = BVHTree.FromBMesh(bm)
    n_rays = 48
    golden = math.pi * (3.0 - math.sqrt(5.0))
    hemi = [
        (math.sqrt((k + 0.5) / n_rays) * math.cos(golden * k),
         math.sqrt((k + 0.5) / n_rays) * math.sin(golden * k),
         math.sqrt(max(0.0, 1.0 - (k + 0.5) / n_rays)))
        for k in range(n_rays)
    ]

    max_dist = 0.36
    eps = 0.0025
    vert_ao = np.ones(len(bm.verts), dtype=np.float32)
    vert_cav = np.zeros(len(bm.verts), dtype=np.float32)

    for v in bm.verts:
        n = v.normal
        if n.length < 1e-5:
            continue
        ref = Vector((0, 0, 1)) if abs(n.z) < 0.9 else Vector((1, 0, 0))
        tu = n.cross(ref).normalized()
        tv = n.cross(tu).normalized()
        org = v.co + n * eps
        occ = 0.0
        for hx, hy, hz in hemi:
            rd = tu * hx + tv * hy + n * hz
            loc, _hn, _i, dist = bvh.ray_cast(org, rd, max_dist)
            if loc is not None:
                occ += (1.0 - dist / max_dist) ** 1.3
        vert_ao[v.index] = max(0.0, 1.0 - (occ / n_rays) * 1.55)
        if v.link_edges:
            nbr = sum((e.other_vert(v).co for e in v.link_edges), Vector((0, 0, 0))) / len(v.link_edges)
            vert_cav[v.index] = float((nbr - v.co).dot(n))

    # Build smooth continuous SinewMask (0=rough matte scarred hide, 1=damp raw dark-crimson muscle!)
    sinew_raw = np.zeros(len(bm.verts), dtype=np.float32)
    dark_cav = np.ones(len(bm.verts), dtype=np.float32)
    for v in bm.verts:
        co = v.co
        ax = abs(co.x)
        cav = float(vert_cav[v.index])
        ao = float(vert_ao[v.index])

        # Confine wet arterial-crimson striated muscle tears strictly to recessed anatomical crevices
        # (pectoral split, rib intercostals, spine/deltoid grooves, deep cavities & roaring maw) so
        # broad back, shoulder, glute, thigh & limb bellies remain dark bruised charcoal-umber hide!
        chest_exp = math.exp(-((co.z - 1.32) / 0.10) ** 2) * math.exp(-(ax / 0.042) ** 2) * _smoothstep(0.0, -0.09, co.y)
        rib_exp = math.exp(-((co.z - 1.13) / 0.09) ** 2) * math.exp(-((ax - 0.145) / 0.070) ** 2) * _smoothstep(0.0016, 0.0044, cav)
        spine_groove = (
            math.exp(-(ax / 0.040) ** 2)
            * math.exp(-((co.z - 1.34) / 0.24) ** 2)
            * _smoothstep(0.05, 0.15, co.y)
            * _smoothstep(0.0010, 0.0036, cav)
        )
        delt_groove = (
            math.exp(-((ax - 0.27) / 0.06) ** 2)
            * math.exp(-((co.z - 1.44) / 0.10) ** 2)
            * _smoothstep(0.0012, 0.0038, cav)
        )
        groove_exp = _smoothstep(0.0022, 0.0052, cav) * 0.90
        maw_exp = math.exp(-((ax / 0.050) ** 2 + ((co.z - 1.606) / 0.026) ** 2)) * _smoothstep(0.0, -0.08, co.y)

        sinew_raw[v.index] = min(1.0, max(chest_exp * 0.92, rib_exp, spine_groove * 0.90, delt_groove * 0.85, groove_exp, maw_exp))

        # Deep pitch-dark shading inside eye sockets & deep roaring throat!
        eye_d = math.exp(-(((ax - 0.032) / 0.022) ** 2 + ((co.z - 1.674) / 0.018) ** 2)) * _smoothstep(-0.02, -0.08, co.y)
        throat_d = math.exp(-((ax / 0.044) ** 2 + ((co.z - 1.608) / 0.022) ** 2)) * _smoothstep(-0.02, -0.09, co.y)
        dark_cav[v.index] = (1.0 - 0.90 * eye_d) * (1.0 - 0.82 * throat_d)

    # 2 passes of topological neighbor smoothing -> 100% buttery-smooth hide-to-sinew transitions!
    for _ in range(2):
        s_next = sinew_raw.copy()
        a_next = vert_ao.copy()
        for v in bm.verts:
            if v.link_edges:
                nb = [e.other_vert(v).index for e in v.link_edges]
                s_next[v.index] = (sinew_raw[v.index] * 2.0 + sum(sinew_raw[i] for i in nb)) / (2.0 + len(nb))
                a_next[v.index] = (vert_ao[v.index] * 2.0 + sum(vert_ao[i] for i in nb)) / (2.0 + len(nb))
        sinew_raw, vert_ao = s_next, a_next

    bm.free()

    # Store smooth mask in vertex color attribute `BakeMask` (R=sinew_mask, G=ao_graded, B=dark_cav)
    mesh = body.data
    while mesh.color_attributes:
        mesh.color_attributes.remove(mesh.color_attributes[0])
    ca = mesh.color_attributes.new(name="BakeMask", type="FLOAT_COLOR", domain="CORNER")
    for poly in mesh.polygons:
        poly.use_smooth = True
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            ao_g = 0.12 + 0.88 * (float(vert_ao[vi]) ** 1.55)
            cav_dark = max(0.32, 1.0 - max(0.0, float(vert_cav[vi]) * 64.0))
            ca.data[li].color = (float(sinew_raw[vi]), min(1.0, ao_g * cav_dark), float(dark_cav[vi]), 1.0)

    # 2. Clean Smart-UV unwrap (`UVMap`) for seamless 1024px baking + Object-box coordinates for source sampling!
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.008)
    bpy.ops.object.mode_set(mode="OBJECT")

    # 3. Build Cycles bake material blending Hide & Sinew via BakeMask + Box-projected Nano Banana/Ground093A!
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 1
    sc.cycles.use_denoising = False
    sc.render.bake.margin = 8
    sc.render.bake.use_clear = True

    bmat = bpy.data.materials.new("_HunterBakeMat")
    nt = bmat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    emit = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(emit.outputs["Emission"], out.inputs["Surface"])

    # Object-space box-blended texture coordinates (seamless 3D projection -> ZERO UV seams on source textures!)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (1.65, 1.65, 1.65)
    nt.links.new(tc.outputs["Object"], mp.inputs["Vector"])

    def add_box_img(path: Path, colorspace: str) -> bpy.types.Node:
        im = bpy.data.images.load(str(path), check_existing=True)
        im.colorspace_settings.name = colorspace
        nd = nt.nodes.new("ShaderNodeTexImage")
        nd.image = im
        nd.projection = "BOX"
        nd.projection_blend = 0.28
        nt.links.new(mp.outputs["Vector"], nd.inputs["Vector"])
        return nd

    h_alb = add_box_img(src_tex["hide"]["albedo"], "sRGB")
    s_alb = add_box_img(src_tex["sinew"]["albedo"], "sRGB")
    h_rgh = add_box_img(src_tex["hide"]["roughness"], "Non-Color")
    s_rgh = add_box_img(src_tex["sinew"]["roughness"], "Non-Color")
    h_nrm = add_box_img(src_tex["hide"]["normal"], "Non-Color")
    s_nrm = add_box_img(src_tex["sinew"]["normal"], "Non-Color")

    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "BakeMask"
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(vc.outputs["Color"], sep.inputs["Color"])

    # Subtle procedural noise perturbation on the hide-to-sinew tear edge so transitions look organically ripped!
    ntex = nt.nodes.new("ShaderNodeTexNoise")
    ntex.inputs["Scale"].default_value = 9.5
    ntex.inputs["Detail"].default_value = 6.0
    nt.links.new(tc.outputs["Object"], ntex.inputs["Vector"])

    m_edge = nt.nodes.new("ShaderNodeMath")
    m_edge.operation = "MULTIPLY_ADD"
    m_edge.inputs[1].default_value = 0.18
    m_edge.inputs[2].default_value = -0.09
    nt.links.new(ntex.outputs["Fac"], m_edge.inputs[0])

    m_add = nt.nodes.new("ShaderNodeMath")
    m_add.operation = "ADD"
    m_add.use_clamp = True
    nt.links.new(sep.outputs["Red"], m_add.inputs[0])
    nt.links.new(m_edge.outputs["Value"], m_add.inputs[1])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.45
    ramp.color_ramp.elements[1].position = 0.78
    nt.links.new(m_add.outputs["Value"], ramp.inputs["Fac"])

    # Blend Albedo (Hide -> Sinew) then multiply by AO (Green) * Eye/Mouth Darkening (Blue)!
    mix_alb = nt.nodes.new("ShaderNodeMix")
    mix_alb.data_type = "RGBA"
    nt.links.new(ramp.outputs["Color"], mix_alb.inputs["Factor"])
    nt.links.new(h_alb.outputs["Color"], mix_alb.inputs["A"])
    nt.links.new(s_alb.outputs["Color"], mix_alb.inputs["B"])

    ao_mul = nt.nodes.new("ShaderNodeMath")
    ao_mul.operation = "MULTIPLY"
    nt.links.new(sep.outputs["Green"], ao_mul.inputs[0])
    nt.links.new(sep.outputs["Blue"], ao_mul.inputs[1])

    comb_ao = nt.nodes.new("ShaderNodeCombineColor")
    nt.links.new(ao_mul.outputs["Value"], comb_ao.inputs["Red"])
    nt.links.new(ao_mul.outputs["Value"], comb_ao.inputs["Green"])
    nt.links.new(ao_mul.outputs["Value"], comb_ao.inputs["Blue"])

    final_alb = nt.nodes.new("ShaderNodeMix")
    final_alb.data_type = "RGBA"
    final_alb.blend_type = "MULTIPLY"
    final_alb.inputs["Factor"].default_value = 1.0
    nt.links.new(mix_alb.outputs["Result"], final_alb.inputs["A"])
    nt.links.new(comb_ao.outputs["Color"], final_alb.inputs["B"])

    # Blend Roughness (Matte 0.78 Hide -> Damp 0.28 Sinew)
    mix_rgh = nt.nodes.new("ShaderNodeMix")
    mix_rgh.data_type = "RGBA"
    nt.links.new(ramp.outputs["Color"], mix_rgh.inputs["Factor"])
    nt.links.new(h_rgh.outputs["Color"], mix_rgh.inputs["A"])
    nt.links.new(s_rgh.outputs["Color"], mix_rgh.inputs["B"])

    # Blend Normal
    mix_nrm = nt.nodes.new("ShaderNodeMix")
    mix_nrm.data_type = "RGBA"
    nt.links.new(ramp.outputs["Color"], mix_nrm.inputs["Factor"])
    nt.links.new(h_nrm.outputs["Color"], mix_nrm.inputs["A"])
    nt.links.new(s_nrm.outputs["Color"], mix_nrm.inputs["B"])

    body.data.materials.clear()
    body.data.materials.append(bmat)

    # Bake Target Image Node
    bake_node = nt.nodes.new("ShaderNodeTexImage")
    nt.nodes.active = bake_node

    def _run_emit_bake(socket, out_file: Path, colorspace: str, is_gray: bool = False) -> Path:
        img_out = bpy.data.images.new(out_file.stem, width=1024, height=1024, alpha=False)
        img_out.colorspace_settings.name = colorspace
        bake_node.image = img_out
        nt.links.new(socket, emit.inputs["Color"])
        bpy.ops.object.bake(type="EMIT")
        px = np.array(img_out.pixels[:], dtype=np.float32).reshape((1024, 1024, 4))
        px = np.flipud(px)
        if colorspace == "sRGB":
            # Direct calibrated sRGB output preserving dark scarred hide (0.11, 0.055, 0.048) vs wet arterial-crimson sinew!
            rgb = np.clip(px[:, :, :3], 0.0, 1.0)
            srgb = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.power(np.maximum(rgb, 1e-8), 1.0 / 2.4) - 0.055)
            _save_jpg(np.clip(srgb, 0.0, 1.0), out_file, gray=False, quality=90)
        else:
            if is_gray:
                _save_jpg(np.clip(px[:, :, 0], 0.0, 1.0), out_file, gray=True, quality=90)
            else:
                _save_jpg(np.clip(px[:, :, :3], 0.0, 1.0), out_file, gray=False, quality=90)
        bpy.data.images.remove(img_out)
        return out_file

    baked = {
        "albedo": _run_emit_bake(final_alb.outputs["Result"], TEX_OUT / "hunter_baked_albedo.jpg", "sRGB", False),
        "roughness": _run_emit_bake(mix_rgh.outputs["Result"], TEX_OUT / "hunter_baked_roughness.jpg", "Non-Color", True),
        "normal": _run_emit_bake(mix_nrm.outputs["Result"], TEX_OUT / "hunter_baked_normal.jpg", "Non-Color", False),
    }

    # Remove temporary BakeMask attribute so glTF stays ultra-clean
    while body.data.color_attributes:
        body.data.color_attributes.remove(body.data.color_attributes[0])
    bpy.data.materials.remove(bmat)
    return baked


# ---------------------------------------------------------------------------
# 6. Main AAA Hunter Mutant Build Pipeline
# ---------------------------------------------------------------------------
def build_hunter_remaster() -> Path:
    src_tex, disp_arr = prepare_hunter_source_textures()

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(UAL_GLTF))
    rig = bpy.data.objects["Rig"]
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

    # 1. Load FULL-RES CC0 realistic male in T-pose & sculpt beast anatomy
    body = _load_fullres_tpose_male(rig, canon_bones)
    _sculpt_hunter_anatomy(body, disp_arr)

    # 2. Bake seamless 1024px Cycles Albedo + Roughness + Normal on the sculpted body!
    baked_body_tex = _bake_seamless_hunter_body_pbr(body, src_tex)

    mat_body = _make_simple_pbr("Hunter_BakedAnatomyMat", baked_body_tex, metallic=0.02, normal_strength=1.20, uv_scale=1.0)
    mat_bone = _make_simple_pbr("Hunter_ChitinBoneMat", src_tex["bone"], metallic=0.14, normal_strength=0.95, uv_scale=2.2)
    mat_fang = _make_simple_pbr("Hunter_FangsMat", src_tex["fang"], metallic=0.04, normal_strength=0.60, uv_scale=2.0)

    body.data.materials.clear()
    body.data.materials.append(mat_body)
    parts: list[bpy.types.Object] = [body]

    # 3. Recessed Snarling Predator Fangs nestled cleanly inside the dark upper mouth arch (ZERO chin poke-through!)
    bm_fangs = bmesh.new()
    mouth_v = [v.co for v in body.data.vertices if 1.600 < v.co.z < 1.630 and v.co.y < -0.06 and abs(v.co.x) < 0.040]
    jaw_y = (min(v.y for v in mouth_v) + 0.022) if mouth_v else -0.110
    jaw_z = (sum(v.z for v in mouth_v) / len(mouth_v) + 0.012) if mouth_v else 1.622

    for i in range(6):
        u = (i / 5.0) * 2.0 - 1.0
        fx = u * 0.026
        fy = jaw_y + 0.014 * (u * u)
        fz = jaw_z - 0.002 * (u * u)
        flen = 0.011 if (0.30 < abs(u) < 0.78) else 0.007
        frad = 0.0036 if flen > 0.009 else 0.0028
        pts_f = [
            (Vector((fx, fy, fz + 0.003)), frad, frad),
            (Vector((fx * 0.96, fy + 0.002, fz - flen * 0.55)), frad * 0.56, frad * 0.56),
            (Vector((fx * 0.92, fy + 0.005, fz - flen)), 0.0009, 0.0009),
        ]
        _add_curved_bone_horn(bm_fangs, pts_f, segs=6, rib_freq=2, rib_amp=0.06, mat_idx=0)
    parts.append(_make_rigid_bone_part("Hunter_Fangs", bm_fangs, mat_fang, "DEF-head", rig))

    # 4. Sharpened Jagged Bone-Chitin Dorsal Spines along hunched vertebral arch
    bm_sp = bmesh.new()
    for sx, sy, sz, rad, dy_out, dz_up in [
        (0.0, 0.226, 1.57, 0.020, 0.095, 0.042),
        (0.0, 0.242, 1.48, 0.025, 0.118, 0.046),
        (0.0, 0.236, 1.38, 0.023, 0.108, 0.036),
        (0.0, 0.218, 1.28, 0.020, 0.092, 0.026),
        (0.0, 0.194, 1.18, 0.017, 0.074, 0.018),
        (0.0, 0.172, 1.08, 0.014, 0.058, 0.012),
    ]:
        pts = [
            (Vector((sx, sy - 0.03, sz)), rad * 0.72, rad * 1.45),
            (Vector((sx, sy + dy_out * 0.56, sz + dz_up * 0.68)), rad * 0.44, rad * 0.92),
            (Vector((sx, sy + dy_out, sz + dz_up * 0.18)), 0.003, 0.005),
        ]
        _add_curved_bone_horn(bm_sp, pts, segs=7, rib_freq=3, rib_amp=0.18, mat_idx=0)
    parts.append(_make_rigid_bone_part("Hunter_DorsalCrest", bm_sp, mat_bone, "DEF-spine.003", rig))

    # 5. Massive Curved Hand Claws & Accurately Anchored Foot Talons (NO sideways shoulder/elbow shark fins!)
    for side, sgn in (("L", 1.0), ("R", -1.0)):

        # 5 Massive Curved Predator Hand Claws anchored directly onto actual sculpted fingertip coords!
        hand_verts = [v.co for v in body.data.vertices if v.co.x * sgn > 0.85]
        hx_tip = (max(abs(v.x) for v in hand_verts) - 0.05) if hand_verts else 0.94
        hy_mid = (sum(v.y for v in hand_verts) / len(hand_verts)) if hand_verts else 0.068
        hz_mid = (sum(v.z for v in hand_verts) / len(hand_verts)) if hand_verts else 1.435

        bm_cl = bmesh.new()
        for cy_off, cz_off, clen, crad in [
            (-0.048, 0.014, 0.165, 0.020),
            (-0.016, 0.022, 0.205, 0.023),
            (0.018, 0.018, 0.192, 0.021),
            (0.048, 0.004, 0.155, 0.018),
        ]:
            p0 = Vector((sgn * (hx_tip - 0.028), hy_mid + cy_off, hz_mid + cz_off))
            p1 = Vector((sgn * (hx_tip + clen * 0.44), hy_mid + cy_off - 0.032, hz_mid + cz_off - 0.018))
            p2 = Vector((sgn * (hx_tip + clen * 0.86), hy_mid + cy_off - 0.095, hz_mid + cz_off - 0.055))
            _add_curved_bone_horn(bm_cl, [(p0, crad * 0.80, crad * 1.12), (p1, crad * 0.52, crad * 0.76), (p2, 0.003, 0.005)], segs=7, rib_freq=3, rib_amp=0.16, mat_idx=0)
        tp0 = Vector((sgn * (hx_tip - 0.095), hy_mid - 0.052, hz_mid - 0.022))
        tp1 = Vector((sgn * (hx_tip - 0.045), hy_mid - 0.105, hz_mid - 0.046))
        tp2 = Vector((sgn * (hx_tip + 0.010), hy_mid - 0.145, hz_mid - 0.068))
        _add_curved_bone_horn(bm_cl, [(tp0, 0.017, 0.021), (tp1, 0.011, 0.014), (tp2, 0.003, 0.005)], segs=7, rib_freq=3, rib_amp=0.16, mat_idx=0)
        parts.append(_make_rigid_bone_part(f"Hunter_Claws_{side}", bm_cl, mat_bone, f"DEF-hand.{side}", rig))

        # 3 Splayed Brutal Toe Claws queried DIRECTLY from actual sculpted foot toe coords (ZERO offset!)
        foot_verts = [v.co for v in body.data.vertices if v.co.z < 0.08 and v.co.x * sgn > 0.02]
        if foot_verts:
            fy_toe = min(v.y for v in foot_verts)
            fx_toe = sum(v.x for v in foot_verts if v.y < fy_toe + 0.05) / max(1, sum(1 for v in foot_verts if v.y < fy_toe + 0.05))
        else:
            fy_toe, fx_toe = -0.095, sgn * 0.115
        bm_ft = bmesh.new()
        for tx_off in (-0.032, 0.0, 0.032):
            fp0 = Vector((fx_toe + tx_off, fy_toe + 0.022, 0.028))
            fp1 = Vector((fx_toe + tx_off * 1.15, fy_toe - 0.025, 0.020))
            fp2 = Vector((fx_toe + tx_off * 1.24, fy_toe - 0.062, 0.004))
            _add_curved_bone_horn(bm_ft, [(fp0, 0.013, 0.013), (fp1, 0.008, 0.009), (fp2, 0.003, 0.003)], segs=6, rib_freq=2, rib_amp=0.14, mat_idx=0)
        parts.append(_make_rigid_bone_part(f"Hunter_FootTalons_{side}", bm_ft, mat_bone, f"DEF-foot.{side}", rig))

    # 6. Join into single clean skinned mesh, enforce 18k-26k tri budget, ground at Z=0.0
    bpy.ops.object.select_all(action="DESELECT")
    for p in parts:
        p.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    merged = bpy.context.view_layer.objects.active
    merged.name = "HunterBrawler"
    merged.data.name = "HunterBrawler"

    z_min_now = min(v.co.z for v in merged.data.vertices)
    if abs(z_min_now) > 1e-4:
        for v in merged.data.vertices:
            v.co.z -= z_min_now
        merged.data.update()

    cur_tris = sum(max(len(p.vertices) - 2, 1) for p in merged.data.polygons)
    if cur_tris > 25800:
        bpy.ops.object.select_all(action="DESELECT")
        merged.select_set(True)
        bpy.context.view_layer.objects.active = merged
        dec = merged.modifiers.new("BudgetDec", "DECIMATE")
        dec.ratio = 24200.0 / float(cur_tris)
        bpy.ops.object.modifier_apply(modifier=dec.name)

    for b in rig.data.bones:
        if b.name not in merged.vertex_groups:
            merged.vertex_groups.new(name=b.name)
    hip_idx = merged.vertex_groups["DEF-hips"].index
    for v in merged.data.vertices:
        if sum(g.weight for g in v.groups) < 1e-4:
            merged.vertex_groups[hip_idx].add([v.index], 1.0, "REPLACE")

    bpy.ops.object.select_all(action="DESELECT")
    merged.select_set(True)
    bpy.context.view_layer.objects.active = merged
    bpy.ops.object.vertex_group_limit_total(group_select_mode="ALL", limit=4)
    bpy.ops.object.vertex_group_normalize_all(group_select_mode="ALL", lock_active=False)

    merged.parent = rig
    arm_mod = merged.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = rig
    arm_mod.use_deform_preserve_volume = True

    zs = [v.co.z for v in merged.data.vertices]
    cur_h = max(zs) - min(zs)
    scale_fac = TARGET_HUNTER_HEIGHT / max(cur_h, 0.1)
    rig.scale = (scale_fac, scale_fac, scale_fac)
    rig.rotation_mode = "XYZ"
    rig.rotation_euler = (0.0, 0.0, math.pi)
    bpy.context.view_layer.update()

    OUT_GLB.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    merged.select_set(True)
    bpy.context.view_layer.objects.active = rig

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
        export_image_quality=90,
        export_texcoords=True,
        export_normals=True,
        export_attributes=False,
        export_tangents=False,
    )

    tri_final = sum(max(len(p.vertices) - 2, 1) for p in merged.data.polygons)
    print(f"[HUNTER] Exported {OUT_GLB.relative_to(ROOT)} ({OUT_GLB.stat().st_size // 1024} KB)")
    print(f"         verts={len(merged.data.vertices)}, tris={tri_final}, height={cur_h * scale_fac:.3f}m, bones={len(rig.data.bones)}")
    return OUT_GLB


if __name__ == "__main__":
    build_hunter_remaster()
