extends Control
## Atmospheric minimalist threaded loading screen with archery crest, sleek progress line,
## and short punchy 1-line wilderness tips.

const FALLBACK_SCENE := "res://scenes/main_menu.tscn"
const MIN_DISPLAY_SECONDS := 0.75
const TIP_ROTATE_SECONDS := 4.4

const HUNTING_TIPS: Array[String] = [
	"Step inside the timber hunting lodge to swap bows on the wall rack.",
	"Rest at the lodge bunk to shift between Dawn, Morning, Golden Hour, and Dusk.",
	"Hold Shift at full draw to steady your breath and lock your aim.",
	"Watch your footing — dry twigs can spook whitetails forty meters away.",
	"Press V anytime to toggle smoothly between First-Person and Third-Person view.",
	"Aim just behind the front shoulder at full draw for a clean vital shot.",
]

var _target_path: String = ""
var _progress_arr: Array = []
var _displayed_progress: float = 0.0
var _elapsed: float = 0.0
var _tip_timer: float = 0.0
var _tip_index: int = 0
var _request_started: bool = false
var _transitioning: bool = false
var _is_headless: bool = false

var _title_label: Label
var _status_label: Label
var _progress_bar: ProgressBar
var _percent_label: Label
var _tip_label: Label
var _backdrop: Control


class ForestCrestBackdrop extends Control:
	var pulse_phase: float = 0.0

	func _draw() -> void:
		var sz := size
		# Deep forest twilight backdrop
		draw_rect(Rect2(Vector2.ZERO, sz), Color(0.03, 0.048, 0.038, 1.0))
		draw_rect(Rect2(0.0, sz.y * 0.48, sz.x, sz.y * 0.52), Color(0.04, 0.064, 0.05, 0.72))

		# Subtle warm horizon glow
		var glow_center := Vector2(sz.x * 0.5, sz.y * 0.58)
		draw_circle(glow_center, sz.x * 0.34, Color(0.92, 0.68, 0.34, 0.04))
		draw_circle(glow_center, sz.x * 0.19, Color(0.92, 0.68, 0.34, 0.05))

		# Distant misty ridgeline silhouette
		var ridge := PackedVector2Array([
			Vector2(0.0, sz.y),
			Vector2(0.0, sz.y * 0.75),
			Vector2(sz.x * 0.14, sz.y * 0.66),
			Vector2(sz.x * 0.28, sz.y * 0.71),
			Vector2(sz.x * 0.44, sz.y * 0.62),
			Vector2(sz.x * 0.62, sz.y * 0.69),
			Vector2(sz.x * 0.79, sz.y * 0.61),
			Vector2(sz.x * 0.92, sz.y * 0.68),
			Vector2(sz.x, sz.y * 0.64),
			Vector2(sz.x, sz.y),
		])
		draw_colored_polygon(ridge, Color(0.022, 0.036, 0.028, 0.92))

		# Pine silhouettes along the bottom edge
		var pine_col := Color(0.015, 0.026, 0.02, 0.98)
		var count := 26
		for i in range(count):
			var frac := float(i) / float(count - 1)
			var px := frac * sz.x
			var h := 42.0 + fmod(float(i * 37), 54.0)
			var w := h * 0.34
			var base_y := sz.y
			var tri := PackedVector2Array([
				Vector2(px, base_y - h),
				Vector2(px - w, base_y),
				Vector2(px + w, base_y),
			])
			draw_colored_polygon(tri, pine_col)

		# Minimalist Archery Crest
		var cx := sz.x * 0.5
		var cy := sz.y * 0.32
		var ring_alpha := 0.52 + 0.16 * sin(pulse_phase * 2.1)
		var amber := Color(0.92, 0.68, 0.34, ring_alpha)
		var moss := Color(0.46, 0.58, 0.44, 0.35)

		draw_arc(Vector2(cx, cy), 42.0, 0.0, TAU, 48, moss, 1.2, true)
		draw_arc(Vector2(cx, cy), 32.0, -PI * 0.38, PI * 0.38, 28, amber, 2.0, true)
		var bow_top := Vector2(cx + cos(-PI * 0.38) * 32.0, cy + sin(-PI * 0.38) * 32.0)
		var bow_bot := Vector2(cx + cos(PI * 0.38) * 32.0, cy + sin(PI * 0.38) * 32.0)
		draw_line(bow_top, bow_bot, Color(0.95, 0.93, 0.88, 0.55), 1.2, true)
		draw_line(Vector2(cx - 44.0, cy), Vector2(cx + 46.0, cy), TimberUITheme.TEXT_IVORY, 1.8, true)
		var head := PackedVector2Array([
			Vector2(cx + 54.0, cy),
			Vector2(cx + 41.0, cy - 6.0),
			Vector2(cx + 44.0, cy),
			Vector2(cx + 41.0, cy + 6.0),
		])
		draw_colored_polygon(head, TimberUITheme.ACCENT_AMBER)
		draw_line(Vector2(cx - 42.0, cy), Vector2(cx - 50.0, cy - 6.0), amber, 1.5, true)
		draw_line(Vector2(cx - 35.0, cy), Vector2(cx - 43.0, cy - 6.0), amber, 1.5, true)
		draw_line(Vector2(cx - 42.0, cy), Vector2(cx - 50.0, cy + 6.0), amber, 1.5, true)
		draw_line(Vector2(cx - 35.0, cy), Vector2(cx - 43.0, cy + 6.0), amber, 1.5, true)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_is_headless = DisplayServer.get_name() == "headless"
	theme = TimberUITheme.build_theme()

	_tip_index = randi() % HUNTING_TIPS.size()
	_build_ui()

	_target_path = SceneLoader.target_scene_path if SceneLoader else ""
	if _target_path.is_empty() or not ResourceLoader.exists(_target_path):
		_status_label.text = "Returning to trailhead..."
		if SceneLoader:
			SceneLoader.is_loading = false
		if ResourceLoader.exists(FALLBACK_SCENE):
			call_deferred("_fallback_to_menu")
		return

	var err := ResourceLoader.load_threaded_request(_target_path)
	if err != OK:
		push_error("LoadingScreen: failed to start threaded load for %s (err %d)" % [_target_path, err])
		if SceneLoader:
			SceneLoader.is_loading = false
		call_deferred("_fallback_to_menu")
		return
	_request_started = true


