class_name DeerAnimator
extends Node
## Procedural real-time Skeleton3D animator for rigged White-Tailed Deer (DeerRig).
## Features phase-lagged front carpal / hind hock articulation, stride-synced neck bob,
## damped noise-tracking head & asynchronous radar ear micro-motion, and speed-scaled
## banking lean during sharp turns, plus graceful fallback rig animation.

enum AnimState {
	GRAZING,
	WANDERING,
	ALERT_LISTEN,
	INVESTIGATE_STARE,
	FLEEING,
	WOUNDED,
	DOWNED,
}

const BONE_NAMES: Array[String] = [
	"Hips", "Spine", "Chest", "Neck", "Head", "Ear.L", "Ear.R", "Tail",
	"FrontLegUpper.L", "FrontLegLower.L", "FrontHoof.L",
	"FrontLegUpper.R", "FrontLegLower.R", "FrontHoof.R",
	"BackLegUpper.L", "BackLegLower.L", "BackHoof.L",
	"BackLegUpper.R", "BackLegLower.R", "BackHoof.R",
]

var state: AnimState = AnimState.GRAZING
var move_speed: float = 0.0
var look_target_dir: Vector3 = Vector3.FORWARD # Local space direction (-Z is forward)

var _skeleton: Skeleton3D = null
var _fallback_root: Node3D = null
var _fallback_parts: Dictionary = {}

var _bone_ids: Dictionary = {}        # bone_name -> int
var _bone_rest_rot: Dictionary = {}   # bone_name -> Quaternion
var _bone_rest_pos: Dictionary = {}   # bone_name -> Vector3
var _bone_axes: Dictionary = {}       # bone_name -> {right, up, fwd} in local bone space
var _cur_euler: Dictionary = {}       # bone_name -> Vector3(pitch, yaw, roll)
var _cur_hips_offset: Vector3 = Vector3.ZERO

var _time: float = 0.0
var _gait_phase: float = 0.0
var _stomp_timer: float = 1.6
var _stomp_progress: float = -1.0
var _ear_twitch_timer: float = 2.4
var _ear_twitch_amount: float = 0.0
var _ear_scan_phase: float = 0.0
var _downed_progress: float = 0.0
var _collapse_side: float = 1.0

# Smooth head tracking & banking lean state
var _cur_look_yaw: float = 0.0
var _has_prev_yaw: bool = false
var _prev_parent_yaw: float = 0.0
var _turn_rate_smooth: float = 0.0
var _turn_bank: float = 0.0


func bind_skeleton(skeleton: Skeleton3D) -> void:
	_skeleton = skeleton
	_bone_ids.clear()
	_bone_rest_rot.clear()
	_bone_rest_pos.clear()
	_bone_axes.clear()
	_cur_euler.clear()
	_collapse_side = 1.0 if randf() > 0.5 else -1.0
	_ear_scan_phase = randf() * TAU

	if _skeleton == null:
		return

	for bname in BONE_NAMES:
		var idx := _skeleton.find_bone(bname)
		if idx == -1:
			continue
		_bone_ids[bname] = idx
		var rest := _skeleton.get_bone_rest(idx)
		_bone_rest_rot[bname] = rest.basis.get_rotation_quaternion()
		_bone_rest_pos[bname] = rest.origin

		var g_rest_basis := _skeleton.get_bone_global_rest(idx).basis.orthonormalized()
		var inv_b := g_rest_basis.inverse()
		_bone_axes[bname] = {
			"right": (inv_b * Vector3.RIGHT).normalized(),
			"up": (inv_b * Vector3.UP).normalized(),
			"fwd": (inv_b * Vector3.FORWARD).normalized(),
		}
		_cur_euler[bname] = Vector3.ZERO


func bind_fallback_rig(root: Node3D, parts: Dictionary) -> void:
	_fallback_root = root
	_fallback_parts = parts
	_collapse_side = 1.0 if randf() > 0.5 else -1.0
	_ear_scan_phase = randf() * TAU


