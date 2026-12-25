#!/usr/bin/env python3
"""Headless Blender (bpy) AAA Remaster Builder for Prototype Biomass Weapons, Armor & Groundspikes.

Outputs 10 ART_BIBLE-compliant faceted wet-obsidian chitin, forged dark-steel & dark-sinew GLBs in
assets/remodeled/weapons/:
  claws_l.glb, claws_r.glb, blade_r.glb, hammerfist_l.glb, hammerfist_r.glb,
  whipfist_arm.glb, whipfist_segment.glb, shield_l.glb, armor_carapace.glb,
  groundspike_cluster.glb

Coordinate & Mount Conventions (Godot Y-up space):
- blade_r.glb: Origin (0,0,0) = DEF-forearm.R (elbow!), extends along Godot +Y through engulfed
  wrist/fist (0..0.44m) into razor beveled greatsword-scythe (+1.28m). Zero hand poke-through!
- shield_l.glb: Origin (0,0,0) = DEF-forearm.L (elbow!), wraps outer forearm cleanly along +Y.
- claws_{l,r}.glb, hammerfist_{l,r}.glb, whipfist_arm.glb: Origin (0,0,0) = wrist (DEF-hand.{L,R}),
  extends along Godot +Y with full forearm gauntlet wrap back along -Y.
- whipfist_segment.glb: 0.32m articulated barbed blade vertebra along Godot +Y.
- armor_carapace.glb: Contains TWO named meshes:
    * ArmorTorso (origin = DEF-spine.002, overlapping angular thoracic/rib/pauldron/spine plates)
    * ArmorHelm (positioned at (0, 0.395, 0.005) for standalone view; auto-reparented to DEF-head
      in player_visual_controller.gd at local ZERO so the chiseled Predator/Prototype faceted helm
      hugs Alex's skull tightly with zero bowling-ball silhouette!)
- groundspike_cluster.glb: Grounded strictly at Y = 0.0, 22 gnarled spirally twisted jagged
  faceted obsidian-steel blades erupting 1.5m..4.6m (matching docs/references/heavy_land_spikes.jpg).
- STRICT ZERO EMISSION at rest, STRICT ZERO colliders, baked BVHTree AO + sinew mask in COLOR_0.

Run via:
  uv run --python 3.13 --with bpy --with pillow --with numpy tools/remodel_assets/build_weapons.py
"""

from __future__ import annotations

import math
import os
from pathlib import Path

import bpy
import bmesh
import mathutils
from mathutils import Vector, Matrix, Euler
from mathutils.bvhtree import BVHTree
import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent.parent
WS1_TEX = ROOT / ".tmp" / "cc0_cache" / "ws1" / "textures"
WS2_TEX = ROOT / ".tmp" / "cc0_cache" / "ws2" / "polyhaven" / "textures"
REMASTER_CACHE = ROOT / ".tmp" / "cc0_cache" / "remaster_chars"
BAKED_TEX = REMASTER_CACHE / "weapons_tex"
NANO_BIOMASS = Path(
    os.environ.get(
        "BLACKLIGHT_CUSTOM_BIOMASS_TEX",
        str(REMASTER_CACHE / "red_zone_biomass_wall_albedo.jpg"),
    )
)
OUT_DIR = ROOT / "assets" / "remodeled" / "weapons"


# ---------------------------------------------------------------------------
# 1. Studio 1024px Obsidian Chitin, Forged Dark-Steel & Arterial Sinew PBR Maps
# ---------------------------------------------------------------------------
def _load_rgb(path: Path, size: int = 1024, fallback=(128, 128, 128)) -> np.ndarray:
    if path.exists():
        im = Image.open(path).convert("RGB").resize((size, size), Image.Resampling.LANCZOS)
        return np.asarray(im, dtype=np.float32) / 255.0
    arr = np.zeros((size, size, 3), dtype=np.float32)
    for c in range(3):
        arr[:, :, c] = fallback[c] / 255.0
    return arr


def _load_gray(path: Path, size: int = 1024, fallback: float = 0.25) -> np.ndarray:
    if path.exists():
        im = Image.open(path).convert("L").resize((size, size), Image.Resampling.LANCZOS)
        return np.asarray(im, dtype=np.float32) / 255.0
    return np.full((size, size), fallback, dtype=np.float32)


def _height_to_normal_gl(height: np.ndarray, strength: float = 2.6) -> np.ndarray:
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
    nx = -dx
    ny = dy
    nz = np.ones_like(height, dtype=np.float32)
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    return np.clip(np.stack([nx * inv * 0.5 + 0.5, ny * inv * 0.5 + 0.5, nz * inv * 0.5 + 0.5], axis=2), 0.0, 1.0)


def _save_jpg(arr: np.ndarray, path: Path, gray: bool = False, quality: int = 90) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = "L" if gray else "RGB"
    Image.fromarray(np.clip(arr * 255.0, 0, 255).astype(np.uint8), mode=mode).save(path, format="JPEG", quality=quality, optimize=True)
    return path


def prepare_weapon_textures() -> dict[str, dict[str, Path]]:
    BAKED_TEX.mkdir(parents=True, exist_ok=True)
    sz = 1024

    metal_a = _load_rgb(WS2_TEX / "metal_plate_02" / "albedo.jpg", sz, (95, 98, 105))
    metal_n = _load_rgb(WS2_TEX / "metal_plate_02" / "normal.jpg", sz, (128, 128, 255))
    metal_r = _load_gray(WS2_TEX / "metal_plate_02" / "roughness.jpg", sz, 0.28)
    mud_n = _load_rgb(WS1_TEX / "brown_mud_02" / "normal.jpg", sz, (128, 128, 255))
    mud_r = _load_gray(WS1_TEX / "brown_mud_02" / "roughness.jpg", sz, 0.35)

    y_g, x_g = np.mgrid[0:sz, 0:sz].astype(np.float32) / float(sz)
    fibers = (
        0.50
        + 0.24 * np.sin(x_g * math.tau * 22.0 + 1.6 * np.sin(y_g * math.tau * 4.0))
        + 0.16 * np.sin(x_g * math.tau * 47.0 - 1.3 * np.cos(y_g * math.tau * 7.0))
        + 0.10 * np.cos(y_g * math.tau * 12.0 + x_g * math.tau * 6.0)
    )
    fibers = np.clip(fibers, 0.0, 1.0)
    metal_lum = (0.3 * metal_a[:, :, 0] + 0.59 * metal_a[:, :, 1] + 0.11 * metal_a[:, :, 2])

    if NANO_BIOMASS.exists():
        bio_rgb = _load_rgb(NANO_BIOMASS, sz)
        bio_lum = 0.299 * bio_rgb[:, :, 0] + 0.587 * bio_rgb[:, :, 1] + 0.114 * bio_rgb[:, :, 2]
        bio_red_mask = np.clip((bio_rgb[:, :, 0] - bio_rgb[:, :, 2] * 1.15) * 3.5, 0.0, 1.0)
        bio_nrm = _height_to_normal_gl(bio_lum, strength=3.0)
    else:
        bio_rgb = np.zeros((sz, sz, 3), dtype=np.float32)
        bio_lum = fibers
        bio_red_mask = fibers * 0.4
        bio_nrm = mud_n

    # 1) Deep Ink-Obsidian Chitin Carapace (cool charcoal-slate striations & micro-relief, zero warm bronze!)
    chitin_alb = np.zeros((sz, sz, 3), dtype=np.float32)
    scuff = np.clip((metal_lum - 0.35) * 1.4, 0.0, 1.0)
    chitin_alb[:, :, 0] = 0.018 + 0.032 * (fibers ** 1.8) + 0.024 * scuff
    chitin_alb[:, :, 1] = 0.020 + 0.035 * (fibers ** 1.8) + 0.027 * scuff
    chitin_alb[:, :, 2] = 0.026 + 0.044 * (fibers ** 1.8) + 0.034 * scuff
    chitin_alb = np.clip(chitin_alb, 0.014, 0.12)
    chitin_rgh = np.clip(0.22 + 0.14 * (1.0 - fibers) + 0.10 * metal_r - 0.05 * scuff, 0.18, 0.42)
    chitin_nrm = np.clip(0.55 * metal_n + 0.30 * bio_nrm + 0.15 * _height_to_normal_gl(fibers, strength=2.4), 0.0, 1.0)

    # 2) Deep Recessed Dark Arterial Sinew Webbing (Nano Banana tendril texture graded to dark wet dried-blood maroon)
    sinew_alb = np.zeros((sz, sz, 3), dtype=np.float32)
    sinew_alb[:, :, 0] = np.clip(0.11 + 0.15 * bio_red_mask + 0.06 * fibers, 0.05, 0.28)
    sinew_alb[:, :, 1] = np.clip(0.020 + 0.022 * bio_lum + 0.012 * fibers, 0.01, 0.055)
    sinew_alb[:, :, 2] = np.clip(0.022 + 0.020 * bio_lum + 0.012 * fibers, 0.01, 0.055)
    sinew_rgh = np.clip(0.28 + 0.20 * (1.0 - bio_red_mask) + 0.10 * mud_r, 0.22, 0.54)
    sinew_nrm = np.clip(0.65 * bio_nrm + 0.35 * mud_n, 0.0, 1.0)

    # 3) Razor Beveled Forged Dark-Steel Edge (brushed metallic gunmetal edge highlight for blades/claws/visor)
    edge_alb = np.zeros((sz, sz, 3), dtype=np.float32)
    edge_alb[:, :, 0] = 0.11 + 0.10 * fibers + 0.07 * scuff
    edge_alb[:, :, 1] = 0.118 + 0.106 * fibers + 0.074 * scuff
    edge_alb[:, :, 2] = 0.135 + 0.118 * fibers + 0.082 * scuff
    edge_alb = np.clip(edge_alb, 0.08, 0.34)
    edge_rgh = np.clip(0.13 + 0.11 * (1.0 - fibers) + 0.06 * metal_r, 0.10, 0.28)
    edge_nrm = np.clip(0.70 * metal_n + 0.30 * _height_to_normal_gl(fibers, strength=1.5), 0.0, 1.0)

    return {
        "chitin": {
            "albedo": _save_jpg(chitin_alb, BAKED_TEX / "chitin_albedo.jpg"),
            "normal": _save_jpg(chitin_nrm, BAKED_TEX / "chitin_normal.jpg"),
            "roughness": _save_jpg(chitin_rgh, BAKED_TEX / "chitin_roughness.jpg", gray=True),
        },
        "sinew": {
            "albedo": _save_jpg(sinew_alb, BAKED_TEX / "sinew_albedo.jpg"),
            "normal": _save_jpg(sinew_nrm, BAKED_TEX / "sinew_normal.jpg"),
            "roughness": _save_jpg(sinew_rgh, BAKED_TEX / "sinew_roughness.jpg", gray=True),
        },
        "edge": {
            "albedo": _save_jpg(edge_alb, BAKED_TEX / "edge_albedo.jpg"),
            "normal": _save_jpg(edge_nrm, BAKED_TEX / "edge_normal.jpg"),
            "roughness": _save_jpg(edge_rgh, BAKED_TEX / "edge_roughness.jpg", gray=True),
        },
    }


