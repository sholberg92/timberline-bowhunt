class_name ForestLevel
extends Node3D
## Main wooded wilderness valley level controller for Timberline: Bowhunt.
## Builds golden-hour atmosphere, deterministic terrain & shimmering creek,
## instanced forest ecology (MultiMeshInstance3D with GLB preservation + fallbacks),
## acoustic TwigHazards, 8 White-Tailed Deer in 3 herds, Player, HUD, and PauseMenu.

const PINE_MODEL_PATH := "res://assets/models/nature/pine_tree.glb"
const OAK_MODEL_PATH := "res://assets/models/nature/oak_tree.glb"
const BOULDER_MODEL_PATH := "res://assets/models/nature/boulder.glb"
const LOG_MODEL_PATH := "res://assets/models/nature/fallen_log.glb"
const FERN_MODEL_PATH := "res://assets/models/nature/fern_bush.glb"

const DEER_SCENE_PATH := "res://scenes/wildlife/deer.tscn"
const PLAYER_SCENE_PATH := "res://scenes/player/player.tscn"
const HUD_SCENE_PATH := "res://scenes/ui/hunt_hud.tscn"
const PAUSE_SCENE_PATH := "res://scenes/ui/pause_menu.tscn"

const TARGET_PINES: int = 240
const TARGET_OAKS: int = 75
const TARGET_BOULDERS: int = 65
const TARGET_LOGS: int = 28
const TARGET_FERNS: int = 320
const TARGET_GRASS_TUFTS: int = 4500
const TARGET_TWIGS: int = 85

const PLAYER_SPAWN_XZ := Vector2(0.0, 48.0)

var terrain_builder: TerrainBuilder
var world_env: WorldEnvironment
var sun: DirectionalLight3D

var _player: Node3D = null
var _hunt_hud: Node = null
var _pause_menu: Node = null
var _deer_list: Array[DeerAI] = []
var _harvested_count: int = 0
var _last_shot_summary: String = ""
var _alert_toast_cooldown: float = 0.0
var _hud_aim_ratio: float = 0.0
var _wind_time: float = 0.0

var _scalable_foliage_multimeshes: Array[Dictionary] = [] # [{mm: MultiMesh, max_count: int}]


func _ready() -> void:
	_setup_atmosphere()
	_build_terrain_and_creek()
	_populate_forest_ecology()
	_place_twig_hazards()
	_spawn_deer_herds()
	_spawn_pollen_particles()
	_spawn_player_and_ui()

	if GameSettings:
		GameSettings.apply_graphics(world_env, sun)
		if not GameSettings.foliage_density_changed.is_connected(_on_foliage_density_changed):
			GameSettings.foliage_density_changed.connect(_on_foliage_density_changed)
		_on_foliage_density_changed(float(GameSettings.graphics.get("foliage_density", 1.0)))

	if AudioManager:
		AudioManager.start_ambient_forest()

	if _hunt_hud and _hunt_hud.has_method("update_hunt_stats"):
		_hunt_hud.call("update_hunt_stats", _harvested_count, _deer_list.size(), "")
	if _hunt_hud and _hunt_hud.has_method("show_toast"):
		_hunt_hud.call(
			"show_toast",
			"Timberline Valley — White-tailed deer spotted across the sunlit meadow ahead.",
			Color(0.92, 0.72, 0.35),
			4.6
		)


func _exit_tree() -> void:
	if GameSettings and GameSettings.foliage_density_changed.is_connected(_on_foliage_density_changed):
		GameSettings.foliage_density_changed.disconnect(_on_foliage_density_changed)
	if AudioManager:
		AudioManager.stop_ambient_forest()


func _process(delta: float) -> void:
	_wind_time += delta
	if _alert_toast_cooldown > 0.0:
		_alert_toast_cooldown = maxf(0.0, _alert_toast_cooldown - delta)

	if _player != null and is_instance_valid(_player):
		# Gentle dynamic NE breeze matching the HUD wind indicator
		if _player.has_method("set_wind_vector"):
			var wind_spd := 2.4 + sin(_wind_time * 0.28) * 0.35 + cos(_wind_time * 0.13) * 0.2
			var wind_dir := Vector3(0.7071, 0.0, -0.7071)
			_player.call("set_wind_vector", wind_dir * wind_spd)

		if _hunt_hud != null and is_instance_valid(_hunt_hud):
			if _player.has_method("get_hud_state") and _hunt_hud.has_method("update_from_player"):
				var hud_state: Variant = _player.call("get_hud_state")
				if hud_state is Dictionary:
					var d := (hud_state as Dictionary).duplicate()
					if not d.has("arrows_in_quiver") and d.has("arrows"):
						d["arrows_in_quiver"] = d["arrows"]
					if not d.has("posture") and d.has("stance"):
						d["posture"] = d["stance"]
					var aiming_now := bool(d.get("is_aiming", false)) or bool(d.get("is_drawing", false))
					_hud_aim_ratio = lerpf(_hud_aim_ratio, 1.0 if aiming_now else 0.0, clampf(delta * 9.0, 0.0, 1.0))
					if not d.has("aim_ratio"):
						d["aim_ratio"] = _hud_aim_ratio
					if not d.has("sway_spread"):
						var sw: Variant = d.get("sway_offset", Vector2.ZERO)
						if sw is Vector2:
							d["sway_spread"] = clampf((sw as Vector2).length() / 0.022, 0.0, 1.0)
					_hunt_hud.call("update_from_player", d)


