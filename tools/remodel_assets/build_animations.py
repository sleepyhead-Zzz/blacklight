#!/usr/bin/env python3
"""Headless Blender (bpy 5.3+) builder for custom Prototype action animations.

Targets the EXACT 53-bone Quaternius Universal Animation Library (DEF-*) skeleton
imported from assets/dropin/animations/AnimationLibrary_Godot_Standard.gltf so every
remodeled humanoid (Alex Mercer, Blackwatch, Civilians, Walkers, Hunters) plays both
the 46 existing CC0 UAL clips AND all 18 custom Prototype traversal/combat/devastator clips.

Output: assets/remodeled/animations/prototype_actions.glb

Run via:
  uv run --python 3.13 --with bpy --with numpy tools/remodel_assets/build_animations.py
"""

from __future__ import annotations

import math
from pathlib import Path

import bpy
import mathutils

ROOT = Path(__file__).resolve().parent.parent.parent
UAL_GLTF = ROOT / "assets" / "dropin" / "animations" / "AnimationLibrary_Godot_Standard.gltf"
OUT_GLB = ROOT / "assets" / "remodeled" / "animations" / "prototype_actions.glb"
FPS = 30

# ---------------------------------------------------------------------------
# Measured UAL DEF-* Bone Local Axes (verified directly in Blender 5.3.1):
#   Spine/Hips/Neck/Head: +X = forward flexion, +Y = twist Left, +Z = lean Right
#   Left Arm (upper_arm.L / forearm.L / hand.L):
#       +X = swing/bend FORWARD, +Z = raise UP, -Z = lower DOWN to side
#   Right Arm (upper_arm.R / forearm.R / hand.R):
#       +X = swing/bend FORWARD, -Z = raise UP, +Z = lower DOWN to side
#   Legs (thigh.L/R, shin.L/R, foot.L/R):
#       -X = swing thigh FORWARD / dorsiflex foot, +X = swing thigh BACK / BEND KNEE BACK
# ---------------------------------------------------------------------------

CORE_BONES = [
    "DEF-hips",
    "DEF-spine.001", "DEF-spine.002", "DEF-spine.003",
    "DEF-neck", "DEF-head",
    "DEF-shoulder.L", "DEF-upper_arm.L", "DEF-forearm.L", "DEF-hand.L",
    "DEF-shoulder.R", "DEF-upper_arm.R", "DEF-forearm.R", "DEF-hand.R",
    "DEF-thigh.L", "DEF-shin.L", "DEF-foot.L", "DEF-toe.L",
    "DEF-thigh.R", "DEF-shin.R", "DEF-foot.R", "DEF-toe.R",
]


def _euler_deg_to_quat(deg_xyz: tuple[float, float, float]) -> mathutils.Quaternion:
    return mathutils.Euler(
        (math.radians(deg_xyz[0]), math.radians(deg_xyz[1]), math.radians(deg_xyz[2])),
        "XYZ",
    ).to_quaternion()


def _reset_pose(arm: bpy.types.Object) -> None:
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)


