extends CanvasLayer
## Minimalist Diegetic-Inspired Bowhunting HUD (Layer 10):
## - Center focal reticle + left curved draw-tension arc + right curved breath arc
## - Transient micro-stage indicator only during Pulling / Nocking transitions
## - Bottom-left vector hunter posture glyph + 5-bar curved acoustic wave meter + subtle 1P/3P pill
## - Bottom-right vector quiver arrow glyph + clean count + bow name (auto-dimming when idle)
## - Top-right floating compass/hunt strip (wind, time-of-day glyph, antler count)
## - Lower-center contextual interact prompt pill (Lodge Bed & Wall Bows with sleek stat bars)
## - Borderless floating toast ribbon with subtle fading accent underline
## - Smooth full-screen Sleep Fade transition with midpoint callback

const VIGNETTE_SHADER_CODE := """
shader_type canvas_item;

uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float softness : hint_range(0.05, 0.8) = 0.42;
uniform vec4 tint_color : source_color = vec4(0.02, 0.05, 0.06, 1.0);

void fragment() {
	vec2 uv = UV - vec2(0.5);
	float dist = length(uv * vec2(1.18, 1.0));
	float vig = smoothstep(0.32, 0.32 + softness, dist);
	float alpha = clamp(vig * intensity * 0.82, 0.0, 0.82);
	COLOR = vec4(tint_color.rgb, alpha);
}
"""