def make_biomass_material(
    name: str,
    tex_set: dict[str, Path],
    metallic: float = 0.42,
    normal_strength: float = 1.0,
    coat_weight: float = 0.45,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Metallic"].default_value = metallic
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat_weight
        bsdf.inputs["Coat Roughness"].default_value = 0.16
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = 0.0
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (2.4, 2.4, 2.4)
    nt.links.new(tc.outputs["UV"], mp.inputs["Vector"])

    img_a = bpy.data.images.load(str(tex_set["albedo"]), check_existing=True)
    img_a.colorspace_settings.name = "sRGB"
    img_a.pack()
    ta = nt.nodes.new("ShaderNodeTexImage")
    ta.image = img_a
    nt.links.new(mp.outputs["Vector"], ta.inputs["Vector"])

    # Multiply baked COLOR_0 AO/cavity directly into Base Color
    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    nt.links.new(ta.outputs["Color"], mix.inputs["A"])
    nt.links.new(vc.outputs["Color"], mix.inputs["B"])
    nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])

    img_r = bpy.data.images.load(str(tex_set["roughness"]), check_existing=True)
    img_r.colorspace_settings.name = "Non-Color"
    img_r.pack()
    tr = nt.nodes.new("ShaderNodeTexImage")
    tr.image = img_r
    nt.links.new(mp.outputs["Vector"], tr.inputs["Vector"])
    nt.links.new(tr.outputs["Color"], bsdf.inputs["Roughness"])

    img_n = bpy.data.images.load(str(tex_set["normal"]), check_existing=True)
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
# 2. Faceted Hard-Surface + Biomechanical Sculpting Primitives & AO Baker
# ---------------------------------------------------------------------------
def _project_uvs(obj: bpy.types.Object, scale: float = 2.2) -> None:
    me = obj.data
    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    uv_data = me.uv_layers.active.data
    verts = me.vertices
    for poly in me.polygons:
        n = poly.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for li in poly.loop_indices:
            co = verts[me.loops[li].vertex_index].co
            if ay >= ax and ay >= az:
                uv_data[li].uv = (co.x * scale, co.z * scale)
            elif ax >= az:
                uv_data[li].uv = (co.y * scale, co.z * scale)
            else:
                uv_data[li].uv = (co.x * scale, co.y * scale)


def _bake_weapon_ao_vcol(obj: bpy.types.Object) -> None:
    """Bake 32-ray BVHTree AO + material sinew mask into COLOR_0 (`Col`).

    In Godot `biomass_weapon.gdshader`, `COLOR.r` also drives subtle recessed sinew webbing,
    so chitin/edge faces keep bright `r = ao` (0.38..1.0) while sinew faces (mat_idx==1) get
    lower `r = 0.25 * ao`, making seams & muscle gaps pop crisply in both Blender & Godot!
    """
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.verts.ensure_lookup_table()
    bm.normal_update()

    bvh = BVHTree.FromBMesh(bm)
    n_rays = 28
    golden = math.pi * (3.0 - math.sqrt(5.0))
    hemi: list[tuple[float, float, float]] = []
    for k in range(n_rays):
        u = (k + 0.5) / n_rays
        r = math.sqrt(u)
        th = golden * k
        hemi.append((r * math.cos(th), r * math.sin(th), math.sqrt(max(0.0, 1.0 - u))))

    max_dist = 0.22
    eps = 0.0018
    vert_ao = np.ones(len(bm.verts), dtype=np.float32)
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
                occ += (1.0 - dist / max_dist) ** 1.25
        vert_ao[v.index] = max(0.0, 1.0 - (occ / n_rays) * 1.55)

    mesh = obj.data
    while mesh.color_attributes:
        mesh.color_attributes.remove(mesh.color_attributes[0])
    ca = mesh.color_attributes.new(name="Col", type="BYTE_COLOR", domain="CORNER")
    for poly in mesh.polygons:
        is_sinew = poly.material_index == 1
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            ao = 0.28 + 0.72 * (float(vert_ao[vi]) ** 1.2)
            if is_sinew:
                ca.data[li].color = (max(0.08, ao * 0.35), max(0.10, ao * 0.78), max(0.10, ao * 0.78), 1.0)
            else:
                ca.data[li].color = (ao, ao, ao, 1.0)
    bm.free()


def _sweep_profile(
    bm: bmesh.types.BMesh,
    frames: list[tuple[Vector, Vector, Vector, list[tuple[float, float]]]],
    face_mats: list[int] | None = None,
    cap_start: bool = True,
    cap_end_tip: Vector | None = None,
    default_mat: int = 0,
) -> list[list[bmesh.types.BMVert]]:
    """Sweep an arbitrary closed 2D cross-section profile along explicit (pos, u_axis, v_axis, pts_2d) frames."""
    rings: list[list[bmesh.types.BMVert]] = []
    for pos, u_ax, v_ax, pts2d in frames:
        ring = [bm.verts.new(pos + u_ax * px + v_ax * py) for px, py in pts2d]
        rings.append(ring)

    n_seg = len(rings[0])
    for i in range(len(rings) - 1):
        for s in range(n_seg):
            sn = (s + 1) % n_seg
            f = bm.faces.new((rings[i][s], rings[i][sn], rings[i + 1][sn], rings[i + 1][s]))
            f.material_index = face_mats[s] if (face_mats and s < len(face_mats)) else default_mat

    if cap_start:
        f0 = bm.faces.new(list(reversed(rings[0])))
        f0.material_index = default_mat
    if cap_end_tip is not None:
        tv = bm.verts.new(cap_end_tip)
        for s in range(n_seg):
            sn = (s + 1) % n_seg
            ft = bm.faces.new((rings[-1][s], rings[-1][sn], tv))
            ft.material_index = face_mats[s] if (face_mats and s < len(face_mats)) else default_mat
    else:
        fe = bm.faces.new(rings[-1])
        fe.material_index = default_mat
    return rings


