class_name BowController
extends Node
## 10-state realistic archery state machine supporting multiple hunting bows
## (Recurve, War Longbow, Hunting Compound via BowCatalog), dynamic limb flex,
## 3D bowstring rendering + damped release vibration, quiver arrow management,
## smooth 1P/3P held/nocked arrow choreography, and sight convergence.

signal state_changed(state_name: String, draw_ratio: float)
signal arrows_changed(current: int, max_arrows: int)
signal arrow_fired(arrow: ArrowProjectile, speed: float)
signal bow_changed(bow_id: String, bow_data: Dictionary)

enum BowState {
	IDLE,
	REACH_QUIVER,
	PULL_ARROW,
	NOCK_ARROW,
	READY_NOCKED,
	DRAWING,
	HOLDING,
	RELEASING,
	FOLLOW_THROUGH,
	LET_DOWN,
}

const STATE_NAMES: Array[String] = [
	"IDLE",
	"REACH_QUIVER",
	"PULL_ARROW",
	"NOCK_ARROW",
	"READY_NOCKED",
	"DRAWING",
	"HOLDING",
	"RELEASING",
	"FOLLOW_THROUGH",
	"LET_DOWN",
]

const STATE_LABELS: Array[String] = [
	"Unnocked",
	"Reaching Quiver",
	"Pulling Arrow",
	"Nocking Arrow",
	"Arrow Nocked",
	"Drawing",
	"Full Draw",
	"Loose",
	"Follow Through",
	"Letting Down",
]

const QUIVER_MODEL_PATH := "res://assets/models/hunter/quiver.glb"
const ARROW_SCENE_PATH := "res://scenes/player/arrow.tscn"

# Tightened archery state durations (seconds)
const TIME_REACH_QUIVER := 0.18
const TIME_PULL_ARROW := 0.20
const TIME_NOCK_ARROW := 0.22
const TIME_LET_DOWN := 0.30
const TIME_RELEASE := 0.09
const TIME_FOLLOW_THROUGH := 0.24

# Shared archery constants
const MIN_RELEASE_DRAW := 0.22
const MAX_ARROWS := 18
const VISIBLE_QUIVER_ARROWS := 12
const AUTO_RESTOCK_DELAY := 2.4

var current_bow_id: String = "recurve"
var current_bow_data: Dictionary = {}

var state: BowState = BowState.IDLE
var state_time: float = 0.0
var draw_ratio: float = 0.0
var hold_time: float = 0.0
var draw_fatigue: float = 0.0
var arrows_in_quiver: int = MAX_ARROWS
var string_vibration: float = 0.0

## Current environmental wind vector passed into launched arrows.
var wind_vector: Vector3 = Vector3(1.1, 0.0, -0.35)

# Per-bow dynamic tuning parameters (loaded from BowCatalog)
var _draw_full_time: float = 0.72
var _min_arrow_speed: float = 28.0
var _max_arrow_speed: float = 68.0
var _max_draw_pull_dist: float = 0.54
var _hold_fatigue_start: float = 4.8
var _hold_max_time: float = 10.0
var _sway_mult: float = 1.0
var _damage_mult: float = 1.0
var _has_sight_pin: bool = true
var _limb_flex_scale: float = 1.0
var _loaded_glb_bow: bool = false

var _draw_progress: float = 0.0
var _let_down_start_ratio: float = 0.0
var _creak_played: bool = false
var _queue_draw_after_nock: bool = false
var _queue_nock_after_follow_through: bool = false
var _vibration_phase: float = 0.0
var _auto_restock_timer: float = 0.0

var _player: CharacterBody3D
var _camera: Camera3D
var _hand_l_socket: Node3D
var _hand_r_socket: Node3D
var _quiver_socket: Node3D
var _fp_bow_anchor: Node3D
var _is_first_person: bool = false

var bow_root: Node3D
var quiver_root: Node3D
var held_arrow: Node3D

var _bow_model_holder: Node3D
var _bow_skeleton: Skeleton3D
var _bow_bone_indices: Dictionary = {}
var _bow_bone_rest_q: Dictionary = {}
var _bow_bone_bend_axis: Dictionary = {}
var _fallback_upper_limb: Node3D
var _fallback_lower_limb: Node3D
var _fallback_upper_tip: Marker3D
var _fallback_lower_tip: Marker3D
var _fallback_upper_cam: Node3D
var _fallback_lower_cam: Node3D
var _arrow_shelf_marker: Marker3D
var _string_nock_marker: Marker3D
var _string_seg_upper: MeshInstance3D
var _string_seg_lower: MeshInstance3D
var _nock_bead: MeshInstance3D
var _sight_pin_root: Node3D

var _quiver_arrow_nodes: Array[Node3D] = []
var _arrow_scene: PackedScene
var _nock_start_world_pos: Vector3 = Vector3.ZERO
var _nock_start_world_basis: Basis = Basis.IDENTITY


func setup(
	player: CharacterBody3D,
	camera: Camera3D,
	hand_l_socket: Node3D,
	hand_r_socket: Node3D,
	quiver_socket: Node3D,
	fp_bow_anchor: Node3D
) -> void:
	_player = player
	_camera = camera
	_hand_l_socket = hand_l_socket
	_hand_r_socket = hand_r_socket
	_quiver_socket = quiver_socket
	_fp_bow_anchor = fp_bow_anchor

	if ResourceLoader.exists(ARROW_SCENE_PATH):
		_arrow_scene = ResourceLoader.load(ARROW_SCENE_PATH) as PackedScene

	_build_bow_rig_shell()
	equip_bow(current_bow_id, false)
	_build_quiver_rig()
	_build_held_arrow()
	set_camera_mode(_is_first_person, true)

	arrows_changed.emit(arrows_in_quiver, MAX_ARROWS)
	state_changed.emit(get_state_name(), draw_ratio)


func equip_bow(bow_id: String, play_sound: bool = true) -> void:
	var data := BowCatalog.get_bow(bow_id)
	var resolved_id := str(data.get("id", "recurve"))

	# Refund an in-hand arrow if canceling mid-draw/nock on swap
	if state in [
		BowState.PULL_ARROW,
		BowState.NOCK_ARROW,
		BowState.READY_NOCKED,
		BowState.DRAWING,
		BowState.HOLDING,
		BowState.LET_DOWN,
	]:
		arrows_in_quiver = mini(MAX_ARROWS, arrows_in_quiver + 1)
		_refresh_quiver_arrow_visibility()
		arrows_changed.emit(arrows_in_quiver, MAX_ARROWS)

	current_bow_id = resolved_id
	current_bow_data = data

	_draw_full_time = maxf(0.25, float(data.get("draw_time", 0.72)))
	_min_arrow_speed = float(data.get("min_speed", 28.0))
	_max_arrow_speed = float(data.get("max_speed", 68.0))
	_max_draw_pull_dist = float(data.get("max_pull_dist", 0.54))
	_hold_fatigue_start = float(data.get("hold_fatigue_start", 4.8))
	_hold_max_time = maxf(_hold_fatigue_start + 1.0, float(data.get("hold_max_time", 10.0)))
	_sway_mult = float(data.get("sway_mult", 1.0))
	_damage_mult = float(data.get("damage_mult", 1.0))
	_has_sight_pin = bool(data.get("has_sight_pin", true))
	_limb_flex_scale = float(data.get("limb_flex_scale", 1.0))

	# Cleanly reset draw state
	draw_ratio = 0.0
	_draw_progress = 0.0
	hold_time = 0.0
	draw_fatigue = 0.0
	string_vibration = 0.0
	_queue_draw_after_nock = false
	_queue_nock_after_follow_through = false
	_enter_state(BowState.IDLE)

	_swap_bow_model(data)
	_update_sight_pin_visibility()
	_update_bow_flex_and_string(0.016)
	_update_held_arrow_pose()

	if play_sound and AudioManager != null:
		AudioManager.play_2d("arrow_nock", -2.5, randf_range(0.88, 0.96))

	bow_changed.emit(current_bow_id, current_bow_data)


