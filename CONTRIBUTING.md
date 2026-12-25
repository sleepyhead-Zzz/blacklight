# Contributing to Blacklight

Thank you for your interest in **Blacklight**! This project is an open-source
Godot 4.8 3D action vertical slice built around clean architecture,
data-driven tuning, and automated headless verification.

## Development Setup

### Prerequisites
- **Godot 4.8 (Forward+)** — install automatically via [mise](https://mise.jdx.dev/) (`mise install`) or download directly from [godotengine/godot releases](https://github.com/godotengine/godot/releases/tag/4.8-stable).
- **Optional (Asset Pipeline)**: Python 3.11+ with `uv` / headless Blender (`bpy`), `pillow`, `numpy`, and `scipy` if you want to rebuild 3D/audio assets under `tools/remodel_assets/`.

### Running the Project
```bash
# Launch the main Manhattan daylight scene
mise exec -- godot --path .

# Or with Godot installed directly in PATH
godot --path .
```

## Architecture & Engineering Rules

Please review [AGENTS.md](AGENTS.md), [docs/README.md](docs/README.md),
[docs/ART_BIBLE.md](docs/ART_BIBLE.md), and [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md) before making changes:

1. **Node-Based FSM**: Keep player states isolated under `scripts/player/states/*.gd` instead of piling branches into `scripts/player/player.gd`.
2. **EventBus Communication**: Use the `EventBus` autoload (`scripts/core/event_bus.gd`) for cross-module communication; avoid fragile relative node paths.
3. **Data-Driven Tuning**: Put movement, combat, power, district, and camera parameters in `@export` fields or `.tres` resources under `resources/`.
4. **Fixed Physics Collision Layers** (do not renumber):
   - Layer 1 (`bit 1`): `World`
   - Layer 2 (`bit 2`): `Player`
   - Layer 3 (`bit 4`): `Enemy`
   - Layer 4 (`bit 8`): `PlayerHitbox`
   - Layer 5 (`bit 16`): `EnemyHitbox`
   - Layer 6 (`bit 32`): `Throwable`
5. **Separated Visuals & Collisions**: Use clean `BoxShape3D` `StaticBody3D` volumes for architecture; never bake trimesh/convex collisions directly into complex visual meshes.
6. **Asset Licensing**: Only contribute original works (CC0 1.0) or verified CC0 / MIT third-party assets with provenance documented in [assets/LICENSES.md](assets/LICENSES.md). Never commit copyrighted commercial game assets or screenshots.

## Verification Gate (Required Before Opening a PR)

Every change must pass the full headless verification suite:

```bash
bash tools/verify.sh
```

This runs:
1. Resource import and `class_name` cache validation
2. `--check-only` syntax verification across all GDScript files in `scripts/` and `tests/`
3. Headless main-scene smoke boot (`--quit-after 30`)
4. All 17 automated headless physics, FSM, combat, AI, vehicle, UI, audio, and art-contract test suites

For visual, shader, lighting, or scene changes, also run a windowed capture and
inspect `.tmp/frame_check.png`:

```bash
godot --path . --windowed --resolution 1280x720 -- --capture
```

## Pull Request Process

1. Fork the repository and create a focused branch from `main`.
2. Keep changes atomic and well-scoped; add or update headless tests under `tests/suites/` for behavior changes.
3. Ensure `bash tools/verify.sh` passes locally and no personal paths or temporary artifacts are staged.
4. Open a Pull Request using the repository PR template.
