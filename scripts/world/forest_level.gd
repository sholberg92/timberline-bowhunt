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
const LODGE_SCENE_PATH := "res://scenes/world/hunting_lodge.tscn"

const TARGET_PINES: int = 240
const TARGET_OAKS: int = 75
const TARGET_BOULDERS: int = 65
const TARGET_LOGS: int = 28
const TARGET_FERNS: int = 320
const TARGET_GRASS_TUFTS: int = 7500
const TARGET_TWIGS: int = 85

const LODGE_POS_XZ := Vector2(12.0, 52.0)
const LODGE_YAW_DEG: float = 22.0
const LODGE_EXCLUSION_RADIUS: float = 13.5

const PLAYER_SPAWN_XZ := Vector2(3.5, 46.0)
const PLAYER_SPAWN_YAW_DEG: float = 12.0

const TIME_OF_DAY_PRESETS: Array[Dictionary] = [
	{
		"name": "Golden Hour",
		"sun_rot": Vector3(-23.0, -36.0, 0.0),
		"sun_color": Color(1.0, 0.86, 0.66),
		"sun_energy": 1.85,
		"sky_top": Color(0.22, 0.42, 0.68),
		"sky_horizon": Color(0.88, 0.70, 0.48),
		"ground_bottom": Color(0.13, 0.16, 0.12),
		"ground_horizon": Color(0.56, 0.49, 0.37),
		"ambient_energy": 0.92,
		"ambient_sky_contrib": 0.72,
		"exposure": 1.06,
		"fog_color": Color(0.80, 0.73, 0.59),
		"fog_density": 0.0017,
		"vol_albedo": Color(0.96, 0.87, 0.74),
		"vol_density": 0.0045,
		"vol_emission": Color(0.12, 0.09, 0.06),
		"vol_emission_energy": 0.22,
		"lantern_mult": 0.90,
	},
	{
		"name": "Twilight Dusk",
		"sun_rot": Vector3(-7.0, -54.0, 0.0),
		"sun_color": Color(1.0, 0.54, 0.34),
		"sun_energy": 0.76,
		"sky_top": Color(0.08, 0.13, 0.28),
		"sky_horizon": Color(0.82, 0.42, 0.28),
		"ground_bottom": Color(0.06, 0.08, 0.10),
		"ground_horizon": Color(0.32, 0.24, 0.25),
		"ambient_energy": 0.58,
		"ambient_sky_contrib": 0.68,
		"exposure": 1.12,
		"fog_color": Color(0.42, 0.32, 0.38),
		"fog_density": 0.0024,
		"vol_albedo": Color(0.58, 0.46, 0.48),
		"vol_density": 0.0062,
		"vol_emission": Color(0.08, 0.06, 0.09),
		"vol_emission_energy": 0.26,
		"lantern_mult": 1.95,
	},
	{
		"name": "Dawn Mist",
		"sun_rot": Vector3(-11.5, 56.0, 0.0),
		"sun_color": Color(1.0, 0.79, 0.64),
		"sun_energy": 1.22,
		"sky_top": Color(0.19, 0.32, 0.50),
		"sky_horizon": Color(0.92, 0.69, 0.58),
		"ground_bottom": Color(0.11, 0.14, 0.14),
		"ground_horizon": Color(0.55, 0.50, 0.47),
		"ambient_energy": 0.80,
		"ambient_sky_contrib": 0.74,
		"exposure": 1.05,
		"fog_color": Color(0.78, 0.74, 0.72),
		"fog_density": 0.0031,
		"vol_albedo": Color(0.90, 0.86, 0.84),
		"vol_density": 0.0086,
		"vol_emission": Color(0.14, 0.12, 0.11),
		"vol_emission_energy": 0.28,
		"lantern_mult": 1.55,
	},
	{
		"name": "High Morning",
		"sun_rot": Vector3(-46.0, 26.0, 0.0),
		"sun_color": Color(1.0, 0.96, 0.88),
		"sun_energy": 2.15,
		"sky_top": Color(0.18, 0.46, 0.82),
		"sky_horizon": Color(0.76, 0.85, 0.92),
		"ground_bottom": Color(0.14, 0.18, 0.13),
		"ground_horizon": Color(0.54, 0.58, 0.50),
		"ambient_energy": 1.05,
		"ambient_sky_contrib": 0.76,
		"exposure": 1.02,
		"fog_color": Color(0.76, 0.83, 0.88),
		"fog_density": 0.0012,
		"vol_albedo": Color(0.92, 0.95, 0.98),
		"vol_density": 0.0026,
		"vol_emission": Color(0.08, 0.09, 0.10),
		"vol_emission_energy": 0.14,
		"lantern_mult": 0.45,
	},
]

