class_name HuntingLodge
extends Node3D
## Enterable wilderness Hunting Lodge with interactive wall-mounted 3-bow rack,
## sleep-to-advance-time cabin bed, cozy flickering stone hearth fire, warm
## time-of-day responsive lanterns, and accurate walk-through Layer-1 colliders.

signal sleep_requested()
signal bow_equipped_from_rack(bow_id: String, bow_name: String)

const LODGE_MODEL_PATH := "res://assets/models/lodge/hunting_lodge.glb"
const BED_MODEL_PATH := "res://assets/models/lodge/lodge_bed.glb"
const BOW_RACK_MODEL_PATH := "res://assets/models/lodge/bow_rack.glb"

const INTERACT_LAYER := 64 # Layer 7: Interactable

const RACK_SLOTS: Array[Dictionary] = [
	{"bow_id": "recurve",  "pos": Vector3(-3.76, 2.28, -0.10)},
	{"bow_id": "longbow",  "pos": Vector3(-3.76, 1.82, -0.10)},
	{"bow_id": "compound", "pos": Vector3(-3.76, 1.36, -0.10)},
]

var next_time_label: String = "Twilight Dusk"

var _equipped_bow_id: String = "recurve"
var _fire_time: float = 0.0
var _lantern_multiplier: float = 1.0

var _hearth_light: OmniLight3D = null
var _interior_lantern_light: OmniLight3D = null
var _porch_lantern_light: OmniLight3D = null
var _porch_bulb_mat: StandardMaterial3D = null
var _interior_bulb_mat: StandardMaterial3D = null

var _slot_entries: Dictionary = {} # bow_id -> {visual: Node3D, area: BowRackSlotInteractable, shape: CollisionShape3D, world_anchor: Node3D}


class BowRackSlotInteractable extends Area3D:
	var bow_id: String = "recurve"
	var lodge: HuntingLodge = null
	var is_available: bool = true

	func _ready() -> void:
		add_to_group("interactable")
		collision_layer = INTERACT_LAYER
		collision_mask = 0
		monitoring = false
		monitorable = is_available

	func get_interact_prompt() -> Dictionary:
		if not is_available:
			return {}
		var bow_data := BowCatalog.get_bow(bow_id)
		return {
			"title": "Equip %s" % str(bow_data.get("display_name", bow_id.capitalize())),
			"stats": BowCatalog.get_stats_dict(bow_id),
		}

	func interact(player: Node) -> void:
		if not is_available or lodge == null:
			return
		lodge._on_rack_slot_interacted(bow_id, player)


class LodgeBedInteractable extends Area3D:
	var lodge: HuntingLodge = null

	func _ready() -> void:
		add_to_group("interactable")
		collision_layer = INTERACT_LAYER
		collision_mask = 0
		monitoring = false
		monitorable = true

	func get_interact_prompt() -> Dictionary:
		var target_time := lodge.next_time_label if lodge != null else "Morning"
		return {
			"title": "Sleep until %s" % target_time,
		}

	func interact(_player: Node) -> void:
		if lodge != null:
			lodge.request_sleep()


func _ready() -> void:
	_build_lodge_structure()
	_build_bed()
	_build_bow_rack_and_slots()
	_build_colliders()
	_build_cozy_lighting_and_hearth()
	sync_equipped_bow(_equipped_bow_id)
	set_lantern_intensity(_lantern_multiplier)


func _process(delta: float) -> void:
	_fire_time += delta
	if _hearth_light != null:
		var flicker := (
			sin(_fire_time * 7.3) * 0.16
			+ sin(_fire_time * 13.7 + 1.1) * 0.09
			+ sin(_fire_time * 22.9 + 2.4) * 0.05
		)
		var base_energy := lerpf(2.35, 3.15, clampf(_lantern_multiplier * 0.65, 0.0, 1.0))
		_hearth_light.light_energy = maxf(1.2, base_energy + flicker * 0.85)
		_hearth_light.position = Vector3(
			sin(_fire_time * 5.1) * 0.025,
			0.95 + sin(_fire_time * 9.4) * 0.02,
			2.75 + cos(_fire_time * 6.3) * 0.015
		)


func set_next_time_label(label: String) -> void:
	next_time_label = label


