<div align="center">

# BLACKLIGHT

**An open-source 3D open-world action vertical slice inspired by *Prototype (2009)*, built with Godot 4.8 and CC0 assets.**

[English](README.md) · [简体中文](README.zh-CN.md)

[![CI Verification](https://github.com/sleepyhead-Zzz/blacklight/actions/workflows/ci.yml/badge.svg)](https://github.com/sleepyhead-Zzz/blacklight/actions/workflows/ci.yml)
[![Godot 4.8](https://img.shields.io/badge/Godot-4.8%20Forward%2B-478cbf?logo=godotengine&logoColor=white)](https://godotengine.org/)
[![Code License: MIT](https://img.shields.io/badge/Code%20License-MIT-green.svg)](LICENSE)
[![Assets License: CC0 1.0](https://img.shields.io/badge/Assets-CC0%201.0%20%2F%20MIT-blue.svg)](assets/LICENSES.md)

![Blacklight Daylight Manhattan Avenue](docs/media/manhattan_avenue.jpg)

</div>

---

## Overview

**Blacklight** is a fully playable, test-verified 3D superhero-horror open-world vertical slice built in **Godot 4.8 (GDScript, Forward+)**. It focuses on high-momentum vertical Manhattan parkour, shapeshifting biomass combat, stealth consumption & disguise loops, multi-faction urban skirmishes, hijackable military vehicles, and a 100% reproducible headless CC0 asset pipeline.

### Showcase

| Aerial Glide & Manhattan Skyline | Heavy Impact & Groundspike VFX |
| :---: | :---: |
| ![Aerial Glide](docs/media/aerial_glide.jpg) | ![Groundspike Impact](docs/media/groundspike_impact.jpg) |

| 8-Power Shapeshifting Wheel & Tactical HUD |
| :---: |
| ![Power Wheel HUD](docs/media/power_wheel.jpg) |

---

## Key Features

- **High-Momentum Vertical Traversal (Node-Based FSM)**
  - Sprint (`Shift`), charge super jump (`Space`), vertical wall-run with automatic ledge mantle & wall-kick, aerial glide, multi-charge air dash, and altitude-scaled heavy ground pound.
  - Built-in motion-sickness safeguards: subtle center reticle, zero camera roll, dampened FOV deltas, and instant **Comfort Mode (`F4`)**.
- **8 Shapeshifting Powers & Devastator**
  - Seamless hot-switching via radial **Power Wheel (`Q`)**, numeric slots (`1`–`5`), and defensive toggle (`C`): **Fists**, **Claws**, **Blade**, **Hammerfist**, **Whipfist**, **Musclemass**, **Shield**, and **Armor**.
  - Hitstop feedback, Critical Mass meter, and **Groundspike Devastator (`F`)**.
- **Stealth, Identity & Escalation Loop**
  - Grab (`E`) & Consume (`R`) NPCs to restore biomass and absorb identities, toggle **Disguise (`V`)**, switch **Thermal / Infected Vision (`G`)**, evade **Viral Detectors**, trigger **Blackwatch Alert & Strike Team** lockdowns, and unlock the 12-node **Web of Intrigue**.
- **Living Multi-Faction Manhattan**
  - Daylight Manhattan open street grid (`scenes/manhattan_slice.tscn`) with Green / Yellow / Red Zone atmospheric shifts, Infected Hives, Military Bases, dynamic civilian traffic, and an alternate rain-dusk movement gym (`scenes/gym_movement.tscn`, hot-swap with `F6`).
  - Autonomous AI factions: Civilians, Infected Walkers (Civilian & Hazmat), Hunter Brawlers, and Blackwatch Troopers / Heavies / Commanders.
- **Hijackable Vehicles & Progression**
  - Hijack and pilot **Blackwatch Tanks**, **APCs**, and **Attack Helicopters** (`E` / `H`).
  - 5 structured missions, dynamic side events, 18 unlockable upgrades (`M`), and persistent save/load (`SaveManager`).
- **Automated Headless Verification & Reproducible CC0 Asset Pipeline**
  - Single-command verification (`bash tools/verify.sh`) covering resource import, full GDScript syntax checking, headless main-scene boot, and **17 automated test suites**.
  - Headless Blender (`bpy`) + Python DSP builders under `tools/remodel_assets/` that generate rigged characters, weapons, modular NYC buildings, vehicles, props, and 40 mastered stereo `.wav` audio files from verified CC0 sources.

---

## Controls

| Action | Input |
| --- | --- |
| Move | `W` `A` `S` `D` |
| Camera Look | Mouse (`Esc` to toggle mouse capture) |
| Sprint / Vertical Wall-Run | `Shift` |
| Jump / Charge Super Jump / Glide | `Space` |
| Light / Heavy Attack | `Left Click` / `Right Click` |
| Target Lock | `Tab` / `Middle Click` |
| Power Wheel | `Q` |
| Quick Power Slots | `1` `2` `3` `4` `5` |
| Toggle Defense (Shield / Armor) | `C` |
| Devastator (Critical Mass) | `F` |
| Grab / Throw | `E` |
| Consume | `R` |
| Toggle Disguise | `V` |
| Hijack Vehicle | `E` / `H` |
| Cycle Vision Mode (Thermal / Infected) | `G` |
| Upgrade Menu | `M` |
| Pause Menu | `P` |
| Debug Telemetry HUD | `F3` |
| Motion-Sickness Comfort Mode | `F4` |
| Switch Daylight / Rain-Dusk Scene | `F6` |

---

## Quickstart

### Prerequisites

- **Godot 4.8 (Forward+)** — available via [mise](https://mise.jdx.dev/) or directly from [Godot 4.8 Releases](https://github.com/godotengine/godot/releases/tag/4.8-stable).

### Option A: Using `mise` (Cross-Platform)

```bash
git clone https://github.com/sleepyhead-Zzz/blacklight.git
cd blacklight
mise install
mise exec -- godot --path .
```

### Option B: Using a Local Godot 4.8 Binary

```bash
git clone https://github.com/sleepyhead-Zzz/blacklight.git
cd blacklight
godot --path .
```

Or open `project.godot` directly in the Godot 4.8 Editor and press **F5**.

---

## Testing & Verification

Run the full automated verification gate (import + syntax check + headless boot + 17 test suites):

```bash
bash tools/verify.sh
```

You can also point `verify.sh` at a custom Godot binary:

```bash
GODOT_BIN=/path/to/godot bash tools/verify.sh
```

To run a windowed visual capture into `.tmp/frame_check.png` and `.tmp/frame_state.json`:

```bash
godot --path . --windowed --resolution 1280x720 -- --capture
```

---

## Architecture

Blacklight follows a strict decoupled Godot architecture (detailed in [AGENTS.md](AGENTS.md)):

- **Node-Based State Machine**: Player locomotion and combat states live in `scripts/player/states/*.gd` rather than a monolithic character controller.
- **Global EventBus**: Cross-system signals route through Autoload `EventBus` (`scripts/core/event_bus.gd`) and `GameState` (`scripts/core/game_state.gd`).
- **Data-Driven Resources**: Movement curves, powers, entity stats, missions, upgrades, and districts are stored as `.tres` resources under `resources/`.
- **Separated Visuals & Physics**: Architecture uses clean `BoxShape3D` `StaticBody3D` colliders; complex visual meshes never bake physics collisions.

### Physics Collision Layers

| Layer | Bit | Name | Purpose |
| :---: | :---: | --- | --- |
| 1 | 1 | `World` | Ground, buildings, static environment |
| 2 | 2 | `Player` | Player character capsule |
| 3 | 4 | `Enemy` | NPCs, infected, military units |
| 4 | 8 | `PlayerHitbox` | Player melee & shockwave hitboxes |
| 5 | 16 | `EnemyHitbox` | Enemy melee & projectile hitboxes |
| 6 | 32 | `Throwable` | Grabbable & throwable world props |

### Directory Layout

```text
blacklight/
├── assets/          # CC0/MIT 3D models, PBR textures, HDRIs, audio & license notes
├── docs/            # Art bible, Godot pitfalls, slice plans, showcase media
├── resources/       # Data-driven .tres configs (powers, entities, missions, upgrades)
├── scenes/          # Main Manhattan slice, movement gym, entities, vehicles, UI, VFX
├── scripts/         # Core EventBus/FSM, player, combat, stealth, AI, vehicles, world, UI
├── shaders/         # Custom Manhattan daylight, parallax facade, smog, biomass & VFX shaders
├── tests/           # Headless test runner + 17 automated test suites
└── tools/           # verify.sh, CC0 fetcher, and headless Blender/Python asset builders
```

---

## Documentation

- [docs/README.md](docs/README.md) — Documentation hub, cross-session reading router & SSOT governance
- [docs/00_VISION_AND_SCOPE.md](docs/00_VISION_AND_SCOPE.md) — Product vision, vertical slice scope, IP-sanitized naming & L0–L3 rubric
- [docs/01_PARITY_AUDIT_AND_ROADMAP.md](docs/01_PARITY_AUDIT_AND_ROADMAP.md) — Evidence-backed v0.4.0 parity audit & P0–P4 refinement roadmap
- [docs/ART_BIBLE.md](docs/ART_BIBLE.md) — Full-system AAA visual direction, physical rendering calibration & blacklist
- [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md) — High-detail external 3D/mocap/audio asset manifest & `assets/dropin/` contracts
- [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md) — Godot 4.8 shader, skeleton, export, VFX & performance notes
- [assets/LICENSES.md](assets/LICENSES.md) — Complete third-party & remodeled asset provenance
- [CONTRIBUTING.md](CONTRIBUTING.md) — Contribution guidelines & PR checklist

---

## Licensing & Asset Provenance

- **Source Code** (`scripts/`, `shaders/`, `scenes/`, `resources/`, `tests/`, `tools/`): Licensed under the **[MIT License](LICENSE)**.
- **Project-Authored Assets** (custom biomass weapons, modular NYC buildings, procedural textures, DSP audio): Released under **CC0 1.0 Universal (Public Domain)**.
- **Third-Party Assets** (Poly Haven, Blender Foundation base meshes, Quaternius UAL, AmbientCG, OpenGameArt, Three.js sample model): Verified **CC0 1.0** or **MIT** — see [assets/LICENSES.md](assets/LICENSES.md) for full attribution and source links.

---

## Disclaimer

**Blacklight** is an independent, non-commercial, open-source fan project and technical study built from scratch in Godot 4.8 using original code and CC0/MIT assets. It is **not affiliated with, endorsed by, or sponsored by Activision Publishing, Inc. or Radical Entertainment**. *Prototype* and related names are trademarks of their respective owners.
