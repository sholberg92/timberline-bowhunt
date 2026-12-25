class_name HunterAnimator
extends Node
## Procedural skeletal animator for the rigged human archer (archer_human.glb or
## articulated Skeleton3D fallback), handling lower-body locomotion, crouch,
## full 10-state upper-body archery choreography, and 1P head/bow rig alignment.

const ARCHER_MODEL_PATH := "res://assets/models/hunter/archer_human.glb"

const BONE_NAMES: Array[String] = [
	"Hips", "Spine", "Spine1", "Chest", "Neck", "Head",
	"Shoulder.L", "UpperArm.L", "Forearm.L", "Hand.L",
	"Shoulder.R", "UpperArm.R", "Forearm.R", "Hand.R",
	"Thigh.L", "Shin.L", "Foot.L",
	"Thigh.R", "Shin.R", "Foot.R",
]

var skeleton: Skeleton3D
var model_root: Node3D
var hand_l_socket: Node3D
var hand_r_socket: Node3D
var quiver_socket: Node3D

var _bone_idx: Dictionary = {}
var _bone_local_rest_q: Dictionary = {}
var _bone_global_rest_q: Dictionary = {}
var _bone_rest_pos: Dictionary = {}
var _bone_current_euler: Dictionary = {}

var _head_meshes: Array[GeometryInstance3D] = []
var _all_body_meshes: Array[GeometryInstance3D] = []
var _is_first_person: bool = false
var _using_fallback: bool = false

# Detected arm rest abduction angle (radians from straight down) for A-pose / T-pose normalization
var _rest_arm_abduction_l: float = 0.0
var _rest_arm_abduction_r: float = 0.0

var _walk_cycle: float = 0.0
var _breath_time: float = 0.0
var _crouch_blend: float = 0.0
var _hips_offset_y: float = 0.0
var _fp_bow_pos_cur: Vector3 = Vector3(-0.22, -0.24, -0.44)
var _fp_bow_rot_cur: Vector3 = Vector3(10.0, 14.0, -22.0)


func setup(visual_root: Node3D) -> void:
	model_root = Node3D.new()
	model_root.name = "ArcherModelRoot"
	visual_root.add_child(model_root)

	var loaded := false
	if ResourceLoader.exists(ARCHER_MODEL_PATH):
		var packed := ResourceLoader.load(ARCHER_MODEL_PATH) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			inst.name = "ArcherHumanGLB"
			model_root.add_child(inst)
			skeleton = _find_skeleton(inst)
			if skeleton != null:
				loaded = true

	if not loaded:
		_using_fallback = true
		skeleton = _build_fallback_archer(model_root)

	_cache_skeleton_rest_data()
	_collect_head_meshes(model_root)
	_create_attachment_sockets()


func set_first_person_mode(is_fp: bool) -> void:
	_is_first_person = is_fp
	var shadow_mode := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		if is_fp
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	for mesh in _all_body_meshes:
		if is_instance_valid(mesh):
			mesh.cast_shadow = shadow_mode
	for mesh in _head_meshes:
		if is_instance_valid(mesh):
			mesh.cast_shadow = shadow_mode

	if model_root != null:
		model_root.position.z = 0.0


func update_animation(
	delta: float,
	horizontal_speed: float,
	is_grounded: bool,
	is_crouched: bool,
	is_sprinting: bool,
	is_aiming: bool,
	aim_pitch: float,
	bow_state: int,
	bow_state_progress: float,
	draw_ratio: float,
	draw_fatigue: float,
	is_holding_breath: bool,
	fp_bow_anchor: Node3D
) -> void:
	_breath_time += delta
	_crouch_blend = lerpf(_crouch_blend, 1.0 if is_crouched else 0.0, clampf(delta * 9.0, 0.0, 1.0))

	if horizontal_speed > 0.12 and is_grounded:
		var freq := 2.4 + horizontal_speed * 1.42
		if is_crouched:
			freq *= 0.85
		_walk_cycle = fmod(_walk_cycle + delta * freq, TAU)
	else:
		# Smoothly return gait phase toward neutral
		_walk_cycle = lerp_angle(_walk_cycle, 0.0, clampf(delta * 5.0, 0.0, 1.0))

	var move_factor := clampf(horizontal_speed / 3.8, 0.0, 1.35)
	if not is_grounded:
		move_factor *= 0.25

	if skeleton != null:
		_animate_lower_body(delta, move_factor, is_sprinting, is_grounded)
		_animate_upper_body(
			delta,
			move_factor,
			is_aiming,
			aim_pitch,
			bow_state,
			bow_state_progress,
			draw_ratio,
			draw_fatigue,
			is_holding_breath
		)

	if fp_bow_anchor != null:
		_update_fp_bow_anchor(
			delta,
			fp_bow_anchor,
			move_factor,
			is_aiming,
			bow_state,
			bow_state_progress,
			draw_ratio,
			draw_fatigue,
			is_holding_breath
		)


