#!/usr/bin/env python3
"""AAA Manhattan Modular Building Facade Kit Remaster (4 Prototype-faithful NYC archetypes).

Run via:
    uv run --python 3.13 --with bpy --with pillow --with numpy python tools/remodel_assets/build_buildings.py --preview-dir .tmp/cc0_cache/remaster_world/preview_bldgs

Builds 4 modular 20x20m base footprint photorealistic Manhattan buildings in `assets/remodeled/buildings/`:
  1. nyc_bldg_brownstone.glb     (20x20x22m, 6-story Pre-War NYC brick tenement w/ Nano Banana #1 PBR, awnings, signs, AC units, fire escapes, chimneys)
  2. nyc_bldg_midtown_office.glb (20x20x34m, 9-story gritty Midtown concrete & dark reflective glass office block w/ deep recessed bays & cooling towers)
  3. nyc_bldg_artdeco_tower.glb  (20x20x50m, 3-tier setback Art Deco limestone skyscraper w/ Nano Banana #2 verdigris bronze spandrels & stepped crown)
  4. nyc_bldg_industrial_loft.glb(20x20x26m, 7-story SoHo/Harbor dark brick & cast-iron warehouse loft w/ loading shutters, AC units, skylight & chimney)

Strict constraints:
  - Exact 20.0m x 20.0m base footprint centered at X=0, Z=0 (Godot) so `manhattan_city_builder.gd`
    pairs cleanly with Layer 1 BoxShape3D StaticBody3D colliders.
  - Grounded cleanly at Y = 0.0, ZERO baked collision nodes, ZERO neon emission.
  - Real deep 3D architectural relief + studio Nano Banana PBR sheets + dark glossy reflective window glass (roughness 0.06).
  - <= 16,000 triangles each; all PBR textures packed cleanly into each `.glb`.
"""

from __future__ import annotations

import argparse
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from build_env_props import (  # noqa: E402
    PBR_OUT_DIR,
    ROOT,
    TEX_CACHE_DIR,
    _find_ph_ch,
    _init_bpy_helpers,
    build_pbr_texture_sets,
    fetch_cc0_texture_sources,
    inspect_glb,
)

BLDG_OUT_DIR = ROOT / "assets" / "remodeled" / "buildings"


def _add_uv_mapped_facade_box(
    bmesh,
    bpy,
    Vector,
    half_x: float,
    half_y: float,
    z_base: float,
    height: float,
    u_tiles_x: float,
    u_tiles_y: float,
    v_tiles: float,
    mat,
    name: str = "StudioFacadeShell",
):
    """Creates a 4-walled architectural box with exact seamless wall UVs (0..u_tiles horizontally, 0..v_tiles vertically).
    Top and bottom caps are omitted because roof deck & ground podium cap them cleanly."""
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.verify()
    z0, z1 = z_base, z_base + height

    # 4 outward-facing vertical wall quads: (p0, p1, p2, p3, u_rep)
    walls = [
        # Front (-Y, facing -Y in Blender -> +Z in Godot)
        (Vector((-half_x, -half_y, z0)), Vector((half_x, -half_y, z0)), Vector((half_x, -half_y, z1)), Vector((-half_x, -half_y, z1)), u_tiles_x),
        # Right (+X)
        (Vector((half_x, -half_y, z0)), Vector((half_x, half_y, z0)), Vector((half_x, half_y, z1)), Vector((half_x, -half_y, z1)), u_tiles_y),
        # Back (+Y)
        (Vector((half_x, half_y, z0)), Vector((-half_x, half_y, z0)), Vector((-half_x, half_y, z1)), Vector((half_x, half_y, z1)), u_tiles_x),
        # Left (-X)
        (Vector((-half_x, half_y, z0)), Vector((-half_x, -half_y, z0)), Vector((-half_x, -half_y, z1)), Vector((-half_x, half_y, z1)), u_tiles_y),
    ]
    for p0, p1, p2, p3, urep in walls:
        vs = [bm.verts.new(p) for p in (p0, p1, p2, p3)]
        f = bm.faces.new(vs)
        uvs = [(0.0, 0.0), (urep, 0.0), (urep, v_tiles), (0.0, v_tiles)]
        for loop, uv in zip(f.loops, uvs):
            loop[uv_layer].uv = uv

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    return obj


def _add_signboard_box(
    bmesh,
    bpy,
    Vector,
    center: tuple[float, float, float],
    size: tuple[float, float, float],
    axis: str,
    sign: float,
    panel_idx: int,
    sign_mat,
    frame_mat,
) -> list:
    """Creates a realistic 3D framed NYC storefront signboard mapped to one of 4 panels in nyc_storefront_signs.png."""
    # Panel UV rect (2x2 layout in 1024x256 atlas)
    col = panel_idx % 2
    row = (panel_idx // 2) % 2
    u0, u1 = col * 0.5 + 0.01, (col + 1) * 0.5 - 0.01
    # PIL row 0 is top -> V in [0.5, 1.0] in OpenGL UV space
    v0, v1 = (0.51, 0.99) if row == 0 else (0.01, 0.49)

    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.verify()
    hx, hy, hz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
    cx, cy, cz = center

    # Backing box
    ret = bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=Vector(size), verts=ret["verts"])
    bmesh.ops.translate(bm, vec=Vector(center), verts=ret["verts"])
    for f in bm.faces:
        f.material_index = 1  # frame_mat
        for loop in f.loops:
            loop[uv_layer].uv = (0.05, 0.05)

    # Proud front painted sign face
    eps = 0.008
    if axis == "Y":
        fy = cy + sign * (hy + eps)
        if sign < 0:
            pts = [Vector((cx - hx, fy, cz - hz)), Vector((cx + hx, fy, cz - hz)), Vector((cx + hx, fy, cz + hz)), Vector((cx - hx, fy, cz + hz))]
        else:
            pts = [Vector((cx + hx, fy, cz - hz)), Vector((cx - hx, fy, cz - hz)), Vector((cx - hx, fy, cz + hz)), Vector((cx + hx, fy, cz + hz))]
    else:
        fx = cx + sign * (hx + eps)
        if sign > 0:
            pts = [Vector((fx, cy - hy, cz - hz)), Vector((fx, cy + hy, cz - hz)), Vector((fx, cy + hy, cz + hz)), Vector((fx, cy - hy, cz + hz))]
        else:
            pts = [Vector((fx, cy + hy, cz - hz)), Vector((fx, cy - hy, cz - hz)), Vector((fx, cy - hy, cz + hz)), Vector((fx, cy + hy, cz + hz))]

    vs = [bm.verts.new(p) for p in pts]
    ff = bm.faces.new(vs)
    ff.material_index = 0  # sign_mat
    for loop, uv in zip(ff.loops, [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]):
        loop[uv_layer].uv = uv

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("NYCStoreSign")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("NYCStoreSign", mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(sign_mat)
    obj.data.materials.append(frame_mat)
    return [obj]


def _add_facade_architectural_relief(
    bmesh,
    bpy,
    Vector,
    BpyEnv,
    half_x: float,
    half_y: float,
    z_base: float,
    floor_h: float,
    num_floors: int,
    bays: int,
    trim_mat,
    metal_mat,
    ac_mat,
    seed: int = 101,
    add_window_sills: bool = True,
    add_window_lintels: bool = True,
    add_corner_pilasters: bool = True,
    add_bay_pilasters: bool = False,
    add_ac_units: bool = True,
    add_fire_escape_sides: tuple[str, ...] = (),
    stringcourse_every: int = 0,
) -> list:
    """Adds real deep 3D architectural relief (corner quoins/pilasters, projecting sills & lintels,
    belt courses, scattered window-mounted NYC AC units, and integrated wrought-iron fire escapes)
    aligned directly onto the photorealistic studio facade grid!"""
    rng = random.Random(seed)
    bm_trim = bmesh.new()
    bm_metal = bmesh.new()
    bm_ac = bmesh.new()

    def _bm_box(bm, center: tuple[float, float, float], size: tuple[float, float, float]) -> None:
        ret = bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=Vector(size), verts=ret["verts"])
        bmesh.ops.translate(bm, vec=Vector(center), verts=ret["verts"])

    tier_h = floor_h * num_floors
    span_x = half_x * 2.0
    span_y = half_y * 2.0

    # Corner stone/iron pilasters wrapping all 4 vertical building corners cleanly
    if add_corner_pilasters:
        cw = 0.72
        for sx in (-1.0, 1.0):
            for sy in (-1.0, 1.0):
                _bm_box(bm_trim, (sx * (half_x - cw * 0.38), sy * (half_y - cw * 0.38), z_base + tier_h * 0.5), (cw, cw, tier_h))

    for axis in ("Y", "X"):
        wall_len = span_x if axis == "Y" else span_y
        bay_w = wall_len / float(bays)
        outer = half_y if axis == "Y" else half_x
        for sign in (-1.0, 1.0):
            def _place(bm, u_c: float, z_c: float, u_sz: float, z_sz: float, proj: float, depth: float = 0.24) -> None:
                n_c = sign * (outer + proj - depth * 0.5)
                if axis == "Y":
                    _bm_box(bm, (u_c, n_c, z_c), (u_sz, depth, z_sz))
                else:
                    _bm_box(bm, (n_c, u_c, z_c), (depth, u_sz, z_sz))

            # Optional projecting fluted/cast-iron vertical piers between window bays
            if add_bay_pilasters:
                for pi in range(1, bays):
                    u_p = -wall_len * 0.5 + pi * bay_w
                    _place(bm_trim, u_p, z_base + tier_h * 0.5, 0.52, tier_h, proj=0.14, depth=0.22)

            for fi in range(num_floors):
                fz0 = z_base + fi * floor_h
                if stringcourse_every > 0 and fi > 0 and (fi % stringcourse_every == 0):
                    _place(bm_trim, 0.0, fz0 + 0.05, wall_len + 0.28, 0.26, proj=0.18, depth=0.28)

                for bi in range(bays):
                    u_bay = -wall_len * 0.5 + (bi + 0.5) * bay_w
                    win_w = bay_w * 0.54
                    if add_window_sills:
                        _place(bm_trim, u_bay, fz0 + floor_h * 0.20, win_w + 0.26, 0.14, proj=0.15, depth=0.22)
                    if add_window_lintels:
                        _place(bm_trim, u_bay, fz0 + floor_h * 0.84, win_w + 0.34, 0.24, proj=0.17, depth=0.24)
                    # Scattered realistic NYC window-mounted AC units (~22% of windows, never monotonous!)
                    if add_ac_units and rng.random() < 0.22:
                        ac_z = fz0 + floor_h * 0.20 + 0.24
                        _place(bm_ac, u_bay + rng.uniform(-0.18, 0.18), ac_z, 0.64, 0.42, proj=0.44, depth=0.52)
                        # Dark louvered metal AC grill & bottom bracket
                        _place(bm_metal, u_bay, ac_z - 0.24, 0.56, 0.06, proj=0.38, depth=0.44)

            # Integrated 3D wrought-iron NYC fire escapes on chosen sides (2 bays wide, rising across floors!)
            side_key = f"{axis}{'+' if sign > 0 else '-'}"
            if side_key in add_fire_escape_sides and num_floors >= 3:
                fe_u = -bay_w * 0.5 if bays % 2 == 0 else 0.0
                fe_w = min(bay_w * 1.85, 5.4)
                fe_d = 1.05
                for fi in range(0, min(num_floors, 4)):
                    bal_z = z_base + fi * floor_h + 0.18
                    # Balcony grating deck
                    _place(bm_metal, fe_u, bal_z, fe_w, 0.08, proj=fe_d, depth=fe_d)
                    # Outer handrail + midrail + posts
                    _place(bm_metal, fe_u, bal_z + 0.96, fe_w, 0.05, proj=fe_d, depth=0.05)
                    _place(bm_metal, fe_u, bal_z + 0.48, fe_w, 0.04, proj=fe_d, depth=0.04)
                    for pk in np.linspace(-fe_w * 0.48, fe_w * 0.48, 11):
                        _place(bm_metal, fe_u + float(pk), bal_z + 0.48, 0.03, 0.96, proj=fe_d, depth=0.03)
                    # Side rails
                    for su in (-fe_w * 0.49, fe_w * 0.49):
                        _place(bm_metal, fe_u + su, bal_z + 0.96, 0.05, 0.05, proj=fe_d, depth=fe_d)
                    # Diagonal iron stair flight connecting floors
                    if fi < min(num_floors, 4) - 1:
                        dir_s = 1.0 if fi % 2 == 0 else -1.0
                        for st in range(7):
                            t = (st + 0.5) / 7.0
                            su_st = fe_u + dir_s * (t - 0.5) * (fe_w * 0.62)
                            sz_st = bal_z + t * floor_h
                            _place(bm_metal, su_st, sz_st, 0.28, 0.04, proj=fe_d * 0.62, depth=0.44)

    parts = []
    for nm, bm, mat, uvs in (
        ("ArchitecturalReliefTrim", bm_trim, trim_mat, 0.30),
        ("ArchitecturalIronwork", bm_metal, metal_mat, 0.50),
        ("WindowACUnits", bm_ac, ac_mat, 0.80),
    ):
        if len(bm.verts) == 0:
            bm.free()
            continue
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        mesh = bpy.data.meshes.new(nm)
        bm.to_mesh(mesh)
        bm.free()
        obj = bpy.data.objects.new(nm, mesh)
        bpy.context.collection.objects.link(obj)
        obj.data.materials.append(mat)
        BpyEnv.box_uv(obj, uvs)
        parts.append(obj)
    return parts


