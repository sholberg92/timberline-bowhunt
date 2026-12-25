class_name DeerAnimator
extends Node
## Procedural real-time Skeleton3D animator for rigged White-Tailed Deer (DeerRig).
## Uses rest-basis conjugation so pitch/yaw/roll stay anatomically accurate regardless
## of Blender bone roll, and also gracefully animates procedural fallback deer rigs.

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
var _downed_progress: float = 0.0
var _collapse_side: float = 1.0


func bind_skeleton(skeleton: Skeleton3D) -> void:
	_skeleton = skeleton
	_bone_ids.clear()
	_bone_rest_rot.clear()
	_bone_rest_pos.clear()
	_bone_axes.clear()
	_cur_euler.clear()
	_collapse_side = 1.0 if randf() > 0.5 else -1.0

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


func set_state(new_state: AnimState) -> void:
	if state == new_state:
		return
	state = new_state
	if state == AnimState.INVESTIGATE_STARE:
		_stomp_timer = randf_range(0.9, 1.8)
		_stomp_progress = -1.0


func _process(delta: float) -> void:
	_time += delta

	# Advance gait phase according to locomotion speed
	match state:
		AnimState.WANDERING:
			_gait_phase += delta * maxf(2.4, move_speed * 2.55)
		AnimState.FLEEING:
			_gait_phase += delta * maxf(8.5, move_speed * 1.12)
		AnimState.WOUNDED:
			_gait_phase += delta * maxf(5.0, move_speed * 1.05)
		_:
			pass

	# Periodic subtle ear twitch
	_ear_twitch_timer -= delta
	if _ear_twitch_timer <= 0.0:
		_ear_twitch_timer = randf_range(2.2, 5.5)
		_ear_twitch_amount = 1.0
	_ear_twitch_amount = maxf(0.0, _ear_twitch_amount - delta * 4.5)

	# Hoof stomp cycle during INVESTIGATE_STARE
	if state == AnimState.INVESTIGATE_STARE:
		if _stomp_progress >= 0.0:
			_stomp_progress += delta * 2.4
			if _stomp_progress >= 1.0:
				_stomp_progress = -1.0
		else:
			_stomp_timer -= delta
			if _stomp_timer <= 0.0:
				_stomp_progress = 0.0
				_stomp_timer = randf_range(2.2, 3.8)
	else:
		_stomp_progress = -1.0

	if state == AnimState.DOWNED:
		_downed_progress = minf(1.0, _downed_progress + delta * 1.25)
	else:
		_downed_progress = maxf(0.0, _downed_progress - delta * 2.0)

	var targets: Dictionary = {}
	for bname in BONE_NAMES:
		targets[bname] = Vector3.ZERO
	var target_hips_offset := Vector3.ZERO

	_compute_state_pose(targets, target_hips_offset)
	target_hips_offset = _compute_hips_offset()

	var blend_rate := 8.5
	if state == AnimState.ALERT_LISTEN or state == AnimState.FLEEING:
		blend_rate = 14.0
	elif state == AnimState.DOWNED:
		blend_rate = 6.0
	var alpha := 1.0 - exp(-blend_rate * delta)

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
			return Vector3(sin(_gait_phase) * 0.015, absf(sin(_gait_phase)) * 0.028, 0.0)
		AnimState.FLEEING:
			# Bounding vertical spring
			var bound := maxf(0.0, sin(_gait_phase))
			return Vector3(0.0, bound * 0.22 - 0.04, 0.0)
		AnimState.WOUNDED:
			var limp := maxf(0.0, sin(_gait_phase))
			return Vector3(sin(_gait_phase * 0.5) * 0.03, limp * 0.08 - 0.06, 0.0)
		AnimState.DOWNED:
			var ease_t := _downed_progress * _downed_progress * (3.0 - 2.0 * _downed_progress)
			return Vector3(0.0, -0.66 * ease_t, 0.0)
		_:
			return Vector3(0.0, sin(_time * 2.2) * 0.006, 0.0)