func set_state(new_state: AnimState) -> void:
	if state == new_state:
		return
	state = new_state
	if state == AnimState.INVESTIGATE_STARE:
		_stomp_timer = randf_range(0.9, 1.8)
		_stomp_progress = -1.0


func _process(delta: float) -> void:
	var dt := maxf(delta, 0.0001)
	_time += dt

	# Track parent yaw angular velocity for crisp banking lean during sharp turns
	var parent_n3d := get_parent() as Node3D
	if parent_n3d != null:
		var cur_yaw := parent_n3d.global_rotation.y
		if _has_prev_yaw:
			var raw_rate := clampf(angle_difference(_prev_parent_yaw, cur_yaw) / dt, -5.5, 5.5)
			_turn_rate_smooth = lerpf(_turn_rate_smooth, raw_rate, 1.0 - exp(-10.0 * dt))
		else:
			_has_prev_yaw = true
		_prev_parent_yaw = cur_yaw

	var speed_bank_scale := clampf(move_speed / 8.5, 0.0, 1.15)
	var target_bank := clampf(_turn_rate_smooth * 0.115 * speed_bank_scale, -0.34, 0.34)
	if state == AnimState.DOWNED or state == AnimState.GRAZING or state == AnimState.ALERT_LISTEN or state == AnimState.INVESTIGATE_STARE:
		target_bank = 0.0
	_turn_bank = lerpf(_turn_bank, target_bank, 1.0 - exp(-11.0 * dt))

	# Smoothly track look yaw toward noise/threat direction
	var flat_look := Vector2(look_target_dir.x, look_target_dir.z)
	var desired_look_yaw := 0.0
	if flat_look.length_squared() > 0.0001:
		desired_look_yaw = clampf(atan2(-flat_look.x, -flat_look.y), -1.22, 1.22)
	var look_track_speed := 10.5 if (state == AnimState.ALERT_LISTEN or state == AnimState.INVESTIGATE_STARE) else 5.5
	_cur_look_yaw = lerpf(_cur_look_yaw, desired_look_yaw, 1.0 - exp(-look_track_speed * dt))

	# Advance gait phase according to locomotion speed
	match state:
		AnimState.WANDERING:
			_gait_phase += dt * maxf(2.5, move_speed * 2.65)
		AnimState.FLEEING:
			_gait_phase += dt * maxf(8.8, move_speed * 1.16)
		AnimState.WOUNDED:
			_gait_phase += dt * maxf(5.0, move_speed * 1.05)
		_:
			pass

	# Periodic subtle ear twitch
	_ear_twitch_timer -= dt
	if _ear_twitch_timer <= 0.0:
		_ear_twitch_timer = randf_range(2.0, 5.0)
		_ear_twitch_amount = 1.0
	_ear_twitch_amount = maxf(0.0, _ear_twitch_amount - dt * 4.5)

	# Hoof stomp cycle during INVESTIGATE_STARE
	if state == AnimState.INVESTIGATE_STARE:
		if _stomp_progress >= 0.0:
			_stomp_progress += dt * 2.4
			if _stomp_progress >= 1.0:
				_stomp_progress = -1.0
		else:
			_stomp_timer -= dt
			if _stomp_timer <= 0.0:
				_stomp_progress = 0.0
				_stomp_timer = randf_range(2.2, 3.8)
	else:
		_stomp_progress = -1.0

	if state == AnimState.DOWNED:
		_downed_progress = minf(1.0, _downed_progress + dt * 1.25)
	else:
		_downed_progress = maxf(0.0, _downed_progress - dt * 2.0)

	var targets: Dictionary = {}
	for bname in BONE_NAMES:
		targets[bname] = Vector3.ZERO

	_compute_state_pose(targets)
	var target_hips_offset := _compute_hips_offset()

	var blend_rate := 9.0
	if state == AnimState.ALERT_LISTEN or state == AnimState.FLEEING:
		blend_rate = 15.0
	elif state == AnimState.DOWNED:
		blend_rate = 6.0
	var alpha := 1.0 - exp(-blend_rate * dt)

	_cur_hips_offset = _cur_hips_offset.lerp(target_hips_offset, alpha)

	if _skeleton and is_instance_valid(_skeleton):
		_apply_to_skeleton(targets, alpha)
	elif _fallback_root and is_instance_valid(_fallback_root):
		_apply_to_fallback(targets, alpha)