func set_lantern_intensity(multiplier: float) -> void:
	_lantern_multiplier = clampf(multiplier, 0.2, 2.4)
	if _interior_lantern_light != null:
		_interior_lantern_light.light_energy = 1.65 * _lantern_multiplier
	if _porch_lantern_light != null:
		_porch_lantern_light.light_energy = 1.95 * _lantern_multiplier
	if _interior_bulb_mat != null:
		_interior_bulb_mat.emission_energy_multiplier = 2.0 * _lantern_multiplier
	if _porch_bulb_mat != null:
		_porch_bulb_mat.emission_energy_multiplier = 2.4 * _lantern_multiplier


func sync_equipped_bow(bow_id: String) -> void:
	_equipped_bow_id = bow_id
	for slot_id in _slot_entries.keys():
		var entry: Dictionary = _slot_entries[slot_id]
		var available := (str(slot_id) != bow_id)
		var vis: Node3D = entry["visual"]
		var area: BowRackSlotInteractable = entry["area"]
		var shape: CollisionShape3D = entry["shape"]
		if vis != null:
			vis.visible = available
		if area != null:
			area.is_available = available
			area.monitorable = available
		if shape != null:
			shape.disabled = not available


func request_sleep() -> void:
	sleep_requested.emit()


func _on_rack_slot_interacted(bow_id: String, player: Node) -> void:
	var bow_data := BowCatalog.get_bow(bow_id)
	if player != null and player.has_method("equip_bow"):
		player.call("equip_bow", bow_id)
	sync_equipped_bow(bow_id)

	var sound_pos := global_position
	if _slot_entries.has(bow_id):
		var anchor: Node3D = _slot_entries[bow_id]["world_anchor"]
		if anchor != null:
			sound_pos = anchor.global_position
	if AudioManager:
		AudioManager.play_3d("arrow_nock", sound_pos, -1.5, randf_range(0.94, 1.04), 18.0)

	bow_equipped_from_rack.emit(bow_id, str(bow_data.get("display_name", bow_id.capitalize())))


# ==============================================================================
# 3D Model Instantiation & Procedural Fallbacks
# ==============================================================================

func _build_lodge_structure() -> void:
	var visual_root := Node3D.new()
	visual_root.name = "LodgeStructure"
	add_child(visual_root)

	if ResourceLoader.exists(LODGE_MODEL_PATH):
		var packed := load(LODGE_MODEL_PATH) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			if inst != null:
				visual_root.add_child(inst)
				return

	_build_fallback_lodge_cabin(visual_root)


func _build_bed() -> void:
	var bed_root := Node3D.new()
	bed_root.name = "LodgeBed"
	bed_root.position = Vector3(2.55, 0.36, 1.55)
	add_child(bed_root)

	var loaded := false
	if ResourceLoader.exists(BED_MODEL_PATH):
		var packed := load(BED_MODEL_PATH) as PackedScene
		if packed != null:
			var inst := packed.instantiate() as Node3D
			if inst != null:
				bed_root.add_child(inst)
				var aabb := _compute_local_aabb(inst)
				# Align lengthwise along Z inside right-back corner to match collider (1.6 x 1.2 x 2.3)
				if aabb.size.x > aabb.size.z * 1.15:
					inst.rotation_degrees.y = 90.0
				loaded = true

	if not loaded:
		_build_fallback_bed(bed_root)

	# Layer-7 Sleep Interactable over the cabin bed
	var bed_area := LodgeBedInteractable.new()
	bed_area.name = "BedInteractable"
	bed_area.lodge = self
	bed_area.position = Vector3(2.55, 0.95, 1.55)
	var col := CollisionShape3D.new()
	col.name = "BedInteractShape"
	var box := BoxShape3D.new()
	box.size = Vector3(1.6, 1.2, 2.3)
	col.shape = box
	bed_area.add_child(col)
	add_child(bed_area)


