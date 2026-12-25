extends CanvasLayer
## In-game Wilderness Bowhunting HUD (Layer 10):
## Dynamic 3-pin archery reticle, radial hold-breath vignette, archery/breath gauges,
## 12-segment acoustic stealth meter, dynamic keybind strip, hunt status, and toast banner.

const VIGNETTE_SHADER_CODE := """
shader_type canvas_item;

uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float softness : hint_range(0.05, 0.8) = 0.42;
uniform vec4 tint_color : source_color = vec4(0.02, 0.05, 0.06, 1.0);

void fragment() {
	vec2 uv = UV - vec2(0.5);
	float dist = length(uv * vec2(1.18, 1.0));
	float vig = smoothstep(0.32, 0.32 + softness, dist);
	float alpha = clamp(vig * intensity * 0.85, 0.0, 0.85);
	COLOR = vec4(tint_color.rgb, alpha);
}
"""

const BOW_STAGE_LABELS: Dictionary = {
	"IDLE": "BOW AT REST",
	"REACH_QUIVER": "REACHING QUIVER",
	"PULL_ARROW": "PULLING ARROW",
	"NOCK_ARROW": "NOCKING ARROW",
	"READY_NOCKED": "ARROW NOCKED",
	"DRAWING": "DRAWING BOW",
	"HOLDING": "FULL DRAW — STEADY",
	"RELEASING": "LOOSING ARROW",
	"FOLLOW_THROUGH": "FOLLOW THROUGH",
	"LET_DOWN": "LETTING DOWN",
}