func _compute_hips_offset() -> Vector3:
	match state:
		AnimState.GRAZING:
			return Vector3(0.0, -0.02 + sin(_time * 1.4) * 0.008, 0.0)
		AnimState.WANDERING:
			# Subtle vertical rise on mid-stance + slight weight transfer sway
			var stride_bob := absf(sin(_gait_phase)) * 0.024
			return Vector3(sin(_gait_phase) * 0.014, stride_bob - 0.008, 0.0)
		AnimState.FLEEING:
			# Athletic bounding suspension arc (airborne apex + crouch compression before push-off)
			var bound := sin(_gait_phase)
			var lift := maxf(0.0, bound) * 0.24 - maxf(0.0, -bound) * 0.06
			return Vector3(-_turn_bank * 0.08, lift, 0.0)
		AnimState.WOUNDED:
			var limp := maxf(0.0, sin(_gait_phase))
			return Vector3(sin(_gait_phase * 0.5) * 0.03, limp * 0.08 - 0.06, 0.0)
		AnimState.DOWNED:
			var ease_t := _downed_progress * _downed_progress * (3.0 - 2.0 * _downed_progress)
			return Vector3(0.0, -0.66 * ease_t, 0.0)
		_:
			return Vector3(0.0, sin(_time * 2.2) * 0.006, 0.0)