func _animate_lower_body(delta: float, move_factor: float, is_sprinting: bool, is_grounded: bool) -> void:
	var stride_amp := lerpf(0.0, 0.56 if is_sprinting else 0.42, clampf(move_factor, 0.0, 1.25))
	stride_amp *= lerpf(1.0, 0.72, _crouch_blend)

	var s := sin(_walk_cycle)
	var c := cos(_walk_cycle)

	# Pelvic bob & crouch drop
	var bob := absf(s) * 0.035 * clampf(move_factor, 0.0, 1.0)
	var target_hips_y := -0.34 * _crouch_blend + bob
	_hips_offset_y = lerpf(_hips_offset_y, target_hips_y, clampf(delta * 12.0, 0.0, 1.0))

	if _bone_idx.has("Hips"):
		var h_idx: int = _bone_idx["Hips"]
		var rest_p: Vector3 = _bone_rest_pos["Hips"]
		skeleton.set_bone_pose_position(h_idx, rest_p + Vector3(0.0, _hips_offset_y, 0.0))

	var hip_yaw := s * 0.08 * clampf(move_factor, 0.0, 1.0)
	var hip_pitch := -0.18 * _crouch_blend
	_pose_bone_euler("Hips", Vector3(hip_pitch, hip_yaw, 0.0), delta, 14.0)

	# Thighs: positive X swings leg forward (-Z), negative X swings backward (+Z)
	var crouch_thigh := 0.58 * _crouch_blend
	var crouch_shin := -1.08 * _crouch_blend
	var crouch_foot := 0.46 * _crouch_blend

	var jump_bend := 0.0 if is_grounded else 0.35

	var thigh_l := crouch_thigh + s * stride_amp + jump_bend
	var thigh_r := crouch_thigh - s * stride_amp + jump_bend * 0.6

	# Knee bends cleanly during swing-through phase (negative X bends backward)
	var knee_swing_l := maxf(0.0, -c) * 0.68 * clampf(move_factor, 0.0, 1.2)
	var knee_swing_r := maxf(0.0, c) * 0.68 * clampf(move_factor, 0.0, 1.2)

	var shin_l := crouch_shin - knee_swing_l - jump_bend * 1.4
	var shin_r := crouch_shin - knee_swing_r - jump_bend * 1.1

	var foot_l := crouch_foot + maxf(0.0, s) * 0.16 * clampf(move_factor, 0.0, 1.0)
	var foot_r := crouch_foot + maxf(0.0, -s) * 0.16 * clampf(move_factor, 0.0, 1.0)

	_pose_bone_euler("Thigh.L", Vector3(thigh_l, 0.0, 0.0), delta, 16.0)
	_pose_bone_euler("Shin.L", Vector3(shin_l, 0.0, 0.0), delta, 16.0)
	_pose_bone_euler("Foot.L", Vector3(foot_l, 0.0, 0.0), delta, 16.0)

	_pose_bone_euler("Thigh.R", Vector3(thigh_r, 0.0, 0.0), delta, 16.0)
	_pose_bone_euler("Shin.R", Vector3(shin_r, 0.0, 0.0), delta, 16.0)
	_pose_bone_euler("Foot.R", Vector3(foot_r, 0.0, 0.0), delta, 16.0)