class ArcheryReticle extends Control:
	var bow_state: String = "IDLE"
	var draw_ratio: float = 0.0
	var aim_ratio: float = 0.0
	var is_holding_breath: bool = false
	var draw_fatigue: float = 0.0
	var sway_spread: float = 0.0

	var _visual_aperture: float = 0.0
	var _visual_radius: float = 36.0
	var _time: float = 0.0

	func step(delta: float) -> void:
		_time += delta
		var engaged := (
			aim_ratio > 0.05
			or draw_ratio > 0.02
			or bow_state in ["READY_NOCKED", "DRAWING", "HOLDING", "RELEASING"]
		)
		var target_alpha := clampf(maxf(aim_ratio, draw_ratio * 1.15), 0.35 if engaged else 0.0, 1.0)
		_visual_aperture = lerpf(_visual_aperture, target_alpha, clampf(delta * 10.0, 0.0, 1.0))

		var base_r := lerpf(44.0, 18.0, clampf(draw_ratio, 0.0, 1.0))
		if is_holding_breath:
			base_r *= 0.84
		base_r += sway_spread * (6.0 if is_holding_breath else 16.0)
		_visual_radius = lerpf(_visual_radius, base_r, clampf(delta * 11.0, 0.0, 1.0))
		queue_redraw()

	func _draw() -> void:
		var center := size * 0.5
		# Subtle organic bow-hand sway drift scaled by sway_spread
		var sway_amp := sway_spread * (2.2 if is_holding_breath else 7.5) * _visual_aperture
		var sway_offset := Vector2(
			sin(_time * 2.3) * sway_amp,
			cos(_time * 1.7 + 0.6) * sway_amp * 0.72
		)
		var c := center + sway_offset

		# Idle subtle center dot
		var idle_alpha := clampf(1.0 - _visual_aperture * 0.65, 0.25, 0.75)
		draw_circle(center, 3.0, Color(0.02, 0.04, 0.03, idle_alpha * 0.6))
		draw_circle(center, 1.8, Color(0.94, 0.92, 0.86, idle_alpha))

		if _visual_aperture <= 0.02:
			return

		var a := _visual_aperture
		var ring_col := Color(0.94, 0.92, 0.86, 0.85 * a)
		if is_holding_breath:
			ring_col = Color(0.74, 0.96, 1.0, 0.95 * a)
		elif draw_ratio >= 0.92:
			ring_col = Color(0.96, 0.70, 0.28, 0.96 * a)
		if draw_fatigue > 0.70:
			ring_col = ring_col.lerp(Color(0.92, 0.36, 0.24, 0.95 * a), clampf((draw_fatigue - 0.70) / 0.30, 0.0, 1.0))

		var r := _visual_radius

		# Soft dark shadow ring for outdoor contrast against bright sky
		draw_arc(c, r, 0.0, TAU, 56, Color(0.02, 0.04, 0.03, 0.55 * a), 3.6, true)
		# Precision circular bow sight housing
		draw_arc(c, r, 0.0, TAU, 56, ring_col, 1.6, true)

		# Subtle horizontal sight level ticks (left & right)
		var tick_in := r + 3.0
		var tick_out := r + 11.0
		var tick_col := Color(ring_col.r, ring_col.g, ring_col.b, ring_col.a * 0.8)
		draw_line(c + Vector2(-tick_out, 0.0), c + Vector2(-tick_in, 0.0), tick_col, 1.5, true)
		draw_line(c + Vector2(tick_in, 0.0), c + Vector2(tick_out, 0.0), tick_col, 1.5, true)
		# Top sight post
		draw_line(c + Vector2(0.0, -r - 8.0), c + Vector2(0.0, -r + 3.0), tick_col, 1.4, true)

		# Draw tension progress arc along bottom of sight aperture
		if draw_ratio > 0.01:
			var span := clampf(draw_ratio, 0.0, 1.0) * PI * 0.78
			var start_ang := PI * 0.5 - span * 0.5
			var end_ang := PI * 0.5 + span * 0.5
			var arc_col := Color(0.95, 0.70, 0.28, 0.92 * a)
			if is_holding_breath:
				arc_col = Color(0.72, 0.96, 1.0, 0.95 * a)
			draw_arc(c, r + 5.5, start_ang, end_ang, 32, arc_col, 2.4, true)

		# 3-Pin Vertical Bow Sight (20m primary pin, 35m mid pin, 50m lower pin)
		var pin_offsets := [0.0, 10.0, 20.0]
		var pin_colors := [
			Color(0.45, 0.95, 0.48, 0.95 * a), # 20m green fiber-optic pin
			Color(0.98, 0.78, 0.26, 0.85 * a), # 35m amber pin
			Color(0.95, 0.36, 0.26, 0.75 * a), # 50m crimson pin
		]
		if is_holding_breath:
			pin_colors[0] = Color(0.80, 0.98, 1.0, 1.0 * a)
		elif draw_ratio >= 0.92:
			pin_colors[0] = Color(1.0, 0.82, 0.34, 1.0 * a)

		for i in range(3):
			var py: float = pin_offsets[i]
			if py > r - 3.0 and i > 0:
				continue
			var pin_pos := c + Vector2(0.0, py)
			var stem_start := c + Vector2(minf(r - 2.0, 14.0), py)
			draw_line(stem_start, pin_pos + Vector2(3.0, 0.0), Color(0.08, 0.11, 0.09, 0.75 * a), 1.6, true)
			var dot_r := 2.8 if i == 0 else 2.0
			draw_circle(pin_pos, dot_r + 1.2, Color(0.02, 0.04, 0.03, 0.65 * a))
			draw_circle(pin_pos, dot_r, pin_colors[i])


# --- HUD Node References ---
var _root: Control
var _vignette_rect: ColorRect
var _vignette_mat: ShaderMaterial
var _reticle: ArcheryReticle

# Bottom-right Archery & Breath
var _stage_label: Label
var _quiver_label: Label
var _draw_bar: ProgressBar
var _draw_fill_sb: StyleBoxFlat
var _draw_pct_label: Label
var _breath_bar: ProgressBar
var _breath_fill_sb: StyleBoxFlat
var _breath_status_label: Label

# Bottom-left Stealth & Acoustic
var _posture_label: Label
var _view_badge: Label
var _noise_segments: Array[ColorRect] = []
var _noise_event_label: Label
var _twig_flash_panel: PanelContainer
var _keybind_strip: Label

# Top-right Hunt Status
var _harvest_label: Label
var _wind_label: Label
var _last_shot_label: Label

# Top-center Toast Banner
var _toast_panel: PanelContainer
var _toast_style: StyleBoxFlat
var _toast_label: Label
var _toast_timer: float = 0.0
var _toast_duration: float = 3.2

# Live state cache
var _vignette_intensity: float = 0.0
var _is_holding_breath: bool = false
var _breath_exhausted: bool = false
var _draw_fatigue: float = 0.0
var _aim_ratio: float = 0.0
var _is_first_person: bool = false
var _twig_flash_timer: float = 0.0
var _pulse_time: float = 0.0
var _harvested_count: int = 0
var _total_deer_count: int = 8


