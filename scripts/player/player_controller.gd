class_name PlayerController
extends CharacterBody3D
## Player hunter controller with multi-speed stealth locomotion, acoustic footsteps,
## smooth 1P/3P camera switching, hold-breath aim steadiness with Lissajous sway,
## procedural skeletal archery animation, and BowController integration.

signal arrow_hit_deer(result: Dictionary)
signal camera_mode_changed(is_first_person: bool)

# Movement speeds (m/s)
const SPEED_SPRINT := 6.4
const SPEED_WALK := 3.6
const SPEED_SLOW_STALK := 1.7
const SPEED_CROUCH := 2.1
const SPEED_CROUCH_STALK := 1.05
const SPEED_AIM_CAP := 1.8

const ACCEL_GROUND := 11.5
const DECEL_GROUND := 13.0
const ACCEL_AIR := 3.0
const GRAVITY := 18.0
const JUMP_VELOCITY := 5.2

# Capsule dimensions
const HEIGHT_STAND := 1.78
const HEIGHT_CROUCH := 1.18

# Camera tuning
const EYE_HEIGHT_STAND := 1.64
const EYE_HEIGHT_CROUCH := 1.12
const TP_OFFSET_STAND := Vector3(0.58, 1.62, 0.0)
const TP_OFFSET_CROUCH := Vector3(0.52, 1.12, 0.0)
const TP_ARM_NORMAL := 2.65
const TP_ARM_AIM := 1.55
const PITCH_MIN := deg_to_rad(-76.0)
const PITCH_MAX := deg_to_rad(72.0)

# Hold-breath tuning
const BREATH_DRAIN_DURATION := 4.6
const BREATH_RECHARGE_RATE := 0.32
const BREATH_RECOVERY_THRESHOLD := 0.35

# Lodge / World Interactable raycast (Layer 7 = bit 64)
const INTERACT_RANGE := 3.3
const INTERACT_LAYER_MASK := 64

@onready var _collision_shape: CollisionShape3D = $CollisionShape3D
@onready var _visual_root: Node3D = $VisualRoot
@onready var _camera_pivot: Node3D = $CameraPivot
@onready var _spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var _tp_cam_target: Marker3D = $CameraPivot/SpringArm3D/ThirdPersonCamTarget
@onready var _fp_pivot: Node3D = $CameraPivot/FirstPersonPivot
@onready var _fp_cam_target: Marker3D = $CameraPivot/FirstPersonPivot/FirstPersonCamTarget
@onready var _fp_bow_anchor: Node3D = $CameraPivot/FirstPersonPivot/FPBowAnchor
@onready var _camera: Camera3D = $CameraPivot/MainCamera
@onready var bow_controller: BowController = $BowController
@onready var hunter_animator: HunterAnimator = $HunterAnimator

var is_first_person: bool = false
var is_crouched: bool = false
var is_sprinting: bool = false
var is_slow_walk: bool = false
var is_aiming: bool = false
var is_holding_breath: bool = false
var breath_ratio: float = 1.0
var breath_exhausted: bool = false
var active_interactable: Node = null
var current_interact_prompt: Dictionary = {}

var _yaw: float = 0.0
var _pitch: float = 0.0
var _cam_blend: float = 0.0
var _cur_height: float = HEIGHT_STAND
var _step_accum: float = 0.0
var _was_on_floor: bool = true
var _sway_time: float = 0.0
var _sway_offset: Vector2 = Vector2.ZERO
var _sway_spread: float = 0.0
var _aim_ratio: float = 0.0
var _cur_speed: float = 0.0
var _release_kick: float = 0.0


func _ready() -> void:
	add_to_group("player")
	collision_layer = 2
	collision_mask = 1

	_yaw = rotation.y
	if _spring_arm != null:
		_spring_arm.collision_mask = 1
		_spring_arm.spring_length = TP_ARM_NORMAL
	if _camera != null:
		_camera.near = 0.04
		_camera.fov = float(GameSettings.graphics.get("fov", 72.0))
		_camera.current = true

	hunter_animator.setup(_visual_root)
	bow_controller.setup(
		self,
		_camera,
		hunter_animator.hand_l_socket,
		hunter_animator.hand_r_socket,
		hunter_animator.quiver_socket,
		_fp_bow_anchor
	)
	hunter_animator.set_bow_controller(bow_controller)
	bow_controller.arrow_fired.connect(_on_arrow_fired)

	_apply_camera_mode(is_first_person, true)
	_capture_mouse_if_active()


