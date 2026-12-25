class_name HunterAnimator
extends Node
## Procedural skeletal animator for the rigged human archer (archer_human.glb or
## articulated Skeleton3D fallback), powered by a true analytic Law-of-Cosines
## 2-bone IK solver for both arms, tightened lower-body locomotion & crouch stance,
## full 10-state upper-body archery choreography, and per-bow 1P sight alignment.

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

var _bow_controller: BowController = null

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
var _hips_offset_x: float = 0.0
var _ik_weight_l: float = 0.0
var _ik_weight_r: float = 0.0
var _last_release_start_skel: Vector3 = Vector3(0.06, 1.56, -0.04)

var _fp_bow_pos_cur: Vector3 = Vector3(-0.20, -0.24, -0.44)
var _fp_bow_rot_cur: Vector3 = Vector3(8.0, 12.0, -20.0)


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


func set_bow_controller(bc: BowController) -> void:
	_bow_controller = bc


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
	_crouch_blend = lerpf(_crouch_blend, 1.0 if is_crouched else 0.0, clampf(delta * 9.5, 0.0, 1.0))

	if horizontal_speed > 0.12 and is_grounded:
		var freq := 2.5 + horizontal_speed * 1.44
		if is_crouched:
			freq *= 0.86
		_walk_cycle = fmod(_walk_cycle + delta * freq, TAU)
	else:
		_walk_cycle = lerp_angle(_walk_cycle, 0.0, clampf(delta * 6.0, 0.0, 1.0))

	var move_factor := clampf(horizontal_speed / 3.8, 0.0, 1.35)
	if not is_grounded:
		move_factor *= 0.25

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

	if skeleton != null:
		_animate_lower_body(delta, move_factor, is_sprinting, is_grounded, bow_state, draw_ratio)
		_animate_upper_body_and_ik(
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


# ==============================================================================
# Lower-Body Locomotion (Foot-Plant Phase, Weight Shift, Clean Crouch Stance)
# ==============================================================================

func _animate_lower_body(
	delta: float,
	move_factor: float,
	is_sprinting: bool,
	is_grounded: bool,
	bow_state: int,
	draw_ratio: float
) -> void:
	var move_w := clampf(move_factor, 0.0, 1.0)
	var stride_amp := lerpf(0.0, 0.58 if is_sprinting else 0.42, clampf(move_factor, 0.0, 1.25))
	stride_amp *= lerpf(1.0, 0.70, _crouch_blend)

	var s := sin(_walk_cycle)
	var c := cos(_walk_cycle)

	# Asymmetric foot-plant gait: firmer heel-strike & smooth stride lift
	var bob := pow(absf(s), 1.35) * 0.032 * move_w
	var target_hips_y := -0.34 * _crouch_blend + bob
	var target_hips_x := -s * 0.022 * move_w * lerpf(1.0, 0.35, draw_ratio)
	_hips_offset_y = lerpf(_hips_offset_y, target_hips_y, clampf(delta * 13.0, 0.0, 1.0))
	_hips_offset_x = lerpf(_hips_offset_x, target_hips_x, clampf(delta * 12.0, 0.0, 1.0))

	if _bone_idx.has("Hips"):
		var h_idx: int = _bone_idx["Hips"]
		var rest_p: Vector3 = _bone_rest_pos["Hips"]
		skeleton.set_bone_pose_position(h_idx, rest_p + Vector3(_hips_offset_x, _hips_offset_y, 0.0))

	# Subtle stance opening when drawing/holding (hips turn ~10 deg to support archery stance)
	var archery_hip_yaw := 0.0
	if bow_state == BowController.BowState.DRAWING or bow_state == BowController.BowState.HOLDING:
		archery_hip_yaw = -0.14 * draw_ratio
	elif bow_state == BowController.BowState.READY_NOCKED:
		archery_hip_yaw = -0.06

	var hip_yaw := s * 0.085 * move_w + archery_hip_yaw
	var hip_pitch := -0.16 * _crouch_blend
	var hip_roll := s * 0.042 * move_w * lerpf(1.0, 0.25, draw_ratio)
	_pose_bone_euler("Hips", Vector3(hip_pitch, hip_yaw, hip_roll), delta, 14.0)

	# Athletic crouch stance with outward knee splay so thighs never clip
	var crouch_thigh := 0.62 * _crouch_blend
	var crouch_shin := -1.14 * _crouch_blend
	var crouch_foot := 0.48 * _crouch_blend
	var crouch_splay := 0.11 * _crouch_blend

	var jump_bend := 0.0 if is_grounded else 0.36

	var thigh_l := crouch_thigh + s * stride_amp + jump_bend
	var thigh_r := crouch_thigh - s * stride_amp + jump_bend * 0.6

	# Distinct swing-phase knee flex vs stable stance-phase plant
	var swing_l := pow(maxf(0.0, -c), 0.85) * 0.72 * clampf(move_factor, 0.0, 1.2)
	var swing_r := pow(maxf(0.0, c), 0.85) * 0.72 * clampf(move_factor, 0.0, 1.2)
	var plant_absorb_l := maxf(0.0, s) * 0.12 * move_w
	var plant_absorb_r := maxf(0.0, -s) * 0.12 * move_w

	var shin_l := crouch_shin - swing_l - plant_absorb_l - jump_bend * 1.35
	var shin_r := crouch_shin - swing_r - plant_absorb_r - jump_bend * 1.10

	# Heel-strike dorsiflexion & push-off plantarflexion
	var foot_l := crouch_foot + maxf(0.0, s) * 0.20 * move_w - maxf(0.0, -s) * 0.14 * move_w
	var foot_r := crouch_foot + maxf(0.0, -s) * 0.20 * move_w - maxf(0.0, s) * 0.14 * move_w

	_pose_bone_euler("Thigh.L", Vector3(thigh_l, crouch_splay, -crouch_splay * 0.7), delta, 16.0)
	_pose_bone_euler("Shin.L", Vector3(shin_l, 0.0, 0.0), delta, 16.0)
	_pose_bone_euler("Foot.L", Vector3(foot_l, 0.0, 0.0), delta, 16.0)

	_pose_bone_euler("Thigh.R", Vector3(thigh_r, -crouch_splay, crouch_splay * 0.7), delta, 16.0)
	_pose_bone_euler("Shin.R", Vector3(shin_r, 0.0, 0.0), delta, 16.0)
	_pose_bone_euler("Foot.R", Vector3(foot_r, 0.0, 0.0), delta, 16.0)


# ==============================================================================
# Upper-Body Choreography + Analytic 2-Bone IK Solver (Left & Right Arms)
# ==============================================================================

func _animate_upper_body_and_ik(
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
	var move_w := clampf(move_factor, 0.0, 1.0)
	var breath_amp := 0.007 if is_holding_breath else 0.022
	var breath := sin(_breath_time * 2.1) * breath_amp
	var tremor := 0.0
	if draw_fatigue > 0.05:
		tremor = (sin(_breath_time * 29.0) + cos(_breath_time * 41.0)) * 0.009 * draw_fatigue

	# Sideways archer stance twist increases smoothly as we ready/draw
	var stance_twist := 0.0
	match bow_state:
		BowController.BowState.READY_NOCKED:
			stance_twist = 0.28 if is_aiming else 0.18
		BowController.BowState.DRAWING:
			stance_twist = lerpf(0.24, 0.54, draw_ratio)
		BowController.BowState.HOLDING:
			stance_twist = 0.54
		BowController.BowState.RELEASING, BowController.BowState.FOLLOW_THROUGH:
			stance_twist = 0.44
		BowController.BowState.LET_DOWN:
			stance_twist = lerpf(0.20, 0.54, draw_ratio)
		BowController.BowState.REACH_QUIVER, BowController.BowState.PULL_ARROW:
			stance_twist = 0.14
		BowController.BowState.NOCK_ARROW:
			stance_twist = 0.18

	# Pitch distribution along spine -> chest -> neck -> head so archer aims uphill/downhill
	var clamped_pitch := clampf(aim_pitch, -1.15, 1.15)
	var crouch_lean := -0.22 * _crouch_blend
	var walk_damp := lerpf(1.0, 0.22, clampf(draw_ratio * 1.2 + (0.6 if is_aiming else 0.0), 0.0, 1.0))
	var counter_sway := -sin(_walk_cycle) * 0.055 * move_w * walk_damp
	var weight_roll := -sin(_walk_cycle) * 0.032 * move_w * walk_damp

	_pose_bone_euler("Spine", Vector3(crouch_lean + clamped_pitch * 0.22 + breath * 0.5, -stance_twist * 0.42 + counter_sway, weight_roll), delta, 13.0)
	_pose_bone_euler("Spine1", Vector3(clamped_pitch * 0.24 + breath * 0.7, -stance_twist * 0.34, weight_roll * 0.5), delta, 13.0)
	_pose_bone_euler("Chest", Vector3(clamped_pitch * 0.26 + breath, -stance_twist * 0.24, -weight_roll * 0.4), delta, 13.0)
	# Counter-rotate neck & head back toward target so archer sights straight down the arrow!
	_pose_bone_euler("Neck", Vector3(clamped_pitch * 0.14, stance_twist * 0.46, 0.0), delta, 15.0)
	_pose_bone_euler("Head", Vector3(clamped_pitch * 0.14, stance_twist * 0.54, 0.0), delta, 17.0)

	# --- Clavicle / Shoulder Posture & Base FK Arm Poses (for Idle & smooth IK blending) ---
	var swing_r := sin(_walk_cycle) * 0.30 * move_w
	var sh_l := Vector3.ZERO
	var sh_r := Vector3.ZERO
	var ua_l := Vector3(0.36 - swing_r * 0.28, 0.10, -0.16)
	var fa_l := Vector3(0.48, 0.18, 0.0)
	var ha_l := Vector3.ZERO

	var ua_r := Vector3(swing_r + 0.08, 0.0, 0.14)
	var fa_r := Vector3(0.28 + maxf(0.0, swing_r) * 0.35, -0.08, 0.0)
	var ha_r := Vector3.ZERO

	match bow_state:
		BowController.BowState.REACH_QUIVER:
			sh_r = Vector3(0.0, -0.14 * state_progress, 0.18 * state_progress)
		BowController.BowState.PULL_ARROW:
			sh_r = Vector3(0.0, -0.10 * (1.0 - state_progress), 0.18 * (1.0 - state_progress * 0.5))
		BowController.BowState.NOCK_ARROW, BowController.BowState.READY_NOCKED:
			sh_l = Vector3(0.0, 0.06, -0.02)
			sh_r = Vector3(0.0, 0.14, 0.02)
		BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.LET_DOWN:
			sh_l = Vector3(0.0, 0.08 * draw_ratio, -0.04 * draw_ratio)
			sh_r = Vector3(0.0, lerpf(0.10, -0.16, draw_ratio), 0.08 * draw_ratio)
		BowController.BowState.RELEASING:
			sh_l = Vector3(0.0, 0.08, -0.04)
			sh_r = Vector3(0.0, -0.24, 0.10)
		BowController.BowState.FOLLOW_THROUGH:
			var t := state_progress
			sh_l = Vector3(0.0, lerpf(0.08, 0.0, t), lerpf(-0.04, 0.0, t))
			sh_r = Vector3(0.0, lerpf(-0.22, 0.0, t), lerpf(0.08, 0.0, t))

	ua_l.z -= _rest_arm_abduction_l
	ua_r.z -= _rest_arm_abduction_r

	var fk_speed := 15.0
	_pose_bone_euler("Shoulder.L", sh_l, delta, fk_speed)
	_pose_bone_euler("UpperArm.L", ua_l, delta, fk_speed)
	_pose_bone_euler("Forearm.L", fa_l, delta, fk_speed)
	_pose_bone_euler("Hand.L", ha_l, delta, fk_speed)

	_pose_bone_euler("Shoulder.R", sh_r, delta, fk_speed)
	_pose_bone_euler("UpperArm.R", ua_r, delta, fk_speed)
	_pose_bone_euler("Forearm.R", fa_r, delta, fk_speed)
	_pose_bone_euler("Hand.R", ha_r, delta, fk_speed)

	# --- PASS 1: Left Bow Arm Analytic 2-Bone IK ---
	var aim_forward := Vector3(0.0, sin(clamped_pitch), -cos(clamped_pitch)).normalized()
	var aim_up := Vector3(0.0, cos(clamped_pitch), sin(clamped_pitch)).normalized()

	var target_w_l := 0.0
	var ext_l := 0.90
	var offset_l := Vector3(0.08, 0.02, 0.0)
	match bow_state:
		BowController.BowState.IDLE:
			target_w_l = 1.0 if is_aiming else 0.0
			ext_l = 0.88
			offset_l = Vector3(0.07, 0.01, 0.0)
		BowController.BowState.REACH_QUIVER, BowController.BowState.PULL_ARROW:
			target_w_l = 0.80
			ext_l = 0.72
			offset_l = Vector3(0.10, -0.06, 0.0)
		BowController.BowState.NOCK_ARROW:
			target_w_l = 1.0
			ext_l = 0.76
			offset_l = Vector3(0.11, -0.02, 0.0)
		BowController.BowState.READY_NOCKED:
			target_w_l = 1.0
			ext_l = 0.85 if is_aiming else 0.78
			offset_l = Vector3(0.09, 0.02 if is_aiming else -0.01, 0.0)
		BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.LET_DOWN:
			target_w_l = 1.0
			ext_l = lerpf(0.84, 0.90, draw_ratio)
			offset_l = Vector3(lerpf(0.12, 0.19, draw_ratio), lerpf(0.02, 0.05, draw_ratio), 0.0) + Vector3(tremor * 0.7, tremor, 0.0)
		BowController.BowState.RELEASING:
			target_w_l = 1.0
			ext_l = 0.91
			offset_l = Vector3(0.19, 0.05 + sin(state_progress * PI) * 0.024, 0.0)
		BowController.BowState.FOLLOW_THROUGH:
			target_w_l = 1.0 - _smoothstep(0.20, 1.0, state_progress)
			ext_l = 0.89
			offset_l = Vector3(0.18, 0.04, 0.0)

	var blend_rate_l := 24.0 if target_w_l >= _ik_weight_l else 12.0
	if bow_state in [BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.RELEASING]:
		_ik_weight_l = 1.0
	else:
		_ik_weight_l = lerpf(_ik_weight_l, target_w_l, clampf(delta * blend_rate_l, 0.0, 1.0))

	if _ik_weight_l > 0.005 and _bone_idx.has("UpperArm.L") and _bone_idx.has("Forearm.L") and _bone_idx.has("Hand.L"):
		var s_l := skeleton.get_bone_global_pose(_bone_idx["UpperArm.L"]).origin
		var arm_len_l := _get_chain_length("UpperArm.L", "Forearm.L", "Hand.L")
		var target_l := s_l + aim_forward * (arm_len_l * ext_l) + Vector3(offset_l.x, 0.0, 0.0) + aim_up * offset_l.y
		var pole_l := s_l + Vector3(-0.50, -0.25, 0.10)
		_solve_two_bone_ik("UpperArm.L", "Forearm.L", "Hand.L", target_l, pole_l, _ik_weight_l)

	# Flush skeleton & sync 3P bow world transform so bowstring nock position is 100% live THIS frame!
	skeleton.force_update_all_bone_transforms()
	if _bow_controller != null:
		_bow_controller.sync_bow_world_pose(delta)

	# --- PASS 2: Right Draw / Quiver Arm Analytic 2-Bone IK ---
	if _bone_idx.has("UpperArm.R") and _bone_idx.has("Forearm.R") and _bone_idx.has("Hand.R"):
		var s_r := skeleton.get_bone_global_pose(_bone_idx["UpperArm.R"]).origin
		var head_pos := (
			skeleton.get_bone_global_pose(_bone_idx["Head"]).origin
			if _bone_idx.has("Head")
			else Vector3(0.0, 1.585, -0.005)
		)
		var cheek_skel := head_pos + Vector3(0.072, 0.035, -0.055)

		# Live bowstring nock in skeleton space
		var nock_skel := cheek_skel + Vector3(0.0, -0.02, -0.02)
		if _bow_controller != null and skeleton.is_inside_tree():
			nock_skel = skeleton.to_local(_bow_controller.get_string_nock_world_pos())

		# Live quiver mouth in skeleton space
		var q_mouth_skel := s_r + Vector3(0.04, 0.18, 0.22)
		var q_up_skel := Vector3(0.38, 0.90, 0.18).normalized()
		if quiver_socket != null and quiver_socket.is_inside_tree() and skeleton.is_inside_tree():
			var q_up_world := quiver_socket.global_transform.basis.y.normalized()
			var q_mouth_world := quiver_socket.global_position + q_up_world * 0.28
			q_mouth_skel = skeleton.to_local(q_mouth_world)
			q_up_skel = (skeleton.global_transform.basis.inverse() * q_up_world).normalized()

		var target_r := nock_skel
		var pole_r := s_r + Vector3(0.45, 0.18, 0.55)
		var target_w_r := 0.0

		match bow_state:
			BowController.BowState.IDLE:
				target_w_r = 0.0

			BowController.BowState.REACH_QUIVER:
				var t := _smoothstep(0.0, 1.0, state_progress)
				var start_p := s_r + Vector3(0.14, -0.16, 0.06)
				var mid_p := s_r + Vector3(0.24, 0.18, 0.14)
				target_r = _quad_bezier(start_p, mid_p, q_mouth_skel, t)
				pole_r = s_r + Vector3(0.36, 0.36, 0.45)
				target_w_r = clampf(state_progress * 3.5, 0.35, 1.0)

			BowController.BowState.PULL_ARROW:
				var t := _smoothstep(0.0, 1.0, state_progress)
				var p0 := q_mouth_skel
				var p1 := q_mouth_skel + q_up_skel * 0.24
				var p2 := s_r + Vector3(0.24, 0.30, -0.06)
				var p3 := s_r + Vector3(0.14, 0.10, -0.26)
				target_r = _cubic_bezier(p0, p1, p2, p3, t)
				pole_r = s_r + Vector3(0.42, 0.32, 0.32)
				target_w_r = 1.0

			BowController.BowState.NOCK_ARROW:
				var t := _smoothstep(0.0, 1.0, state_progress)
				var p0 := s_r + Vector3(0.14, 0.10, -0.26)
				var p1 := s_r + Vector3(0.16, 0.04, -0.34)
				var p2 := nock_skel + Vector3(0.08, 0.03, 0.04)
				target_r = _cubic_bezier(p0, p1, p2, nock_skel, t)
				pole_r = s_r + Vector3(0.45, 0.10, 0.35)
				target_w_r = 1.0

			BowController.BowState.READY_NOCKED:
				target_r = nock_skel
				pole_r = s_r + Vector3(0.45, 0.08, 0.42)
				target_w_r = 1.0

			BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.LET_DOWN:
				target_r = nock_skel
				_last_release_start_skel = nock_skel
				pole_r = s_r + Vector3(0.60, 0.02, 0.55)
				target_w_r = 1.0

			BowController.BowState.RELEASING:
				var t := _smoothstep(0.0, 1.0, state_progress)
				var release_follow := cheek_skel + Vector3(0.08, -0.02, 0.16)
				target_r = _last_release_start_skel.lerp(release_follow, t)
				pole_r = s_r + Vector3(0.58, 0.04, 0.60)
				target_w_r = 1.0

			BowController.BowState.FOLLOW_THROUGH:
				target_r = cheek_skel + Vector3(0.08, -0.02, 0.16)
				pole_r = s_r + Vector3(0.54, 0.04, 0.54)
				target_w_r = 1.0 - _smoothstep(0.15, 1.0, state_progress)

		# Snap weight immediately to 1.0 during active string-tracking states so Hand.R never lags behind the string!
		if bow_state in [
			BowController.BowState.PULL_ARROW,
			BowController.BowState.NOCK_ARROW,
			BowController.BowState.READY_NOCKED,
			BowController.BowState.DRAWING,
			BowController.BowState.HOLDING,
			BowController.BowState.LET_DOWN,
			BowController.BowState.RELEASING,
		]:
			_ik_weight_r = 1.0
		elif bow_state == BowController.BowState.FOLLOW_THROUGH:
			_ik_weight_r = target_w_r
		else:
			var blend_rate_r := 20.0 if target_w_r > _ik_weight_r else 10.0
			_ik_weight_r = lerpf(_ik_weight_r, target_w_r, clampf(delta * blend_rate_r, 0.0, 1.0))

		if _ik_weight_r > 0.005:
			_solve_two_bone_ik("UpperArm.R", "Forearm.R", "Hand.R", target_r, pole_r, _ik_weight_r)

		skeleton.force_update_all_bone_transforms()
		if _bow_controller != null:
			_bow_controller.sync_held_arrow_pose()


## Analytic Law-of-Cosines 2-Bone IK Solver operating directly in Skeleton3D space.
## Computes exact bone lengths from rest poses, solves exact shoulder->elbow and
## elbow->wrist unit vectors with pole-vector plane control, and converts cleanly
## into local bone pose rotations with zero twisting/flipping.
func _solve_two_bone_ik(
	upper_name: String,
	lower_name: String,
	hand_name: String,
	target_skel_pos: Vector3,
	pole_skel_pos: Vector3,
	weight: float
) -> void:
	if skeleton == null or weight <= 0.001:
		return
	if not (_bone_idx.has(upper_name) and _bone_idx.has(lower_name) and _bone_idx.has(hand_name)):
		return

	var u_idx: int = _bone_idx[upper_name]
	var l_idx: int = _bone_idx[lower_name]
	var h_idx: int = _bone_idx[hand_name]
	var p_idx: int = skeleton.get_bone_parent(u_idx)

	# Exact bone segment vectors & lengths from rest pose
	var rest_l_origin: Vector3 = skeleton.get_bone_rest(l_idx).origin
	var rest_h_origin: Vector3 = skeleton.get_bone_rest(h_idx).origin
	var l1: float = rest_l_origin.length()
	var l2: float = rest_h_origin.length()
	if l1 < 0.001 or l2 < 0.001:
		return

	var u_local_dir: Vector3 = rest_l_origin / l1
	var l_local_dir: Vector3 = rest_h_origin / l2

	# Preserve current FK pose rotations for clean weight blending
	var fk_u_q: Quaternion = skeleton.get_bone_pose_rotation(u_idx).normalized()
	var fk_l_q: Quaternion = skeleton.get_bone_pose_rotation(l_idx).normalized()
	var fk_h_q: Quaternion = skeleton.get_bone_pose_rotation(h_idx).normalized()

	# Current shoulder joint position and parent global orientation in Skeleton3D space
	var s_pos: Vector3 = skeleton.get_bone_global_pose(u_idx).origin
	var parent_g_q: Quaternion = Quaternion.IDENTITY
	if p_idx != -1:
		parent_g_q = skeleton.get_bone_global_pose(p_idx).basis.orthonormalized().get_rotation_quaternion()

	# Target direction & clamped reachable distance
	var to_target: Vector3 = target_skel_pos - s_pos
	var dist: float = to_target.length()
	var min_reach: float = absf(l1 - l2) + 0.005
	var max_reach: float = (l1 + l2) * 0.9985
	var d: float = clampf(dist, min_reach, max_reach)
	var dir_t: Vector3 = (to_target / dist) if dist > 0.0001 else Vector3.FORWARD

	# Pole vector projected perpendicular to shoulder->target axis (defines exact elbow bend plane)
	var to_pole: Vector3 = pole_skel_pos - s_pos
	var pole_perp: Vector3 = to_pole - dir_t * to_pole.dot(dir_t)
	if pole_perp.length_squared() < 0.00001:
		var fallback := Vector3.UP if absf(dir_t.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
		pole_perp = fallback - dir_t * fallback.dot(dir_t)
	var bend_dir: Vector3 = pole_perp.normalized()

	# Exact Law of Cosines triangle solution
	var cos_a: float = clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a: float = sqrt(maxf(0.0, 1.0 - cos_a * cos_a))

	var elbow_pos: Vector3 = s_pos + dir_t * (l1 * cos_a) + bend_dir * (l1 * sin_a)
	var wrist_pos: Vector3 = s_pos + dir_t * d

	var dir_u_solved: Vector3 = (elbow_pos - s_pos).normalized()
	var dir_l_solved: Vector3 = (wrist_pos - elbow_pos).normalized()

	# Solve UpperArm local pose rotation via shortest-arc swing from rest bone direction
	var rest_u_q: Quaternion = _bone_local_rest_q[upper_name]
	var ref_u_q: Quaternion = (parent_g_q * rest_u_q).normalized()
	var dir_u_ref: Vector3 = (ref_u_q * u_local_dir).normalized()
	var swing_u: Quaternion = _shortest_arc_quat(dir_u_ref, dir_u_solved, bend_dir)
	var global_u_q: Quaternion = (swing_u * ref_u_q).normalized()
	var ik_u_q: Quaternion = (parent_g_q.inverse() * global_u_q).normalized()

	# Solve Forearm local pose rotation from resulting upper-arm orientation onto elbow->wrist
	var rest_l_q: Quaternion = _bone_local_rest_q[lower_name]
	var ref_l_q: Quaternion = (global_u_q * rest_l_q).normalized()
	var dir_l_ref: Vector3 = (ref_l_q * l_local_dir).normalized()
	var hinge_axis: Vector3 = dir_u_solved.cross(bend_dir)
	if hinge_axis.length_squared() < 0.00001:
		hinge_axis = Vector3.UP
	var swing_l: Quaternion = _shortest_arc_quat(dir_l_ref, dir_l_solved, hinge_axis.normalized())
	var global_l_q: Quaternion = (swing_l * ref_l_q).normalized()
	var ik_l_q: Quaternion = (global_u_q.inverse() * global_l_q).normalized()

	var rest_h_q: Quaternion = _bone_local_rest_q[hand_name]

	var w: float = clampf(weight, 0.0, 1.0)
	if w >= 0.999:
		skeleton.set_bone_pose_rotation(u_idx, ik_u_q)
		skeleton.set_bone_pose_rotation(l_idx, ik_l_q)
		skeleton.set_bone_pose_rotation(h_idx, rest_h_q)
	else:
		skeleton.set_bone_pose_rotation(u_idx, fk_u_q.slerp(ik_u_q, w).normalized())
		skeleton.set_bone_pose_rotation(l_idx, fk_l_q.slerp(ik_l_q, w).normalized())
		skeleton.set_bone_pose_rotation(h_idx, fk_h_q.slerp(rest_h_q, w).normalized())


func _shortest_arc_quat(from_v: Vector3, to_v: Vector3, fallback_axis: Vector3) -> Quaternion:
	var a := from_v.normalized()
	var b := to_v.normalized()
	var dot := a.dot(b)
	if dot >= 0.999999:
		return Quaternion.IDENTITY
	if dot <= -0.999999:
		var axis := fallback_axis.normalized()
		if axis.length_squared() < 0.0001 or absf(a.dot(axis)) > 0.99:
			axis = Vector3.UP if absf(a.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
			axis = a.cross(axis).normalized()
		return Quaternion(axis, PI)
	return Quaternion(a, b).normalized()


func _get_chain_length(upper_name: String, lower_name: String, hand_name: String) -> float:
	if not (_bone_idx.has(upper_name) and _bone_idx.has(lower_name) and _bone_idx.has(hand_name)):
		return 0.54
	var l1 := skeleton.get_bone_rest(_bone_idx[lower_name]).origin.length()
	var l2 := skeleton.get_bone_rest(_bone_idx[hand_name]).origin.length()
	return l1 + l2


func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(0.0001, edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _quad_bezier(a: Vector3, b: Vector3, c: Vector3, t: float) -> Vector3:
	return a.lerp(b, t).lerp(b.lerp(c, t), t)


func _cubic_bezier(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var a := p0.lerp(p1, t)
	var b := p1.lerp(p2, t)
	var c := p2.lerp(p3, t)
	return a.lerp(b, t).lerp(b.lerp(c, t), t)


# ==============================================================================
# First-Person Bow Anchor Choreography & Per-Bow Sight Pin Centering
# ==============================================================================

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
	var bow_id := _bow_controller.current_bow_id if _bow_controller != null else "recurve"
	var bow_sway_mult := _bow_controller.get_sway_multiplier() if _bow_controller != null else 1.0

	# Built-in brass sight pin on recurve_bow.glb & fallback compound is at (-0.016, +0.098, -0.024).
	# Placing bow_root at (+0.009, -0.099, -0.58) with -4 deg Z cant centers the sight pin dead-on (0,0)!
	var full_pos := Vector3(0.009, -0.099, -0.58)
	var full_rot := Vector3(0.0, 0.0, -4.0)
	if bow_id == "longbow":
		# Traditional instinctive shooting (no sight pin): gentle cant aligns arrow tip right under crosshair
		full_pos = Vector3(0.006, -0.084, -0.58)
		full_rot = Vector3(0.0, 0.0, -7.5)
	elif bow_id == "compound":
		# Compact tactical vertical hold with glowing 3-pin sight housing centered dead-on crosshair
		full_pos = Vector3(0.025, -0.114, -0.56)
		full_rot = Vector3(0.0, 0.0, -1.5)

	var target_pos := Vector3(-0.20, -0.24, -0.44)
	var target_rot := Vector3(8.0, 12.0, -20.0)

	match bow_state:
		BowController.BowState.IDLE:
			if is_aiming:
				target_pos = full_pos + Vector3(-0.07, -0.03, 0.08)
				target_rot = full_rot + Vector3(1.0, 3.0, -5.0)

		BowController.BowState.REACH_QUIVER:
			var t := _smoothstep(0.0, 1.0, state_progress)
			target_pos = Vector3(-0.20, -0.24, -0.44).lerp(Vector3(-0.18, -0.21, -0.42), t)
			target_rot = Vector3(8.0, 12.0, -20.0).lerp(Vector3(5.0, 14.0, -26.0), t)

		BowController.BowState.PULL_ARROW:
			var t := _smoothstep(0.0, 1.0, state_progress)
			target_pos = Vector3(-0.18, -0.21, -0.42).lerp(Vector3(-0.14, -0.17, -0.45), t)
			target_rot = Vector3(5.0, 14.0, -26.0).lerp(Vector3(3.0, 11.0, -30.0), t)

		BowController.BowState.NOCK_ARROW:
			var t := _smoothstep(0.0, 1.0, state_progress)
			target_pos = Vector3(-0.14, -0.17, -0.45).lerp(Vector3(-0.09, -0.14, -0.49), t)
			target_rot = Vector3(3.0, 11.0, -30.0).lerp(Vector3(1.5, 6.0, -22.0), t)

		BowController.BowState.READY_NOCKED:
			if is_aiming:
				target_pos = full_pos + Vector3(-0.038, -0.015, 0.06)
				target_rot = full_rot + Vector3(0.0, 1.5, -3.5)
			else:
				target_pos = Vector3(-0.11, -0.16, -0.49)
				target_rot = Vector3(2.0, 6.0, -15.0)

		BowController.BowState.DRAWING, BowController.BowState.HOLDING, BowController.BowState.LET_DOWN:
			var ready_pos := full_pos + Vector3(-0.08, -0.04, 0.06)
			var ready_rot := full_rot + Vector3(1.5, 4.0, -9.0)
			var t := clampf(draw_ratio * 1.30, 0.0, 1.0)
			var ease_t := t * t * (3.0 - 2.0 * t)
			target_pos = ready_pos.lerp(full_pos, ease_t)
			target_rot = ready_rot.lerp(full_rot, ease_t)

		BowController.BowState.RELEASING:
			var kick := sin(state_progress * PI)
			target_pos = full_pos + Vector3(0.004, 0.008 * kick, -kick * 0.028)
			target_rot = full_rot + Vector3(4.2 * kick, -1.2 * kick, -2.5)

		BowController.BowState.FOLLOW_THROUGH:
			var t := state_progress
			target_pos = (full_pos + Vector3(-0.02, -0.02, 0.04)).lerp(Vector3(-0.18, -0.22, -0.45), t * 0.55)
			target_rot = (full_rot + Vector3(1.0, 2.0, -3.0)).lerp(Vector3(6.0, 11.0, -18.0), t * 0.55)

	# Tactile walk bob & breathing micro-sway (scaled by bow stability & dampened 82% on hold breath)
	var bob_scale := lerpf(1.0, 0.22, draw_ratio)
	var walk_x := cos(_walk_cycle) * 0.010 * clampf(move_factor, 0.0, 1.0) * bob_scale
	var walk_y := absf(sin(_walk_cycle)) * -0.012 * clampf(move_factor, 0.0, 1.0) * bob_scale

	var sway_scale := (0.18 if is_holding_breath else 1.0) * bow_sway_mult
	var breath_y := sin(_breath_time * 1.9) * 0.0042 * sway_scale
	var breath_x := cos(_breath_time * 1.15) * 0.0030 * sway_scale

	var fatigue_x := 0.0
	var fatigue_y := 0.0
	if draw_fatigue > 0.05:
		fatigue_x = sin(_breath_time * 26.0) * 0.0062 * draw_fatigue * bow_sway_mult
		fatigue_y = cos(_breath_time * 33.0) * 0.0052 * draw_fatigue * bow_sway_mult

	target_pos += Vector3(walk_x + breath_x + fatigue_x, walk_y + breath_y + fatigue_y, 0.0)

	var lerp_rate := 24.0 if bow_state == BowController.BowState.RELEASING else 14.0
	_fp_bow_pos_cur = _fp_bow_pos_cur.lerp(target_pos, clampf(delta * lerp_rate, 0.0, 1.0))
	_fp_bow_rot_cur = _fp_bow_rot_cur.lerp(target_rot, clampf(delta * lerp_rate, 0.0, 1.0))

	fp_bow_anchor.position = _fp_bow_pos_cur
	fp_bow_anchor.rotation_degrees = _fp_bow_rot_cur


# ==============================================================================
# Skeleton Pose Utilities & Rest Data Caching
# ==============================================================================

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

	if _bone_idx.has("UpperArm.L") and _bone_idx.has("Forearm.L"):
		var ua_pos := skeleton.get_bone_global_rest(_bone_idx["UpperArm.L"]).origin
		var fa_pos := skeleton.get_bone_global_rest(_bone_idx["Forearm.L"]).origin
		var dir_l := (fa_pos - ua_pos).normalized()
		_rest_arm_abduction_l = atan2(dir_l.x, -dir_l.y)

	if _bone_idx.has("UpperArm.R") and _bone_idx.has("Forearm.R"):
		var ua_pos := skeleton.get_bone_global_rest(_bone_idx["UpperArm.R"]).origin
		var fa_pos := skeleton.get_bone_global_rest(_bone_idx["Forearm.R"]).origin
		var dir_r := (fa_pos - ua_pos).normalized()
		_rest_arm_abduction_r = atan2(dir_r.x, -dir_r.y)


func _create_attachment_sockets() -> void:
	if skeleton == null:
		return

	hand_l_socket = _make_bone_socket("Hand.L", "HandLSocket", Vector3(0.0, 0.03, 0.0), Vector3(-55.0, 0.0, 0.0), true)
	hand_r_socket = _make_bone_socket("Hand.R", "HandRSocket", Vector3(0.0, 0.03, 0.0), Vector3.ZERO, true)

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

	_attach_fallback_part(skel, "Hips", "PelvisMesh", _make_box(Vector3(0.30, 0.18, 0.20)), Vector3(0.0, 0.02, 0.0), pants_mat)
	_attach_fallback_part(skel, "Spine1", "TorsoMesh", _make_box(Vector3(0.34, 0.34, 0.22)), Vector3(0.0, 0.08, 0.0), jacket_mat)
	_attach_fallback_part(skel, "Chest", "ChestMesh", _make_box(Vector3(0.38, 0.22, 0.24)), Vector3(0.0, 0.05, 0.0), jacket_mat)
	_attach_fallback_part(skel, "Head", "HeadMesh", _make_sphere(0.115), Vector3(0.0, 0.09, 0.0), skin_mat)
	_attach_fallback_part(skel, "Head", "HoodMesh", _make_sphere(0.132), Vector3(0.0, 0.11, 0.02), hood_mat)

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