def _add_facade_wall_grid(
    bmesh,
    bpy,
    Vector,
    BpyEnv,
    half_x: float,
    half_y: float,
    z_base: float,
    floor_h: float,
    num_floors: int,
    bays: int,
    pier_ratio: float,
    sill_ratio: float,
    lintel_ratio: float,
    recess: float,
    wall_mat,
    glass_mat,
    trim_mat,
    mullion_mat,
    add_sills: bool = True,
    add_lintels: bool = True,
    add_center_mullion: bool = True,
    add_transom_bar: bool = True,
    add_stringcourse_every: int = 0,
    fluted_piers: bool = False,
) -> list:
    """True 3D deeply recessed window-alcove masonry grid paired with UV-aligned dark reflective curtainwall glass."""
    parts = []
    tier_h = floor_h * num_floors
    span_x = half_x * 2.0
    span_y = half_y * 2.0

    # Inner recessed dark reflective glass core mapped cleanly to exact bay/floor repeats!
    glass_shell = _add_uv_mapped_facade_box(
        bmesh, bpy, Vector,
        half_x - recess, half_y - recess, z_base, tier_h - 0.08,
        u_tiles_x=bays / 4.0, u_tiles_y=bays / 4.0, v_tiles=num_floors / 3.0,
        mat=glass_mat, name="RecessedGlassCore",
    )
    parts.append(glass_shell)

    bm_wall = bmesh.new()
    bm_trim = bmesh.new()
    bm_mul = bmesh.new()

    def _bm_box(bm, center: tuple[float, float, float], size: tuple[float, float, float]) -> None:
        ret = bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=Vector(size), verts=ret["verts"])
        bmesh.ops.translate(bm, vec=Vector(center), verts=ret["verts"])

    def _build_side(axis: str, sign: float) -> None:
        wall_len = span_x if axis == "Y" else span_y
        wall_d = recess + 0.05
        bay_w = wall_len / float(bays)
        pier_w = bay_w * pier_ratio
        win_w = bay_w - pier_w
        sill_h = floor_h * sill_ratio
        head_h = floor_h * (1.0 - lintel_ratio)
        win_h = floor_h - sill_h - head_h

        def _place(bm, u_center: float, z_center: float, u_size: float, z_size: float, depth: float, out_shift: float = 0.0) -> None:
            outer = (half_y if axis == "Y" else half_x) + out_shift
            n_center = sign * (outer - depth * 0.5)
            if axis == "Y":
                _bm_box(bm, (u_center, n_center, z_center), (u_size, depth, z_size))
            else:
                _bm_box(bm, (n_center, u_center, z_center), (depth, u_size, z_size))

        pier_proud = 0.08 if fluted_piers else 0.05
        corner_eps = -0.008 if axis == "X" else 0.0
        for pi in range(bays + 1):
            u = -wall_len * 0.5 + pi * bay_w
            is_corner = (pi == 0 or pi == bays)
            pw = pier_w if not is_corner else (pier_w * 0.5 + 0.22)
            u_adj = u if not is_corner else (u + (pw * 0.5 - 0.02 if pi == 0 else -(pw * 0.5 - 0.02)))
            c_shift = pier_proud + (corner_eps if is_corner else 0.0)
            _place(bm_wall, u_adj, z_base + tier_h * 0.5, pw - (0.014 if (is_corner and axis == "X") else 0.0), tier_h, wall_d + pier_proud, out_shift=c_shift)
            if fluted_piers and not is_corner:
                _place(bm_trim, u_adj, z_base + tier_h * 0.5, pw * 0.44, tier_h, 0.14, out_shift=pier_proud + 0.09)

        for fi in range(num_floors):
            fz0 = z_base + fi * floor_h
            if add_stringcourse_every > 0 and fi > 0 and (fi % add_stringcourse_every == 0):
                _place(bm_trim, 0.0, fz0 + 0.06, wall_len + (0.20 if axis == "Y" else 0.18), 0.28, 0.26, out_shift=pier_proud + (0.16 if axis == "Y" else 0.15))
            win_z_mid = fz0 + sill_h + win_h * 0.5
            for bi in range(bays):
                u_bay = -wall_len * 0.5 + (bi + 0.5) * bay_w
                spandrel_w = win_w + 0.02
                _place(bm_wall, u_bay, fz0 + sill_h * 0.5, spandrel_w, sill_h, wall_d)
                _place(bm_wall, u_bay, fz0 + floor_h - head_h * 0.5, spandrel_w, head_h, wall_d)
                if add_sills:
                    _place(bm_trim, u_bay, fz0 + sill_h - 0.04, win_w + 0.14, 0.15, 0.28, out_shift=pier_proud + 0.12)
                if add_lintels:
                    _place(bm_trim, u_bay, fz0 + floor_h - head_h + 0.09, win_w + 0.18, 0.24, 0.26, out_shift=pier_proud + 0.10)
                if add_center_mullion:
                    _place(bm_mul, u_bay, win_z_mid, 0.08, win_h, 0.11, out_shift=-(recess - 0.07))
                if add_transom_bar:
                    _place(bm_mul, u_bay, fz0 + sill_h + win_h * 0.56, win_w, 0.075, 0.11, out_shift=-(recess - 0.07))

    for ax, sg in (("Y", -1.0), ("Y", 1.0), ("X", -1.0), ("X", 1.0)):
        _build_side(ax, sg)

    for nm, bm, mat, uv_s in (
        ("FacadeMasonry", bm_wall, wall_mat, 0.24),
        ("FacadeTrim", bm_trim, trim_mat, 0.30),
        ("FacadeMullions", bm_mul, mullion_mat, 0.50),
    ):
        if len(bm.verts) == 0:
            bm.free()
            continue
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        mesh = bpy.data.meshes.new(nm)
        bm.to_mesh(mesh)
        bm.free()
        obj = bpy.data.objects.new(nm, mesh)
        bpy.context.collection.objects.link(obj)
        obj.data.materials.append(mat)
        BpyEnv.box_uv(obj, uv_s)
        parts.append(obj)

    return parts