func _unhandled_input(event: InputEvent) -> void:
	if get_tree().paused:
		return

	# Recapture mouse on gameplay click if it was released (e.g. after focus loss)
	if event is InputEventMouseButton and event.pressed:
		if DisplayServer.get_name() != "headless" and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		var base_sens := float(GameSettings.controls.get("mouse_sensitivity", 0.22)) * 0.012
		var aim_mult := float(GameSettings.controls.get("aim_sensitivity_mult", 0.45))
		var sens := base_sens * (aim_mult if (is_aiming or bow_controller.is_drawing_or_holding()) else 1.0)
		var invert_sign := 1.0 if bool(GameSettings.controls.get("invert_y", false)) else -1.0

		_yaw -= mm.relative.x * sens
		_pitch = clampf(_pitch + mm.relative.y * sens * invert_sign, PITCH_MIN, PITCH_MAX)


func _physics_process(delta: float) -> void:
	if get_tree().paused:
		AudioManager.set_breath_loop(false, 0.0)
		return

	var input_enabled := _is_gameplay_input_enabled()

	# Toggle 1P / 3P camera view (V)
	if input_enabled and Input.is_action_just_pressed("toggle_camera"):
		set_first_person(not is_first_person)

	# Toggle crouch (C)
	if input_enabled and Input.is_action_just_pressed("crouch"):
		if is_crouched:
			if _can_stand_up():
				is_crouched = false
		else:
			is_crouched = true

	# Aim focus (RMB)
	is_aiming = input_enabled and Input.is_action_pressed("aim_focus")
	is_slow_walk = input_enabled and Input.is_action_pressed("slow_walk")

	# Tick archery state machine
	bow_controller.tick(delta, input_enabled)

	# Update hold-breath & organic aim sway before camera & movement
	_update_hold_breath_and_sway(delta, input_enabled)

	# Update character locomotion & footsteps
	_update_movement(delta, input_enabled)
	_update_capsule_height(delta)
	_update_camera_rig(delta)

	# Check Layer 7 interactables in front of camera (hunting lodge racks, bed, quiver refill)
	_update_interactable_raycast(input_enabled)

	# Animate 3P human skeleton (with analytic 2-bone IK) & 1P bow anchor
	hunter_animator.update_animation(
		delta,
		_cur_speed,
		is_on_floor(),
		is_crouched,
		is_sprinting,
		is_aiming,
		_pitch + _sway_offset.y + _release_kick,
		int(bow_controller.state),
		bow_controller.get_state_progress(),
		bow_controller.draw_ratio,
		bow_controller.draw_fatigue,
		is_holding_breath,
		_fp_bow_anchor
	)


func set_first_person(enabled: bool) -> void:
	if is_first_person == enabled:
		return
	is_first_person = enabled
	_apply_camera_mode(is_first_person, false)
	camera_mode_changed.emit(is_first_person)


func set_wind_vector(wind: Vector3) -> void:
	if bow_controller != null:
		bow_controller.wind_vector = wind


func equip_bow(bow_id: String) -> void:
	if bow_controller != null:
		bow_controller.equip_bow(bow_id)


func get_equipped_bow_id() -> String:
	if bow_controller != null:
		return bow_controller.current_bow_id
	return "recurve"


func refill_quiver() -> void:
	if bow_controller != null:
		bow_controller.refill_quiver()
	breath_ratio = 1.0
	breath_exhausted = false


func get_movement_noise_profile() -> Dictionary:
	return {
		"speed": _cur_speed,
		"is_crouched": is_crouched,
		"crouched": is_crouched,
		"is_slow_walk": is_slow_walk,
		"slow_walk": is_slow_walk,
		"is_slow_walking": is_slow_walk,
	}