func _fallback_to_menu() -> void:
	if get_tree() and ResourceLoader.exists(FALLBACK_SCENE):
		get_tree().change_scene_to_file(FALLBACK_SCENE)


func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_backdrop = ForestCrestBackdrop.new()
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_backdrop)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 80)
	margin.add_theme_constant_override("margin_right", 80)
	margin.add_theme_constant_override("margin_top", 60)
	margin.add_theme_constant_override("margin_bottom", 54)
	add_child(margin)

	var root_vbox := VBoxContainer.new()
	root_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	root_vbox.add_theme_constant_override("separation", 16)
	margin.add_child(root_vbox)

	var top_spacer := Control.new()
	top_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_spacer.size_flags_stretch_ratio = 1.3
	root_vbox.add_child(top_spacer)

	_title_label = Label.new()
	_title_label.text = "ENTERING THE TIMBERLINE..."
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.add_theme_font_size_override("font_size", 26)
	_title_label.add_theme_color_override("font_color", TimberUITheme.TEXT_IVORY)
	TimberUITheme.apply_drop_shadow(_title_label, 0.55)
	root_vbox.add_child(_title_label)

	# Sleek Minimal Progress Track
	var prog_center := CenterContainer.new()
	root_vbox.add_child(prog_center)

	var prog_box := VBoxContainer.new()
	prog_box.custom_minimum_size = Vector2(460, 0)
	prog_box.add_theme_constant_override("separation", 7)
	prog_center.add_child(prog_box)

	var top_row := HBoxContainer.new()
	prog_box.add_child(top_row)

	_status_label = Label.new()
	_status_label.text = "Preparing woodland terrain..."
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", TimberUITheme.TEXT_MUTED)
	top_row.add_child(_status_label)

	_percent_label = Label.new()
	_percent_label.text = "0%"
	_percent_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_percent_label.add_theme_font_size_override("font_size", 12)
	_percent_label.add_theme_color_override("font_color", TimberUITheme.ACCENT_AMBER)
	top_row.add_child(_percent_label)

	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 100.0
	_progress_bar.value = 0.0
	_progress_bar.show_percentage = false
	_progress_bar.custom_minimum_size = Vector2(0, 4)
	prog_box.add_child(_progress_bar)

	var mid_spacer := Control.new()
	mid_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid_spacer.size_flags_stretch_ratio = 0.9
	root_vbox.add_child(mid_spacer)

	# Borderless Floating 1-Line Wilderness Tip
	_tip_label = Label.new()
	_tip_label.text = HUNTING_TIPS[_tip_index]
	_tip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip_label.add_theme_font_size_override("font_size", 14)
	_tip_label.add_theme_color_override("font_color", Color(0.84, 0.86, 0.80, 0.86))
	TimberUITheme.apply_drop_shadow(_tip_label, 0.60)
	root_vbox.add_child(_tip_label)