def _set_roof_top_uv(obj, half_x: float, half_y: float) -> None:
    """Maps RoofDeck vertices onto [0, 1] x [0, 1] planar XY so parapet/corner grime aligns 1:1."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    uv_layer = bm.loops.layers.uv.verify()
    span_x = max(half_x * 2.0, 0.01)
    span_y = max(half_y * 2.0, 0.01)
    for f in bm.faces:
        for loop in f.loops:
            co = loop.vert.co
            u = max(0.0, min(1.0, (co.x + half_x) / span_x))
            v = max(0.0, min(1.0, (co.y + half_y) / span_y))
            loop[uv_layer].uv = (u, v)
    bm.to_mesh(obj.data)
    bm.free()


def _ensure_r2_building_textures(
    p_curt_a: Path,
    p_curt_n: Path,
    p_curt_r: Path,
    p_roof_a: Path,
    p_roof_n: Path,
    p_roof_r: Path,
) -> dict[str, Path]:
    """Synthesizes Round-2 derived storefront/curtain glazing (using office_interior_atlas.png)
    and deeply weathered rooftop tar-gravel textures into TEX_CACHE_DIR (never modifying frozen PBRs)."""
    TEX_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    S = 1024

    def _load_rgb_resized(path: Path, size: int = S) -> np.ndarray:
        im = Image.open(path).convert("RGB").resize((size, size), Image.Resampling.BILINEAR)
        return np.asarray(im, dtype=np.float32) / 255.0

    def _load_l_resized(path: Path, size: int = S) -> np.ndarray:
        im = Image.open(path).convert("L").resize((size, size), Image.Resampling.BILINEAR)
        return np.asarray(im, dtype=np.float32) / 255.0

    def _save_rgb_png(arr: np.ndarray, path: Path) -> Path:
        Image.fromarray(np.clip(arr * 255.0, 0.0, 255.0).astype(np.uint8), mode="RGB").save(path, optimize=True)
        return path

    def _save_l_png(arr: np.ndarray, path: Path) -> Path:
        Image.fromarray(np.clip(arr * 255.0, 0.0, 255.0).astype(np.uint8), mode="L").save(path, optimize=True)
        return path

    def _height_nrm(h: np.ndarray, strength: float = 2.0) -> np.ndarray:
        dy = np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)
        dx = np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)
        nx, ny, nz = -dx * strength, dy * strength, np.ones_like(h)
        inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
        return np.clip(np.stack([nx * inv * 0.5 + 0.5, ny * inv * 0.5 + 0.5, nz * inv * 0.5 + 0.5], axis=-1), 0.0, 1.0)

    atlas_path = ROOT / "assets" / "textures" / "custom" / "office_interior_atlas.png"
    atlas_rgb = _load_rgb_resized(atlas_path, 1024) if atlas_path.exists() else np.full((S, S, 3), 0.18, dtype=np.float32)
    curt_a = _load_rgb_resized(p_curt_a, S)
    curt_n = _load_rgb_resized(p_curt_n, S)
    curt_r = _load_l_resized(p_curt_r, S)

    # Extract the 4 quadrants from the 2x2 office_interior_atlas.png
    q_tl = atlas_rgb[0:512, 0:512]     # warm dim executive office
    q_tr = atlas_rgb[0:512, 512:1024]  # cool overcast office floor
    q_bl = atlas_rgb[512:1024, 0:512]  # stone/marble lobby corridor
    q_br = atlas_rgb[512:1024, 512:1024]  # dark unlit office
    quads = [q_bl, q_tr, q_tl, q_br]

    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / float(S)

    # 1) Ground-floor 4-bay storefront glazing w/ dim interior rooms + anodized mullions & transom bar
    sf_alb = np.zeros((S, S, 3), dtype=np.float32)
    sf_h = np.ones((S, S), dtype=np.float32)
    sf_rgh = np.full((S, S), 0.08, dtype=np.float32)

    bay_order = [0, 1, 3, 2]  # lobby, cool office, dark office, warm executive
    for bi in range(4):
        x0 = bi * 256
        x1 = (bi + 1) * 256
        q = quads[bay_order[bi]]
        q_bay = np.asarray(
            Image.fromarray(np.clip(q * 255.0, 0, 255).astype(np.uint8)).resize((256, S), Image.Resampling.BILINEAR),
            dtype=np.float32,
        ) / 255.0
        # Slight cool overcast storefront tint & realistic exterior-to-interior dimming (never self-lit!)
        q_dim = q_bay * np.array([0.40, 0.44, 0.48], dtype=np.float32) + np.array([0.025, 0.032, 0.042], dtype=np.float32)
        sf_alb[:, x0:x1] = q_dim

    # Subtle vertical-blind / curtain ripple & sky reflection breakup per glass pane
    curtain_wave = 0.88 + 0.12 * np.sin(xx * math.pi * 64.0)
    curtain_zone = ((xx * 4.0) % 1.0 > 0.72) & (yy > 0.18) & (yy < 0.82)
    sf_alb[curtain_zone] *= curtain_wave[curtain_zone, None] * 0.65

    # Subtle overcast reflection breakup across panes (subtle cool-slate sheen)
    refl_grad = np.clip(1.0 - yy * 0.85, 0.0, 1.0)[..., None] * (0.045 + 0.035 * np.sin(xx * math.pi * 8.0)[..., None])
    sf_alb = np.clip(sf_alb + refl_grad * np.array([0.55, 0.62, 0.70], dtype=np.float32), 0.0, 1.0)
    sf_rgh = np.clip(0.065 + 0.055 * (1.0 - yy) + 0.03 * np.sin(xx * math.pi * 12.0), 0.05, 0.16)

    # Dark anodized storefront mullions: bay outer frames, center door/pane split, transom bar & bottom kickplate
    mullion_mask = np.zeros((S, S), dtype=bool)
    u_in_bay = (xx * 4.0) % 1.0
    mullion_mask |= (u_in_bay < 0.045) | (u_in_bay > 0.955)
    mullion_mask |= np.abs(u_in_bay - 0.50) < 0.018
    mullion_mask |= (yy < 0.06) | (yy > 0.84) | (np.abs(yy - 0.25) < 0.018)  # top header, kickplate, transom
    sf_alb[mullion_mask] = np.array([0.055, 0.058, 0.064], dtype=np.float32)
    sf_rgh[mullion_mask] = 0.48
    sf_h[mullion_mask] = 0.92
    sf_h[~mullion_mask] = 0.35
    sf_nrm = _height_nrm(sf_h, strength=2.6)

    # 2) Upper-floor OfficeCurtainGlass weaving office_interior_atlas.png behind facade_curtainwall_nyc mullions/blinds
    oc_alb = curt_a.copy()
    oc_rgh = np.clip(curt_r * 0.75 + 0.04, 0.05, 0.52)
    # 4 cols x 3 rows in facade_curtainwall_nyc
    rows_n, cols_n = 3, 4
    cw, ch = S // cols_n, S // rows_n
    for ri in range(rows_n):
        for ci in range(cols_n):
            y0, y1 = ri * ch, (ri + 1) * ch
            x0, x1 = ci * cw, (ci + 1) * cw
            q = quads[(ri * 3 + ci) % 4]
            q_cell = np.asarray(
                Image.fromarray(np.clip(q * 255.0, 0, 255).astype(np.uint8)).resize((cw, ch), Image.Resampling.BILINEAR),
                dtype=np.float32,
            ) / 255.0
            cell_orig = curt_a[y0:y1, x0:x1]
            cell_lum = np.mean(cell_orig, axis=-1)
            # Inside glass panes (skip dark mullions/frames where cell_lum < 0.075)
            pane_mask = np.clip((cell_lum - 0.07) / 0.08, 0.0, 1.0)[..., None]
            # Dim interior room depth visible through overcast-tinted curtainwall glass + existing blinds
            interior_dim = q_cell * np.array([0.28, 0.32, 0.36], dtype=np.float32)
            blended_pane = cell_orig * 0.55 + interior_dim * 0.75
            oc_alb[y0:y1, x0:x1] = cell_orig * (1.0 - pane_mask) + blended_pane * pane_mask
            # Reflection roughness breakup per window cell
            pane_rgh = 0.05 + 0.05 * ((ri + ci) % 2) + 0.03 * (1.0 - cell_lum)
            oc_rgh[y0:y1, x0:x1] = np.where(pane_mask[..., 0] > 0.35, np.clip(pane_rgh, 0.045, 0.14), np.maximum(oc_rgh[y0:y1, x0:x1], 0.42))

    # 3) Deeply weathered Manhattan TarGravelRoof w/ parapet-corner soot, bulkhead/HVAC grime & damp patches
    roof_a_raw = _load_rgb_resized(p_roof_a, 512)
    roof_n_raw = _load_rgb_resized(p_roof_n, 512)
    roof_r_raw = _load_l_resized(p_roof_r, 512)
    # Tile 2x2 into 1024x1024 so fine tar-gravel detail stays crisp across a 20x20m roof
    roof_a = np.tile(roof_a_raw, (2, 2, 1))
    roof_n = np.tile(roof_n_raw, (2, 2, 1))
    roof_r = np.tile(roof_r_raw, (2, 2))

    # Darken base gravel from pale tan toward gritty NYC coal-tar bitumen (dark charcoal w/ visible gravel grain)
    roof_a = roof_a * np.array([0.42, 0.41, 0.40], dtype=np.float32)

    # Edge & corner grime along all 4 parapet walls
    edge_dist = np.minimum(np.minimum(xx, 1.0 - xx), np.minimum(yy, 1.0 - yy))
    edge_grime = np.clip(1.0 - edge_dist / 0.14, 0.0, 1.0) ** 1.5
    corner_dist = np.minimum(
        np.minimum(np.hypot(xx, yy), np.hypot(1.0 - xx, yy)),
        np.minimum(np.hypot(xx, 1.0 - yy), np.hypot(1.0 - xx, 1.0 - yy)),
    )
    corner_grime = np.clip(1.0 - corner_dist / 0.25, 0.0, 1.0) ** 1.4

    # Localized bitumen/soot grime pads around Bulkhead (0.66, 0.66) & Chiller/Cooling pads (0.28, 0.35) & (0.28, 0.68)
    pad_bh = np.exp(-(((xx - 0.66) / 0.16) ** 2 + ((yy - 0.66) / 0.14) ** 2))
    pad_ch = np.exp(-(((xx - 0.28) / 0.14) ** 2 + ((yy - 0.35) / 0.12) ** 2))
    pad_ct = np.exp(-(((xx - 0.28) / 0.16) ** 2 + ((yy - 0.68) / 0.13) ** 2))
    equip_grime = np.clip(pad_bh * 0.85 + pad_ch * 0.80 + pad_ct * 0.72, 0.0, 1.0)

    # Organic low-frequency damp tar/water-stain patches
    patch_noise = np.clip(0.5 + 0.5 * np.sin(xx * 13.0 + np.cos(yy * 9.0) * 1.4) * np.cos(yy * 11.0 - np.sin(xx * 7.0)), 0.0, 1.0)
    damp_patches = np.clip((patch_noise - 0.58) * 2.4, 0.0, 1.0) * (0.45 + 0.55 * edge_grime)

    # Rolled membrane seam lines + dark tar repair seams
    seam_lines = np.clip(1.0 - np.minimum((yy * 6.0) % 1.0, 1.0 - ((yy * 6.0) % 1.0)) / 0.014, 0.0, 1.0)

    total_soot = np.clip(edge_grime * 0.62 + corner_grime * 0.52 + equip_grime * 0.58 + seam_lines * 0.45 + damp_patches * 0.36, 0.0, 0.88)
    tar_dark = np.array([0.036, 0.037, 0.039], dtype=np.float32)
    roof_alb = roof_a * (1.0 - total_soot[..., None]) + tar_dark * total_soot[..., None]
    roof_rgh = np.clip(roof_r * 0.22 + 0.76 - damp_patches * 0.42 - seam_lines * 0.25 - equip_grime * 0.18, 0.26, 0.94)

    return {
        "sf_a": _save_rgb_png(sf_alb, TEX_CACHE_DIR / "r2_storefront_glass_albedo.png"),
        "sf_n": _save_rgb_png(sf_nrm, TEX_CACHE_DIR / "r2_storefront_glass_normal.png"),
        "sf_r": _save_l_png(sf_rgh, TEX_CACHE_DIR / "r2_storefront_glass_roughness.png"),
        "oc_a": _save_rgb_png(oc_alb, TEX_CACHE_DIR / "r2_office_curtain_albedo.png"),
        "oc_n": p_curt_n,
        "oc_r": _save_l_png(oc_rgh, TEX_CACHE_DIR / "r2_office_curtain_roughness.png"),
        "roof_a": _save_rgb_png(roof_alb, TEX_CACHE_DIR / "r2_rooftop_tar_weathered_albedo.png"),
        "roof_n": _save_rgb_png(roof_n, TEX_CACHE_DIR / "r2_rooftop_tar_weathered_normal.png"),
        "roof_r": _save_l_png(roof_rgh, TEX_CACHE_DIR / "r2_rooftop_tar_weathered_roughness.png"),
    }


def _add_roof_and_parapet(
    BpyEnv,
    half_x: float,
    half_y: float,
    roof_z: float,
    parapet_h: float,
    cornice_overhang: float,
    roof_mat,
    wall_mat,
    trim_mat,
    metal_mat=None,
    add_bulkhead: bool = True,
    bulkhead_mat=None,
    add_corbels: bool = False,
    add_chimneys: bool = False,
) -> list:
    parts = []
    span_x = half_x * 2.0
    span_y = half_y * 2.0
    roof = BpyEnv.add_box("RoofDeck", (span_x - 0.25, span_y - 0.25, 0.26), (0.0, 0.0, roof_z - 0.13), roof_mat)
    _set_roof_top_uv(roof, half_x, half_y)
    parts.append(roof)

    if cornice_overhang > 0.01:
        parts.append(BpyEnv.add_box(
            "CorniceLower",
            (span_x + cornice_overhang * 1.15, span_y + cornice_overhang * 1.15, 0.32),
            (0.0, 0.0, roof_z - 0.24),
            trim_mat,
        ))
        parts.append(BpyEnv.add_box(
            "CorniceUpper",
            (span_x + cornice_overhang * 2.15, span_y + cornice_overhang * 2.15, 0.36),
            (0.0, 0.0, roof_z + 0.08),
            trim_mat,
        ))
        # Carved classical cornice corbel brackets along all 4 undersides!
        if add_corbels:
            for u in np.linspace(-half_x + 1.2, half_x - 1.2, 8):
                for sy in (-1.0, 1.0):
                    parts.append(BpyEnv.add_box("Corbel", (0.24, cornice_overhang * 0.9, 0.44), (float(u), sy * (half_y + cornice_overhang * 0.45), roof_z - 0.44), trim_mat))
            for u in np.linspace(-half_y + 1.2, half_y - 1.2, 8):
                for sx in (-1.0, 1.0):
                    parts.append(BpyEnv.add_box("Corbel", (cornice_overhang * 0.9, 0.24, 0.44), (sx * (half_x + cornice_overhang * 0.45), float(u), roof_z - 0.44), trim_mat))

    pt = 0.46
    pz = roof_z + parapet_h * 0.5
    parts.append(BpyEnv.add_box("ParapetN", (span_x, pt, parapet_h), (0.0, half_y - pt * 0.5, pz), wall_mat))
    parts.append(BpyEnv.add_box("ParapetS", (span_x, pt, parapet_h), (0.0, -half_y + pt * 0.5, pz), wall_mat))
    parts.append(BpyEnv.add_box("ParapetE", (pt, span_y - pt * 2.0, parapet_h), (half_x - pt * 0.5, 0.0, pz), wall_mat))
    parts.append(BpyEnv.add_box("ParapetW", (pt, span_y - pt * 2.0, parapet_h), (-half_x + pt * 0.5, 0.0, pz), wall_mat))

    cz = roof_z + parapet_h + 0.09
    parts.append(BpyEnv.add_box("CopingN", (span_x + 0.14, pt + 0.14, 0.18), (0.0, half_y - pt * 0.5, cz), trim_mat))
    parts.append(BpyEnv.add_box("CopingS", (span_x + 0.14, pt + 0.14, 0.18), (0.0, -half_y + pt * 0.5, cz), trim_mat))
    parts.append(BpyEnv.add_box("CopingE", (pt + 0.14, span_y - pt * 1.8, 0.18), (half_x - pt * 0.5, 0.0, cz), trim_mat))
    parts.append(BpyEnv.add_box("CopingW", (pt + 0.14, span_y - pt * 1.8, 0.18), (-half_x + pt * 0.5, 0.0, cz), trim_mat))

    m_acc = metal_mat or trim_mat
    # Dark tar cant-strip flashing perimeter along inside base of parapets for crisp roof grounding
    pt_in = 0.46
    flash_h = 0.22
    flash_w = 0.16
    fz = roof_z + flash_h * 0.5
    parts.append(BpyEnv.add_box("FlashN", (span_x - pt_in * 2.0, flash_w, flash_h), (0.0, half_y - pt_in - flash_w * 0.5, fz), m_acc))
    parts.append(BpyEnv.add_box("FlashS", (span_x - pt_in * 2.0, flash_w, flash_h), (0.0, -half_y + pt_in + flash_w * 0.5, fz), m_acc))
    parts.append(BpyEnv.add_box("FlashE", (flash_w, span_y - pt_in * 2.0, flash_h), (half_x - pt_in - flash_w * 0.5, 0.0, fz), m_acc))
    parts.append(BpyEnv.add_box("FlashW", (flash_w, span_y - pt_in * 2.0, flash_h), (-half_x + pt_in + flash_w * 0.5, 0.0, fz), m_acc))

    if add_bulkhead:
        bmat = bulkhead_mat or wall_mat
        bw = min(span_x * 0.28, 4.8)
        bd = min(span_y * 0.24, 4.0)
        bh = 3.1
        bx, by = span_x * 0.16, span_y * 0.16
        parts.append(BpyEnv.add_box("RoofBulkhead", (bw, bd, bh), (bx, by, roof_z + bh * 0.5), bmat))
        parts.append(BpyEnv.add_box("BulkheadFlash", (bw + 0.22, bd + 0.22, 0.24), (bx, by, roof_z + 0.12), m_acc))
        parts.append(BpyEnv.add_box("BulkheadCoping", (bw + 0.24, bd + 0.24, 0.18), (bx, by, roof_z + bh + 0.09), trim_mat))
        parts.append(BpyEnv.add_box("BulkheadDoor", (1.05, 0.10, 2.15), (bx, by - bd * 0.5 - 0.04, roof_z + 1.08), m_acc))
        # Rooftop condenser fan unit, base curb & exhaust vent pipe beside bulkhead
        cx, cy = -span_x * 0.22, -span_y * 0.15
        parts.append(BpyEnv.add_box("ChillerCurb", (2.3, 1.6, 0.18), (cx, cy, roof_z + 0.09), m_acc))
        parts.append(BpyEnv.add_box("RoofChiller", (2.1, 1.4, 1.15), (cx, cy, roof_z + 0.66), m_acc, bevel=0.03))
        parts.append(BpyEnv.add_box("RoofConduit", (abs(bx - cx), 0.14, 0.14), ((bx + cx) * 0.5, cy + 0.55, roof_z + 0.07), m_acc))
        parts.append(BpyEnv.add_cyl("VentStack", 0.24, 0.24, 1.8, 10, (-span_x * 0.26, span_y * 0.22, roof_z + 0.90), m_acc))

    if add_chimneys:
        for cx, cy, ch in ((-span_x * 0.34, span_y * 0.32, 3.4), (span_x * 0.35, -span_y * 0.30, 2.8)):
            parts.append(BpyEnv.add_box("BrickChimney", (1.25, 1.15, ch), (cx, cy, roof_z + ch * 0.5), wall_mat))
            parts.append(BpyEnv.add_box("ChimneyCap", (1.42, 1.32, 0.16), (cx, cy, roof_z + ch + 0.08), trim_mat))
            parts.append(BpyEnv.add_cyl("Flue", 0.22, 0.20, 0.42, 8, (cx - 0.24, cy, roof_z + ch + 0.32), trim_mat))
            parts.append(BpyEnv.add_cyl("Flue", 0.22, 0.20, 0.42, 8, (cx + 0.24, cy, roof_z + ch + 0.32), trim_mat))

    return parts


def _add_storefront_ground(
    bmesh,
    bpy,
    Vector,
    BpyEnv,
    half_x: float,
    half_y: float,
    ground_h: float,
    bays: int,
    base_mat,
    glass_mat,
    trim_mat,
    metal_mat,
    awning_mats: list | None = None,
    sign_mat=None,
    is_industrial_shutters: bool = False,
    shutter_mat=None,
) -> list:
    parts = []
    span_x = half_x * 2.0
    span_y = half_y * 2.0
    recess = 0.52

    core_mat = shutter_mat if (is_industrial_shutters and shutter_mat) else glass_mat
    if is_industrial_shutters:
        parts.append(BpyEnv.add_box(
            "GroundCore",
            (span_x - recess * 2.0, span_y - recess * 2.0, ground_h - 0.10),
            (0.0, 0.0, ground_h * 0.5),
            core_mat,
        ))
    else:
        # Align 4 storefront bays 1:1 with the 4 ground pilasters so interior depth & mullions fit cleanly
        parts.append(_add_uv_mapped_facade_box(
            bmesh, bpy, Vector,
            half_x - recess, half_y - recess, 0.05, ground_h - 0.15,
            u_tiles_x=1.0, u_tiles_y=1.0, v_tiles=1.0,
            mat=core_mat, name="GroundCore",
        ))
    plinth_h = 0.68
    parts.append(BpyEnv.add_box("BasePlinth", (span_x + 0.10, span_y + 0.10, plinth_h), (0.0, 0.0, plinth_h * 0.5), trim_mat))
    ent_h = 0.66
    parts.append(BpyEnv.add_box("GroundEntablature", (span_x + 0.38, span_y + 0.38, ent_h), (0.0, 0.0, ground_h - ent_h * 0.5), trim_mat))

    sign_counter = 0
    for axis in ("Y", "X"):
        wall_len = span_x if axis == "Y" else span_y
        bay_w = wall_len / float(bays)
        for sign in (-1.0, 1.0):
            outer = half_y if axis == "Y" else half_x
            for pi in range(bays + 1):
                u = -wall_len * 0.5 + pi * bay_w
                pw = 0.92 if (0 < pi < bays) else 1.18
                u_adj = u if (0 < pi < bays) else (u + (pw * 0.5 - 0.02 if pi == 0 else -(pw * 0.5 - 0.02)))
                n_pos = sign * (outer - recess * 0.5)
                if axis == "Y":
                    parts.append(BpyEnv.add_box("Pilaster", (pw, recess + 0.14, ground_h - 0.04), (u_adj, n_pos, ground_h * 0.5), base_mat))
                else:
                    is_c = (pi == 0 or pi == bays)
                    parts.append(BpyEnv.add_box("Pilaster", (recess + (0.10 if is_c else 0.14), pw - (0.02 if is_c else 0.0), ground_h - 0.04), (n_pos, u_adj, ground_h * 0.5), base_mat))

            for bi in range(bays):
                u_bay = -wall_len * 0.5 + (bi + 0.5) * bay_w
                bay_clear_w = bay_w - 1.02
                # Add closed metal roll-down shutter on 1 bay per side for realistic Manhattan street texture!
                if shutter_mat is not None and not is_industrial_shutters and (bi == 2):
                    if axis == "Y":
                        parts.append(BpyEnv.add_box("RollShutter", (bay_clear_w + 0.08, 0.12, ground_h - ent_h - plinth_h), (u_bay, sign * (outer - recess + 0.10), plinth_h + (ground_h - ent_h - plinth_h) * 0.5), shutter_mat))
                    else:
                        parts.append(BpyEnv.add_box("RollShutter", (0.12, bay_clear_w + 0.08, ground_h - ent_h - plinth_h), (sign * (outer - recess + 0.10), u_bay, plinth_h + (ground_h - ent_h - plinth_h) * 0.5), shutter_mat))

                # Varied weathered fabric awnings + metal side arms (skip bay 2 shuttered bay for realistic variety!)
                if awning_mats and (is_industrial_shutters or bi != 2):
                    aw_mat = awning_mats[(bi + (0 if axis == "Y" else 1)) % len(awning_mats)]
                    aw_z = ground_h - ent_h - 0.34
                    if axis == "Y":
                        parts.append(BpyEnv.add_box("Awning", (bay_clear_w, 1.24, 0.08), (u_bay, sign * (outer + 0.56), aw_z), aw_mat, rot_deg=(sign * 22.0, 0.0, 0.0)))
                        parts.append(BpyEnv.add_box("AwningVal", (bay_clear_w, 0.06, 0.28), (u_bay, sign * (outer + 1.12), aw_z - 0.34), aw_mat))
                        for su in (-bay_clear_w * 0.46, bay_clear_w * 0.46):
                            parts.append(BpyEnv.add_box("AwningArm", (0.04, 1.10, 0.04), (u_bay + su, sign * (outer + 0.52), aw_z - 0.26), metal_mat))
                    else:
                        parts.append(BpyEnv.add_box("Awning", (1.24, bay_clear_w, 0.08), (sign * (outer + 0.56), u_bay, aw_z), aw_mat, rot_deg=(0.0, -sign * 22.0, 0.0)))
                        parts.append(BpyEnv.add_box("AwningVal", (0.06, bay_clear_w, 0.28), (sign * (outer + 1.12), u_bay, aw_z - 0.34), aw_mat))
                        for su in (-bay_clear_w * 0.46, bay_clear_w * 0.46):
                            parts.append(BpyEnv.add_box("AwningArm", (1.10, 0.04, 0.04), (sign * (outer + 0.52), u_bay + su, aw_z - 0.26), metal_mat))

                # Weathered NYC storefront fascia signboards mounted cleanly above bays 0 & 1!
                if sign_mat is not None and bi in (0, 1, 3):
                    sg_z = ground_h - ent_h * 0.5 + 0.02
                    if axis == "Y":
                        parts += _add_signboard_box(
                            bmesh, bpy, Vector,
                            (u_bay, sign * (outer + 0.22), sg_z),
                            (bay_clear_w * 0.92, 0.14, 0.62),
                            "Y", sign, sign_counter, sign_mat, metal_mat,
                        )
                    else:
                        parts += _add_signboard_box(
                            bmesh, bpy, Vector,
                            (sign * (outer + 0.22), u_bay, sg_z),
                            (0.14, bay_clear_w * 0.92, 0.62),
                            "X", sign, sign_counter, sign_mat, metal_mat,
                        )
                    sign_counter += 1

    return parts


def build_all_buildings(only_bldgs: set[str] | None = None) -> None:
    print("\n=== Building 4 AAA Remastered Manhattan Building Kits (20x20m Base, Nano Banana PBR) ===")
    bpy, bmesh, Vector, Euler, Matrix, BpyEnv = _init_bpy_helpers()
    BLDG_OUT_DIR.mkdir(parents=True, exist_ok=True)

    # Ensure upgraded studio PBR sets exist
    if not (PBR_OUT_DIR / "facade_brick_sheet_albedo.png").exists() or not (PBR_OUT_DIR / "facade_artdeco_sheet_albedo.png").exists():
        fetch_cc0_texture_sources(force=False)
        build_pbr_texture_sets()

    # Pure masonry PBRs
    p_brick_a = PBR_OUT_DIR / "facade_brick_nyc_albedo.png"
    p_brick_n = PBR_OUT_DIR / "facade_brick_nyc_normal.png"
    p_brick_r = PBR_OUT_DIR / "facade_brick_nyc_roughness.png"
    p_lime_a = PBR_OUT_DIR / "facade_limestone_nyc_albedo.png"
    p_lime_n = PBR_OUT_DIR / "facade_limestone_nyc_normal.png"
    p_lime_r = PBR_OUT_DIR / "facade_limestone_nyc_roughness.png"
    p_curt_a = PBR_OUT_DIR / "facade_curtainwall_nyc_albedo.png"
    p_curt_n = PBR_OUT_DIR / "facade_curtainwall_nyc_normal.png"
    p_curt_r = PBR_OUT_DIR / "facade_curtainwall_nyc_roughness.png"
    p_roof_a = PBR_OUT_DIR / "rooftop_tar_albedo.png"
    p_roof_n = PBR_OUT_DIR / "rooftop_tar_normal.png"
    p_roof_r = PBR_OUT_DIR / "rooftop_tar_roughness.png"

    # Studio Nano Banana full-facade PBR sheets (glossy 0.06 glass mask baked in roughness!)
    p_bsheet_a = PBR_OUT_DIR / "facade_brick_sheet_albedo.png"
    p_bsheet_n = PBR_OUT_DIR / "facade_brick_sheet_normal.png"
    p_bsheet_r = PBR_OUT_DIR / "facade_brick_sheet_roughness.png"
    p_lsheet_a = TEX_CACHE_DIR / "facade_loft_sheet_albedo.png"
    p_dsheet_a = PBR_OUT_DIR / "facade_artdeco_sheet_albedo.png"
    p_dsheet_n = PBR_OUT_DIR / "facade_artdeco_sheet_normal.png"
    p_dsheet_r = PBR_OUT_DIR / "facade_artdeco_sheet_roughness.png"

    p_sign_a = TEX_CACHE_DIR / "nyc_storefront_signs.png"
    p_aw_g = TEX_CACHE_DIR / "awning_green_albedo.png"
    p_aw_b = TEX_CACHE_DIR / "awning_burgundy_albedo.png"
    p_aw_c = TEX_CACHE_DIR / "awning_charcoal_albedo.png"

    p_conc_a = _find_ph_ch("concrete_wall_008", "albedo")
    p_conc_n = _find_ph_ch("concrete_wall_008", "normal")
    p_conc_r = _find_ph_ch("concrete_wall_008", "roughness")
    p_met_a = _find_ph_ch("metal_plate_02", "albedo")
    p_met_n = _find_ph_ch("metal_plate_02", "normal")
    p_met_r = _find_ph_ch("metal_plate_02", "roughness")
    p_rust_a = _find_ph_ch("rusty_metal_02", "albedo")
    p_rust_n = _find_ph_ch("rusty_metal_02", "normal")
    p_rust_r = _find_ph_ch("rusty_metal_02", "roughness")
    p_corr_a = _find_ph_ch("corrugated_iron_02", "albedo")
    p_corr_n = _find_ph_ch("corrugated_iron_02", "normal")
    p_corr_r = _find_ph_ch("corrugated_iron_02", "roughness")

    def want(stem: str) -> bool:
        return only_bldgs is None or stem in only_bldgs

    def _export_bldg(obj, filename: str) -> None:
        BLDG_OUT_DIR.mkdir(parents=True, exist_ok=True)
        BpyEnv.pack_all_images()
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.export_scene.gltf(
            filepath=str(BLDG_OUT_DIR / filename),
            export_format="GLB",
            use_selection=True,
            export_apply=True,
            export_materials="EXPORT",
            export_image_format="JPEG",
            export_image_quality=88,
            export_texcoords=True,
            export_normals=True,
            export_yup=True,
        )

    r2_tex = _ensure_r2_building_textures(p_curt_a, p_curt_n, p_curt_r, p_roof_a, p_roof_n, p_roof_r)

    def _shared_mats():
        # Storefront/overcast glazing weaving office_interior_atlas.png dim interior depth & mullions (0.0 emission)
        glass_day = BpyEnv.make_pbr_mat(
            "OvercastSkyGlass", (0.20, 0.24, 0.28), 0.08, 0.28,
            r2_tex["sf_a"], r2_tex["sf_n"], r2_tex["sf_r"], uv_scale=1.0, normal_strength=0.65,
            coat_weight=0.90, coat_roughness=0.04,
        )
        roof_mat = BpyEnv.make_pbr_mat(
            "TarGravelRoof", (0.14, 0.14, 0.145), 0.88, 0.02,
            r2_tex["roof_a"], r2_tex["roof_n"], r2_tex["roof_r"], uv_scale=1.0, normal_strength=1.1,
        )
        iron_mat = BpyEnv.make_pbr_mat(
            "DarkNYCStencilIron", (0.10, 0.105, 0.115), 0.48, 0.76,
            p_rust_a, p_rust_n, p_rust_r, tint=(0.24, 0.25, 0.26),
        )
        ac_mat = BpyEnv.make_pbr_mat(
            "WindowACChassis", (0.46, 0.47, 0.46), 0.64, 0.38,
            p_met_a, p_met_n, p_met_r, tint=(0.64, 0.65, 0.64),
        )
        shutter_mat = BpyEnv.make_pbr_mat(
            "RollDownShutter", (0.26, 0.27, 0.28), 0.62, 0.58,
            p_corr_a, p_corr_n, p_corr_r, tint=(0.48, 0.50, 0.52),
        )
        sign_mat = BpyEnv.make_pbr_mat(
            "NYCStoreSigns", (0.85, 0.85, 0.85), 0.56, 0.18,
            p_sign_a, None, None, uv_scale=1.0,
        )
        aw_green = BpyEnv.make_pbr_mat("AwningForestGreen", (0.12, 0.19, 0.13), 0.88, 0.0, p_aw_g, None, None, uv_scale=1.0)
        aw_burg = BpyEnv.make_pbr_mat("AwningBurgundy", (0.22, 0.09, 0.09), 0.88, 0.0, p_aw_b, None, None, uv_scale=1.0)
        aw_char = BpyEnv.make_pbr_mat("AwningCharcoal", (0.15, 0.16, 0.17), 0.88, 0.0, p_aw_c, None, None, uv_scale=1.0)
        return glass_day, roof_mat, iron_mat, ac_mat, shutter_mat, sign_mat, [aw_green, aw_burg, aw_char]

    # ------------------------------------------------------------------
    # 1. nyc_bldg_brownstone.glb (20x20x22m Pre-War NYC Brick & Brownstone w/ Nano Banana #1!)
    # ------------------------------------------------------------------
    if want("nyc_bldg_brownstone"):
        BpyEnv.clear_scene()
        glass_mat, roof_mat, iron_mat, ac_mat, shutter_mat, sign_mat, aw_mats = _shared_mats()
        brick_sheet_mat = BpyEnv.make_pbr_mat(
            "NYCBrownstoneStudioFacade", (0.85, 0.82, 0.80), 0.84, 0.10,
            p_bsheet_a, p_bsheet_n, p_bsheet_r, uv_scale=1.0, normal_strength=1.25,
            coat_weight=0.22, coat_roughness=0.14,
        )
        brick_solid_mat = BpyEnv.make_pbr_mat("NYCRedBrickSolid", (0.34, 0.22, 0.18), 0.88, 0.02, p_brick_a, p_brick_n, p_brick_r)
        stone_trim = BpyEnv.make_pbr_mat("BrownstoneTrim", (0.44, 0.39, 0.34), 0.84, 0.02, p_lime_a, p_lime_n, p_lime_r, tint=(0.74, 0.66, 0.58))
        base_stone = BpyEnv.make_pbr_mat("RusticatedBase", (0.30, 0.27, 0.25), 0.86, 0.02, p_lime_a, p_lime_n, p_lime_r, tint=(0.50, 0.47, 0.44))

        parts = []
        parts += _add_storefront_ground(
            bmesh, bpy, Vector, BpyEnv,
            10.0, 10.0, 4.4, 4, base_stone, glass_mat, stone_trim, iron_mat,
            awning_mats=[aw_mats[0], aw_mats[1]], sign_mat=sign_mat, shutter_mat=shutter_mat,
        )
        # Photorealistic Nano Banana #1 6-bay x 5-floor brick facade core
        parts.append(_add_uv_mapped_facade_box(
            bmesh, bpy, Vector, 10.0, 10.0, 4.4, 16.0,
            u_tiles_x=1.0, u_tiles_y=1.0, v_tiles=1.25,
            mat=brick_sheet_mat, name="BrownstoneFacadeShell",
        ))
        # Deep 3D architectural relief: corner quoins, projecting sills/lintels, AC units & built-in iron fire escapes!
        parts += _add_facade_architectural_relief(
            bmesh, bpy, Vector, BpyEnv,
            half_x=10.0, half_y=10.0, z_base=4.4, floor_h=3.2, num_floors=5, bays=6,
            trim_mat=stone_trim, metal_mat=iron_mat, ac_mat=ac_mat, seed=101,
            add_window_sills=True, add_window_lintels=True, add_corner_pilasters=True,
            add_ac_units=True, add_fire_escape_sides=("Y-", "X+"), stringcourse_every=3,
        )
        parts += _add_roof_and_parapet(
            BpyEnv, 10.0, 10.0, 20.4, 1.25, 0.64, roof_mat, brick_solid_mat, stone_trim,
            metal_mat=iron_mat, add_bulkhead=True, bulkhead_mat=brick_solid_mat,
            add_corbels=True, add_chimneys=True,
        )

        joined = BpyEnv.join_objects(parts, "NYCBldgBrownstone")
        BpyEnv.normalize_and_ground([joined], target_height=None, center_xy=True)
        _export_bldg(joined, "nyc_bldg_brownstone.glb")
        print(f"  [BLDG] nyc_bldg_brownstone.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 2. nyc_bldg_midtown_office.glb (20x20x34m Gritty Midtown Concrete & Dark Reflective Glass Office)
    # ------------------------------------------------------------------
    if want("nyc_bldg_midtown_office"):
        BpyEnv.clear_scene()
        glass_mat, roof_mat, iron_mat, ac_mat, shutter_mat, sign_mat, aw_mats = _shared_mats()
        conc_mat = BpyEnv.make_pbr_mat("MidtownConcrete", (0.42, 0.44, 0.46), 0.84, 0.04, p_conc_a, p_conc_n, p_conc_r, tint=(0.60, 0.62, 0.64))
        granite_mat = BpyEnv.make_pbr_mat("LobbyGranite", (0.20, 0.21, 0.23), 0.42, 0.14, p_conc_a, p_conc_n, p_conc_r, tint=(0.34, 0.36, 0.38))
        curt_glass = BpyEnv.make_pbr_mat(
            "OfficeCurtainGlass", (0.22, 0.26, 0.30), 0.06, 0.36,
            r2_tex["oc_a"], r2_tex["oc_n"], r2_tex["oc_r"], uv_scale=1.0, normal_strength=0.55,
            coat_weight=0.92, coat_roughness=0.035,
        )
        louver_mat = BpyEnv.make_pbr_mat("MechLouvers", (0.18, 0.20, 0.22), 0.56, 0.66, p_corr_a, p_corr_n, p_corr_r, tint=(0.32, 0.34, 0.36))

        parts = []
        parts += _add_storefront_ground(
            bmesh, bpy, Vector, BpyEnv,
            10.0, 10.0, 5.4, 4, granite_mat, glass_mat, conc_mat, iron_mat,
            awning_mats=[aw_mats[2]], sign_mat=sign_mat,
        )
        # Deep 3D recessed window alcoves (0.34m recess!) framing glossy dark varied-blind curtainwall glass!
        parts += _add_facade_wall_grid(
            bmesh, bpy, Vector, BpyEnv,
            half_x=10.0, half_y=10.0, z_base=5.4, floor_h=3.4, num_floors=7, bays=5,
            pier_ratio=0.24, sill_ratio=0.32, lintel_ratio=0.90, recess=0.34,
            wall_mat=conc_mat, glass_mat=curt_glass, trim_mat=iron_mat, mullion_mat=iron_mat,
            add_sills=True, add_lintels=False, add_center_mullion=True, add_transom_bar=True,
            add_stringcourse_every=3,
        )
        # Mechanical recessed louver floor (29.2m .. 32.52m, strictly below RoofDeck bottom 32.54m to prevent Z-fighting!)
        parts.append(BpyEnv.add_box("MechCore", (18.2, 18.2, 3.32), (0.0, 0.0, 30.86), louver_mat))
        for sx in (-9.65, 0.0, 9.65):
            for sy in (-9.65, 9.65):
                parts.append(BpyEnv.add_box("MechFin", (0.76, 0.76, 3.45), (sx, sy, 30.92), conc_mat))
        parts += _add_roof_and_parapet(
            BpyEnv, 10.0, 10.0, 32.8, 1.35, 0.32, roof_mat, conc_mat, granite_mat,
            metal_mat=iron_mat, add_bulkhead=True, bulkhead_mat=conc_mat,
        )
        # Twin industrial rooftop HVAC cooling tower drums w/ dark tar base curbs
        for cx in (-4.4, -1.6):
            parts.append(BpyEnv.add_box("CoolingCurb", (2.4, 2.4, 0.16), (cx, 3.6, 32.88), iron_mat))
            parts.append(BpyEnv.add_box("CoolingUnit", (2.2, 2.2, 2.4), (cx, 3.6, 34.08), louver_mat, bevel=0.04))
            parts.append(BpyEnv.add_cyl("CoolingFan", 0.85, 0.85, 0.45, 14, (cx, 3.6, 35.43), iron_mat))

        joined = BpyEnv.join_objects(parts, "NYCBldgMidtownOffice")
        BpyEnv.normalize_and_ground([joined], target_height=None, center_xy=True)
        _export_bldg(joined, "nyc_bldg_midtown_office.glb")
        print(f"  [BLDG] nyc_bldg_midtown_office.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 3. nyc_bldg_artdeco_tower.glb (20x20x50m 3-Tier Setback Art Deco Limestone w/ Nano Banana #2!)
    # ------------------------------------------------------------------
    if want("nyc_bldg_artdeco_tower"):
        BpyEnv.clear_scene()
        glass_mat, roof_mat, iron_mat, ac_mat, shutter_mat, sign_mat, aw_mats = _shared_mats()
        deco_sheet_mat = BpyEnv.make_pbr_mat(
            "ArtDecoStudioFacade", (0.90, 0.89, 0.86), 0.80, 0.14,
            p_dsheet_a, p_dsheet_n, p_dsheet_r, uv_scale=1.0, normal_strength=1.25,
            coat_weight=0.25, coat_roughness=0.14,
        )
        lime_solid = BpyEnv.make_pbr_mat("ArtDecoLimestoneSolid", (0.54, 0.51, 0.46), 0.82, 0.02, p_lime_a, p_lime_n, p_lime_r)
        bronze_trim = BpyEnv.make_pbr_mat("ArtDecoVerdigrisBronze", (0.20, 0.28, 0.25), 0.42, 0.68, p_met_a, p_met_n, p_met_r, tint=(0.34, 0.46, 0.40))

        parts = []
        # Tier 0: 20x20m Grand Base Podium (0..16.2m: 5.4m Art Deco lobby + 3 upper floors @ 3.6m)
        parts += _add_storefront_ground(
            bmesh, bpy, Vector, BpyEnv,
            10.0, 10.0, 5.4, 4, lime_solid, glass_mat, bronze_trim, iron_mat,
            awning_mats=[aw_mats[2]],
        )
        parts.append(_add_uv_mapped_facade_box(
            bmesh, bpy, Vector, 10.0, 10.0, 5.4, 10.8,
            u_tiles_x=1.5, u_tiles_y=1.5, v_tiles=1.0,
            mat=deco_sheet_mat, name="ArtDecoTier0Shell",
        ))
        parts += _add_facade_architectural_relief(
            bmesh, bpy, Vector, BpyEnv,
            half_x=10.0, half_y=10.0, z_base=5.4, floor_h=3.6, num_floors=3, bays=3,
            trim_mat=lime_solid, metal_mat=bronze_trim, ac_mat=ac_mat, seed=301,
            add_window_sills=False, add_window_lintels=False, add_corner_pilasters=True,
            add_bay_pilasters=True, add_ac_units=False,
        )
        parts += _add_roof_and_parapet(BpyEnv, 10.0, 10.0, 16.2, 1.15, 0.40, roof_mat, lime_solid, bronze_trim, add_bulkhead=False)

        # Tier 1: 16x16m Setback Mid Shaft (16.2..34.2m: 5 floors @ 3.6m)
        parts.append(_add_uv_mapped_facade_box(
            bmesh, bpy, Vector, 8.0, 8.0, 16.2, 18.0,
            u_tiles_x=1.0, u_tiles_y=1.0, v_tiles=1.667,
            mat=deco_sheet_mat, name="ArtDecoTier1Shell",
        ))
        parts += _add_facade_architectural_relief(
            bmesh, bpy, Vector, BpyEnv,
            half_x=8.0, half_y=8.0, z_base=16.2, floor_h=3.6, num_floors=5, bays=2,
            trim_mat=lime_solid, metal_mat=bronze_trim, ac_mat=ac_mat, seed=302,
            add_window_sills=False, add_window_lintels=False, add_corner_pilasters=True,
            add_bay_pilasters=True, add_ac_units=False,
        )
        parts += _add_roof_and_parapet(BpyEnv, 8.0, 8.0, 34.2, 1.15, 0.34, roof_mat, lime_solid, bronze_trim, add_bulkhead=False)

        # Tier 2: 11.6x11.6m Crown Shaft (34.2..45.0m: 3 floors @ 3.6m) + Stepped Ziggurat Art Deco Crown (~51m)
        parts.append(_add_uv_mapped_facade_box(
            bmesh, bpy, Vector, 5.8, 5.8, 34.2, 10.8,
            u_tiles_x=1.0, u_tiles_y=1.0, v_tiles=1.0,
            mat=deco_sheet_mat, name="ArtDecoTier2Shell",
        ))
        parts += _add_facade_architectural_relief(
            bmesh, bpy, Vector, BpyEnv,
            half_x=5.8, half_y=5.8, z_base=34.2, floor_h=3.6, num_floors=3, bays=2,
            trim_mat=lime_solid, metal_mat=bronze_trim, ac_mat=ac_mat, seed=303,
            add_window_sills=False, add_window_lintels=False, add_corner_pilasters=True,
            add_bay_pilasters=True, add_ac_units=False,
        )
        parts += _add_roof_and_parapet(BpyEnv, 5.8, 5.8, 45.0, 1.35, 0.30, roof_mat, lime_solid, bronze_trim, add_bulkhead=False)
        # Stepped Art Deco ziggurat crown & weathered spire
        parts.append(BpyEnv.add_box("DecoCrownStep1", (7.8, 7.8, 2.4), (0.0, 0.0, 46.2), lime_solid, bevel=0.06))
        parts.append(BpyEnv.add_box("DecoCrownStep2", (5.2, 5.2, 2.0), (0.0, 0.0, 48.2), bronze_trim, bevel=0.05))
        parts.append(BpyEnv.add_box("DecoCrownCap", (3.0, 3.0, 1.5), (0.0, 0.0, 49.8), lime_solid, bevel=0.04))
        parts.append(BpyEnv.add_cyl("CrownSpire", 0.16, 0.03, 4.2, 8, (0.0, 0.0, 52.4), iron_mat))

        joined = BpyEnv.join_objects(parts, "NYCBldgArtDecoTower")
        BpyEnv.normalize_and_ground([joined], target_height=None, center_xy=True)
        _export_bldg(joined, "nyc_bldg_artdeco_tower.glb")
        print(f"  [BLDG] nyc_bldg_artdeco_tower.glb ({BpyEnv.count_tris(joined)} tris)")

    # ------------------------------------------------------------------
    # 4. nyc_bldg_industrial_loft.glb (20x20x26m SoHo/Harbor Dark Brick & Cast-Iron Loft Warehouse)
    # ------------------------------------------------------------------
    if want("nyc_bldg_industrial_loft"):
        BpyEnv.clear_scene()
        glass_mat, roof_mat, iron_mat, ac_mat, shutter_mat, sign_mat, aw_mats = _shared_mats()
        loft_sheet_a = p_lsheet_a if p_lsheet_a.exists() else p_bsheet_a
        loft_sheet_mat = BpyEnv.make_pbr_mat(
            "IndustrialLoftStudioFacade", (0.72, 0.68, 0.65), 0.86, 0.12,
            loft_sheet_a, p_bsheet_n, p_bsheet_r, uv_scale=1.0, normal_strength=1.30,
            coat_weight=0.20, coat_roughness=0.14,
        )
        brick_dark = BpyEnv.make_pbr_mat("IndustrialBrickSolid", (0.28, 0.17, 0.15), 0.88, 0.02, p_brick_a, p_brick_n, p_brick_r, tint=(0.72, 0.66, 0.64))
        limestone_sill = BpyEnv.make_pbr_mat("LoftStoneSill", (0.40, 0.39, 0.37), 0.86, 0.02, p_conc_a, p_conc_n, p_conc_r, tint=(0.64, 0.62, 0.59))

        parts = []
        parts += _add_storefront_ground(
            bmesh, bpy, Vector, BpyEnv,
            10.0, 10.0, 4.8, 4, iron_mat, glass_mat, limestone_sill, iron_mat,
            awning_mats=[iron_mat], sign_mat=sign_mat,
            is_industrial_shutters=True, shutter_mat=shutter_mat,
        )
        # 6 industrial loft stories mapped to soot-darkened Nano Banana #1 facade sheet!
        parts.append(_add_uv_mapped_facade_box(
            bmesh, bpy, Vector, 10.0, 10.0, 4.8, 19.8,
            u_tiles_x=1.0, u_tiles_y=1.0, v_tiles=1.50,
            mat=loft_sheet_mat, name="LoftFacadeShell",
        ))
        parts += _add_facade_architectural_relief(
            bmesh, bpy, Vector, BpyEnv,
            half_x=10.0, half_y=10.0, z_base=4.8, floor_h=3.3, num_floors=6, bays=6,
            trim_mat=iron_mat, metal_mat=iron_mat, ac_mat=ac_mat, seed=404,
            add_window_sills=True, add_window_lintels=False, add_corner_pilasters=True,
            add_bay_pilasters=True, add_ac_units=True, add_fire_escape_sides=("X-",),
            stringcourse_every=2,
        )
        parts += _add_roof_and_parapet(
            BpyEnv, 10.0, 10.0, 24.6, 1.35, 0.46, roof_mat, brick_dark, limestone_sill,
            metal_mat=iron_mat, add_bulkhead=False, add_chimneys=True,
        )
        # Raised industrial clerestory skylight monitor on roof
        parts.append(BpyEnv.add_box("SkylightBase", (7.8, 4.6, 1.6), (0.0, 0.0, 25.40), shutter_mat))
        parts.append(BpyEnv.add_box("SkylightGlass", (7.2, 4.76, 0.90), (0.0, 0.0, 25.60), glass_mat))
        parts.append(BpyEnv.add_box("SkylightCap", (8.3, 5.1, 0.24), (0.0, 0.0, 26.28), iron_mat))

        joined = BpyEnv.join_objects(parts, "NYCBldgIndustrialLoft")
        BpyEnv.normalize_and_ground([joined], target_height=None, center_xy=True)
        _export_bldg(joined, "nyc_bldg_industrial_loft.glb")
        print(f"  [BLDG] nyc_bldg_industrial_loft.glb ({BpyEnv.count_tris(joined)} tris)")


def write_buildings_license_notes() -> None:
    content = """# AAA Remastered Modular Manhattan Building Kits — License Notes