def _add_faceted_spike(
    bm: bmesh.types.BMesh,
    points: list[tuple[Vector, float, float]],
    segs: int = 8,
    rib_freq: int = 4,
    rib_amp: float = 0.22,
    twist_total: float = 0.35,
    diamond_blade: bool = False,
    mat_idx: int = 0,
    edge_mat_idx: int | None = None,
) -> None:
    """Sweep a crisp fluted/faceted chitin blade, talon, or sinew tendril along a 3D spine."""
    frames = []
    n_pts = len(points)
    for i, (pos, rx, ry) in enumerate(points):
        t = i / max(n_pts - 1, 1)
        if i == 0:
            tan = (points[1][0] - points[0][0]).normalized()
        elif i == n_pts - 1:
            tan = (points[-1][0] - points[-2][0]).normalized()
        else:
            tan = (points[i + 1][0] - points[i - 1][0]).normalized()

        ref = Vector((0.0, 0.0, 1.0)) if abs(tan.z) < 0.92 else Vector((1.0, 0.0, 0.0))
        su = tan.cross(ref).normalized()
        sv = tan.cross(su).normalized()

        pts2d = []
        if diamond_blade:
            # 8-point crisp diamond/fullered blade section: razor edges at +/-v, raised spine keel at +/-u, concave fullers!
            tw = twist_total * t
            ct, st = math.cos(tw), math.sin(tw)
            raw_8 = [
                (0.0, -1.25),      # 0: razor front cutting edge
                (0.45, -0.52),     # 1: front bevel shoulder +
                (0.32, 0.05),      # 2: concave fuller channel +
                (0.82, 0.42),      # 3: dorsal ridge crest +
                (0.0, 1.05),       # 4: sharp dorsal spine keel
                (-0.82, 0.42),     # 5: dorsal ridge crest -
                (-0.32, 0.05),     # 6: concave fuller channel -
                (-0.45, -0.52),    # 7: front bevel shoulder -
            ]
            for px, py in raw_8:
                sx_v = px * rx
                sy_v = py * ry
                pts2d.append((sx_v * ct - sy_v * st, sx_v * st + sy_v * ct))
        else:
            for s in range(segs):
                ang = (math.tau * s) / segs + twist_total * t
                rib = 1.0 + rib_amp * math.sin(ang * rib_freq + t * 5.0)
                pts2d.append((math.cos(ang) * rx * rib, math.sin(ang) * ry * rib))
        frames.append((pos, su, sv, pts2d))

    tip_dir = (points[-1][0] - points[-2][0]).normalized()
    tip_pos = points[-1][0] + tip_dir * max(points[-1][1], points[-1][2], 0.014) * 1.6
    f_mats = None
    if diamond_blade and edge_mat_idx is not None:
        # Front bevel faces (segments 0 and 7) get forged razor-steel edge material!
        f_mats = [edge_mat_idx, mat_idx, mat_idx, mat_idx, mat_idx, mat_idx, mat_idx, edge_mat_idx]
    _sweep_profile(bm, frames, face_mats=f_mats, cap_start=True, cap_end_tip=tip_pos, default_mat=mat_idx)


def _add_faceted_armor_plate(
    bm: bmesh.types.BMesh,
    center: Vector,
    size: tuple[float, float, float],
    rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
    taper_top: float = 0.85,
    keel_bulge: float = 0.014,
    bevel_amt: float = 0.008,
    mat_idx: int = 0,
) -> None:
    """Create a chiseled, beveled angular biomechanical exo-armor slab with sharp hard-surface facets."""
    sx, sy, sz = size
    # Build an 8-vert tapered trapezoidal slab with a raised central armored ridge
    local_verts = [
        Vector((-sx * 0.5, -sy * 0.5, -sz * 0.5)),
        Vector((sx * 0.5, -sy * 0.5, -sz * 0.5)),
        Vector((sx * 0.5, sy * 0.5, -sz * 0.5)),
        Vector((-sx * 0.5, sy * 0.5, -sz * 0.5)),
        Vector((-sx * 0.5 * taper_top, -sy * 0.5 * 0.85, sz * 0.5)),
        Vector((sx * 0.5 * taper_top, -sy * 0.5 * 0.85, sz * 0.5)),
        Vector((sx * 0.5 * taper_top, sy * 0.5 * 0.85, sz * 0.5)),
        Vector((-sx * 0.5 * taper_top, sy * 0.5 * 0.85, sz * 0.5)),
    ]
    mat_xform = Matrix.Translation(center) @ Euler([math.radians(a) for a in rot_deg]).to_matrix().to_4x4()
    vs = [bm.verts.new(mat_xform @ p) for p in local_verts]
    # Front ridge center vertex for sharp angular diamond-bevel armor face
    f_center = bm.verts.new(mat_xform @ Vector((0.0, -sy * 0.5 - keel_bulge, 0.0)))

    # 6 box faces, replacing front face (-Y) with 4 crisp diamond-faceted triangles!
    new_faces = [
        bm.faces.new((vs[0], vs[1], f_center)),
        bm.faces.new((vs[1], vs[5], f_center)),
        bm.faces.new((vs[5], vs[4], f_center)),
        bm.faces.new((vs[4], vs[0], f_center)),
        bm.faces.new((vs[2], vs[3], vs[7], vs[6])),  # back
        bm.faces.new((vs[1], vs[2], vs[6], vs[5])),  # right
        bm.faces.new((vs[3], vs[0], vs[4], vs[7])),  # left
        bm.faces.new((vs[4], vs[5], vs[6], vs[7])),  # top
        bm.faces.new((vs[3], vs[2], vs[1], vs[0])),  # bottom
    ]
    for f in new_faces:
        f.material_index = mat_idx

    if bevel_amt > 0.001:
        outer_edges = list({e for f in new_faces for e in f.edges if f_center not in e.verts})
        ret = bmesh.ops.bevel(bm, geom=outer_edges, offset=bevel_amt, segments=1, affect="EDGES", clamp_overlap=True)
        for g in ret["faces"]:
            g.material_index = mat_idx


def _add_arm_gauntlet_sheath(
    bm: bmesh.types.BMesh,
    z_start: float,
    z_end: float,
    r_base: float,
    r_tip: float,
    side_sign: float = 1.0,
) -> None:
    """Muscular braided dark-sinew forearm core wrapped in overlapping faceted obsidian carapace bands."""
    steps = 12
    pts_core = []
    for i in range(steps):
        t = i / (steps - 1)
        z = z_start + (z_end - z_start) * t
        r = r_base * (1.0 - t) + r_tip * t + 0.010 * math.sin(t * math.pi)
        pts_core.append((Vector((0.0, 0.0, z)), r, r * 0.94))
    _add_faceted_spike(bm, pts_core, segs=14, rib_freq=6, rib_amp=0.14, twist_total=0.85 * side_sign, mat_idx=1)

    # 6 spirally overlapping armored chitin straps binding the forearm tightly
    for strand in range(6):
        a0 = (math.tau * strand) / 6.0
        pts_rib = []
        for i in range(10):
            t = i / 9.0
            z = z_start + 0.015 + (z_end - z_start + 0.01) * t
            ang = a0 + t * 1.45 * side_sign
            rr = (r_base * (1.0 - t) + r_tip * t) * 1.05
            th = 0.017 * (0.62 + 0.52 * math.sin(t * math.pi))
            pts_rib.append((Vector((math.cos(ang) * rr, math.sin(ang) * rr, z)), th * 0.72, th * 1.12))
        _add_faceted_spike(bm, pts_rib, segs=6, rib_freq=2, rib_amp=0.12, mat_idx=0)


def _finalize_mesh_object(
    bm: bmesh.types.BMesh,
    name: str,
    mats: list[bpy.types.Material],
    mirror_x: bool = False,
    split_angle_deg: float = 38.0,
    uv_scale: float = 2.4,
    location: tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> bpy.types.Object:
    if mirror_x:
        for v in bm.verts:
            v.co.x = -v.co.x
        bmesh.ops.reverse_faces(bm, faces=list(bm.faces))

    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    obj.location = Vector(location)
    bpy.context.collection.objects.link(obj)
    for m in mats:
        obj.data.materials.append(m)
    for p in obj.data.polygons:
        p.use_smooth = True

    # Bake BVH AO + sinew mask BEFORE edge-splitting so AO is seamless across beveled edges!
    _project_uvs(obj, scale=uv_scale)
    _bake_weapon_ao_vcol(obj)

    # Apply crisp EdgeSplit modifier so sharp blade keels, fullers & armor bevels catch razor specular!
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    es = obj.modifiers.new("EdgeSplit", "EDGE_SPLIT")
    es.use_edge_angle = True
    es.split_angle = math.radians(split_angle_deg)
    bpy.ops.object.modifier_apply(modifier=es.name)
    return obj


def _export_objects_glb(objs: list[bpy.types.Object], out_file: Path) -> None:
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]

    out_file.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(out_file),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_animations=False,
        export_materials="EXPORT",
        export_image_format="JPEG",
        export_image_quality=90,
        export_texcoords=True,
        export_normals=True,
        export_attributes=True,
    )

    total_tris = sum(sum(max(len(p.vertices) - 2, 1) for p in o.data.polygons) for o in objs)
    all_pts = [o.matrix_world @ Vector(c) for o in objs for c in o.bound_box]
    xs, ys, zs = [v.x for v in all_pts], [v.y for v in all_pts], [v.z for v in all_pts]
    print(
        f"  [WPN] {out_file.name:26s} | tris={total_tris:5d} | "
        f"size(m)=({max(xs)-min(xs):.2f} x {max(zs)-min(zs):.2f} x {max(ys)-min(ys):.2f}) | "
        f"{out_file.stat().st_size // 1024} KB"
    )
    for o in objs:
        m = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        bpy.data.meshes.remove(m, do_unlink=True)


