extends Node3D
## Main Menu for Timberline: Bowhunt featuring a live 3D golden-hour forest diorama backdrop,
## borderless floating left-aligned typography & navigation, and embedded Controls / Graphics overlays.

const CONTROLS_SCENE: PackedScene = preload("res://scenes/ui/controls_menu.tscn")
const GRAPHICS_SCENE: PackedScene = preload("res://scenes/ui/graphics_menu.tscn")
const PINE_MODEL_PATH := "res://assets/models/nature/pine_tree.glb"
const FOREST_LEVEL_PATH := "res://scenes/forest_level.tscn"

var _camera: Camera3D
var _world_env: WorldEnvironment
var _sun: DirectionalLight3D
var _cam_base_pos := Vector3(0.0, 2.7, 9.5)
var _cam_base_rot := Vector3(deg_to_rad(-4.5), deg_to_rad(6.0), 0.0)
var _time: float = 0.0

var _main_panel: Control
var _left_col: Control
var _overlay_backdrop: ColorRect
var _controls_menu: Control
var _graphics_menu: Control
var _entrance_elapsed: float = 0.0
const ENTRANCE_DURATION: float = 0.72


func _ready() -> void:
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if AudioManager:
		AudioManager.start_ambient_forest()

	_build_forest_diorama()
	_build_menu_ui()

	if GameSettings:
		GameSettings.apply_graphics(_world_env, _sun)
		if not GameSettings.graphics_changed.is_connected(_on_graphics_changed):
			GameSettings.graphics_changed.connect(_on_graphics_changed)
		_on_graphics_changed()


func _process(delta: float) -> void:
	_time += delta
	if _camera:
		var sway_x := sin(_time * 0.24) * 0.42
		var sway_y := sin(_time * 0.37 + 0.8) * 0.14
		_camera.position = _cam_base_pos + Vector3(sway_x, sway_y, cos(_time * 0.19) * 0.22)
		_camera.rotation = _cam_base_rot + Vector3(
			sin(_time * 0.21) * 0.012,
			cos(_time * 0.16) * 0.025,
			sin(_time * 0.18) * 0.004
		)

	# Smooth floating entrance fade (preserve MarginContainer's 84px left inset!)
	if _entrance_elapsed < ENTRANCE_DURATION and _main_panel:
		_entrance_elapsed = minf(ENTRANCE_DURATION, _entrance_elapsed + delta)
		var t := smoothstep(0.0, 1.0, _entrance_elapsed / ENTRANCE_DURATION)
		_main_panel.modulate.a = t
		_main_panel.position.x = lerpf(-18.0, 0.0, t)


func _unhandled_input(event: InputEvent) -> void:
	if not (event.is_action_pressed("pause_menu") or event.is_action_pressed("ui_cancel")):
		return
	if _controls_menu and _controls_menu.visible:
		if _controls_menu.has_method("is_capturing") and _controls_menu.is_capturing():
			return
		_close_submenus()
		get_viewport().set_input_as_handled()
	elif _graphics_menu and _graphics_menu.visible:
		_close_submenus()
		get_viewport().set_input_as_handled()


func _on_graphics_changed() -> void:
	if _camera and GameSettings:
		var base_fov := float(GameSettings.graphics.get("fov", 72.0))
		_camera.fov = clampf(base_fov - 12.0, 48.0, 78.0)


