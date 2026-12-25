class_name TimberUITheme
extends RefCounted
## Unified wilderness hunting UI theme and styling helpers for Timberline: Bowhunt.

const PANEL_BG := Color(0.08, 0.11, 0.09, 0.88)
const PANEL_BG_DARK := Color(0.05, 0.07, 0.06, 0.94)
const PANEL_SUB := Color(0.11, 0.15, 0.12, 0.80)
const BORDER_MOSS := Color(0.36, 0.48, 0.35, 0.70)
const BORDER_MOSS_BRIGHT := Color(0.50, 0.64, 0.46, 0.92)
const ACCENT_AMBER := Color(0.86, 0.62, 0.28, 1.0)
const ACCENT_AMBER_SOFT := Color(0.86, 0.62, 0.28, 0.30)
const ACCENT_COPPER := Color(0.76, 0.45, 0.20, 1.0)
const TEXT_IVORY := Color(0.94, 0.92, 0.86, 1.0)
const TEXT_MUTED := Color(0.72, 0.74, 0.67, 1.0)
const TEXT_DIM := Color(0.52, 0.56, 0.50, 1.0)
const STEALTH_GREEN := Color(0.42, 0.74, 0.46, 1.0)
const DANGER_RED := Color(0.88, 0.30, 0.24, 1.0)
const BREATH_CYAN := Color(0.68, 0.92, 0.96, 1.0)