func _compute_state_pose(t: Dictionary) -> void:
	var look_yaw := _cur_look_yaw
	var breath := sin(_time * 2.1) * 0.018
	var ear_tw := sin(_ear_twitch_amount * PI) * 0.34
	var bank := _turn_bank
	var turn_lead := clampf(_turn_rate_smooth * 0.14, -0.32, 0.32)

	match state:
		AnimState.GRAZING:
			# Neck & head lowered gently to meadow grass, subtle nibbling bob
			var nibble := sin(_time * 5.2) * 0.045 + sin(_time * 2.3) * 0.03
			var sweep := sin(_time * 0.42) * 0.24
			t["Hips"] = Vector3(-0.04, 0.0, 0.0)
			t["Spine"] = Vector3(-0.06 + breath, sweep * 0.12, 0.0)
			t["Chest"] = Vector3(-0.09, sweep * 0.15, 0.0)
			t["Neck"] = Vector3(-0.72 + nibble * 0.4, sweep * 0.45, 0.0)
			t["Head"] = Vector3(-0.28 + nibble, sweep * 0.35, 0.0)
			t["Ear.L"] = Vector3(-0.10, -0.18 + ear_tw, 0.08)
			t["Ear.R"] = Vector3(-0.10, 0.18 - ear_tw * 0.5, -0.08)
			t["Tail"] = Vector3(-0.06, sin(_time * 1.7) * 0.16, 0.0)
			# Natural relaxed stance
			t["FrontLegUpper.L"] = Vector3(0.08, 0.0, 0.0)
			t["FrontLegUpper.R"] = Vector3(-0.05, 0.0, 0.0)
			t["BackLegUpper.L"] = Vector3(-0.04, 0.0, 0.0)
			t["BackLegUpper.R"] = Vector3(0.05, 0.0, 0.0)

		AnimState.WANDERING:
			# Natural 4-beat lateral-sequence walk (BL -> FL -> BR -> FR) with subtle stride-synced neck bob
			var fl := _gait_phase
			var br := _gait_phase + PI * 0.48
			var fr := _gait_phase + PI
			var bl := _gait_phase + PI * 1.48

			# Stride-synced 2x neck/head bob slightly lagged behind front hoof impact
			var neck_bob := sin(_gait_phase * 2.0 - 0.72)
			var head_counter := sin(_gait_phase * 2.0 - 1.15)
			var gentle_scan := sin(_time * 0.55) * 0.11

			t["Hips"] = Vector3(sin(_gait_phase * 2.0) * 0.02, sin(_gait_phase) * 0.045, sin(_gait_phase) * 0.025 + bank * 0.75)
			t["Spine"] = Vector3(breath, -sin(_gait_phase) * 0.055 + turn_lead * 0.25, bank * 0.25)
			t["Chest"] = Vector3(sin(_gait_phase * 2.0 - 0.25) * 0.028, turn_lead * 0.30, 0.0)
			t["Neck"] = Vector3(0.05 + neck_bob * 0.072, gentle_scan + turn_lead * 0.45, -bank * 0.35)
			t["Head"] = Vector3(-0.04 - head_counter * 0.056, gentle_scan * 0.85 + turn_lead * 0.35, -bank * 0.20)
			t["Ear.L"] = Vector3(0.06, 0.08 + ear_tw * 0.65, 0.0)
			t["Ear.R"] = Vector3(0.06, -0.08 - ear_tw * 0.25, 0.0)
			t["Tail"] = Vector3(-0.12 + sin(_gait_phase * 2.0) * 0.04, sin(_gait_phase) * 0.15, 0.0)

			_apply_walk_leg(t, "FrontLegUpper.L", "FrontLegLower.L", "FrontHoof.L", fl, 0.35, true)
			_apply_walk_leg(t, "FrontLegUpper.R", "FrontLegLower.R", "FrontHoof.R", fr, 0.35, true)
			_apply_walk_leg(t, "BackLegUpper.L", "BackLegLower.L", "BackHoof.L", bl, 0.33, false)
			_apply_walk_leg(t, "BackLegUpper.R", "BackLegLower.R", "BackHoof.R", br, 0.33, false)

		AnimState.ALERT_LISTEN:
			# Frozen legs! Neck snaps upright, head smoothly tracks noise,
			# ears perform subtle asynchronous radar-like micro-swivels to triangulate sound!
			var ear_scan_l := sin(_time * 2.3 + _ear_scan_phase) * 0.16 + sin(_time * 5.7) * 0.06
			var ear_scan_r := sin(_time * 1.9 + _ear_scan_phase + 1.8) * 0.16 + cos(_time * 4.9) * 0.06
			var ear_bias := clampf(look_yaw * 0.28, -0.26, 0.26)
			var head_tilt := sin(_time * 1.3 + _ear_scan_phase) * 0.035

			t["Hips"] = Vector3(0.02, 0.0, 0.0)
			t["Spine"] = Vector3(0.03 + breath * 0.45, look_yaw * 0.11, 0.0)
			t["Chest"] = Vector3(0.06, look_yaw * 0.14, 0.0)
			t["Neck"] = Vector3(0.29 + sin(_time * 1.8) * 0.012, look_yaw * 0.44, 0.0)
			t["Head"] = Vector3(-0.10, look_yaw * 0.54, head_tilt)
			t["Ear.L"] = Vector3(0.28 + sin(_time * 3.1) * 0.05, 0.34 + ear_scan_l + ear_bias + ear_tw * 0.35, -0.05)
			t["Ear.R"] = Vector3(0.28 + cos(_time * 2.7) * 0.05, -0.34 + ear_scan_r + ear_bias - ear_tw * 0.20, 0.05)
			t["Tail"] = Vector3(-0.36, sin(_time * 3.8) * 0.06, 0.0)

		AnimState.INVESTIGATE_STARE:
			# Tense upright stare, half-raised twitching tail, locked-on ears, occasional front hoof stomp
			var tense_ear := sin(_time * 6.4) * 0.05
			t["Hips"] = Vector3(0.03, 0.0, 0.0)
			t["Spine"] = Vector3(0.04, look_yaw * 0.12, 0.0)
			t["Chest"] = Vector3(0.08, look_yaw * 0.16, 0.0)
			t["Neck"] = Vector3(0.35, look_yaw * 0.45, 0.0)
			t["Head"] = Vector3(-0.12, look_yaw * 0.54, 0.0)
			t["Ear.L"] = Vector3(0.34, 0.44 + tense_ear, -0.04)
			t["Ear.R"] = Vector3(0.34, -0.44 - tense_ear, 0.04)
			t["Tail"] = Vector3(-0.92 + sin(_time * 8.5) * 0.12, sin(_time * 11.0) * 0.22, 0.0)

			if _stomp_progress >= 0.0:
				var lift := sin(clampf(_stomp_progress, 0.0, 1.0) * PI)
				if _stomp_progress > 0.65:
					lift *= (1.0 - _stomp_progress) / 0.35
				t["FrontLegUpper.R"] = Vector3(0.68 * lift, 0.0, 0.0)
				t["FrontLegLower.R"] = Vector3(-0.98 * lift, 0.0, 0.0)
				t["FrontHoof.R"] = Vector3(0.38 * lift, 0.0, 0.0)
				t["Neck"] = Vector3(0.35 - 0.16 * lift, look_yaw * 0.45, 0.0)

		AnimState.FLEEING:
			# Classic white-tailed deer FLAGGING (+115 deg straight up!) + athletic bounding gallop
			# with crisp banking lean into turns and stride-synced neck inertia
			var g := _gait_phase
			var front_l := g
			var front_r := g + 0.32
			var back_l := g + PI * 0.94
			var back_r := g + PI * 0.94 + 0.28

			var spine_flex := sin(g) * 0.24
			var neck_drive := sin(g - 0.55) * 0.14
			t["Hips"] = Vector3(sin(g - 0.38) * 0.20, turn_lead * 0.12, bank * 1.15)
			t["Spine"] = Vector3(spine_flex, turn_lead * 0.28, bank * 0.35)
			t["Chest"] = Vector3(spine_flex * 0.78, turn_lead * 0.34, bank * 0.18)
			t["Neck"] = Vector3(-0.06 - neck_drive, turn_lead * 0.52, -bank * 0.45)
			t["Head"] = Vector3(0.09 + sin(g - 0.95) * 0.10, turn_lead * 0.38, -bank * 0.35)
			t["Ear.L"] = Vector3(-0.36, -0.26, 0.12)
			t["Ear.R"] = Vector3(-0.36, 0.26, -0.12)
			# Flagging white tail flipped straight up (+115 deg = ~2.01 rad around -X)
			t["Tail"] = Vector3(-2.01 + sin(g) * 0.14, sin(g * 2.0) * 0.08 - bank * 0.4, 0.0)

			_apply_gallop_leg(t, "FrontLegUpper.L", "FrontLegLower.L", "FrontHoof.L", front_l, true)
			_apply_gallop_leg(t, "FrontLegUpper.R", "FrontLegLower.R", "FrontHoof.R", front_r, true)
			_apply_gallop_leg(t, "BackLegUpper.L", "BackLegLower.L", "BackHoof.L", back_l, false)
			_apply_gallop_leg(t, "BackLegUpper.R", "BackLegLower.R", "BackHoof.R", back_r, false)

		AnimState.WOUNDED:
			# Labored, uneven limping gallop with subtle turn lean
			var g := _gait_phase
			t["Hips"] = Vector3(-0.08 + sin(g) * 0.12, 0.0, 0.10 + sin(g) * 0.08 + bank * 0.6)
			t["Spine"] = Vector3(-0.14 + sin(g) * 0.12, turn_lead * 0.22, -0.05)
			t["Chest"] = Vector3(-0.10, turn_lead * 0.20, 0.0)
			t["Neck"] = Vector3(-0.34 + sin(g - 0.5) * 0.15, turn_lead * 0.30, 0.08)
			t["Head"] = Vector3(-0.16, 0.0, -0.06)
			t["Ear.L"] = Vector3(-0.42, -0.35, 0.25)
			t["Ear.R"] = Vector3(-0.42, 0.35, -0.25)
			t["Tail"] = Vector3(0.18, 0.0, 0.0)

			_apply_walk_leg(t, "FrontLegUpper.L", "FrontLegLower.L", "FrontHoof.L", g, 0.42, true)
			# Favoring right front leg
			_apply_walk_leg(t, "FrontLegUpper.R", "FrontLegLower.R", "FrontHoof.R", g + 2.4, 0.18, true)
			_apply_walk_leg(t, "BackLegUpper.L", "BackLegLower.L", "BackHoof.L", g + 1.1, 0.48, false)
			_apply_walk_leg(t, "BackLegUpper.R", "BackLegLower.R", "BackHoof.R", g + 3.8, 0.38, false)

		AnimState.DOWNED:
			# Smooth collapse onto side, legs relaxed, breathing stills
			var e := _downed_progress * _downed_progress * (3.0 - 2.0 * _downed_progress)
			var s := _collapse_side
			t["Hips"] = Vector3(0.06 * e, 0.0, 1.48 * s * e)
			t["Spine"] = Vector3(-0.10 * e, 0.12 * s * e, 0.0)
			t["Chest"] = Vector3(-0.08 * e, 0.08 * s * e, 0.0)
			t["Neck"] = Vector3(-0.32 * e, -0.24 * s * e, -0.18 * s * e)
			t["Head"] = Vector3(-0.18 * e, -0.15 * s * e, 0.0)
			t["Ear.L"] = Vector3(-0.35 * e, -0.2 * e, 0.3 * e)
			t["Ear.R"] = Vector3(-0.35 * e, 0.2 * e, -0.3 * e)
			t["Tail"] = Vector3(0.15 * e, 0.1 * s * e, 0.0)

			t["FrontLegUpper.L"] = Vector3(0.45 * e, 0.0, -0.22 * s * e)
			t["FrontLegLower.L"] = Vector3(-0.85 * e, 0.0, 0.0)
			t["FrontLegUpper.R"] = Vector3(0.28 * e, 0.0, -0.14 * s * e)
			t["FrontLegLower.R"] = Vector3(-0.62 * e, 0.0, 0.0)
			t["BackLegUpper.L"] = Vector3(-0.32 * e, 0.0, -0.20 * s * e)
			t["BackLegLower.L"] = Vector3(0.75 * e, 0.0, 0.0)
			t["BackLegUpper.R"] = Vector3(-0.18 * e, 0.0, -0.12 * s * e)
			t["BackLegLower.R"] = Vector3(0.55 * e, 0.0, 0.0)