func get_hud_state() -> Dictionary:
	var heading_deg := fposmod(rad_to_deg(-_yaw), 360.0)
	var posture_str := "Standing"
	if is_crouched and is_slow_walk:
		posture_str = "Slow Stalk"
	elif is_crouched:
		posture_str = "Crouched"
	elif is_sprinting:
		posture_str = "Sprinting"
	elif is_slow_walk:
		posture_str = "Slow Stalk"
	elif _cur_speed > 0.25:
		posture_str = "Walking"

	return {
		"bow_state": bow_controller.get_state_name(),
		"bow_state_label": bow_controller.get_state_label(),
		"draw_ratio": bow_controller.draw_ratio,
		"aim_ratio": _aim_ratio,
		"draw_fatigue": bow_controller.draw_fatigue,
		"arrows_in_quiver": bow_controller.arrows_in_quiver,
		"arrows": bow_controller.arrows_in_quiver,
		"max_arrows": BowController.MAX_ARROWS,
		"arrow_nocked": bow_controller.is_arrow_nocked(),
		"breath_ratio": breath_ratio,
		"is_holding_breath": is_holding_breath,
		"breath_exhausted": breath_exhausted,
		"is_aiming": is_aiming,
		"is_drawing": bow_controller.is_drawing_or_holding(),
		"is_first_person": is_first_person,
		"camera_mode": "1P" if is_first_person else "3P",
		"posture": posture_str,
		"stance": posture_str,
		"is_crouched": is_crouched,
		"is_sprinting": is_sprinting,
		"is_slow_walk": is_slow_walk,
		"noise_level": NoiseBus.current_player_noise_level,
		"noise_label": NoiseBus.last_noise_label,
		"speed": _cur_speed,
		"heading_deg": heading_deg,
		"wind_vec": bow_controller.wind_vector,
		"sway_spread": _sway_spread,
		"sway_offset": _sway_offset,
		"interact_prompt": current_interact_prompt,
		"bow_id": bow_controller.current_bow_id,
		"bow_name": bow_controller.get_bow_short_name(),
		"bow_display_name": bow_controller.get_bow_display_name(),
	}


func _update_movement(delta: float, input_enabled: bool) -> void:
	rotation.y = _yaw

	var input_vec := Vector2.ZERO
	if input_enabled:
		input_vec = Input.get_vector("move_left", "move_right", "move_forward", "move_back")

	var wish_dir := (global_transform.basis * Vector3(input_vec.x, 0.0, input_vec.y))
	wish_dir.y = 0.0
	if wish_dir.length_squared() > 0.001:
		wish_dir = wish_dir.normalized()

	var is_moving := wish_dir.length_squared() > 0.01
	var drawing_or_aiming := is_aiming or bow_controller.is_drawing_or_holding()

	# Sprint disabled while crouching, drawing, aiming, slow-walking, or holding breath
	var wants_sprint := input_enabled and Input.is_action_pressed("sprint") and input_vec.y < -0.15
	is_sprinting = (
		wants_sprint
		and is_moving
		and not is_crouched
		and not is_slow_walk
		and not drawing_or_aiming
		and not is_holding_breath
	)

	var target_speed := SPEED_WALK
	if is_crouched and is_slow_walk:
		target_speed = SPEED_CROUCH_STALK
	elif is_crouched:
		target_speed = SPEED_CROUCH
	elif is_slow_walk:
		target_speed = SPEED_SLOW_STALK
	elif is_sprinting:
		target_speed = SPEED_SPRINT

	if drawing_or_aiming:
		target_speed = minf(target_speed, SPEED_AIM_CAP)

	var horiz_vel := Vector3(velocity.x, 0.0, velocity.z)
	var target_vel := wish_dir * target_speed
	var accel := ACCEL_GROUND if is_on_floor() else ACCEL_AIR
	if not is_moving and is_on_floor():
		accel = DECEL_GROUND
	horiz_vel = horiz_vel.move_toward(target_vel, accel * delta)
	velocity.x = horiz_vel.x
	velocity.z = horiz_vel.z

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		if input_enabled and Input.is_action_just_pressed("jump") and not is_crouched and not bow_controller.is_drawing_or_holding():
			velocity.y = JUMP_VELOCITY

	move_and_slide()

	var on_floor_now := is_on_floor()
	if not _was_on_floor and on_floor_now:
		# Subtle landing footstep sound + noise
		AudioManager.play_3d("footstep_walk", global_position, -4.0, randf_range(0.88, 0.98), 26.0)
		NoiseBus.emit_noise(global_position, 18.0, 0.44, "walk")
	_was_on_floor = on_floor_now

	_cur_speed = Vector2(velocity.x, velocity.z).length()
	_update_footsteps(delta)