func _ready() -> void:
	layer = 10
	_build_hud()
	_refresh_keybind_hints()
	if GameSettings and not GameSettings.controls_changed.is_connected(_refresh_keybind_hints):
		GameSettings.controls_changed.connect(_refresh_keybind_hints)


func _build_hud() -> void:
	_root = Control.new()
	_root.name = "HuntHUDRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = TimberUITheme.build_theme()
	add_child(_root)

	# 1. Hold-Breath Radial Vignette Overlay
	_vignette_rect = ColorRect.new()
	_vignette_rect.name = "HoldBreathVignette"
	_vignette_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vignette_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := Shader.new()
	shader.code = VIGNETTE_SHADER_CODE
	_vignette_mat = ShaderMaterial.new()
	_vignette_mat.shader = shader
	_vignette_mat.set_shader_parameter("intensity", 0.0)
	_vignette_mat.set_shader_parameter("tint_color", Color(0.02, 0.05, 0.06, 1.0))
	_vignette_rect.material = _vignette_mat
	_root.add_child(_vignette_rect)

	# 2. Center Dynamic Archery Reticle
	_reticle = ArcheryReticle.new()
	_reticle.name = "DynamicArcheryReticle"
	_reticle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_reticle)

	# Margin frame for corner HUD elements
	var outer := MarginContainer.new()
	outer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_theme_constant_override("margin_left", 26)
	outer.add_theme_constant_override("margin_right", 26)
	outer.add_theme_constant_override("margin_top", 22)
	outer.add_theme_constant_override("margin_bottom", 22)
	_root.add_child(outer)

	var layout := Control.new()
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_child(layout)

	_build_top_center_toast(layout)
	_build_top_right_status(layout)
	_build_bottom_left_stealth(layout)
	_build_bottom_right_archery(layout)


func _build_top_center_toast(parent: Control) -> void:
	var holder := HBoxContainer.new()
	holder.anchor_left = 0.5
	holder.anchor_right = 0.5
	holder.anchor_top = 0.0
	holder.anchor_bottom = 0.0
	holder.offset_left = -310.0
	holder.offset_right = 310.0
	holder.offset_top = 8.0
	holder.offset_bottom = 72.0
	holder.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(holder)

	_toast_panel = PanelContainer.new()
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_style = TimberUITheme.make_panel_style(Color(0.06, 0.09, 0.07, 0.92), TimberUITheme.ACCENT_AMBER, 1, 6, 20, 11)
	_toast_style.border_width_left = 4
	_toast_panel.add_theme_stylebox_override("panel", _toast_style)
	_toast_panel.modulate.a = 0.0
	_toast_panel.visible = false
	holder.add_child(_toast_panel)

	_toast_label = Label.new()
	_toast_label.text = ""
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 16)
	_toast_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	_toast_panel.add_child(_toast_label)