static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 16

	# --- PanelContainer & Panel ---
	var panel_sb := make_panel_style(PANEL_BG, BORDER_MOSS, 1, 6, 18, 14)
	t.set_stylebox("panel", "PanelContainer", panel_sb)
	t.set_stylebox("panel", "Panel", panel_sb)

	# --- Button ---
	var btn_normal := make_panel_style(Color(0.12, 0.16, 0.13, 0.90), BORDER_MOSS, 1, 5, 16, 9)
	var btn_hover := make_panel_style(Color(0.17, 0.23, 0.18, 0.95), ACCENT_AMBER, 1, 5, 16, 9)
	var btn_pressed := make_panel_style(Color(0.24, 0.19, 0.12, 0.96), ACCENT_AMBER, 2, 5, 16, 9)
	var btn_focus := make_panel_style(Color(0.16, 0.21, 0.16, 0.92), ACCENT_AMBER, 2, 5, 16, 9)
	var btn_disabled := make_panel_style(Color(0.08, 0.10, 0.09, 0.55), Color(0.25, 0.30, 0.25, 0.40), 1, 5, 16, 9)

	for ctrl_type in ["Button", "OptionButton", "MenuButton"]:
		t.set_stylebox("normal", ctrl_type, btn_normal)
		t.set_stylebox("hover", ctrl_type, btn_hover)
		t.set_stylebox("pressed", ctrl_type, btn_pressed)
		t.set_stylebox("focus", ctrl_type, btn_focus)
		t.set_stylebox("disabled", ctrl_type, btn_disabled)
		t.set_color("font_color", ctrl_type, TEXT_IVORY)
		t.set_color("font_hover_color", ctrl_type, Color(1.0, 0.95, 0.84, 1.0))
		t.set_color("font_pressed_color", ctrl_type, ACCENT_AMBER)
		t.set_color("font_focus_color", ctrl_type, TEXT_IVORY)
		t.set_color("font_disabled_color", ctrl_type, TEXT_DIM)
		t.set_font_size("font_size", ctrl_type, 16)

	# --- PopupMenu (used by OptionButton dropdowns) ---
	var popup_bg := make_panel_style(PANEL_BG_DARK, BORDER_MOSS_BRIGHT, 1, 5, 8, 8)
	var popup_hover := make_panel_style(Color(0.22, 0.28, 0.21, 0.95), ACCENT_AMBER, 1, 4, 8, 4)
	t.set_stylebox("panel", "PopupMenu", popup_bg)
	t.set_stylebox("hover", "PopupMenu", popup_hover)
	t.set_color("font_color", "PopupMenu", TEXT_IVORY)
	t.set_color("font_hover_color", "PopupMenu", Color(1.0, 0.94, 0.80, 1.0))
	t.set_color("font_disabled_color", "PopupMenu", TEXT_DIM)

	# --- CheckButton & CheckBox ---
	var chk_normal := make_panel_style(Color(0.10, 0.14, 0.11, 0.65), Color(0.30, 0.40, 0.30, 0.45), 1, 5, 10, 6)
	var chk_hover := make_panel_style(Color(0.15, 0.20, 0.16, 0.85), ACCENT_AMBER, 1, 5, 10, 6)
	for chk_type in ["CheckButton", "CheckBox"]:
		t.set_stylebox("normal", chk_type, chk_normal)
		t.set_stylebox("hover", chk_type, chk_hover)
		t.set_stylebox("pressed", chk_type, chk_hover)
		t.set_stylebox("hover_pressed", chk_type, chk_hover)
		t.set_stylebox("focus", chk_type, chk_hover)
		t.set_color("font_color", chk_type, TEXT_IVORY)
		t.set_color("font_hover_color", chk_type, TEXT_IVORY)
		t.set_color("font_pressed_color", chk_type, ACCENT_AMBER)
		t.set_color("font_hover_pressed_color", chk_type, ACCENT_AMBER)

	# --- HSlider ---
	var slider_bg := StyleBoxFlat.new()
	slider_bg.bg_color = Color(0.05, 0.08, 0.06, 0.92)
	slider_bg.border_color = BORDER_MOSS
	slider_bg.set_border_width_all(1)
	slider_bg.set_corner_radius_all(4)
	slider_bg.content_margin_top = 4
	slider_bg.content_margin_bottom = 4

	var slider_fill := StyleBoxFlat.new()
	slider_fill.bg_color = ACCENT_AMBER
	slider_fill.set_corner_radius_all(4)
	slider_fill.content_margin_top = 4
	slider_fill.content_margin_bottom = 4

	var slider_fill_hi := StyleBoxFlat.new()
	slider_fill_hi.bg_color = Color(0.95, 0.72, 0.36, 1.0)
	slider_fill_hi.set_corner_radius_all(4)
	slider_fill_hi.content_margin_top = 4
	slider_fill_hi.content_margin_bottom = 4

	t.set_stylebox("slider", "HSlider", slider_bg)
	t.set_stylebox("grabber_area", "HSlider", slider_fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", slider_fill_hi)

	# --- ProgressBar ---
	var pb_bg := StyleBoxFlat.new()
	pb_bg.bg_color = Color(0.04, 0.07, 0.05, 0.92)
	pb_bg.border_color = BORDER_MOSS
	pb_bg.set_border_width_all(1)
	pb_bg.set_corner_radius_all(4)

	var pb_fill := StyleBoxFlat.new()
	pb_fill.bg_color = ACCENT_AMBER
	pb_fill.set_corner_radius_all(3)

	t.set_stylebox("background", "ProgressBar", pb_bg)
	t.set_stylebox("fill", "ProgressBar", pb_fill)
	t.set_color("font_color", "ProgressBar", TEXT_IVORY)

	# --- TabContainer ---
	var tab_panel := make_panel_style(PANEL_BG, BORDER_MOSS, 1, 6, 14, 14)
	var tab_sel := make_panel_style(Color(0.16, 0.21, 0.16, 0.95), ACCENT_AMBER, 1, 4, 16, 8)
	var tab_unsel := make_panel_style(Color(0.08, 0.11, 0.09, 0.78), BORDER_MOSS, 1, 4, 16, 8)
	var tab_hov := make_panel_style(Color(0.13, 0.18, 0.14, 0.90), BORDER_MOSS_BRIGHT, 1, 4, 16, 8)
	t.set_stylebox("panel", "TabContainer", tab_panel)
	t.set_stylebox("tab_selected", "TabContainer", tab_sel)
	t.set_stylebox("tab_unselected", "TabContainer", tab_unsel)
	t.set_stylebox("tab_hovered", "TabContainer", tab_hov)
	t.set_color("font_selected_color", "TabContainer", ACCENT_AMBER)
	t.set_color("font_unselected_color", "TabContainer", TEXT_MUTED)
	t.set_color("font_hovered_color", "TabContainer", TEXT_IVORY)

	# --- Label & RichTextLabel ---
	t.set_color("font_color", "Label", TEXT_IVORY)
	t.set_font_size("font_size", "Label", 16)
	t.set_color("default_color", "RichTextLabel", TEXT_IVORY)

	# --- HSeparator ---
	var sep := StyleBoxLine.new()
	sep.color = Color(0.36, 0.48, 0.35, 0.45)
	sep.thickness = 1
	t.set_stylebox("separator", "HSeparator", sep)

	# --- VScrollBar ---
	var scroll_track := StyleBoxFlat.new()
	scroll_track.bg_color = Color(0.05, 0.07, 0.06, 0.60)
	scroll_track.set_corner_radius_all(4)
	scroll_track.content_margin_left = 4
	scroll_track.content_margin_right = 4

	var scroll_grab := StyleBoxFlat.new()
	scroll_grab.bg_color = Color(0.36, 0.48, 0.35, 0.65)
	scroll_grab.set_corner_radius_all(4)

	var scroll_grab_hi := StyleBoxFlat.new()
	scroll_grab_hi.bg_color = ACCENT_AMBER
	scroll_grab_hi.set_corner_radius_all(4)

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
	margin_h: int = 14,
	margin_v: int = 10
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


static func make_accent_button_style(is_hover: bool = false) -> StyleBoxFlat:
	if is_hover:
		return make_panel_style(Color(0.36, 0.25, 0.11, 0.96), Color(0.96, 0.74, 0.38, 1.0), 2, 5, 18, 11)
	return make_panel_style(Color(0.24, 0.17, 0.09, 0.92), ACCENT_AMBER, 1, 5, 18, 11)


static func style_primary_button(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", make_accent_button_style(false))
	btn.add_theme_stylebox_override("hover", make_accent_button_style(true))
	btn.add_theme_stylebox_override("focus", make_accent_button_style(true))
	btn.add_theme_stylebox_override("pressed", make_panel_style(Color(0.42, 0.28, 0.12, 0.98), Color(1.0, 0.80, 0.44, 1.0), 2, 5, 18, 11))
	btn.add_theme_color_override("font_color", Color(0.99, 0.96, 0.88, 1.0))
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.98, 0.92, 1.0))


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