func _setup_atmosphere() -> void:
	world_env = get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env == null:
		world_env = WorldEnvironment.new()
		world_env.name = "WorldEnvironment"
		add_child(world_env)

	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.22, 0.42, 0.68)
	sky_mat.sky_horizon_color = Color(0.88, 0.70, 0.48)
	sky_mat.sky_curve = 0.14
	sky_mat.ground_bottom_color = Color(0.13, 0.16, 0.12)
	sky_mat.ground_horizon_color = Color(0.56, 0.49, 0.37)
	sky_mat.ground_curve = 0.04
	sky_mat.sun_angle_max = 26.0
	sky_mat.sun_curve = 0.08

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.72
	env.ambient_light_energy = 0.92
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.06
	env.tonemap_white = 6.0

	env.ssao_enabled = true
	env.ssao_radius = 1.65
	env.ssao_intensity = 1.35

	env.glow_enabled = true
	env.glow_intensity = 0.34
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 1.15

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.80, 0.73, 0.59)
	env.fog_density = 0.0017
	env.fog_aerial_perspective = 0.42

	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0045
	env.volumetric_fog_albedo = Color(0.96, 0.87, 0.74)
	env.volumetric_fog_emission = Color(0.12, 0.09, 0.06)
	env.volumetric_fog_emission_energy = 0.22
	env.volumetric_fog_anisotropy = 0.65

	world_env.environment = env

	sun = get_node_or_null("SunLight") as DirectionalLight3D
	if sun == null:
		sun = DirectionalLight3D.new()
		sun.name = "SunLight"
		add_child(sun)

	sun.rotation_degrees = Vector3(-23.0, -36.0, 0.0)
	sun.light_color = Color(1.0, 0.86, 0.66)
	sun.light_energy = 1.85
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 160.0
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.45
	sun.directional_shadow_blend_splits = true


func _build_terrain_and_creek() -> void:
	terrain_builder = TerrainBuilder.new()

	var terrain_node := terrain_builder.build_terrain_node()
	add_child(terrain_node)

	var creek_water := terrain_builder.build_creek_water_node()
	add_child(creek_water)