func _compute_state_pose(t: Dictionary, _unused_offset: Vector3) -> void:
	# Local look yaw toward target (-Z forward, +X right -> atan2(-x, -z))
	var flat_look := Vector2(look_target_dir.x, look_target_dir.z)
	var look_yaw := 0.0
	if flat_look.length_squared() > 0.0001:
		look_yaw = clampf(atan2(-flat_look.x, -flat_look.y), -1.18, 1.18)

	var breath := sin(_time * 2.1) * 0.018
	var ear_tw := sin(_ear_twitch_amount * PI) * 0.34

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
			# Natural 4-beat diagonal walk cycle
			var fl := _gait_phase
			var br := _gait_phase + 0.55
			var fr := _gait_phase + PI
			var bl := _gait_phase + PI + 0.55

			t["Hips"] = Vector3(0.0, sin(_gait_phase) * 0.04, sin(_gait_phase) * 0.025)
			t["Spine"] = Vector3(breath, -sin(_gait_phase) * 0.05, 0.0)
			t["Chest"] = Vector3(sin(_gait_phase * 2.0) * 0.02, 0.0, 0.0)
			t["Neck"] = Vector3(0.04 + sin(_gait_phase * 2.0 - 0.5) * 0.055, sin(_time * 0.6) * 0.12, 0.0)
			t["Head"] = Vector3(-0.04 - sin(_gait_phase * 2.0 - 0.5) * 0.045, sin(_time * 0.6) * 0.10, 0.0)
			t["Ear.L"] = Vector3(0.05, 0.08 + ear_tw * 0.6, 0.0)
			t["Ear.R"] = Vector3(0.05, -0.08, 0.0)
			t["Tail"] = Vector3(-0.12, sin(_gait_phase) * 0.14, 0.0)

			_apply_walk_leg(t, "FrontLegUpper.L", "FrontLegLower.L", "FrontHoof.L", fl, 0.34, true)
			_apply_walk_leg(t, "FrontLegUpper.R", "FrontLegLower.R", "FrontHoof.R", fr, 0.34, true)
			_apply_walk_leg(t, "BackLegUpper.L", "BackLegLower.L", "BackHoof.L", bl, 0.32, false)
			_apply_walk_leg(t, "BackLegUpper.R", "BackLegLower.R", "BackHoof.R", br, 0.32, false)

		AnimState.ALERT_LISTEN:
			# Frozen legs! Neck snaps upright, head tracks noise, ears swivel intently forward
			t["Hips"] = Vector3(0.02, 0.0, 0.0)
			t["Spine"] = Vector3(0.03 + breath * 0.5, look_yaw * 0.10, 0.0)
			t["Chest"] = Vector3(0.06, look_yaw * 0.12, 0.0)
			t["Neck"] = Vector3(0.28, look_yaw * 0.42, 0.0)
			t["Head"] = Vector3(-0.10, look_yaw * 0.52, 0.0)
			t["Ear.L"] = Vector3(0.26, 0.36, -0.05)
			t["Ear.R"] = Vector3(0.26, -0.36, 0.05)
			t["Tail"] = Vector3(-0.36, sin(_time * 3.8) * 0.06, 0.0)

		AnimState.INVESTIGATE_STARE:
			# Tense upright stare, half-raised twitching tail, occasional front hoof stomp
			t["Hips"] = Vector3(0.03, 0.0, 0.0)
			t["Spine"] = Vector3(0.04, look_yaw * 0.12, 0.0)
			t["Chest"] = Vector3(0.08, look_yaw * 0.15, 0.0)
			t["Neck"] = Vector3(0.34, look_yaw * 0.44, 0.0)
			t["Head"] = Vector3(-0.12, look_yaw * 0.52, 0.0)
			t["Ear.L"] = Vector3(0.32, 0.42, -0.04)
			t["Ear.R"] = Vector3(0.32, -0.42, 0.04)
			t["Tail"] = Vector3(-0.92 + sin(_time * 8.5) * 0.12, sin(_time * 11.0) * 0.22, 0.0)

			if _stomp_progress >= 0.0:
				var lift := sin(clampf(_stomp_progress, 0.0, 1.0) * PI)
				# Quick snap down on second half
				if _stomp_progress > 0.65:
					lift *= (1.0 - _stomp_progress) / 0.35
				t["FrontLegUpper.R"] = Vector3(0.68 * lift, 0.0, 0.0)
				t["FrontLegLower.R"] = Vector3(-0.95 * lift, 0.0, 0.0)
				t["FrontHoof.R"] = Vector3(0.35 * lift, 0.0, 0.0)
				t["Neck"] = Vector3(0.34 - 0.16 * lift, look_yaw * 0.44, 0.0)

		AnimState.FLEEING:
			# Classic white-tailed deer FLAGGING (+115 deg straight up!) + bounding gallop
			var g := _gait_phase
			var front_l := g
			var front_r := g + 0.34
			var back_l := g + PI * 0.92
			var back_r := g + PI * 0.92 + 0.30

			var spine_flex := sin(g) * 0.22
			t["Hips"] = Vector3(sin(g - 0.4) * 0.18, 0.0, 0.0)
			t["Spine"] = Vector3(spine_flex, 0.0, 0.0)
			t["Chest"] = Vector3(spine_flex * 0.75, 0.0, 0.0)
			t["Neck"] = Vector3(-0.08 - spine_flex * 0.4, 0.0, 0.0)
			t["Head"] = Vector3(0.10 + spine_flex * 0.25, 0.0, 0.0)
			t["Ear.L"] = Vector3(-0.34, -0.25, 0.12)
			t["Ear.R"] = Vector3(-0.34, 0.25, -0.12)
			# Flagging white tail flipped straight up (+115 deg = ~2.01 rad around -X)
			t["Tail"] = Vector3(-2.01 + sin(g) * 0.14, sin(g * 2.0) * 0.08, 0.0)

			_apply_gallop_leg(t, "FrontLegUpper.L", "FrontLegLower.L", "FrontHoof.L", front_l, true)
			_apply_gallop_leg(t, "FrontLegUpper.R", "FrontLegLower.R", "FrontHoof.R", front_r, true)
			_apply_gallop_leg(t, "BackLegUpper.L", "BackLegLower.L", "BackHoof.L", back_l, false)
			_apply_gallop_leg(t, "BackLegUpper.R", "BackLegLower.R", "BackHoof.R", back_r, false)

		AnimState.WOUNDED:
			# Labored, uneven limping gallop
			var g := _gait_phase
			t["Hips"] = Vector3(-0.08 + sin(g) * 0.12, 0.0, 0.10 + sin(g) * 0.08)
			t["Spine"] = Vector3(-0.14 + sin(g) * 0.12, 0.0, -0.05)
			t["Chest"] = Vector3(-0.10, 0.0, 0.0)
			t["Neck"] = Vector3(-0.34 + sin(g) * 0.14, 0.0, 0.08)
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
	var swing := sin(phase)
	var lift := maxf(0.0, cos(phase))
	t[upper] = Vector3(swing * amp, 0.0, 0.0)
	if is_front:
		t[lower] = Vector3(-lift * amp * 1.45, 0.0, 0.0)
		t[hoof] = Vector3(lift * amp * 0.55, 0.0, 0.0)
	else:
		t[lower] = Vector3(lift * amp * 1.25, 0.0, 0.0)
		t[hoof] = Vector3(-lift * amp * 0.45, 0.0, 0.0)


func _apply_gallop_leg(t: Dictionary, upper: String, lower: String, hoof: String, phase: float, is_front: bool) -> void:
	var swing := sin(phase)
	var tuck := maxf(0.0, cos(phase))
	if is_front:
		t[upper] = Vector3(swing * 0.72 + 0.12, 0.0, 0.0)
		t[lower] = Vector3(-tuck * 1.15 - maxf(0.0, -swing) * 0.35, 0.0, 0.0)
		t[hoof] = Vector3(tuck * 0.5, 0.0, 0.0)
	else:
		t[upper] = Vector3(swing * 0.76 - 0.10, 0.0, 0.0)
		t[lower] = Vector3(tuck * 0.98, 0.0, 0.0)
		t[hoof] = Vector3(-tuck * 0.42, 0.0, 0.0)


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