func _build_bow_rack_and_slots() -> void:
	var rack_root := Node3D.new()
	rack_root.name = "WallBowRack"
	rack_root.position = Vector3(-3.92, 1.82, -0.10)
	add_child(rack_root)

	var rack_loaded := false
	if ResourceLoader.exists(BOW_RACK_MODEL_PATH):
		var packed := load(BOW_RACK_MODEL_PATH) as PackedScene
		if packed != null:
			var inst := packed.instantiate() as Node3D
			if inst != null:
				rack_root.add_child(inst)
				var aabb := _compute_local_aabb(inst)
				# Orient backboard flush along left wall (spanning Z) with pegs projecting into +X
				if aabb.size.x > aabb.size.z * 1.25:
					# Wide along X -> rotate +-90 deg so pegs face +X
					var pegs_in_neg_z := absf(aabb.position.z) > absf(aabb.end.z)
					inst.rotation_degrees.y = -90.0 if pegs_in_neg_z else 90.0
				elif absf(aabb.position.x) > absf(aabb.end.x) * 1.2:
					inst.rotation_degrees.y = 180.0
				rack_loaded = true

	if not rack_loaded:
		_build_fallback_bow_rack(rack_root)

	# Spawn 3 horizontal wall-mounted bow slots along interior left wall
	_slot_entries.clear()
	var slots_root := Node3D.new()
	slots_root.name = "BowRackSlots"
	add_child(slots_root)

	for slot_cfg in RACK_SLOTS:
		var bow_id: String = str(slot_cfg["bow_id"])
		var slot_pos: Vector3 = slot_cfg["pos"]

		var slot_node := Node3D.new()
		slot_node.name = "BowSlot_%s" % bow_id
		slot_node.position = slot_pos
		slots_root.add_child(slot_node)

		var bow_visual := _create_rack_bow_visual(bow_id)
		bow_visual.name = "BowVisual_%s" % bow_id
		# Orient bow horizontally along Z (parallel to left wall across both pegs),
		# with limbs curving gracefully upward/outward in clear silhouette.
		bow_visual.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		slot_node.add_child(bow_visual)

		var interact_area := BowRackSlotInteractable.new()
		interact_area.name = "Interact_%s" % bow_id
		interact_area.bow_id = bow_id
		interact_area.lodge = self
		var shape_node := CollisionShape3D.new()
		shape_node.name = "Shape_%s" % bow_id
		var box := BoxShape3D.new()
		box.size = Vector3(0.35, 0.34, 1.35)
		shape_node.shape = box
		interact_area.add_child(shape_node)
		slot_node.add_child(interact_area)

		_slot_entries[bow_id] = {
			"visual": bow_visual,
			"area": interact_area,
			"shape": shape_node,
			"world_anchor": slot_node,
		}


func _create_rack_bow_visual(bow_id: String) -> Node3D:
	var holder := Node3D.new()
	var bow_data := BowCatalog.get_bow(bow_id)
	var model_path: String = str(bow_data.get("model_path", ""))

	var loaded := false
	if not model_path.is_empty() and ResourceLoader.exists(model_path):
		var packed := load(model_path) as PackedScene
		if packed != null:
			var inst := packed.instantiate() as Node3D
			if inst != null:
				holder.add_child(inst)
				loaded = true

	if not loaded:
		_build_fallback_display_bow(holder, bow_id)

	# Subtle taut bowstring on display rack so every bow looks strung and ready
	var str_mesh := CylinderMesh.new()
	str_mesh.top_radius = 0.0022
	str_mesh.bottom_radius = 0.0022
	var str_len := 1.48 if bow_id == "longbow" else (1.06 if bow_id == "compound" else 1.24)
	str_mesh.height = str_len
	str_mesh.radial_segments = 6
	var str_mat := StandardMaterial3D.new()
	str_mat.albedo_color = Color(0.84, 0.80, 0.72) if bow_id != "compound" else Color(0.18, 0.19, 0.20)
	str_mat.roughness = 0.72
	str_mesh.material = str_mat
	var str_mi := MeshInstance3D.new()
	str_mi.name = "DisplayBowstring"
	str_mi.mesh = str_mesh
	str_mi.position = Vector3(0.0, 0.02, 0.14 if bow_id != "compound" else 0.12)
	holder.add_child(str_mi)

	return holder


