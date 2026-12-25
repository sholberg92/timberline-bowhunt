extends Node
## Global settings manager for Graphics, Audio, Controls Remapping, and persistence.

signal graphics_changed()
signal controls_changed()
signal foliage_density_changed(density: float)

const SETTINGS_PATH := "user://settings.cfg"

const REMAP_ACTIONS: Array[String] = [
	"move_forward",
	"move_back",
	"move_left",
	"move_right",
	"sprint",
	"crouch",
	"slow_walk",
	"jump",
	"toggle_camera",
	"nock_arrow",
	"draw_bow",
	"aim_focus",
	"hold_breath",
	"cancel_draw",
	"interact",
]

const ACTION_LABELS: Dictionary = {
	"move_forward": "Move Forward",
	"move_back": "Move Backward",
	"move_left": "Move Left",
	"move_right": "Move Right",
	"sprint": "Sprint",
	"crouch": "Crouch / Stealth",
	"slow_walk": "Slow Stalk",
	"jump": "Jump",
	"toggle_camera": "Switch View (1P / 3P)",
	"nock_arrow": "Pull & Nock Arrow",
	"draw_bow": "Draw / Release Bow",
	"aim_focus": "Aim Focus",
	"hold_breath": "Hold Breath (While Aiming)",
	"cancel_draw": "Let Down / Cancel Draw",
	"interact": "Interact (Lodge / Bows)",
}

const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1280, 720),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
	Vector2i(2560, 1440),
]

const PRESETS: Dictionary = {
	"Low": {
		"render_scale": 0.75,
		"msaa": 0,
		"shadow_quality": 0,
		"ssao": false,
		"sdfgi": false,
		"volumetric_fog": false,
		"glow": false,
		"foliage_density": 0.35,
	},
	"Medium": {
		"render_scale": 0.9,
		"msaa": 1,
		"shadow_quality": 1,
		"ssao": true,
		"sdfgi": false,
		"volumetric_fog": true,
		"glow": true,
		"foliage_density": 0.65,
	},
	"High": {
		"render_scale": 1.0,
		"msaa": 2,
		"shadow_quality": 2,
		"ssao": true,
		"sdfgi": false,
		"volumetric_fog": true,
		"glow": true,
		"foliage_density": 1.0,
	},
	"Ultra": {
		"render_scale": 1.0,
		"msaa": 3,
		"shadow_quality": 3,
		"ssao": true,
		"sdfgi": true,
		"volumetric_fog": true,
		"glow": true,
		"foliage_density": 1.0,
	},
}

var graphics: Dictionary = {
	"preset": "High",
	"window_mode": 0, # 0=Windowed, 1=Borderless Fullscreen, 2=Exclusive Fullscreen
	"resolution_index": 0,
	"vsync": true,
	"render_scale": 1.0,
	"msaa": 2, # 0=Off, 1=2x, 2=4x, 3=8x
	"shadow_quality": 2, # 0=Low, 1=Med, 2=High, 3=Ultra
	"ssao": true,
	"sdfgi": false,
	"volumetric_fog": true,
	"glow": true,
	"foliage_density": 1.0,
	"fov": 72.0,
}

var controls: Dictionary = {
	"mouse_sensitivity": 0.22,
	"aim_sensitivity_mult": 0.45,
	"invert_y": false,
}

var audio: Dictionary = {
	"master_volume": 0.85,
	"sfx_volume": 0.9,
	"ambient_volume": 0.75,
}

var _default_events: Dictionary = {}


func _ready() -> void:
	_capture_default_bindings()
	load_settings()
	apply_graphics()


func _capture_default_bindings() -> void:
	for action in REMAP_ACTIONS:
		if InputMap.has_action(action):
			var evs := InputMap.action_get_events(action)
			if evs.size() > 0:
				_default_events[action] = evs[0].duplicate()