func refill_quiver() -> void:
	arrows_in_quiver = MAX_ARROWS
	_refresh_quiver_arrow_visibility()
	arrows_changed.emit(arrows_in_quiver, MAX_ARROWS)
	if AudioManager != null:
		AudioManager.play_2d("arrow_pull", -4.0, randf_range(0.96, 1.04))


func get_string_nock_world_pos() -> Vector3:
	if _string_nock_marker != null and _string_nock_marker.is_inside_tree():
		return _string_nock_marker.global_position
	if bow_root != null and bow_root.is_inside_tree():
		return bow_root.global_transform * Vector3(0.0, 0.02, 0.16 + draw_ratio * _max_draw_pull_dist)
	return Vector3.ZERO


func get_sway_multiplier() -> float:
	return _sway_mult


func get_bow_short_name() -> String:
	return str(current_bow_data.get("short_name", "Recurve"))


func get_bow_display_name() -> String:
	return str(current_bow_data.get("display_name", "Timberline Recurve"))


func has_sight_pin() -> bool:
	return _has_sight_pin


func is_using_glb_bow() -> bool:
	return _loaded_glb_bow


func set_camera_mode(is_first_person: bool, force: bool = false) -> void:
	if _is_first_person == is_first_person and not force:
		return
	_is_first_person = is_first_person
	if bow_root == null:
		return

	var target_parent: Node3D = _fp_bow_anchor if is_first_person else _hand_l_socket
	if target_parent == null:
		return

	if bow_root.get_parent() != target_parent:
		if bow_root.get_parent() != null:
			bow_root.get_parent().remove_child(bow_root)
		target_parent.add_child(bow_root)

	if is_first_person:
		bow_root.position = Vector3.ZERO
		bow_root.rotation = Vector3.ZERO
		bow_root.scale = Vector3.ONE
	else:
		# Grip alignment inside left hand socket (facing forward -Z, vertical +Y)
		bow_root.position = Vector3(0.0, 0.02, -0.02)
		bow_root.rotation_degrees = Vector3(0.0, 0.0, -5.0)
		bow_root.scale = Vector3.ONE

	_update_sight_pin_visibility()

	if quiver_root != null:
		var q_mode := (
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			if is_first_person
			else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		)
		_set_subtree_shadow_mode(quiver_root, q_mode)


func _update_sight_pin_visibility() -> void:
	if _sight_pin_root != null:
		# Never spawn duplicate procedural sight ring when a GLB bow (with its own built-in sight)
		# is loaded, and NEVER show a sight pin on the traditional instinctive longbow!
		_sight_pin_root.visible = _has_sight_pin and not _loaded_glb_bow


func _set_subtree_shadow_mode(node: Node, mode: GeometryInstance3D.ShadowCastingSetting) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = mode
	for c in node.get_children():
		_set_subtree_shadow_mode(c, mode)


func get_state_name() -> String:
	return STATE_NAMES[int(state)]


func get_state_label() -> String:
	return STATE_LABELS[int(state)]


func get_state_progress() -> float:
	match state:
		BowState.REACH_QUIVER:
			return clampf(state_time / TIME_REACH_QUIVER, 0.0, 1.0)
		BowState.PULL_ARROW:
			return clampf(state_time / TIME_PULL_ARROW, 0.0, 1.0)
		BowState.NOCK_ARROW:
			return clampf(state_time / TIME_NOCK_ARROW, 0.0, 1.0)
		BowState.DRAWING:
			return draw_ratio
		BowState.HOLDING:
			return 1.0
		BowState.RELEASING:
			return clampf(state_time / TIME_RELEASE, 0.0, 1.0)
		BowState.FOLLOW_THROUGH:
			return clampf(state_time / TIME_FOLLOW_THROUGH, 0.0, 1.0)
		BowState.LET_DOWN:
			return clampf(state_time / TIME_LET_DOWN, 0.0, 1.0)
		_:
			return 0.0


func is_drawing_or_holding() -> bool:
	return state == BowState.DRAWING or state == BowState.HOLDING


func is_arrow_nocked() -> bool:
	return (
		state == BowState.READY_NOCKED
		or state == BowState.DRAWING
		or state == BowState.HOLDING
		or state == BowState.LET_DOWN
	)


func is_busy_archery() -> bool:
	return state != BowState.IDLE


func tick(delta: float, input_enabled: bool) -> void:
	state_time += delta

	if input_enabled:
		_handle_inputs()

	_update_state_machine(delta, input_enabled)
	_update_bow_flex_and_string(delta)
	_update_held_arrow_pose()


## Re-aligns 3P bow basis and string nock marker after Left Arm IK / FPBowAnchor updates
## so Right Arm IK can target the exact zero-lag world position of the bowstring nock!
func sync_bow_world_pose(delta: float) -> void:
	if bow_root == null or not bow_root.is_inside_tree():
		return
	_align_3p_bow_basis(delta)
	_update_string_geometry()


## Re-syncs the held arrow transform after both arms have finished IK for the current frame.
func sync_held_arrow_pose() -> void:
	_update_held_arrow_pose()


func _handle_inputs() -> void:
	var nock_just_pressed := Input.is_action_just_pressed("nock_arrow")
	var draw_pressed := Input.is_action_pressed("draw_bow")
	var draw_just_pressed := Input.is_action_just_pressed("draw_bow")
	var draw_just_released := Input.is_action_just_released("draw_bow")
	var cancel_just_pressed := Input.is_action_just_pressed("cancel_draw")

	# R (nock_arrow): reach -> pull -> nock -> READY_NOCKED (or restock if empty)
	if nock_just_pressed:
		if state == BowState.IDLE:
			if arrows_in_quiver <= 0:
				_restock_arrows(MAX_ARROWS)
			_queue_draw_after_nock = false
			_enter_state(BowState.REACH_QUIVER)
		elif state == BowState.RELEASING or state == BowState.FOLLOW_THROUGH:
			_queue_nock_after_follow_through = true
			_queue_draw_after_nock = false

	# LMB (draw_bow): seamlessly chain from IDLE, or immediately draw from READY_NOCKED / LET_DOWN
	if draw_just_pressed or (draw_pressed and state == BowState.IDLE and _queue_draw_after_nock):
		match state:
			BowState.IDLE:
				if arrows_in_quiver <= 0:
					_restock_arrows(MAX_ARROWS)
				_queue_draw_after_nock = true
				_enter_state(BowState.REACH_QUIVER)
			BowState.RELEASING, BowState.FOLLOW_THROUGH:
				_queue_nock_after_follow_through = true
				_queue_draw_after_nock = true
			BowState.READY_NOCKED:
				_draw_progress = 0.0
				_creak_played = false
				_enter_state(BowState.DRAWING)
			BowState.LET_DOWN:
				_draw_progress = draw_ratio
				_creak_played = draw_ratio > 0.25
				_enter_state(BowState.DRAWING)
			BowState.REACH_QUIVER, BowState.PULL_ARROW, BowState.NOCK_ARROW:
				_queue_draw_after_nock = true

	# If player releases LMB during nock sequence, land in READY_NOCKED instead of auto-drawing
	if not draw_pressed and (state == BowState.REACH_QUIVER or state == BowState.PULL_ARROW or state == BowState.NOCK_ARROW):
		_queue_draw_after_nock = false

	# Q (cancel_draw): smooth let-down back to READY_NOCKED without wasting arrow
	if cancel_just_pressed:
		if state == BowState.DRAWING or state == BowState.HOLDING:
			_let_down_start_ratio = draw_ratio
			_enter_state(BowState.LET_DOWN)
		elif state == BowState.REACH_QUIVER or state == BowState.PULL_ARROW or state == BowState.NOCK_ARROW:
			_queue_draw_after_nock = false

	# Release LMB while drawing/holding -> fire or cancel tap
	if draw_just_released or (not draw_pressed and (state == BowState.DRAWING or state == BowState.HOLDING)):
		if state == BowState.DRAWING:
			if draw_ratio >= MIN_RELEASE_DRAW:
				_fire_arrow()
				_enter_state(BowState.RELEASING)
			else:
				_let_down_start_ratio = draw_ratio
				_enter_state(BowState.LET_DOWN)
		elif state == BowState.HOLDING:
			_fire_arrow()
			_enter_state(BowState.RELEASING)