func _update_footsteps(delta: float) -> void:
	if not is_on_floor() or _cur_speed < 0.25:
		_step_accum = minf(_step_accum, 0.35)
		return

	var stride := 1.72
	if is_sprinting:
		stride = 2.15
	elif is_crouched or is_slow_walk:
		stride = 1.28

	_step_accum += _cur_speed * delta
	if _step_accum >= stride:
		_step_accum -= stride
		_emit_footstep_audio_and_noise()


func _emit_footstep_audio_and_noise() -> void:
	var sound_name := "footstep_walk"
	var vol_db := -5.0
	var noise_radius := 22.0
	var noise_intensity := 0.52
	var source_type := "walk"

	if is_sprinting:
		sound_name = "footstep_run"
		vol_db = -1.5
		noise_radius = 44.0
		noise_intensity = 0.92
		source_type = "sprint"
	elif is_crouched and is_slow_walk:
		sound_name = "footstep_soft"
		vol_db = -16.0
		noise_radius = 3.5
		noise_intensity = 0.06
		source_type = "footstep_soft"
	elif is_crouched:
		sound_name = "footstep_soft"
		vol_db = -12.0
		noise_radius = 8.0
		noise_intensity = 0.18
		source_type = "footstep_soft"
	elif is_slow_walk:
		sound_name = "footstep_soft"
		vol_db = -10.0
		noise_radius = 10.0
		noise_intensity = 0.24
		source_type = "footstep_soft"

	AudioManager.play_3d(sound_name, global_position, vol_db, randf_range(0.92, 1.08), maxf(18.0, noise_radius))
	NoiseBus.emit_noise(global_position, noise_radius, noise_intensity, source_type)


