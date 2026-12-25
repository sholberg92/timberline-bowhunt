class_name TimberUITheme
extends RefCounted
## Minimalist wilderness hunting UI theme and styling helpers for Timberline: Bowhunt.

const PANEL_BG := Color(0.06, 0.085, 0.07, 0.78)
const PANEL_BG_DARK := Color(0.045, 0.065, 0.055, 0.86)
const PANEL_SUB := Color(0.09, 0.13, 0.10, 0.58)
const BORDER_MOSS := Color(0.44, 0.56, 0.42, 0.28)
const BORDER_MOSS_BRIGHT := Color(0.56, 0.68, 0.50, 0.46)
const BORDER_HAIRLINE := Color(0.48, 0.60, 0.46, 0.18)
const ACCENT_AMBER := Color(0.92, 0.68, 0.34, 1.0)
const ACCENT_AMBER_SOFT := Color(0.92, 0.68, 0.34, 0.24)
const ACCENT_COPPER := Color(0.78, 0.48, 0.22, 1.0)
const TEXT_IVORY := Color(0.95, 0.93, 0.88, 1.0)
const TEXT_MUTED := Color(0.72, 0.75, 0.69, 1.0)
const TEXT_DIM := Color(0.52, 0.56, 0.51, 1.0)
const STEALTH_GREEN := Color(0.46, 0.78, 0.52, 1.0)
const DANGER_RED := Color(0.90, 0.32, 0.26, 1.0)
const BREATH_CYAN := Color(0.72, 0.94, 0.98, 1.0)