func _update_state_machine(delta: float, input_enabled: bool) -> void:
	match state:
		BowState.IDLE:
			draw_ratio = lerpf(draw_ratio, 0.0, clampf(delta * 14.0, 0.0, 1.0))
			hold_time = 0.0
			draw_fatigue = lerpf(draw_fatigue, 0.0, clampf(delta * 2.5, 0.0, 1.0))
			if arrows_in_quiver <= 0:
				_auto_restock_timer += delta
				if _auto_restock_timer >= AUTO_RESTOCK_DELAY:
					_auto_restock_timer = 0.0
					_restock_arrows(VISIBLE_QUIVER_ARROWS)
			else:
				_auto_restock_timer = 0.0

		BowState.REACH_QUIVER:
			draw_ratio = 0.0
			if state_time >= TIME_REACH_QUIVER:
				arrows_in_quiver = maxi(0, arrows_in_quiver - 1)
				_refresh_quiver_arrow_visibility()
				arrows_changed.emit(arrows_in_quiver, MAX_ARROWS)
				AudioManager.play_2d("arrow_pull", -4.0, randf_range(0.95, 1.06))
				_enter_state(BowState.PULL_ARROW)

		BowState.PULL_ARROW:
			draw_ratio = 0.0
			if state_time >= TIME_PULL_ARROW:
				if held_arrow != null:
					_nock_start_world_pos = held_arrow.global_position
					_nock_start_world_basis = held_arrow.global_transform.basis
				_enter_state(BowState.NOCK_ARROW)

		BowState.NOCK_ARROW:
			draw_ratio = 0.0
			if state_time >= TIME_NOCK_ARROW:
				AudioManager.play_2d("arrow_nock", -3.0, randf_range(0.96, 1.05))
				if _queue_draw_after_nock and input_enabled and Input.is_action_pressed("draw_bow"):
					_queue_draw_after_nock = false
					_draw_progress = 0.0
					_creak_played = false
					_enter_state(BowState.DRAWING)
				else:
					_queue_draw_after_nock = false
					_enter_state(BowState.READY_NOCKED)

		BowState.READY_NOCKED:
			draw_ratio = lerpf(draw_ratio, 0.0, clampf(delta * 16.0, 0.0, 1.0))
			hold_time = 0.0
			draw_fatigue = lerpf(draw_fatigue, 0.0, clampf(delta * 2.5, 0.0, 1.0))

		BowState.DRAWING:
			_draw_progress = minf(1.0, _draw_progress + delta / _draw_full_time)
			var smooth_t := _draw_progress * _draw_progress * (3.0 - 2.0 * _draw_progress)
			if current_bow_id == "compound":
				# Compound cam peak resistance near 65% draw then smooth let-off valley into the back wall
				draw_ratio = clampf(lerpf(_draw_progress, smooth_t, 0.35) + 0.03 * sin(_draw_progress * PI * 1.4), 0.0, 1.0)
			else:
				# Non-linear recurve/longbow stacking resistance curve
				draw_ratio = clampf(lerpf(_draw_progress, smooth_t, 0.55) - 0.045 * sin(_draw_progress * PI), 0.0, 1.0)

			if not _creak_played and draw_ratio >= 0.25:
				_creak_played = true
				var creak_pitch := 0.86 if current_bow_id == "longbow" else (1.08 if current_bow_id == "compound" else 1.0)
				AudioManager.play_2d("bow_creak", -6.5, creak_pitch * randf_range(0.95, 1.05))
			if _draw_progress >= 1.0:
				draw_ratio = 1.0
				hold_time = 0.0
				_enter_state(BowState.HOLDING)

		BowState.HOLDING:
			draw_ratio = 1.0
			hold_time += delta
			if hold_time > _hold_fatigue_start:
				draw_fatigue = clampf((hold_time - _hold_fatigue_start) / (_hold_max_time - _hold_fatigue_start), 0.0, 1.0)
			else:
				draw_fatigue = 0.0
			if hold_time >= _hold_max_time:
				AudioManager.play_2d("breath_out", -4.0, 0.92)
				_let_down_start_ratio = draw_ratio
				_enter_state(BowState.LET_DOWN)

		BowState.LET_DOWN:
			var t := clampf(state_time / TIME_LET_DOWN, 0.0, 1.0)
			var ease_t := 1.0 - pow(1.0 - t, 2.2)
			draw_ratio = lerpf(_let_down_start_ratio, 0.0, ease_t)
			draw_fatigue = lerpf(draw_fatigue, 0.0, clampf(delta * 3.0, 0.0, 1.0))
			if t >= 1.0:
				draw_ratio = 0.0
				hold_time = 0.0
				_enter_state(BowState.READY_NOCKED)

		BowState.RELEASING:
			var t := clampf(state_time / TIME_RELEASE, 0.0, 1.0)
			draw_ratio = lerpf(draw_ratio, 0.0, clampf(t * 2.8, 0.0, 1.0))
			hold_time = 0.0
			draw_fatigue = lerpf(draw_fatigue, 0.0, clampf(delta * 5.0, 0.0, 1.0))
			if state_time >= TIME_RELEASE:
				draw_ratio = 0.0
				_enter_state(BowState.FOLLOW_THROUGH)

		BowState.FOLLOW_THROUGH:
			draw_ratio = 0.0
			draw_fatigue = lerpf(draw_fatigue, 0.0, clampf(delta * 3.0, 0.0, 1.0))
			if state_time >= TIME_FOLLOW_THROUGH:
				if _queue_nock_after_follow_through:
					_queue_nock_after_follow_through = false
					if arrows_in_quiver <= 0:
						_restock_arrows(MAX_ARROWS)
					_enter_state(BowState.REACH_QUIVER)
				else:
					_enter_state(BowState.IDLE)


