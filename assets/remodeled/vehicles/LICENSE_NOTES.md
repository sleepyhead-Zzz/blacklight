# WS3 Vehicle & Military Hardware — CC0 Asset License & Provenance Notes

All vehicle `.glb` assets under `assets/remodeled/vehicles/` are generated reproducibly by `tools/remodel_assets/build_vehicles.py` using headless Blender 5.3 (`bpy`) + Pillow/NumPy PBR compositing, strictly derived from verified **CC0 1.0 Universal (Public Domain)** third-party base sources cached in `.tmp/cc0_cache/ws3/` (excluded from `res://assets/`).

## Verified CC0 1.0 Base Sources

### 1. OpenGameArt — 3D Vehicle Base Archives (CC0 1.0 Universal)
- **Low-Poly Cars Pack (`Car Pack.zip`)**:
  - Page: https://opengameart.org/content/lowpoly-cars
  - Download: `https://opengameart.org/sites/default/files/Car%20Pack.zip`
  - License: CC0 1.0 Public Domain
  - Usage: Base silhouette/proportion reference remodeled into `nyc_taxi.glb`, `nyc_sedan.glb`, `nyc_suv.glb`, `nyc_van.glb`, and `nypd_cruiser.glb` with high-detail sculpted lofts, arched wheel wells, recessed tinted glass, multi-spoke rims, and weathered NYC liveries.
- **Tank (`Tank.blend`)**:
  - Page: https://opengameart.org/content/tank-3
  - Download: `https://opengameart.org/sites/default/files/Tank.blend`
  - License: CC0 1.0 Public Domain
  - Usage: Base armored vehicle reference remodeled into `blackwatch_tank.glb` (M1A2 Abrams silhouette with articulated `TurretYaw`, `GunPitch`, `BarrelMuzzle`, `HijackSocket`) and `blackwatch_apc.glb` (8×8 Stryker LAV/APC with 8 articulated wheels, slat armor, and `TurretYaw -> GunPitch -> MuzzlePoint`).
- **Helicopter (`helicopter_0.zip`)**:
  - Page: https://opengameart.org/content/helicopter-4
  - Download: `https://opengameart.org/sites/default/files/helicopter_0.zip`
  - License: CC0 1.0 Public Domain
  - Usage: Base rotorcraft reference remodeled into `blackwatch_heli.glb` (AH-64D Apache Longbow gunship matching Prototype's attack helicopter silhouette with articulated `MainRotor`, `TailRotor`, `GunPitch`, `HijackSocket`).

### 2. Poly Haven — 1K PBR Texture Sets (CC0 1.0 Universal)
Source API: `https://api.polyhaven.com/files/<id>` (1K Diffuse, `nor_gl`, Rough)
- `metal_plate_02` — Weathered rolled steel micro-grain & panel roughness/normal base for Blackwatch APC, Tank, Apache armor, and tire rubber tread grain.
- `rusty_metal_02` — Edge wear, rust flecking, and lower-rocker urban splash grime masks across all 8 vehicles.
- `rusty_painted_metal` — Painted steel automotive clearcoat/satin normal & roughness micro-variation for NYC street traffic.
- `painted_metal_shutter` — Ribbed metallic normal detail blended into rubber tire treads and armored slats.

## Generated Deliverables & Articulation Contract
All exported `.glb` files conform to Godot 4.8 conventions: `+Y` up, forward along `-Z`, grounded at `Y = 0.0`, zero physics/collision nodes (`-col`), packed PBR textures, and muted Prototype 2009 overcast/gritty materials (`max emissive <= 0.10`, zero body emission).

| Asset | Style | Articulated Sub-Nodes |
| --- | --- | --- |
| `nyc_taxi.glb` | Crown Vic NYC Yellow Cab | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nyc_sedan.glb` | Weathered Dark Slate/Silver Sedan | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nyc_suv.glb` | Dark Charcoal Urban SUV | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nyc_van.glb` | Grimy White NYC Delivery Van | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `nypd_cruiser.glb` | NYPD Patrol Cruiser (Push Bumper + Lightbar) | `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` |
| `blackwatch_apc.glb` | Blackwatch 8×8 Stryker APC | `Wheel_FL1..RR2` (8), `TurretYaw` -> `GunPitch` -> `MuzzlePoint`, `HijackSocket` |
| `blackwatch_tank.glb` | Blackwatch M1A2 Abrams Tank | `TurretYaw` -> `GunPitch` -> `BarrelMuzzle`, `TurretYaw` -> `HijackSocket` |
| `blackwatch_heli.glb` | Blackwatch AH-64D Apache Longbow | `MainRotor`, `TailRotor`, `GunPitch` -> `MuzzlePoint`, `HijackSocket` |