func _build_colliders() -> void:
	var col_body := StaticBody3D.new()
	col_body.name = "LodgeColliders"
	col_body.collision_layer = 1
	col_body.collision_mask = 0
	col_body.add_to_group("wood")
	add_child(col_body)

	# 1. Solid cabin floor + front porch deck slab (Y = 0.0..0.36m, X = -4.2..+4.2, Z = -5.4..+3.4)
	_add_box_col(col_body, "FloorAndPorchSlab", Vector3(0.0, 0.18, -1.0), Vector3(8.4, 0.36, 8.8))

	# 2. Smooth angled ramp collider for front porch stairs (X = -1.35..+1.35, Z = -5.4..-6.3, Y = 0.0->0.36)
	# Pitch -21.80 deg around X rises smoothly toward +Z so CharacterBody3D glides effortlessly up!
	var ramp_angle := -atan2(0.36, 0.90)
	_add_box_col(
		col_body,
		"PorchStairsRamp",
		Vector3(0.0, 0.1057, -5.8203),
		Vector3(2.70, 0.16, 1.06),
		Vector3(ramp_angle, 0.0, 0.0)
	)

	# 3. Front wall LEFT & RIGHT segments (leaving wide 1.84m center doorway X = -0.92..+0.92 100% open!)
	_add_box_col(col_body, "FrontWallLeft", Vector3(-2.56, 1.905, -3.40), Vector3(3.28, 3.09, 0.28))
	_add_box_col(col_body, "FrontWallRight", Vector3(2.56, 1.905, -3.40), Vector3(3.28, 3.09, 0.28))
	_add_box_col(col_body, "FrontDoorHeader", Vector3(0.0, 3.075, -3.40), Vector3(1.84, 0.75, 0.28))

	# 4. Left, Right, Back exterior log walls
	_add_box_col(col_body, "LeftWall", Vector3(-4.15, 1.905, 0.0), Vector3(0.28, 3.09, 6.80))
	_add_box_col(col_body, "RightWall", Vector3(4.15, 1.905, 0.0), Vector3(0.28, 3.09, 6.80))
	_add_box_col(col_body, "BackWall", Vector3(0.0, 1.905, 3.35), Vector3(8.40, 3.09, 0.28))

	# 5. Stone Hearth block centered at back wall (X = -1.1..+1.1, Z = +2.55..+3.35)
	_add_box_col(col_body, "StoneHearth", Vector3(0.0, 1.98, 2.95), Vector3(2.20, 3.24, 0.80))

	# 6. Gabled roof slopes (peak Y = 5.15m down to eaves Y = 3.25m)
	var roof_pitch := atan2(1.90, 4.65)
	_add_box_col(col_body, "RoofSlopeLeft", Vector3(-2.32, 4.20, -0.95), Vector3(5.10, 0.24, 9.30), Vector3(0.0, 0.0, roof_pitch))
	_add_box_col(col_body, "RoofSlopeRight", Vector3(2.32, 4.20, -0.95), Vector3(5.10, 0.24, 9.30), Vector3(0.0, 0.0, -roof_pitch))

	# 7. Bed solid box collider
	_add_box_col(col_body, "BedSolid", Vector3(2.55, 0.68, 1.55), Vector3(1.42, 0.64, 2.12))

	# 8. Porch side & front-flanking railings (leaving front stairs X = -1.35..+1.35 wide open)
	_add_box_col(col_body, "PorchRailFrontLeft", Vector3(-2.79, 0.82, -5.32), Vector3(2.82, 0.92, 0.18))
	_add_box_col(col_body, "PorchRailFrontRight", Vector3(2.79, 0.82, -5.32), Vector3(2.82, 0.92, 0.18))
	_add_box_col(col_body, "PorchRailSideLeft", Vector3(-4.12, 0.82, -4.38), Vector3(0.18, 0.92, 1.96))
	_add_box_col(col_body, "PorchRailSideRight", Vector3(4.12, 0.82, -4.38), Vector3(0.18, 0.92, 1.96))


func _add_box_col(parent: StaticBody3D, col_name: String, pos: Vector3, box_size: Vector3, rot: Vector3 = Vector3.ZERO) -> void:
	var col := CollisionShape3D.new()
	col.name = col_name
	var box := BoxShape3D.new()
	box.size = box_size
	col.shape = box
	col.position = pos
	col.rotation = rot
	parent.add_child(col)