func _enter_state(new_state: BowState) -> void:
	state = new_state
	state_time = 0.0
	state_changed.emit(get_state_name(), draw_ratio)


func _restock_arrows(count: int) -> void:
	arrows_in_quiver = clampi(count, 1, MAX_ARROWS)
	_refresh_quiver_arrow_visibility()
	arrows_changed.emit(arrows_in_quiver, MAX_ARROWS)


func _fire_arrow() -> void:
	var release_draw := clampf(draw_ratio, MIN_RELEASE_DRAW, 1.0)
	var launch_speed := lerpf(_min_arrow_speed, _max_arrow_speed, release_draw)

	# Trigger damped bowstring vibration & bow twang acoustics
	string_vibration = clampf(0.45 + release_draw * 0.55, 0.45, 1.0)
	_vibration_phase = 0.0

	var sound_origin := _player.global_position + Vector3(0.0, 1.45, 0.0) if _player != null else Vector3.ZERO
	var pitch_mod := 0.88 if current_bow_id == "longbow" else (1.12 if current_bow_id == "compound" else 1.0)
	AudioManager.play_2d("bow_release", lerpf(-6.0, -1.5, release_draw), pitch_mod * randf_range(0.96, 1.05))
	AudioManager.play_2d("arrow_whoosh", lerpf(-8.0, -2.5, release_draw), lerpf(0.88, 1.08, release_draw))
	NoiseBus.emit_noise(sound_origin, 15.0, 0.45, "bow_twang")

	if _player == null or _camera == null:
		return

	var arrow_inst: ArrowProjectile = null
	if _arrow_scene != null:
		arrow_inst = _arrow_scene.instantiate() as ArrowProjectile
	if arrow_inst == null:
		arrow_inst = ArrowProjectile.new()

	var scene_root := _player.get_tree().current_scene
	if scene_root == null:
		scene_root = _player.get_parent()
	scene_root.add_child(arrow_inst)

	var spawn_pos := _get_arrow_spawn_position()
	var aim_dir := _compute_convergent_aim_direction(spawn_pos, release_draw)

	if draw_fatigue > 0.25:
		var spread := (draw_fatigue - 0.25) * 0.018 * _sway_mult
		aim_dir = (aim_dir + _camera.global_transform.basis.x * randf_range(-spread, spread) + _camera.global_transform.basis.y * randf_range(-spread, spread)).normalized()

	var launch_xform := Transform3D(Basis.looking_at(aim_dir, Vector3.UP), spawn_pos)
	arrow_inst.exclude_rids = [_player.get_rid()]
	arrow_inst.damage_mult = _damage_mult
	arrow_inst.launch(launch_xform, aim_dir * launch_speed, _player.global_position, wind_vector)

	arrow_fired.emit(arrow_inst, launch_speed)


func _get_arrow_spawn_position() -> Vector3:
	if held_arrow != null and held_arrow.visible:
		return held_arrow.global_position
	if _string_nock_marker != null and _string_nock_marker.is_inside_tree():
		return _string_nock_marker.global_position
	return _camera.global_position + (-_camera.global_transform.basis.z) * 0.45 + _camera.global_transform.basis.x * 0.06


func _compute_convergent_aim_direction(spawn_pos: Vector3, release_draw: float) -> Vector3:
	var cam_origin := _camera.global_position
	var cam_forward := -_camera.global_transform.basis.z
	var far_target := cam_origin + cam_forward * 95.0

	var space_state := _player.get_world_3d().direct_space_state
	var target_point := far_target
	if space_state != null:
		var query := PhysicsRayQueryParameters3D.create(cam_origin, far_target, 1 | 4 | 8)
		query.collide_with_areas = true
		query.collide_with_bodies = true
		query.exclude = [_player.get_rid()]
		var hit := space_state.intersect_ray(query)
		if not hit.is_empty():
			var hit_pos: Vector3 = hit.get("position", far_target)
			if cam_origin.distance_to(hit_pos) >= 3.5:
				target_point = hit_pos

	var dir := (target_point - spawn_pos).normalized()
	# Faster bows shoot flatter, requiring slightly less sight zero-lift
	var speed_norm := clampf((_max_arrow_speed - 68.0) / 24.0, 0.0, 1.0)
	var zero_lift := lerpf(0.008, lerpf(0.014, 0.010, speed_norm), release_draw)
	dir = (dir + Vector3.UP * zero_lift).normalized()
	return dir


func _update_bow_flex_and_string(delta: float) -> void:
	if bow_root == null:
		return

	var recoil_osc := 0.0
	if string_vibration > 0.001:
		_vibration_phase += delta * 92.0
		string_vibration = maxf(0.0, string_vibration - delta * 2.8)
		recoil_osc = sin(_vibration_phase) * string_vibration

	var limb_flex := (0.16 + draw_ratio * 0.84 + recoil_osc * 0.12) * _limb_flex_scale

	if _bow_skeleton != null:
		_apply_bow_bone_bend("LimbUpper1", limb_flex * 0.24)
		_apply_bow_bone_bend("LimbUpper2", limb_flex * 0.34)
		_apply_bow_bone_bend("UpperTip", limb_flex * 0.16)
		_apply_bow_bone_bend("LimbLower1", -limb_flex * 0.24)
		_apply_bow_bone_bend("LimbLower2", -limb_flex * 0.34)
		_apply_bow_bone_bend("LowerTip", -limb_flex * 0.16)
	else:
		var fb_bend := (draw_ratio * 0.32 + recoil_osc * 0.07) * _limb_flex_scale
		if _fallback_upper_limb != null:
			_fallback_upper_limb.rotation.x = fb_bend
		if _fallback_lower_limb != null:
			_fallback_lower_limb.rotation.x = -fb_bend
		if _fallback_upper_cam != null:
			_fallback_upper_cam.rotation.x = draw_ratio * 1.45
		if _fallback_lower_cam != null:
			_fallback_lower_cam.rotation.x = -draw_ratio * 1.45

	_align_3p_bow_basis(delta)
	_update_string_geometry(recoil_osc)


func _align_3p_bow_basis(delta: float) -> void:
	if _is_first_person or bow_root == null or not bow_root.is_inside_tree() or _camera == null:
		return
	var aim_align := (
		state == BowState.NOCK_ARROW
		or state == BowState.READY_NOCKED
		or state == BowState.DRAWING
		or state == BowState.HOLDING
		or state == BowState.RELEASING
		or state == BowState.FOLLOW_THROUGH
		or state == BowState.LET_DOWN
	)
	if aim_align:
		var aim_fwd := (-_camera.global_transform.basis.z).normalized()
		var target_basis := Basis.looking_at(aim_fwd, Vector3.UP)
		var cant_deg := -8.0 if current_bow_id == "longbow" else (-2.5 if current_bow_id == "compound" else -4.5)
		if state == BowState.NOCK_ARROW:
			cant_deg -= 14.0 * (1.0 - get_state_progress())
		target_basis = target_basis * Basis.from_euler(Vector3(0.0, 0.0, deg_to_rad(cant_deg)))
		var blend_w := clampf(delta * 18.0, 0.0, 1.0)
		bow_root.global_transform.basis = bow_root.global_transform.basis.orthonormalized().slerp(target_basis, blend_w)
	else:
		bow_root.rotation_degrees = bow_root.rotation_degrees.lerp(Vector3(0.0, 0.0, -6.0), clampf(delta * 12.0, 0.0, 1.0))