# ---------------------------------------------------------------------------
# 3. Builders for All 10 AAA Remastered Weapons / Armor / Groundspikes
# ---------------------------------------------------------------------------
def build_blade(mats: list[bpy.types.Material], out_file: Path) -> None:
    """Razor-sleek curved Prototype scythe-greatsword forearm (mounted on DEF-forearm.R!).

    Origin (0,0,0) = RIGHT ELBOW (`DEF-forearm.R` head).
    Narrowed ~38% from paddle silhouette into a lethal, streamlined swept obsidian-steel blade
    (~0.21m max chord, ~1.26m total length) with a CONTINUOUS forged silver-steel bevel along
    the entire sweeping cutting edge and subtle integrated spine notches (ZERO floating dots!).
    """
    bm = bmesh.new()

    # 1. Sleek muscular braided obsidian+sinew forearm sheath engulfing forearm & fist (z=-0.04..+0.42m)
    _add_arm_gauntlet_sheath(bm, z_start=-0.04, z_end=0.42, r_base=0.072, r_tip=0.068, side_sign=-1.0)

    # Streamlined tapered forearm collar cowling smoothly transitioning sheath into blade spine
    for z_c, sx_c, sy_c, sz_c in [
        (0.10, 0.112, 0.132, 0.14),
        (0.26, 0.098, 0.146, 0.15),
    ]:
        _add_faceted_armor_plate(bm, Vector((0.0, -0.014, z_c)), (sx_c, sy_c, sz_c), rot_deg=(4, 0, 0), taper_top=0.84, keel_bulge=0.016, bevel_amt=0.006, mat_idx=0)

    # 2. Razor-sleek swept scythe-greatsword blade (z = +0.24 .. +1.28m, sleek narrow chord ~0.15m max!)
    def blade_curve(t: float) -> tuple[float, float, float, float]:
        z = 0.24 + 1.04 * t
        # Graceful lethal Prototype saber-scythe curve sweeping gently forward (-Y = Bone +Z cutting direction!)
        y_center = -0.008 + 0.024 * math.sin(t * math.pi * 0.85) - 0.135 * (t ** 2.15)
        # Sleek lethal blade chord (~0.075m half-width = ~0.15m max chord, tapering cleanly to needle tip!)
        chord = (0.040 + 0.046 * math.sin((min(t / 0.86, 1.0)) * math.pi * 0.92)) * (1.0 - 0.16 * t)
        if t > 0.68:
            chord *= max(0.03, ((1.0 - t) / 0.32) ** 0.96)
        half_thick = (0.022 * (1.0 - 0.76 * t) + 0.0035) * (0.80 + 0.32 * math.sin(t * math.pi))
        return z, y_center, half_thick, chord

    frames = []
    n_seg = 30
    for i in range(n_seg):
        t = i / (n_seg - 1)
        z, yc, ht, ch = blade_curve(t)
        z1, y1, _, _ = blade_curve(min(1.0, t + 0.02))
        z0, y0, _, _ = blade_curve(max(0.0, t - 0.02))
        tan = Vector((0.0, y1 - y0, z1 - z0)).normalized()
        u_ax = Vector((1.0, 0.0, 0.0))
        v_ax = tan.cross(u_ax).normalized()

        # Subtle integrated saw-notch rhythm along the continuous dark dorsal spine (NO floating teeth!)
        spine_notch = 1.0 + (0.16 * math.sin(t * 28.0) * math.sin(t * math.pi) if (0.12 < t < 0.72) else 0.0)

        # Crisp 10-point hollow-ground katana/greatsword section:
        # Narrow razor forged-steel cutting bevel along -v_ax (indices 0,1,9) + deep fuller + crisp obsidian ridge!
        pts2d = [
            (0.0, -ch * 1.18),                      # 0: razor cutting edge apex (-Y)
            (ht * 0.28, -ch * 0.72),                # 1: crisp narrow forged silver-steel cutting bevel (+X)
            (ht * 0.12, -ch * 0.16),                # 2: deep concave hollow-ground fuller trough (+X)
            (ht * 0.96, ch * 0.24),                 # 3: crisp faceted obsidian dorsal ridge (+X)
            (ht * 0.58, ch * 0.68 * spine_notch),   # 4: dorsal spine shoulder (+X)
            (0.0, ch * 0.92 * spine_notch),         # 5: sharp serrated obsidian dorsal keel (+Y)
            (-ht * 0.58, ch * 0.68 * spine_notch),  # 6: dorsal spine shoulder (-X)
            (-ht * 0.96, ch * 0.24),                # 7: crisp faceted obsidian dorsal ridge (-X)
            (-ht * 0.12, -ch * 0.16),               # 8: deep concave hollow-ground fuller trough (-X)
            (-ht * 0.28, -ch * 0.72),               # 9: crisp narrow forged silver-steel cutting bevel (-X)
        ]
        frames.append((Vector((0.0, yc, z)), u_ax, v_ax, pts2d))

    z_end, y_end, _, _ = blade_curve(1.0)
    z_p, y_p, _, _ = blade_curve(0.94)
    tip_dir = Vector((0.0, y_end - y_p, z_end - z_p)).normalized()
    # Continuous forged steel bevel ONLY on narrow cutting edge (0, 9) — spine stays crisp dark obsidian!
    blade_face_mats = [2, 0, 0, 0, 0, 0, 0, 0, 0, 2]
    _sweep_profile(bm, frames, face_mats=blade_face_mats, cap_start=True, cap_end_tip=Vector((0.0, y_end, z_end)) + tip_dir * 0.118, default_mat=0)

    # 3. Compact swept elbow guard blade (tight & sleek, z=0.02..-0.18m, zero awkward long stick!)
    pts_elbow = [
        (Vector((0.0, 0.030, 0.02)), 0.024, 0.044),
        (Vector((0.0, 0.062, -0.09)), 0.016, 0.030),
        (Vector((0.0, 0.088, -0.18)), 0.004, 0.006),
    ]
    _add_faceted_spike(bm, pts_elbow, diamond_blade=True, mat_idx=0, edge_mat_idx=0)

    # 4. Braided arterial sinew cords anchoring blade spine cleanly onto forearm gauntlet
    for sx in (-0.040, 0.040):
        pts_sin = [
            (Vector((sx * 0.95, 0.008, -0.01)), 0.020, 0.020),
            (Vector((sx * 1.10, -0.010, 0.20)), 0.024, 0.022),
            (Vector((sx * 0.55, -0.012, 0.42)), 0.014, 0.016),
        ]
        _add_faceted_spike(bm, pts_sin, segs=8, rib_freq=3, rib_amp=0.18, mat_idx=1)

    obj = _finalize_mesh_object(bm, "BiomassBlade_R", mats, mirror_x=False, split_angle_deg=32.0)
    _export_objects_glb([obj], out_file)