func _animate_upper_body(
	delta: float,
	move_factor: float,
	is_aiming: bool,
	aim_pitch: float,
	bow_state: int,
	state_progress: float,
	draw_ratio: float,
	draw_fatigue: float,
	is_holding_breath: bool
) -> void:
	var breath_amp := 0.008 if is_holding_breath else 0.024
	var breath := sin(_breath_time * 2.1) * breath_amp
	var tremor := 0.0
	if draw_fatigue > 0.05:
		tremor = (sin(_breath_time * 29.0) + cos(_breath_time * 41.0)) * 0.012 * draw_fatigue

	# Sideways archer stance twist increases smoothly as we ready/draw
	var stance_twist := 0.0
	match bow_state:
		BowController.BowState.READY_NOCKED:
			stance_twist = 0.28 if is_aiming else 0.16
		BowController.BowState.DRAWING:
			stance_twist = lerpf(0.24, 0.56, draw_ratio)
		BowController.BowState.HOLDING:
			stance_twist = 0.56
		BowController.BowState.RELEASING, BowController.BowState.FOLLOW_THROUGH:
			stance_twist = 0.44
		BowController.BowState.LET_DOWN:
			stance_twist = lerpf(0.18, 0.56, draw_ratio)
		BowController.BowState.REACH_QUIVER, BowController.BowState.PULL_ARROW, BowController.BowState.NOCK_ARROW:
			stance_twist = 0.12

	# Pitch distribution along spine -> chest -> neck -> head so archer aims uphill/downhill
	var clamped_pitch := clampf(aim_pitch, -1.15, 1.15)
	var crouch_lean := -0.22 * _crouch_blend
	var counter_sway := -sin(_walk_cycle) * 0.05 * clampf(move_factor, 0.0, 1.0)

	_pose_bone_euler("Spine", Vector3(crouch_lean + clamped_pitch * 0.22 + breath * 0.5, -stance_twist * 0.45 + counter_sway, 0.0), delta, 12.0)
	_pose_bone_euler("Spine1", Vector3(clamped_pitch * 0.24 + breath * 0.7, -stance_twist * 0.35, 0.0), delta, 12.0)
	_pose_bone_euler("Chest", Vector3(clamped_pitch * 0.26 + breath, -stance_twist * 0.25, 0.0), delta, 12.0)
	# Counter-rotate neck & head back toward target so archer looks directly down the arrow!
	_pose_bone_euler("Neck", Vector3(clamped_pitch * 0.14, stance_twist * 0.45, 0.0), delta, 14.0)
	_pose_bone_euler("Head", Vector3(clamped_pitch * 0.14, stance_twist * 0.55, 0.0), delta, 16.0)

	# --- LEFT ARM (Bow Arm) ---
	# Target angles expressed relative to arms-down rest pose (+X = swing forward, -Z = abduct left)
	var sh_l := Vector3.ZERO
	var ua_l := Vector3(0.32, 0.08, -0.14)
	var fa_l := Vector3(0.45, 0.22, 0.0)
	var ha_l := Vector3(0.0, 0.0, 0.0)

	# --- RIGHT ARM (Draw / Quiver Arm) ---
	# Target angles expressed relative to arms-down rest pose (+X = swing forward, +Z = abduct right)
	var swing_r := sin(_walk_cycle) * 0.28 * clampf(move_factor, 0.0, 1.0)
	var sh_r := Vector3.ZERO
	var ua_r := Vector3(swing_r + 0.08, 0.0, 0.14)
	var fa_r := Vector3(0.28 + maxf(0.0, swing_r) * 0.35, -0.08, 0.0)
	var ha_r := Vector3.ZERO

	match bow_state:
		BowController.BowState.IDLE:
			# Relaxed hunter carry: left arm slightly forward holding bow vertically
			ua_l = Vector3(0.38 - swing_r * 0.3, 0.10, -0.16)
			fa_l = Vector3(0.48, 0.18, 0.0)
			if is_aiming:
				ua_l = Vector3(1.18, 0.18, -0.12)
				fa_l = Vector3(0.26, 0.14, 0.0)

		BowController.BowState.REACH_QUIVER:
			# Left bow arm cants bow slightly across chest
			ua_l = Vector3(0.75, 0.38, -0.20)
			fa_l = Vector3(0.55, 0.28, -0.25)
			# Right arm reaches UP and BACK over right shoulder toward quiver mouth!
			var t := state_progress
			ua_r = Vector3(lerpf(0.2, -0.55, t), lerpf(0.0, -0.35, t), lerpf(0.18, 2.35, t))
			fa_r = Vector3(lerpf(0.3, 1.65, t), lerpf(0.0, -0.65, t), lerpf(0.0, -0.45, t))
			sh_r = Vector3(0.0, -0.15 * t, 0.22 * t)

		BowController.BowState.PULL_ARROW:
			ua_l = Vector3(0.84, 0.42, -0.18)
			fa_l = Vector3(0.50, 0.30, -0.32)
			# Right arm lifts UP & sweeps forward pulling arrow clear of quiver
			var t := state_progress
			ua_r = Vector3(lerpf(-0.55, 0.85, t), lerpf(-0.35, -0.22, t), lerpf(2.35, 1.55, t))
			fa_r = Vector3(lerpf(1.65, 0.85, t), lerpf(-0.65, -0.45, t), lerpf(-0.45, 0.0, t))
			sh_r = Vector3(0.0, -0.10 * (1.0 - t), 0.24 * (1.0 - t * 0.4))

		BowController.BowState.NOCK_ARROW:
			ua_l = Vector3(0.96, 0.32, -0.14)
			fa_l = Vector3(0.34, 0.22, -0.24)
			# Right hand arcs forward in front of chest to meet the bowstring nock point
			var t := state_progress
			ua_r = Vector3(lerpf(0.85, 1.18, t), lerpf(-0.22, -0.52, t), lerpf(1.55, 0.42, t))
			fa_r = Vector3(lerpf(0.85, 1.05, t), lerpf(-0.45, -0.68, t), 0.0)

		BowController.BowState.READY_NOCKED:
			var aim_w := 1.0 if is_aiming else 0.0
			ua_l = Vector3(lerpf(0.95, 1.44, aim_w), lerpf(0.28, 0.42, aim_w), lerpf(-0.18, -0.10, aim_w))
			fa_l = Vector3(lerpf(0.36, 0.14, aim_w), lerpf(0.20, 0.10, aim_w), 0.0)
			ua_r = Vector3(lerpf(0.86, 1.24, aim_w), lerpf(-0.48, -0.52, aim_w), lerpf(0.36, 0.58, aim_w))
			fa_r = Vector3(lerpf(0.92, 1.16, aim_w), lerpf(-0.62, -0.78, aim_w), 0.0)

		BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.LET_DOWN:
			# Left bow arm extends straight forward toward target (-Z), balancing torso stance twist!
			sh_l = Vector3(0.0, 0.10 * draw_ratio, -0.04 * draw_ratio)
			ua_l = Vector3(lerpf(1.24, 1.54, draw_ratio) + tremor, lerpf(0.18, 0.34, draw_ratio), lerpf(-0.10, -0.04, draw_ratio))
			fa_l = Vector3(lerpf(0.20, 0.04, draw_ratio), lerpf(0.10, 0.04, draw_ratio), 0.0)
			# Right elbow draws horizontally back at shoulder height; +Y bends forearm inward/forward to right cheek anchor!
			sh_r = Vector3(0.0, -0.16 * draw_ratio, 0.08 * draw_ratio)
			ua_r = Vector3(lerpf(1.15, 0.25, draw_ratio) + tremor, lerpf(-0.35, -0.42, draw_ratio), lerpf(0.45, 1.48, draw_ratio))
			fa_r = Vector3(lerpf(0.85, 0.22, draw_ratio), lerpf(0.75, 2.22, draw_ratio), lerpf(0.0, 0.28, draw_ratio))
			ha_r = Vector3(0.0, 0.15 * draw_ratio, 0.0)

		BowController.BowState.RELEASING:
			# Crisp bow recoil + classic archery release (right hand pops cleanly past jaw/ear!)
			var t := state_progress
			ua_l = Vector3(1.56 + 0.06 * sin(t * PI), 0.50, -0.08)
			fa_l = Vector3(0.06, 0.04, 0.0)
			sh_r = Vector3(0.0, -0.32, 0.12)
			ua_r = Vector3(-0.22, -0.45, 1.54)
			fa_r = Vector3(1.55, -0.85, 0.0)

		BowController.BowState.FOLLOW_THROUGH:
			var t := state_progress
			ua_l = Vector3(lerpf(1.52, 1.15, t), lerpf(0.48, 0.25, t), -0.10)
			fa_l = Vector3(lerpf(0.08, 0.28, t), lerpf(0.06, 0.14, t), 0.0)
			sh_r = Vector3(0.0, lerpf(-0.28, 0.0, t), lerpf(0.10, 0.0, t))
			ua_r = Vector3(lerpf(-0.18, 0.15, t), lerpf(-0.40, 0.0, t), lerpf(1.48, 0.22, t))
			fa_r = Vector3(lerpf(1.48, 0.38, t), lerpf(-0.78, -0.10, t), 0.0)

	# Subtract detected A-pose / T-pose rest abduction so poses look identical on any rig rest pose
	ua_l.z -= _rest_arm_abduction_l
	ua_r.z -= _rest_arm_abduction_r

	var blend_speed := 18.0 if bow_state == BowController.BowState.RELEASING else 13.0
	_pose_bone_euler("Shoulder.L", sh_l, delta, blend_speed)
	_pose_bone_euler("UpperArm.L", ua_l, delta, blend_speed)
	_pose_bone_euler("Forearm.L", fa_l, delta, blend_speed)
	_pose_bone_euler("Hand.L", ha_l, delta, blend_speed)

	_pose_bone_euler("Shoulder.R", sh_r, delta, blend_speed)
	_pose_bone_euler("UpperArm.R", ua_r, delta, blend_speed)
	_pose_bone_euler("Forearm.R", fa_r, delta, blend_speed)
	_pose_bone_euler("Hand.R", ha_r, delta, blend_speed)