func _process(delta: float) -> void:
	_elapsed += delta

	if _backdrop:
		_backdrop.pulse_phase = _elapsed
		_backdrop.queue_redraw()
	var dot_count := (int(floor(_elapsed * 2.4)) % 3) + 1
	_title_label.text = "ENTERING THE TIMBERLINE" + ".".repeat(dot_count)

	_tip_timer += delta
	if _tip_timer >= TIP_ROTATE_SECONDS:
		_tip_timer = 0.0
		_tip_index = (_tip_index + 1) % HUNTING_TIPS.size()
		_tip_label.text = HUNTING_TIPS[_tip_index]

	if not _request_started or _transitioning:
		return

	var status := ResourceLoader.load_threaded_get_status(_target_path, _progress_arr)
	var raw_progress := 0.0
	if _progress_arr.size() > 0:
		raw_progress = clampf(float(_progress_arr[0]), 0.0, 1.0)
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		raw_progress = 1.0

	if _is_headless:
		_displayed_progress = raw_progress
	else:
		var time_cap := clampf(_elapsed / MIN_DISPLAY_SECONDS, 0.0, 1.0)
		var target_display := minf(raw_progress, time_cap)
		_displayed_progress = move_toward(_displayed_progress, target_display, delta * 2.2)

	_progress_bar.value = _displayed_progress * 100.0
	_percent_label.text = "%d%%" % int(round(_displayed_progress * 100.0))

	if _displayed_progress < 0.35:
		_status_label.text = "Preparing woodland terrain..."
	elif _displayed_progress < 0.72:
		_status_label.text = "Listening to wind & wildlife trails..."
	else:
		_status_label.text = "Stepping into the clearing..."

	match status:
		ResourceLoader.THREAD_LOAD_LOADED:
			var ready_to_enter := _is_headless or (_elapsed >= MIN_DISPLAY_SECONDS and _displayed_progress >= 0.99)
			if ready_to_enter:
				_transitioning = true
				var packed := ResourceLoader.load_threaded_get(_target_path) as PackedScene
				if SceneLoader:
					SceneLoader.is_loading = false
				if packed != null:
					get_tree().change_scene_to_packed(packed)
				else:
					push_error("LoadingScreen: loaded resource is not a PackedScene: %s" % _target_path)
					_fallback_to_menu()
		ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_transitioning = true
			push_error("LoadingScreen: threaded load failed for %s" % _target_path)
			if SceneLoader:
				SceneLoader.is_loading = false
			_fallback_to_menu()
