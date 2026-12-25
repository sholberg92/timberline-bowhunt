extends CanvasLayer
## Minimalist In-Game Pause Overlay (Layer 20, PROCESS_MODE_ALWAYS):
## Sleek dimmed atmospheric scrim + clean centered floating column (no bulky card clutter).

const CONTROLS_SCENE: PackedScene = preload("res://scenes/ui/controls_menu.tscn")
const GRAPHICS_SCENE: PackedScene = preload("res://scenes/ui/graphics_menu.tscn")
const FOREST_LEVEL_PATH := "res://scenes/forest_level.tscn"
const MAIN_MENU_PATH := "res://scenes/main_menu.tscn"

var _is_paused: bool = false
var _root_overlay: Control
var _pause_card: Control
var _controls_menu: Control
var _graphics_menu: Control


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_root_overlay.visible = false


func _build_ui() -> void:
	_root_overlay = ColorRect.new()
	_root_overlay.name = "PauseOverlay"
	_root_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root_overlay.color = Color(0.025, 0.04, 0.032, 0.72)
	_root_overlay.theme = TimberUITheme.build_theme()
	_root_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root_overlay)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root_overlay.add_child(center)
	_pause_card = center

	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(280, 0)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 10)
	center.add_child(vbox)

	var title := Label.new()
	title.text = "P A U S E D"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	TimberUITheme.apply_drop_shadow(title, 0.70)
	vbox.add_child(title)

	var rule_wrap := CenterContainer.new()
	vbox.add_child(rule_wrap)
	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(96, 1.5)
	rule.color = TimberUITheme.ACCENT_AMBER
	rule_wrap.add_child(rule)

	var top_gap := Control.new()
	top_gap.custom_minimum_size = Vector2(0, 12)
	vbox.add_child(top_gap)

	var resume_btn := Button.new()
	resume_btn.text = "Resume Hunt"
	resume_btn.custom_minimum_size = Vector2(280, 44)
	TimberUITheme.style_floating_nav_button(resume_btn, true, true)
	resume_btn.pressed.connect(func() -> void: set_paused(false))
	vbox.add_child(resume_btn)

	var controls_btn := Button.new()
	controls_btn.text = "Controls"
	controls_btn.custom_minimum_size = Vector2(280, 40)
	TimberUITheme.style_floating_nav_button(controls_btn, false, true)
	controls_btn.pressed.connect(_open_controls)
	vbox.add_child(controls_btn)

	var graphics_btn := Button.new()
	graphics_btn.text = "Graphics"
	graphics_btn.custom_minimum_size = Vector2(280, 40)
	TimberUITheme.style_floating_nav_button(graphics_btn, false, true)
	graphics_btn.pressed.connect(_open_graphics)
	vbox.add_child(graphics_btn)

	var mid_gap := Control.new()
	mid_gap.custom_minimum_size = Vector2(0, 4)
	vbox.add_child(mid_gap)
	vbox.add_child(TimberUITheme.make_hairline_divider(0.18))
	var mid_gap2 := Control.new()
	mid_gap2.custom_minimum_size = Vector2(0, 4)
	vbox.add_child(mid_gap2)

	var restart_btn := Button.new()
	restart_btn.text = "Restart Hunt"
	restart_btn.custom_minimum_size = Vector2(280, 40)
	TimberUITheme.style_floating_nav_button(restart_btn, false, true)
	restart_btn.pressed.connect(_on_restart_hunt)
	vbox.add_child(restart_btn)

	var menu_btn := Button.new()
	menu_btn.text = "Main Menu"
	menu_btn.custom_minimum_size = Vector2(280, 40)
	TimberUITheme.style_floating_nav_button(menu_btn, false, true)
	menu_btn.pressed.connect(_on_main_menu)
	vbox.add_child(menu_btn)

	# Embedded sub-menus
	_controls_menu = CONTROLS_SCENE.instantiate()
	_controls_menu.visible = false
	_controls_menu.connect("closed", _close_submenus)
	_root_overlay.add_child(_controls_menu)

	_graphics_menu = GRAPHICS_SCENE.instantiate()
	_graphics_menu.visible = false
	_graphics_menu.connect("closed", _close_submenus)
	_root_overlay.add_child(_graphics_menu)

	TimberUITheme.wire_button_sounds(_root_overlay)


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("pause_menu"):
		return

	if _is_paused:
		if _controls_menu and _controls_menu.visible:
			if _controls_menu.has_method("is_capturing") and _controls_menu.is_capturing():
				return
			_close_submenus()
			get_viewport().set_input_as_handled()
			return
		if _graphics_menu and _graphics_menu.visible:
			_close_submenus()
			get_viewport().set_input_as_handled()
			return
		set_paused(false)
		get_viewport().set_input_as_handled()
	else:
		set_paused(true)
		get_viewport().set_input_as_handled()


func set_paused(paused: bool) -> void:
	_is_paused = paused
	if not paused:
		_close_submenus()
	_root_overlay.visible = paused
	get_tree().paused = paused
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if paused else Input.MOUSE_MODE_CAPTURED
	if AudioManager:
		AudioManager.play_2d("ui_click", -6.0, 0.95 if paused else 1.05)


func _open_controls() -> void:
	_pause_card.visible = false
	_graphics_menu.visible = false
	_controls_menu.visible = true


func _open_graphics() -> void:
	_pause_card.visible = false
	_controls_menu.visible = false
	_graphics_menu.visible = true


func _close_submenus() -> void:
	if _controls_menu and _controls_menu.has_method("cancel_capture"):
		_controls_menu.cancel_capture()
	_controls_menu.visible = false
	_graphics_menu.visible = false
	_pause_card.visible = true


func _on_restart_hunt() -> void:
	_is_paused = false
	_root_overlay.visible = false
	get_tree().paused = false
	if SceneLoader:
		SceneLoader.load_scene(FOREST_LEVEL_PATH)
	else:
		get_tree().change_scene_to_file(FOREST_LEVEL_PATH)


func _on_main_menu() -> void:
	_is_paused = false
	_root_overlay.visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if SceneLoader:
		SceneLoader.load_scene(MAIN_MENU_PATH)
	else:
		get_tree().change_scene_to_file(MAIN_MENU_PATH)