func _update_string_geometry(_recoil_osc: float = 0.0) -> void:
	if bow_root == null:
		return

	var upper_tip_local := _get_tip_local_pos("UpperTip", _fallback_upper_tip, Vector3(0.0, 0.68, 0.07))
	var lower_tip_local := _get_tip_local_pos("LowerTip", _fallback_lower_tip, Vector3(0.0, -0.68, 0.07))

	var brace_nock := (upper_tip_local + lower_tip_local) * 0.5
	# Measure total draw distance from riser grip so limb flex never double-counts draw length
	var full_draw_z := maxf(brace_nock.z + 0.14, _max_draw_pull_dist + 0.07)
	var nock_z := lerpf(brace_nock.z, full_draw_z, draw_ratio)
	var nock_local := Vector3(brace_nock.x, brace_nock.y + 0.018, nock_z)
	if string_vibration > 0.001:
		nock_local.x += sin(_vibration_phase) * 0.018 * string_vibration
		nock_local.z += cos(_vibration_phase * 0.85) * 0.032 * string_vibration
	if _string_nock_marker != null:
		_string_nock_marker.position = nock_local
	if _nock_bead != null:
		_nock_bead.position = nock_local

	_orient_string_segment(_string_seg_upper, upper_tip_local, nock_local)
	_orient_string_segment(_string_seg_lower, nock_local, lower_tip_local)


func _update_held_arrow_pose() -> void:
	if held_arrow == null or bow_root == null or not bow_root.is_inside_tree():
		return

	match state:
		BowState.IDLE, BowState.RELEASING, BowState.FOLLOW_THROUGH:
			held_arrow.visible = false

		BowState.REACH_QUIVER:
			# Keep hidden until right hand reaches the fletchings in PULL_ARROW
			held_arrow.visible = false

		BowState.PULL_ARROW:
			held_arrow.visible = true
			var t := clampf(state_time / TIME_PULL_ARROW, 0.0, 1.0)
			var ease_t := t * t * (3.0 - 2.0 * t)
			if _is_first_person and _camera != null:
				# Crisp 1P sweep: arrow enters from lower-right/shoulder and glides into right foreground
				var p0 := _camera.global_transform * Vector3(0.38, -0.22, 0.14)
				var p1 := _camera.global_transform * Vector3(0.34, -0.05, -0.10)
				var p2 := _camera.global_transform * Vector3(0.20, -0.11, -0.32)
				var pos := _quad_bezier(p0, p1, p2, ease_t)
				var aim_start := _camera.global_transform * Vector3(0.10, 0.24, -0.55)
				var aim_end := _camera.global_transform * Vector3(-0.02, -0.06, -1.05)
				held_arrow.global_position = pos
				_safe_look_node(held_arrow, aim_start.lerp(aim_end, ease_t), _camera.global_transform.basis.y)
			elif _hand_r_socket != null and _quiver_socket != null:
				var q_top := _quiver_socket.global_transform * Vector3(0.0, 0.28, 0.0)
				var hand_pos := _hand_r_socket.global_position
				held_arrow.global_position = q_top.lerp(hand_pos, ease_t)
				var tip_target := hand_pos + (_hand_r_socket.global_transform.basis.y * 0.40 - _player.global_transform.basis.z * 0.60)
				_safe_look_node(held_arrow, tip_target, Vector3.UP)

		BowState.NOCK_ARROW:
			held_arrow.visible = true
			var t := clampf(state_time / TIME_NOCK_ARROW, 0.0, 1.0)
			var smooth_t := t * t * (3.0 - 2.0 * t)
			var nock_world := _string_nock_marker.global_position
			var shelf_world := _arrow_shelf_marker.global_position
			var goal_dir := (shelf_world - nock_world).normalized()
			var bow_up := bow_root.global_transform.basis.y

			var start_pos := _nock_start_world_pos
			if _is_first_person and _camera != null:
				# Glide cleanly from foreground right onto arrow shelf & click onto bowstring nock!
				start_pos = _camera.global_transform * Vector3(0.20, -0.11, -0.32)
				var mid_arc := start_pos.lerp(nock_world, 0.52) + _camera.global_transform.basis.y * 0.045 + _camera.global_transform.basis.x * 0.04
				held_arrow.global_position = _quad_bezier(start_pos, mid_arc, nock_world, smooth_t)
				var start_target := _camera.global_transform * Vector3(-0.02, -0.06, -1.05)
				var goal_target := nock_world + goal_dir * 0.90
				_safe_look_node(held_arrow, start_target.lerp(goal_target, smooth_t), bow_up)
			else:
				var mid_arc := start_pos.lerp(nock_world, 0.5) + bow_up * 0.06
				held_arrow.global_position = _quad_bezier(start_pos, mid_arc, nock_world, smooth_t)
				var target_basis := Basis.looking_at(goal_dir, bow_up)
				held_arrow.global_transform.basis = _nock_start_world_basis.orthonormalized().slerp(target_basis, smooth_t)

		BowState.READY_NOCKED, BowState.DRAWING, BowState.HOLDING, BowState.LET_DOWN:
			held_arrow.visible = true
			var nock_world := _string_nock_marker.global_position
			var shelf_world := _arrow_shelf_marker.global_position
			held_arrow.global_position = nock_world
			_safe_look_node(held_arrow, shelf_world, bow_root.global_transform.basis.y)


func _quad_bezier(a: Vector3, b: Vector3, c: Vector3, t: float) -> Vector3:
	return a.lerp(b, t).lerp(b.lerp(c, t), t)


func _build_bow_rig_shell() -> void:
	bow_root = Node3D.new()
	bow_root.name = "BowRoot"

	_bow_model_holder = Node3D.new()
	_bow_model_holder.name = "BowModelHolder"
	bow_root.add_child(_bow_model_holder)

	# Arrow shelf marker aligned to recurve_bow.glb's left-side felt cutout shelf
	_arrow_shelf_marker = Marker3D.new()
	_arrow_shelf_marker.name = "ArrowShelf"
	_arrow_shelf_marker.position = Vector3(-0.011, 0.071, -0.008)
	bow_root.add_child(_arrow_shelf_marker)

	# Dynamic string nock point marker
	_string_nock_marker = Marker3D.new()
	_string_nock_marker.name = "StringNock"
	_string_nock_marker.position = Vector3(0.0, 0.04, 0.16)
	bow_root.add_child(_string_nock_marker)

	# 3D Bowstring (two crisp thin cylinders + brass nocking bead)
	var string_mat := StandardMaterial3D.new()
	string_mat.albedo_color = Color(0.16, 0.14, 0.12)
	string_mat.roughness = 0.72

	_string_seg_upper = _create_string_segment("StringUpper", string_mat)
	_string_seg_lower = _create_string_segment("StringLower", string_mat)
	bow_root.add_child(_string_seg_upper)
	bow_root.add_child(_string_seg_lower)

	_nock_bead = MeshInstance3D.new()
	_nock_bead.name = "NockingBead"
	var bead_mesh := SphereMesh.new()
	bead_mesh.radius = 0.0048
	bead_mesh.height = 0.0096
	_nock_bead.mesh = bead_mesh
	var bead_mat := StandardMaterial3D.new()
	bead_mat.albedo_color = Color(0.84, 0.62, 0.22)
	bead_mat.metallic = 0.85
	bead_mat.roughness = 0.3
	_nock_bead.material_override = bead_mat
	bow_root.add_child(_nock_bead)

	# Procedural fallback sight pin (only shown when bow has_sight_pin and GLB is NOT loaded!)
	_build_sight_pin(bow_root)