var terrain_builder: TerrainBuilder
var world_env: WorldEnvironment
var sun: DirectionalLight3D

var _sky_mat: ProceduralSkyMaterial = null
var _lodge: HuntingLodge = null
var _wildlife_root: Node3D = null
var _player: Node3D = null
var _hunt_hud: Node = null
var _pause_menu: Node = null
var _deer_list: Array[DeerAI] = []
var _harvested_count: int = 0
var _last_shot_summary: String = ""
var _alert_toast_cooldown: float = 0.0
var _hud_aim_ratio: float = 0.0
var _wind_time: float = 0.0
var _time_of_day_index: int = 0
var _is_sleeping: bool = false

var _scalable_foliage_multimeshes: Array[Dictionary] = [] # [{mm: MultiMesh, max_count: int}]


func _ready() -> void:
	_setup_atmosphere()
	_build_terrain_and_creek()
	_spawn_hunting_lodge()
	_populate_forest_ecology()
	_place_twig_hazards()
	_spawn_deer_herds()
	_spawn_pollen_particles()
	_spawn_player_and_ui()
	_apply_time_of_day(_time_of_day_index)

	if _lodge != null:
		var initial_bow_id := "recurve"
		if _player != null and _player.has_method("get_hud_state"):
			var st: Variant = _player.call("get_hud_state")
			if st is Dictionary and (st as Dictionary).has("equipped_bow_id"):
				initial_bow_id = str((st as Dictionary)["equipped_bow_id"])
		_lodge.sync_equipped_bow(initial_bow_id)

	if GameSettings:
		GameSettings.apply_graphics(world_env, sun)
		if not GameSettings.foliage_density_changed.is_connected(_on_foliage_density_changed):
			GameSettings.foliage_density_changed.connect(_on_foliage_density_changed)
		_on_foliage_density_changed(float(GameSettings.graphics.get("foliage_density", 1.0)))

	if AudioManager:
		AudioManager.start_ambient_forest()

	if _hunt_hud and _hunt_hud.has_method("update_hunt_stats"):
		_hunt_hud.call("update_hunt_stats", _harvested_count, _deer_list.size(), "")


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
					d["time_of_day"] = _get_time_of_day_name()
					_hunt_hud.call("update_from_player", d)


func _setup_atmosphere() -> void:
	world_env = get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env == null:
		world_env = WorldEnvironment.new()
		world_env.name = "WorldEnvironment"
		add_child(world_env)

	_sky_mat = ProceduralSkyMaterial.new()
	_sky_mat.sky_top_color = Color(0.22, 0.42, 0.68)
	_sky_mat.sky_horizon_color = Color(0.88, 0.70, 0.48)
	_sky_mat.sky_curve = 0.14
	_sky_mat.ground_bottom_color = Color(0.13, 0.16, 0.12)
	_sky_mat.ground_horizon_color = Color(0.56, 0.49, 0.37)
	_sky_mat.ground_curve = 0.04
	_sky_mat.sun_angle_max = 26.0
	_sky_mat.sun_curve = 0.08

	var sky := Sky.new()
	sky.sky_material = _sky_mat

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