def _apply_and_keyframe_pose(
    arm: bpy.types.Object,
    frame: int,
    rots_deg: dict[str, tuple[float, float, float]],
    hips_loc: tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> None:
    bpy.context.scene.frame_set(frame)
    _reset_pose(arm)

    # Set hips offset (local to DEF-hips: +Y is roughly up, +Z is forward -Y)
    pb_hips = arm.pose.bones["DEF-hips"]
    pb_hips.location = hips_loc
    pb_hips.keyframe_insert(data_path="location", frame=frame)

    for bname in CORE_BONES:
        pb = arm.pose.bones[bname]
        pb.rotation_mode = "QUATERNION"
        if bname in rots_deg:
            pb.rotation_quaternion = _euler_deg_to_quat(rots_deg[bname])
        else:
            pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.keyframe_insert(data_path="rotation_quaternion", frame=frame)


def _set_smooth_interpolation(action: bpy.types.Action) -> None:
    """Set BEZIER smooth tangents on all fcurves (handles Blender 5.3 slotted actions)."""
    if hasattr(action, "layers"):
        for layer in action.layers:
            for strip in layer.strips:
                for cb in getattr(strip, "channelbags", []):
                    for fc in cb.fcurves:
                        for kp in fc.keyframe_points:
                            kp.interpolation = "BEZIER"
                            kp.handle_left_type = "AUTO_CLAMPED"
                            kp.handle_right_type = "AUTO_CLAMPED"


def _create_action(
    arm: bpy.types.Object,
    name: str,
    keyframes: list[tuple[int, dict[str, tuple[float, float, float]], tuple[float, float, float]]],
) -> bpy.types.Action:
    act = bpy.data.actions.new(name=name)
    act.use_fake_user = True
    if not arm.animation_data:
        arm.animation_data_create()
    arm.animation_data.action = act
    if hasattr(act, "slots") and len(act.slots) > 0:
        arm.animation_data.action_slot = act.slots[0]

    for frame, rots, hips_loc in keyframes:
        _apply_and_keyframe_pose(arm, frame, rots, hips_loc)

    _set_smooth_interpolation(act)

    # Push to NLA track so glTF exporter reliably exports every single named Action!
    track = arm.animation_data.nla_tracks.new()
    track.name = name
    start_f = keyframes[0][0]
    strip = track.strips.new(name, start_f, act)
    strip.name = name
    track.mute = True
    arm.animation_data.action = None
    return act


def _merge(*dicts: dict[str, tuple[float, float, float]]) -> dict[str, tuple[float, float, float]]:
    out: dict[str, tuple[float, float, float]] = {}
    for d in dicts:
        out.update(d)
    return out


# Reusable natural neutral arms-down-at-sides baseline (from T-pose!)
ARMS_READY = {
    "DEF-upper_arm.L": (12.0, 0.0, -58.0),
    "DEF-forearm.L": (34.0, 0.0, 0.0),
    "DEF-upper_arm.R": (12.0, 0.0, 58.0),
    "DEF-forearm.R": (34.0, 0.0, 0.0),
}

COMBAT_STANCE = _merge(ARMS_READY, {
    "DEF-hips": (6.0, -14.0, 0.0),
    "DEF-spine.001": (8.0, 8.0, 0.0),
    "DEF-spine.002": (8.0, 10.0, 0.0),
    "DEF-spine.003": (6.0, 8.0, 0.0),
    "DEF-head": (-12.0, -12.0, 0.0),
    "DEF-upper_arm.L": (38.0, 12.0, -48.0),
    "DEF-forearm.L": (62.0, 0.0, 0.0),
    "DEF-upper_arm.R": (28.0, -10.0, 52.0),
    "DEF-forearm.R": (56.0, 0.0, 0.0),
    "DEF-thigh.L": (-24.0, 0.0, -4.0),
    "DEF-shin.L": (32.0, 0.0, 0.0),
    "DEF-foot.L": (-8.0, 0.0, 0.0),
    "DEF-thigh.R": (14.0, 0.0, 4.0),
    "DEF-shin.R": (22.0, 0.0, 0.0),
    "DEF-foot.R": (-24.0, 0.0, 0.0),
})


def define_all_prototype_animations(arm: bpy.types.Object) -> list[str]:
    created: list[str] = []

    def add(name: str, kfs: list[tuple[int, dict, tuple[float, float, float]]]) -> None:
        _create_action(arm, name, kfs)
        created.append(name)

    # 1. WallRun_Loop (16 frames @ 30fps = 0.53s seamless high-cadence vertical sprint)
    wr_a = {
        "DEF-hips": (18.0, 8.0, -4.0),
        "DEF-spine.001": (12.0, -6.0, 0.0),
        "DEF-spine.002": (10.0, -8.0, 0.0),
        "DEF-head": (-26.0, 0.0, 0.0),
        "DEF-upper_arm.L": (58.0, 0.0, -56.0),
        "DEF-forearm.L": (88.0, 0.0, 0.0),
        "DEF-upper_arm.R": (-42.0, 0.0, 62.0),
        "DEF-forearm.R": (66.0, 0.0, 0.0),
        "DEF-thigh.L": (-64.0, 0.0, 0.0),
        "DEF-shin.L": (82.0, 0.0, 0.0),
        "DEF-foot.L": (-14.0, 0.0, 0.0),
        "DEF-thigh.R": (36.0, 0.0, 0.0),
        "DEF-shin.R": (48.0, 0.0, 0.0),
        "DEF-foot.R": (26.0, 0.0, 0.0),
    }
    wr_b = {
        "DEF-hips": (18.0, -8.0, 4.0),
        "DEF-spine.001": (12.0, 6.0, 0.0),
        "DEF-spine.002": (10.0, 8.0, 0.0),
        "DEF-head": (-26.0, 0.0, 0.0),
        "DEF-upper_arm.L": (-42.0, 0.0, -62.0),
        "DEF-forearm.L": (66.0, 0.0, 0.0),
        "DEF-upper_arm.R": (58.0, 0.0, 56.0),
        "DEF-forearm.R": (88.0, 0.0, 0.0),
        "DEF-thigh.L": (36.0, 0.0, 0.0),
        "DEF-shin.L": (48.0, 0.0, 0.0),
        "DEF-foot.L": (26.0, 0.0, 0.0),
        "DEF-thigh.R": (-64.0, 0.0, 0.0),
        "DEF-shin.R": (82.0, 0.0, 0.0),
        "DEF-foot.R": (-14.0, 0.0, 0.0),
    }
    add("WallRun_Loop", [
        (0, wr_a, (0.0, -0.04, 0.0)),
        (4, _merge(wr_a, {"DEF-hips": (15.0, 0.0, 0.0)}), (0.0, 0.02, 0.0)),
        (8, wr_b, (0.0, -0.04, 0.0)),
        (12, _merge(wr_b, {"DEF-hips": (15.0, 0.0, 0.0)}), (0.0, 0.02, 0.0)),
        (16, wr_a, (0.0, -0.04, 0.0)),
    ])

    # 2. Glide_Dive (30 frames loop — iconic splayed Alex Mercer dive pose from alex_mercer_glide.jpg!)
    glide_base = {
        "DEF-hips": (12.0, 0.0, 0.0),
        "DEF-spine.001": (-10.0, 0.0, 0.0),
        "DEF-spine.002": (-12.0, 0.0, 0.0),
        "DEF-spine.003": (-8.0, 0.0, 0.0),
        "DEF-neck": (-14.0, 0.0, 0.0),
        "DEF-head": (-18.0, 0.0, 0.0),
        # Arms swept wide and slightly back/up like an eagle skydive
        "DEF-shoulder.L": (0.0, 0.0, 10.0),
        "DEF-upper_arm.L": (-24.0, -14.0, 12.0),
        "DEF-forearm.L": (16.0, 0.0, 0.0),
        "DEF-shoulder.R": (0.0, 0.0, -10.0),
        "DEF-upper_arm.R": (-24.0, 14.0, -12.0),
        "DEF-forearm.R": (16.0, 0.0, 0.0),
        # Legs trailing back with dramatic bent knees
        "DEF-thigh.L": (18.0, -8.0, -10.0),
        "DEF-shin.L": (62.0, 0.0, 0.0),
        "DEF-foot.L": (28.0, 0.0, 0.0),
        "DEF-thigh.R": (26.0, 8.0, 10.0),
        "DEF-shin.R": (72.0, 0.0, 0.0),
        "DEF-foot.R": (28.0, 0.0, 0.0),
    }
    glide_sway = _merge(glide_base, {
        "DEF-upper_arm.L": (-28.0, -14.0, 17.0),
        "DEF-upper_arm.R": (-28.0, 14.0, -17.0),
        "DEF-shin.L": (68.0, 0.0, 0.0),
        "DEF-shin.R": (64.0, 0.0, 0.0),
    })
    add("Glide_Dive", [
        (0, glide_base, (0.0, 0.0, 0.0)),
        (15, glide_sway, (0.0, 0.03, 0.0)),
        (30, glide_base, (0.0, 0.0, 0.0)),
    ])

    # 3. AirDash_Surge (12 frames — explosive aerodynamic dart forward)
    dash_pose = {
        "DEF-hips": (38.0, 0.0, 0.0),
        "DEF-spine.001": (14.0, 0.0, 0.0),
        "DEF-spine.002": (14.0, 0.0, 0.0),
        "DEF-head": (-42.0, 0.0, 0.0),
        "DEF-upper_arm.L": (-55.0, 0.0, -52.0),
        "DEF-forearm.L": (26.0, 0.0, 0.0),
        "DEF-upper_arm.R": (-55.0, 0.0, 52.0),
        "DEF-forearm.R": (26.0, 0.0, 0.0),
        "DEF-thigh.L": (-36.0, 0.0, 0.0),
        "DEF-shin.L": (68.0, 0.0, 0.0),
        "DEF-thigh.R": (28.0, 0.0, 0.0),
        "DEF-shin.R": (56.0, 0.0, 0.0),
    }
    add("AirDash_Surge", [
        (0, glide_base, (0.0, 0.0, 0.0)),
        (4, dash_pose, (0.0, 0.0, 0.06)),
        (10, dash_pose, (0.0, 0.0, 0.04)),
        (12, glide_base, (0.0, 0.0, 0.0)),
    ])

    # 4. HeavyLand_3Pt (20 frames — iconic 3-point superhero crater slam matching heavy_land_spikes.jpg!)
    land_impact = {
        "DEF-hips": (26.0, 12.0, 0.0),
        "DEF-spine.001": (22.0, -8.0, 0.0),
        "DEF-spine.002": (24.0, -10.0, 0.0),
        "DEF-spine.003": (18.0, -6.0, 0.0),
        "DEF-head": (-32.0, 6.0, 0.0),
        # Right fist slammed downward into asphalt
        "DEF-upper_arm.R": (66.0, 0.0, 48.0),
        "DEF-forearm.R": (20.0, 0.0, 0.0),
        # Left arm flung back-up for counterbalance
        "DEF-upper_arm.L": (-48.0, -16.0, -24.0),
        "DEF-forearm.L": (34.0, 0.0, 0.0),
        # Deep superhero lunge crouch
        "DEF-thigh.L": (-86.0, 0.0, -10.0),
        "DEF-shin.L": (92.0, 0.0, 0.0),
        "DEF-foot.L": (-10.0, 0.0, 0.0),
        "DEF-thigh.R": (-42.0, 0.0, 12.0),
        "DEF-shin.R": (106.0, 0.0, 0.0),
        "DEF-foot.R": (32.0, 0.0, 0.0),
    }
    add("HeavyLand_3Pt", [
        (0, _merge(land_impact, {"DEF-hips": (14.0, 6.0, 0.0)}), (0.0, -0.12, 0.0)),
        (3, land_impact, (0.0, -0.24, 0.0)),
        (11, land_impact, (0.0, -0.22, 0.0)),
        (20, COMBAT_STANCE, (0.0, -0.02, 0.0)),
    ])

    # 5-7. Claw_Combo_1, 2, 3 (visceral rapid predatory slashes)
    c1_wind = _merge(COMBAT_STANCE, {
        "DEF-spine.002": (8.0, -34.0, 0.0),
        "DEF-upper_arm.R": (-28.0, 0.0, -12.0),
        "DEF-forearm.R": (46.0, 0.0, 0.0),
    })
    c1_hit = _merge(COMBAT_STANCE, {
        "DEF-hips": (10.0, 22.0, 0.0),
        "DEF-spine.002": (14.0, 38.0, 0.0),
        "DEF-upper_arm.R": (88.0, 18.0, 24.0),
        "DEF-forearm.R": (18.0, 0.0, 0.0),
        "DEF-upper_arm.L": (-36.0, 0.0, -52.0),
    })
    add("Claw_Combo_1", [(0, COMBAT_STANCE, (0, -0.04, 0)), (4, c1_wind, (0, -0.06, 0)), (8, c1_hit, (0, -0.05, 0.08)), (14, COMBAT_STANCE, (0, -0.04, 0))])

    c2_wind = _merge(COMBAT_STANCE, {
        "DEF-spine.002": (8.0, 36.0, 0.0),
        "DEF-upper_arm.L": (-26.0, 0.0, 12.0),
        "DEF-forearm.L": (46.0, 0.0, 0.0),
    })
    c2_hit = _merge(COMBAT_STANCE, {
        "DEF-hips": (10.0, -24.0, 0.0),
        "DEF-spine.002": (16.0, -38.0, 0.0),
        "DEF-upper_arm.L": (92.0, -20.0, -22.0),
        "DEF-forearm.L": (16.0, 0.0, 0.0),
        "DEF-upper_arm.R": (-36.0, 0.0, 52.0),
    })
    add("Claw_Combo_2", [(0, COMBAT_STANCE, (0, -0.04, 0)), (4, c2_wind, (0, -0.06, 0)), (8, c2_hit, (0, -0.05, 0.08)), (14, COMBAT_STANCE, (0, -0.04, 0))])

    c3_wind = _merge(COMBAT_STANCE, {
        "DEF-spine.002": (-16.0, 0.0, 0.0),
        "DEF-upper_arm.L": (40.0, 0.0, 52.0),
        "DEF-forearm.L": (48.0, 0.0, 0.0),
        "DEF-upper_arm.R": (40.0, 0.0, -52.0),
        "DEF-forearm.R": (48.0, 0.0, 0.0),
    })
    c3_hit = _merge(COMBAT_STANCE, {
        "DEF-hips": (18.0, 0.0, 0.0),
        "DEF-spine.002": (26.0, 0.0, 0.0),
        "DEF-upper_arm.L": (78.0, -24.0, -52.0),
        "DEF-forearm.L": (22.0, 0.0, 0.0),
        "DEF-upper_arm.R": (78.0, 24.0, 52.0),
        "DEF-forearm.R": (22.0, 0.0, 0.0),
    })
    add("Claw_Combo_3", [(0, COMBAT_STANCE, (0, -0.04, 0)), (6, c3_wind, (0, 0.06, 0)), (11, c3_hit, (0, -0.14, 0.12)), (18, COMBAT_STANCE, (0, -0.04, 0))])

    # 8-10. Blade_Combo_1, 2, 3 (heavy sweeping scythe cleaves)
    b1_wind = _merge(COMBAT_STANCE, {
        "DEF-hips": (8.0, -32.0, 0.0),
        "DEF-spine.002": (8.0, -42.0, 0.0),
        "DEF-upper_arm.R": (-42.0, 0.0, 6.0),
        "DEF-forearm.R": (24.0, 0.0, 0.0),
    })
    b1_hit = _merge(COMBAT_STANCE, {
        "DEF-hips": (14.0, 34.0, 0.0),
        "DEF-spine.002": (16.0, 48.0, 0.0),
        "DEF-upper_arm.R": (96.0, 22.0, 12.0),
        "DEF-forearm.R": (12.0, 0.0, 0.0),
    })
    add("Blade_Combo_1", [(0, COMBAT_STANCE, (0, -0.04, 0)), (6, b1_wind, (0, -0.06, 0)), (11, b1_hit, (0, -0.08, 0.10)), (17, COMBAT_STANCE, (0, -0.04, 0))])

    b2_wind = _merge(COMBAT_STANCE, {
        "DEF-spine.002": (16.0, 38.0, 0.0),
        "DEF-upper_arm.R": (84.0, 0.0, 42.0),
        "DEF-forearm.R": (16.0, 0.0, 0.0),
    })
    b2_hit = _merge(COMBAT_STANCE, {
        "DEF-spine.002": (-10.0, -40.0, 0.0),
        "DEF-upper_arm.R": (22.0, -18.0, -48.0),
        "DEF-forearm.R": (12.0, 0.0, 0.0),
    })
    add("Blade_Combo_2", [(0, COMBAT_STANCE, (0, -0.04, 0)), (5, b2_wind, (0, -0.10, 0)), (10, b2_hit, (0, 0.02, 0.08)), (17, COMBAT_STANCE, (0, -0.04, 0))])

    b3_wind = _merge(COMBAT_STANCE, {
        "DEF-spine.001": (-12.0, -14.0, 0.0),
        "DEF-spine.002": (-16.0, -18.0, 0.0),
        "DEF-upper_arm.R": (24.0, 0.0, -76.0),
        "DEF-forearm.R": (36.0, 0.0, 0.0),
        "DEF-thigh.L": (-46.0, 0.0, 0.0),
        "DEF-shin.L": (68.0, 0.0, 0.0),
    })
    b3_hit = _merge(land_impact, {
        "DEF-upper_arm.R": (82.0, 0.0, 36.0),
        "DEF-forearm.R": (8.0, 0.0, 0.0),
    })
    add("Blade_Combo_3", [(0, COMBAT_STANCE, (0, -0.04, 0)), (8, b3_wind, (0, 0.16, 0)), (14, b3_hit, (0, -0.32, 0.14)), (23, COMBAT_STANCE, (0, -0.04, 0))])

    # 11. Hammer_Slam (24 frames — colossal dual-arm tectonic maul smash)
    h_wind = {
        "DEF-hips": (-10.0, 0.0, 0.0),
        "DEF-spine.001": (-14.0, 0.0, 0.0),
        "DEF-spine.002": (-16.0, 0.0, 0.0),
        "DEF-head": (12.0, 0.0, 0.0),
        "DEF-upper_arm.L": (28.0, 0.0, 74.0),
        "DEF-forearm.L": (42.0, 0.0, 0.0),
        "DEF-upper_arm.R": (28.0, 0.0, -74.0),
        "DEF-forearm.R": (42.0, 0.0, 0.0),
        "DEF-thigh.L": (-32.0, 0.0, -8.0),
        "DEF-shin.L": (42.0, 0.0, 0.0),
        "DEF-thigh.R": (-28.0, 0.0, 8.0),
        "DEF-shin.R": (42.0, 0.0, 0.0),
    }
    h_slam = {
        "DEF-hips": (28.0, 0.0, 0.0),
        "DEF-spine.001": (24.0, 0.0, 0.0),
        "DEF-spine.002": (24.0, 0.0, 0.0),
        "DEF-head": (-22.0, 0.0, 0.0),
        "DEF-upper_arm.L": (72.0, -12.0, -46.0),
        "DEF-forearm.L": (18.0, 0.0, 0.0),
        "DEF-upper_arm.R": (72.0, 12.0, 46.0),
        "DEF-forearm.R": (18.0, 0.0, 0.0),
        "DEF-thigh.L": (-76.0, 0.0, -12.0),
        "DEF-shin.L": (92.0, 0.0, 0.0),
        "DEF-thigh.R": (-76.0, 0.0, 12.0),
        "DEF-shin.R": (92.0, 0.0, 0.0),
    }
    add("Hammer_Slam", [(0, COMBAT_STANCE, (0, -0.02, 0)), (9, h_wind, (0, 0.06, -0.04)), (14, h_slam, (0, -0.22, 0.10)), (18, h_slam, (0, -0.20, 0.10)), (24, COMBAT_STANCE, (0, -0.02, 0))])

    # 12. Whip_Lash (18 frames — matches alex_mercer_rooftop_whip.jpg whip-sweep lunge!)
    w_coil = _merge(COMBAT_STANCE, {
        "DEF-hips": (12.0, -28.0, 0.0),
        "DEF-spine.002": (10.0, -46.0, 0.0),
        "DEF-upper_arm.R": (45.0, 0.0, 32.0),
        "DEF-forearm.R": (72.0, 0.0, 0.0),
        "DEF-upper_arm.L": (54.0, 0.0, -24.0),
    })
    w_snap = _merge(COMBAT_STANCE, {
        "DEF-hips": (14.0, 36.0, -6.0),
        "DEF-spine.001": (8.0, 18.0, 0.0),
        "DEF-spine.002": (10.0, 28.0, 0.0),
        "DEF-upper_arm.R": (78.0, 0.0, -4.0),
        "DEF-forearm.R": (8.0, 0.0, 0.0),
        "DEF-upper_arm.L": (-28.0, 0.0, -30.0),
        "DEF-forearm.L": (26.0, 0.0, 0.0),
    })
    add("Whip_Lash", [(0, COMBAT_STANCE, (0, -0.04, 0)), (5, w_coil, (0, -0.08, -0.04)), (10, w_snap, (0, -0.06, 0.10)), (18, COMBAT_STANCE, (0, -0.04, 0))])

    # 13. Consume_Grab (28 frames — predatory grab, biomass pull-in, power surge)
    con_reach = _merge(COMBAT_STANCE, {
        "DEF-spine.002": (20.0, 0.0, 0.0),
        "DEF-upper_arm.L": (86.0, -10.0, -34.0),
        "DEF-forearm.L": (24.0, 0.0, 0.0),
        "DEF-upper_arm.R": (86.0, 10.0, 34.0),
        "DEF-forearm.R": (24.0, 0.0, 0.0),
    })
    con_absorb = _merge(COMBAT_STANCE, {
        "DEF-spine.001": (-8.0, 0.0, 0.0),
        "DEF-spine.002": (-14.0, 0.0, 0.0),
        "DEF-head": (-22.0, 0.0, 0.0),
        "DEF-upper_arm.L": (54.0, -22.0, -42.0),
        "DEF-forearm.L": (94.0, 0.0, 0.0),
        "DEF-upper_arm.R": (54.0, 22.0, 42.0),
        "DEF-forearm.R": (94.0, 0.0, 0.0),
    })
    add("Consume_Grab", [(0, COMBAT_STANCE, (0, -0.04, 0)), (6, con_reach, (0, -0.08, 0.14)), (15, con_absorb, (0, -0.10, 0.02)), (22, con_absorb, (0, -0.06, 0.0)), (28, COMBAT_STANCE, (0, -0.04, 0))])

    # 14. Devastator_Groundspike (34 frames — gather -> violent double-fist ground slam -> spike eruption!)
    dev_gather = {
        "DEF-hips": (16.0, 0.0, 0.0),
        "DEF-spine.001": (18.0, 0.0, 0.0),
        "DEF-spine.002": (18.0, 0.0, 0.0),
        "DEF-head": (16.0, 0.0, 0.0),
        "DEF-upper_arm.L": (64.0, -24.0, -48.0),
        "DEF-forearm.L": (96.0, 0.0, 0.0),
        "DEF-upper_arm.R": (64.0, 24.0, 48.0),
        "DEF-forearm.R": (96.0, 0.0, 0.0),
        "DEF-thigh.L": (-54.0, 0.0, -10.0),
        "DEF-shin.L": (72.0, 0.0, 0.0),
        "DEF-thigh.R": (-54.0, 0.0, 10.0),
        "DEF-shin.R": (72.0, 0.0, 0.0),
    }
    add("Devastator_Groundspike", [
        (0, COMBAT_STANCE, (0, -0.02, 0)),
        (10, dev_gather, (0, -0.14, 0)),
        (14, h_slam, (0, -0.24, 0.06)),
        (24, h_slam, (0, -0.22, 0.06)),
        (34, COMBAT_STANCE, (0, -0.02, 0)),
    ])

    # 15. Hunter_Roar (30 frames — hunched alpha mutant roar)
    hunt_idle = {
        "DEF-hips": (18.0, 0.0, 0.0),
        "DEF-spine.001": (18.0, 0.0, 0.0),
        "DEF-spine.002": (18.0, 0.0, 0.0),
        "DEF-head": (-26.0, 0.0, 0.0),
        "DEF-upper_arm.L": (34.0, 0.0, -44.0),
        "DEF-forearm.L": (44.0, 0.0, 0.0),
        "DEF-upper_arm.R": (34.0, 0.0, 44.0),
        "DEF-forearm.R": (44.0, 0.0, 0.0),
        "DEF-thigh.L": (-42.0, 0.0, -12.0),
        "DEF-shin.L": (56.0, 0.0, 0.0),
        "DEF-thigh.R": (-42.0, 0.0, 12.0),
        "DEF-shin.R": (56.0, 0.0, 0.0),
    }
    hunt_roar = _merge(hunt_idle, {
        "DEF-spine.001": (-10.0, 0.0, 0.0),
        "DEF-spine.002": (-16.0, 0.0, 0.0),
        "DEF-neck": (-20.0, 0.0, 0.0),
        "DEF-head": (-32.0, 0.0, 0.0),
        "DEF-upper_arm.L": (-28.0, 0.0, -14.0),
        "DEF-forearm.L": (52.0, 0.0, 0.0),
        "DEF-upper_arm.R": (-28.0, 0.0, 14.0),
        "DEF-forearm.R": (52.0, 0.0, 0.0),
    })
    add("Hunter_Roar", [(0, hunt_idle, (0, -0.14, 0)), (9, hunt_roar, (0, -0.06, 0)), (21, hunt_roar, (0, -0.08, 0)), (30, hunt_idle, (0, -0.14, 0))])

    # 16. Hunter_Pounce (20 frames — predatory leap claw lunge)
    hunt_leap = {
        "DEF-hips": (34.0, 0.0, 0.0),
        "DEF-spine.002": (18.0, 0.0, 0.0),
        "DEF-head": (-30.0, 0.0, 0.0),
        "DEF-upper_arm.L": (96.0, 0.0, -16.0),
        "DEF-forearm.L": (24.0, 0.0, 0.0),
        "DEF-upper_arm.R": (96.0, 0.0, 16.0),
        "DEF-forearm.R": (24.0, 0.0, 0.0),
        "DEF-thigh.L": (-56.0, 0.0, -10.0),
        "DEF-shin.L": (86.0, 0.0, 0.0),
        "DEF-thigh.R": (28.0, 0.0, 10.0),
        "DEF-shin.R": (48.0, 0.0, 0.0),
    }
    add("Hunter_Pounce", [(0, hunt_idle, (0, -0.24, 0)), (7, hunt_leap, (0, 0.14, 0.12)), (14, land_impact, (0, -0.32, 0.14)), (20, hunt_idle, (0, -0.14, 0))])

    # 17. Walker_Shamble (32 frames seamless loop — asymmetrical infected zombie shamble)
    sh_a = {
        "DEF-hips": (10.0, 8.0, -6.0),
        "DEF-spine.001": (16.0, -6.0, 6.0),
        "DEF-spine.002": (18.0, -8.0, 8.0),
        "DEF-neck": (14.0, 6.0, -12.0),
        "DEF-head": (-8.0, 8.0, -14.0),
        "DEF-upper_arm.L": (64.0, 0.0, -48.0),
        "DEF-forearm.L": (42.0, 0.0, 0.0),
        "DEF-upper_arm.R": (48.0, 0.0, 56.0),
        "DEF-forearm.R": (58.0, 0.0, 0.0),
        "DEF-thigh.L": (-28.0, 0.0, -4.0),
        "DEF-shin.L": (24.0, 0.0, 0.0),
        "DEF-thigh.R": (16.0, 0.0, 4.0),
        "DEF-shin.R": (36.0, 0.0, 0.0),
    }
    sh_b = _merge(sh_a, {
        "DEF-hips": (12.0, -10.0, 7.0),
        "DEF-spine.002": (20.0, 8.0, -6.0),
        "DEF-upper_arm.L": (46.0, 0.0, -54.0),
        "DEF-upper_arm.R": (68.0, 0.0, 46.0),
        "DEF-thigh.L": (18.0, 0.0, -4.0),
        "DEF-shin.L": (34.0, 0.0, 0.0),
        "DEF-thigh.R": (-26.0, 0.0, 4.0),
        "DEF-shin.R": (26.0, 0.0, 0.0),
    })
    add("Walker_Shamble", [(0, sh_a, (0, -0.06, 0)), (16, sh_b, (0, -0.09, 0)), (32, sh_a, (0, -0.06, 0))])

    # 18. Guard_Block_Loop (24 frames seamless loop — left forearm Shield raised defensively across chest)
    guard_a = _merge(COMBAT_STANCE, {
        "DEF-hips": (10.0, -22.0, 0.0),
        "DEF-spine.002": (10.0, -12.0, 0.0),
        "DEF-upper_arm.L": (72.0, -28.0, -30.0),
        "DEF-forearm.L": (84.0, 0.0, 0.0),
        "DEF-upper_arm.R": (14.0, 0.0, 56.0),
        "DEF-forearm.R": (58.0, 0.0, 0.0),
    })
    guard_b = _merge(guard_a, {
        "DEF-spine.002": (13.0, -12.0, 0.0),
        "DEF-upper_arm.L": (74.0, -28.0, -28.0),
    })
    add("Guard_Block_Loop", [(0, guard_a, (0, -0.08, 0)), (12, guard_b, (0, -0.10, 0)), (24, guard_a, (0, -0.08, 0))])

    return created


def main() -> None:
    if not UAL_GLTF.exists():
        raise FileNotFoundError(f"Missing UAL skeleton: {UAL_GLTF}")

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = FPS
    bpy.ops.import_scene.gltf(filepath=str(UAL_GLTF))

    arm = None
    for obj in list(bpy.data.objects):
        if obj.type == "ARMATURE":
            arm = obj
        else:
            bpy.data.objects.remove(obj, do_unlink=True)
    if arm is None:
        raise RuntimeError("No Armature found in UAL glTF")

    # Clear all 46 original UAL actions so prototype_actions.glb holds ONLY our 18 custom Prototype clips
    if arm.animation_data:
        arm.animation_data_clear()
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)

    # Keep pristine UAL orientation (rot=(0,0,0), scale=(1,1,1)) so tracks match AnimationLibrary_Godot_Standard.gltf 1:1
    arm.location = (0.0, 0.0, 0.0)
    arm.rotation_euler = (0.0, 0.0, 0.0)
    arm.scale = (1.0, 1.0, 1.0)

    created = define_all_prototype_animations(arm)

    # Verify a keyframe of Glide_Dive & HeavyLand_3Pt in world space to confirm anatomical direction
    for check_name, check_frame in [("Glide_Dive", 0), ("HeavyLand_3Pt", 3)]:
        act = bpy.data.actions[check_name]
        arm.animation_data.action = act
        if hasattr(act, "slots") and len(act.slots) > 0:
            arm.animation_data.action_slot = act.slots[0]
        bpy.context.scene.frame_set(check_frame)
        bpy.context.view_layer.update()
        hl = arm.matrix_world @ arm.pose.bones["DEF-hand.L"].tail
        hr = arm.matrix_world @ arm.pose.bones["DEF-hand.R"].tail
        fl = arm.matrix_world @ arm.pose.bones["DEF-foot.L"].tail
        print(f"  [POSE CHECK] {check_name}@{check_frame}: HandL=({hl.x:+.2f},{hl.y:+.2f},{hl.z:+.2f}) HandR=({hr.x:+.2f},{hr.y:+.2f},{hr.z:+.2f}) FootL=({fl.x:+.2f},{fl.y:+.2f},{fl.z:+.2f})")
    arm.animation_data.action = None
    _reset_pose(arm)

    # Export all 18 NLA/Actions cleanly into prototype_actions.glb
    OUT_GLB.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm

    bpy.ops.export_scene.gltf(
        filepath=str(OUT_GLB),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_animations=True,
        export_animation_mode="ACTIONS",
        export_nla_strips=False,
        export_force_sampling=True,
        export_bake_animation=True,
        export_optimize_animation_size=True,
    )

    print(f"[ANIMS] Exported {OUT_GLB.relative_to(ROOT)} ({OUT_GLB.stat().st_size // 1024} KB), {len(created)} actions: {created}")


if __name__ == "__main__":
    main()