# ==============================================================================
# 1. Center Precision Reticle + Curved Left Draw Arc & Right Breath Arc
# ==============================================================================
class ArcheryReticle extends Control:
	var bow_state: String = "IDLE"
	var draw_ratio: float = 0.0
	var aim_ratio: float = 0.0
	var is_holding_breath: bool = false
	var breath_ratio: float = 1.0
	var breath_exhausted: bool = false
	var draw_fatigue: float = 0.0
	var sway_spread: float = 0.0

	var _visual_aperture: float = 0.0
	var _visual_radius: float = 28.0
	var _draw_arc_alpha: float = 0.0
	var _breath_arc_alpha: float = 0.0
	var _stage_alpha: float = 0.0
	var _stage_text: String = ""
	var _time: float = 0.0

	func step(delta: float) -> void:
		_time += delta
		var engaged := (
			aim_ratio > 0.05
			or draw_ratio > 0.01
			or bow_state in ["READY_NOCKED", "DRAWING", "HOLDING", "RELEASING"]
		)
		var target_alpha := clampf(maxf(aim_ratio, draw_ratio * 1.15), 0.36 if engaged else 0.0, 1.0)
		_visual_aperture = lerpf(_visual_aperture, target_alpha, clampf(delta * 10.0, 0.0, 1.0))

		var base_r := lerpf(32.0, 15.0, clampf(draw_ratio, 0.0, 1.0))
		if is_holding_breath:
			base_r *= 0.82
		base_r += sway_spread * (4.5 if is_holding_breath else 11.5)
		_visual_radius = lerpf(_visual_radius, base_r, clampf(delta * 12.0, 0.0, 1.0))

		# Left curved draw arc: only visible while drawing/holding (draw_ratio > 0.01)
		var target_draw_a := 1.0 if draw_ratio > 0.01 else 0.0
		_draw_arc_alpha = lerpf(_draw_arc_alpha, target_draw_a, clampf(delta * 12.0, 0.0, 1.0))

		# Right curved breath arc: only appears while holding breath or recharging (< 0.98)
		var show_breath := is_holding_breath or breath_ratio < 0.98 or breath_exhausted
		_breath_arc_alpha = lerpf(_breath_arc_alpha, 1.0 if show_breath else 0.0, clampf(delta * 9.0, 0.0, 1.0))

		# Transient micro-stage indicator ONLY during Pulling / Nocking transition
		var active_stage := ""
		if bow_state == "REACH_QUIVER" or bow_state == "PULL_ARROW":
			active_stage = "Pulling"
		elif bow_state == "NOCK_ARROW":
			active_stage = "Nocking"
		if active_stage != "":
			_stage_text = active_stage
			_stage_alpha = lerpf(_stage_alpha, 0.82, clampf(delta * 14.0, 0.0, 1.0))
		else:
			_stage_alpha = lerpf(_stage_alpha, 0.0, clampf(delta * 10.0, 0.0, 1.0))

		queue_redraw()

	func _draw() -> void:
		var center := size * 0.5
		var sway_amp := sway_spread * (1.8 if is_holding_breath else 6.2) * _visual_aperture
		var sway_offset := Vector2(
			sin(_time * 2.3) * sway_amp,
			cos(_time * 1.7 + 0.6) * sway_amp * 0.72
		)
		var c := center + sway_offset

		# --- Idle Minimal Translucent Center Dot (alpha ~ 0.32) ---
		var idle_alpha := lerpf(0.32, 0.0, clampf(_visual_aperture * 1.4, 0.0, 1.0))
		if idle_alpha > 0.02:
			draw_circle(center, 2.5, Color(0.01, 0.02, 0.015, idle_alpha * 0.55))
			draw_circle(center, 1.5, Color(0.95, 0.94, 0.89, idle_alpha))

		# --- Precision Sight Aperture (when aiming, nocked, or drawing) ---
		if _visual_aperture > 0.02:
			var a := _visual_aperture
			var ring_col := Color(0.95, 0.93, 0.88, 0.82 * a)
			if is_holding_breath:
				ring_col = Color(0.88, 0.98, 1.0, 0.96 * a) # Cool steady ice-white
			elif draw_ratio >= 0.92:
				ring_col = Color(0.96, 0.72, 0.32, 0.95 * a) # Warm full-draw amber
			if draw_fatigue > 0.45:
				var f_t := clampf((draw_fatigue - 0.45) / 0.55, 0.0, 1.0)
				var f_pulse := 0.55 + 0.45 * sin(_time * 9.0)
				ring_col = ring_col.lerp(Color(0.94, 0.36, 0.24, 0.95 * a), f_t * 0.65 * f_pulse)

			var r := _visual_radius

			# Crisp shadow ring + minimalist aperture circle
			draw_arc(c, r, 0.0, TAU, 56, Color(0.01, 0.02, 0.015, 0.42 * a), 2.8, true)
			draw_arc(c, r, 0.0, TAU, 56, ring_col, 1.35, true)

			# Ultra-clean subtle cardinal sight ticks
			var tick_col := Color(ring_col.r, ring_col.g, ring_col.b, ring_col.a * 0.68)
			draw_line(c + Vector2(-r - 6.0, 0.0), c + Vector2(-r - 2.0, 0.0), tick_col, 1.2, true)
			draw_line(c + Vector2(r + 2.0, 0.0), c + Vector2(r + 6.0, 0.0), tick_col, 1.2, true)
			draw_line(c + Vector2(0.0, -r - 5.5), c + Vector2(0.0, -r - 1.5), tick_col, 1.2, true)

			# Primary 20m precision fiber dot (+ delicate 35m/50m sub-pins when tightly aiming)
			var primary_col := Color(0.96, 0.95, 0.90, 0.94 * a)
			if is_holding_breath:
				primary_col = Color(0.86, 0.99, 1.0, 1.0 * a)
			elif draw_ratio >= 0.92:
				primary_col = Color(1.0, 0.78, 0.34, 1.0 * a)

			draw_circle(c, 3.0, Color(0.01, 0.02, 0.015, 0.58 * a))
			draw_circle(c, 1.9, primary_col)

			if aim_ratio > 0.35 or draw_ratio > 0.35:
				var sub_a := clampf(maxf(aim_ratio, draw_ratio) - 0.30, 0.0, 0.70) * a
				if r > 12.0:
					draw_circle(c + Vector2(0.0, 8.5), 1.7, Color(0.01, 0.02, 0.015, 0.42 * sub_a))
					draw_circle(c + Vector2(0.0, 8.5), 1.1, Color(0.96, 0.78, 0.32, 0.80 * sub_a))
				if r > 20.0:
					draw_circle(c + Vector2(0.0, 16.5), 1.5, Color(0.01, 0.02, 0.015, 0.36 * sub_a))
					draw_circle(c + Vector2(0.0, 16.5), 1.0, Color(0.92, 0.40, 0.30, 0.68 * sub_a))

		# --- Diegetic Curved Side Arcs (Radius ~36px hugging the reticle) ---
		var arc_r := maxf(36.0, _visual_radius + 10.0)
		var arc_half_span := 0.56 # ~64 degrees total sleek vertical hug

		# Left Curved Arc: Draw Tension (only visible when draw_ratio > 0.01)
		if _draw_arc_alpha > 0.02:
			var da := _draw_arc_alpha
			var left_bot := PI - arc_half_span
			var left_top := PI + arc_half_span
			# Faint dark backing track
			draw_arc(center, arc_r, left_bot, left_top, 28, Color(0.01, 0.02, 0.015, 0.36 * da), 3.6, true)
			draw_arc(center, arc_r, left_bot, left_top, 28, Color(0.92, 0.90, 0.84, 0.16 * da), 1.8, true)

			var fill_ratio := clampf(draw_ratio, 0.0, 1.0)
			if fill_ratio > 0.005:
				var fill_end := left_bot + fill_ratio * (arc_half_span * 2.0)
				var draw_col := Color(0.94, 0.88, 0.76, 0.86 * da).lerp(
					Color(0.96, 0.70, 0.30, 0.96 * da),
					clampf(fill_ratio * 1.15, 0.0, 1.0)
				)
				if draw_fatigue > 0.45:
					var ft := clampf((draw_fatigue - 0.45) / 0.55, 0.0, 1.0)
					var pulse := 0.50 + 0.50 * sin(_time * 10.0)
					draw_col = draw_col.lerp(Color(0.94, 0.30, 0.22, 0.98 * da), ft * (0.45 + 0.55 * pulse))
				draw_arc(center, arc_r, left_bot, fill_end, 28, draw_col, 2.3, true)

		# Right Curved Arc: Breath / Lung Capacity (only while holding or < 0.98)
		if _breath_arc_alpha > 0.02:
			var ba := _breath_arc_alpha
			var right_top := -arc_half_span
			var right_bot := arc_half_span
			# Faint dark backing track
			draw_arc(center, arc_r, right_top, right_bot, 28, Color(0.01, 0.02, 0.015, 0.36 * ba), 3.6, true)
			draw_arc(center, arc_r, right_top, right_bot, 28, Color(0.84, 0.94, 0.96, 0.16 * ba), 1.8, true)

			var br := clampf(breath_ratio, 0.0, 1.0)
			if br > 0.005:
				# Fills upward from bottom-right (+arc_half_span) toward top-right (-arc_half_span)
				var fill_start := right_bot - br * (arc_half_span * 2.0)
				var breath_col := Color(0.82, 0.90, 0.86, 0.72 * ba)
				if breath_exhausted:
					var pulse := 0.50 + 0.50 * sin(_time * 9.5)
					breath_col = Color(0.96, 0.62, 0.24, 0.92 * ba).lerp(Color(0.92, 0.32, 0.24, 0.96 * ba), pulse)
				elif is_holding_breath:
					breath_col = Color(0.72, 0.95, 1.0, 0.96 * ba)
				draw_arc(center, arc_r, fill_start, right_bot, 28, breath_col, 2.3, true)

		# --- Tiny Micro-Stage Indicator (ONLY during Pulling / Nocking) ---
		if _stage_alpha > 0.02 and not _stage_text.is_empty():
			var font := get_theme_default_font()
			if font == null:
				font = ThemeDB.fallback_font
			if font != null:
				var fsize := 11
				var txt := _stage_text.to_upper()
				var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize).x
				var pos := Vector2(center.x - tw * 0.5, center.y + arc_r + 22.0)
				draw_string(font, pos + Vector2(1.0, 1.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.01, 0.02, 0.015, 0.62 * _stage_alpha))
				draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.94, 0.92, 0.86, _stage_alpha))