func apply_preset(preset_name: String) -> void:
	if not PRESETS.has(preset_name):
		return
	graphics["preset"] = preset_name
	var data: Dictionary = PRESETS[preset_name]
	for k in data.keys():
		graphics[k] = data[k]
	apply_graphics()
	save_settings()


func set_graphics_option(key: String, value: Variant) -> void:
	graphics[key] = value
	if key != "preset" and key != "window_mode" and key != "resolution_index" and key != "vsync" and key != "fov":
		graphics["preset"] = "Custom"
	apply_graphics()
	save_settings()


func set_control_option(key: String, value: Variant) -> void:
	controls[key] = value
	controls_changed.emit()
	save_settings()


func apply_graphics(world_env: WorldEnvironment = null, sun: DirectionalLight3D = null) -> void:
	var is_headless := DisplayServer.get_name() == "headless"
	if not is_headless:
		# Window mode
		var mode: int = int(graphics.get("window_mode", 0))
		match mode:
			0:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
				var res_idx: int = clampi(int(graphics.get("resolution_index", 0)), 0, RESOLUTIONS.size() - 1)
				DisplayServer.window_set_size(RESOLUTIONS[res_idx])
			1:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
			2:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)

		# VSync
		DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_ENABLED if bool(graphics.get("vsync", true)) else DisplayServer.VSYNC_DISABLED
		)

	# Viewport render scale and MSAA
	var vp := get_viewport()
	if vp:
		vp.scaling_3d_scale = clampf(float(graphics.get("render_scale", 1.0)), 0.5, 1.0)
		var msaa_idx: int = clampi(int(graphics.get("msaa", 2)), 0, 3)
		match msaa_idx:
			0: vp.msaa_3d = Viewport.MSAA_DISABLED
			1: vp.msaa_3d = Viewport.MSAA_2X
			2: vp.msaa_3d = Viewport.MSAA_4X
			3: vp.msaa_3d = Viewport.MSAA_8X

	# Shadow atlas quality
	var shadow_q: int = clampi(int(graphics.get("shadow_quality", 2)), 0, 3)
	var shadow_sizes := [1024, 2048, 4096, 8192]
	RenderingServer.directional_shadow_atlas_set_size(shadow_sizes[shadow_q], true)

	# Apply to WorldEnvironment if provided or discoverable in active scene
	var env_node: WorldEnvironment = world_env
	if env_node == null and get_tree() and get_tree().current_scene:
		env_node = _find_node_of_type(get_tree().current_scene, "WorldEnvironment") as WorldEnvironment
	if env_node and env_node.environment:
		var env := env_node.environment
		env.ssao_enabled = bool(graphics.get("ssao", true))
		env.sdfgi_enabled = bool(graphics.get("sdfgi", false))
		env.volumetric_fog_enabled = bool(graphics.get("volumetric_fog", true))
		env.glow_enabled = bool(graphics.get("glow", true))

	var sun_node: DirectionalLight3D = sun
	if sun_node == null and get_tree() and get_tree().current_scene:
		sun_node = _find_node_of_type(get_tree().current_scene, "DirectionalLight3D") as DirectionalLight3D
	if sun_node:
		sun_node.shadow_enabled = shadow_q > 0
		sun_node.directional_shadow_max_distance = [60.0, 110.0, 160.0, 220.0][shadow_q]

	foliage_density_changed.emit(float(graphics.get("foliage_density", 1.0)))
	graphics_changed.emit()


func _find_node_of_type(root: Node, type_name: String) -> Node:
	if root.is_class(type_name):
		return root
	for child in root.get_children():
		var found := _find_node_of_type(child, type_name)
		if found:
			return found
	return null