func _update_fp_bow_anchor(
	delta: float,
	fp_bow_anchor: Node3D,
	move_factor: float,
	is_aiming: bool,
	bow_state: int,
	state_progress: float,
	draw_ratio: float,
	draw_fatigue: float,
	is_holding_breath: bool
) -> void:
	# Sight pin on bow_root is at (+0.034, +0.105, -0.055), so placing bow_root at
	# (-0.034, -0.105, -0.52) centers the glowing sight ring directly on the crosshair!
	var target_pos := Vector3(-0.21, -0.25, -0.44)
	var target_rot := Vector3(8.0, 13.0, -20.0)

	match bow_state:
		BowController.BowState.IDLE:
			if is_aiming:
				target_pos = Vector3(-0.11, -0.14, -0.49)
				target_rot = Vector3(1.0, 4.0, -8.0)

		BowController.BowState.REACH_QUIVER:
			target_pos = Vector3(-0.23, -0.21, -0.42)
			target_rot = Vector3(6.0, 16.0, -28.0)

		BowController.BowState.PULL_ARROW:
			target_pos = Vector3(-0.18, -0.18, -0.44)
			target_rot = Vector3(4.0, 14.0, -32.0)

		BowController.BowState.NOCK_ARROW:
			target_pos = Vector3(-0.13, -0.15, -0.47)
			target_rot = Vector3(2.0, 9.0, -34.0)

		BowController.BowState.READY_NOCKED:
			if is_aiming:
				target_pos = Vector3(-0.068, -0.118, -0.51)
				target_rot = Vector3(0.0, 2.0, -6.0)
			else:
				target_pos = Vector3(-0.14, -0.17, -0.48)
				target_rot = Vector3(2.0, 7.0, -16.0)

		BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.LET_DOWN:
			var ready_pos := Vector3(-0.14, -0.15, -0.54)
			var full_pos := Vector3(-0.045, -0.105, -0.60)
			var ready_rot := Vector3(1.5, 5.0, -14.0)
			var full_rot := Vector3(0.0, 1.2, -5.0)
			var t := clampf(draw_ratio * 1.35, 0.0, 1.0)
			target_pos = ready_pos.lerp(full_pos, t)
			target_rot = ready_rot.lerp(full_rot, t)

		BowController.BowState.RELEASING:
			var kick := sin(state_progress * PI)
			target_pos = Vector3(-0.038, -0.095, -0.56 - kick * 0.032)
			target_rot = Vector3(4.8 * kick, -1.5 * kick, -6.5)

		BowController.BowState.FOLLOW_THROUGH:
			var t := state_progress
			target_pos = Vector3(-0.055, -0.12, -0.52).lerp(Vector3(-0.18, -0.22, -0.45), t * 0.55)
			target_rot = Vector3(1.0, 2.0, -7.0).lerp(Vector3(6.0, 11.0, -18.0), t * 0.55)

	# Subtle tactile walk bob & breathing micro-sway (dampened 82% while holding breath)
	var bob_scale := lerpf(1.0, 0.25, draw_ratio)
	var walk_x := cos(_walk_cycle) * 0.011 * clampf(move_factor, 0.0, 1.0) * bob_scale
	var walk_y := absf(sin(_walk_cycle)) * -0.013 * clampf(move_factor, 0.0, 1.0) * bob_scale

	var sway_mult := 0.18 if is_holding_breath else 1.0
	var breath_y := sin(_breath_time * 1.9) * 0.0045 * sway_mult
	var breath_x := cos(_breath_time * 1.15) * 0.0032 * sway_mult

	var fatigue_x := 0.0
	var fatigue_y := 0.0
	if draw_fatigue > 0.05:
		fatigue_x = sin(_breath_time * 26.0) * 0.0065 * draw_fatigue
		fatigue_y = cos(_breath_time * 33.0) * 0.0055 * draw_fatigue

	target_pos += Vector3(walk_x + breath_x + fatigue_x, walk_y + breath_y + fatigue_y, 0.0)

	var lerp_rate := 20.0 if bow_state == BowController.BowState.RELEASING else 12.0
	_fp_bow_pos_cur = _fp_bow_pos_cur.lerp(target_pos, clampf(delta * lerp_rate, 0.0, 1.0))
	_fp_bow_rot_cur = _fp_bow_rot_cur.lerp(target_rot, clampf(delta * lerp_rate, 0.0, 1.0))

	fp_bow_anchor.position = _fp_bow_pos_cur
	fp_bow_anchor.rotation_degrees = _fp_bow_rot_cur