# ==============================================================================
# 2. Bottom-Left Minimalist Stealth & 5-Bar Curved Acoustic Wave Glyph
# ==============================================================================
class StealthAcousticGlyph extends Control:
	var posture: String = "Standing"
	var noise_level: float = 0.0
	var is_first_person: bool = false
	var twig_timer: float = 0.0
	var cam_flash_timer: float = 0.0

	var _smooth_noise: float = 0.0
	var _smooth_alpha: float = 0.35
	var _time: float = 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(138, 44)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func step(delta: float) -> void:
		_time += delta
		_smooth_noise = lerpf(_smooth_noise, clampf(noise_level, 0.0, 1.0), clampf(delta * 10.0, 0.0, 1.0))
		if twig_timer > 0.0:
			twig_timer = maxf(0.0, twig_timer - delta)
		if cam_flash_timer > 0.0:
			cam_flash_timer = maxf(0.0, cam_flash_timer - delta)

		var active := _smooth_noise > 0.04 or twig_timer > 0.0
		var target_a := 0.94 if twig_timer > 0.0 else (lerpf(0.50, 0.95, _smooth_noise) if active else 0.35)
		_smooth_alpha = lerpf(_smooth_alpha, target_a, clampf(delta * 7.5, 0.0, 1.0))
		queue_redraw()

	func _draw() -> void:
		var base := Vector2(18.0, size.y - 8.0)
		var a := _smooth_alpha

		# Posture silhouette color
		var fig_col := Color(0.92, 0.92, 0.88, a)
		if twig_timer > 0.0:
			fig_col = TimberUITheme.DANGER_RED
			fig_col.a = a
		elif posture == "Sprinting":
			fig_col = TimberUITheme.ACCENT_AMBER
			fig_col.a = a
		elif posture == "Crouched" or posture == "Slow Stalk":
			fig_col = TimberUITheme.STEALTH_GREEN
			fig_col.a = a

		var shd := Color(0.01, 0.02, 0.015, 0.50 * a)

		# Draw clean vector hunter silhouette (18x24px)
		if posture == "Crouched" or posture == "Slow Stalk":
			# Low crouched stalking silhouette
			var head := base + Vector2(3.5, -14.5)
			var shoulder := base + Vector2(1.5, -10.5)
			var hip := base + Vector2(-3.5, -6.5)
			var knee_f := base + Vector2(2.5, -4.5)
			var foot_f := base + Vector2(4.0, 0.0)
			var foot_b := base + Vector2(-5.5, 0.0)
			_draw_limb_shadowed(shoulder, hip, 2.4, fig_col, shd)
			_draw_limb_shadowed(hip, knee_f, 2.0, fig_col, shd)
			_draw_limb_shadowed(knee_f, foot_f, 1.8, fig_col, shd)
			_draw_limb_shadowed(hip, foot_b, 1.8, fig_col, shd)
			draw_circle(head + Vector2(1.0, 1.0), 2.7, shd)
			draw_circle(head, 2.5, fig_col)
		elif posture == "Sprinting":
			# Forward-leaning running silhouette
			var head := base + Vector2(5.5, -21.0)
			var shoulder := base + Vector2(3.2, -16.5)
			var hip := base + Vector2(-1.2, -9.5)
			var foot_f := base + Vector2(5.5, -1.0)
			var foot_b := base + Vector2(-6.5, -1.5)
			_draw_limb_shadowed(shoulder, hip, 2.4, fig_col, shd)
			_draw_limb_shadowed(hip, foot_f, 1.9, fig_col, shd)
			_draw_limb_shadowed(hip, foot_b, 1.9, fig_col, shd)
			draw_circle(head + Vector2(1.0, 1.0), 2.7, shd)
			draw_circle(head, 2.5, fig_col)
		else:
			# Calm standing / walking silhouette
			var head := base + Vector2(0.0, -22.0)
			var shoulder := base + Vector2(0.0, -17.5)
			var hip := base + Vector2(0.0, -9.5)
			var foot_l := base + Vector2(-3.2, 0.0)
			var foot_r := base + Vector2(3.2, 0.0)
			_draw_limb_shadowed(shoulder, hip, 2.5, fig_col, shd)
			_draw_limb_shadowed(hip, foot_l, 1.9, fig_col, shd)
			_draw_limb_shadowed(hip, foot_r, 1.9, fig_col, shd)
			draw_circle(head + Vector2(1.0, 1.0), 2.7, shd)
			draw_circle(head, 2.5, fig_col)

		# 5-Bar Curved Acoustic Wave Meter radiating beside the hunter
		var wave_origin := base + Vector2(8.0, -11.5)
		var active_bars := int(ceil(_smooth_noise * 5.0))
		if _smooth_noise < 0.04:
			active_bars = 0
		if twig_timer > 0.0:
			active_bars = 5

		for i in range(5):
			var r := 7.0 + float(i) * 5.4
			var half_ang := 0.56 + float(i) * 0.04
			var is_lit := i < active_bars
			var bar_col: Color
			if is_lit:
				if i <= 1:
					bar_col = TimberUITheme.STEALTH_GREEN
				elif i <= 3:
					bar_col = TimberUITheme.ACCENT_AMBER
				else:
					bar_col = TimberUITheme.DANGER_RED
				bar_col.a = clampf(a * (1.0 if twig_timer > 0.0 else 0.92), 0.25, 1.0)
			else:
				bar_col = Color(0.86, 0.88, 0.82, 0.16 * (0.6 + 0.4 * a))

			var w := 2.2 if is_lit else 1.4
			if is_lit:
				draw_arc(wave_origin, r, -half_ang, half_ang, 16, Color(0.01, 0.02, 0.015, 0.40 * bar_col.a), w + 1.4, true)
			draw_arc(wave_origin, r, -half_ang, half_ang, 16, bar_col, w, true)

		# Brief crisp pulsing red ripple ring + tiny "SNAP" flash on twig snap (1.2s)
		if twig_timer > 0.0:
			var t_norm := 1.0 - clampf(twig_timer / 1.2, 0.0, 1.0)
			var ripple_r := lerpf(10.0, 38.0, t_norm)
			var ripple_a := (1.0 - t_norm) * 0.88
			draw_arc(wave_origin, ripple_r, 0.0, TAU, 36, Color(0.95, 0.30, 0.24, ripple_a), 2.0, true)

			var font := get_theme_default_font()
			if font == null:
				font = ThemeDB.fallback_font
			if font != null:
				var snap_a := clampf(twig_timer / 0.35, 0.0, 1.0) * (0.75 + 0.25 * sin(_time * 18.0))
				var pos := Vector2(wave_origin.x + 36.0, wave_origin.y + 4.0)
				draw_string(font, pos + Vector2(1.0, 1.0), "SNAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.02, 0.01, 0.01, 0.70 * snap_a))
				draw_string(font, pos, "SNAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.38, 0.30, snap_a))
		else:
			# Subtle low-opacity 1P / 3P camera pill beside the acoustic waves
			var font := get_theme_default_font()
			if font == null:
				font = ThemeDB.fallback_font
			if font != null:
				var cam_a := 0.36 + 0.50 * clampf(cam_flash_timer / 1.2, 0.0, 1.0)
				var mode_txt := "1P" if is_first_person else "3P"
				var pill_rect := Rect2(wave_origin.x + 36.0, wave_origin.y - 8.5, 24.0, 16.0)
				draw_rect(pill_rect, Color(0.05, 0.075, 0.06, 0.42 * cam_a), true)
				draw_rect(pill_rect, Color(0.84, 0.88, 0.80, 0.28 * cam_a), false, 1.0)
				var txt_col := TimberUITheme.ACCENT_AMBER if cam_flash_timer > 0.0 else Color(0.90, 0.92, 0.86, 1.0)
				txt_col.a = cam_a
				draw_string(font, Vector2(pill_rect.position.x + 5.0, pill_rect.position.y + 12.0), mode_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, txt_col)

	func _draw_limb_shadowed(p1: Vector2, p2: Vector2, w: float, col: Color, shd: Color) -> void:
		draw_line(p1 + Vector2(1.0, 1.0), p2 + Vector2(1.0, 1.0), shd, w + 0.8, true)
		draw_line(p1, p2, col, w, true)


# ==============================================================================
# 3. Bottom-Right Minimalist Quiver Glyph (Vector Arrow + Count + Bow Name)
# ==============================================================================
class QuiverGlyph extends Control:
	var arrows: int = 12
	var bow_name: String = "Recurve"
	var is_active: bool = false

	var _alpha: float = 0.48

	func _init() -> void:
		custom_minimum_size = Vector2(142, 48)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func step(delta: float) -> void:
		var target_a := 1.0 if (is_active or arrows <= 3) else 0.48
		_alpha = lerpf(_alpha, target_a, clampf(delta * 8.0, 0.0, 1.0))
		queue_redraw()

	func _draw() -> void:
		var a := _alpha
		var font := get_theme_default_font()
		if font == null:
			font = ThemeDB.fallback_font
		if font == null:
			return

		var count_txt := str(arrows)
		var count_size := 26
		var count_w := font.get_string_size(count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, count_size).x

		var right_x := size.x - 2.0
		var count_pos := Vector2(right_x - count_w, 26.0)

		var count_col := TimberUITheme.TEXT_IVORY
		if arrows <= 0:
			count_col = TimberUITheme.DANGER_RED
		elif arrows <= 3:
			count_col = TimberUITheme.ACCENT_AMBER
		count_col.a = a

		# Bold arrow count with soft shadow
		draw_string(font, count_pos + Vector2(1.0, 1.5), count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, count_size, Color(0.01, 0.02, 0.015, 0.60 * a))
		draw_string(font, count_pos, count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, count_size, count_col)

		# Crisp diagonal vector arrow icon to the left of the count
		var icon_center := Vector2(count_pos.x - 19.0, 17.5)
		var tip := icon_center + Vector2(9.0, -9.0)
		var tail := icon_center + Vector2(-9.0, 9.0)
		var shd := Color(0.01, 0.02, 0.015, 0.55 * a)
		var shaft_col := Color(0.95, 0.93, 0.87, a)
		var fletch_col := Color(TimberUITheme.ACCENT_AMBER.r, TimberUITheme.ACCENT_AMBER.g, TimberUITheme.ACCENT_AMBER.b, a)

		# Shadow + shaft
		draw_line(tail + Vector2(1.0, 1.0), tip + Vector2(1.0, 1.0), shd, 2.6, true)
		draw_line(tail, tip, shaft_col, 1.8, true)

		# Broadhead tip
		var head_pts := PackedVector2Array([
			tip + Vector2(2.5, -2.5),
			tip + Vector2(-5.5, -1.5),
			tip + Vector2(-1.5, 1.5),
			tip + Vector2(1.5, 5.5),
		])
		draw_colored_polygon(head_pts, fletch_col)

		# Fletching feathers
		draw_line(tail, tail + Vector2(-1.0, -5.0), fletch_col, 1.5, true)
		draw_line(tail, tail + Vector2(5.0, 1.0), fletch_col, 1.5, true)
		var mid_tail := tail.lerp(tip, 0.22)
		draw_line(mid_tail, mid_tail + Vector2(-1.0, -4.5), fletch_col, 1.4, true)
		draw_line(mid_tail, mid_tail + Vector2(4.5, 1.0), fletch_col, 1.4, true)

		# Muted bow short-name underneath
		var short_bow := _shorten_bow_name(bow_name)
		var bow_size := 11
		var bow_w := font.get_string_size(short_bow, HORIZONTAL_ALIGNMENT_LEFT, -1, bow_size).x
		var bow_pos := Vector2(right_x - bow_w, 42.0)
		var bow_col := Color(TimberUITheme.TEXT_MUTED.r, TimberUITheme.TEXT_MUTED.g, TimberUITheme.TEXT_MUTED.b, a * 0.82)
		draw_string(font, bow_pos + Vector2(1.0, 1.0), short_bow, HORIZONTAL_ALIGNMENT_LEFT, -1, bow_size, Color(0.01, 0.02, 0.015, 0.55 * a))
		draw_string(font, bow_pos, short_bow, HORIZONTAL_ALIGNMENT_LEFT, -1, bow_size, bow_col)

	func _shorten_bow_name(full: String) -> String:
		var trimmed := full.strip_edges()
		if trimmed.is_empty():
			return "Recurve"
		if trimmed.length() <= 16:
			return trimmed
		var lower := trimmed.to_lower()
		if lower.contains("compound"):
			return "Compound"
		if lower.contains("longbow"):
			return "Longbow"
		if lower.contains("recurve"):
			return "Recurve"
		return trimmed.substr(0, 15) + "…"


# ==============================================================================
# 4. Top-Right Floating Compass / Hunt Strip (Wind, Time Glyph, Antler Count)
# ==============================================================================
class TopRightHuntStrip extends Control:
	var wind_speed: float = 2.4
	var wind_arrow: String = "↗"
	var time_of_day: String = "Golden Hour"
	var harvested: int = 0
	var total_deer: int = 8
	var last_shot_text: String = ""
	var last_shot_timer: float = 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(360, 44)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func step(delta: float) -> void:
		if last_shot_timer > 0.0:
			last_shot_timer = maxf(0.0, last_shot_timer - delta)
		queue_redraw()

	func _draw() -> void:
		var font := get_theme_default_font()
		if font == null:
			font = ThemeDB.fallback_font
		if font == null:
			return

		var fsize := 13
		var base_y := 18.0
		var col_main := Color(0.95, 0.94, 0.89, 0.90)
		var col_muted := Color(0.84, 0.86, 0.80, 0.76)
		var col_amber := Color(0.96, 0.74, 0.36, 0.95)
		var col_sep := Color(0.86, 0.88, 0.82, 0.30)

		# Right-to-left crisp floating layout:  [↗ 2.4]  ·  [☀ Golden Hour]  ·  [Antler 0/8]
		var cursor_x := size.x - 2.0

		# 1) Harvest count (0/8) + Antler silhouette
		var count_txt := "%d/%d" % [harvested, total_deer]
		var count_w := font.get_string_size(count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		cursor_x -= count_w
		_draw_text_shadowed(font, Vector2(cursor_x, base_y), count_txt, 14, col_amber)

		cursor_x -= 22.0
		_draw_antler_glyph(Vector2(cursor_x + 8.0, base_y - 5.0), col_amber)

		# Divider
		cursor_x -= 14.0
		draw_circle(Vector2(cursor_x, base_y - 4.5), 1.4, col_sep)
		cursor_x -= 14.0

		# 2) Time of Day word + tiny Sun/Horizon glyph
		var tod_txt := time_of_day if not time_of_day.is_empty() else "Golden Hour"
		var tod_w := font.get_string_size(tod_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		cursor_x -= tod_w
		_draw_text_shadowed(font, Vector2(cursor_x, base_y), tod_txt, fsize, col_main)

		cursor_x -= 18.0
		_draw_time_glyph(Vector2(cursor_x + 6.0, base_y - 4.5), tod_txt, col_amber)

		# Divider
		cursor_x -= 14.0
		draw_circle(Vector2(cursor_x, base_y - 4.5), 1.4, col_sep)
		cursor_x -= 14.0

		# 3) Wind arrow + speed
		var wind_txt := "%s %.1f" % [wind_arrow, wind_speed]
		var wind_w := font.get_string_size(wind_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		cursor_x -= wind_w
		_draw_text_shadowed(font, Vector2(cursor_x, base_y), wind_txt, fsize, col_muted)

		# Subtle transient last-shot note underneath (auto-fades so corner stays clutter-free)
		if last_shot_timer > 0.0 and not last_shot_text.is_empty():
			var sub_a := clampf(last_shot_timer / 1.0, 0.0, 1.0) * 0.85
			var sub_w := font.get_string_size(last_shot_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
			var sub_col := Color(0.92, 0.92, 0.86, sub_a)
			_draw_text_shadowed(font, Vector2(size.x - 2.0 - sub_w, base_y + 18.0), last_shot_text, 11, sub_col)

	func _draw_text_shadowed(font: Font, pos: Vector2, txt: String, fsize: int, col: Color) -> void:
		draw_string(font, pos + Vector2(1.0, 1.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.01, 0.02, 0.015, 0.62 * col.a))
		draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)

	func _draw_antler_glyph(c: Vector2, col: Color) -> void:
		var shd := Color(0.01, 0.02, 0.015, 0.55 * col.a)
		for side in [-1.0, 1.0]:
			var s := float(side)
			var p0 := c + Vector2(s * 1.5, 4.5)
			var p1 := c + Vector2(s * 5.2, 0.5)
			var p2 := c + Vector2(s * 6.8, -4.8)
			var tine1 := c + Vector2(s * 3.0, -3.5)
			var tine2 := c + Vector2(s * 7.8, -1.2)
			draw_line(p0 + Vector2(1, 1), p1 + Vector2(1, 1), shd, 2.0, true)
			draw_line(p1 + Vector2(1, 1), p2 + Vector2(1, 1), shd, 1.8, true)
			draw_line(p0, p1, col, 1.4, true)
			draw_line(p1, p2, col, 1.3, true)
			draw_line(p1, tine1, col, 1.2, true)
			draw_line(p1.lerp(p2, 0.45), tine2, col, 1.1, true)

	func _draw_time_glyph(c: Vector2, tod: String, col: Color) -> void:
		var lower := tod.to_lower()
		var shd := Color(0.01, 0.02, 0.015, 0.55 * col.a)
		if lower.contains("dusk") or lower.contains("night") or lower.contains("twilight"):
			# Minimal crescent moon
			var moon_col := Color(0.80, 0.88, 0.96, col.a)
			draw_arc(c, 4.5, 0.4, PI * 1.65, 16, shd, 2.4, true)
			draw_arc(c, 4.5, 0.4, PI * 1.65, 16, moon_col, 1.6, true)
		elif lower.contains("dawn") or lower.contains("golden"):
			# Low sun resting on a delicate horizon line
			draw_line(c + Vector2(-6.5, 2.5), c + Vector2(6.5, 2.5), shd, 2.2, true)
			draw_line(c + Vector2(-6.5, 2.5), c + Vector2(6.5, 2.5), col, 1.3, true)
			draw_arc(c + Vector2(0.0, 2.5), 4.0, PI, TAU, 16, col, 1.5, true)
			draw_line(c + Vector2(0.0, -3.5), c + Vector2(0.0, -5.5), col, 1.2, true)
		else:
			# Clean morning sun dot + 4 tiny rays
			draw_circle(c + Vector2(0.5, 0.5), 3.3, shd)
			draw_circle(c, 2.8, col)
			for ang in [0.0, PI * 0.5, PI, PI * 1.5]:
				var dir := Vector2(cos(ang), sin(ang))
				draw_line(c + dir * 4.4, c + dir * 6.0, col, 1.2, true)


# ==============================================================================
# 5. Compact Stat Comparison Bars inside Contextual Interact Prompt Pill
# ==============================================================================
class InteractStatsBars extends Control:
	var stats: Dictionary = {}

	func _init() -> void:
		custom_minimum_size = Vector2(210, 0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_stats(new_stats: Dictionary) -> void:
		stats = new_stats
		if stats.is_empty():
			visible = false
			custom_minimum_size = Vector2(210, 0)
		else:
			visible = true
			custom_minimum_size = Vector2(210, float(stats.size()) * 17.0 + 4.0)
		queue_redraw()

	func _draw() -> void:
		if stats.is_empty():
			return
		var font := get_theme_default_font()
		if font == null:
			font = ThemeDB.fallback_font
		if font == null:
			return

		var y := 4.0
		var label_w := 56.0
		var bar_x := label_w + 8.0
		var bar_w := maxf(60.0, size.x - bar_x - 4.0)

		for key in stats.keys():
			var val := clampf(float(stats[key]), 0.0, 1.0)
			var lbl := str(key)
			draw_string(font, Vector2(0.0, y + 9.0), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, TimberUITheme.TEXT_MUTED)

			# Slim track
			var track_rect := Rect2(bar_x, y + 3.0, bar_w, 4.5)
			draw_rect(track_rect, Color(0.03, 0.045, 0.035, 0.78), true)
			# Amber fill
			var fill_col := TimberUITheme.ACCENT_AMBER if val >= 0.7 else Color(0.76, 0.80, 0.72, 0.88)
			draw_rect(Rect2(bar_x, y + 3.0, bar_w * val, 4.5), fill_col, true)
			y += 17.0


# ==============================================================================
# 6. Main HuntHUD Node State & Layout
# ==============================================================================
var _root: Control
var _vignette_rect: ColorRect
var _vignette_mat: ShaderMaterial
var _reticle: ArcheryReticle
var _stealth_glyph: StealthAcousticGlyph
var _quiver_glyph: QuiverGlyph
var _top_right_strip: TopRightHuntStrip

# Contextual Interact Prompt Pill (Lower-Center)
var _interact_panel: PanelContainer
var _interact_key_lbl: Label
var _interact_title_lbl: Label
var _interact_stats: InteractStatsBars
var _interact_visible_target: bool = false
var _interact_alpha: float = 0.0
var _interact_key_str: String = "E"

# Borderless Floating Toast Ribbon (Top-Center)
var _toast_holder: Control
var _toast_panel: PanelContainer
var _toast_label: Label
var _toast_underline: ColorRect
var _toast_timer: float = 0.0
var _toast_duration: float = 3.0

# Sleep Fade Transition Veil
var _sleep_veil: ColorRect
var _sleep_label: Label
var _sleep_rule: ColorRect
var _sleep_active: bool = false
var _sleep_phase: int = 0 # 0=idle, 1=fade_in, 2=hold, 3=fade_out
var _sleep_t: float = 0.0
var _sleep_midpoint_cb: Callable

# Live state cache
var _vignette_intensity: float = 0.0
var _is_holding_breath: bool = false
var _breath_exhausted: bool = false
var _aim_ratio: float = 0.0
var _is_first_person: bool = false
var _pulse_time: float = 0.0
var _harvested_count: int = 0
var _total_deer_count: int = 8
var _has_wind_vec: bool = false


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

	# 1. Subtle Hold-Breath Radial Vignette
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

	# 2. Center Focal Reticle + Curved Draw & Breath Arcs
	_reticle = ArcheryReticle.new()
	_reticle.name = "DynamicArcheryReticle"
	_reticle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_reticle)

	# 3. Clean Outer Margin Frame
	var outer := MarginContainer.new()
	outer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_theme_constant_override("margin_left", 28)
	outer.add_theme_constant_override("margin_right", 28)
	outer.add_theme_constant_override("margin_top", 22)
	outer.add_theme_constant_override("margin_bottom", 24)
	_root.add_child(outer)

	var layout := Control.new()
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_child(layout)

	_build_top_center_toast(layout)
	_build_top_right_strip(layout)
	_build_bottom_left_stealth(layout)
	_build_bottom_right_quiver(layout)
	_build_interact_prompt(layout)

	# 4. Full-Screen Sleep Fade Transition Veil (above all HUD widgets)
	_build_sleep_veil(_root)


func _build_top_center_toast(parent: Control) -> void:
	var holder := HBoxContainer.new()
	holder.anchor_left = 0.5
	holder.anchor_right = 0.5
	holder.anchor_top = 0.0
	holder.anchor_bottom = 0.0
	holder.offset_left = -340.0
	holder.offset_right = 340.0
	holder.offset_top = 6.0
	holder.offset_bottom = 54.0
	holder.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(holder)
	_toast_holder = holder

	_toast_panel = PanelContainer.new()
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ribbon_sb := StyleBoxFlat.new()
	ribbon_sb.bg_color = Color(0.035, 0.052, 0.042, 0.58)
	ribbon_sb.set_border_width_all(0)
	ribbon_sb.set_corner_radius_all(3)
	ribbon_sb.content_margin_left = 18
	ribbon_sb.content_margin_right = 18
	ribbon_sb.content_margin_top = 7
	ribbon_sb.content_margin_bottom = 6
	_toast_panel.add_theme_stylebox_override("panel", ribbon_sb)
	_toast_panel.modulate.a = 0.0
	_toast_panel.visible = false
	holder.add_child(_toast_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 5)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.add_child(vbox)

	_toast_label = Label.new()
	_toast_label.text = ""
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 14)
	_toast_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	TimberUITheme.apply_drop_shadow(_toast_label, 0.65)
	vbox.add_child(_toast_label)

	_toast_underline = ColorRect.new()
	_toast_underline.custom_minimum_size = Vector2(0, 1.5)
	_toast_underline.color = TimberUITheme.ACCENT_AMBER
	_toast_underline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_toast_underline)


func _build_top_right_strip(parent: Control) -> void:
	_top_right_strip = TopRightHuntStrip.new()
	_top_right_strip.name = "TopRightHuntStrip"
	_top_right_strip.anchor_left = 1.0
	_top_right_strip.anchor_right = 1.0
	_top_right_strip.anchor_top = 0.0
	_top_right_strip.anchor_bottom = 0.0
	_top_right_strip.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	parent.add_child(_top_right_strip)


func _build_bottom_left_stealth(parent: Control) -> void:
	_stealth_glyph = StealthAcousticGlyph.new()
	_stealth_glyph.name = "StealthAcousticGlyph"
	_stealth_glyph.anchor_left = 0.0
	_stealth_glyph.anchor_right = 0.0
	_stealth_glyph.anchor_top = 1.0
	_stealth_glyph.anchor_bottom = 1.0
	_stealth_glyph.grow_vertical = Control.GROW_DIRECTION_BEGIN
	parent.add_child(_stealth_glyph)


func _build_bottom_right_quiver(parent: Control) -> void:
	_quiver_glyph = QuiverGlyph.new()
	_quiver_glyph.name = "QuiverGlyph"
	_quiver_glyph.anchor_left = 1.0
	_quiver_glyph.anchor_right = 1.0
	_quiver_glyph.anchor_top = 1.0
	_quiver_glyph.anchor_bottom = 1.0
	_quiver_glyph.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_quiver_glyph.grow_vertical = Control.GROW_DIRECTION_BEGIN
	parent.add_child(_quiver_glyph)


func _build_interact_prompt(parent: Control) -> void:
	var holder := HBoxContainer.new()
	holder.anchor_left = 0.5
	holder.anchor_right = 0.5
	holder.anchor_top = 0.74
	holder.anchor_bottom = 0.74
	holder.offset_left = -220.0
	holder.offset_right = 220.0
	holder.offset_top = -18.0
	holder.offset_bottom = 96.0
	holder.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(holder)

	_interact_panel = PanelContainer.new()
	_interact_panel.name = "InteractPromptPill"
	_interact_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_interact_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var pill_sb := TimberUITheme.make_panel_style(
		Color(0.045, 0.068, 0.055, 0.76),
		Color(0.62, 0.72, 0.56, 0.28),
		1,
		6,
		14,
		9
	)
	_interact_panel.add_theme_stylebox_override("panel", pill_sb)
	_interact_panel.modulate.a = 0.0
	_interact_panel.visible = false
	holder.add_child(_interact_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_interact_panel.add_child(vbox)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 10)
	top_row.alignment = BoxContainer.ALIGNMENT_CENTER
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(top_row)

	# Sleek amber [E] keycap badge
	var key_badge := PanelContainer.new()
	key_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var key_sb := TimberUITheme.make_panel_style(
		Color(0.92, 0.68, 0.34, 0.22),
		TimberUITheme.ACCENT_AMBER,
		1,
		4,
		7,
		2
	)
	key_badge.add_theme_stylebox_override("panel", key_sb)
	top_row.add_child(key_badge)

	_interact_key_lbl = Label.new()
	_interact_key_lbl.text = "E"
	_interact_key_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_interact_key_lbl.add_theme_font_size_override("font_size", 13)
	_interact_key_lbl.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	key_badge.add_child(_interact_key_lbl)

	_interact_title_lbl = Label.new()
	_interact_title_lbl.text = ""
	_interact_title_lbl.add_theme_font_size_override("font_size", 14)
	_interact_title_lbl.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	TimberUITheme.apply_drop_shadow(_interact_title_lbl, 0.55)
	top_row.add_child(_interact_title_lbl)

	_interact_stats = InteractStatsBars.new()
	_interact_stats.visible = false
	vbox.add_child(_interact_stats)


func _build_sleep_veil(parent: Control) -> void:
	_sleep_veil = ColorRect.new()
	_sleep_veil.name = "SleepTransitionVeil"
	_sleep_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sleep_veil.color = Color(0.02, 0.028, 0.024, 1.0)
	_sleep_veil.modulate.a = 0.0
	_sleep_veil.visible = false
	_sleep_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(_sleep_veil)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sleep_veil.add_child(center)

	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 12)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(vbox)

	_sleep_label = Label.new()
	_sleep_label.text = "DAWN MIST"
	_sleep_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sleep_label.add_theme_font_size_override("font_size", 34)
	_sleep_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	_sleep_label.modulate.a = 0.0
	vbox.add_child(_sleep_label)

	var rule_wrap := CenterContainer.new()
	rule_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(rule_wrap)

	_sleep_rule = ColorRect.new()
	_sleep_rule.custom_minimum_size = Vector2(120, 1.5)
	_sleep_rule.color = TimberUITheme.ACCENT_AMBER
	_sleep_rule.modulate.a = 0.0
	_sleep_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule_wrap.add_child(_sleep_rule)


func _refresh_keybind_hints() -> void:
	if GameSettings:
		var lbl := _short_key(GameSettings.get_action_key_label("interact"))
		_interact_key_str = lbl if not lbl.is_empty() and lbl != "Unbound" else "E"
		if _interact_key_lbl:
			_interact_key_lbl.text = _interact_key_str


func _short_key(label: String) -> String:
	match label:
		"Left Click": return "LMB"
		"Right Click": return "RMB"
		"Middle Click": return "MMB"
		_: return label


# ==============================================================================
# Public HUD Contract API (100% compatible with forest_level.gd & player_controller.gd)
# ==============================================================================
func update_from_player(state: Dictionary) -> void:
	var bow_state := str(state.get("bow_state", "IDLE"))
	var draw_ratio := clampf(float(state.get("draw_ratio", 0.0)), 0.0, 1.0)
	var aim_ratio := clampf(float(state.get("aim_ratio", 0.0)), 0.0, 1.0)
	var holding_breath := bool(state.get("is_holding_breath", false))
	var breath_ratio := clampf(float(state.get("breath_ratio", 1.0)), 0.0, 1.0)
	var breath_exhausted := bool(state.get("breath_exhausted", false))
	var draw_fatigue := clampf(float(state.get("draw_fatigue", 0.0)), 0.0, 1.0)
	var arrows := int(state.get("arrows_in_quiver", state.get("arrows", 12)))
	var first_person := bool(state.get("is_first_person", false))
	var posture := str(state.get("posture", state.get("stance", "Standing")))
	var fallback_noise := NoiseBus.current_player_noise_level if NoiseBus else 0.0
	var fallback_label := NoiseBus.last_noise_label if NoiseBus else ""
	var noise_level := clampf(float(state.get("noise_level", fallback_noise)), 0.0, 1.0)
	var noise_label := str(state.get("noise_label", fallback_label))
	var sway_spread := clampf(float(state.get("sway_spread", 0.0)), 0.0, 1.0)
	var bow_name := str(state.get("bow_name", "Recurve"))
	var time_of_day := str(state.get("time_of_day", "Golden Hour"))

	_is_holding_breath = holding_breath
	_breath_exhausted = breath_exhausted
	_aim_ratio = aim_ratio

	# 1. Reticle & Curved Arcs
	if _reticle:
		_reticle.bow_state = bow_state
		_reticle.draw_ratio = draw_ratio
		_reticle.aim_ratio = aim_ratio
		_reticle.is_holding_breath = holding_breath
		_reticle.breath_ratio = breath_ratio
		_reticle.breath_exhausted = breath_exhausted
		_reticle.draw_fatigue = draw_fatigue
		_reticle.sway_spread = sway_spread

	# 2. Bottom-left Stealth & Acoustic Glyph
	if _stealth_glyph:
		_stealth_glyph.posture = posture
		_stealth_glyph.noise_level = noise_level
		if first_person != _is_first_person:
			_stealth_glyph.cam_flash_timer = 1.5
		_stealth_glyph.is_first_person = first_person
		if noise_label.to_upper().contains("TWIG"):
			_stealth_glyph.twig_timer = 1.2
	_is_first_person = first_person

	# 3. Bottom-right Quiver Glyph
	if _quiver_glyph:
		_quiver_glyph.arrows = arrows
		_quiver_glyph.bow_name = bow_name
		_quiver_glyph.is_active = (
			draw_ratio > 0.01
			or aim_ratio > 0.1
			or bow_state in ["REACH_QUIVER", "PULL_ARROW", "NOCK_ARROW", "READY_NOCKED", "DRAWING", "HOLDING", "RELEASING"]
		)

	# 4. Top-right Compass / Time-of-Day / Wind Strip
	if _top_right_strip:
		_top_right_strip.time_of_day = time_of_day
		var wv: Variant = state.get("wind_vec", null)
		if wv is Vector3 and (wv as Vector3).length() > 0.05:
			var v3 := wv as Vector3
			_has_wind_vec = true
			_top_right_strip.wind_speed = Vector2(v3.x, v3.z).length()
			_top_right_strip.wind_arrow = _wind_vector_to_arrow(v3)

	# 5. Contextual Interact Prompt Pill (Lodge Bed / Wall Bow)
	var prompt: Variant = state.get("interact_prompt", {})
	if prompt is Dictionary and not (prompt as Dictionary).is_empty() and str((prompt as Dictionary).get("title", "")).strip_edges() != "":
		var pd := prompt as Dictionary
		_interact_visible_target = true
		if _interact_title_lbl:
			_interact_title_lbl.text = str(pd.get("title", ""))
		if _interact_key_lbl:
			var custom_key := str(pd.get("key", ""))
			_interact_key_lbl.text = custom_key if not custom_key.is_empty() else _interact_key_str
		if _interact_stats:
			var stats_var: Variant = pd.get("stats", {})
			if stats_var is Dictionary and not (stats_var as Dictionary).is_empty():
				_interact_stats.set_stats(stats_var as Dictionary)
			else:
				_interact_stats.set_stats({})
	else:
		_interact_visible_target = false


func update_hunt_stats(harvested: int, total_deer: int, last_shot_text: String = "") -> void:
	_harvested_count = harvested
	_total_deer_count = total_deer
	if _top_right_strip:
		_top_right_strip.harvested = _harvested_count
		_top_right_strip.total_deer = _total_deer_count
		if not last_shot_text.is_empty():
			_top_right_strip.last_shot_text = last_shot_text
			_top_right_strip.last_shot_timer = 5.0


func show_toast(message: String, accent_color: Color = Color(0.92, 0.72, 0.35), duration: float = 3.2) -> void:
	if not _toast_panel or not _toast_label:
		return
	_toast_label.text = message
	if _toast_underline:
		_toast_underline.color = accent_color
	_toast_duration = clampf(duration, 1.0, 3.8)
	_toast_timer = _toast_duration
	_toast_panel.visible = true
	_toast_panel.modulate.a = 0.0


func play_sleep_transition(target_time_label: String, on_midpoint: Callable) -> void:
	if _sleep_active or _sleep_veil == null:
		return
	_sleep_active = true
	_sleep_phase = 1
	_sleep_t = 0.0
	_sleep_midpoint_cb = on_midpoint
	if _sleep_label:
		_sleep_label.text = _format_sleep_title(target_time_label)
		_sleep_label.modulate.a = 0.0
	if _sleep_rule:
		_sleep_rule.modulate.a = 0.0
	_sleep_veil.modulate.a = 0.0
	_sleep_veil.visible = true


func _format_sleep_title(raw: String) -> String:
	var cleaned := raw.strip_edges().to_upper()
	if cleaned.is_empty():
		return "DAWN MIST"
	var spaced := ""
	for i in range(cleaned.length()):
		spaced += cleaned[i]
		if i < cleaned.length() - 1:
			spaced += " "
	return spaced


func _wind_vector_to_arrow(wind: Vector3) -> String:
	# -Z is North (↑), +X is East (→)
	var ang := atan2(wind.x, -wind.z)
	var idx := int(round(fposmod(ang, TAU) / (TAU / 8.0))) % 8
	var arrows := ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
	return arrows[idx]


func _process(delta: float) -> void:
	_pulse_time += delta

	if _reticle:
		_reticle.step(delta)
	if _stealth_glyph:
		_stealth_glyph.step(delta)
	if _quiver_glyph:
		_quiver_glyph.step(delta)

	if _top_right_strip:
		if not _has_wind_vec:
			_top_right_strip.wind_speed = 2.4 + sin(_pulse_time * 0.28) * 0.35 + cos(_pulse_time * 0.13) * 0.2
			_top_right_strip.wind_arrow = "↗"
		_top_right_strip.step(delta)

	# Smooth Hold-Breath Radial Vignette
	var target_vig := 0.0
	if _is_holding_breath:
		target_vig = 0.72
	elif _aim_ratio > 0.15:
		target_vig = 0.15 * _aim_ratio
	if _breath_exhausted:
		target_vig = maxf(target_vig, 0.28 + 0.10 * sin(_pulse_time * 5.2))
	_vignette_intensity = lerpf(_vignette_intensity, target_vig, clampf(delta * 6.0, 0.0, 1.0))
	if _vignette_mat:
		_vignette_mat.set_shader_parameter("intensity", _vignette_intensity)
		var tint := Color(0.02, 0.05, 0.06, 1.0)
		if _breath_exhausted:
			tint = Color(0.10, 0.03, 0.02, 1.0)
		_vignette_mat.set_shader_parameter("tint_color", tint)

	# Contextual Interact Prompt Pill smooth alpha fade
	if _interact_panel:
		var target_ia := 1.0 if (_interact_visible_target and not _sleep_active) else 0.0
		_interact_alpha = lerpf(_interact_alpha, target_ia, clampf(delta * 11.0, 0.0, 1.0))
		_interact_panel.modulate.a = _interact_alpha
		_interact_panel.visible = _interact_alpha > 0.015

	# Minimalist Floating Toast Ribbon fade
	if _toast_timer > 0.0 and _toast_panel:
		_toast_timer -= delta
		var elapsed := _toast_duration - _toast_timer
		var alpha := 1.0
		if elapsed < 0.22:
			alpha = clampf(elapsed / 0.22, 0.0, 1.0)
		elif _toast_timer < 0.50:
			alpha = clampf(_toast_timer / 0.50, 0.0, 1.0)
		_toast_panel.modulate.a = alpha
		if _toast_underline:
			_toast_underline.modulate.a = clampf(_toast_timer / _toast_duration, 0.15, 0.92)
		if _toast_timer <= 0.0:
			_toast_panel.visible = false

	# Smooth Sleep Fade Transition (0.65s fade-in -> midpoint callback -> 0.70s hold -> 0.85s fade-out)
	if _sleep_active and _sleep_veil:
		_sleep_t += delta
		match _sleep_phase:
			1: # Fade in (0.65s)
				var p := clampf(_sleep_t / 0.65, 0.0, 1.0)
				_sleep_veil.modulate.a = smoothstep(0.0, 1.0, p)
				var lbl_p := clampf((p - 0.35) / 0.65, 0.0, 1.0)
				if _sleep_label:
					_sleep_label.modulate.a = lbl_p
				if _sleep_rule:
					_sleep_rule.modulate.a = lbl_p * 0.82
				if p >= 1.0:
					_sleep_phase = 2
					_sleep_t = 0.0
					if _sleep_midpoint_cb.is_valid():
						_sleep_midpoint_cb.call()
			2: # Hold at full dark (0.70s)
				_sleep_veil.modulate.a = 1.0
				if _sleep_label:
					_sleep_label.modulate.a = 1.0
				if _sleep_rule:
					_sleep_rule.modulate.a = 0.85
				if _sleep_t >= 0.70:
					_sleep_phase = 3
					_sleep_t = 0.0
			3: # Fade out (0.85s)
				var p := clampf(_sleep_t / 0.85, 0.0, 1.0)
				_sleep_veil.modulate.a = 1.0 - smoothstep(0.0, 1.0, p)
				var lbl_fade := 1.0 - clampf(p / 0.55, 0.0, 1.0)
				if _sleep_label:
					_sleep_label.modulate.a = lbl_fade
				if _sleep_rule:
					_sleep_rule.modulate.a = lbl_fade * 0.85
				if p >= 1.0:
					_sleep_active = false
					_sleep_phase = 0
					_sleep_veil.visible = false
					_sleep_veil.modulate.a = 0.0