func _build_cozy_lighting_and_hearth() -> void:
	var lights_root := Node3D.new()
	lights_root.name = "CozyLighting"
	add_child(lights_root)

	# 1. Flickering Hearth Fire OmniLight3D inside firebox (0.0, 0.95, 2.75)
	_hearth_light = OmniLight3D.new()
	_hearth_light.name = "HearthFireLight"
	_hearth_light.position = Vector3(0.0, 0.95, 2.75)
	_hearth_light.light_color = Color(1.0, 0.56, 0.20)
	_hearth_light.light_energy = 2.65
	_hearth_light.omni_range = 9.8
	_hearth_light.omni_attenuation = 1.35
	_hearth_light.shadow_enabled = false
	lights_root.add_child(_hearth_light)

	# Glowing ember bed + soft flame glow inside firebox
	var ember_core := MeshInstance3D.new()
	ember_core.name = "HearthEmberGlow"
	var core_sph := SphereMesh.new()
	core_sph.radius = 0.24
	core_sph.height = 0.22
	var core_mat := StandardMaterial3D.new()
	core_mat.albedo_color = Color(1.0, 0.48, 0.12)
	core_mat.emission_enabled = true
	core_mat.emission = Color(1.0, 0.44, 0.10)
	core_mat.emission_energy_multiplier = 3.2
	core_mat.roughness = 0.8
	core_sph.material = core_mat
	ember_core.mesh = core_sph
	ember_core.position = Vector3(0.0, 0.62, 2.86)
	ember_core.scale = Vector3(1.55, 0.65, 0.95)
	lights_root.add_child(ember_core)

	# Subtle rising glowing ember particles inside firebox
	var embers := GPUParticles3D.new()
	embers.name = "HearthEmbers"
	embers.position = Vector3(0.0, 0.72, 2.84)
	embers.amount = 28
	embers.lifetime = 1.65
	embers.preprocess = 0.8
	embers.visibility_aabb = AABB(Vector3(-0.8, -0.2, -0.8), Vector3(1.6, 2.2, 1.6))

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(0.32, 0.08, 0.18)
	pmat.direction = Vector3(0.0, 1.0, -0.05).normalized()
	pmat.spread = 22.0
	pmat.initial_velocity_min = 0.38
	pmat.initial_velocity_max = 0.92
	pmat.gravity = Vector3(0.0, 0.12, 0.0)
	pmat.scale_min = 0.014
	pmat.scale_max = 0.036
	pmat.color = Color(1.0, 0.64, 0.18, 0.92)
	embers.process_material = pmat

	var quad := QuadMesh.new()
	quad.size = Vector2(0.045, 0.045)
	var draw_mat := StandardMaterial3D.new()
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	draw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	draw_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	draw_mat.albedo_color = Color(1.0, 0.68, 0.24, 0.90)
	quad.material = draw_mat
	embers.draw_pass_1 = quad
	lights_root.add_child(embers)

	# 2. Warm Overhead Interior Lantern Light
	_interior_lantern_light = OmniLight3D.new()
	_interior_lantern_light.name = "InteriorLanternLight"
	_interior_lantern_light.position = Vector3(0.0, 2.95, -0.25)
	_interior_lantern_light.light_color = Color(1.0, 0.79, 0.50)
	_interior_lantern_light.light_energy = 1.65
	_interior_lantern_light.omni_range = 10.5
	_interior_lantern_light.omni_attenuation = 1.2
	_interior_lantern_light.shadow_enabled = false
	lights_root.add_child(_interior_lantern_light)

	_interior_bulb_mat = _spawn_lantern_fixture(lights_root, "InteriorLanternFixture", Vector3(0.0, 3.06, -0.25))

	# 3. Front Porch Lantern Light (1.3, 2.45, -4.6)
	_porch_lantern_light = OmniLight3D.new()
	_porch_lantern_light.name = "PorchLanternLight"
	_porch_lantern_light.position = Vector3(1.3, 2.45, -4.6)
	_porch_lantern_light.light_color = Color(1.0, 0.75, 0.42)
	_porch_lantern_light.light_energy = 1.95
	_porch_lantern_light.omni_range = 11.5
	_porch_lantern_light.omni_attenuation = 1.25
	_porch_lantern_light.shadow_enabled = false
	lights_root.add_child(_porch_lantern_light)

	_porch_bulb_mat = _spawn_lantern_fixture(lights_root, "PorchLanternFixture", Vector3(1.3, 2.54, -4.6))


