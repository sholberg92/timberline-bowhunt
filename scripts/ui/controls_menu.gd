extends Control
## Controls & Keybindings Remapping Menu for Timberline: Bowhunt.
## Works cleanly in both the Main Menu and inside the paused Pause Menu.

signal closed()

var _mouse_sens_slider: HSlider
var _mouse_sens_value: Label
var _aim_sens_slider: HSlider
var _aim_sens_value: Label
var _invert_y_check: CheckButton
var _status_label: Label

var _binding_buttons: Dictionary = {} # action: String -> Button
var _capturing_action: String = ""
var _syncing_ui: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = TimberUITheme.build_theme()
	_build_ui()
	_sync_from_settings()
	if GameSettings and not GameSettings.controls_changed.is_connected(_sync_from_settings):
		GameSettings.controls_changed.connect(_sync_from_settings)


func is_capturing() -> bool:
	return _capturing_action != ""


func cancel_capture() -> void:
	if _capturing_action != "":
		_capturing_action = ""
		_refresh_binding_buttons()
		if _status_label:
			_status_label.text = "Click any binding to reassign. Press ESC to cancel."
			_status_label.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)


func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(780, 620)
	panel.add_theme_stylebox_override(
		"panel",
		TimberUITheme.make_panel_style(TimberUITheme.PANEL_BG_DARK, TimberUITheme.BORDER_MOSS_BRIGHT, 1, 8, 28, 22)
	)
	center.add_child(panel)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 14)
	panel.add_child(root_vbox)

	# --- Header ---
	var header_box := VBoxContainer.new()
	header_box.add_theme_constant_override("separation", 4)
	root_vbox.add_child(header_box)

	var title := Label.new()
	title.text = "CONTROLS & KEYBINDINGS"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	header_box.add_child(title)

	_status_label = Label.new()
	_status_label.text = "Click any binding to reassign. Press ESC to cancel."
	_status_label.add_theme_font_size_override("font_size", 14)
	_status_label.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	header_box.add_child(_status_label)

	root_vbox.add_child(HSeparator.new())

	# --- Scrollable Content ---
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_vbox.add_child(scroll)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 10)
	scroll.add_child(content)

	# Mouse Section
	content.add_child(_make_section_header("MOUSE & AIMING"))

	# Mouse Sensitivity
	var sens_row := _make_slider_row("Mouse Sensitivity", 0.05, 0.80, 0.01)
	_mouse_sens_slider = sens_row["slider"]
	_mouse_sens_value = sens_row["value_label"]
	_mouse_sens_slider.value_changed.connect(_on_mouse_sens_changed)
	content.add_child(sens_row["container"])

	# Aim Sensitivity Multiplier
	var aim_row := _make_slider_row("Aim Sensitivity Multiplier", 0.15, 1.00, 0.01)
	_aim_sens_slider = aim_row["slider"]
	_aim_sens_value = aim_row["value_label"]
	_aim_sens_slider.value_changed.connect(_on_aim_sens_changed)
	content.add_child(aim_row["container"])

	# Invert Y-Axis
	var invert_row := HBoxContainer.new()
	invert_row.custom_minimum_size = Vector2(0, 38)
	var invert_lbl := Label.new()
	invert_lbl.text = "Invert Y-Axis"
	invert_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	invert_row.add_child(invert_lbl)

	_invert_y_check = CheckButton.new()
	_invert_y_check.text = "Off"
	_invert_y_check.toggled.connect(_on_invert_y_toggled)
	invert_row.add_child(_invert_y_check)
	content.add_child(invert_row)

	var sep2 := HSeparator.new()
	content.add_child(sep2)

	# Keybindings Section
	content.add_child(_make_section_header("ACTION KEYBINDINGS"))

	var bindings_list := VBoxContainer.new()
	bindings_list.add_theme_constant_override("separation", 6)
	content.add_child(bindings_list)

	for action in GameSettings.REMAP_ACTIONS:
		var row_panel := PanelContainer.new()
		row_panel.add_theme_stylebox_override(
			"panel",
			TimberUITheme.make_panel_style(Color(0.09, 0.13, 0.10, 0.65), Color(0.28, 0.38, 0.28, 0.35), 1, 5, 12, 6)
		)
		bindings_list.add_child(row_panel)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		row_panel.add_child(row)

		var action_lbl := Label.new()
		action_lbl.text = str(GameSettings.ACTION_LABELS.get(action, action))
		action_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(action_lbl)

		var bind_btn := Button.new()
		bind_btn.custom_minimum_size = Vector2(260, 36)
		bind_btn.text = GameSettings.get_action_key_label(action)
		bind_btn.pressed.connect(_on_bind_button_pressed.bind(action))
		row.add_child(bind_btn)

		_binding_buttons[action] = bind_btn

	root_vbox.add_child(HSeparator.new())

	# --- Bottom Bar ---
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 12)
	root_vbox.add_child(bottom)

	var reset_btn := Button.new()
	reset_btn.text = "Reset Defaults"
	reset_btn.custom_minimum_size = Vector2(165, 42)
	reset_btn.pressed.connect(_on_reset_pressed)
	bottom.add_child(reset_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(spacer)

	var back_btn := Button.new()
	back_btn.text = "Back"
	back_btn.custom_minimum_size = Vector2(140, 42)
	TimberUITheme.style_primary_button(back_btn)
	back_btn.pressed.connect(_on_back_pressed)
	bottom.add_child(back_btn)

	TimberUITheme.wire_button_sounds(self)


func _make_section_header(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	return lbl


func _make_slider_row(label_text: String, min_v: float, max_v: float, step_v: float) -> Dictionary:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 38)
	row.add_theme_constant_override("separation", 14)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(lbl)

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.custom_minimum_size = Vector2(220, 24)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)

	var val_lbl := Label.new()
	val_lbl.custom_minimum_size = Vector2(64, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	val_lbl.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	row.add_child(val_lbl)

	return {"container": row, "slider": slider, "value_label": val_lbl}


func _sync_from_settings() -> void:
	_syncing_ui = true
	var ms := float(GameSettings.controls.get("mouse_sensitivity", 0.22))
	var am := float(GameSettings.controls.get("aim_sensitivity_mult", 0.45))
	var inv := bool(GameSettings.controls.get("invert_y", false))

	if _mouse_sens_slider:
		_mouse_sens_slider.value = ms
		_mouse_sens_value.text = "%.2f" % ms
	if _aim_sens_slider:
		_aim_sens_slider.value = am
		_aim_sens_value.text = "%d%%" % int(round(am * 100.0))
	if _invert_y_check:
		_invert_y_check.button_pressed = inv
		_invert_y_check.text = "On" if inv else "Off"

	_refresh_binding_buttons()
	_syncing_ui = false


func _refresh_binding_buttons() -> void:
	for action in _binding_buttons.keys():
		var btn: Button = _binding_buttons[action]
		if action == _capturing_action:
			btn.text = "Press key or mouse button... (ESC cancels)"
			btn.add_theme_stylebox_override("normal", TimberUITheme.make_accent_button_style(true))
			btn.add_theme_color_override("font_color", Color(1.0, 0.96, 0.84, 1.0))
		else:
			btn.text = GameSettings.get_action_key_label(action)
			btn.remove_theme_stylebox_override("normal")
			btn.remove_theme_color_override("font_color")


func _on_mouse_sens_changed(val: float) -> void:
	if _mouse_sens_value:
		_mouse_sens_value.text = "%.2f" % val
	if _syncing_ui:
		return
	GameSettings.set_control_option("mouse_sensitivity", val)


func _on_aim_sens_changed(val: float) -> void:
	if _aim_sens_value:
		_aim_sens_value.text = "%d%%" % int(round(val * 100.0))
	if _syncing_ui:
		return
	GameSettings.set_control_option("aim_sensitivity_mult", val)


func _on_invert_y_toggled(toggled_on: bool) -> void:
	if _invert_y_check:
		_invert_y_check.text = "On" if toggled_on else "Off"
	if _syncing_ui:
		return
	GameSettings.set_control_option("invert_y", toggled_on)


func _on_bind_button_pressed(action: String) -> void:
	_capturing_action = action
	_refresh_binding_buttons()
	if _status_label:
		var action_name := str(GameSettings.ACTION_LABELS.get(action, action))
		_status_label.text = "Listening for '%s'... Press any key or mouse button (ESC cancels)." % action_name
		_status_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)