func _build_forest_diorama() -> void:
	# --- Golden-Hour Environment ---
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.14, 0.22, 0.30)
	sky_mat.sky_horizon_color = Color(0.76, 0.56, 0.36)
	sky_mat.ground_bottom_color = Color(0.06, 0.08, 0.06)
	sky_mat.ground_horizon_color = Color(0.32, 0.28, 0.21)
	sky_mat.sun_angle_max = 28.0
	sky_mat.sun_curve = 0.09

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.fog_enabled = true
	env.fog_light_color = Color(0.64, 0.54, 0.40)
	env.fog_light_energy = 0.72
	env.fog_density = 0.016
	env.fog_aerial_perspective = 0.65
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.022
	env.volumetric_fog_albedo = Color(0.76, 0.66, 0.52)
	env.volumetric_fog_emission = Color(0.14, 0.10, 0.06)
	env.volumetric_fog_emission_energy = 0.25
	env.volumetric_fog_anisotropy = 0.55
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_bloom = 0.18
	env.ssao_enabled = true

	_world_env = WorldEnvironment.new()
	_world_env.name = "DioramaEnvironment"
	_world_env.environment = env
	add_child(_world_env)

	# --- Low Golden Sun ---
	_sun = DirectionalLight3D.new()
	_sun.name = "GoldenHourSun"
	_sun.light_color = Color(1.0, 0.80, 0.54)
	_sun.light_energy = 2.35
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 140.0
	_sun.rotation_degrees = Vector3(-16.0, -34.0, 0.0)
	add_child(_sun)

	# --- Camera ---
	_camera = Camera3D.new()
	_camera.name = "DioramaCamera"
	_camera.position = _cam_base_pos
	_camera.rotation = _cam_base_rot
	_camera.fov = 58.0
	_camera.far = 260.0
	_camera.current = true
	add_child(_camera)

	# --- Rolling Forest Floor ---
	var ground_mesh := _build_terrain_mesh(150.0, 40)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.14, 0.19, 0.11)
	ground_mat.roughness = 0.94
	var ground := MeshInstance3D.new()
	ground.name = "ForestFloor"
	ground.mesh = ground_mesh
	ground.material_override = ground_mat
	add_child(ground)

	# --- Distant Silhouette Ridges ---
	var ridge_mat := StandardMaterial3D.new()
	ridge_mat.albedo_color = Color(0.08, 0.12, 0.11)
	ridge_mat.roughness = 0.98
	var ridge_specs := [
		[Vector3(-34.0, 4.0, -78.0), Vector3(68.0, 22.0, 26.0), 12.0],
		[Vector3(24.0, 6.0, -92.0), Vector3(84.0, 28.0, 32.0), -8.0],
		[Vector3(62.0, 3.0, -64.0), Vector3(52.0, 18.0, 24.0), -18.0],
		[Vector3(-62.0, 2.0, -56.0), Vector3(48.0, 16.0, 22.0), 22.0],
	]
	for spec in ridge_specs:
		var hill := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.18
		cone.bottom_radius = 0.55
		cone.height = 1.0
		cone.radial_segments = 14
		hill.mesh = cone
		hill.material_override = ridge_mat
		hill.position = spec[0]
		hill.scale = spec[1]
		hill.rotation_degrees.y = float(spec[2])
		add_child(hill)

	# --- Scatter Pines (use GLB if available, else procedural pines) ---
	var pine_scene: PackedScene = null
	if ResourceLoader.exists(PINE_MODEL_PATH):
		pine_scene = load(PINE_MODEL_PATH) as PackedScene

	var rng := RandomNumberGenerator.new()
	rng.seed = 481920
	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color(0.18, 0.12, 0.08)
	bark_mat.roughness = 0.95

	var foliage_mats: Array[StandardMaterial3D] = []
	for tint in [Color(0.08, 0.17, 0.10), Color(0.10, 0.20, 0.11), Color(0.07, 0.14, 0.09)]:
		var fm := StandardMaterial3D.new()
		fm.albedo_color = tint
		fm.roughness = 0.90
		foliage_mats.append(fm)

	var trees_root := Node3D.new()
	trees_root.name = "PineClearing"
	add_child(trees_root)

	for i in range(62):
		var angle := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(9.5, 58.0)
		var px := cos(angle) * dist
		var pz := sin(angle) * dist - 14.0
		if absf(px - 2.2) < 5.5 and pz > -24.0 and pz < 10.5:
			continue
		if pz > 12.0:
			continue
		var py := _sample_terrain_height(px, pz)
		var sc := rng.randf_range(0.85, 1.65)

		if pine_scene != null:
			var inst := pine_scene.instantiate()
			if inst is Node3D:
				var n3 := inst as Node3D
				n3.position = Vector3(px, py - 0.1, pz)
				n3.rotation.y = rng.randf_range(0.0, TAU)
				n3.scale = Vector3.ONE * sc
				trees_root.add_child(n3)
				continue

		var pine := _make_procedural_pine(bark_mat, foliage_mats[i % foliage_mats.size()], sc, rng)
		pine.position = Vector3(px, py - 0.1, pz)
		pine.rotation.y = rng.randf_range(0.0, TAU)
		trees_root.add_child(pine)

	# --- Foreground Fallen Log & Mossy Rocks ---
	var rock_mat := StandardMaterial3D.new()
	rock_mat.albedo_color = Color(0.22, 0.23, 0.21)
	rock_mat.roughness = 0.92

	var log_node := MeshInstance3D.new()
	var log_cyl := CylinderMesh.new()
	log_cyl.top_radius = 0.24
	log_cyl.bottom_radius = 0.30
	log_cyl.height = 4.6
	log_node.mesh = log_cyl
	log_node.material_override = bark_mat
	log_node.position = Vector3(4.2, _sample_terrain_height(4.2, -2.8) + 0.18, -2.8)
	log_node.rotation_degrees = Vector3(84.0, 26.0, 12.0)
	add_child(log_node)

	for r_pos in [Vector3(5.6, 0.0, -4.4), Vector3(-4.8, 0.0, -6.2), Vector3(1.8, 0.0, -10.5)]:
		var rock := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = rng.randf_range(0.45, 0.95)
		sm.height = sm.radius * 1.25
		sm.radial_segments = 10
		sm.rings = 6
		rock.mesh = sm
		rock.material_override = rock_mat
		rock.position = Vector3(r_pos.x, _sample_terrain_height(r_pos.x, r_pos.z) + 0.12, r_pos.z)
		rock.scale = Vector3(1.2, 0.65, 1.0)
		add_child(rock)

	# --- Drifting Golden Sunlit Dust Motes ---
	var motes := CPUParticles3D.new()
	motes.name = "SunlitMotes"
	motes.position = Vector3(2.0, 3.0, -2.0)
	motes.amount = 48
	motes.lifetime = 8.0
	motes.preprocess = 4.0
	motes.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	motes.emission_box_extents = Vector3(11.0, 3.5, 12.0)
	motes.gravity = Vector3(0.12, 0.04, -0.05)
	motes.initial_velocity_min = 0.05
	motes.initial_velocity_max = 0.22
	var mote_mesh := SphereMesh.new()
	mote_mesh.radius = 0.025
	mote_mesh.height = 0.05
	var mote_mat := StandardMaterial3D.new()
	mote_mat.albedo_color = Color(1.0, 0.86, 0.56, 0.65)
	mote_mat.emission_enabled = true
	mote_mat.emission = Color(1.0, 0.80, 0.44)
	mote_mat.emission_energy_multiplier = 1.4
	mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mote_mesh.material = mote_mat
	motes.mesh = mote_mesh
	add_child(motes)