func _spawn_lantern_fixture(parent: Node3D, fixture_name: String, pos: Vector3) -> StandardMaterial3D:
	var fixture := Node3D.new()
	fixture.name = fixture_name
	fixture.position = pos
	parent.add_child(fixture)

	var iron_mat := StandardMaterial3D.new()
	iron_mat.albedo_color = Color(0.11, 0.11, 0.12)
	iron_mat.metallic = 0.75
	iron_mat.roughness = 0.45

	var cap := MeshInstance3D.new()
	var cap_cyl := CylinderMesh.new()
	cap_cyl.top_radius = 0.04
	cap_cyl.bottom_radius = 0.11
	cap_cyl.height = 0.08
	cap_cyl.material = iron_mat
	cap.mesh = cap_cyl
	cap.position = Vector3(0.0, 0.12, 0.0)
	fixture.add_child(cap)

	var bulb_mat := StandardMaterial3D.new()
	bulb_mat.albedo_color = Color(1.0, 0.86, 0.56)
	bulb_mat.emission_enabled = true
	bulb_mat.emission = Color(1.0, 0.76, 0.38)
	bulb_mat.emission_energy_multiplier = 2.2
	bulb_mat.roughness = 0.25

	var glass := MeshInstance3D.new()
	var glass_cyl := CylinderMesh.new()
	glass_cyl.top_radius = 0.065
	glass_cyl.bottom_radius = 0.055
	glass_cyl.height = 0.16
	glass_cyl.material = bulb_mat
	glass.mesh = glass_cyl
	fixture.add_child(glass)

	return bulb_mat


func _compute_local_aabb(node: Node3D) -> AABB:
	var has_bounds := false
	var combined := AABB()
	var stack: Array = [[node, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var cur: Node = item[0]
		var xf: Transform3D = item[1]
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var aabb := xf * mi.mesh.get_aabb()
				if not has_bounds:
					combined = aabb
					has_bounds = true
				else:
					combined = combined.merge(aabb)
		for c in cur.get_children():
			var next_xf := xf
			if c is Node3D:
				next_xf = xf * (c as Node3D).transform
			stack.append([c, next_xf])
	return combined


# ==============================================================================
# Clean Procedural Fallbacks (used only if GLBs are not yet present)
# ==============================================================================

func _build_fallback_lodge_cabin(parent: Node3D) -> void:
	var log_mat := StandardMaterial3D.new()
	log_mat.albedo_color = Color(0.32, 0.21, 0.13)
	log_mat.roughness = 0.86

	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.20, 0.13, 0.08)
	trim_mat.roughness = 0.88

	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.38, 0.26, 0.16)
	floor_mat.roughness = 0.78

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.34, 0.33, 0.31)
	stone_mat.roughness = 0.92

	var roof_mat := StandardMaterial3D.new()
	roof_mat.albedo_color = Color(0.18, 0.14, 0.11)
	roof_mat.roughness = 0.90

	var rug_mat := StandardMaterial3D.new()
	rug_mat.albedo_color = Color(0.42, 0.18, 0.14)
	rug_mat.roughness = 0.95

	# Stone foundation skirt & wood plank floor + porch deck (Y = 0.0..0.36)
	_add_mesh_box(parent, Vector3(0.0, 0.12, -1.0), Vector3(8.5, 0.24, 8.9), stone_mat)
	_add_mesh_box(parent, Vector3(0.0, 0.30, -1.0), Vector3(8.4, 0.12, 8.8), floor_mat)

	# 3 wide front porch steps (X = -1.35..+1.35, Z = -5.4..-6.3)
	_add_mesh_box(parent, Vector3(0.0, 0.06, -6.15), Vector3(2.70, 0.12, 0.32), floor_mat)
	_add_mesh_box(parent, Vector3(0.0, 0.18, -5.85), Vector3(2.70, 0.12, 0.34), floor_mat)
	_add_mesh_box(parent, Vector3(0.0, 0.30, -5.55), Vector3(2.70, 0.12, 0.34), floor_mat)

	# Exterior walls (Y = 0.36..3.45, height 3.09)
	_add_mesh_box(parent, Vector3(-4.12, 1.905, 0.0), Vector3(0.24, 3.09, 6.80), log_mat)
	_add_mesh_box(parent, Vector3(4.12, 1.905, 0.0), Vector3(0.24, 3.09, 6.80), log_mat)
	_add_mesh_box(parent, Vector3(0.0, 1.905, 3.32), Vector3(8.40, 3.09, 0.24), log_mat)
	_add_mesh_box(parent, Vector3(-2.55, 1.905, -3.38), Vector3(3.30, 3.09, 0.24), log_mat)
	_add_mesh_box(parent, Vector3(2.55, 1.905, -3.38), Vector3(3.30, 3.09, 0.24), log_mat)
	_add_mesh_box(parent, Vector3(0.0, 3.075, -3.38), Vector3(1.84, 0.75, 0.24), log_mat)

	# Door frame trim
	_add_mesh_box(parent, Vector3(-0.92, 1.53, -3.38), Vector3(0.12, 2.34, 0.30), trim_mat)
	_add_mesh_box(parent, Vector3(0.92, 1.53, -3.38), Vector3(0.12, 2.34, 0.30), trim_mat)
	_add_mesh_box(parent, Vector3(0.0, 2.70, -3.38), Vector3(1.96, 0.12, 0.30), trim_mat)

	# Porch columns & railings
	for px in [-4.08, -1.42, 1.42, 4.08]:
		_add_mesh_box(parent, Vector3(px, 1.90, -5.28), Vector3(0.18, 3.08, 0.18), trim_mat)
	_add_mesh_box(parent, Vector3(-2.75, 1.18, -5.28), Vector3(2.70, 0.10, 0.12), trim_mat)
	_add_mesh_box(parent, Vector3(2.75, 1.18, -5.28), Vector3(2.70, 0.10, 0.12), trim_mat)
	_add_mesh_box(parent, Vector3(-4.08, 1.18, -4.34), Vector3(0.12, 0.10, 1.92), trim_mat)
	_add_mesh_box(parent, Vector3(4.08, 1.18, -4.34), Vector3(0.12, 0.10, 1.92), trim_mat)

	# Gabled timber roof
	var roof_pitch := atan2(1.90, 4.65)
	_add_mesh_box(parent, Vector3(-2.32, 4.20, -0.95), Vector3(5.15, 0.22, 9.40), roof_mat, Vector3(0.0, 0.0, roof_pitch))
	_add_mesh_box(parent, Vector3(2.32, 4.20, -0.95), Vector3(5.15, 0.22, 9.40), roof_mat, Vector3(0.0, 0.0, -roof_pitch))
	# Ridge beam
	_add_mesh_box(parent, Vector3(0.0, 5.12, -0.95), Vector3(0.28, 0.28, 9.50), trim_mat)

	# Stone hearth fireplace at back wall (0.0, 0.90, +2.85) with open firebox
	_add_mesh_box(parent, Vector3(-0.78, 1.10, 2.90), Vector3(0.60, 1.48, 0.72), stone_mat)
	_add_mesh_box(parent, Vector3(0.78, 1.10, 2.90), Vector3(0.60, 1.48, 0.72), stone_mat)
	_add_mesh_box(parent, Vector3(0.0, 3.25, 2.95), Vector3(1.80, 3.10, 0.72), stone_mat)
	_add_mesh_box(parent, Vector3(0.0, 1.80, 2.84), Vector3(2.28, 0.16, 0.86), trim_mat)

	# Woven cabin rug on interior floor
	_add_mesh_box(parent, Vector3(0.0, 0.37, 0.40), Vector3(2.8, 0.02, 2.1), rug_mat)