func _pose_bone_euler(bone_name: String, target_euler: Vector3, delta: float, speed: float) -> void:
	if not _bone_idx.has(bone_name):
		return
	var prev: Vector3 = _bone_current_euler.get(bone_name, Vector3.ZERO)
	var cur := prev.lerp(target_euler, clampf(delta * speed, 0.0, 1.0))
	_bone_current_euler[bone_name] = cur

	var idx: int = _bone_idx[bone_name]
	var model_q := Quaternion.from_euler(cur)
	var rg_q: Quaternion = _bone_global_rest_q[bone_name]
	var local_delta := rg_q.inverse() * model_q * rg_q
	var rest_q: Quaternion = _bone_local_rest_q[bone_name]
	skeleton.set_bone_pose_rotation(idx, rest_q * local_delta)


func _cache_skeleton_rest_data() -> void:
	_bone_idx.clear()
	_bone_local_rest_q.clear()
	_bone_global_rest_q.clear()
	_bone_rest_pos.clear()
	_bone_current_euler.clear()
	if skeleton == null:
		return

	for bname in BONE_NAMES:
		var idx := skeleton.find_bone(bname)
		if idx != -1:
			_bone_idx[bname] = idx
			var local_rest := skeleton.get_bone_rest(idx)
			var global_rest := skeleton.get_bone_global_rest(idx)
			_bone_local_rest_q[bname] = local_rest.basis.get_rotation_quaternion()
			_bone_global_rest_q[bname] = global_rest.basis.get_rotation_quaternion()
			_bone_rest_pos[bname] = local_rest.origin
			_bone_current_euler[bname] = Vector3.ZERO

	# Detect A-pose or T-pose arm abduction automatically from rest joint positions
	if _bone_idx.has("UpperArm.L") and _bone_idx.has("Forearm.L"):
		var ua_pos := skeleton.get_bone_global_rest(_bone_idx["UpperArm.L"]).origin
		var fa_pos := skeleton.get_bone_global_rest(_bone_idx["Forearm.L"]).origin
		var dir_l := (fa_pos - ua_pos).normalized()
		# Angle from straight down (0, -1, 0) in XY plane; negative Z rotates -Y toward -X
		_rest_arm_abduction_l = atan2(dir_l.x, -dir_l.y)

	if _bone_idx.has("UpperArm.R") and _bone_idx.has("Forearm.R"):
		var ua_pos := skeleton.get_bone_global_rest(_bone_idx["UpperArm.R"]).origin
		var fa_pos := skeleton.get_bone_global_rest(_bone_idx["Forearm.R"]).origin
		var dir_r := (fa_pos - ua_pos).normalized()
		_rest_arm_abduction_r = atan2(dir_r.x, -dir_r.y)