func _spawn_hunting_lodge() -> void:
	var lodge_inst: HuntingLodge = null
	if ResourceLoader.exists(LODGE_SCENE_PATH):
		var packed := load(LODGE_SCENE_PATH) as PackedScene
		if packed != null:
			lodge_inst = packed.instantiate() as HuntingLodge
	if lodge_inst == null:
		lodge_inst = HuntingLodge.new()

	_lodge = lodge_inst
	_lodge.name = "HuntingLodge"
	var terrace_y := terrain_builder.get_height_at(LODGE_POS_XZ.x, LODGE_POS_XZ.y)
	_lodge.position = Vector3(LODGE_POS_XZ.x, terrace_y, LODGE_POS_XZ.y)
	_lodge.rotation_degrees = Vector3(0.0, LODGE_YAW_DEG, 0.0)
	add_child(_lodge)

	if not _lodge.sleep_requested.is_connected(_on_lodge_sleep_requested):
		_lodge.sleep_requested.connect(_on_lodge_sleep_requested)
	if not _lodge.bow_equipped_from_rack.is_connected(_on_bow_equipped_from_rack):
		_lodge.bow_equipped_from_rack.connect(_on_bow_equipped_from_rack)


func _get_time_of_day_name() -> String:
	var idx := posmod(_time_of_day_index, TIME_OF_DAY_PRESETS.size())
	return str(TIME_OF_DAY_PRESETS[idx]["name"])


func _get_next_time_of_day_name() -> String:
	var idx := posmod(_time_of_day_index + 1, TIME_OF_DAY_PRESETS.size())
	return str(TIME_OF_DAY_PRESETS[idx]["name"])


func _apply_time_of_day(index: int) -> void:
	var idx := posmod(index, TIME_OF_DAY_PRESETS.size())
	_time_of_day_index = idx
	var preset: Dictionary = TIME_OF_DAY_PRESETS[idx]

	if sun != null:
		sun.rotation_degrees = preset["sun_rot"]
		sun.light_color = preset["sun_color"]
		sun.light_energy = float(preset["sun_energy"])

	if _sky_mat != null:
		_sky_mat.sky_top_color = preset["sky_top"]
		_sky_mat.sky_horizon_color = preset["sky_horizon"]
		_sky_mat.ground_bottom_color = preset["ground_bottom"]
		_sky_mat.ground_horizon_color = preset["ground_horizon"]

	if world_env != null and world_env.environment != null:
		var env := world_env.environment
		env.ambient_light_energy = float(preset["ambient_energy"])
		env.ambient_light_sky_contribution = float(preset["ambient_sky_contrib"])
		env.tonemap_exposure = float(preset["exposure"])
		env.fog_light_color = preset["fog_color"]
		env.fog_density = float(preset["fog_density"])
		env.volumetric_fog_albedo = preset["vol_albedo"]
		env.volumetric_fog_density = float(preset["vol_density"])
		env.volumetric_fog_emission = preset["vol_emission"]
		env.volumetric_fog_emission_energy = float(preset["vol_emission_energy"])

	if _lodge != null:
		_lodge.set_lantern_intensity(float(preset["lantern_mult"]))
		_lodge.set_next_time_label(_get_next_time_of_day_name())


func _on_lodge_sleep_requested() -> void:
	if _is_sleeping:
		return
	_is_sleeping = true
	var next_time_name := _get_next_time_of_day_name()
	if _hunt_hud != null and _hunt_hud.has_method("play_sleep_transition"):
		_hunt_hud.call("play_sleep_transition", next_time_name, Callable(self, "_apply_sleep_advance"))
	else:
		_apply_sleep_advance()