func _apply_walk_leg(t: Dictionary, upper: String, lower: String, hoof: String, phase: float, amp: float, is_front: bool) -> void:
	# Biomechanical phase-lagged walk articulation:
	# - swing > 0: leg reaching forward; cos(phase) > 0: forward swing/lift phase
	var swing := sin(phase)
	if is_front:
		# Front carpal knee folds crisply during early-to-mid forward swing (phase-lagged ~0.35 rad),
		# then extends straight right before ground plant (swing -> +1) and stays supportive through stance.
		var swing_fold := pow(maxf(0.0, cos(phase - 0.32)), 1.35)
		var plant_extend := maxf(0.0, sin(phase - 0.25)) * 0.12
		t[upper] = Vector3(swing * amp, 0.0, 0.0)
		t[lower] = Vector3(-swing_fold * amp * 1.72 + plant_extend * amp, 0.0, 0.0)
		t[hoof] = Vector3(swing_fold * amp * 0.72 - maxf(0.0, -swing) * amp * 0.22, 0.0, 0.0)
	else:
		# Hind hock flexes during forward swing recovery, then kicks back cleanly during late push-off!
		var recovery_flex := pow(maxf(0.0, cos(phase - 0.28)), 1.25)
		var push_kick := pow(maxf(0.0, -sin(phase + 0.35)), 1.45)
		t[upper] = Vector3(swing * amp - 0.03, 0.0, 0.0)
		t[lower] = Vector3(recovery_flex * amp * 1.35 - push_kick * amp * 0.62, 0.0, 0.0)
		t[hoof] = Vector3(-recovery_flex * amp * 0.48 + push_kick * amp * 0.42, 0.0, 0.0)