static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 15

	# --- PanelContainer & Panel (Soft Glassmorphic Dark Timber, Hairline Border) ---
	var panel_sb := make_panel_style(PANEL_BG, BORDER_MOSS, 1, 6, 20, 16)
	t.set_stylebox("panel", "PanelContainer", panel_sb)
	t.set_stylebox("panel", "Panel", panel_sb)

	# --- Button (Sleek Translucent Surface + Left Amber Accent Bar on Hover) ---
	var btn_normal := make_panel_style(Color(0.09, 0.125, 0.10, 0.72), BORDER_MOSS, 1, 4, 16, 8)
	var btn_hover := make_left_accent_style(Color(0.14, 0.19, 0.15, 0.86), ACCENT_AMBER, 3, 4, 15, 8)
	var btn_pressed := make_left_accent_style(Color(0.22, 0.17, 0.10, 0.92), ACCENT_AMBER, 3, 4, 15, 8)
	var btn_focus := make_left_accent_style(Color(0.13, 0.18, 0.14, 0.84), ACCENT_AMBER, 3, 4, 15, 8)
	var btn_disabled := make_panel_style(Color(0.06, 0.08, 0.07, 0.42), Color(0.30, 0.36, 0.30, 0.18), 1, 4, 16, 8)

	for ctrl_type in ["Button", "OptionButton", "MenuButton"]:
		t.set_stylebox("normal", ctrl_type, btn_normal)
		t.set_stylebox("hover", ctrl_type, btn_hover)
		t.set_stylebox("pressed", ctrl_type, btn_pressed)
		t.set_stylebox("focus", ctrl_type, btn_focus)
		t.set_stylebox("disabled", ctrl_type, btn_disabled)
		t.set_color("font_color", ctrl_type, TEXT_IVORY)
		t.set_color("font_hover_color", ctrl_type, Color(1.0, 0.97, 0.89, 1.0))
		t.set_color("font_pressed_color", ctrl_type, ACCENT_AMBER)
		t.set_color("font_focus_color", ctrl_type, TEXT_IVORY)
		t.set_color("font_disabled_color", ctrl_type, TEXT_DIM)
		t.set_font_size("font_size", ctrl_type, 15)

	# --- PopupMenu (OptionButton Dropdowns) ---
	var popup_bg := make_panel_style(Color(0.045, 0.065, 0.055, 0.94), BORDER_MOSS_BRIGHT, 1, 5, 6, 6)
	var popup_hover := make_left_accent_style(Color(0.16, 0.22, 0.17, 0.92), ACCENT_AMBER, 3, 3, 8, 5)
	t.set_stylebox("panel", "PopupMenu", popup_bg)
	t.set_stylebox("hover", "PopupMenu", popup_hover)
	t.set_color("font_color", "PopupMenu", TEXT_IVORY)
	t.set_color("font_hover_color", "PopupMenu", Color(1.0, 0.95, 0.84, 1.0))
	t.set_color("font_disabled_color", "PopupMenu", TEXT_DIM)

	# --- CheckButton & CheckBox ---
	var chk_normal := make_panel_style(Color(0.08, 0.11, 0.09, 0.52), BORDER_HAIRLINE, 1, 4, 10, 5)
	var chk_hover := make_panel_style(Color(0.13, 0.18, 0.14, 0.78), BORDER_MOSS_BRIGHT, 1, 4, 10, 5)
	for chk_type in ["CheckButton", "CheckBox"]:
		t.set_stylebox("normal", chk_type, chk_normal)
		t.set_stylebox("hover", chk_type, chk_hover)
		t.set_stylebox("pressed", chk_type, chk_hover)
		t.set_stylebox("hover_pressed", chk_type, chk_hover)
		t.set_stylebox("focus", chk_type, chk_hover)
		t.set_color("font_color", chk_type, TEXT_MUTED)
		t.set_color("font_hover_color", chk_type, TEXT_IVORY)
		t.set_color("font_pressed_color", chk_type, ACCENT_AMBER)
		t.set_color("font_hover_pressed_color", chk_type, ACCENT_AMBER)

	# --- HSlider (Slim Precision Track) ---
	var slider_bg := StyleBoxFlat.new()
	slider_bg.bg_color = Color(0.04, 0.06, 0.05, 0.85)
	slider_bg.border_color = BORDER_HAIRLINE
	slider_bg.set_border_width_all(1)
	slider_bg.set_corner_radius_all(3)
	slider_bg.content_margin_top = 3
	slider_bg.content_margin_bottom = 3

	var slider_fill := StyleBoxFlat.new()
	slider_fill.bg_color = ACCENT_AMBER
	slider_fill.set_corner_radius_all(3)
	slider_fill.content_margin_top = 3
	slider_fill.content_margin_bottom = 3

	var slider_fill_hi := StyleBoxFlat.new()
	slider_fill_hi.bg_color = Color(0.98, 0.78, 0.42, 1.0)
	slider_fill_hi.set_corner_radius_all(3)
	slider_fill_hi.content_margin_top = 3
	slider_fill_hi.content_margin_bottom = 3

	t.set_stylebox("slider", "HSlider", slider_bg)
	t.set_stylebox("grabber_area", "HSlider", slider_fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", slider_fill_hi)

	# --- ProgressBar ---
	var pb_bg := StyleBoxFlat.new()
	pb_bg.bg_color = Color(0.05, 0.075, 0.06, 0.76)
	pb_bg.set_corner_radius_all(2)

	var pb_fill := StyleBoxFlat.new()
	pb_fill.bg_color = ACCENT_AMBER
	pb_fill.set_corner_radius_all(2)

	t.set_stylebox("background", "ProgressBar", pb_bg)
	t.set_stylebox("fill", "ProgressBar", pb_fill)
	t.set_color("font_color", "ProgressBar", TEXT_IVORY)

	# --- TabContainer ---
	var tab_panel := make_panel_style(PANEL_BG, BORDER_MOSS, 1, 6, 14, 14)
	var tab_sel := make_panel_style(Color(0.14, 0.19, 0.15, 0.88), ACCENT_AMBER, 1, 4, 16, 8)
	var tab_unsel := make_panel_style(Color(0.07, 0.10, 0.08, 0.65), BORDER_HAIRLINE, 1, 4, 16, 8)
	var tab_hov := make_panel_style(Color(0.11, 0.16, 0.12, 0.80), BORDER_MOSS_BRIGHT, 1, 4, 16, 8)
	t.set_stylebox("panel", "TabContainer", tab_panel)
	t.set_stylebox("tab_selected", "TabContainer", tab_sel)
	t.set_stylebox("tab_unselected", "TabContainer", tab_unsel)
	t.set_stylebox("tab_hovered", "TabContainer", tab_hov)
	t.set_color("font_selected_color", "TabContainer", ACCENT_AMBER)
	t.set_color("font_unselected_color", "TabContainer", TEXT_MUTED)
	t.set_color("font_hovered_color", "TabContainer", TEXT_IVORY)

	# --- Label & RichTextLabel ---
	t.set_color("font_color", "Label", TEXT_IVORY)
	t.set_font_size("font_size", "Label", 15)
	t.set_color("default_color", "RichTextLabel", TEXT_IVORY)

	# --- HSeparator (Delicate Hairline) ---
	var sep := StyleBoxLine.new()
	sep.color = BORDER_HAIRLINE
	sep.thickness = 1
	t.set_stylebox("separator", "HSeparator", sep)

	# --- VScrollBar ---
	var scroll_track := StyleBoxFlat.new()
	scroll_track.bg_color = Color(0.04, 0.06, 0.05, 0.35)
	scroll_track.set_corner_radius_all(3)
	scroll_track.content_margin_left = 3
	scroll_track.content_margin_right = 3

	var scroll_grab := StyleBoxFlat.new()
	scroll_grab.bg_color = Color(0.46, 0.58, 0.44, 0.48)
	scroll_grab.set_corner_radius_all(3)

	var scroll_grab_hi := StyleBoxFlat.new()
	scroll_grab_hi.bg_color = ACCENT_AMBER
	scroll_grab_hi.set_corner_radius_all(3)

	t.set_stylebox("scroll", "VScrollBar", scroll_track)
	t.set_stylebox("grabber", "VScrollBar", scroll_grab)
	t.set_stylebox("grabber_highlight", "VScrollBar", scroll_grab_hi)
	t.set_stylebox("grabber_pressed", "VScrollBar", scroll_grab_hi)

	return t


static func make_panel_style(
	bg_color: Color,
	border_color: Color,
	border_width: int = 1,
	corner_radius: int = 6,
	margin_h: int = 16,
	margin_v: int = 12
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_color
	sb.border_color = border_color
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(corner_radius)
	sb.content_margin_left = margin_h
	sb.content_margin_right = margin_h
	sb.content_margin_top = margin_v
	sb.content_margin_bottom = margin_v
	return sb


static func make_left_accent_style(
	bg_color: Color,
	accent_color: Color,
	accent_width: int = 3,
	corner_radius: int = 4,
	margin_h: int = 16,
	margin_v: int = 9
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_color
	sb.border_color = accent_color
	sb.border_width_left = accent_width
	sb.border_width_top = 0
	sb.border_width_right = 0
	sb.border_width_bottom = 0
	sb.corner_radius_top_left = 2
	sb.corner_radius_bottom_left = 2
	sb.corner_radius_top_right = corner_radius
	sb.corner_radius_bottom_right = corner_radius
	sb.content_margin_left = margin_h
	sb.content_margin_right = margin_h
	sb.content_margin_top = margin_v
	sb.content_margin_bottom = margin_v
	return sb


static func make_accent_button_style(is_hover: bool = false) -> StyleBoxFlat:
	if is_hover:
		return make_left_accent_style(Color(0.32, 0.23, 0.11, 0.88), Color(0.98, 0.78, 0.42, 1.0), 3, 4, 18, 10)
	return make_left_accent_style(Color(0.22, 0.16, 0.08, 0.78), ACCENT_AMBER, 3, 4, 18, 10)


static func style_primary_button(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", make_accent_button_style(false))
	btn.add_theme_stylebox_override("hover", make_accent_button_style(true))
	btn.add_theme_stylebox_override("focus", make_accent_button_style(true))
	btn.add_theme_stylebox_override(
		"pressed",
		make_left_accent_style(Color(0.38, 0.26, 0.12, 0.94), Color(1.0, 0.84, 0.48, 1.0), 3, 4, 18, 10)
	)
	btn.add_theme_color_override("font_color", Color(0.99, 0.96, 0.89, 1.0))
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.98, 0.93, 1.0))


static func style_floating_nav_button(btn: Button, is_primary: bool = false, centered: bool = false) -> void:
	var pad_h := 20 if centered else 18
	var pad_v := 11 if is_primary else 9
	btn.alignment = HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT
	if is_primary:
		btn.add_theme_stylebox_override(
			"normal",
			make_left_accent_style(Color(0.24, 0.17, 0.09, 0.62), ACCENT_AMBER, 3, 4, pad_h, pad_v)
		)
		btn.add_theme_stylebox_override(
			"hover",
			make_left_accent_style(Color(0.34, 0.24, 0.12, 0.82), Color(1.0, 0.80, 0.44, 1.0), 4, 4, pad_h, pad_v)
		)
		btn.add_theme_stylebox_override(
			"focus",
			make_left_accent_style(Color(0.30, 0.21, 0.10, 0.76), ACCENT_AMBER, 4, 4, pad_h, pad_v)
		)
		btn.add_theme_stylebox_override(
			"pressed",
			make_left_accent_style(Color(0.40, 0.28, 0.13, 0.90), Color(1.0, 0.84, 0.48, 1.0), 4, 4, pad_h, pad_v)
		)
		btn.add_theme_color_override("font_color", Color(0.99, 0.96, 0.90, 1.0))
		btn.add_theme_color_override("font_hover_color", Color(1.0, 0.99, 0.94, 1.0))
	else:
		var normal_sb := make_left_accent_style(Color(0.05, 0.075, 0.06, 0.24), Color(0.55, 0.66, 0.52, 0.22), 2, 4, pad_h, pad_v)
		var hover_sb := make_left_accent_style(Color(0.11, 0.155, 0.12, 0.66), ACCENT_AMBER, 3, 4, pad_h, pad_v)
		var press_sb := make_left_accent_style(Color(0.20, 0.16, 0.09, 0.78), ACCENT_AMBER, 3, 4, pad_h, pad_v)
		btn.add_theme_stylebox_override("normal", normal_sb)
		btn.add_theme_stylebox_override("hover", hover_sb)
		btn.add_theme_stylebox_override("focus", hover_sb)
		btn.add_theme_stylebox_override("pressed", press_sb)
		btn.add_theme_color_override("font_color", Color(0.86, 0.87, 0.82, 0.92))
		btn.add_theme_color_override("font_hover_color", Color(1.0, 0.97, 0.90, 1.0))


static func apply_drop_shadow(lbl: Label, alpha: float = 0.65) -> void:
	lbl.add_theme_color_override("font_shadow_color", Color(0.01, 0.02, 0.015, alpha))
	lbl.add_theme_constant_override("shadow_offset_x", 1)
	lbl.add_theme_constant_override("shadow_offset_y", 1)
	lbl.add_theme_constant_override("shadow_outline_size", 2)


static func make_hairline_divider(alpha: float = 0.14) -> ColorRect:
	var line := ColorRect.new()
	line.custom_minimum_size = Vector2(0, 1)
	line.color = Color(0.54, 0.66, 0.52, alpha)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


static func wire_button_sounds(root: Node) -> void:
	if root is BaseButton:
		var b := root as BaseButton
		if not b.has_meta("_timber_sfx_wired"):
			b.set_meta("_timber_sfx_wired", true)
			b.mouse_entered.connect(_play_hover_sfx)
			b.pressed.connect(_play_click_sfx)
	for child in root.get_children():
		wire_button_sounds(child)


static func _play_hover_sfx() -> void:
	if Engine.get_main_loop() is SceneTree:
		var tree := Engine.get_main_loop() as SceneTree
		var audio := tree.root.get_node_or_null("AudioManager")
		if audio and audio.has_method("play_2d"):
			audio.play_2d("ui_hover", -9.0, 1.0)


static func _play_click_sfx() -> void:
	if Engine.get_main_loop() is SceneTree:
		var tree := Engine.get_main_loop() as SceneTree
		var audio := tree.root.get_node_or_null("AudioManager")
		if audio and audio.has_method("play_2d"):
			audio.play_2d("ui_click", -5.0, 1.0)