func _populate_forest_ecology() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 77421

	var eco_root := Node3D.new()
	eco_root.name = "ForestEcology"
	add_child(eco_root)

	# Shared static colliders on Layer 1 (trees & logs in group "wood" so arrows play wood impact audio!)
	var tree_body := StaticBody3D.new()
	tree_body.name = "TreeTrunkColliders"
	tree_body.collision_layer = 1
	tree_body.collision_mask = 0
	tree_body.add_to_group("wood")
	tree_body.add_to_group("trees")
	eco_root.add_child(tree_body)

	var rock_body := StaticBody3D.new()
	rock_body.name = "BoulderColliders"
	rock_body.collision_layer = 1
	rock_body.collision_mask = 0
	eco_root.add_child(rock_body)

	var log_body := StaticBody3D.new()
	log_body.name = "FallenLogColliders"
	log_body.collision_layer = 1
	log_body.collision_mask = 0
	log_body.add_to_group("wood")
	eco_root.add_child(log_body)

	var occupied_trees: Array[Vector2] = []

	# 1. Pine Trees (~240)
	var pine_transforms: Array[Transform3D] = []
	var attempts := 0
	while pine_transforms.size() < TARGET_PINES and attempts < TARGET_PINES * 14:
		attempts += 1
		var x := rng.randf_range(-118.0, 118.0)
		var z := rng.randf_range(-118.0, 118.0)
		if not _can_place_tree(x, z, occupied_trees, 4.6, false):
			continue
		occupied_trees.append(Vector2(x, z))

		var y := terrain_builder.get_height_at(x, z) - 0.12
		var sc := rng.randf_range(0.85, 1.45)
		var yaw := rng.randf() * TAU
		var lean_x := rng.randf_range(-0.045, 0.045)
		var lean_z := rng.randf_range(-0.045, 0.045)
		var basis := Basis.from_euler(Vector3(lean_x, yaw, lean_z)).scaled(Vector3.ONE * sc)
		pine_transforms.append(Transform3D(basis, Vector3(x, y, z)))

		var col := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.28 * sc
		cyl.height = 7.5 * sc
		col.shape = cyl
		col.position = Vector3(x, y + 3.6 * sc, z)
		tree_body.add_child(col)

	var pine_parts := _load_glb_parts_or_fallback(PINE_MODEL_PATH, _build_fallback_pine_parts())
	_spawn_multimesh_parts(eco_root, "PineTrees", pine_parts, pine_transforms, false)

	# 2. Woodland Oak Trees (~75)
	var oak_transforms: Array[Transform3D] = []
	attempts = 0
	while oak_transforms.size() < TARGET_OAKS and attempts < TARGET_OAKS * 18:
		attempts += 1
		var x := rng.randf_range(-108.0, 108.0)
		var z := rng.randf_range(-108.0, 108.0)
		# Prefer meadow borders & lower rolling hills for scenic deciduous warmth
		if not _can_place_tree(x, z, occupied_trees, 5.8, true):
			continue
		occupied_trees.append(Vector2(x, z))

		var y := terrain_builder.get_height_at(x, z) - 0.14
		var sc := rng.randf_range(0.85, 1.35)
		var yaw := rng.randf() * TAU
		var lean_x := rng.randf_range(-0.05, 0.05)
		var lean_z := rng.randf_range(-0.05, 0.05)
		var basis := Basis.from_euler(Vector3(lean_x, yaw, lean_z)).scaled(Vector3.ONE * sc)
		oak_transforms.append(Transform3D(basis, Vector3(x, y, z)))

		var col := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.36 * sc
		cyl.height = 5.5 * sc
		col.shape = cyl
		col.position = Vector3(x, y + 2.6 * sc, z)
		tree_body.add_child(col)

	var oak_parts := _load_glb_parts_or_fallback(OAK_MODEL_PATH, _build_fallback_oak_parts())
	_spawn_multimesh_parts(eco_root, "OakTrees", oak_parts, oak_transforms, false)

	# 3. Mossy Boulders (~65)
	var boulder_transforms: Array[Transform3D] = []
	attempts = 0
	while boulder_transforms.size() < TARGET_BOULDERS and attempts < TARGET_BOULDERS * 14:
		attempts += 1
		var x := rng.randf_range(-112.0, 112.0)
		var z := rng.randf_range(-112.0, 112.0)
		if terrain_builder.is_on_trail(x, z) or Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 9.0:
			continue
		var creek_d := terrain_builder.get_creek_distance(x, z)
		var n := terrain_builder.get_normal_at(x, z)
		# Bias toward creekbanks, rocky slopes, and occasional woodland outcrops
		var scenic := (creek_d > 2.2 and creek_d < 9.0) or n.y < 0.93 or rng.randf() < 0.32
		if not scenic:
			continue

		var y := terrain_builder.get_height_at(x, z) - 0.16
		var sc := rng.randf_range(0.65, 1.85)
		var yaw := rng.randf() * TAU
		var tilt := Vector3(rng.randf_range(-0.22, 0.22), yaw, rng.randf_range(-0.22, 0.22))
		var basis := Basis.from_euler(tilt).scaled(Vector3(sc * rng.randf_range(0.85, 1.2), sc * rng.randf_range(0.7, 1.05), sc * rng.randf_range(0.85, 1.2)))
		boulder_transforms.append(Transform3D(basis, Vector3(x, y, z)))

		var col := CollisionShape3D.new()
		var sph := SphereShape3D.new()
		sph.radius = 0.78 * sc
		col.shape = sph
		col.position = Vector3(x, y + 0.48 * sc, z)
		rock_body.add_child(col)

	var boulder_parts := _load_glb_parts_or_fallback(BOULDER_MODEL_PATH, _build_fallback_boulder_parts())
	_spawn_multimesh_parts(eco_root, "MossyBoulders", boulder_parts, boulder_transforms, false)

	# 4. Fallen Logs (~28)
	var log_transforms: Array[Transform3D] = []
	attempts = 0
	while log_transforms.size() < TARGET_LOGS and attempts < TARGET_LOGS * 16:
		attempts += 1
		var x := rng.randf_range(-104.0, 104.0)
		var z := rng.randf_range(-104.0, 104.0)
		if terrain_builder.is_in_creek(x, z) or terrain_builder.is_on_trail(x, z):
			continue
		if terrain_builder.is_in_meadow(x, z) and rng.randf() < 0.78:
			continue
		if Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 10.0:
			continue

		var y := terrain_builder.get_height_at(x, z) - 0.05
		var n := terrain_builder.get_normal_at(x, z)
		var sc := rng.randf_range(0.85, 1.35)
		var yaw := rng.randf() * TAU
		var aligned := _basis_aligned_to_normal(n, yaw).scaled(Vector3.ONE * sc)
		log_transforms.append(Transform3D(aligned, Vector3(x, y, z)))

		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.34 * sc
		cap.height = 4.1 * sc
		col.shape = cap
		var col_basis := _basis_aligned_to_normal(n, yaw) * Basis.from_euler(Vector3(0.0, 0.0, PI * 0.5))
		col.transform = Transform3D(col_basis, Vector3(x, y + 0.36 * sc, z))
		log_body.add_child(col)

	var log_parts := _load_glb_parts_or_fallback(LOG_MODEL_PATH, _build_fallback_log_parts())
	_spawn_multimesh_parts(eco_root, "FallenLogs", log_parts, log_transforms, false)

	# 5. Fern Bushes (~320, scales with foliage_density)
	var fern_transforms: Array[Transform3D] = []
	attempts = 0
	while fern_transforms.size() < TARGET_FERNS and attempts < TARGET_FERNS * 10:
		attempts += 1
		var x := rng.randf_range(-112.0, 112.0)
		var z := rng.randf_range(-112.0, 112.0)
		if terrain_builder.is_in_creek(x, z) or terrain_builder.is_on_trail(x, z):
			continue
		if terrain_builder.is_in_meadow(x, z) and rng.randf() < 0.68:
			continue
		var y := terrain_builder.get_height_at(x, z) - 0.04
		var n := terrain_builder.get_normal_at(x, z)
		var sc := rng.randf_range(0.72, 1.38)
		var yaw := rng.randf() * TAU
		var basis := _basis_aligned_to_normal(n, yaw).scaled(Vector3.ONE * sc)
		fern_transforms.append(Transform3D(basis, Vector3(x, y, z)))

	var fern_parts := _load_glb_parts_or_fallback(FERN_MODEL_PATH, _build_fallback_fern_parts())
	_spawn_multimesh_parts(eco_root, "FernBushes", fern_parts, fern_transforms, true)

	# 6. Wind-Swaying Grass Tufts (~4,500, scales with foliage_density)
	_spawn_wind_grass(eco_root, rng)