func _create_attachment_sockets() -> void:
	if skeleton == null:
		return

	# Left Hand Socket (Bow Grip) — compensated for bone rest orientation so bow stands upright
	hand_l_socket = _make_bone_socket("Hand.L", "HandLSocket", Vector3(0.0, 0.03, 0.0), Vector3(-55.0, 0.0, 0.0), true)
	# Right Hand Socket (Arrow Pull / String Draw)
	hand_r_socket = _make_bone_socket("Hand.R", "HandRSocket", Vector3(0.0, 0.03, 0.0), Vector3.ZERO, true)

	# Back Quiver Socket (Chest or Spine1, slung diagonally across back with mouth behind right shoulder)
	var quiver_bone := "Chest" if _bone_idx.has("Chest") else ("Spine1" if _bone_idx.has("Spine1") else "Spine")
	quiver_socket = _make_bone_socket(
		quiver_bone,
		"QuiverSocket",
		Vector3(0.06, -0.04, 0.19),
		Vector3(-12.0, 0.0, -26.0),
		true
	)


func _make_bone_socket(
	bone_name: String,
	socket_name: String,
	model_offset: Vector3,
	model_rot_deg: Vector3,
	compensate_rest: bool = false
) -> Node3D:
	var attach := BoneAttachment3D.new()
	attach.name = "%sAttachment" % socket_name
	skeleton.add_child(attach)
	if _bone_idx.has(bone_name):
		attach.bone_name = bone_name
	var sock := Node3D.new()
	sock.name = socket_name
	if compensate_rest and _bone_global_rest_q.has(bone_name):
		var inv_rest := Basis((_bone_global_rest_q[bone_name] as Quaternion).inverse())
		sock.position = inv_rest * model_offset
		sock.basis = inv_rest * Basis.from_euler(Vector3(
			deg_to_rad(model_rot_deg.x),
			deg_to_rad(model_rot_deg.y),
			deg_to_rad(model_rot_deg.z)
		))
	else:
		sock.position = model_offset
		sock.rotation_degrees = model_rot_deg
	attach.add_child(sock)
	return sock