func _swap_bow_model(bow_data: Dictionary) -> void:
	if _bow_model_holder == null:
		return

	# Remove old model children immediately so skeleton lookup reflects new bow cleanly
	for c in _bow_model_holder.get_children():
		_bow_model_holder.remove_child(c)
		c.queue_free()

	_bow_skeleton = null
	_bow_bone_indices.clear()
	_bow_bone_rest_q.clear()
	_bow_bone_bend_axis.clear()
	_fallback_upper_limb = null
	_fallback_lower_limb = null
	_fallback_upper_tip = null
	_fallback_lower_tip = null
	_fallback_upper_cam = null
	_fallback_lower_cam = null
	_loaded_glb_bow = false

	var model_path := str(bow_data.get("model_path", ""))
	if not model_path.is_empty() and ResourceLoader.exists(model_path):
		var packed := ResourceLoader.load(model_path) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			inst.name = "%sModel" % current_bow_id.capitalize()
			_bow_model_holder.add_child(inst)
			_bow_skeleton = _find_skeleton(inst)
			if _bow_skeleton != null:
				_cache_bow_bones()
			_loaded_glb_bow = true

	if not _loaded_glb_bow:
		match current_bow_id:
			"longbow":
				_build_fallback_longbow(_bow_model_holder)
			"compound":
				_build_fallback_compound_bow(_bow_model_holder)
			_:
				_build_fallback_recurve_bow(_bow_model_holder)

	# Adjust arrow shelf position cleanly per bow silhouette
	if _arrow_shelf_marker != null:
		if current_bow_id == "longbow":
			_arrow_shelf_marker.position = Vector3(-0.015, 0.068, -0.005)
		elif current_bow_id == "compound":
			_arrow_shelf_marker.position = Vector3(-0.012, 0.072, -0.012)
		else:
			_arrow_shelf_marker.position = Vector3(-0.011, 0.071, -0.008)


func _build_sight_pin(parent: Node3D) -> void:
	_sight_pin_root = Node3D.new()
	_sight_pin_root.name = "SightPinBracket"
	# Exact same local coordinates as recurve_bow.glb's built-in brass sight pin
	_sight_pin_root.position = Vector3(-0.016, 0.098, -0.024)
	parent.add_child(_sight_pin_root)

	var metal_mat := StandardMaterial3D.new()
	metal_mat.albedo_color = Color(0.12, 0.13, 0.14)
	metal_mat.metallic = 0.72
	metal_mat.roughness = 0.42

	var arm := MeshInstance3D.new()
	var arm_box := BoxMesh.new()
	arm_box.size = Vector3(0.024, 0.006, 0.006)
	arm.mesh = arm_box
	arm.material_override = metal_mat
	arm.position = Vector3(0.012, 0.0, 0.004)
	_sight_pin_root.add_child(arm)

	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.0125
	torus.outer_radius = 0.0155
	torus.rings = 16
	torus.ring_segments = 8
	ring.mesh = torus
	ring.material_override = metal_mat
	ring.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_sight_pin_root.add_child(ring)

	var dot := MeshInstance3D.new()
	var dot_sphere := SphereMesh.new()
	dot_sphere.radius = 0.0024
	dot_sphere.height = 0.0048
	dot.mesh = dot_sphere
	var fiber_mat := StandardMaterial3D.new()
	fiber_mat.albedo_color = Color(0.35, 1.0, 0.42)
	fiber_mat.emission_enabled = true
	fiber_mat.emission = Color(0.28, 0.98, 0.36)
	fiber_mat.emission_energy_multiplier = 2.8
	dot.material_override = fiber_mat
	_sight_pin_root.add_child(dot)


func _build_fallback_recurve_bow(parent: Node3D) -> void:
	var riser_mat := StandardMaterial3D.new()
	riser_mat.albedo_color = Color(0.29, 0.18, 0.11)
	riser_mat.roughness = 0.52

	var limb_mat := StandardMaterial3D.new()
	limb_mat.albedo_color = Color(0.18, 0.15, 0.12)
	limb_mat.roughness = 0.42

	var wrap_mat := StandardMaterial3D.new()
	wrap_mat.albedo_color = Color(0.22, 0.12, 0.08)
	wrap_mat.roughness = 0.85

	var riser := MeshInstance3D.new()
	var riser_mesh := BoxMesh.new()
	riser_mesh.size = Vector3(0.030, 0.42, 0.044)
	riser.mesh = riser_mesh
	riser.material_override = riser_mat
	riser.position = Vector3(0.0, 0.03, -0.01)
	parent.add_child(riser)

	var grip := MeshInstance3D.new()
	var grip_cyl := CylinderMesh.new()
	grip_cyl.top_radius = 0.019
	grip_cyl.bottom_radius = 0.020
	grip_cyl.height = 0.13
	grip.mesh = grip_cyl
	grip.material_override = wrap_mat
	parent.add_child(grip)

	_fallback_upper_limb = Node3D.new()
	_fallback_upper_limb.name = "FallbackUpperLimb"
	_fallback_upper_limb.position = Vector3(0.0, 0.22, -0.01)
	parent.add_child(_fallback_upper_limb)

	var up1 := MeshInstance3D.new()
	var up1_box := BoxMesh.new()
	up1_box.size = Vector3(0.028, 0.32, 0.014)
	up1.mesh = up1_box
	up1.material_override = limb_mat
	up1.position = Vector3(0.0, 0.15, 0.035)
	up1.rotation_degrees = Vector3(13.0, 0.0, 0.0)
	_fallback_upper_limb.add_child(up1)

	var up2 := MeshInstance3D.new()
	var up2_box := BoxMesh.new()
	up2_box.size = Vector3(0.020, 0.22, 0.011)
	up2.mesh = up2_box
	up2.material_override = limb_mat
	up2.position = Vector3(0.0, 0.39, 0.072)
	up2.rotation_degrees = Vector3(-16.0, 0.0, 0.0)
	_fallback_upper_limb.add_child(up2)

	_fallback_upper_tip = Marker3D.new()
	_fallback_upper_tip.position = Vector3(0.0, 0.48, 0.045)
	_fallback_upper_limb.add_child(_fallback_upper_tip)

	_fallback_lower_limb = Node3D.new()
	_fallback_lower_limb.name = "FallbackLowerLimb"
	_fallback_lower_limb.position = Vector3(0.0, -0.17, -0.01)
	parent.add_child(_fallback_lower_limb)

	var lo1 := MeshInstance3D.new()
	var lo1_box := BoxMesh.new()
	lo1_box.size = Vector3(0.028, 0.32, 0.014)
	lo1.mesh = lo1_box
	lo1.material_override = limb_mat
	lo1.position = Vector3(0.0, -0.15, 0.035)
	lo1.rotation_degrees = Vector3(-13.0, 0.0, 0.0)
	_fallback_lower_limb.add_child(lo1)

	var lo2 := MeshInstance3D.new()
	var lo2_box := BoxMesh.new()
	lo2_box.size = Vector3(0.020, 0.22, 0.011)
	lo2.mesh = lo2_box
	lo2.material_override = limb_mat
	lo2.position = Vector3(0.0, -0.39, 0.072)
	lo2.rotation_degrees = Vector3(16.0, 0.0, 0.0)
	_fallback_lower_limb.add_child(lo2)

	_fallback_lower_tip = Marker3D.new()
	_fallback_lower_tip.position = Vector3(0.0, -0.48, 0.045)
	_fallback_lower_limb.add_child(_fallback_lower_tip)