func _can_place_tree(x: float, z: float, occupied: Array[Vector2], min_spacing: float, is_oak: bool) -> bool:
	# Keep central sunlit meadow open
	var meadow_w := terrain_builder.get_meadow_weight(x, z)
	if is_oak:
		if meadow_w > 0.52:
			return false
	else:
		if meadow_w > 0.34:
			return false

	# Keep creek channel & immediate bank clear
	if terrain_builder.get_creek_distance(x, z) < 5.2:
		return false

	# Keep dirt hunter trail & player spawn overlook sightline clear!
	if terrain_builder.get_trail_distance(x, z) < 3.6:
		return false
	if Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 9.5:
		return false
	# Open scenic viewing window from trailhead (0, 48) north into meadow (0, 8)
	if z > 4.0 and z < 49.0 and absf(x) < 7.5:
		return false

	# Avoid overlapping tree trunks
	var pos := Vector2(x, z)
	var min_sq := min_spacing * min_spacing
	for other in occupied:
		if pos.distance_squared_to(other) < min_sq:
			return false
	return true


func _spawn_wind_grass(parent: Node3D, rng: RandomNumberGenerator) -> void:
	var grass_mesh := _build_grass_tuft_mesh()
	var grass_mat := _create_wind_grass_material()
	grass_mesh.surface_set_material(0, grass_mat)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = grass_mesh

	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []

	var attempts := 0
	while xforms.size() < TARGET_GRASS_TUFTS and attempts < TARGET_GRASS_TUFTS * 6:
		attempts += 1
		# Denser lush grass around meadow, trail edges & mid-valley where the player hunts
		var x: float
		var z: float
		if rng.randf() < 0.62:
			x = rng.randf_range(-56.0, 56.0)
			z = rng.randf_range(-62.0, 56.0)
		else:
			x = rng.randf_range(-108.0, 108.0)
			z = rng.randf_range(-108.0, 108.0)

		if terrain_builder.is_in_creek(x, z) or terrain_builder.is_on_trail(x, z):
			continue
		var n := terrain_builder.get_normal_at(x, z)
		if n.y < 0.80:
			continue

		var y := terrain_builder.get_height_at(x, z) - 0.03
		var meadow_w := terrain_builder.get_meadow_weight(x, z)
		var sc_xz := rng.randf_range(0.75, 1.35)
		var sc_y := rng.randf_range(0.65, 1.35) * lerpf(0.85, 1.22, meadow_w)
		var yaw := rng.randf() * TAU
		var basis := _basis_aligned_to_normal(n, yaw).scaled(Vector3(sc_xz, sc_y, sc_xz))
		xforms.append(Transform3D(basis, Vector3(x, y, z)))

		# Natural sunlit meadow golden-olive vs deeper forest shade green
		var shade := rng.randf_range(0.84, 1.14)
		var meadow_col := Color(0.46, 0.49, 0.21) * shade
		var forest_col := Color(0.24, 0.33, 0.15) * shade
		var dry_tint := Color(0.56, 0.46, 0.24) * shade
		var c := forest_col.lerp(meadow_col, meadow_w)
		if rng.randf() < 0.18:
			c = c.lerp(dry_tint, 0.55)
		colors.append(c)

	var count := xforms.size()
	mm.instance_count = count
	mm.visible_instance_count = count
	for i in range(count):
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_color(i, colors[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "MeadowAndForestGrass"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)
	_scalable_foliage_multimeshes.append({"mm": mm, "max_count": count})


func _place_twig_hazards() -> void:
	var twig_root := Node3D.new()
	twig_root.name = "TwigHazards"
	add_child(twig_root)

	var rng := RandomNumberGenerator.new()
	rng.seed = 31904
	var placed := 0

	# 1. Six clearly visible twigs along the starting trail ahead of player spawn (0, 48) -> (0, 8)
	var trail_z_spots := [42.0, 36.5, 30.5, 24.5, 18.0, 11.5]
	for i in range(trail_z_spots.size()):
		var tz: float = trail_z_spots[i]
		var tx := terrain_builder.get_trail_x_at_z(tz) + (0.55 if i % 2 == 0 else -0.60)
		_spawn_single_twig(twig_root, tx, tz, rng.randf() * TAU, "TrailTwig_%d" % i)
		placed += 1

	# 2. Remaining ~79 twigs naturally scattered across forest approaches & stalking lanes
	var attempts := 0
	while placed < TARGET_TWIGS and attempts < TARGET_TWIGS * 12:
		attempts += 1
		var x := rng.randf_range(-92.0, 92.0)
		var z := rng.randf_range(-88.0, 56.0)
		if terrain_builder.is_in_creek(x, z):
			continue
		if Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 6.5:
			continue
		# Twigs are most common under trees & along woodland edges, sparser in open grass
		if terrain_builder.is_in_meadow(x, z) and rng.randf() < 0.72:
			continue
		_spawn_single_twig(twig_root, x, z, rng.randf() * TAU, "ForestTwig_%d" % placed)
		placed += 1


func _spawn_single_twig(parent: Node3D, x: float, z: float, yaw: float, node_name: String) -> void:
	var twig := TwigHazard.new()
	twig.name = node_name
	parent.add_child(twig)
	var y := terrain_builder.get_height_at(x, z) + 0.02
	twig.global_position = Vector3(x, y, z)
	twig.align_to_normal(terrain_builder.get_normal_at(x, z), yaw)


func _spawn_deer_herds() -> void:
	var wildlife_root := Node3D.new()
	wildlife_root.name = "WildlifeHerds"
	add_child(wildlife_root)

	var deer_scene: PackedScene = null
	if ResourceLoader.exists(DEER_SCENE_PATH):
		deer_scene = load(DEER_SCENE_PATH) as PackedScene

	# 8 Deer (3 Stags, 5 Does) in 3 natural herds, 48..92m from player spawn (0, 48).
	# Herd 1 grazes in the sunlit central meadow, clearly visible from the trailhead ridge!
	var herd_specs := [
		# Herd 1: Sunlit Central Meadow (visible straight north from spawn!)
		{"pos": Vector2(-5.5, -14.0), "stag": true,  "herd": 1, "yaw": 0.9},
		{"pos": Vector2(5.5, -4.5),   "stag": false, "herd": 1, "yaw": -1.2},
		{"pos": Vector2(-12.5, -21.0),"stag": false, "herd": 1, "yaw": 0.4},
		# Herd 2: West Creek Crossing
		{"pos": Vector2(-34.0, -30.0),"stag": true,  "herd": 2, "yaw": -0.6},
		{"pos": Vector2(-41.0, -24.0),"stag": false, "herd": 2, "yaw": 1.1},
		{"pos": Vector2(-28.0, -39.0),"stag": false, "herd": 2, "yaw": 2.2},
		# Herd 3: Sunlit East Pine Glade
		{"pos": Vector2(36.0, -7.0),  "stag": true,  "herd": 3, "yaw": -2.1},
		{"pos": Vector2(43.0, -14.5), "stag": false, "herd": 3, "yaw": -1.4},
	]

	_deer_list.clear()
	for i in range(herd_specs.size()):
		var spec: Dictionary = herd_specs[i]
		var deer: DeerAI
		if deer_scene != null:
			deer = deer_scene.instantiate() as DeerAI
		else:
			deer = DeerAI.new()
		deer.name = "%s_%d" % ["Stag" if bool(spec["stag"]) else "Doe", i + 1]
		deer.is_stag = bool(spec["stag"])
		deer.herd_id = int(spec["herd"])
		deer.terrain_builder = terrain_builder

		var p2: Vector2 = spec["pos"]
		var ground_y := terrain_builder.get_height_at(p2.x, p2.y)
		var spawn_pos := Vector3(p2.x, ground_y + 0.05, p2.y)
		deer.home_position = spawn_pos

		wildlife_root.add_child(deer)
		deer.global_position = spawn_pos
		deer.rotation.y = float(spec["yaw"])

		deer.deer_alerted.connect(_on_deer_alerted)
		deer.deer_hit.connect(_on_deer_hit)
		deer.deer_downed.connect(_on_deer_downed)
		_deer_list.append(deer)


func _spawn_pollen_particles() -> void:
	var particles := GPUParticles3D.new()
	particles.name = "ForestPollenMotes"
	particles.amount = 140
	particles.lifetime = 9.0
	particles.preprocess = 4.0
	particles.visibility_aabb = AABB(Vector3(-60, -10, -60), Vector3(120, 35, 120))
	particles.position = Vector3(0.0, 5.5, 8.0)

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(52.0, 7.0, 52.0)
	pmat.direction = Vector3(0.6, 0.12, -0.4).normalized()
	pmat.spread = 35.0
	pmat.initial_velocity_min = 0.25
	pmat.initial_velocity_max = 0.75
	pmat.gravity = Vector3(0.0, -0.04, 0.0)
	pmat.scale_min = 0.025
	pmat.scale_max = 0.06
	pmat.color = Color(1.0, 0.93, 0.72, 0.42)
	particles.process_material = pmat

	var quad := QuadMesh.new()
	quad.size = Vector2(0.08, 0.08)
	var draw_mat := StandardMaterial3D.new()
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	draw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	draw_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	draw_mat.albedo_color = Color(1.0, 0.93, 0.74, 0.45)
	draw_mat.no_depth_test = false
	quad.material = draw_mat
	particles.draw_pass_1 = quad

	add_child(particles)


func _spawn_player_and_ui() -> void:
	if ResourceLoader.exists(PLAYER_SCENE_PATH):
		var player_scene := load(PLAYER_SCENE_PATH) as PackedScene
		if player_scene != null:
			_player = player_scene.instantiate() as Node3D
			if _player != null:
				add_child(_player)
				var spawn_y := terrain_builder.get_height_at(PLAYER_SPAWN_XZ.x, PLAYER_SPAWN_XZ.y)
				_player.global_position = Vector3(PLAYER_SPAWN_XZ.x, spawn_y + 0.18, PLAYER_SPAWN_XZ.y)
				_player.rotation.y = 0.0 # Faces north (-Z) overlooking the sunlit meadow

	if ResourceLoader.exists(HUD_SCENE_PATH):
		var hud_scene := load(HUD_SCENE_PATH) as PackedScene
		if hud_scene != null:
			_hunt_hud = hud_scene.instantiate()
			if _hunt_hud != null:
				add_child(_hunt_hud)

	if ResourceLoader.exists(PAUSE_SCENE_PATH):
		var pause_scene := load(PAUSE_SCENE_PATH) as PackedScene
		if pause_scene != null:
			_pause_menu = pause_scene.instantiate()
			if _pause_menu != null:
				add_child(_pause_menu)


func _on_foliage_density_changed(density: float) -> void:
	var clamped := clampf(density, 0.15, 1.0)
	for entry in _scalable_foliage_multimeshes:
		var mm: MultiMesh = entry["mm"]
		var max_c: int = int(entry["max_count"])
		if mm != null:
			mm.visible_instance_count = clampi(int(round(float(max_c) * clamped)), 0, max_c)


func _on_deer_alerted(deer: DeerAI, level: String) -> void:
	if _hunt_hud == null or not _hunt_hud.has_method("show_toast"):
		return
	if _alert_toast_cooldown > 0.0:
		return
	var d_name := deer.get_deer_display_name()
	match level:
		"alert":
			_alert_toast_cooldown = 4.5
			_hunt_hud.call("show_toast", "%s heard something and froze to listen..." % d_name, Color(0.92, 0.72, 0.35), 2.8)
		"investigate":
			_alert_toast_cooldown = 4.0
			_hunt_hud.call("show_toast", "%s snorted — hold still or crouch slowly!" % d_name, Color(0.96, 0.56, 0.26), 3.0)
		"fleeing":
			_alert_toast_cooldown = 3.5
			_hunt_hud.call("show_toast", "%s flagged its white tail and bolted!" % d_name, Color(0.90, 0.34, 0.26), 3.2)


func _on_deer_hit(result: Dictionary) -> void:
	if _hunt_hud == null:
		return
	var d_name := str(result.get("deer_name", "White-Tailed Deer"))
	var dist := float(result.get("distance", 0.0))
	var is_vital := bool(result.get("is_vital", false))
	var downed := bool(result.get("downed", false))

	if is_vital:
		_last_shot_summary = "Last Shot: VITAL (%.1fm)" % dist
		if not downed and _hunt_hud.has_method("show_toast"):
			_hunt_hud.call("show_toast", "Vital Heart/Lung Hit on %s (%.1fm)!" % [d_name, dist], Color(0.98, 0.78, 0.28), 3.6)
	else:
		_last_shot_summary = "Last Shot: Body Hit (%.1fm)" % dist
		if not downed and _hunt_hud.has_method("show_toast"):
			_hunt_hud.call("show_toast", "Body Hit on %s (%.1fm) — wounded!" % [d_name, dist], Color(0.92, 0.62, 0.32), 3.2)

	if _hunt_hud.has_method("update_hunt_stats"):
		_hunt_hud.call("update_hunt_stats", _harvested_count, _deer_list.size(), _last_shot_summary)


func _on_deer_downed(result: Dictionary) -> void:
	_harvested_count += 1
	var d_name := str(result.get("deer_name", "White-Tailed Deer"))
	var dist := float(result.get("distance", 0.0))
	var is_vital := bool(result.get("is_vital", false))

	if is_vital:
		_last_shot_summary = "Harvest: %s — Vital (%.1fm)" % [d_name, dist]
	else:
		_last_shot_summary = "Harvest: %s (%.1fm)" % [d_name, dist]

	if _hunt_hud:
		if _hunt_hud.has_method("update_hunt_stats"):
			_hunt_hud.call("update_hunt_stats", _harvested_count, _deer_list.size(), _last_shot_summary)
		if _hunt_hud.has_method("show_toast"):
			var msg := "CLEAN HARVEST! %s downed with a vital shot at %.1fm!" % [d_name, dist] if is_vital else "%s harvested at %.1fm!" % [d_name, dist]
			_hunt_hud.call("show_toast", msg, Color(0.45, 0.92, 0.52), 4.2)


# ==============================================================================
# GLB Mesh Extraction & Procedural Fallback Builders
# ==============================================================================

func _load_glb_parts_or_fallback(path: String, fallback_parts: Array[Dictionary]) -> Array[Dictionary]:
	if ResourceLoader.exists(path):
		var packed := load(path) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			if inst != null:
				var extracted: Array[Dictionary] = []
				_collect_mesh_parts(inst, Transform3D.IDENTITY, extracted)
				inst.free()
				if not extracted.is_empty():
					return extracted
	return fallback_parts


func _collect_mesh_parts(node: Node, parent_xform: Transform3D, out_parts: Array[Dictionary]) -> void:
	var cur_xform := parent_xform
	if node is Node3D:
		cur_xform = parent_xform * (node as Node3D).transform

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var mesh_copy: Mesh = mi.mesh
			var has_override := false
			for s in range(mi.mesh.get_surface_count()):
				if mi.get_surface_override_material(s) != null:
					has_override = true
					break
			if has_override or mi.material_override != null:
				mesh_copy = mi.mesh.duplicate() as Mesh
				for s in range(mesh_copy.get_surface_count()):
					if mi.material_override != null:
						mesh_copy.surface_set_material(s, mi.material_override)
					elif mi.get_surface_override_material(s) != null:
						mesh_copy.surface_set_material(s, mi.get_surface_override_material(s))
			out_parts.append({"mesh": mesh_copy, "xform": cur_xform})

	for child in node.get_children():
		_collect_mesh_parts(child, cur_xform, out_parts)


func _spawn_multimesh_parts(parent: Node3D, base_name: String, parts: Array[Dictionary], transforms: Array[Transform3D], scales_with_foliage: bool) -> void:
	var count := transforms.size()
	if count == 0:
		return
	for p_idx in range(parts.size()):
		var part: Dictionary = parts[p_idx]
		var mesh: Mesh = part["mesh"]
		var local_xf: Transform3D = part.get("xform", Transform3D.IDENTITY)

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = count
		mm.visible_instance_count = count
		for i in range(count):
			mm.set_instance_transform(i, transforms[i] * local_xf)

		var mmi := MultiMeshInstance3D.new()
		mmi.name = base_name if parts.size() == 1 else "%s_Part%d" % [base_name, p_idx]
		mmi.multimesh = mm
		parent.add_child(mmi)

		if scales_with_foliage:
			_scalable_foliage_multimeshes.append({"mm": mm, "max_count": count})


func _basis_aligned_to_normal(normal: Vector3, yaw: float) -> Basis:
	var up := normal.normalized()
	var ref_fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var right := up.cross(ref_fwd)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	else:
		right = right.normalized()
	var fwd := right.cross(up).normalized()
	return Basis(right, up, fwd).orthonormalized()


func _build_fallback_pine_parts() -> Array[Dictionary]:
	var bark := StandardMaterial3D.new()
	bark.albedo_color = Color(0.24, 0.16, 0.11)
	bark.roughness = 0.94

	var needles := StandardMaterial3D.new()
	needles.albedo_color = Color(0.11, 0.23, 0.12)
	needles.roughness = 0.88

	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.12
	trunk.bottom_radius = 0.28
	trunk.height = 8.2
	trunk.radial_segments = 8
	trunk.material = bark

	var c1 := CylinderMesh.new()
	c1.top_radius = 0.08
	c1.bottom_radius = 2.4
	c1.height = 4.4
	c1.radial_segments = 9
	c1.material = needles

	var c2 := CylinderMesh.new()
	c2.top_radius = 0.06
	c2.bottom_radius = 1.9
	c2.height = 4.0
	c2.radial_segments = 9
	c2.material = needles

	var c3 := CylinderMesh.new()
	c3.top_radius = 0.02
	c3.bottom_radius = 1.3
	c3.height = 3.6
	c3.radial_segments = 9
	c3.material = needles

	return [
		{"mesh": trunk, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 4.1, 0.0))},
		{"mesh": c1, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 4.2, 0.0))},
		{"mesh": c2, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 6.6, 0.0))},
		{"mesh": c3, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 8.9, 0.0))},
	]


