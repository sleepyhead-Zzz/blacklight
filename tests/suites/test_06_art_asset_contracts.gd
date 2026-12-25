extends TestSuiteBase

## Comprehensive Headless Art & Asset Contract Suite (WS1–WS5).
## Validates ALL remodeled GLBs across hero, weapons, animations, characters, vehicles,
## buildings, and props, plus HDRIs, 53-bone DEF-* rigs, zero idle emission, exact
## vehicle articulation hierarchies, zero baked colliders, and CraterDecal cull_mask=2.

const EXPECTED_UAL_BONE_COUNT: int = 53
const CORE_DEF_BONES: PackedStringArray = [
	"root",
	"DEF-hips",
	"DEF-spine.001",
	"DEF-spine.002",
	"DEF-spine.003",
	"DEF-neck",
	"DEF-head",
	"DEF-upper_arm.L",
	"DEF-forearm.L",
	"DEF-hand.L",
	"DEF-upper_arm.R",
	"DEF-forearm.R",
	"DEF-hand.R",
	"DEF-thigh.L",
	"DEF-shin.L",
	"DEF-foot.L",
	"DEF-thigh.R",
	"DEF-shin.R",
	"DEF-foot.R",
]


func suite_name() -> String:
	return "test_06_art_asset_contracts"


func run_suite() -> void:
	_test_hero_and_rigged_characters_contract()
	_test_animations_and_weapons_contract()
	_test_vehicles_articulation_and_collider_free_contract()
	_test_buildings_and_props_collider_free_contract()
	_test_hdris_pbr_and_crater_decal_contract()