func _update_hold_breath_and_sway(delta: float, input_enabled: bool) -> void:
	var can_hold_state := (
		is_aiming
		or bow_controller.state == BowController.BowState.DRAWING
		or bow_controller.state == BowController.BowState.HOLDING
		or (bow_controller.state == BowController.BowState.READY_NOCKED and _cur_speed < 2.2)
	)
	var wants_hold := input_enabled and Input.is_action_pressed("hold_breath") and can_hold_state and not breath_exhausted

	var was_holding := is_holding_breath
	is_holding_breath = wants_hold and breath_ratio > 0.0

	if is_holding_breath:
		if not was_holding:
			AudioManager.play_2d("breath_in", -5.5, randf_range(0.96, 1.04))
		breath_ratio = maxf(0.0, breath_ratio - delta / BREATH_DRAIN_DURATION)
		if breath_ratio <= 0.0:
			is_holding_breath = false
			breath_exhausted = true
			AudioManager.play_2d("breath_out", -3.0, 0.90)
	else:
		if was_holding:
			AudioManager.play_2d("breath_out", -5.5, randf_range(0.96, 1.04))
		breath_ratio = minf(1.0, breath_ratio + delta * BREATH_RECHARGE_RATE)
		if breath_exhausted and breath_ratio >= BREATH_RECOVERY_THRESHOLD:
			breath_exhausted = false

	AudioManager.set_breath_loop(is_holding_breath, 1.0 - breath_ratio)

	# Lissajous organic aim sway when aiming or drawing (82% steadier while holding breath)
	var sway_active := is_aiming or bow_controller.is_drawing_or_holding()
	var target_aim_ratio := 1.0 if sway_active else (0.35 if bow_controller.state == BowController.BowState.READY_NOCKED else 0.0)
	_aim_ratio = lerpf(_aim_ratio, target_aim_ratio, clampf(delta * 10.0, 0.0, 1.0))

	if sway_active:
		var bow_sway_mult := bow_controller.get_sway_multiplier() if bow_controller != null else 1.0
		_sway_time += delta * (1.0 + bow_controller.draw_fatigue * 0.65)
		var raw_spread := clampf((0.28 + bow_controller.draw_fatigue * 0.58 + clampf(_cur_speed / 3.5, 0.0, 1.0) * 0.30) * bow_sway_mult, 0.0, 1.0)
		var base_amp := (0.011 + bow_controller.draw_fatigue * 0.016 + clampf(_cur_speed / 3.5, 0.0, 1.0) * 0.006) * bow_sway_mult
		if is_holding_breath:
			base_amp *= 0.18
			raw_spread *= 0.18
		_sway_spread = lerpf(_sway_spread, raw_spread, clampf(delta * 8.0, 0.0, 1.0))
		var target_sway := Vector2(
			sin(_sway_time * 1.35) * base_amp,
			sin(_sway_time * 2.15 + 0.7) * base_amp * 0.78
		)
		_sway_offset = _sway_offset.lerp(target_sway, clampf(delta * 8.0, 0.0, 1.0))
	else:
		_sway_spread = lerpf(_sway_spread, 0.0, clampf(delta * 8.0, 0.0, 1.0))
		_sway_offset = _sway_offset.lerp(Vector2.ZERO, clampf(delta * 8.0, 0.0, 1.0))


func _update_camera_rig(delta: float) -> void:
	var target_blend := 1.0 if is_first_person else 0.0
	_cam_blend = lerpf(_cam_blend, target_blend, clampf(delta * 10.5, 0.0, 1.0))

	var crouch_t := clampf((HEIGHT_STAND - _cur_height) / (HEIGHT_STAND - HEIGHT_CROUCH), 0.0, 1.0)
	var eye_y := lerpf(EYE_HEIGHT_STAND, EYE_HEIGHT_CROUCH, crouch_t)
	var tp_offset := TP_OFFSET_STAND.lerp(TP_OFFSET_CROUCH, crouch_t)

	# Decay snappy release camera micro-kick rapidly
	_release_kick = lerpf(_release_kick, 0.0, clampf(delta * 18.0, 0.0, 1.0))
	if absf(_release_kick) < 0.0001:
		_release_kick = 0.0

	# Apply pitch + subtle Lissajous sway + snappy release micro-kick
	var effective_pitch := clampf(_pitch + _sway_offset.y + _release_kick, PITCH_MIN, PITCH_MAX)
	var sway_yaw := _sway_offset.x

	# Third-person spring arm
	_spring_arm.position = tp_offset
	_spring_arm.rotation = Vector3(effective_pitch, sway_yaw, 0.0)
	var aim_tight := is_aiming or bow_controller.is_drawing_or_holding()
	var target_arm := TP_ARM_AIM if aim_tight else TP_ARM_NORMAL
	_spring_arm.spring_length = lerpf(_spring_arm.spring_length, target_arm, clampf(delta * 8.5, 0.0, 1.0))

	# First-person eye pivot
	_fp_pivot.position = Vector3(0.0, eye_y, 0.0)
	_fp_pivot.rotation = Vector3(effective_pitch, sway_yaw, 0.0)

	# Blend MainCamera cleanly between 3P and 1P targets
	if _cam_blend >= 0.995:
		_camera.global_transform = _fp_cam_target.global_transform
	elif _cam_blend <= 0.005:
		_camera.global_transform = _tp_cam_target.global_transform
	else:
		_camera.global_transform = _tp_cam_target.global_transform.interpolate_with(
			_fp_cam_target.global_transform,
			_cam_blend
		)

	# Smooth FOV zoom for aiming & breath focus
	var base_fov := float(GameSettings.graphics.get("fov", 72.0))
	var target_fov := base_fov
	if is_holding_breath:
		target_fov = maxf(36.0, base_fov - 24.0)
	elif aim_tight:
		target_fov = maxf(42.0, base_fov - 16.0)
	_camera.fov = lerpf(_camera.fov, target_fov, clampf(delta * 9.0, 0.0, 1.0))