func _build_fallback_oak_parts() -> Array[Dictionary]:
	var bark := StandardMaterial3D.new()
	bark.albedo_color = Color(0.28, 0.21, 0.15)
	bark.roughness = 0.95

	var leaves := StandardMaterial3D.new()
	leaves.albedo_color = Color(0.22, 0.34, 0.14)
	leaves.roughness = 0.86

	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.22
	trunk.bottom_radius = 0.38
	trunk.height = 4.8
	trunk.radial_segments = 8
	trunk.material = bark

	var crown := SphereMesh.new()
	crown.radius = 2.65
	crown.height = 3.9
	crown.radial_segments = 10
	crown.rings = 6
	crown.material = leaves

	return [
		{"mesh": trunk, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 2.4, 0.0))},
		{"mesh": crown, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 5.6, 0.0))},
	]


func _build_fallback_boulder_parts() -> Array[Dictionary]:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.36, 0.32)
	mat.roughness = 0.88

	var rock := SphereMesh.new()
	rock.radius = 0.72
	rock.height = 1.05
	rock.radial_segments = 7
	rock.rings = 4
	rock.material = mat
	return [{"mesh": rock, "xform": Transform3D(Basis.IDENTITY, Vector3(0.0, 0.34, 0.0))}]


func _build_fallback_log_parts() -> Array[Dictionary]:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.26, 0.19, 0.13)
	mat.roughness = 0.94

	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.20
	cyl.bottom_radius = 0.26
	cyl.height = 3.2
	cyl.radial_segments = 8
	cyl.material = mat
	return [{"mesh": cyl, "xform": Transform3D(Basis.from_euler(Vector3(0.0, 0.0, PI * 0.5)), Vector3(0.0, 0.14, 0.0))}]