func rebind_action(action: String, event: InputEvent) -> void:
	if not InputMap.has_action(action) or event == null:
		return

	# Check conflicts with other remappable actions (allow sprint & hold_breath to share)
	var new_sig := _event_signature(event)
	for other in REMAP_ACTIONS:
		if other == action:
			continue
		if _can_share_binding(action, other):
			continue
		var evs := InputMap.action_get_events(other)
		if evs.size() > 0 and _event_signature(evs[0]) == new_sig:
			# Swap bindings cleanly so no action becomes unbound
			var old_evs := InputMap.action_get_events(action)
			InputMap.action_erase_events(other)
			if old_evs.size() > 0:
				InputMap.action_add_event(other, old_evs[0])

	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, event)
	controls_changed.emit()
	save_settings()


func _can_share_binding(a: String, b: String) -> bool:
	return (a == "sprint" and b == "hold_breath") or (a == "hold_breath" and b == "sprint")


func reset_controls_to_default() -> void:
	for action in REMAP_ACTIONS:
		if _default_events.has(action):
			InputMap.action_erase_events(action)
			InputMap.action_add_event(action, _default_events[action].duplicate())
	controls["mouse_sensitivity"] = 0.22
	controls["aim_sensitivity_mult"] = 0.45
	controls["invert_y"] = false
	controls_changed.emit()
	save_settings()


func get_action_key_label(action: String) -> String:
	if not InputMap.has_action(action):
		return "Unbound"
	var evs := InputMap.action_get_events(action)
	if evs.is_empty():
		return "Unbound"
	var ev := evs[0]
	if ev is InputEventKey:
		var k := ev as InputEventKey
		var code := k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
		return OS.get_keycode_string(code)
	elif ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_LEFT: return "Left Click"
			MOUSE_BUTTON_RIGHT: return "Right Click"
			MOUSE_BUTTON_MIDDLE: return "Middle Click"
			MOUSE_BUTTON_XBUTTON1: return "Mouse 4"
			MOUSE_BUTTON_XBUTTON2: return "Mouse 5"
			_: return "Mouse %d" % mb.button_index
	return ev.as_text()


func _event_signature(ev: InputEvent) -> String:
	if ev is InputEventKey:
		var k := ev as InputEventKey
		var code := k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
		return "KEY_%d" % code
	elif ev is InputEventMouseButton:
		return "MB_%d" % (ev as InputEventMouseButton).button_index
	return ev.as_text()


func save_settings() -> void:
	var cfg := ConfigFile.new()
	for k in graphics.keys():
		cfg.set_value("graphics", k, graphics[k])
	for k in controls.keys():
		cfg.set_value("controls", k, controls[k])
	for k in audio.keys():
		cfg.set_value("audio", k, audio[k])
	for action in REMAP_ACTIONS:
		if InputMap.has_action(action):
			var evs := InputMap.action_get_events(action)
			if evs.size() > 0:
				var ev := evs[0]
				if ev is InputEventKey:
					var k := ev as InputEventKey
					var code := k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
					cfg.set_value("bindings", action, {"type": "key", "code": code})
				elif ev is InputEventMouseButton:
					cfg.set_value("bindings", action, {"type": "mouse", "button": (ev as InputEventMouseButton).button_index})
	cfg.save(SETTINGS_PATH)


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for k in graphics.keys():
		if cfg.has_section_key("graphics", k):
			graphics[k] = cfg.get_value("graphics", k, graphics[k])
	for k in controls.keys():
		if cfg.has_section_key("controls", k):
			controls[k] = cfg.get_value("controls", k, controls[k])
	for k in audio.keys():
		if cfg.has_section_key("audio", k):
			audio[k] = cfg.get_value("audio", k, audio[k])
	for action in REMAP_ACTIONS:
		if cfg.has_section_key("bindings", action):
			var d: Variant = cfg.get_value("bindings", action)
			if d is Dictionary:
				var ev: InputEvent = null
				if d.get("type") == "key":
					var ke := InputEventKey.new()
					ke.physical_keycode = int(d.get("code", 0))
					ev = ke
				elif d.get("type") == "mouse":
					var me := InputEventMouseButton.new()
					me.button_index = int(d.get("button", 1))
					ev = me
				if ev:
					InputMap.action_erase_events(action)
					InputMap.action_add_event(action, ev)