func _collect_head_meshes(root: Node) -> void:
	_head_meshes.clear()
	_all_body_meshes.clear()
	_scan_head_meshes_recursive(root)


func _scan_head_meshes_recursive(node: Node) -> void:
	if node is GeometryInstance3D:
		_all_body_meshes.append(node as GeometryInstance3D)
		var lower := node.name.to_lower()
		if lower.contains("head") or lower.contains("hair") or lower.contains("hood") or lower.contains("eye") or lower.contains("hat"):
			_head_meshes.append(node as GeometryInstance3D)
	for c in node.get_children():
		_scan_head_meshes_recursive(c)


func _find_skeleton(root: Node) -> Skeleton3D:
	if root is Skeleton3D:
		return root as Skeleton3D
	for c in root.get_children():
		var found := _find_skeleton(c)
		if found != null:
			return found
	return null


func _build_fallback_archer(parent: Node3D) -> Skeleton3D:
	# Clean articulated procedural humanoid with the exact 20 bones expected by archer_human.glb
	var skel := Skeleton3D.new()
	skel.name = "FallbackArcherSkeleton"
	parent.add_child(skel)

	var bone_defs: Array = [
		["Hips", "", Vector3(0.0, 0.96, 0.0)],
		["Spine", "Hips", Vector3(0.0, 0.12, 0.0)],
		["Spine1", "Spine", Vector3(0.0, 0.16, 0.0)],
		["Chest", "Spine1", Vector3(0.0, 0.16, 0.0)],
		["Neck", "Chest", Vector3(0.0, 0.16, 0.0)],
		["Head", "Neck", Vector3(0.0, 0.09, 0.0)],
		["Shoulder.L", "Chest", Vector3(-0.08, 0.10, 0.0)],
		["UpperArm.L", "Shoulder.L", Vector3(-0.13, -0.02, 0.0)],
		["Forearm.L", "UpperArm.L", Vector3(0.0, -0.28, 0.0)],
		["Hand.L", "Forearm.L", Vector3(0.0, -0.26, 0.0)],
		["Shoulder.R", "Chest", Vector3(0.08, 0.10, 0.0)],
		["UpperArm.R", "Shoulder.R", Vector3(0.13, -0.02, 0.0)],
		["Forearm.R", "UpperArm.R", Vector3(0.0, -0.28, 0.0)],
		["Hand.R", "Forearm.R", Vector3(0.0, -0.26, 0.0)],
		["Thigh.L", "Hips", Vector3(-0.11, -0.04, 0.0)],
		["Shin.L", "Thigh.L", Vector3(0.0, -0.43, 0.0)],
		["Foot.L", "Shin.L", Vector3(0.0, -0.42, 0.0)],
		["Thigh.R", "Hips", Vector3(0.11, -0.04, 0.0)],
		["Shin.R", "Thigh.R", Vector3(0.0, -0.43, 0.0)],
		["Foot.R", "Shin.R", Vector3(0.0, -0.42, 0.0)],
	]

	var name_to_idx: Dictionary = {}
	for bdef in bone_defs:
		var bname: String = bdef[0]
		var parent_name: String = bdef[1]
		var rest_offset: Vector3 = bdef[2]
		var idx := skel.add_bone(bname)
		name_to_idx[bname] = idx
		if parent_name != "" and name_to_idx.has(parent_name):
			skel.set_bone_parent(idx, int(name_to_idx[parent_name]))
		skel.set_bone_rest(idx, Transform3D(Basis.IDENTITY, rest_offset))

	skel.reset_bone_poses()

	var jacket_mat := StandardMaterial3D.new()
	jacket_mat.albedo_color = Color(0.20, 0.28, 0.19)
	jacket_mat.roughness = 0.85

	var pants_mat := StandardMaterial3D.new()
	pants_mat.albedo_color = Color(0.24, 0.21, 0.17)
	pants_mat.roughness = 0.88

	var skin_mat := StandardMaterial3D.new()
	skin_mat.albedo_color = Color(0.76, 0.60, 0.48)
	skin_mat.roughness = 0.7

	var boot_mat := StandardMaterial3D.new()
	boot_mat.albedo_color = Color(0.18, 0.12, 0.09)
	boot_mat.roughness = 0.8

	var hood_mat := StandardMaterial3D.new()
	hood_mat.albedo_color = Color(0.16, 0.22, 0.15)
	hood_mat.roughness = 0.9

	# Torso & head visuals
	_attach_fallback_part(skel, "Hips", "PelvisMesh", _make_box(Vector3(0.30, 0.18, 0.20)), Vector3(0.0, 0.02, 0.0), pants_mat)
	_attach_fallback_part(skel, "Spine1", "TorsoMesh", _make_box(Vector3(0.34, 0.34, 0.22)), Vector3(0.0, 0.08, 0.0), jacket_mat)
	_attach_fallback_part(skel, "Chest", "ChestMesh", _make_box(Vector3(0.38, 0.22, 0.24)), Vector3(0.0, 0.05, 0.0), jacket_mat)
	_attach_fallback_part(skel, "Head", "HeadMesh", _make_sphere(0.115), Vector3(0.0, 0.09, 0.0), skin_mat)
	_attach_fallback_part(skel, "Head", "HoodMesh", _make_sphere(0.132), Vector3(0.0, 0.11, 0.02), hood_mat)

	# Arms
	for side in ["L", "R"]:
		_attach_fallback_part(skel, "UpperArm.%s" % side, "UpperArmMesh_%s" % side, _make_capsule(0.052, 0.26), Vector3(0.0, -0.14, 0.0), jacket_mat)
		_attach_fallback_part(skel, "Forearm.%s" % side, "ForearmMesh_%s" % side, _make_capsule(0.044, 0.24), Vector3(0.0, -0.13, 0.0), jacket_mat)
		_attach_fallback_part(skel, "Hand.%s" % side, "HandMesh_%s" % side, _make_sphere(0.045), Vector3(0.0, -0.02, 0.0), skin_mat)
		_attach_fallback_part(skel, "Thigh.%s" % side, "ThighMesh_%s" % side, _make_capsule(0.078, 0.40), Vector3(0.0, -0.21, 0.0), pants_mat)
		_attach_fallback_part(skel, "Shin.%s" % side, "ShinMesh_%s" % side, _make_capsule(0.062, 0.39), Vector3(0.0, -0.21, 0.0), pants_mat)
		_attach_fallback_part(skel, "Foot.%s" % side, "BootMesh_%s" % side, _make_box(Vector3(0.10, 0.08, 0.23)), Vector3(0.0, -0.03, -0.05), boot_mat)

	return skel


func _attach_fallback_part(skel: Skeleton3D, bone_name: String, mesh_name: String, mesh: Mesh, offset: Vector3, mat: Material) -> void:
	var att := BoneAttachment3D.new()
	att.name = "FallbackAtt_%s" % mesh_name
	skel.add_child(att)
	att.bone_name = bone_name
	var mi := MeshInstance3D.new()
	mi.name = mesh_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = offset
	att.add_child(mi)


func _make_box(sz: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = sz
	return b


func _make_sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	return s


func _make_capsule(r: float, h: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = r
	c.height = h
	return c