func _build_fallback_bed(parent: Node3D) -> void:
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.27, 0.17, 0.10)
	wood_mat.roughness = 0.82

	var quilt_mat := StandardMaterial3D.new()
	quilt_mat.albedo_color = Color(0.36, 0.21, 0.15)
	quilt_mat.roughness = 0.94

	var pillow_mat := StandardMaterial3D.new()
	pillow_mat.albedo_color = Color(0.84, 0.80, 0.72)
	pillow_mat.roughness = 0.92

	# Timber bed frame + headboard
	_add_mesh_box(parent, Vector3(0.0, 0.24, 0.0), Vector3(1.42, 0.30, 2.12), wood_mat)
	_add_mesh_box(parent, Vector3(0.0, 0.64, 1.02), Vector3(1.46, 0.98, 0.10), wood_mat)
	_add_mesh_box(parent, Vector3(0.0, 0.44, -1.02), Vector3(1.46, 0.56, 0.10), wood_mat)
	# Mattress & woolen blanket
	_add_mesh_box(parent, Vector3(0.0, 0.48, -0.04), Vector3(1.32, 0.24, 1.94), quilt_mat)
	# Linen pillow
	_add_mesh_box(parent, Vector3(0.0, 0.64, 0.68), Vector3(0.92, 0.14, 0.40), pillow_mat)