func _sample_terrain_height(x: float, z: float) -> float:
	var h := sin(x * 0.065) * 0.85 + cos(z * 0.055) * 0.95 + sin((x + z) * 0.032) * 1.15
	var r := Vector2(x, z + 10.0).length()
	if r > 22.0:
		h += (r - 22.0) * 0.08
	return h - 0.6


func _build_terrain_mesh(size: float, subdivisions: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := size / float(subdivisions)
	var half := size * 0.5
	for iz in range(subdivisions):
		for ix in range(subdivisions):
			var x0 := -half + ix * step
			var z0 := -half + iz * step - 18.0
			var x1 := x0 + step
			var z1 := z0 + step
			var v00 := Vector3(x0, _sample_terrain_height(x0, z0), z0)
			var v10 := Vector3(x1, _sample_terrain_height(x1, z0), z0)
			var v01 := Vector3(x0, _sample_terrain_height(x0, z1), z1)
			var v11 := Vector3(x1, _sample_terrain_height(x1, z1), z1)
			st.add_vertex(v00)
			st.add_vertex(v10)
			st.add_vertex(v11)
			st.add_vertex(v00)
			st.add_vertex(v11)
			st.add_vertex(v01)
	st.generate_normals()
	return st.commit()


func _make_procedural_pine(
	bark_mat: Material,
	foliage_mat: Material,
	scale_factor: float,
	rng: RandomNumberGenerator
) -> Node3D:
	var root := Node3D.new()
	var trunk := MeshInstance3D.new()
	var t_mesh := CylinderMesh.new()
	t_mesh.top_radius = 0.09
	t_mesh.bottom_radius = 0.24
	t_mesh.height = 4.2
	t_mesh.radial_segments = 7
	trunk.mesh = t_mesh
	trunk.material_override = bark_mat
	trunk.position.y = 2.1
	root.add_child(trunk)

	var tier_heights := [2.3, 3.8, 5.2, 6.5]
	var tier_radii := [2.15, 1.72, 1.25, 0.72]
	var tier_lens := [2.5, 2.3, 2.0, 1.85]
	for i in range(4):
		var cone_inst := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = tier_radii[i] * rng.randf_range(0.92, 1.08)
		cone.height = tier_lens[i]
		cone.radial_segments = 8
		cone_inst.mesh = cone
		cone_inst.material_override = foliage_mat
		cone_inst.position.y = tier_heights[i]
		cone_inst.rotation.y = i * 0.7
		root.add_child(cone_inst)

	root.scale = Vector3.ONE * scale_factor
	return root


func _build_menu_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "MainMenuUI"
	canvas.layer = 5
	add_child(canvas)

	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.theme = TimberUITheme.build_theme()
	canvas.add_child(root)

	# --- Subtle Left-Side Horizontal Gradient Scrim (lets the golden-hour forest breathe!) ---
	var grad := Gradient.new()
	grad.colors = PackedColorArray([
		Color(0.025, 0.04, 0.032, 0.84),
		Color(0.03, 0.048, 0.038, 0.48),
		Color(0.03, 0.048, 0.038, 0.0),
	])
	grad.offsets = PackedFloat32Array([0.0, 0.34, 0.66])
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill_from = Vector2(0.0, 0.5)
	grad_tex.fill_to = Vector2(1.0, 0.5)
	grad_tex.width = 256
	grad_tex.height = 16

	var scrim := TextureRect.new()
	scrim.texture = grad_tex
	scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scrim.stretch_mode = TextureRect.STRETCH_SCALE
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scrim)

	# --- Floating Left-Aligned Typography & Minimalist Navigation Stack (NO enclosing card box) ---
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 84)
	margin.add_theme_constant_override("margin_top", 64)
	margin.add_theme_constant_override("margin_bottom", 40)
	margin.add_theme_constant_override("margin_right", 64)
	margin.modulate.a = 0.0
	root.add_child(margin)
	_main_panel = margin

	var left_col := VBoxContainer.new()
	left_col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	left_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_col.custom_minimum_size = Vector2(340, 0)
	left_col.add_theme_constant_override("separation", 6)
	margin.add_child(left_col)
	_left_col = left_col

	var top_spacer := Control.new()
	top_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_spacer.size_flags_stretch_ratio = 0.72
	left_col.add_child(top_spacer)

	var eyebrow := Label.new()
	eyebrow.text = "PACIFIC NORTHWEST ARCHERY"
	eyebrow.add_theme_font_size_override("font_size", 11)
	eyebrow.add_theme_color_override("font_color", Color(0.76, 0.80, 0.73, 0.82))
	TimberUITheme.apply_drop_shadow(eyebrow, 0.65)
	left_col.add_child(eyebrow)

	var title_lbl := Label.new()
	title_lbl.text = "TIMBERLINE"
	title_lbl.add_theme_font_size_override("font_size", 56)
	title_lbl.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	TimberUITheme.apply_drop_shadow(title_lbl, 0.72)
	left_col.add_child(title_lbl)

	var rule_wrap := HBoxContainer.new()
	left_col.add_child(rule_wrap)
	var accent_bar := ColorRect.new()
	accent_bar.custom_minimum_size = Vector2(138, 2)
	accent_bar.color = TimberUITheme.ACCENT_AMBER
	rule_wrap.add_child(accent_bar)

	var subtitle_lbl := Label.new()
	subtitle_lbl.text = "B O W H U N T"
	subtitle_lbl.add_theme_font_size_override("font_size", 20)
	subtitle_lbl.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	TimberUITheme.apply_drop_shadow(subtitle_lbl, 0.65)
	left_col.add_child(subtitle_lbl)

	var tagline := Label.new()
	tagline.text = "Patience. Breath. True Flight."
	tagline.add_theme_font_size_override("font_size", 14)
	tagline.add_theme_color_override("font_color", Color(0.78, 0.80, 0.75, 0.78))
	TimberUITheme.apply_drop_shadow(tagline, 0.60)
	left_col.add_child(tagline)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 26)
	left_col.add_child(gap)

	# Minimalist Left-Aligned Navigation Buttons
	var btn_stack := VBoxContainer.new()
	btn_stack.custom_minimum_size = Vector2(274, 0)
	btn_stack.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	btn_stack.add_theme_constant_override("separation", 8)
	left_col.add_child(btn_stack)

	var play_btn := Button.new()
	play_btn.text = "Enter the Woods"
	play_btn.custom_minimum_size = Vector2(274, 46)
	play_btn.add_theme_font_size_override("font_size", 17)
	TimberUITheme.style_floating_nav_button(play_btn, true, false)
	play_btn.pressed.connect(_on_enter_woods)
	btn_stack.add_child(play_btn)

	var controls_btn := Button.new()
	controls_btn.text = "Controls"
	controls_btn.custom_minimum_size = Vector2(274, 40)
	TimberUITheme.style_floating_nav_button(controls_btn, false, false)
	controls_btn.pressed.connect(_on_open_controls)
	btn_stack.add_child(controls_btn)

	var graphics_btn := Button.new()
	graphics_btn.text = "Graphics"
	graphics_btn.custom_minimum_size = Vector2(274, 40)
	TimberUITheme.style_floating_nav_button(graphics_btn, false, false)
	graphics_btn.pressed.connect(_on_open_graphics)
	btn_stack.add_child(graphics_btn)

	var quit_btn := Button.new()
	quit_btn.text = "Quit"
	quit_btn.custom_minimum_size = Vector2(274, 40)
	TimberUITheme.style_floating_nav_button(quit_btn, false, false)
	quit_btn.pressed.connect(_on_quit)
	btn_stack.add_child(quit_btn)

	var bot_spacer := Control.new()
	bot_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bot_spacer.size_flags_stretch_ratio = 1.0
	left_col.add_child(bot_spacer)

	var footer := Label.new()
	footer.text = "Headphones recommended"
	footer.add_theme_font_size_override("font_size", 11)
	footer.add_theme_color_override("font_color", Color(0.66, 0.70, 0.64, 0.56))
	TimberUITheme.apply_drop_shadow(footer, 0.50)
	left_col.add_child(footer)

	# --- Sub-Menu Overlay Backdrop ---
	_overlay_backdrop = ColorRect.new()
	_overlay_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay_backdrop.color = Color(0.025, 0.04, 0.032, 0.68)
	_overlay_backdrop.visible = false
	root.add_child(_overlay_backdrop)

	_controls_menu = CONTROLS_SCENE.instantiate()
	_controls_menu.visible = false
	_controls_menu.connect("closed", _close_submenus)
	_overlay_backdrop.add_child(_controls_menu)

	_graphics_menu = GRAPHICS_SCENE.instantiate()
	_graphics_menu.visible = false
	_graphics_menu.connect("closed", _close_submenus)
	_overlay_backdrop.add_child(_graphics_menu)

	TimberUITheme.wire_button_sounds(root)


func _on_enter_woods() -> void:
	if SceneLoader:
		SceneLoader.load_scene(FOREST_LEVEL_PATH)
	else:
		get_tree().change_scene_to_file(FOREST_LEVEL_PATH)


func _on_open_controls() -> void:
	_overlay_backdrop.visible = true
	_controls_menu.visible = true
	_graphics_menu.visible = false
	_main_panel.visible = false


func _on_open_graphics() -> void:
	_overlay_backdrop.visible = true
	_graphics_menu.visible = true
	_controls_menu.visible = false
	_main_panel.visible = false


func _close_submenus() -> void:
	if _controls_menu and _controls_menu.has_method("cancel_capture"):
		_controls_menu.cancel_capture()
	_overlay_backdrop.visible = false
	_controls_menu.visible = false
	_graphics_menu.visible = false
	_main_panel.visible = true


func _on_quit() -> void:
	get_tree().quit()