func _input(event: InputEvent) -> void:
	if not visible or _capturing_action == "":
		return
	if event is InputEventMouseMotion:
		return

	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed or ke.echo:
			return
		var code := ke.physical_keycode if ke.physical_keycode != KEY_NONE else ke.keycode
		if code == KEY_ESCAPE:
			cancel_capture()
			get_viewport().set_input_as_handled()
			return
		var clean_key := InputEventKey.new()
		clean_key.physical_keycode = code
		var target := _capturing_action
		_capturing_action = ""
		GameSettings.rebind_action(target, clean_key)
		_finish_capture(target)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return
		# Ignore mouse wheel scrolls
		if mb.button_index in [
			MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN,
			MOUSE_BUTTON_WHEEL_LEFT,
			MOUSE_BUTTON_WHEEL_RIGHT,
		]:
			return
		var clean_mb := InputEventMouseButton.new()
		clean_mb.button_index = mb.button_index
		var target := _capturing_action
		_capturing_action = ""
		GameSettings.rebind_action(target, clean_mb)
		_finish_capture(target)
		get_viewport().set_input_as_handled()


func _finish_capture(action: String) -> void:
	_refresh_binding_buttons()
	if _status_label:
		var action_name := str(GameSettings.ACTION_LABELS.get(action, action))
		var key_lbl := GameSettings.get_action_key_label(action)
		_status_label.text = "Bound '%s' to [%s]." % [action_name, key_lbl]
		_status_label.add_theme_color_override("font_color", TimberUITheme.STEALTH_GREEN)
	if AudioManager:
		AudioManager.play_2d("ui_click", -5.0, 1.08)


func _on_reset_pressed() -> void:
	cancel_capture()
	GameSettings.reset_controls_to_default()
	_sync_from_settings()
	if _status_label:
		_status_label.text = "All controls restored to wilderness defaults."
		_status_label.add_theme_color_override("font_color", TimberUITheme.STEALTH_GREEN)


func _on_back_pressed() -> void:
	cancel_capture()
	closed.emit()