All 4 modular NYC architectural kits in `assets/remodeled/buildings/` were authored in headless
Blender (`tools/remodel_assets/build_buildings.py`) on exact `20.0m x 20.0m` modular footprints
(zero baked physics colliders; paired with Layer 1 `BoxShape3D` `StaticBody3D` in Godot) and
textured with project studio PBR maps & **CC0 1.0 Universal (Public Domain)** PBR texture maps:

- Project Studio Photorealistic Facade PBR sets (`assets/textures/pbr/facade_*_sheet_*.png`)
- **Poly Haven (CC0 1.0)**: `brick_wall_005`, `concrete_wall_008`, `gravel_road`, `asphalt_04`,
  `metal_plate_02`, `rusty_metal_02`, `corrugated_iron_02`
- **AmbientCG (CC0 1.0)**: `Bricks097`, `Concrete048`, `Asphalt031`
"""
    (BLDG_OUT_DIR / "LICENSE_NOTES.md").write_text(content, encoding="utf-8")


def validate_buildings() -> bool:
    print("\n=== Validating 4 Modular Manhattan Building GLBs ===")
    expected = [
        "nyc_bldg_brownstone.glb",
        "nyc_bldg_midtown_office.glb",
        "nyc_bldg_artdeco_tower.glb",
        "nyc_bldg_industrial_loft.glb",
    ]
    ok = True
    for fname in expected:
        gp = BLDG_OUT_DIR / fname
        if not gp.exists():
            print(f"  [FAIL] Missing building GLB: {fname}")
            ok = False
            continue
        info = inspect_glb(gp)
        issues = []
        if info["tris"] > 18000 or info["tris"] == 0:
            issues.append(f"tris={info['tris']} (limit 18000)")
        if abs(info["min_y"]) > 0.03:
            issues.append(f"min_y={info['min_y']} != 0")
        if info["colliders"]:
            issues.append(f"colliders={info['colliders']}")
        if info["external_uris"]:
            issues.append(f"unpacked_uris={info['external_uris']}")
        if info["max_emissive"] > 0.001:
            issues.append(f"emissive={info['max_emissive']} > 0")
        status = "OK" if not issues else f"FAIL ({'; '.join(issues)})"
        if issues:
            ok = False
        print(
            f"  [{status}] {fname:30s} | {info['tris']:5d} tris | "
            f"size={info['size']} | minY={info['min_y']:+.3f} | "
            f"imgs={info['images_packed']} | {info['kb']} KB"
        )
    return ok


def render_building_previews(out_dir: Path) -> Path:
    import bpy
    from mathutils import Vector

    out_dir.mkdir(parents=True, exist_ok=True)
    names = [
        "nyc_bldg_brownstone",
        "nyc_bldg_midtown_office",
        "nyc_bldg_artdeco_tower",
        "nyc_bldg_industrial_loft",
    ]
    imgs = []
    for nm in names:
        gp = BLDG_OUT_DIR / f"{nm}.glb"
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
        scene.render.resolution_y = 480
        out_png = out_dir / f"preview_{nm}.png"
        scene.render.filepath = str(out_png)

        bpy.ops.mesh.primitive_plane_add(size=180.0, location=(0.0, 0.0, -0.02))
        gmat = bpy.data.materials.new("PreviewRoad")
        gmat.use_nodes = True
        gmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.18, 0.185, 0.195, 1.0)
        gmat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.88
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
        dist = max(sz.length * 0.96, 22.0)

        cam_d = bpy.data.cameras.new("Cam")
        cam_d.lens = 36.0
        cam_d.clip_end = 1000.0
        cam = bpy.data.objects.new("Cam", cam_d)
        scene.collection.objects.link(cam)
        cam.location = ctr + Vector((dist * 0.64, -dist * 0.78, dist * 0.18))
        cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.camera = cam

        world = bpy.data.worlds.new("Overcast")
        scene.world = world
        world.use_nodes = True
        bg = world.node_tree.nodes.get("Background")
        if bg:
            bg.inputs[0].default_value = (0.50, 0.54, 0.58, 1.0)
            bg.inputs[1].default_value = 0.85

        sun_d = bpy.data.lights.new("Sun", "SUN")
        sun_d.energy = 3.6
        sun_d.color = (1.0, 0.96, 0.90)
        sun = bpy.data.objects.new("Sun", sun_d)
        scene.collection.objects.link(sun)
        sun.rotation_euler = (math.radians(44), math.radians(18), math.radians(-38))

        bpy.ops.render.render(write_still=True)
        imgs.append((nm, out_png))

    sheet = Image.new("RGB", (1280, 960), (20, 22, 24))
    for i, (nm, pp) in enumerate(imgs):
        im = Image.open(pp).convert("RGB")
        dr = ImageDraw.Draw(im)
        dr.rectangle([6, 6, 320, 34], fill=(12, 14, 16))
        dr.text((14, 12), nm, fill=(240, 236, 224))
        sheet.paste(im, ((i % 2) * 640, (i // 2) * 480))
    sp = out_dir / "buildings_preview_sheet.png"
    sheet.save(sp)
    print(f"  [PREVIEW] Saved building sheet: {sp}")
    return sp


def main() -> int:
    parser = argparse.ArgumentParser(description="Build 4 AAA remastered Manhattan building GLBs")
    parser.add_argument("--only", default="", help="Comma-separated building stems to rebuild")
    parser.add_argument("--preview-dir", default="", help="Optional Cycles preview output dir")
    args = parser.parse_args()
    only = {s.strip() for s in args.only.split(",") if s.strip()} or None
    build_all_buildings(only_bldgs=only)
    write_buildings_license_notes()
    ok = validate_buildings()
    if args.preview_dir:
        render_building_previews(Path(args.preview_dir))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