func _apply_gallop_leg(t: Dictionary, upper: String, lower: String, hoof: String, phase: float, is_front: bool) -> void:
	var swing := sin(phase)
	if is_front:
		# Front leg tucks tightly under chest during airborne swing, then snaps straight forward to strike ground
		var knee_fold := pow(maxf(0.0, cos(phase - 0.42)), 1.25)
		var strike_reach := maxf(0.0, sin(phase - 0.30))
		var back_sweep := maxf(0.0, -swing)
		t[upper] = Vector3(swing * 0.76 + 0.14, 0.0, 0.0)
		t[lower] = Vector3(-knee_fold * 1.38 - back_sweep * 0.32 + strike_reach * 0.18, 0.0, 0.0)
		t[hoof] = Vector3(knee_fold * 0.62 - strike_reach * 0.15, 0.0, 0.0)
	else:
		# Hind leg coils forward beneath belly, then drives back explosively with extended hock during push-off!
		var hock_coil := pow(maxf(0.0, cos(phase - 0.34)), 1.20)
		var hock_kick := pow(maxf(0.0, -sin(phase + 0.38)), 1.30)
		t[upper] = Vector3(swing * 0.80 - 0.12, 0.0, 0.0)
		t[lower] = Vector3(hock_coil * 1.12 - hock_kick * 0.58, 0.0, 0.0)
		t[hoof] = Vector3(-hock_coil * 0.48 + hock_kick * 0.52, 0.0, 0.0)


