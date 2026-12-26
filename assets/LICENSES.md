# Third-Party & Remodeled Asset Licenses

> **Repository Licensing Summary**: Project source code is licensed under the **[MIT License](../LICENSE)**, project-authored assets under `assets/` are dedicated to the public domain under **CC0 1.0 Universal**, and all bundled third-party assets are verified **CC0 1.0 Universal** or **MIT** as listed below.

All external and remodeled assets bundled under `assets/` are verified **CC0 1.0 Universal (Public Domain)** or permissive open-source (**MIT**) for commercial and non-commercial use. All raw upstream `.blend`/`.zip` source archives are cached strictly outside `res://assets/` during generation (`.tmp/cc0_cache/`), with final Godot-ready `.glb`, `.hdr`, `.png`, and `.wav` deliverables built reproducibly via `tools/remodel_assets/*.py`.

---

## 1. Poly Haven (CC0 1.0 Universal — Public Domain)
Source: https://polyhaven.com/ (via `https://api.polyhaven.com/`)

- **HDRI Environments (`assets/hdri/`)**:
  - `manhattan_dusk.hdr` — `modern_evening_street` (2K HDR, Slice 1.5)
  - `manhattan_daylight.hdr` — `kloofendal_28d_misty_puresky` (2K HDR, Slice 1.6)
  - `manhattan_overcast.hdr` — `kloofendal_overcast_puresky` (2K HDR, Green/Yellow zone overcast NYC)
  - `manhattan_infected_smog.hdr` — `wasteland_clouds_puresky` (2K HDR, Red Zone polluted ochre smog)
- **PBR Texture Sets (1K, `assets/textures/pbr/`)**:
  - Baseline sets: `asphalt` (`asphalt_02`), `sidewalk` (`concrete_pavement_02`), `concrete` (`concrete_panels`), `leather` (`brown_leather`), `day_asphalt` (`clean_asphalt`), `nyc_brick` (`brick_wall_005`)
  - Remodeled NYC & Biomass PBR composites (`asphalt_nyc_*`, `sidewalk_nyc_*`, `rooftop_tar_*`, `facade_brick_nyc_*`, `facade_limestone_nyc_*`, `facade_curtainwall_nyc_*`, `biomass_tissue_*`) and packed character/vehicle/prop PBR maps derived from: `asphalt_04`, `concrete_pavement_02`, `brick_wall_005`, `concrete_wall_008`, `gravel_road`, `fabric_leather_01`, `denim_fabric`, `fabric_pattern_05`, `metal_plate_02`, `rusty_metal_02`, `rusty_painted_metal`, `painted_metal_shutter`, `corrugated_iron_02`, `bark_platanus`, `brown_mud_02`.
- **3D Street & Environment Props (`assets/models/props/` & remodeled in `assets/remodeled/{props,characters}/`)**:
  - Baseline 1K glTF props: `concrete_road_barrier`, `concrete_road_barrier_02`, `covered_car`, `fire_hydrant`, `flood_lights`, `metal_trash_can`, `old_military_crate`, `Barrel_01`
  - Remodeled CC0 bases: `tree_small_02` (`nyc_tree_01.glb`), `island_tree_01` (`nyc_tree_02.glb`), `modular_fire_escape` (`nyc_fire_escape.glb`), `exterior_aircon_unit` & `modular_airduct_circular_01` (`nyc_rooftop_hvac.glb`), `street_lamp_01` (`nyc_street_lamp.glb`), `fire_hydrant` (`nyc_hydrant.glb`), `old_military_crate` (`nyc_throwable_crate.glb`), `boulder_01` (`hive_wall_growth.glb`, `hive_core_spire.glb`), `concrete_road_barrier` (`checkpoint_barricade.glb`), `cement_bag` (`checkpoint_sandbags.glb`), `flood_lights` (`checkpoint_watchtower.glb`), `bolt_action_rifle_7_62` (`aegis_rifle.glb`).

---

## 2. Blender Foundation Official Human Base Meshes (CC0 1.0 Universal)
Source: https://projects.blender.org/blender/blender-assets (`ready/online/base_meshes/`)

- `human_base_meshes__body-realistic-male.blend` & `human_base_meshes__realistic.blend`:
  - Remodeled into `assets/remodeled/hero/subject_zero.glb` (`tools/remodel_assets/build_hero.py`)
  - Remodeled into `assets/remodeled/characters/aegis/{aegis_trooper,aegis_commander,aegis_heavy}.glb`, `hunter/hunter_brawler.glb`, `walker/walker_civilian.glb`, `civilian/{civilian_m1,civilian_m2}.glb` (`tools/remodel_assets/build_characters.py`)
- `human_base_meshes__body-realistic-female.blend`:
  - Remodeled into `assets/remodeled/characters/civilian/{civilian_f1,civilian_f2}.glb` (`tools/remodel_assets/build_characters.py`)

---

## 3. Quaternius Universal Animation Library (CC0 1.0 Universal)
Source: https://quaternius.com/ (local license copy at `assets/dropin/animations/LICENSE_UAL_CC0.txt`)