func _build_fallback_fern_parts() -> Array[Dictionary]:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.18, 0.33, 0.12)
	mat.roughness = 0.85
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in range(6):
		var a := float(f) * TAU / 6.0
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x) * 0.16
		var p0 := Vector3(0.0, 0.02, 0.0)
		var p1 := dir * 0.45 + Vector3(0.0, 0.36, 0.0)
		var p2 := dir * 0.85 + Vector3(0.0, 0.18, 0.0)
		st.set_normal(Vector3.UP)
		st.add_vertex(p0 - side * 0.35)
		st.add_vertex(p0 + side * 0.35)
		st.add_vertex(p1 + side)
		st.add_vertex(p0 - side * 0.35)
		st.add_vertex(p1 + side)
		st.add_vertex(p1 - side)
		st.add_vertex(p1 - side)
		st.add_vertex(p1 + side)
		st.add_vertex(p2)
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)
	return [{"mesh": mesh, "xform": Transform3D.IDENTITY}]


func _build_grass_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 3 intersecting tapered grass blades per tuft (UV.y = 0 at root, 1 at tip for wind sway)
	for b in range(3):
		var a := float(b) * PI / 3.0 + 0.25
		var off := Vector3(cos(a + 1.5), 0.0, sin(a + 1.5)) * 0.05
		var side := Vector3(cos(a), 0.0, sin(a)) * 0.075
		var h := 0.46 + float(b % 2) * 0.11

		var bl := off - side
		var br := off + side
		var ml := off * 1.2 - side * 0.55 + Vector3(0.0, h * 0.52, 0.0)
		var mr := off * 1.2 + side * 0.55 + Vector3(0.0, h * 0.52, 0.0)
		var tip := off * 1.6 + Vector3(0.0, h, 0.0)

		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(bl)
		st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(br)
		st.set_uv(Vector2(1.0, 0.52)); st.add_vertex(mr)

		st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(bl)
		st.set_uv(Vector2(1.0, 0.52)); st.add_vertex(mr)
		st.set_uv(Vector2(0.0, 0.52)); st.add_vertex(ml)

		st.set_uv(Vector2(0.0, 0.52)); st.add_vertex(ml)
		st.set_uv(Vector2(1.0, 0.52)); st.add_vertex(mr)
		st.set_uv(Vector2(0.5, 1.0)); st.add_vertex(tip)

	return st.commit()


func _create_wind_grass_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

varying vec3 v_tint;
varying float v_height_t;

void vertex() {
	v_tint = COLOR.rgb;
	v_height_t = UV.y;
	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float gust = sin(TIME * 1.7 + world_origin.x * 0.24 + world_origin.z * 0.19) * 0.65
		+ sin(TIME * 3.1 + world_origin.x * 0.55 - world_origin.z * 0.42) * 0.35;
	float bend = UV.y * UV.y;
	VERTEX.x += gust * 0.11 * bend;
	VERTEX.z += gust * 0.07 * bend;
}

void fragment() {
	vec3 root_col = v_tint * 0.48;
	vec3 tip_col = v_tint * 1.18 + vec3(0.05, 0.04, 0.0);
	ALBEDO = mix(root_col, tip_col, v_height_t);
	ROUGHNESS = 0.86;
	SPECULAR = 0.18;
	BACKLIGHT = vec3(0.24, 0.28, 0.10);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	return mat