func _apply_sleep_advance() -> void:
	_is_sleeping = false
	_apply_time_of_day(_time_of_day_index + 1)

	# Refill player quiver
	if _player != null and is_instance_valid(_player):
		if _player.has_method("refill_quiver"):
			_player.call("refill_quiver")
		elif _player.get("bow_controller") != null:
			var bc: Object = _player.get("bow_controller")
			if bc.has_method("refill_quiver"):
				bc.call("refill_quiver")
			else:
				bc.set("arrows_in_quiver", BowController.MAX_ARROWS)

	# Refresh deer herds across fresh grazing locations
	_harvested_count = 0
	_last_shot_summary = ""
	_spawn_deer_herds()

	if _hunt_hud != null and is_instance_valid(_hunt_hud):
		if _hunt_hud.has_method("update_hunt_stats"):
			_hunt_hud.call("update_hunt_stats", _harvested_count, _deer_list.size(), "")
		if _hunt_hud.has_method("show_toast"):
			_hunt_hud.call(
				"show_toast",
				"%s — Quiver refilled & fresh deer herds spotted across the valley." % _get_time_of_day_name(),
				Color(0.92, 0.76, 0.42),
				4.0
			)


func _on_bow_equipped_from_rack(_bow_id: String, bow_name: String) -> void:
	if _hunt_hud != null and is_instance_valid(_hunt_hud) and _hunt_hud.has_method("show_toast"):
		_hunt_hud.call("show_toast", "Equipped %s" % bow_name, Color(0.92, 0.76, 0.40), 2.6)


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
		if terrain_builder.is_on_trail(x, z) or Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 9.0 or Vector2(x, z).distance_to(LODGE_POS_XZ) < LODGE_EXCLUSION_RADIUS:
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
		if Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 10.0 or Vector2(x, z).distance_to(LODGE_POS_XZ) < LODGE_EXCLUSION_RADIUS:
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
		if Vector2(x, z).distance_to(LODGE_POS_XZ) < LODGE_EXCLUSION_RADIUS:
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

	# Keep dirt hunter trail, lodge clearing, & player spawn overlook sightline clear!
	if terrain_builder.get_trail_distance(x, z) < 3.6:
		return false
	if Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 9.5:
		return false
	if Vector2(x, z).distance_to(LODGE_POS_XZ) < LODGE_EXCLUSION_RADIUS:
		return false
	# Open scenic viewing window from trailhead (3.5, 46) & lodge porch north into meadow
	if z > 4.0 and z < 49.0 and x > -7.5 and x < 11.5:
		return false

	# Avoid overlapping tree trunks
	var pos := Vector2(x, z)
	var min_sq := min_spacing * min_spacing
	for other in occupied:
		if pos.distance_squared_to(other) < min_sq:
			return false
	return true


