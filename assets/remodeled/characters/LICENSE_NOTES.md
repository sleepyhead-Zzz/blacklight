# Remodeled Character & Weapon Assets — CC0 License & Provenance Notes (`assets/remodeled/characters/`)

All 11 character and weapon `.glb` assets in this directory are freshly remodeled, retextured, and rigged via `tools/remodel_assets/build_characters.py` (headless Blender 5.3.1 `bpy`) strictly from verified **CC0 1.0 Universal (Public Domain)** upstream sources. All PBR textures are packed inside each `.glb`; raw `.blend`/`.zip` source archives are cached strictly outside `res://assets/` in `.tmp/cc0_cache/ws2/`.

## Rigging & Animation Compatibility
- **Skeleton**: All 10 rigged characters (`blackwatch_trooper`, `blackwatch_commander`, `blackwatch_heavy`, `hunter_brawler`, `walker_civilian`, `walker_hazmat`, `civilian_m1`, `civilian_m2`, `civilian_f1`, `civilian_f2`) are bound in canonical T-pose to the exact **53-joint `DEF-*` armature** from `assets/dropin/animations/AnimationLibrary_Godot_Standard.gltf` (Quaternius Universal Animation Library, CC0 1.0).
- **Scale Convention**: Local bone rest transforms are preserved 1:1 with `AnimationLibrary_Godot_Standard.gltf`; per-character world height is achieved via uniform scale on the `Rig` root node (`Y_min = 0.0` grounded, facing `+Z` in glTF / Godot matching the UAL library).
- **Weapon Prop (`blackwatch_rifle.glb`)**: Non-rigged prop; pistol grip centered at origin `(0, 0, 0)` for `BoneAttachment3D` onto `DEF-hand.R`, barrel pointing forward along `-Z` in Godot (`~0.84m` overall carbine length).
- **ART_BIBLE.md Compliance**: Strictly zero collision nodes (`-col` / `StaticBody3D` / `CollisionShape3D`), strictly zero emissive factors or emissive maps (`emissiveFactor = [0, 0, 0]`), desaturated 2009 overcast Manhattan & Blackwatch palette.

## Upstream CC0 1.0 Sources

### 1. Blender Foundation Official Human Base Meshes (CC0 1.0 Universal)
- **Repository**: https://projects.blender.org/blender/blender-assets (`ready/online/base_meshes/`)
- **Files Used**:
  - `human_base_meshes__body-realistic-male.blend` — Base anatomy for `blackwatch_trooper.glb`, `blackwatch_commander.glb`, `blackwatch_heavy.glb`, `hunter_brawler.glb`, `walker_civilian.glb`, `civilian_m1.glb`, `civilian_m2.glb`
  - `human_base_meshes__body-realistic-female.blend` — Base anatomy for `civilian_f1.glb`, `civilian_f2.glb`
- **License**: CC0 1.0 Universal (Public Domain)

### 2. OpenGameArt — Hazmat Zombie (CC0 1.0 Universal)
- **Source**: https://opengameart.org/content/hazmat-zombie (`https://opengameart.org/sites/default/files/hazmat.blend`)
- **Derived Asset**: `walker/walker_hazmat.glb` (subdivided, grime/weathering regraded, SCBA tank/hose & visor/lesion remodeled, re-posed and rigged to canonical 53-joint `DEF-*` UAL armature)
- **License**: CC0 1.0 Universal (Public Domain)

### 3. Poly Haven 3D Model & PBR Textures (CC0 1.0 Universal)
- **Source**: https://polyhaven.com/ (via `https://api.polyhaven.com/files/<id>`)
- **3D Model**:
  - `bolt_action_rifle_7_62` — Photogrammetry receiver/barrel base remodeled into `blackwatch/blackwatch_rifle.glb` (M4A1 tactical carbine with quad-rail handguard, curved 30-rd magazine, ACOG optic, collapsible crane stock)
- **PBR Texture Sets (1K, color-graded & composited into packed maps)**:
  - `denim_fabric` — Civilian & walker denim jeans
  - `fabric_leather_01` — Blackwatch MOLLE armor, polymer grips, tactical boots, leather jackets
  - `fabric_pattern_05` — Blackwatch ripstop BDU, civilian overcoats/trench coats/sweaters/slacks, walker torn coats
  - `metal_plate_02` & `rusty_metal_02` — Blackwatch gunmetal rifle, helmets, SCBA air tank, headsets
  - `brown_mud_02` — Urban grime, dirt splatters, weathered hazmat & walker distress overlays
- **License**: CC0 1.0 Universal (Public Domain)

### 4. AmbientCG PBR Textures (CC0 1.0 Universal)
- **Source**: https://ambientcg.com/view?id=Ground093A (`Ground093A_1K-JPG.zip`)
- **Derived Assets**: Striated organic flesh, necrotic hide, displacement details, and wet-obsidian dorsal chitin normal/roughness maps for `hunter/hunter_brawler.glb` and viral lesions on `walker/walker_civilian.glb` & `walker/walker_hazmat.glb`.
- **License**: CC0 1.0 Universal (Public Domain)

### 5. Quaternius Universal Animation Library Armature (CC0 1.0 Universal)
- **Local Reference**: `assets/dropin/animations/AnimationLibrary_Godot_Standard.gltf` (`LICENSE_UAL_CC0.txt`)
- **License**: CC0 1.0 Universal (Public Domain)
