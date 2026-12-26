# WS3 Vehicle & Military Hardware — CC0 Asset License & Provenance Notes

All 8 vehicle `.glb` assets under `assets/remodeled/vehicles/` are generated reproducibly as **original project-authored procedural CC0 geometry** by `tools/remodel_assets/build_vehicles.py` using headless Blender (`bpy` / `bmesh`) + Pillow/NumPy PBR compositing, textured with verified **CC0 1.0 Universal (Public Domain)** Poly Haven PBR surface maps cached outside `res://assets/` in `.tmp/cc0_cache/ws3/`.

## Provenance & CC0 1.0 Sources

### 1. Project-Authored Procedural Geometry (CC0 1.0 Universal)
- **Generator**: `tools/remodel_assets/build_vehicles.py`
- **Assets**: `nyc_taxi.glb`, `nyc_sedan.glb`, `nyc_suv.glb`, `nyc_van.glb`, `nypd_cruiser.glb`, `aegis_apc.glb`, `aegis_tank.glb`, `aegis_heli.glb`
- **Truthful Attribution Note**: All vehicle meshes are procedurally constructed in-script via Blender `bmesh` (beveled boxes, cones, revolved wheels, and lofted body panels). No third-party OpenGameArt `.blend`/`.zip` mesh geometry is bundled in the exported `.glb` files.

### 2. Poly Haven — 1K PBR Texture Sets (CC0 1.0 Universal)
Source API: `https://api.polyhaven.com/files/<id>` (1K Diffuse, `nor_gl`, Rough)
- `metal_plate_02` — Weathered rolled steel micro-grain & panel roughness/normal base for Aegis IFV, MBT, Gunship armor, and tire rubber tread grain.
- `rusty_metal_02` — Edge wear, rust flecking, and lower-rocker urban splash grime masks across all 8 vehicles.
- `rusty_painted_metal` — Painted steel automotive clearcoat/satin normal & roughness micro-variation for urban street traffic.
- `painted_metal_shutter` — Ribbed metallic normal detail blended into rubber tire treads and armored slats.

## Generated Deliverables & Articulation Contract
All exported `.glb` files conform to Godot 4.8 conventions: `+Y` up, forward along `-Z`, grounded at `Y = 0.0`, zero physics/collision nodes (`-col`), packed PBR textures, and muted overcast gritty materials (`max emissive <= 0.10`, zero body emission).

| Asset | Style | Articulated Sub-Nodes |
| --- | --- | --- |
| `nyc_taxi.glb` | Urban Yellow Cab | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nyc_sedan.glb` | Weathered Dark Slate/Silver Sedan | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nyc_suv.glb` | Dark Charcoal Urban SUV | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nyc_van.glb` | Grimy White Urban Delivery Van | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nypd_cruiser.glb` | Patrol Cruiser (Push Bumper + Lightbar) | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `aegis_apc.glb` | Aegis 8×8 IFV | `Wheel_FL1..RR2` (8), `TurretYaw` -> `GunPitch` -> `MuzzlePoint`, `HijackSocket` |
| `aegis_tank.glb` | Aegis Main Battle Tank (MBT) | `TurretYaw` -> `GunPitch` -> `BarrelMuzzle`, `TurretYaw` -> `HijackSocket` |
| `aegis_heli.glb` | Aegis Attack Gunship | `MainRotor`, `TailRotor`, `GunPitch` -> `MuzzlePoint`, `HijackSocket` |