func _spawn_wind_grass(parent: Node3D, rng: RandomNumberGenerator) -> void:
	var grass_mesh := _create_grass_mesh()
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
		# Denser lush grass around sunlit meadow, trail edges & mid-valley where the player hunts
		var x: float
		var z: float
		if rng.randf() < 0.72:
			x = rng.randf_range(-58.0, 58.0)
			z = rng.randf_range(-62.0, 56.0)
		else:
			x = rng.randf_range(-108.0, 108.0)
			z = rng.randf_range(-108.0, 108.0)

		if terrain_builder.is_in_creek(x, z) or terrain_builder.is_on_trail(x, z):
			continue
		# Keep cabin footprint & immediate porch apron free of grass poking through boards
		if Vector2(x, z).distance_to(LODGE_POS_XZ) < 9.4:
			continue
		var n := terrain_builder.get_normal_at(x, z)
		if n.y < 0.80:
			continue

		var y := terrain_builder.get_height_at(x, z) - 0.025
		var meadow_w := terrain_builder.get_meadow_weight(x, z)
		var sc_xz := rng.randf_range(0.82, 1.38)
		var sc_y := rng.randf_range(0.82, 1.16) * lerpf(0.86, 1.12, meadow_w)
		var yaw := rng.randf() * TAU
		var basis := _basis_aligned_to_normal(n, yaw).scaled(Vector3(sc_xz, sc_y, sc_xz))
		xforms.append(Transform3D(basis, Vector3(x, y, z)))

		# Richer natural sage / sunlit olive / warm dry-tip wild meadow palette
		var shade := rng.randf_range(0.85, 1.15)
		var meadow_olive := Color(0.39, 0.45, 0.21) * shade
		var meadow_sage := Color(0.31, 0.41, 0.22) * shade
		var forest_moss := Color(0.22, 0.32, 0.16) * shade
		var golden_dry := Color(0.55, 0.47, 0.24) * shade
		var meadow_mix := meadow_olive.lerp(meadow_sage, rng.randf() * 0.55)
		var c := forest_moss.lerp(meadow_mix, meadow_w)
		if rng.randf() < 0.22:
			c = c.lerp(golden_dry, rng.randf_range(0.35, 0.65))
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
		if Vector2(x, z).distance_to(PLAYER_SPAWN_XZ) < 6.5 or Vector2(x, z).distance_to(LODGE_POS_XZ) < LODGE_EXCLUSION_RADIUS:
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
	if _wildlife_root == null or not is_instance_valid(_wildlife_root):
		_wildlife_root = Node3D.new()
		_wildlife_root.name = "WildlifeHerds"
		add_child(_wildlife_root)
	else:
		for child in _wildlife_root.get_children():
			child.queue_free()

	var deer_scene: PackedScene = null
	if ResourceLoader.exists(DEER_SCENE_PATH):
		deer_scene = load(DEER_SCENE_PATH) as PackedScene

	# 8 Deer (3 Stags, 5 Does) in 3 natural herds, shifting across fresh grazing lanes each Time of Day!
	var herd_layouts := [
		# Phase 0: Golden Hour — Sunlit Central Meadow, West Creek, East Pine Glade
		[
			{"pos": Vector2(-5.5, -14.0), "stag": true,  "herd": 1, "yaw": 0.9},
			{"pos": Vector2(5.5, -4.5),   "stag": false, "herd": 1, "yaw": -1.2},
			{"pos": Vector2(-12.5, -21.0),"stag": false, "herd": 1, "yaw": 0.4},
			{"pos": Vector2(-34.0, -30.0),"stag": true,  "herd": 2, "yaw": -0.6},
			{"pos": Vector2(-41.0, -24.0),"stag": false, "herd": 2, "yaw": 1.1},
			{"pos": Vector2(-28.0, -39.0),"stag": false, "herd": 2, "yaw": 2.2},
			{"pos": Vector2(36.0, -7.0),  "stag": true,  "herd": 3, "yaw": -2.1},
			{"pos": Vector2(43.0, -14.5), "stag": false, "herd": 3, "yaw": -1.4},
		],
		# Phase 1: Twilight Dusk — Evening meadow graze & creek watering holes
		[
			{"pos": Vector2(2.5, -18.0),  "stag": true,  "herd": 1, "yaw": -0.7},
			{"pos": Vector2(-8.0, -11.5), "stag": false, "herd": 1, "yaw": 1.4},
			{"pos": Vector2(11.0, -23.0), "stag": false, "herd": 1, "yaw": -1.9},
			{"pos": Vector2(-24.0, -41.0),"stag": true,  "herd": 2, "yaw": 0.5},
			{"pos": Vector2(-32.0, -45.0),"stag": false, "herd": 2, "yaw": 1.8},
			{"pos": Vector2(-18.0, -49.0),"stag": false, "herd": 2, "yaw": -0.9},
			{"pos": Vector2(29.0, -26.0), "stag": true,  "herd": 3, "yaw": 2.4},
			{"pos": Vector2(38.5, -21.0), "stag": false, "herd": 3, "yaw": -2.6},
		],
		# Phase 2: Dawn Mist — Misty creek crossing & north meadow edge
		[
			{"pos": Vector2(-11.0, -26.0),"stag": true,  "herd": 1, "yaw": 0.3},
			{"pos": Vector2(-2.0, -31.0), "stag": false, "herd": 1, "yaw": -0.8},
			{"pos": Vector2(7.5, -27.5),  "stag": false, "herd": 1, "yaw": 1.9},
			{"pos": Vector2(-42.0, -18.0),"stag": true,  "herd": 2, "yaw": -1.1},
			{"pos": Vector2(-36.5, -12.0),"stag": false, "herd": 2, "yaw": 0.7},
			{"pos": Vector2(-47.0, -25.0),"stag": false, "herd": 2, "yaw": 2.1},
			{"pos": Vector2(26.0, -2.0),  "stag": true,  "herd": 3, "yaw": -1.8},
			{"pos": Vector2(34.0, -11.0), "stag": false, "herd": 3, "yaw": 1.2},
		],
		# Phase 3: High Morning — Shaded woodland borders & sunlit central clearing
		[
			{"pos": Vector2(-16.0, -8.5), "stag": true,  "herd": 1, "yaw": -0.4},
			{"pos": Vector2(-8.5, -19.5), "stag": false, "herd": 1, "yaw": 1.1},
			{"pos": Vector2(12.0, -12.0), "stag": false, "herd": 1, "yaw": -2.2},
			{"pos": Vector2(-29.0, -34.0),"stag": true,  "herd": 2, "yaw": 0.9},
			{"pos": Vector2(-38.0, -38.0),"stag": false, "herd": 2, "yaw": -1.5},
			{"pos": Vector2(-22.0, -28.0),"stag": false, "herd": 2, "yaw": 2.5},
			{"pos": Vector2(40.0, -19.0), "stag": true,  "herd": 3, "yaw": -2.5},
			{"pos": Vector2(32.5, -28.5), "stag": false, "herd": 3, "yaw": 0.6},
		],
	]
	var herd_specs: Array = herd_layouts[posmod(_time_of_day_index, herd_layouts.size())]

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

		_wildlife_root.add_child(deer)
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
				# Set initial yaw before add_child so PlayerController._ready() captures it into _yaw
				_player.rotation.y = deg_to_rad(PLAYER_SPAWN_YAW_DEG)
				add_child(_player)
				var spawn_y := terrain_builder.get_height_at(PLAYER_SPAWN_XZ.x, PLAYER_SPAWN_XZ.y)
				_player.global_position = Vector3(PLAYER_SPAWN_XZ.x, spawn_y + 0.18, PLAYER_SPAWN_XZ.y)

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
	return _create_grass_mesh()