func _update_capsule_height(delta: float) -> void:
	var target_h := HEIGHT_CROUCH if is_crouched else HEIGHT_STAND
	_cur_height = lerpf(_cur_height, target_h, clampf(delta * 10.0, 0.0, 1.0))
	if _collision_shape != null and _collision_shape.shape is CapsuleShape3D:
		var cap := _collision_shape.shape as CapsuleShape3D
		cap.height = _cur_height
		_collision_shape.position.y = _cur_height * 0.5


func _can_stand_up() -> bool:
	var space_state := get_world_3d().direct_space_state
	if space_state == null:
		return true
	var from := global_position + Vector3(0.0, HEIGHT_CROUCH - 0.1, 0.0)
	var to := global_position + Vector3(0.0, HEIGHT_STAND + 0.05, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	query.exclude = [get_rid()]
	return space_state.intersect_ray(query).is_empty()


func _apply_camera_mode(first_person: bool, force: bool) -> void:
	if force:
		_cam_blend = 1.0 if first_person else 0.0
	hunter_animator.set_first_person_mode(first_person)
	bow_controller.set_camera_mode(first_person, force)


func _capture_mouse_if_active() -> void:
	if DisplayServer.get_name() != "headless" and not get_tree().paused:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _is_gameplay_input_enabled() -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _on_arrow_fired(arrow: ArrowProjectile, _speed: float) -> void:
	_release_kick = 0.015
	if arrow != null and not arrow.hit_confirmed.is_connected(_on_arrow_hit_confirmed):
		arrow.hit_confirmed.connect(_on_arrow_hit_confirmed)


func _on_arrow_hit_confirmed(result: Dictionary) -> void:
	arrow_hit_deer.emit(result)


func _update_interactable_raycast(input_enabled: bool) -> void:
	active_interactable = null
	current_interact_prompt = {}

	if _camera == null or not is_inside_tree():
		return
	var space_state := get_world_3d().direct_space_state
	if space_state == null:
		return

	var cam_origin := _camera.global_position
	var cam_forward := -_camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(
		cam_origin,
		cam_origin + cam_forward * INTERACT_RANGE,
		INTERACT_LAYER_MASK
	)
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [get_rid()]

	var hit := space_state.intersect_ray(query)
	if hit.is_empty():
		return

	var collider: Object = hit.get("collider", null)
	var target := _find_interactable_node(collider)
	if target == null:
		return

	active_interactable = target
	current_interact_prompt = _query_interact_prompt(target)

	if input_enabled and Input.is_action_just_pressed("interact") and target.has_method("interact"):
		target.call("interact", self)
		if is_instance_valid(target):
			current_interact_prompt = _query_interact_prompt(target)


func _find_interactable_node(obj: Object) -> Node:
	if not (obj is Node):
		return null
	var cur: Node = obj as Node
	for _i in range(6):
		if cur == null:
			break
		if cur.is_in_group("interactable") and cur.has_method("get_interact_prompt"):
			return cur
		cur = cur.get_parent()
	return null


func _query_interact_prompt(target: Node) -> Dictionary:
	if target == null or not target.has_method("get_interact_prompt"):
		return {}
	# Support both get_interact_prompt() (0 args) and get_interact_prompt(player) (1 arg)
	var expects_arg := false
	for m in target.get_method_list():
		if str(m.get("name", "")) == "get_interact_prompt":
			var args: Array = m.get("args", [])
			expects_arg = args.size() >= 1
			break
	var res: Variant = target.call("get_interact_prompt", self) if expects_arg else target.call("get_interact_prompt")
	if res is Dictionary:
		return res as Dictionary
	return {}