def build_armor_carapace(mats: list[bpy.types.Material], out_file: Path) -> None:
    """Sleek hard-planed Prototype Biomechanical Exo-Armor (ArmorTorso w/ hip faulds + angular ArmorHelm!).

    Fixes EVERY Round-1 defect:
    - `ArmorTorso` (origin = DEF-spine.002): Contoured angular thoracic chevron armor + 3-tier swept
      pauldrons + articulated dorsal spine + FULL segmented armored waist/hip fauld skirt plates
      extending down to z=-0.42m (covering Alex's untucked shirt hem 100%!) + high sealed armored gorget!
    - `ArmorHelm` (positioned at exact DEF-head offset (0, -0.005, 0.395), auto-reparented to DEF-head):
      ZERO smooth round bowling-ball sphere! Sculpted from crisp hard-planed angular polyhedral
      facets (flat chiseled temple/parietal/crown armor planes, aggressive overhanging V-brow peak,
      deeply recessed narrow silver-gunmetal V-visor slit, angular Predator cheek/jaw/chin plates,
      and a full sealed neck/throat gorget collar covering 100% of hood/chin!).
    """
    # =========================================================================
    # PART A: ArmorTorso (origin = DEF-spine.002 at world Z=1.174m)
    # =========================================================================
    bm_t = bmesh.new()

    # 1. Sleek contoured angular exo-torso + waist/hip armor fauld (slimmed ~14% laterally!)
    rings, segs = 32, 32
    grid: list[list[bmesh.types.BMVert]] = []
    for ri in range(rings + 1):
        t = ri / rings  # 0 = lower hip fauld (-0.40m -> world 0.77m!), 1 = high gorget (+0.35m -> world 1.52m!)
        z = -0.40 + 0.75 * t
        if t < 0.22:
            # Segmented armored hip/pelvis fauld flaring cleanly over untucked shirt hem!
            tf = t / 0.22
            rx = 0.194 - 0.014 * tf
            ry_f = 0.156 - 0.010 * tf
            ry_b = 0.194 - 0.008 * tf
        elif t < 0.85:
            tn = (t - 0.22) / 0.63
            rx = 0.180 + 0.052 * (tn ** 0.84)
            ry_f = 0.146 + 0.036 * math.sin(tn * math.pi * 0.86)
            ry_b = 0.186 + 0.028 * math.sin(tn * math.pi * 0.84)
        else:
            tn = (t - 0.85) / 0.15
            rx = 0.232 * (1.0 - 0.44 * tn)
            ry_f = 0.170 * (1.0 - 0.20 * tn)
            ry_b = 0.196 * (1.0 - 0.20 * tn)

        saw = (t * 7.5) % 1.0
        lame_step = 0.018 * (1.0 - saw) if (0.04 < t < 0.84) else 0.0
        row = []
        for si in range(segs):
            ang = (math.tau * si) / segs
            sx, cy = math.sin(ang), -math.cos(ang)
            ry = ry_f if cy < 0 else ry_b

            # Hard-planed angular chest/rib/fauld faceting (breaks round barrel silhouette!)
            chevron_z = -0.034 * (abs(cy) ** 1.4) * math.sin(t * math.pi)
            pec_w = max(0.0, -cy) * math.exp(-((t - 0.68) / 0.13) ** 2)
            pec_slab = 0.032 * math.exp(-((abs(sx) - 0.48) / 0.30) ** 2) * pec_w
            sternum_v = -0.022 * math.exp(-(sx / 0.15) ** 2) * pec_w
            ab_keel = 0.018 * (max(0.0, -cy) ** 3) * math.exp(-((t - 0.36) / 0.18) ** 2)
            scap_wing = 0.028 * max(0.0, cy) * math.exp(-((abs(sx) - 0.46) / 0.26) ** 2) * math.exp(-((t - 0.66) / 0.16) ** 2)
            spine_keel = 0.026 * (max(0.0, cy) ** 4)
            rib_facet = 0.015 * math.cos(ang * 6.0) * (1.0 - 0.45 * abs(cy))
            # Split side-hip armor fauld cutouts for mobility silhouette at bottom (t < 0.16)
            fauld_slit = 0.028 * max(0.0, 1.0 - t / 0.16) * (sx * sx)

            r_add = lame_step + pec_slab + sternum_v + ab_keel + scap_wing + spine_keel + rib_facet
            row.append(bm_t.verts.new((sx * (rx + r_add * 0.58), cy * (ry + r_add), z + chevron_z + fauld_slit)))
        grid.append(row)

    for ri in range(rings):
        t_row = (ri + 0.5) / rings
        is_seam = (ri in (0, 4, 8, 12, 16, 26, 31))
        for si in range(segs):
            sn = (si + 1) % segs
            f = bm_t.faces.new((grid[ri][si], grid[ri][sn], grid[ri + 1][sn], grid[ri + 1][si]))
            ang_m = (math.tau * (si + 0.5)) / segs
            is_center_keel = abs(math.sin(ang_m)) < 0.16 and (0.48 < t_row < 0.80)
            f.material_index = 1 if is_seam else (2 if is_center_keel else 0)

    res_t = bmesh.ops.extrude_face_region(bm_t, geom=list(bm_t.faces))
    for g in res_t["geom"]:
        if isinstance(g, bmesh.types.BMVert):
            xy = Vector((g.co.x, g.co.y, 0.0))
            if xy.length > 0.01:
                g.co -= xy.normalized() * 0.014

    # 2. Sleek Sweeping 3-Tier Crescent Shoulder Pauldrons (tightly contoured laterally!)
    for sgn in (-1.0, 1.0):
        for tier in range(3):
            p_rows, p_cols = 5, 9
            p_grid = []
            x0 = 0.144 + tier * 0.038
            z0 = 0.305 - tier * 0.054
            arc_r = 0.112 - tier * 0.008
            for r in range(p_rows):
                vr = r / (p_rows - 1)
                row = []
                for c in range(p_cols):
                    uc = (c / (p_cols - 1)) * 2.0 - 1.0
                    ang_c = uc * math.radians(78.0)
                    x_p = sgn * (x0 + vr * 0.106)
                    y_p = math.sin(ang_c) * (arc_r * (1.0 - 0.18 * vr)) + 0.024 * vr * max(0.0, uc)
                    z_p = z0 + math.cos(ang_c) * 0.050 - vr * 0.068 + 0.016 * (1.0 - abs(uc))
                    row.append(bm_t.verts.new((x_p, y_p, z_p)))
                p_grid.append(row)
            tier_faces = []
            for r in range(p_rows - 1):
                for c in range(p_cols - 1):
                    q = (p_grid[r][c], p_grid[r][c + 1], p_grid[r + 1][c + 1], p_grid[r + 1][c])
                    f = bm_t.faces.new(q if sgn > 0 else tuple(reversed(q)))
                    f.material_index = 2 if (r == p_rows - 2) else 0
                    tier_faces.append(f)
            res_p = bmesh.ops.extrude_face_region(bm_t, geom=tier_faces)
            for g in res_p["geom"]:
                if isinstance(g, bmesh.types.BMVert):
                    g.co.z -= 0.014
                    g.co.x -= sgn * 0.008

    # 3. 6 Articulated Dorsal Spinal Keel Blades
    for si in range(6):
        z0 = -0.22 + si * 0.094
        y0 = 0.190 + 0.020 * math.sin((si / 5.0) * math.pi)
        pts_sp = [
            (Vector((0.0, y0 - 0.02, z0)), 0.018, 0.040),
            (Vector((0.0, y0 + 0.046, z0 + 0.020)), 0.012, 0.024),
            (Vector((0.0, y0 + 0.086, z0 - 0.014)), 0.004, 0.006),
        ]
        _add_faceted_spike(bm_t, pts_sp, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    torso_obj = _finalize_mesh_object(bm_t, "ArmorTorso", mats, split_angle_deg=26.0, location=(0.0, 0.0, 0.0))

    # =========================================================================
    # PART B: ArmorHelm (origin = DEF-head at (0, -0.005, 0.395) rel to DEF-spine.002!)
    # CRISP HARD-PLANED ANGULAR PROTOTYPE HELM + FULL SEALED NECK/CHIN GORGET!
    # Low-segment faceted polyhedral silhouette (12 angular sides, flat armor planes, sharp V-brow,
    # recessed metallic V-visor, chiseled jaw/cheek guards — ZERO round bowling-ball sphere!)
    # =========================================================================
    bm_h = bmesh.new()

    # Define 12 crisp angular azimuth angles (flattened sides/temples, sharp brow/cheek corners, sleek spine!)
    ang_deg_12 = [0, 24, 52, 86, 122, 156, 180, 204, 238, 274, 308, 336]
    # Explicit sculpted vertical contour stations: (z, rx, ry_front, ry_back, brow_pull, crest_z, mat_row)
    helm_stations = [
        (-0.085, 0.132, 0.128, 0.150,  0.000, 0.000, 1),  # 0: deep sealed neck gorget collar (SEALS HOOD 100%!)
        (-0.038, 0.126, 0.134, 0.148,  0.006, 0.000, 0),  # 1: armored lower throat / chin collar
        ( 0.012, 0.118, 0.142, 0.152,  0.016, 0.000, 0),  # 2: chiseled angular jaw / chin keel
        ( 0.062, 0.128, 0.138, 0.162,  0.012, 0.000, 0),  # 3: sharp Predator cheekbone armor ledge
        ( 0.098, 0.124, 0.118, 0.168, -0.016, 0.000, 2),  # 4: deeply RECESSED metallic V-visor bottom!
        ( 0.122, 0.126, 0.120, 0.174, -0.014, 0.002, 2),  # 5: deeply RECESSED metallic V-visor top!
        ( 0.144, 0.136, 0.152, 0.184,  0.024, 0.008, 0),  # 6: sharp aggressive overhanging V-brow hood ridge!
        ( 0.188, 0.132, 0.134, 0.194,  0.006, 0.016, 0),  # 7: flat-planed parietal armor crown sweeping back!
        ( 0.232, 0.104, 0.098, 0.172, -0.006, 0.024, 0),  # 8: angled upper dorsal crown plates
        ( 0.264, 0.056, 0.052, 0.118, -0.010, 0.028, 0),  # 9: narrow chiseled sagittal armor spine top!
    ]

    h_grid: list[list[bmesh.types.BMVert]] = []
    for ri, (z_s, rx_s, ryf_s, ryb_s, front_pull, crest_z, _m) in enumerate(helm_stations):
        row = []
        for si, adeg in enumerate(ang_deg_12):
            ar = math.radians(adeg)
            sx, cy = math.sin(ar), -math.cos(ar)  # -Y front, +Y back
            ry_s = ryf_s if cy < 0 else ryb_s

            # Crisp V-brow drop at front center (si==0) & sharp angular cheek/jaw taper
            is_front_center = (si == 0)
            is_brow_flank = (si in (1, 11))
            is_back_center = (si == 6)

            z_mod = 0.0
            y_mod = 0.0
            x_mod = 1.0
            # Aggressive V-dip on brow & visor right between eyes!
            if ri in (4, 5, 6):
                if is_front_center:
                    z_mod -= 0.022
                    y_mod -= front_pull
                elif is_brow_flank:
                    z_mod -= 0.008
                    y_mod -= front_pull * 0.72
            elif ri in (1, 2, 3):
                # Narrow predatory V-chin taper (no wide round jaw!)
                if is_front_center:
                    y_mod -= front_pull
                    z_mod -= 0.010
                elif is_brow_flank:
                    x_mod = 0.88
            # Sharp raised angular sagittal spine crest along top/back (si == 6 or top rings)
            if is_back_center and ri >= 6:
                z_mod += crest_z
                y_mod += 0.016
            elif ri >= 7 and si in (5, 7):
                z_mod += crest_z * 0.45
            # Flatten temple/parietal sides cleanly (si in 3, 9 -> hard armored flat planes, NOT sphere!)
            if si in (3, 9) and ri >= 3:
                x_mod *= 0.94

            x = sx * rx_s * x_mod * 0.91
            y = 0.008 + cy * ry_s + y_mod
            z = z_s + z_mod
            row.append(bm_h.verts.new((x, y, z)))
        h_grid.append(row)

    n_ang = len(ang_deg_12)
    for ri in range(len(helm_stations) - 1):
        mat_row = helm_stations[ri][6]
        for si in range(n_ang):
            sn = (si + 1) % n_ang
            f = bm_h.faces.new((h_grid[ri][si], h_grid[ri][sn], h_grid[ri + 1][sn], h_grid[ri + 1][si]))
            is_front_visor = (ri == 4) and (si in (0, 1, 10, 11))
            is_crest_strip = (ri >= 6) and (si in (5, 6))
            f.material_index = 2 if (is_front_visor or is_crest_strip) else (1 if mat_row == 1 else 0)

    # Cap sleek chiseled crown ridge cleanly
    apex_f = bm_h.verts.new((0.0, 0.032, 0.284))
    for si in range(n_ang):
        sn = (si + 1) % n_ang
        ft = bm_h.faces.new((h_grid[-1][si], h_grid[-1][sn], apex_f))
        ft.material_index = 0

    # Cap bottom neck gorget rim cleanly inward so zero white skin/hood peeks from low angles
    bot_c = bm_h.verts.new((0.0, 0.010, -0.088))
    for si in range(n_ang):
        sn = (si + 1) % n_ang
        fb = bm_h.faces.new((h_grid[0][sn], h_grid[0][si], bot_c))
        fb.material_index = 1

    # Crisp angular brow-fin cheek guards framing the recessed V-visor!
    for sgn in (-1.0, 1.0):
        _add_faceted_armor_plate(
            bm_h,
            Vector((sgn * 0.098, -0.056, 0.064)),
            (0.088, 0.032, 0.072),
            rot_deg=(-10.0, sgn * 14.0, sgn * 54.0),
            taper_top=0.82,
            keel_bulge=0.016,
            bevel_amt=0.004,
            mat_idx=0,
        )
        # Slept low-profile rear occipital crest fins (tight & aerodynamic)
        pts_occ = [
            (Vector((sgn * 0.048, 0.148, 0.205)), 0.014, 0.026),
            (Vector((sgn * 0.058, 0.198, 0.168)), 0.010, 0.018),
            (Vector((sgn * 0.062, 0.228, 0.125)), 0.003, 0.005),
        ]
        _add_faceted_spike(bm_h, pts_occ, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    # Sharp 22-degree EdgeSplit guarantees EVERY armor plane reads hard-planed & faceted — ZERO round bowling ball!
    helm_obj = _finalize_mesh_object(bm_h, "ArmorHelm", mats, split_angle_deg=22.0, location=(0.0, -0.005, 0.395))

    _export_objects_glb([torso_obj, helm_obj], out_file)


def build_claws(mats: list[bpy.types.Material], mirror_x: bool, out_file: Path) -> None:
    """Tight biomechanical forearm cuff + 4 forward-curved razor predator talons + thumb claw.

    ZERO backward elbow rod (eliminates horizontal spear stabbing across Alex's head in Claw_Combo_1!).
    """
    bm = bmesh.new()
    # Tight wrist/lower-forearm braided cuff (z = -0.18 .. +0.09, compact so it never sticks behind elbow!)
    _add_arm_gauntlet_sheath(bm, z_start=-0.18, z_end=0.09, r_base=0.062, r_tip=0.060)

    # Overlapping dorsal chitin knuckle & metacarpal armor plates
    _add_faceted_armor_plate(bm, Vector((0.0, 0.028, 0.01)), (0.115, 0.038, 0.105), rot_deg=(-8, 0, 180), taper_top=0.88, keel_bulge=0.018, bevel_amt=0.005, mat_idx=0)
    _add_faceted_armor_plate(bm, Vector((0.0, 0.024, 0.095)), (0.110, 0.034, 0.068), rot_deg=(6, 0, 180), taper_top=0.84, keel_bulge=0.016, bevel_amt=0.005, mat_idx=0)

    # 4 Wicked forward-curved diamond-beveled razor predator talons
    finger_specs = [
        (-0.042, 0.014, 0.36, -0.038, 0.020),
        (-0.014, 0.020, 0.42, -0.008, 0.023),
        (0.016, 0.017, 0.39, 0.016, 0.021),
        (0.044, 0.010, 0.33, 0.046, 0.018),
    ]
    for fx, fy, length, splay_x, base_r in finger_specs:
        pts = []
        for i in range(12):
            t = i / 11.0
            x = fx + splay_x * (t ** 1.35)
            # Aggressive predator claw hook curving cleanly inward/forward!
            y = fy + 0.024 * math.sin(t * math.pi * 0.78) - 0.145 * (t ** 2.15)
            z = 0.072 + length * t
            rx = base_r * 0.58 * ((1.0 - t) ** 0.95) + 0.0025
            ry = base_r * 1.35 * ((1.0 - t) ** 1.05) + 0.0030
            pts.append((Vector((x, y, z)), rx, ry))
        _add_faceted_spike(bm, pts, diamond_blade=True, twist_total=0.06, mat_idx=0, edge_mat_idx=2)

    # Opposable curved heavy thumb talon
    pts_th = []
    for i in range(10):
        t = i / 9.0
        x = -0.058 - 0.062 * math.sin(t * math.pi * 0.72)
        y = -0.020 - 0.088 * (t ** 1.65)
        z = 0.02 + 0.25 * t
        r = 0.019 * ((1.0 - t) ** 1.0) + 0.0025
        pts_th.append((Vector((x, y, z)), r * 0.65, r * 1.25))
    _add_faceted_spike(bm, pts_th, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    obj = _finalize_mesh_object(bm, "BiomassClaws_L" if not mirror_x else "BiomassClaws_R", mats, mirror_x=mirror_x, split_angle_deg=34.0)
    _export_objects_glb([obj], out_file)


def build_hammerfist(mats: list[bpy.types.Material], mirror_x: bool, out_file: Path) -> None:
    """Colossal craggy faceted tectonic obsidian-steel Hammerfist siege-maul."""
    bm = bmesh.new()
    _add_arm_gauntlet_sheath(bm, z_start=-0.30, z_end=0.04, r_base=0.095, r_tip=0.145)

    # Bulging muscular dark-sinew core (shows through cracks between heavy tectonic carapace slabs!)
    pts_core = [
        (Vector((0.0, 0.0, -0.05)), 0.125, 0.115),
        (Vector((0.0, 0.01, 0.12)), 0.205, 0.185),
        (Vector((0.0, 0.02, 0.30)), 0.235, 0.210),
        (Vector((0.0, 0.00, 0.44)), 0.185, 0.165),
        (Vector((0.0, -0.02, 0.50)), 0.105, 0.095),
    ]
    _add_faceted_spike(bm, pts_core, segs=12, rib_freq=5, rib_amp=0.14, twist_total=0.35, mat_idx=1)

    # 8 Heavy chiseled overlapping basalt-obsidian tectonic armor slabs encasing the colossal maul!
    for i in range(8):
        ang = (math.tau * i) / 8.0 + 0.18
        ca, sa = math.cos(ang), math.sin(ang)
        z_off = 0.035 * math.sin(i * 2.1)
        _add_faceted_armor_plate(
            bm,
            Vector((ca * 0.205, sa * 0.185, 0.235 + z_off)),
            (0.175, 0.088, 0.345),
            rot_deg=(10.0 * math.sin(i), 0.0, math.degrees(ang) + 90.0),
            taper_top=0.82,
            keel_bulge=0.038,
            bevel_amt=0.012,
            mat_idx=0,
        )

    # 4 Massive chiseled anvil knuckle battering rams across front impact face
    for kx in (-0.135, -0.045, 0.045, 0.135):
        _add_faceted_armor_plate(
            bm,
            Vector((kx, 0.025, 0.465)),
            (0.088, 0.125, 0.125),
            rot_deg=(-72.0, 0.0, 0.0),
            taper_top=0.68,
            keel_bulge=0.032,
            bevel_amt=0.008,
            mat_idx=2,
        )

    # 4 Swept angular counterweight forearm spurs
    for s_ang in (-0.55, 0.55, math.pi - 0.45, math.pi + 0.45):
        ca, sa = math.cos(s_ang), math.sin(s_ang)
        pts_sp = [
            (Vector((ca * 0.14, sa * 0.13, 0.06)), 0.036, 0.036),
            (Vector((ca * 0.22, sa * 0.20, -0.14)), 0.020, 0.022),
            (Vector((ca * 0.25, sa * 0.23, -0.28)), 0.005, 0.006),
        ]
        _add_faceted_spike(bm, pts_sp, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    obj = _finalize_mesh_object(bm, "BiomassHammerfist_L" if not mirror_x else "BiomassHammerfist_R", mats, mirror_x=mirror_x, split_angle_deg=36.0)
    _export_objects_glb([obj], out_file)


def build_whipfist_arm(mats: list[bpy.types.Material], out_file: Path) -> None:
    """Organic braided arterial-sinew Whipfist forearm emitter with swept-back scythe-barbs."""
    bm = bmesh.new()
    _add_arm_gauntlet_sheath(bm, z_start=-0.28, z_end=0.10, r_base=0.074, r_tip=0.052)

    # 3 Braided double-twisted arterial sinew + dark chitin tendrils tapering cleanly into whip root
    for s in range(3):
        a0 = (math.tau * s) / 3.0
        pts_s = []
        pts_c = []
        for i in range(14):
            t = i / 13.0
            z = -0.14 + 0.52 * t
            ang = a0 + t * 5.2
            rad = 0.062 * (1.0 - 0.72 * t)
            th = 0.017 * (1.0 - 0.55 * t) + 0.003
            pts_c.append((Vector((math.cos(ang) * rad, math.sin(ang) * rad, z)), th * 0.68, th * 1.10))
            pts_s.append((Vector((math.cos(ang + 1.05) * rad * 0.86, math.sin(ang + 1.05) * rad * 0.86, z)), th * 0.75, th * 0.75))
        _add_faceted_spike(bm, pts_c, diamond_blade=True, mat_idx=0, edge_mat_idx=2)
        _add_faceted_spike(bm, pts_s, segs=6, rib_freq=3, rib_amp=0.16, mat_idx=1)

        # Swept-back asymmetrical serrated scythe-barbs hugging the spiral flow (zero perpendicular spikes!)
        for bi in range(3):
            tb = 0.22 + bi * 0.24
            z0 = -0.14 + 0.52 * tb
            ang = a0 + tb * 5.2
            ca, sa = math.cos(ang), math.sin(ang)
            ta, tb_tan = -sa, ca
            r0 = 0.062 * (1.0 - 0.72 * tb)
            pts_b = [
                (Vector((ca * r0 * 0.82, sa * r0 * 0.82, z0)), 0.010, 0.020),
                (Vector((ca * (r0 + 0.036) + ta * 0.024, sa * (r0 + 0.036) + tb_tan * 0.024, z0 - 0.034)), 0.007, 0.014),
                (Vector((ca * (r0 + 0.056) + ta * 0.048, sa * (r0 + 0.056) + tb_tan * 0.048, z0 - 0.088)), 0.0025, 0.004),
            ]
            _add_faceted_spike(bm, pts_b, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    obj = _finalize_mesh_object(bm, "BiomassWhipfistArm", mats, split_angle_deg=34.0)
    _export_objects_glb([obj], out_file)


def build_whipfist_segment(mats: list[bpy.types.Material], out_file: Path) -> None:
    """Organic braided arterial-sinew & swept scythe-barb vertebra for live Whipfist spline (0.32m along Godot +Y)."""
    bm = bmesh.new()

    # 1. Braided double-helix arterial sinew core + interlocking dark chitin dorsal tendon
    pts_core_a = [
        (Vector((0.006, 0.000, 0.00)), 0.018, 0.018),
        (Vector((0.010, 0.009, 0.11)), 0.022, 0.019),
        (Vector((-0.009, 0.008, 0.22)), 0.020, 0.018),
        (Vector((-0.006, -0.005, 0.32)), 0.016, 0.016),
    ]
    pts_core_b = [
        (Vector((-0.006, 0.002, 0.00)), 0.016, 0.016),
        (Vector((-0.009, -0.009, 0.11)), 0.019, 0.018),
        (Vector((0.010, -0.007, 0.22)), 0.018, 0.017),
        (Vector((0.006, 0.005, 0.32)), 0.015, 0.015),
    ]
    _add_faceted_spike(bm, pts_core_a, segs=7, rib_freq=3, rib_amp=0.18, twist_total=1.2, mat_idx=1)
    _add_faceted_spike(bm, pts_core_b, segs=7, rib_freq=3, rib_amp=0.16, twist_total=-1.0, mat_idx=1)

    # 2. Tapered interlocking chitin vertebra collar flanges wrapping the sinew core
    for fi, (fz0, fz1, fr0, fr1, ang_off) in enumerate([
        (0.00, 0.13, 0.030, 0.022, 0.2),
        (0.14, 0.28, 0.026, 0.018, 2.3),
    ]):
        pts_flange = [
            (Vector((math.cos(ang_off) * 0.006, math.sin(ang_off) * 0.006, fz0)), fr0, fr0 * 0.82),
            (Vector((math.cos(ang_off + 0.5) * 0.004, math.sin(ang_off + 0.5) * 0.004, 0.5 * (fz0 + fz1))), (fr0 + fr1) * 0.54, (fr0 + fr1) * 0.44),
            (Vector((0.0, 0.0, fz1)), fr1, fr1 * 0.80),
        ]
        _add_faceted_spike(bm, pts_flange, segs=6, rib_freq=3, rib_amp=0.22, twist_total=0.8, mat_idx=0)

    # 3. Asymmetrical swept-back serrated scythe-barbs flowing along the lash (NOT straight radial pegs!)
    barb_specs = [
        (0.05, 0.40, 0.056, -0.078, 0.032),
        (0.14, 2.55, 0.068, -0.090, 0.040),
        (0.23, 4.75, 0.052, -0.072, 0.028),
    ]
    for z0, ang, r_out, sweep_z, tan_curv in barb_specs:
        ca, sa = math.cos(ang), math.sin(ang)
        ta, tb_tan = -sa, ca
        pts_barb = [
            (Vector((ca * 0.012, sa * 0.012, z0)), 0.009, 0.020),
            (Vector((ca * (r_out * 0.58) + ta * (tan_curv * 0.45), sa * (r_out * 0.58) + tb_tan * (tan_curv * 0.45), z0 + sweep_z * 0.35)), 0.006, 0.014),
            (Vector((ca * r_out + ta * tan_curv, sa * r_out + tb_tan * tan_curv, z0 + sweep_z)), 0.002, 0.004),
        ]
        _add_faceted_spike(bm, pts_barb, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    obj = _finalize_mesh_object(bm, "BiomassWhipfistSegment", mats, split_angle_deg=34.0)
    _export_objects_glb([obj], out_file)


def build_shield(mats: list[bpy.types.Material], out_file: Path) -> None:
    """Organic-angular swept winged kite carapace buckler (mounted on DEF-forearm.L!).

    Zero boxy rectangles: curved pointed gothic/biomechanical kite silhouette with overlapping
    chevron ridges, sharp central obsidian-steel spine keel & jagged wing blades!
    """
    bm = bmesh.new()
    _add_arm_gauntlet_sheath(bm, z_start=-0.04, z_end=0.34, r_base=0.074, r_tip=0.066, side_sign=1.0)

    # Contoured pointed kite-wing main carapace shell (z = -0.34 .. +0.66m)
    rows, cols = 16, 14
    grid: list[list[bmesh.types.BMVert]] = []
    for r in range(rows + 1):
        v = r / rows  # 0 = sharp bottom spike (-0.34), 1 = notched upper crest (+0.66)
        z = -0.34 + 1.00 * v
        # Sleek pointed kite-wing silhouette: needle point at bottom, flaring wide at upper-mid wing, notched crown!
        half_w = 0.018 + 0.345 * (math.sin((v ** 0.72) * math.pi) ** 0.85)
        saw = (v * 5.0) % 1.0
        step_out = 0.022 * (1.0 - saw)
        row = []
        for c in range(cols + 1):
            u = (c / cols) * 2.0 - 1.0
            au = abs(u)
            x = u * half_w
            # Sharp V-chevron contour + curved forearm wrap + dramatic central spine keel!
            chevron_z = -0.075 * (1.0 - au) * math.sin(v * math.pi)
            keel = 0.068 * ((1.0 - au) ** 1.7)
            wrap_y = -0.092 - 0.065 * (1.0 - au * au) - keel - step_out * (1.0 - 0.4 * au)
            row.append(bm.verts.new((x, wrap_y, z + chevron_z)))
        grid.append(row)

    shell_faces = []
    for r in range(rows):
        is_seam = r in (3, 7, 11)
        for c in range(cols):
            f = bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
            is_keel = (c in (cols // 2 - 1, cols // 2))
            f.material_index = 1 if is_seam else (2 if is_keel else 0)
            shell_faces.append(f)

    res = bmesh.ops.extrude_face_region(bm, geom=shell_faces)
    for g in res["geom"]:
        if isinstance(g, bmesh.types.BMVert):
            g.co.y += 0.036

    # Swept razor diagonal wing-blade ribs framing both flanks of the kite shield
    for sgn in (-1.0, 1.0):
        for z0, x0, s_len in [(0.42, 0.24, 0.17), (0.18, 0.30, 0.21), (-0.08, 0.20, 0.16)]:
            pts = [
                (Vector((sgn * x0 * 0.72, -0.115, z0)), 0.020, 0.034),
                (Vector((sgn * (x0 + s_len * 0.62), -0.145, z0 + 0.055)), 0.013, 0.022),
                (Vector((sgn * (x0 + s_len), -0.165, z0 + 0.125)), 0.004, 0.006),
            ]
            _add_faceted_spike(bm, pts, diamond_blade=True, mat_idx=0, edge_mat_idx=2)

    obj = _finalize_mesh_object(bm, "BiomassShield_L", mats, split_angle_deg=32.0)
    _export_objects_glb([obj], out_file)


def build_groundspike_cluster(mats: list[bpy.types.Material], out_file: Path) -> None:
    """22 gnarled, spirally twisted, razor-jagged faceted obsidian-steel blades erupting from ground!

    Directly matches docs/references/heavy_land_spikes.jpg:
    - NO smooth round paper cones! Every spike is a broad, hollow-ground, diamond-faceted twisted
      obsidian sword-blade with sharp central metallic keels, serrated torn-metal edge notches,
      hard split normals (30 deg), and gnarled sinew root tendrils bursting from Y=0.0!
    """
    bm = bmesh.new()
    rng = np.random.default_rng(20090612)

    # Inner dramatic towering spire ring (8 colossal jagged blades 3.0m..4.6m tall)
    # + Middle splayed ring (8 jagged curved blades 2.0m..3.3m)
    # + Outer burst splinter blades (6 low sweeping shards 1.2m..2.1m)
    spike_specs: list[tuple[float, float, float, float, float, float]] = []
    for i in range(8):
        ang = (math.tau * i) / 8.0 + float(rng.uniform(-0.14, 0.14))
        r0 = float(rng.uniform(0.28, 0.92))
        height = float(rng.uniform(3.15, 4.65))
        lean = float(rng.uniform(0.40, 0.95))
        chord_w = float(rng.uniform(0.32, 0.46))
        twist = float(rng.uniform(0.55, 1.35)) * (1.0 if i % 2 == 0 else -1.0)
        spike_specs.append((ang, r0, height, lean, chord_w, twist))

    for i in range(8):
        ang = (math.tau * i) / 8.0 + 0.38 + float(rng.uniform(-0.15, 0.15))
        r0 = float(rng.uniform(1.05, 1.85))
        height = float(rng.uniform(2.05, 3.35))
        lean = float(rng.uniform(0.85, 1.55))
        chord_w = float(rng.uniform(0.26, 0.36))
        twist = float(rng.uniform(0.45, 1.15)) * (1.0 if i % 2 == 1 else -1.0)
        spike_specs.append((ang, r0, height, lean, chord_w, twist))

    for i in range(6):
        ang = (math.tau * i) / 6.0 + 0.18 + float(rng.uniform(-0.14, 0.14))
        r0 = float(rng.uniform(1.35, 1.95))
        height = float(rng.uniform(1.40, 2.25))
        lean = float(rng.uniform(0.75, 1.25))
        chord_w = float(rng.uniform(0.20, 0.30))
        twist = float(rng.uniform(0.35, 0.90)) * (1.0 if i % 2 == 0 else -1.0)
        spike_specs.append((ang, r0, height, lean, chord_w, twist))

    for idx, (ang, r0, height, lean, chord_w, twist) in enumerate(spike_specs):
        ca, sa = math.cos(ang), math.sin(ang)
        px, py = -sa, ca
        sway_amp = float(rng.uniform(-0.32, 0.32))
        gnarl_phase = float(rng.uniform(0.0, math.tau))

        # Build twisted jagged serrated faceted obsidian blade frame-by-frame!
        frames = []
        n_steps = 15
        spine_pos = []
        for si in range(n_steps):
            t = si / (n_steps - 1)
            r_cur = r0 + lean * (t ** 1.42)
            sway = sway_amp * math.sin(t * math.pi * 1.15) + 0.065 * math.sin(t * 11.0 + gnarl_phase) * t * (1.0 - t)
            z_cur = height * (t ** 0.90)
            spine_pos.append(Vector((ca * r_cur + px * sway, sa * r_cur + py * sway, z_cur)))

        for si in range(n_steps):
            t = si / (n_steps - 1)
            pos = spine_pos[si]
            if si == 0:
                tan = (spine_pos[1] - spine_pos[0]).normalized()
            elif si == n_steps - 1:
                tan = (spine_pos[-1] - spine_pos[-2]).normalized()
            else:
                tan = (spine_pos[si + 1] - spine_pos[si - 1]).normalized()

            # Blade broadside oriented radially/tangentially + dramatic helical twist!
            u0 = Vector((ca, sa, 0.0))
            u_ax = (u0 - tan * u0.dot(tan)).normalized()
            v_ax = tan.cross(u_ax).normalized()
            tw = twist * (t ** 1.15)
            ct, st = math.cos(tw), math.sin(tw)
            u_rot = u_ax * ct + v_ax * st
            v_rot = -u_ax * st + v_ax * ct

            # Jagged serrated torn-steel notch modulation along blade edges (heavy_land_spikes.jpg!)
            serr_a = 1.0 + 0.24 * math.sin(t * 26.0 + idx * 1.7) * math.sin(t * math.pi)
            serr_b = 1.0 + 0.22 * math.cos(t * 21.0 + idx * 2.3) * math.sin(t * math.pi)
            taper = ((1.0 - t) ** 1.05) + 0.015
            w_cur = chord_w * taper
            d_cur = w_cur * 0.42

            # 8-point hollow-ground faceted torn-obsidian sword-blade profile
            pts2d = [
                (0.0, -w_cur * 1.18 * serr_a),     # razor blade edge A
                (d_cur * 0.42, -w_cur * 0.48),     # hollow bevel trough
                (d_cur * 1.15, 0.0),               # towering sharp central metallic spine ridge!
                (d_cur * 0.42, w_cur * 0.48),      # hollow bevel trough
                (0.0, w_cur * 1.12 * serr_b),      # razor blade edge B
                (-d_cur * 0.42, w_cur * 0.48),
                (-d_cur * 1.15, 0.0),              # back sharp central metallic spine ridge!
                (-d_cur * 0.42, -w_cur * 0.48),
            ]
            frames.append((pos, u_rot, v_rot, pts2d))

        tip_dir = (spine_pos[-1] - spine_pos[-2]).normalized()
        tip_pos = spine_pos[-1] + tip_dir * (0.14 + 0.08 * (height / 4.0))
        f_mats = [2, 0, 0, 2, 2, 0, 0, 2]
        _sweep_profile(bm, frames, face_mats=f_mats, cap_start=True, cap_end_tip=tip_pos, default_mat=0)

        # Secondary gnarled jagged barb splinters & twisted tendril roots tearing out of the asphalt base!
        if idx < 16:
            for ri in range(2):
                r_ang = ang + (0.68 if ri == 0 else -0.68)
                rca, rsa = math.cos(r_ang), math.sin(r_ang)
                pts_root = [
                    (Vector((ca * r0 + rca * 0.56, sa * r0 + rsa * 0.56, 0.0)), 0.068, 0.052),
                    (Vector((ca * r0 + rca * 0.28, sa * r0 + rsa * 0.28, 0.34)), 0.092, 0.068),
                    (Vector((ca * (r0 + lean * 0.14), sa * (r0 + lean * 0.14), 0.92)), 0.036, 0.048),
                ]
                _add_faceted_spike(bm, pts_root, diamond_blade=True, twist_total=0.45, mat_idx=1 if ri == 0 else 0, edge_mat_idx=0)

    # Strictly ground at Z = 0.0 (Godot Y = 0.0)
    min_z = min(v.co.z for v in bm.verts)
    if abs(min_z) > 1e-4:
        for v in bm.verts:
            v.co.z -= min_z

    # Sharp 28-degree EdgeSplit makes EVERY faceted blade ridge catch fierce metallic-obsidian daylight highlights!
    obj = _finalize_mesh_object(bm, "BiomassGroundspikeCluster", mats, split_angle_deg=28.0, uv_scale=1.4)
    _export_objects_glb([obj], out_file)


def main() -> None:
    tex_sets = prepare_weapon_textures()
    bpy.ops.wm.read_factory_settings(use_empty=True)

    mat_chitin = make_biomass_material("BiomassChitinObsidian", tex_sets["chitin"], metallic=0.18, normal_strength=1.15, coat_weight=0.35)
    mat_sinew = make_biomass_material("BiomassSinewCrimson", tex_sets["sinew"], metallic=0.06, normal_strength=0.95, coat_weight=0.22)
    mat_edge = make_biomass_material("BiomassObsidianEdge", tex_sets["edge"], metallic=0.76, normal_strength=0.75, coat_weight=0.65)
    mats = [mat_chitin, mat_sinew, mat_edge]

    print("=== Building 10 AAA Prototype Biomechanical Weapons / Armor / Groundspikes ===")
    build_claws(mats, mirror_x=False, out_file=OUT_DIR / "claws_l.glb")
    build_claws(mats, mirror_x=True, out_file=OUT_DIR / "claws_r.glb")
    build_blade(mats, out_file=OUT_DIR / "blade_r.glb")
    build_hammerfist(mats, mirror_x=False, out_file=OUT_DIR / "hammerfist_l.glb")
    build_hammerfist(mats, mirror_x=True, out_file=OUT_DIR / "hammerfist_r.glb")
    build_whipfist_arm(mats, out_file=OUT_DIR / "whipfist_arm.glb")
    build_whipfist_segment(mats, out_file=OUT_DIR / "whipfist_segment.glb")
    build_shield(mats, out_file=OUT_DIR / "shield_l.glb")
    mat_armor_chitin = make_biomass_material("BiomassChitinObsidian", tex_sets["chitin"], metallic=0.18, normal_strength=1.10, coat_weight=0.15)
    armor_mats = [mat_armor_chitin, mat_sinew, mat_edge]
    build_armor_carapace(armor_mats, out_file=OUT_DIR / "armor_carapace.glb")
    build_groundspike_cluster(mats, out_file=OUT_DIR / "groundspike_cluster.glb")
    print("All 10 AAA weapon/armor/spike GLBs built successfully.")


if __name__ == "__main__":
    main()