func _build_fallback_bow_rack(parent: Node3D) -> void:
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.24, 0.15, 0.09)
	wood_mat.roughness = 0.76

	# Back rails flush against left wall (X = 0), spanning along Z = ±0.40
	_add_mesh_box(parent, Vector3(0.02, 0.0, -0.38), Vector3(0.06, 1.48, 0.10), wood_mat)
	_add_mesh_box(parent, Vector3(0.02, 0.0, 0.38), Vector3(0.06, 1.48, 0.10), wood_mat)
	_add_mesh_box(parent, Vector3(0.02, 0.66, 0.0), Vector3(0.05, 0.08, 0.90), wood_mat)
	_add_mesh_box(parent, Vector3(0.02, -0.66, 0.0), Vector3(0.05, 0.08, 0.90), wood_mat)

	# 3 tiers of pegs sticking out into +X at local Y = +0.46, 0.00, -0.46
	for py in [0.46, 0.0, -0.46]:
		for pz in [-0.38, 0.38]:
			_add_mesh_box(parent, Vector3(0.14, py - 0.05, pz), Vector3(0.22, 0.038, 0.038), wood_mat)
			_add_mesh_box(parent, Vector3(0.24, py - 0.015, pz), Vector3(0.036, 0.09, 0.038), wood_mat)


func _build_fallback_display_bow(parent: Node3D, bow_id: String) -> void:
	var riser_mat := StandardMaterial3D.new()
	var limb_mat := StandardMaterial3D.new()
	match bow_id:
		"longbow":
			riser_mat.albedo_color = Color(0.56, 0.42, 0.25)
			riser_mat.roughness = 0.62
			limb_mat.albedo_color = Color(0.62, 0.47, 0.28)
			limb_mat.roughness = 0.58
			_add_mesh_box(parent, Vector3(0.0, 0.0, 0.0), Vector3(0.028, 0.44, 0.034), riser_mat)
			_add_mesh_box(parent, Vector3(0.0, 0.44, 0.05), Vector3(0.024, 0.56, 0.018), limb_mat, Vector3(0.18, 0.0, 0.0))
			_add_mesh_box(parent, Vector3(0.0, -0.44, 0.05), Vector3(0.024, 0.56, 0.018), limb_mat, Vector3(-0.18, 0.0, 0.0))
		"compound":
			riser_mat.albedo_color = Color(0.13, 0.14, 0.15)
			riser_mat.metallic = 0.65
			riser_mat.roughness = 0.36
			limb_mat.albedo_color = Color(0.20, 0.22, 0.18)
			limb_mat.roughness = 0.45
			var cam_mat := StandardMaterial3D.new()
			cam_mat.albedo_color = Color(0.76, 0.56, 0.22)
			cam_mat.metallic = 0.8
			cam_mat.roughness = 0.30
			_add_mesh_box(parent, Vector3(0.0, 0.0, -0.02), Vector3(0.034, 0.62, 0.058), riser_mat)
			_add_mesh_box(parent, Vector3(0.0, 0.42, 0.05), Vector3(0.032, 0.34, 0.020), limb_mat, Vector3(0.32, 0.0, 0.0))
			_add_mesh_box(parent, Vector3(0.0, -0.42, 0.05), Vector3(0.032, 0.34, 0.020), limb_mat, Vector3(-0.32, 0.0, 0.0))
			for cy in [-0.55, 0.55]:
				var cam := MeshInstance3D.new()
				var cyl := CylinderMesh.new()
				cyl.top_radius = 0.065
				cyl.bottom_radius = 0.065
				cyl.height = 0.022
				cyl.material = cam_mat
				cam.mesh = cyl
				cam.position = Vector3(0.0, cy, 0.11)
				cam.rotation_degrees = Vector3(0.0, 0.0, 90.0)
				parent.add_child(cam)
		_:
			riser_mat.albedo_color = Color(0.29, 0.18, 0.11)
			riser_mat.roughness = 0.52
			limb_mat.albedo_color = Color(0.18, 0.15, 0.12)
			limb_mat.roughness = 0.42
			_add_mesh_box(parent, Vector3(0.0, 0.0, -0.01), Vector3(0.032, 0.42, 0.048), riser_mat)
			_add_mesh_box(parent, Vector3(0.0, 0.38, 0.05), Vector3(0.028, 0.48, 0.016), limb_mat, Vector3(0.22, 0.0, 0.0))
			_add_mesh_box(parent, Vector3(0.0, -0.38, 0.05), Vector3(0.028, 0.48, 0.016), limb_mat, Vector3(-0.22, 0.0, 0.0))


func _add_mesh_box(parent: Node3D, pos: Vector3, box_size: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = box_size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi
