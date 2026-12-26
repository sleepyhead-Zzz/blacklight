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

**Blacklight** is a fully playable, test-verified 3D open-world action vertical slice built in **Godot 4.8 (GDScript, Forward+)**. Playing as **Subject Zero**, it delivers high-momentum vertical New Manhattan parkour, 8-power shapeshifting biomass combat with 3 Devastators, stealth consumption, disguise & Patsy framing loops, NavMesh-driven multi-faction urban warfare against **Aegis Division**, hijackable military vehicles, 6-bus adaptive audio, and a reproducible CC0 asset pipeline with `assets/dropin/` Tier-0 external asset hot-swap support.

### Showcase

| Aerial Glide & Manhattan Skyline | Heavy Impact & Groundspike VFX |
| :---: | :---: |
| ![Aerial Glide](docs/media/aerial_glide.jpg) | ![Groundspike Impact](docs/media/groundspike_impact.jpg) |

| 8-Power Shapeshifting Wheel & Tactical HUD |
| :---: |
| ![Power Wheel HUD](docs/media/power_wheel.jpg) |

---

## Key Features

- **High-Momentum Vertical Traversal (Static 15-State Node FSM & `AnimationTree`)**
  - Sprint (`Shift`), auto-vault over cars & world props, sprint-boosted & air-buffered charge super jump (`Space`), vertical wall-run with 90° corner wrap, rooftop drop-in, directional wall-kick, automatic ledge mantle, dive-to-climb aerial glide, multi-charge air dash, and altitude-scaled heavy ground pound.
  - Built-in motion-sickness safeguards: subtle center reticle, zero camera roll, dampened FOV deltas, and instant **Comfort Mode (`F4`)**.
- **8 Shapeshifting Powers, Active Combat & 3 Devastators**
  - Seamless hot-switching via radial **Power Wheel (`Q`)**, numeric slots (`1`–`5`), and defensive toggle (`C`): **Fists**, **Claws**, **Blade**, **Hammerfist**, **Whipfist**, **Musclemass**, **Shield**, and **Armor** — each with distinct combo routes, hold-RMB charge moves, and air attacks.
  - Active **Shield Block (`Alt`)** for 90% frontal damage mitigation, Human Shield & charge-to-throw physics, true local hitstop, lightweight 7-bone ragdolls, Critical Mass meter, and **3 distinct Devastators** (**Groundspike Graveyard**, **Tendril Barrage**, **Critical Pain** — cycle with `X`, unleash with `F`).
- **Stealth, Identity, Patsy & Escalation Loop**
  - Grab (`E`) & stealth/combat Consume (`R`) targets to restore biomass and absorb identities, toggle **Disguise (`V`)**, frame nearby **Aegis Division** targets with **Patsy (`T`)**, switch **Thermal / Infected Vision (`G`)**, evade **Viral Detectors**, outmaneuver **Aegis Division Alert & Strike Team** search lockdowns, and reconstruct the 12-node **Memory Web** via live HVT encounters.
- **Living NavMesh Multi-Faction New Manhattan**
  - Physically calibrated daylight New Manhattan street grid (`scenes/manhattan_slice.tscn`) with `ReflectionProbe` + SSR, weathered dark asphalt, Green / Yellow / Red Zone atmospheric shifts, 3-stage destructible Infected Hives & Aegis Bases, and single-ownership dynamic civilian traffic.
  - Autonomous NavMesh-driven AI factions: Civilians, Infected Walkers (Civilian & Hazmat), **wall-climbing Hunter Brawlers**, and tactical **Aegis Division** Troopers / Heavies / Commanders.
- **Hijackable Military Vehicles, Missions & Progression**
  - Hijack (including disguise boarding and 18m Whipfist air-hijack) and pilot **Aegis MBTs**, **Aegis IFVs**, and **Aegis Gunships** (`E` / `H`, with `Ctrl` helicopter descend, ammo gating, pooled ordnance, and 4-stage battle damage).
  - 5 scripted missions culminating in a 3-phase **Apex Strain** boss encounter, 4 world-triggered Side Event beacons, 18 active runtime upgrades (`U`), unified tactical UI theme, and persistent world save/load (`SaveSystem` autoload).
- **6-Bus Adaptive Audio, Automated Verification & Reproducible CC0 Pipeline**
  - Dedicated 6-bus audio architecture (`Master`, `SFX_Player`, `SFX_World`, `Ambience`, `Music`, `UI_Radio`) with dynamic combat music and 40 mastered stereo `.wav` stems.
  - Single-command verification (`bash tools/verify.sh`) covering resource import, full GDScript syntax checking, headless main-scene boot, and **17 automated test suites** (including static IP zero-leak checks).
  - Headless Blender (`bpy`) + Python DSP builders under `tools/remodel_assets/` plus `assets/dropin/` hot-swap support for external Tier-0 high-detail 3D/mocap assets (see [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md)).

---

## Controls

| Action | Input |
| --- | --- |
| Move | `W` `A` `S` `D` |
| Camera Look | Mouse (`Esc` to toggle mouse capture) |
| Sprint / Vertical Wall-Run | `Shift` |
| Jump / Charge Super Jump / Glide | `Space` |
| Light / Heavy Attack (Hold RMB for Charge) | `Left Click` / `Right Click` |
| Active Shield Block | `Alt` |
| Target Lock | `Tab` / `Middle Click` |
| Power Wheel | `Q` |
| Quick Power Slots | `1` `2` `3` `4` `5` |
| Toggle Defense (Shield / Armor) | `C` |
| Unleash Devastator (Critical Mass) | `F` |
| Cycle Devastator (Groundspike / Tendril / Critical Pain) | `X` |
| Grab / Human Shield / Charge Throw | `E` |
| Consume (Stealth / Combat) | `R` |
| Toggle Disguise | `V` |
| Patsy (Frame Target) | `T` |
| Hijack / Board / Exit Vehicle | `E` / `H` |
| Helicopter Descend | `Ctrl` |
| Cycle Vision Mode (Thermal / Infected) | `G` |
| Upgrade Menu | `U` |
| Memory Web | `M` |
| Pause Menu | `P` |
| Debug Telemetry HUD | `F3` |
| Motion-Sickness Comfort Mode | `F4` |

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

To run the full 15-scenario windowed visual capture into `.tmp/frame_*.png` or a single-frame capture:

```bash
godot --path . --windowed --resolution 1280x720 -- --capture-batch=all
```

---

## Architecture

Blacklight follows a strict decoupled Godot architecture (detailed in [AGENTS.md](AGENTS.md)):

- **Static Node-Based State Machine**: Player locomotion and combat states live in `scripts/player/states/*.gd` (statically wired into `scenes/player.tscn`) rather than a monolithic character controller.
- **Global EventBus & Autoloads**: Cross-system signals and persistence route through Autoloads `EventBus` (`scripts/core/event_bus.gd`), `GameState` (`scripts/core/game_state.gd`), and `SaveSystem` (`scripts/core/save_manager.gd`).
- **Data-Driven Resources**: Movement curves, powers, entity stats, missions, upgrades, memory dossiers, and districts are stored as `.tres` resources under `resources/`.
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
├── assets/          # CC0/MIT 3D models, PBR textures, HDRIs, audio, dropin slot & licenses
├── docs/            # Vision, parity audit, art bible, drop-in guide, Godot pitfalls & specs
├── resources/       # Data-driven .tres configs (powers, entities, missions, upgrades, memory_web)
├── scenes/          # Main New Manhattan slice, entities, vehicles, UI & VFX scenes
├── scripts/         # Core EventBus/FSM, player, combat, stealth, AI, vehicles, world & UI scripts
├── shaders/         # Custom Manhattan daylight, parallax facade, smog, biomass & VFX shaders
├── tests/           # Headless test runner + 17 automated test suites
└── tools/           # verify.sh, CC0 fetcher, and headless Blender/Python asset builders
```

---

## Documentation

- [docs/README.md](docs/README.md) — Documentation hub, cross-session reading router & SSOT governance
- [docs/00_VISION_AND_SCOPE.md](docs/00_VISION_AND_SCOPE.md) — Product vision, vertical slice scope, IP-sanitized naming & L0–L3 rubric
- [docs/01_PARITY_AUDIT_AND_ROADMAP.md](docs/01_PARITY_AUDIT_AND_ROADMAP.md) — Evidence-backed Wave 1–6 parity audit & P0–P4 roadmap
- [docs/ART_BIBLE.md](docs/ART_BIBLE.md) — Full-system AAA visual direction, physical rendering calibration & blacklist
- [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md) — High-detail external 3D/mocap/audio asset manifest & `assets/dropin/` contracts
- [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md) — Godot 4.8 shader, skeleton, export, VFX & performance notes
- [assets/LICENSES.md](assets/LICENSES.md) — Complete third-party & remodeled asset provenance
- [CONTRIBUTING.md](CONTRIBUTING.md) — Contribution guidelines & PR checklist

---

## Licensing & Asset Provenance

- **Source Code** (`scripts/`, `shaders/`, `scenes/`, `resources/`, `tests/`, `tools/`): Licensed under the **[MIT License](LICENSE)**.
- **Project-Authored Assets** (custom biomass weapons, modular NYC buildings, procedural vehicles, procedural textures, DSP audio): Released under **CC0 1.0 Universal (Public Domain)**.
- **Third-Party Assets** (Poly Haven, Blender Foundation base meshes, Quaternius UAL, AmbientCG, OpenGameArt, Three.js sample model): Verified **CC0 1.0** or **MIT** — see [assets/LICENSES.md](assets/LICENSES.md) for full attribution and source links.

---

## Disclaimer

**Blacklight** is an independent, non-commercial, open-source fan project and technical study built from scratch in Godot 4.8 using original code and CC0/MIT assets. It is **not affiliated with, endorsed by, or sponsored by Activision Publishing, Inc. or Radical Entertainment**. *Prototype* and related names are trademarks of their respective owners.