func _has_non_zero_emission(node: Node) -> bool:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.material_override is BaseMaterial3D:
			var bm_ov: BaseMaterial3D = mi.material_override as BaseMaterial3D
			if bm_ov.emission_enabled and bm_ov.emission_energy_multiplier > 0.001:
				var e_col: Color = bm_ov.emission
				if maxf(maxf(e_col.r, e_col.g), e_col.b) > 0.001:
					return true
		if mi.mesh != null:
			for si: int in range(mi.mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(si)
				if mat is BaseMaterial3D:
					var bm: BaseMaterial3D = mat as BaseMaterial3D
					if bm.emission_enabled and bm.emission_energy_multiplier > 0.001:
						var ec: Color = bm.emission
						if maxf(maxf(ec.r, ec.g), ec.b) > 0.001:
							return true
	for child: Node in node.get_children():
		if _has_non_zero_emission(child):
			return true
	return false


func _collect_node_names(node: Node, out_set: Dictionary) -> void:
	out_set[String(node.name)] = true
	for child: Node in node.get_children():
		_collect_node_names(child, out_set)


func _check_ual_skeleton(root: Node) -> Dictionary:
	var skel: Skeleton3D = find_first_by_type(root, Skeleton3D) as Skeleton3D
	if skel == null:
		return {"ok": false, "reason": "missing_skeleton"}
	var bcount: int = skel.get_bone_count()
	if bcount != EXPECTED_UAL_BONE_COUNT:
		return {"ok": false, "reason": "bone_count=%d" % bcount}
	for req: String in CORE_DEF_BONES:
		if skel.find_bone(req) == -1:
			return {"ok": false, "reason": "missing_bone:%s" % req}
	return {"ok": true, "reason": "53_DEF"}


func _test_hero_and_rigged_characters_contract() -> void:
	var rigged_paths: PackedStringArray = [
		"res://assets/remodeled/hero/alex_mercer.glb",
		"res://assets/remodeled/characters/blackwatch/blackwatch_trooper.glb",
		"res://assets/remodeled/characters/blackwatch/blackwatch_commander.glb",
		"res://assets/remodeled/characters/blackwatch/blackwatch_heavy.glb",
		"res://assets/remodeled/characters/hunter/hunter_brawler.glb",
		"res://assets/remodeled/characters/walker/walker_civilian.glb",
		"res://assets/remodeled/characters/walker/walker_hazmat.glb",
		"res://assets/remodeled/characters/civilian/civilian_m1.glb",
		"res://assets/remodeled/characters/civilian/civilian_m2.glb",
		"res://assets/remodeled/characters/civilian/civilian_f1.glb",
		"res://assets/remodeled/characters/civilian/civilian_f2.glb",
	]
	var all_ok: bool = true
	var detail: String = ""
	for rp: String in rigged_paths:
		if not ResourceLoader.exists(rp):
			all_ok = false
			detail = "missing:%s" % rp
			break
		var packed: PackedScene = ResourceLoader.load(rp) as PackedScene
		if packed == null:
			all_ok = false
			detail = "load_failed:%s" % rp
			break
		var inst: Node = packed.instantiate()
		if inst == null:
			all_ok = false
			detail = "inst_failed:%s" % rp
			break
		var skel_chk: Dictionary = _check_ual_skeleton(inst)
		var has_col: bool = subtree_has_collider(inst)
		var has_em: bool = _has_non_zero_emission(inst)
		inst.free()
		if not bool(skel_chk["ok"]) or has_col or has_em:
			all_ok = false
			detail = "%s skel=%s col=%s em=%s" % [rp.get_file(), String(skel_chk["reason"]), str(has_col), str(has_em)]
			break
	assert_true(
		all_ok,
		"ArtContract: alex_mercer.glb + all 10 rigged NPCs load with 53 DEF-* bones, 0 colliders, 0.0 idle emission",
		detail
	)

	# Also verify Blackwatch rifle weapon prop loads collider-free and non-emissive.
	var rifle_path: String = "res://assets/remodeled/characters/blackwatch/blackwatch_rifle.glb"
	var rifle_ok: bool = false
	if ResourceLoader.exists(rifle_path):
		var rpack: PackedScene = ResourceLoader.load(rifle_path) as PackedScene
		if rpack != null:
			var rinst: Node = rpack.instantiate()
			if rinst != null:
				rifle_ok = not subtree_has_collider(rinst) and not _has_non_zero_emission(rinst)
				rinst.free()
	assert_true(rifle_ok, "ArtContract: blackwatch_rifle.glb loads cleanly with 0 colliders and 0.0 emission")


func _test_animations_and_weapons_contract() -> void:
	var anim_path: String = "res://assets/remodeled/animations/prototype_actions.glb"
	var anim_ok: bool = false
	var anim_detail: String = "missing"
	if ResourceLoader.exists(anim_path):
		var apack: PackedScene = ResourceLoader.load(anim_path) as PackedScene
		if apack != null:
			var ainst: Node = apack.instantiate()
			if ainst != null:
				var ap: AnimationPlayer = find_first_by_type(ainst, AnimationPlayer) as AnimationPlayer
				var skel_chk: Dictionary = _check_ual_skeleton(ainst)
				var anim_list: PackedStringArray = ap.get_animation_list() if ap != null else PackedStringArray()
				var clip_count: int = 0
				for nm: String in anim_list:
					if nm.to_upper() != "RESET":
						clip_count += 1
				anim_ok = bool(skel_chk["ok"]) and clip_count >= 18 and not subtree_has_collider(ainst)
				anim_detail = "skel=%s clips=%d" % [String(skel_chk["reason"]), clip_count]
				ainst.free()
	assert_true(anim_ok, "ArtContract: prototype_actions.glb exposes 53 DEF-* bones and >= 18 Prototype clips", anim_detail)

	var weapon_paths: PackedStringArray = [
		"res://assets/remodeled/weapons/claws_l.glb",
		"res://assets/remodeled/weapons/claws_r.glb",
		"res://assets/remodeled/weapons/blade_r.glb",
		"res://assets/remodeled/weapons/hammerfist_l.glb",
		"res://assets/remodeled/weapons/hammerfist_r.glb",
		"res://assets/remodeled/weapons/whipfist_arm.glb",
		"res://assets/remodeled/weapons/whipfist_segment.glb",
		"res://assets/remodeled/weapons/shield_l.glb",
		"res://assets/remodeled/weapons/armor_carapace.glb",
		"res://assets/remodeled/weapons/groundspike_cluster.glb",
	]
	var wpns_ok: bool = true
	var w_detail: String = ""
	for wp: String in weapon_paths:
		if not ResourceLoader.exists(wp):
			wpns_ok = false
			w_detail = "missing:%s" % wp
			break
		var wpack: PackedScene = ResourceLoader.load(wp) as PackedScene
		var winst: Node = wpack.instantiate() if wpack != null else null
		if winst == null:
			wpns_ok = false
			w_detail = "inst_failed:%s" % wp
			break
		var has_col: bool = subtree_has_collider(winst)
		var has_em: bool = _has_non_zero_emission(winst)
		winst.free()
		if has_col or has_em:
			wpns_ok = false
			w_detail = "%s col=%s em=%s" % [wp.get_file(), str(has_col), str(has_em)]
			break
	assert_true(wpns_ok, "ArtContract: All 10 remodeled biomass weapon/armor/spike GLBs load with 0 colliders and 0.0 idle emission", w_detail)


func _test_vehicles_articulation_and_collider_free_contract() -> void:
	var vehicle_specs: Array[Dictionary] = [
		{"path": "res://assets/remodeled/vehicles/nyc_taxi.glb", "nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]},
		{"path": "res://assets/remodeled/vehicles/nyc_sedan.glb", "nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]},
		{"path": "res://assets/remodeled/vehicles/nyc_suv.glb", "nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]},
		{"path": "res://assets/remodeled/vehicles/nyc_van.glb", "nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]},
		{"path": "res://assets/remodeled/vehicles/nypd_cruiser.glb", "nodes": ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]},
		{"path": "res://assets/remodeled/vehicles/blackwatch_apc.glb", "nodes": ["Wheel_FL1", "Wheel_FR1", "Wheel_RL2", "Wheel_RR2", "TurretYaw", "GunPitch", "MuzzlePoint", "HijackSocket"]},
		{"path": "res://assets/remodeled/vehicles/blackwatch_tank.glb", "nodes": ["TurretYaw", "GunPitch", "BarrelMuzzle", "HijackSocket"]},
		{"path": "res://assets/remodeled/vehicles/blackwatch_heli.glb", "nodes": ["MainRotor", "TailRotor", "GunPitch", "MuzzlePoint", "HijackSocket"]},
	]
	var all_ok: bool = true
	var detail: String = ""
	for spec: Dictionary in vehicle_specs:
		var vp: String = String(spec["path"])
		if not ResourceLoader.exists(vp):
			all_ok = false
			detail = "missing:%s" % vp
			break
		var vpack: PackedScene = ResourceLoader.load(vp) as PackedScene
		var vinst: Node = vpack.instantiate() if vpack != null else null
		if vinst == null:
			all_ok = false
			detail = "inst_failed:%s" % vp
			break
		var has_col: bool = subtree_has_collider(vinst)
		var names: Dictionary = {}
		_collect_node_names(vinst, names)
		vinst.free()
		if has_col:
			all_ok = false
			detail = "collider_in:%s" % vp.get_file()
			break
		var req_nodes: Array = spec["nodes"] as Array
		for rn_v: Variant in req_nodes:
			var rn: String = String(rn_v)
			if not names.has(rn):
				all_ok = false
				detail = "%s missing node %s" % [vp.get_file(), rn]
				break
		if not all_ok:
			break
	assert_true(
		all_ok,
		"ArtContract: All 8 remodeled vehicles load collider-free with exact Wheel/Turret/Rotor/HijackSocket hierarchies",
		detail
	)


func _test_buildings_and_props_collider_free_contract() -> void:
	var env_paths: PackedStringArray = [
		"res://assets/remodeled/buildings/nyc_bldg_brownstone.glb",
		"res://assets/remodeled/buildings/nyc_bldg_midtown_office.glb",
		"res://assets/remodeled/buildings/nyc_bldg_artdeco_tower.glb",
		"res://assets/remodeled/buildings/nyc_bldg_industrial_loft.glb",
		"res://assets/remodeled/props/nyc_tree_01.glb",
		"res://assets/remodeled/props/nyc_tree_02.glb",
		"res://assets/remodeled/props/nyc_water_tower.glb",
		"res://assets/remodeled/props/nyc_fire_escape.glb",
		"res://assets/remodeled/props/nyc_rooftop_hvac.glb",
		"res://assets/remodeled/props/nyc_street_railing.glb",
		"res://assets/remodeled/props/nyc_street_lamp.glb",
		"res://assets/remodeled/props/nyc_traffic_light.glb",
		"res://assets/remodeled/props/nyc_hydrant.glb",
		"res://assets/remodeled/props/nyc_dumpster.glb",
		"res://assets/remodeled/props/nyc_throwable_crate.glb",
		"res://assets/remodeled/props/hive_wall_growth.glb",
		"res://assets/remodeled/props/hive_core_spire.glb",
		"res://assets/remodeled/props/biomass_ground_patch.glb",
		"res://assets/remodeled/props/checkpoint_barricade.glb",
		"res://assets/remodeled/props/checkpoint_sandbags.glb",
		"res://assets/remodeled/props/checkpoint_watchtower.glb",
		"res://assets/remodeled/props/viral_detector_arch.glb",
	]
	var all_ok: bool = true
	var detail: String = ""
	for ep: String in env_paths:
		if not ResourceLoader.exists(ep):
			all_ok = false
			detail = "missing:%s" % ep
			break
		var epack: PackedScene = ResourceLoader.load(ep) as PackedScene
		var einst: Node = epack.instantiate() if epack != null else null
		if einst == null:
			all_ok = false
			detail = "inst_failed:%s" % ep
			break
		var has_col: bool = subtree_has_collider(einst)
		einst.free()
		if has_col:
			all_ok = false
			detail = "collider_in:%s" % ep.get_file()
			break
	assert_true(
		all_ok,
		"ArtContract: All 4 modular NYC buildings and 18 remodeled props load cleanly with 0 baked colliders",
		detail
	)


func _test_hdris_pbr_and_crater_decal_contract() -> void:
	var hdri_overcast: Texture2D = ResourceLoader.load("res://assets/hdri/manhattan_overcast.hdr") as Texture2D
	var hdri_smog: Texture2D = ResourceLoader.load("res://assets/hdri/manhattan_infected_smog.hdr") as Texture2D
	assert_true(
		hdri_overcast != null and hdri_smog != null,
		"ArtContract: manhattan_overcast.hdr and manhattan_infected_smog.hdr load cleanly as Texture2D",
		"overcast=%s smog=%s" % [str(hdri_overcast != null), str(hdri_smog != null)]
	)

	# Verify CraterDecal in LandingShockwave & Devastator & Explosion VFX stays strictly ground-masked (cull_mask == 2).
	var decal_scenes: Array[Dictionary] = [
		{"path": "res://scenes/vfx/landing_shockwave.tscn", "node": "CraterDecal"},
		{"path": "res://scenes/vfx/devastator_groundspike_vfx.tscn", "node": "DevastatorCrater"},
		{"path": "res://scenes/vfx/vehicle_explosion_vfx.tscn", "node": "ScorchDecal"},
	]
	var decals_ok: bool = true
	var d_detail: String = ""
	for ds: Dictionary in decal_scenes:
		var sp: String = String(ds["path"])
		var dp: PackedScene = ResourceLoader.load(sp) as PackedScene
		var di: Node = dp.instantiate() if dp != null else null
		if di == null:
			decals_ok = false
			d_detail = "inst_failed:%s" % sp
			break
		var dec: Decal = di.get_node_or_null(String(ds["node"])) as Decal
		var ok_mask: bool = dec != null and dec.cull_mask == 2
		di.free()
		if not ok_mask:
			decals_ok = false
			d_detail = "bad_cull_mask:%s" % sp
			break
	assert_true(
		decals_ok,
		"ArtContract: CraterDecal, DevastatorCrater, and ScorchDecal all enforce ground-only cull_mask == 2",
		d_detail
	)