func _build_fallback_longbow(parent: Node3D) -> void:
	# Tall traditional Ashwood War Longbow (~1.84m tall), smooth D-curve limbs, dark horn tips, no sight
	var ash_mat := StandardMaterial3D.new()
	ash_mat.albedo_color = Color(0.62, 0.46, 0.26)
	ash_mat.roughness = 0.46

	var wrap_mat := StandardMaterial3D.new()
	wrap_mat.albedo_color = Color(0.24, 0.13, 0.07)
	wrap_mat.roughness = 0.88

	var horn_mat := StandardMaterial3D.new()
	horn_mat.albedo_color = Color(0.11, 0.10, 0.09)
	horn_mat.roughness = 0.28

	# Center handle core + stitched leather wrap
	var grip_core := MeshInstance3D.new()
	var grip_cyl := CylinderMesh.new()
	grip_cyl.top_radius = 0.0165
	grip_cyl.bottom_radius = 0.0175
	grip_cyl.height = 0.20
	grip_core.mesh = grip_cyl
	grip_core.material_override = wrap_mat
	parent.add_child(grip_core)

	# Upper longbow limb (smooth 3-segment sweeping D-arc up to +0.92m)
	_fallback_upper_limb = Node3D.new()
	_fallback_upper_limb.name = "LongbowUpperLimb"
	_fallback_upper_limb.position = Vector3(0.0, 0.10, 0.0)
	parent.add_child(_fallback_upper_limb)

	var up_specs := [
		[0.0155, 0.014, 0.28, Vector3(0.0, 0.14, 0.012), 5.0, ash_mat],
		[0.0135, 0.011, 0.28, Vector3(0.0, 0.41, 0.052), 11.0, ash_mat],
		[0.0105, 0.0075, 0.24, Vector3(0.0, 0.66, 0.115), 18.0, ash_mat],
		[0.0072, 0.0045, 0.06, Vector3(0.0, 0.79, 0.160), 21.0, horn_mat],
	]
	for sp in up_specs:
		var seg := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.bottom_radius = sp[0]
		cyl.top_radius = sp[1]
		cyl.height = sp[2]
		seg.mesh = cyl
		seg.material_override = sp[5]
		seg.position = sp[3]
		seg.rotation_degrees = Vector3(sp[4], 0.0, 0.0)
		_fallback_upper_limb.add_child(seg)

	_fallback_upper_tip = Marker3D.new()
	_fallback_upper_tip.position = Vector3(0.0, 0.81, 0.168)
	_fallback_upper_limb.add_child(_fallback_upper_tip)

	# Lower longbow limb (symmetric down to -0.92m)
	_fallback_lower_limb = Node3D.new()
	_fallback_lower_limb.name = "LongbowLowerLimb"
	_fallback_lower_limb.position = Vector3(0.0, -0.10, 0.0)
	parent.add_child(_fallback_lower_limb)

	for sp in up_specs:
		var seg := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = sp[0]
		cyl.bottom_radius = sp[1]
		cyl.height = sp[2]
		seg.mesh = cyl
		seg.material_override = sp[5]
		var p: Vector3 = sp[3]
		seg.position = Vector3(p.x, -p.y, p.z)
		seg.rotation_degrees = Vector3(-float(sp[4]), 0.0, 0.0)
		_fallback_lower_limb.add_child(seg)

	_fallback_lower_tip = Marker3D.new()
	_fallback_lower_tip.position = Vector3(0.0, -0.81, 0.168)
	_fallback_lower_limb.add_child(_fallback_lower_tip)


func _build_fallback_compound_bow(parent: Node3D) -> void:
	# Modern compact Hunting Compound (~1.06m tall) with machined matte aluminum riser,
	# split carbon quad-limbs, rotating twin cams, and stabilizer bar!
	var riser_mat := StandardMaterial3D.new()
	riser_mat.albedo_color = Color(0.13, 0.14, 0.15)
	riser_mat.metallic = 0.72
	riser_mat.roughness = 0.36

	var carbon_mat := StandardMaterial3D.new()
	carbon_mat.albedo_color = Color(0.09, 0.10, 0.11)
	carbon_mat.metallic = 0.18
	carbon_mat.roughness = 0.44

	var cam_mat := StandardMaterial3D.new()
	cam_mat.albedo_color = Color(0.72, 0.50, 0.18)
	cam_mat.metallic = 0.88
	cam_mat.roughness = 0.28

	# Machined aluminum riser spine + cutout struts
	var riser_spine := MeshInstance3D.new()
	var rs_box := BoxMesh.new()
	rs_box.size = Vector3(0.024, 0.56, 0.032)
	riser_spine.mesh = rs_box
	riser_spine.material_override = riser_mat
	riser_spine.position = Vector3(0.004, 0.02, -0.015)
	parent.add_child(riser_spine)

	# Forward carbon stabilizer rod
	var stab := MeshInstance3D.new()
	var stab_cyl := CylinderMesh.new()
	stab_cyl.top_radius = 0.0085
	stab_cyl.bottom_radius = 0.010
	stab_cyl.height = 0.18
	stab.mesh = stab_cyl
	stab.material_override = carbon_mat
	stab.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	stab.position = Vector3(0.0, -0.075, -0.11)
	parent.add_child(stab)

	# Upper split quad-limb + eccentric cam wheel
	_fallback_upper_limb = Node3D.new()
	_fallback_upper_limb.name = "CompoundUpperLimb"
	_fallback_upper_limb.position = Vector3(0.0, 0.29, -0.015)
	parent.add_child(_fallback_upper_limb)

	for sx in [-0.012, 0.012]:
		var limb := MeshInstance3D.new()
		var l_box := BoxMesh.new()
		l_box.size = Vector3(0.008, 0.26, 0.016)
		limb.mesh = l_box
		limb.material_override = carbon_mat
		limb.position = Vector3(sx, 0.10, 0.075)
		limb.rotation_degrees = Vector3(36.0, 0.0, 0.0)
		_fallback_upper_limb.add_child(limb)

	_fallback_upper_cam = Node3D.new()
	_fallback_upper_cam.name = "UpperCam"
	_fallback_upper_cam.position = Vector3(0.0, 0.21, 0.155)
	_fallback_upper_limb.add_child(_fallback_upper_cam)
	var ucam_mesh := MeshInstance3D.new()
	var ucam_cyl := CylinderMesh.new()
	ucam_cyl.top_radius = 0.044
	ucam_cyl.bottom_radius = 0.044
	ucam_cyl.height = 0.010
	ucam_cyl.radial_segments = 16
	ucam_mesh.mesh = ucam_cyl
	ucam_mesh.material_override = cam_mat
	ucam_mesh.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	_fallback_upper_cam.add_child(ucam_mesh)

	_fallback_upper_tip = Marker3D.new()
	_fallback_upper_tip.position = Vector3(0.0, 0.22, 0.192)
	_fallback_upper_limb.add_child(_fallback_upper_tip)

	# Lower split quad-limb + eccentric cam wheel
	_fallback_lower_limb = Node3D.new()
	_fallback_lower_limb.name = "CompoundLowerLimb"
	_fallback_lower_limb.position = Vector3(0.0, -0.25, -0.015)
	parent.add_child(_fallback_lower_limb)

	for sx in [-0.012, 0.012]:
		var limb := MeshInstance3D.new()
		var l_box := BoxMesh.new()
		l_box.size = Vector3(0.008, 0.26, 0.016)
		limb.mesh = l_box
		limb.material_override = carbon_mat
		limb.position = Vector3(sx, -0.10, 0.075)
		limb.rotation_degrees = Vector3(-36.0, 0.0, 0.0)
		_fallback_lower_limb.add_child(limb)

	_fallback_lower_cam = Node3D.new()
	_fallback_lower_cam.name = "LowerCam"
	_fallback_lower_cam.position = Vector3(0.0, -0.21, 0.155)
	_fallback_lower_limb.add_child(_fallback_lower_cam)
	var lcam_mesh := MeshInstance3D.new()
	lcam_mesh.mesh = ucam_cyl
	lcam_mesh.material_override = cam_mat
	lcam_mesh.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	_fallback_lower_cam.add_child(lcam_mesh)

	_fallback_lower_tip = Marker3D.new()
	_fallback_lower_tip.position = Vector3(0.0, -0.22, 0.192)
	_fallback_lower_limb.add_child(_fallback_lower_tip)