func _apply_to_skeleton(targets: Dictionary, alpha: float) -> void:
	for bname in _bone_ids.keys():
		var idx: int = _bone_ids[bname]
		var target_v: Vector3 = targets.get(bname, Vector3.ZERO)
		var cur_v: Vector3 = _cur_euler.get(bname, Vector3.ZERO)
		cur_v = cur_v.lerp(target_v, alpha)
		_cur_euler[bname] = cur_v

		var axes: Dictionary = _bone_axes[bname]
		var q_yaw := Quaternion(axes["up"], cur_v.y)
		var q_pitch := Quaternion(axes["right"], cur_v.x)
		var q_roll := Quaternion(axes["fwd"], cur_v.z)
		var delta_q := q_yaw * q_pitch * q_roll
		var rest_q: Quaternion = _bone_rest_rot[bname]
		_skeleton.set_bone_pose_rotation(idx, (rest_q * delta_q).normalized())

		if bname == "Hips":
			var rest_p: Vector3 = _bone_rest_pos[bname]
			_skeleton.set_bone_pose_position(idx, rest_p + _cur_hips_offset)


func _apply_to_fallback(targets: Dictionary, alpha: float) -> void:
	var body_node: Node3D = _fallback_parts.get("body")
	if body_node:
		var hips_v: Vector3 = _cur_euler.get("Hips", Vector3.ZERO).lerp(targets["Hips"], alpha)
		_cur_euler["Hips"] = hips_v
		body_node.position = Vector3(0.0, 0.96, 0.0) + _cur_hips_offset
		body_node.rotation = Vector3(hips_v.x, hips_v.y, hips_v.z)

	var part_map := {
		"neck": "Neck",
		"head": "Head",
		"tail": "Tail",
		"fl": "FrontLegUpper.L",
		"fr": "FrontLegUpper.R",
		"bl": "BackLegUpper.L",
		"br": "BackLegUpper.R",
	}
	for pkey in part_map.keys():
		var node: Node3D = _fallback_parts.get(pkey)
		if node == null:
			continue
		var bname: String = part_map[pkey]
		var cur_v: Vector3 = _cur_euler.get(bname, Vector3.ZERO).lerp(targets[bname], alpha)
		_cur_euler[bname] = cur_v
		node.rotation = Vector3(cur_v.x, cur_v.y, cur_v.z)