- `assets/dropin/animations/AnimationLibrary_Godot_Standard.gltf` + `.bin` — 53-joint `DEF-*` humanoid armature and 46 standard locomotion/combat/interaction animations.
- Shared 53-joint `DEF-*` armature used as the unified skeleton for `subject_zero.glb`, all 10 rigged NPCs under `assets/remodeled/characters/`, and the 18 custom Blacklight action clips in `assets/remodeled/animations/zero_actions.glb` (`tools/remodel_assets/build_animations.py`).

---

## 4. AmbientCG (CC0 1.0 Universal — Public Domain)
Source: https://ambientcg.com/

- `Ground093A` — Organic striated biomass/muscle displacement and normal/roughness base for `hunter_brawler.glb`, `walker_*`, `biomass_tissue_*`, and Red Zone Hive props.
- `Asphalt031`, `Concrete048`, `Bricks097` — Weathered NYC street, sidewalk, limestone, and Manhattan brick PBR composites for `assets/textures/pbr/*_nyc_*.png` and `assets/remodeled/buildings/*.glb`.

---

## 5. OpenGameArt (CC0 1.0 Universal — Public Domain)
Source: https://opengameart.org/

- **3D Base Models (Remodeled via `build_characters.py`)**:
  - `hazmat-zombie` (`hazmat.blend`, https://opengameart.org/content/hazmat-zombie) → `assets/remodeled/characters/walker/walker_hazmat.glb`
- **Audio Stems (40 Mastered 44.1kHz Stereo `.wav` Files in `assets/audio/{sfx,ambience}/` via `tools/remodel_assets/build_audio.py`)**:
  - `explosion-0` (https://opengameart.org/content/explosion-0)
  - `synthesized-explosion` (https://opengameart.org/content/synthesized-explosion)
  - `muffled-distant-explosion` (https://opengameart.org/content/muffled-distant-explosion)
  - `gunshot-sounds` (https://opengameart.org/content/gunshot-sounds)
  - `storm-siren` (https://opengameart.org/content/storm-siren)
  - `helicopter-sounds` (https://opengameart.org/content/helicopter-sounds)
  - `zombie-pain` (https://opengameart.org/content/zombie-pain)
  - `monster-sound-effects-2` (https://opengameart.org/content/monster-sound-effects-2)
  - `crash-collision` (https://opengameart.org/content/crash-collision)
  - `wind` (https://opengameart.org/content/wind)

---

## 6. Three.js Sample Models (MIT License)
Source: https://github.com/mrdoob/three.js

- `assets/characters/protagonist_base.glb` — `examples/models/gltf/Soldier.glb` (legacy Slice 1.1–1.6 fallback rig).

---

## 7. Project-Authored & Procedurally Generated Assets (CC0 1.0 Universal — Project-Owned)
- **Procedurally Generated Vehicles & Aegis Military Hardware (`tools/remodel_assets/build_vehicles.py`)**:
  - `assets/remodeled/vehicles/{nyc_taxi,nyc_sedan,nyc_suv,nyc_van,nypd_cruiser,aegis_apc,aegis_tank,aegis_heli}.glb` — Original procedural CC0 geometry generated directly via headless Blender `bmesh` (with Poly Haven CC0 PBR surface maps `metal_plate_02`, `rusty_metal_02`, `rusty_painted_metal`, `painted_metal_shutter`; no OpenGameArt vehicle meshes are bundled).
- **Biomass Weapons, Armor, Modular NYC Buildings & Additional Street/Checkpoint Props**:
  - `assets/remodeled/weapons/{claws_l,claws_r,blade_r,hammerfist_l,hammerfist_r,whipfist_arm,whipfist_segment,shield_l,armor_carapace,groundspike_cluster}.glb` (`tools/remodel_assets/build_weapons.py`)
  - `assets/remodeled/buildings/{nyc_bldg_brownstone,nyc_bldg_midtown_office,nyc_bldg_artdeco_tower,nyc_bldg_industrial_loft}.glb` (`tools/remodel_assets/build_buildings.py`)
  - `assets/remodeled/props/{nyc_water_tower,nyc_street_railing,nyc_traffic_light,nyc_dumpster,biomass_ground_patch,viral_detector_arch}.glb` (`tools/remodel_assets/build_env_props.py`)
- **Bespoke & Soft-Feathered VFX Textures (`assets/textures/custom/`)**:
  - `crater_raw.png`, `crater_decal_albedo.png`, `crater_decal_normal.png`, `billboard_quarantine_01.png`, `billboard_quarantine_02.png`, `office_interior_atlas.png`
  - `vfx_smoke_puff.png`, `vfx_dust_cloud.png`, `vfx_fire_puff.png`, `vfx_slash_arc.png`, `vfx_blood_mist.png`, `vfx_chitin_fleck.png`, `vfx_muzzle_flash.png`
- **Detailed per-workstream provenance**: See `LICENSE_NOTES.md` inside `assets/remodeled/{hero,weapons,animations,characters,vehicles,buildings,props}/` and `assets/audio/`.