func _create_grass_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Lush 7-blade curved meadow grass tuft (varied 0.18..0.34m heights, 3 curved segments per blade,
	# radiating organically outward so the meadow reads soft, verdant, and natural instead of spiky)
	const BLADE_SPECS := [
		{"ang": 0.12, "rad": 0.025, "h": 0.34, "w": 0.026, "arch": 0.15},
		{"ang": 1.04, "rad": 0.068, "h": 0.27, "w": 0.024, "arch": 0.19},
		{"ang": 1.92, "rad": 0.048, "h": 0.31, "w": 0.025, "arch": 0.16},
		{"ang": 2.86, "rad": 0.082, "h": 0.22, "w": 0.022, "arch": 0.21},
		{"ang": 3.74, "rad": 0.056, "h": 0.29, "w": 0.024, "arch": 0.17},
		{"ang": 4.68, "rad": 0.075, "h": 0.18, "w": 0.021, "arch": 0.22},
		{"ang": 5.56, "rad": 0.042, "h": 0.25, "w": 0.023, "arch": 0.18},
	]

	for spec in BLADE_SPECS:
		var ang: float = float(spec["ang"])
		var rad: float = float(spec["rad"])
		var h: float = float(spec["h"])
		var w: float = float(spec["w"])
		var arch: float = float(spec["arch"])

		var out_dir := Vector3(cos(ang), 0.0, sin(ang))
		var side_dir := Vector3(-out_dir.z, 0.0, out_dir.x)
		var base_c := out_dir * rad

		# 3 arched cross-sections + graceful drooping tip (UV.y = 0 at root -> 1 at tip)
		var c0 := base_c
		var c1 := base_c + out_dir * (arch * 0.22) + Vector3(0.0, h * 0.36, 0.0)
		var c2 := base_c + out_dir * (arch * 0.62) + Vector3(0.0, h * 0.74, 0.0)
		var tip := base_c + out_dir * arch + Vector3(0.0, h * 0.96, 0.0)

		var w0 := side_dir * w
		var w1 := side_dir * (w * 0.76)
		var w2 := side_dir * (w * 0.42)

		var n0 := (Vector3.UP + out_dir * 0.18).normalized()
		var n1 := (Vector3.UP + out_dir * 0.35).normalized()
		var n2 := (Vector3.UP + out_dir * 0.55).normalized()

		# Lower quad (0 -> 1)
		st.set_normal(n0); st.set_uv(Vector2(0.0, 0.0));  st.add_vertex(c0 - w0)
		st.set_normal(n0); st.set_uv(Vector2(1.0, 0.0));  st.add_vertex(c0 + w0)
		st.set_normal(n1); st.set_uv(Vector2(1.0, 0.36)); st.add_vertex(c1 + w1)

		st.set_normal(n0); st.set_uv(Vector2(0.0, 0.0));  st.add_vertex(c0 - w0)
		st.set_normal(n1); st.set_uv(Vector2(1.0, 0.36)); st.add_vertex(c1 + w1)
		st.set_normal(n1); st.set_uv(Vector2(0.0, 0.36)); st.add_vertex(c1 - w1)

		# Mid quad (1 -> 2)
		st.set_normal(n1); st.set_uv(Vector2(0.0, 0.36)); st.add_vertex(c1 - w1)
		st.set_normal(n1); st.set_uv(Vector2(1.0, 0.36)); st.add_vertex(c1 + w1)
		st.set_normal(n2); st.set_uv(Vector2(1.0, 0.74)); st.add_vertex(c2 + w2)

		st.set_normal(n1); st.set_uv(Vector2(0.0, 0.36)); st.add_vertex(c1 - w1)
		st.set_normal(n2); st.set_uv(Vector2(1.0, 0.74)); st.add_vertex(c2 + w2)
		st.set_normal(n2); st.set_uv(Vector2(0.0, 0.74)); st.add_vertex(c2 - w2)

		# Arched tip triangle (2 -> tip)
		st.set_normal(n2); st.set_uv(Vector2(0.0, 0.74)); st.add_vertex(c2 - w2)
		st.set_normal(n2); st.set_uv(Vector2(1.0, 0.74)); st.add_vertex(c2 + w2)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0.5, 1.0)); st.add_vertex(tip)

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
	float wave = sin(TIME * 1.45 + world_origin.x * 0.20 + world_origin.z * 0.16) * 0.65
		+ sin(TIME * 2.85 + world_origin.x * 0.48 - world_origin.z * 0.38) * 0.35;
	float bend = UV.y * UV.y;
	VERTEX.x += wave * 0.075 * bend;
	VERTEX.z += wave * 0.048 * bend;
	VERTEX.y -= abs(wave) * 0.014 * bend;
}

void fragment() {
	vec3 root_col = v_tint * 0.46;
	vec3 mid_col = v_tint * 1.04;
	vec3 golden_tip = mix(v_tint * 1.24, vec3(0.60, 0.53, 0.25), 0.32);
	vec3 col = mix(root_col, mid_col, smoothstep(0.0, 0.55, v_height_t));
	col = mix(col, golden_tip, smoothstep(0.55, 1.0, v_height_t));
	ALBEDO = col;
	ROUGHNESS = 0.84;
	SPECULAR = 0.16;
	BACKLIGHT = vec3(0.28, 0.31, 0.13);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	return mat