func _build_top_right_status(parent: Control) -> void:
	var panel := PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.custom_minimum_size = Vector2(246, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override(
		"panel",
		TimberUITheme.make_panel_style(TimberUITheme.PANEL_BG, TimberUITheme.BORDER_MOSS, 1, 6, 16, 11)
	)
	parent.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(vbox)

	_harvest_label = Label.new()
	_harvest_label.text = "Deer Harvested: 0 / 8"
	_harvest_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_harvest_label.add_theme_font_size_override("font_size", 17)
	_harvest_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	vbox.add_child(_harvest_label)

	_wind_label = Label.new()
	_wind_label.text = "Wind: NE 2.4 m/s  ↗"
	_wind_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_wind_label.add_theme_font_size_override("font_size", 13)
	_wind_label.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	vbox.add_child(_wind_label)

	_last_shot_label = Label.new()
	_last_shot_label.text = ""
	_last_shot_label.visible = false
	_last_shot_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_last_shot_label.add_theme_font_size_override("font_size", 12)
	_last_shot_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	vbox.add_child(_last_shot_label)


func _build_bottom_left_stealth(parent: Control) -> void:
	var stack := VBoxContainer.new()
	stack.anchor_left = 0.0
	stack.anchor_right = 0.0
	stack.anchor_top = 1.0
	stack.anchor_bottom = 1.0
	stack.grow_vertical = Control.GROW_DIRECTION_BEGIN
	stack.add_theme_constant_override("separation", 8)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(stack)

	# Alert Flash Banner for Twig Snaps
	_twig_flash_panel = PanelContainer.new()
	_twig_flash_panel.visible = false
	_twig_flash_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_twig_flash_panel.add_theme_stylebox_override(
		"panel",
		TimberUITheme.make_panel_style(Color(0.36, 0.08, 0.07, 0.92), TimberUITheme.DANGER_RED, 2, 5, 12, 6)
	)
	stack.add_child(_twig_flash_panel)

	var twig_lbl := Label.new()
	twig_lbl.text = "!  TWIG SNAP — SOUND CARRIED  !"
	twig_lbl.add_theme_font_size_override("font_size", 13)
	twig_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.78, 1.0))
	_twig_flash_panel.add_child(twig_lbl)

	# Stealth & Acoustic Panel
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(360, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override(
		"panel",
		TimberUITheme.make_panel_style(TimberUITheme.PANEL_BG, TimberUITheme.BORDER_MOSS, 1, 6, 16, 12)
	)
	stack.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(vbox)

	# Posture + View Badge row
	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(top_row)

	_posture_label = Label.new()
	_posture_label.text = "STANDING"
	_posture_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_posture_label.add_theme_font_size_override("font_size", 15)
	_posture_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	top_row.add_child(_posture_label)

	_view_badge = Label.new()
	_view_badge.text = "3RD PERSON [V]"
	_view_badge.add_theme_font_size_override("font_size", 12)
	_view_badge.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	top_row.add_child(_view_badge)

	# Acoustic Meter header
	var meter_row := HBoxContainer.new()
	meter_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(meter_row)

	var acoustic_title := Label.new()
	acoustic_title.text = "ACOUSTIC PROFILE"
	acoustic_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	acoustic_title.add_theme_font_size_override("font_size", 11)
	acoustic_title.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	meter_row.add_child(acoustic_title)

	_noise_event_label = Label.new()
	_noise_event_label.text = "Quiet"
	_noise_event_label.add_theme_font_size_override("font_size", 12)
	_noise_event_label.add_theme_color_override("font_color", TimberUITheme.STEALTH_GREEN)
	meter_row.add_child(_noise_event_label)

	# 12-Segment Acoustic Bar
	var seg_row := HBoxContainer.new()
	seg_row.add_theme_constant_override("separation", 4)
	seg_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(seg_row)

	_noise_segments.clear()
	for i in range(12):
		var seg := ColorRect.new()
		seg.custom_minimum_size = Vector2(22, 10)
		seg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		seg.color = Color(0.14, 0.19, 0.15, 0.45)
		seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		seg_row.add_child(seg)
		_noise_segments.append(seg)

	vbox.add_child(HSeparator.new())

	# Dynamic Keybind Strip
	_keybind_strip = Label.new()
	_keybind_strip.text = ""
	_keybind_strip.add_theme_font_size_override("font_size", 11)
	_keybind_strip.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	vbox.add_child(_keybind_strip)


func _build_bottom_right_archery(parent: Control) -> void:
	var panel := PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.custom_minimum_size = Vector2(292, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override(
		"panel",
		TimberUITheme.make_panel_style(TimberUITheme.PANEL_BG, TimberUITheme.BORDER_MOSS, 1, 6, 16, 12)
	)
	parent.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(vbox)

	# Stage + Quiver header
	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(top_row)

	_stage_label = Label.new()
	_stage_label.text = "BOW AT REST"
	_stage_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_label.add_theme_font_size_override("font_size", 14)
	_stage_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	top_row.add_child(_stage_label)

	_quiver_label = Label.new()
	_quiver_label.text = "Arrows: 12 / 12"
	_quiver_label.add_theme_font_size_override("font_size", 14)
	_quiver_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	top_row.add_child(_quiver_label)

	# Draw Tension Bar
	var draw_hdr := HBoxContainer.new()
	draw_hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(draw_hdr)

	var draw_lbl := Label.new()
	draw_lbl.text = "DRAW TENSION"
	draw_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	draw_lbl.add_theme_font_size_override("font_size", 11)
	draw_lbl.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	draw_hdr.add_child(draw_lbl)

	_draw_pct_label = Label.new()
	_draw_pct_label.text = "0%"
	_draw_pct_label.add_theme_font_size_override("font_size", 11)
	_draw_pct_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	draw_hdr.add_child(_draw_pct_label)

	_draw_bar = ProgressBar.new()
	_draw_bar.min_value = 0.0
	_draw_bar.max_value = 100.0
	_draw_bar.value = 0.0
	_draw_bar.show_percentage = false
	_draw_bar.custom_minimum_size = Vector2(0, 10)
	_draw_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw_fill_sb = StyleBoxFlat.new()
	_draw_fill_sb.bg_color = TimberUITheme.ACCENT_AMBER
	_draw_fill_sb.set_corner_radius_all(3)
	_draw_bar.add_theme_stylebox_override("fill", _draw_fill_sb)
	vbox.add_child(_draw_bar)

	# Breath / Lungs Bar
	var breath_hdr := HBoxContainer.new()
	breath_hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(breath_hdr)

	var breath_lbl := Label.new()
	breath_lbl.text = "BREATH / LUNGS"
	breath_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	breath_lbl.add_theme_font_size_override("font_size", 11)
	breath_lbl.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	breath_hdr.add_child(breath_lbl)

	_breath_status_label = Label.new()
	_breath_status_label.text = "Steady"
	_breath_status_label.add_theme_font_size_override("font_size", 11)
	_breath_status_label.add_theme_color_override("font_color", TimberUITheme.STEALTH_GREEN)
	breath_hdr.add_child(_breath_status_label)

	_breath_bar = ProgressBar.new()
	_breath_bar.min_value = 0.0
	_breath_bar.max_value = 100.0
	_breath_bar.value = 100.0
	_breath_bar.show_percentage = false
	_breath_bar.custom_minimum_size = Vector2(0, 10)
	_breath_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_breath_fill_sb = StyleBoxFlat.new()
	_breath_fill_sb.bg_color = TimberUITheme.STEALTH_GREEN
	_breath_fill_sb.set_corner_radius_all(3)
	_breath_bar.add_theme_stylebox_override("fill", _breath_fill_sb)
	vbox.add_child(_breath_bar)


func _refresh_keybind_hints() -> void:
	if not GameSettings:
		return
	var k_nock := _short_key(GameSettings.get_action_key_label("nock_arrow"))
	var k_draw := _short_key(GameSettings.get_action_key_label("draw_bow"))
	var k_breath := _short_key(GameSettings.get_action_key_label("hold_breath"))
	var k_cancel := _short_key(GameSettings.get_action_key_label("cancel_draw"))
	var k_crouch := _short_key(GameSettings.get_action_key_label("crouch"))
	var k_view := _short_key(GameSettings.get_action_key_label("toggle_camera"))

	if _keybind_strip:
		_keybind_strip.text = "[%s] Nock  •  [%s] Draw  •  [%s] Breath  •  [%s] Let Down  •  [%s] Crouch" % [
			k_nock, k_draw, k_breath, k_cancel, k_crouch
		]
	if _view_badge:
		var mode_txt := "1ST PERSON" if _is_first_person else "3RD PERSON"
		_view_badge.text = "%s [%s]" % [mode_txt, k_view]


func _short_key(label: String) -> String:
	match label:
		"Left Click": return "LMB"
		"Right Click": return "RMB"
		"Middle Click": return "MMB"
		_: return label


func update_from_player(state: Dictionary) -> void:
	var bow_state := str(state.get("bow_state", "IDLE"))
	var draw_ratio := clampf(float(state.get("draw_ratio", 0.0)), 0.0, 1.0)
	var aim_ratio := clampf(float(state.get("aim_ratio", 0.0)), 0.0, 1.0)
	var holding_breath := bool(state.get("is_holding_breath", false))
	var breath_ratio := clampf(float(state.get("breath_ratio", 1.0)), 0.0, 1.0)
	var breath_exhausted := bool(state.get("breath_exhausted", false))
	var draw_fatigue := clampf(float(state.get("draw_fatigue", 0.0)), 0.0, 1.0)
	var arrows := int(state.get("arrows_in_quiver", 12))
	var max_arrows := int(state.get("max_arrows", 12))
	var first_person := bool(state.get("is_first_person", false))
	var posture := str(state.get("posture", "Standing"))
	var fallback_noise := NoiseBus.current_player_noise_level if NoiseBus else 0.0
	var fallback_label := NoiseBus.last_noise_label if NoiseBus else ""
	var noise_level := clampf(float(state.get("noise_level", fallback_noise)), 0.0, 1.0)
	var noise_label := str(state.get("noise_label", fallback_label))
	var sway_spread := clampf(float(state.get("sway_spread", 0.0)), 0.0, 1.0)

	_is_holding_breath = holding_breath
	_breath_exhausted = breath_exhausted
	_draw_fatigue = draw_fatigue
	_aim_ratio = aim_ratio

	# Reticle update
	if _reticle:
		_reticle.bow_state = bow_state
		_reticle.draw_ratio = draw_ratio
		_reticle.aim_ratio = aim_ratio
		_reticle.is_holding_breath = holding_breath
		_reticle.draw_fatigue = draw_fatigue
		_reticle.sway_spread = sway_spread

	# Archery stage & quiver
	if _stage_label:
		var stage_txt := str(BOW_STAGE_LABELS.get(bow_state, bow_state))
		if bow_state == "HOLDING" and draw_fatigue > 0.65:
			stage_txt = "FULL DRAW — FATIGUE"
		elif bow_state == "HOLDING" and holding_breath:
			stage_txt = "BREATH HELD — LOCKED"
		_stage_label.text = stage_txt
		if holding_breath:
			_stage_label.add_theme_color_override("font_color", TimberUITheme.BREATH_CYAN)
		elif draw_fatigue > 0.65:
			_stage_label.add_theme_color_override("font_color", TimberUITheme.DANGER_RED)
		else:
			_stage_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)

	if _quiver_label:
		_quiver_label.text = "Arrows: %d / %d" % [arrows, max_arrows]
		if arrows <= 0:
			_quiver_label.add_theme_color_override("font_color", TimberUITheme.DANGER_RED)
		elif arrows <= 3:
			_quiver_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
		else:
			_quiver_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)

	# Draw tension bar
	if _draw_bar:
		_draw_bar.value = draw_ratio * 100.0
		_draw_pct_label.text = "%d%%" % int(round(draw_ratio * 100.0))
		if draw_fatigue > 0.65:
			_draw_fill_sb.bg_color = TimberUITheme.ACCENT_AMBER.lerp(TimberUITheme.DANGER_RED, clampf((draw_fatigue - 0.65) / 0.35, 0.0, 1.0))
		elif draw_ratio >= 0.92:
			_draw_fill_sb.bg_color = Color(0.96, 0.72, 0.30, 1.0)
		else:
			_draw_fill_sb.bg_color = TimberUITheme.STEALTH_GREEN.lerp(TimberUITheme.ACCENT_AMBER, draw_ratio)

	# Breath bar
	if _breath_bar:
		_breath_bar.value = breath_ratio * 100.0
		if breath_exhausted:
			_breath_status_label.text = "RECOVERING"
			_breath_status_label.add_theme_color_override("font_color", TimberUITheme.DANGER_RED)
		elif holding_breath:
			_breath_status_label.text = "HOLDING"
			_breath_status_label.add_theme_color_override("font_color", TimberUITheme.BREATH_CYAN)
		else:
			_breath_status_label.text = "Steady"
			_breath_status_label.add_theme_color_override("font_color", TimberUITheme.STEALTH_GREEN)

	# Posture & view badge
	if _posture_label:
		_posture_label.text = posture.to_upper()
		match posture:
			"Sprinting":
				_posture_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
			"Crouched", "Slow Stalk":
				_posture_label.add_theme_color_override("font_color", TimberUITheme.STEALTH_GREEN)
			_:
				_posture_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)

	if first_person != _is_first_person:
		_is_first_person = first_person
		_refresh_keybind_hints()

	# 12-segment acoustic noise meter
	var active_segs := int(ceil(noise_level * 12.0))
	if noise_level < 0.03:
		active_segs = 0
	for i in range(_noise_segments.size()):
		var seg := _noise_segments[i]
		if i < active_segs:
			if i < 4:
				seg.color = TimberUITheme.STEALTH_GREEN
			elif i < 8:
				seg.color = TimberUITheme.ACCENT_AMBER
			else:
				seg.color = TimberUITheme.DANGER_RED
		else:
			seg.color = Color(0.12, 0.16, 0.13, 0.45)

	# Noise event label & TWIG SNAP alert flash
	var is_twig := noise_label.to_upper().contains("TWIG")
	if is_twig:
		_twig_flash_timer = 1.65
	if _noise_event_label:
		if noise_label.is_empty():
			_noise_event_label.text = "Quiet" if noise_level < 0.15 else "Audible"
			_noise_event_label.add_theme_color_override(
				"font_color",
				TimberUITheme.STEALTH_GREEN if noise_level < 0.35 else TimberUITheme.ACCENT_AMBER
			)
		else:
			_noise_event_label.text = noise_label
			_noise_event_label.add_theme_color_override(
				"font_color",
				TimberUITheme.DANGER_RED if (is_twig or noise_level > 0.72) else TimberUITheme.ACCENT_AMBER
			)