func _build_quiver_rig() -> void:
	quiver_root = Node3D.new()
	quiver_root.name = "QuiverRoot"

	var loaded_glb := false
	if ResourceLoader.exists(QUIVER_MODEL_PATH):
		var packed := ResourceLoader.load(QUIVER_MODEL_PATH) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			inst.name = "QuiverModel"
			quiver_root.add_child(inst)
			loaded_glb = true

	if not loaded_glb:
		var leather := StandardMaterial3D.new()
		leather.albedo_color = Color(0.32, 0.19, 0.11)
		leather.roughness = 0.82
		var body := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.068
		cyl.bottom_radius = 0.048
		cyl.height = 0.48
		body.mesh = cyl
		body.material_override = leather
		quiver_root.add_child(body)

	_quiver_arrow_nodes.clear()
	var arrows_holder := Node3D.new()
	arrows_holder.name = "QuiverArrows"
	quiver_root.add_child(arrows_holder)

	for i in range(VISIBLE_QUIVER_ARROWS):
		var a := ArrowProjectile.create_arrow_visual()
		a.name = "QuiverArrow_%02d" % i
		var ring_idx := i % 6
		var layer_idx := i / 6
		var angle := (float(ring_idx) / 6.0) * TAU + float(layer_idx) * 0.52
		var radial := 0.014 + float(layer_idx) * 0.018
		a.position = Vector3(cos(angle) * radial, 0.53 + float(layer_idx) * 0.015, sin(angle) * radial)
		a.rotation_degrees = Vector3(-90.0 + sin(angle) * 5.0, 0.0, cos(angle) * 5.0)
		arrows_holder.add_child(a)
		_quiver_arrow_nodes.append(a)

	if _quiver_socket != null:
		_quiver_socket.add_child(quiver_root)
		quiver_root.position = Vector3.ZERO
		quiver_root.rotation = Vector3.ZERO

	_refresh_quiver_arrow_visibility()


func _build_held_arrow() -> void:
	held_arrow = ArrowProjectile.create_arrow_visual()
	held_arrow.name = "ActiveHeldArrow"
	held_arrow.visible = false
	if _player != null:
		_player.add_child(held_arrow)
		held_arrow.top_level = true


func _refresh_quiver_arrow_visibility() -> void:
	var visible_count := mini(arrows_in_quiver, VISIBLE_QUIVER_ARROWS)
	for i in range(_quiver_arrow_nodes.size()):
		_quiver_arrow_nodes[i].visible = i < visible_count


func _create_string_segment(seg_name: String, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = seg_name
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.0020
	cyl.bottom_radius = 0.0020
	cyl.height = 1.0
	cyl.radial_segments = 6
	m.mesh = cyl
	m.material_override = mat
	return m


func _orient_string_segment(seg: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	if seg == null:
		return
	var diff := b - a
	var length := diff.length()
	if length < 0.001:
		seg.visible = false
		return
	seg.visible = true
	var dir := diff / length
	var up_ref := Vector3.FORWARD if absf(dir.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x_axis := up_ref.cross(dir).normalized()
	var z_axis := x_axis.cross(dir).normalized()
	var basis := Basis(x_axis, dir, z_axis).scaled(Vector3(1.0, length, 1.0))
	seg.transform = Transform3D(basis, (a + b) * 0.5)


func _cache_bow_bones() -> void:
	_bow_bone_indices.clear()
	_bow_bone_rest_q.clear()
	_bow_bone_bend_axis.clear()
	if _bow_skeleton == null:
		return
	var names := ["Grip", "LimbUpper1", "LimbUpper2", "UpperTip", "LimbLower1", "LimbLower2", "LowerTip"]
	for bname in names:
		var idx := _bow_skeleton.find_bone(bname)
		if idx != -1:
			_bow_bone_indices[bname] = idx
			_bow_bone_rest_q[bname] = _bow_skeleton.get_bone_rest(idx).basis.get_rotation_quaternion()
			var global_rest := _bow_skeleton.get_bone_global_rest(idx)
			var local_axis := (global_rest.basis.inverse() * Vector3.RIGHT).normalized()
			_bow_bone_bend_axis[bname] = local_axis


func _apply_bow_bone_bend(bone_name: String, angle_rad: float) -> void:
	if _bow_skeleton == null or not _bow_bone_indices.has(bone_name):
		return
	var idx: int = _bow_bone_indices[bone_name]
	var rest_q: Quaternion = _bow_bone_rest_q[bone_name]
	var axis: Vector3 = _bow_bone_bend_axis[bone_name]
	var rot_q := Quaternion(axis, angle_rad)
	_bow_skeleton.set_bone_pose_rotation(idx, rest_q * rot_q)


func _get_tip_local_pos(bone_name: String, fallback_marker: Marker3D, default_pos: Vector3) -> Vector3:
	if _bow_skeleton != null and _bow_bone_indices.has(bone_name):
		var idx: int = _bow_bone_indices[bone_name]
		var tip_in_skel := _bow_skeleton.get_bone_global_pose(idx).origin
		if _bow_skeleton.is_inside_tree() and bow_root.is_inside_tree():
			var tip_world := _bow_skeleton.to_global(tip_in_skel)
			return bow_root.to_local(tip_world)
		return tip_in_skel
	if fallback_marker != null and fallback_marker.is_inside_tree() and bow_root.is_inside_tree():
		return bow_root.to_local(fallback_marker.global_position)
	return default_pos


func _find_skeleton(root: Node) -> Skeleton3D:
	if root is Skeleton3D:
		return root as Skeleton3D
	for c in root.get_children():
		var found := _find_skeleton(c)
		if found != null:
			return found
	return null


func _safe_look_node(node: Node3D, target: Vector3, preferred_up: Vector3) -> void:
	var dir := target - node.global_position
	if dir.length_squared() < 0.000001:
		return
	dir = dir.normalized()
	var up := preferred_up.normalized() if preferred_up.length_squared() > 0.0001 else Vector3.UP
	if absf(dir.dot(up)) > 0.992:
		up = Vector3.RIGHT if absf(dir.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	node.look_at(target, up)
