# WS4 Manhattan Environment, HDRI, PBR Textures & Props — CC0 License Notes

All assets in `assets/remodeled/props/`, `assets/hdri/manhattan_{overcast,infected_smog}.hdr`,
and the new `assets/textures/pbr/*_{nyc,tar,tissue}_*.png` sets were derived exclusively from
**CC0 1.0 Universal (Public Domain)** sources and remodeled/composited via
`tools/remodel_assets/build_env_props.py` (headless Blender `bpy`, Pillow, NumPy).

## HDRI Environments — Poly Haven (CC0 1.0)
- `assets/hdri/manhattan_overcast.hdr` ← https://polyhaven.com/a/kloofendal_overcast_puresky
- `assets/hdri/manhattan_infected_smog.hdr` ← https://polyhaven.com/a/wasteland_clouds_puresky

## PBR Texture Sources — Poly Haven & AmbientCG (CC0 1.0)
- Poly Haven (`https://polyhaven.com/`): `asphalt_04`, `concrete_pavement_02`, `brick_wall_005`,
  `concrete_wall_008`, `rusty_metal_02`, `corrugated_iron_02`, `metal_plate_02`, `bark_platanus`,
  `brown_mud_02`, `gravel_road`
- AmbientCG (`https://ambientcg.com/`): `Ground093A`, `Asphalt031`, `Concrete048`, `Bricks097`

## 3D Prop Base Meshes — Poly Haven (CC0 1.0)
- `nyc_tree_01.glb` ← `tree_small_02` (https://polyhaven.com/a/tree_small_02)
- `nyc_tree_02.glb` ← `island_tree_01` (https://polyhaven.com/a/island_tree_01)
- `nyc_fire_escape.glb` ← `modular_fire_escape` (https://polyhaven.com/a/modular_fire_escape)
- `nyc_rooftop_hvac.glb` ← `exterior_aircon_unit`, `modular_airduct_circular_01`
- `nyc_street_lamp.glb` ← `street_lamp_01` (https://polyhaven.com/a/street_lamp_01)
- `nyc_hydrant.glb` ← `fire_hydrant` (https://polyhaven.com/a/fire_hydrant)
- `nyc_throwable_crate.glb` ← `old_military_crate` (https://polyhaven.com/a/old_military_crate)
- `hive_wall_growth.glb`, `hive_core_spire.glb` ← `boulder_01` + `Ground093A` sculpted biomass
- `checkpoint_barricade.glb` ← `concrete_road_barrier` (https://polyhaven.com/a/concrete_road_barrier)
- `checkpoint_sandbags.glb` ← `cement_bag` (https://polyhaven.com/a/cement_bag)
- `checkpoint_watchtower.glb` ← `flood_lights` + `corrugated_iron_02` / `rusty_metal_02`
- `nyc_water_tower.glb`, `nyc_street_railing.glb`, `nyc_traffic_light.glb`, `nyc_dumpster.glb`,
  `biomass_ground_patch.glb`, `viral_detector_arch.glb` ← Original headless Blender builds textured
  exclusively with the above CC0 Poly Haven / AmbientCG PBR maps.
