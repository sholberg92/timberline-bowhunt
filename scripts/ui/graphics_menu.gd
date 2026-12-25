extends Control
## Clean Minimalist Graphics & Display Options Menu synced to GameSettings.graphics.
## Works seamlessly in both Main Menu and Pause Menu (PROCESS_MODE_ALWAYS).

signal closed()

const PRESET_NAMES: Array[String] = ["Low", "Medium", "High", "Ultra", "Custom"]

var _preset_opt: OptionButton
var _window_mode_opt: OptionButton
var _resolution_opt: OptionButton
var _vsync_chk: CheckButton
var _render_scale_slider: HSlider
var _render_scale_val: Label
var _msaa_opt: OptionButton
var _shadow_opt: OptionButton
var _ssao_chk: CheckButton
var _sdfgi_chk: CheckButton
var _fog_chk: CheckButton
var _glow_chk: CheckButton
var _foliage_slider: HSlider
var _foliage_val: Label
var _fov_slider: HSlider
var _fov_val: Label
var _profile_badge: Label

var _syncing_ui: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = TimberUITheme.build_theme()
	_build_ui()
	_sync_from_settings()
	if GameSettings and not GameSettings.graphics_changed.is_connected(_sync_from_settings):
		GameSettings.graphics_changed.connect(_sync_from_settings)


func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(720, 610)
	panel.add_theme_stylebox_override(
		"panel",
		TimberUITheme.make_panel_style(TimberUITheme.PANEL_BG_DARK, TimberUITheme.BORDER_MOSS, 1, 6, 30, 24)
	)
	center.add_child(panel)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 14)
	panel.add_child(root_vbox)

	# --- Minimal Header ---
	var header_row := HBoxContainer.new()
	root_vbox.add_child(header_row)

	var title := Label.new()
	title.text = "GRAPHICS"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	header_row.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Changes apply immediately"
	subtitle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 12)
	subtitle.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	header_row.add_child(subtitle)

	root_vbox.add_child(TimberUITheme.make_hairline_divider(0.20))

	# --- Scrollable Two-Column Options ---
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_vbox.add_child(scroll)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 6)
	scroll.add_child(content)

	# Display Subsection
	content.add_child(_make_section_header("DISPLAY & CAMERA"))

	_preset_opt = _add_option_row(content, "Quality Preset", ["Low", "Medium", "High", "Ultra", "Custom"])
	_preset_opt.set_item_disabled(4, true)
	_preset_opt.item_selected.connect(_on_preset_selected)
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_window_mode_opt = _add_option_row(content, "Window Mode", ["Windowed", "Borderless", "Fullscreen"])
	_window_mode_opt.item_selected.connect(_on_window_mode_selected)
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	var res_labels: Array[String] = []
	for res in GameSettings.RESOLUTIONS:
		res_labels.append("%d × %d" % [res.x, res.y])
	_resolution_opt = _add_option_row(content, "Resolution", res_labels)
	_resolution_opt.item_selected.connect(_on_resolution_selected)
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_vsync_chk = _add_toggle_row(content, "VSync")
	_vsync_chk.toggled.connect(func(v: bool) -> void: _set_opt("vsync", v))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	var fov_row := _add_slider_row(content, "Field of View", 60.0, 95.0, 1.0)
	_fov_slider = fov_row["slider"]
	_fov_val = fov_row["value_label"]
	_fov_slider.value_changed.connect(_on_fov_changed)

	var section_gap := Control.new()
	section_gap.custom_minimum_size = Vector2(0, 10)
	content.add_child(section_gap)

	# Rendering Subsection
	content.add_child(_make_section_header("RENDERING & ATMOSPHERE"))

	var rs_row := _add_slider_row(content, "Render Scale", 0.50, 1.00, 0.05)
	_render_scale_slider = rs_row["slider"]
	_render_scale_val = rs_row["value_label"]
	_render_scale_slider.value_changed.connect(_on_render_scale_changed)
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_msaa_opt = _add_option_row(content, "Anti-Aliasing (MSAA)", ["Off", "2x", "4x", "8x"])
	_msaa_opt.item_selected.connect(func(idx: int) -> void: _set_opt("msaa", idx))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_shadow_opt = _add_option_row(content, "Shadow Quality", ["Off", "Medium", "High", "Ultra"])
	_shadow_opt.item_selected.connect(func(idx: int) -> void: _set_opt("shadow_quality", idx))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_ssao_chk = _add_toggle_row(content, "Ambient Occlusion (SSAO)")
	_ssao_chk.toggled.connect(func(v: bool) -> void: _set_opt("ssao", v))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_sdfgi_chk = _add_toggle_row(content, "Global Illumination (SDFGI)")
	_sdfgi_chk.toggled.connect(func(v: bool) -> void: _set_opt("sdfgi", v))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_fog_chk = _add_toggle_row(content, "Volumetric Forest Fog")
	_fog_chk.toggled.connect(func(v: bool) -> void: _set_opt("volumetric_fog", v))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	_glow_chk = _add_toggle_row(content, "Bloom & Sunlight Glow")
	_glow_chk.toggled.connect(func(v: bool) -> void: _set_opt("glow", v))
	content.add_child(TimberUITheme.make_hairline_divider(0.09))

	var fol_row := _add_slider_row(content, "Foliage Density", 0.25, 1.00, 0.05)
	_foliage_slider = fol_row["slider"]
	_foliage_val = fol_row["value_label"]
	_foliage_slider.value_changed.connect(_on_foliage_changed)

	root_vbox.add_child(TimberUITheme.make_hairline_divider(0.20))

	# --- Bottom Bar ---
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 12)
	root_vbox.add_child(bottom)

	_profile_badge = Label.new()
	_profile_badge.text = "Profile: High"
	_profile_badge.add_theme_font_size_override("font_size", 13)
	_profile_badge.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	_profile_badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_profile_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bottom.add_child(_profile_badge)

	var back_btn := Button.new()
	back_btn.text = "Back"
	back_btn.custom_minimum_size = Vector2(128, 38)
	TimberUITheme.style_primary_button(back_btn)
	back_btn.pressed.connect(func() -> void: closed.emit())
	bottom.add_child(back_btn)

	TimberUITheme.wire_button_sounds(self)