func update_hunt_stats(harvested: int, total_deer: int, last_shot_text: String = "") -> void:
	_harvested_count = harvested
	_total_deer_count = total_deer
	if _harvest_label:
		_harvest_label.text = "Deer Harvested: %d / %d" % [_harvested_count, _total_deer_count]
	if _last_shot_label:
		if not last_shot_text.is_empty():
			_last_shot_label.text = last_shot_text
			_last_shot_label.visible = true
		else:
			_last_shot_label.visible = false


func show_toast(message: String, accent_color: Color = Color(0.92, 0.72, 0.35), duration: float = 3.2) -> void:
	if not _toast_panel or not _toast_label:
		return
	_toast_label.text = message
	_toast_style.border_color = accent_color
	_toast_duration = maxf(0.8, duration)
	_toast_timer = _toast_duration
	_toast_panel.visible = true
	_toast_panel.modulate.a = 0.0


func _process(delta: float) -> void:
	_pulse_time += delta

	# Step reticle drawing & smooth contraction
	if _reticle:
		_reticle.step(delta)

	# Smooth hold-breath vignette overlay
	var target_vig := 0.0
	if _is_holding_breath:
		target_vig = 0.78
	elif _aim_ratio > 0.1:
		target_vig = 0.18 * _aim_ratio
	if _breath_exhausted:
		target_vig = maxf(target_vig, 0.32 + 0.12 * sin(_pulse_time * 5.2))
	_vignette_intensity = lerpf(_vignette_intensity, target_vig, clampf(delta * 6.0, 0.0, 1.0))
	if _vignette_mat:
		_vignette_mat.set_shader_parameter("intensity", _vignette_intensity)
		var tint := Color(0.02, 0.05, 0.06, 1.0)
		if _breath_exhausted:
			tint = Color(0.10, 0.03, 0.02, 1.0)
		_vignette_mat.set_shader_parameter("tint_color", tint)

	# Breath bar pulsing color when exhausted
	if _breath_fill_sb:
		if _breath_exhausted:
			var pulse := 0.5 + 0.5 * sin(_pulse_time * 8.0)
			_breath_fill_sb.bg_color = TimberUITheme.ACCENT_AMBER.lerp(TimberUITheme.DANGER_RED, pulse)
		elif _is_holding_breath:
			_breath_fill_sb.bg_color = TimberUITheme.BREATH_CYAN
		else:
			_breath_fill_sb.bg_color = TimberUITheme.STEALTH_GREEN

	# Twig snap flash banner decay
	if _twig_flash_timer > 0.0:
		_twig_flash_timer = maxf(0.0, _twig_flash_timer - delta)
		if _twig_flash_panel:
			_twig_flash_panel.visible = _twig_flash_timer > 0.0
			var flash_pulse := 0.72 + 0.28 * sin(_pulse_time * 16.0)
			_twig_flash_panel.modulate.a = minf(1.0, _twig_flash_timer * 2.0) * flash_pulse
	elif _twig_flash_panel and _twig_flash_panel.visible:
		_twig_flash_panel.visible = false

	# Subtle live wind speed variation for atmosphere
	if _wind_label:
		var wind_spd := 2.4 + sin(_pulse_time * 0.28) * 0.35 + cos(_pulse_time * 0.13) * 0.2
		_wind_label.text = "Wind: NE %.1f m/s  ↗" % wind_spd

	# Toast fade-in / hold / fade-out
	if _toast_timer > 0.0 and _toast_panel:
		_toast_timer -= delta
		var elapsed := _toast_duration - _toast_timer
		var alpha := 1.0
		if elapsed < 0.25:
			alpha = clampf(elapsed / 0.25, 0.0, 1.0)
		elif _toast_timer < 0.55:
			alpha = clampf(_toast_timer / 0.55, 0.0, 1.0)
		_toast_panel.modulate.a = alpha
		if _toast_timer <= 0.0:
			_toast_panel.visible = false