func _make_section_header(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	return lbl


func _add_option_row(parent: VBoxContainer, label_text: String, items: Array) -> OptionButton:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 36)
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(lbl)

	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(224, 31)
	opt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for item in items:
		opt.add_item(str(item))
	row.add_child(opt)
	return opt


func _add_toggle_row(parent: VBoxContainer, label_text: String) -> CheckButton:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 34)
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(lbl)

	var chk := CheckButton.new()
	chk.text = "Off"
	chk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chk.toggled.connect(func(v: bool) -> void: chk.text = "On" if v else "Off")
	row.add_child(chk)
	return chk


func _add_slider_row(parent: VBoxContainer, label_text: String, min_v: float, max_v: float, step_v: float) -> Dictionary:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 36)
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(lbl)

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.custom_minimum_size = Vector2(164, 22)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)

	var val_lbl := Label.new()
	val_lbl.custom_minimum_size = Vector2(48, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	val_lbl.add_theme_font_size_override("font_size", 14)
	val_lbl.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	row.add_child(val_lbl)

	return {"slider": slider, "value_label": val_lbl}


func _sync_from_settings() -> void:
	_syncing_ui = true
	var g: Dictionary = GameSettings.graphics

	var preset_str := str(g.get("preset", "High"))
	var preset_idx := PRESET_NAMES.find(preset_str)
	if preset_idx < 0:
		preset_idx = 4
	if _preset_opt:
		_preset_opt.select(preset_idx)
	if _profile_badge:
		_profile_badge.text = "Profile: %s" % preset_str

	var win_mode := clampi(int(g.get("window_mode", 0)), 0, 2)
	if _window_mode_opt:
		_window_mode_opt.select(win_mode)

	var res_idx := clampi(int(g.get("resolution_index", 0)), 0, GameSettings.RESOLUTIONS.size() - 1)
	if _resolution_opt:
		_resolution_opt.select(res_idx)
		_resolution_opt.disabled = (win_mode != 0)

	_set_check_ui(_vsync_chk, bool(g.get("vsync", true)))

	var rs := clampf(float(g.get("render_scale", 1.0)), 0.5, 1.0)
	if _render_scale_slider:
		_render_scale_slider.value = rs
		_render_scale_val.text = "%d%%" % int(round(rs * 100.0))

	if _msaa_opt:
		_msaa_opt.select(clampi(int(g.get("msaa", 2)), 0, 3))
	if _shadow_opt:
		_shadow_opt.select(clampi(int(g.get("shadow_quality", 2)), 0, 3))

	_set_check_ui(_ssao_chk, bool(g.get("ssao", true)))
	_set_check_ui(_sdfgi_chk, bool(g.get("sdfgi", false)))
	_set_check_ui(_fog_chk, bool(g.get("volumetric_fog", true)))
	_set_check_ui(_glow_chk, bool(g.get("glow", true)))

	var fol := clampf(float(g.get("foliage_density", 1.0)), 0.25, 1.0)
	if _foliage_slider:
		_foliage_slider.value = fol
		_foliage_val.text = "%d%%" % int(round(fol * 100.0))

	var fov := clampf(float(g.get("fov", 72.0)), 60.0, 95.0)
	if _fov_slider:
		_fov_slider.value = fov
		_fov_val.text = "%d°" % int(round(fov))

	_syncing_ui = false


func _set_check_ui(chk: CheckButton, value: bool) -> void:
	if chk:
		chk.button_pressed = value
		chk.text = "On" if value else "Off"


func _set_opt(key: String, value: Variant) -> void:
	if _syncing_ui:
		return
	GameSettings.set_graphics_option(key, value)


func _on_preset_selected(idx: int) -> void:
	if _syncing_ui:
		return
	if idx >= 0 and idx < 4:
		GameSettings.apply_preset(PRESET_NAMES[idx])


func _on_window_mode_selected(idx: int) -> void:
	if _syncing_ui:
		return
	GameSettings.set_graphics_option("window_mode", idx)


func _on_resolution_selected(idx: int) -> void:
	if _syncing_ui:
		return
	GameSettings.set_graphics_option("resolution_index", idx)


func _on_render_scale_changed(val: float) -> void:
	if _render_scale_val:
		_render_scale_val.text = "%d%%" % int(round(val * 100.0))
	_set_opt("render_scale", val)


func _on_foliage_changed(val: float) -> void:
	if _foliage_val:
		_foliage_val.text = "%d%%" % int(round(val * 100.0))
	_set_opt("foliage_density", val)


func _on_fov_changed(val: float) -> void:
	if _fov_val:
		_fov_val.text = "%d°" % int(round(val))
	_set_opt("fov", val)
