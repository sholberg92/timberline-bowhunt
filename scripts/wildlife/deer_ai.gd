class_name DeerAI
extends CharacterBody3D
## Reactive White-Tailed Deer AI with acoustic hearing via NoiseBus, line-of-sight
## stealth detection blocked by trees/terrain, herd alarm propagation, obstacle
## avoidance, ballistic vital hitbox, and smooth procedural skeleton animation.

signal deer_alerted(deer: DeerAI, level: String)
signal deer_hit(result: Dictionary)
signal deer_downed(result: Dictionary)

enum State {
	GRAZING,
	WANDERING,
	ALERT_LISTEN,
	INVESTIGATE_STARE,
	FLEEING,
	WOUNDED,
	DOWNED,
}

const STAG_MODEL_PATH := "res://assets/models/deer/stag_deer.glb"
const DOE_MODEL_PATH := "res://assets/models/deer/doe_deer.glb"

const WALK_SPEED: float = 1.55
const FLEE_SPEED: float = 10.5
const WOUNDED_SPEED: float = 7.0
const GRAVITY: float = 20.0
const WORLD_BOUND: float = 110.0

@export var is_stag: bool = false
@export var herd_id: int = 0
@export var home_position: Vector3 = Vector3.ZERO

var terrain_builder: TerrainBuilder = null
var health: float = 100.0
var suspicion: float = 0.0
var state: State = State.GRAZING

var _model_root: Node3D
var _animator: DeerAnimator
var _vital_hitbox: Area3D
var _body_collision: CollisionShape3D

var _state_timer: float = 0.0
var _vision_timer: float = 0.0
var _hooves_timer: float = 0.0
var _time_since_disturbance: float = 10.0
var _bleed_timer: float = 0.0
var _last_noise_origin: Vector3 = Vector3.ZERO
var _wander_target: Vector3 = Vector3.ZERO
var _flee_dir: Vector3 = Vector3.FORWARD
var _flee_distance_goal: float = 75.0
var _flee_distance_traveled: float = 0.0
var _last_hit_result: Dictionary = {}
var _downed_emitted: bool = false


func _ready() -> void:
	add_to_group("deer")
	collision_layer = 4 # Layer 3: DeerBody
	collision_mask = 1  # Layer 1: World

	if home_position == Vector3.ZERO:
		home_position = global_position

	_setup_nodes()
	_load_deer_model()

	if NoiseBus and not NoiseBus.noise_emitted.is_connected(_on_noise_emitted):
		NoiseBus.noise_emitted.connect(_on_noise_emitted)

	_vision_timer = randf_range(0.05, 0.20)
	_enter_state(State.GRAZING if randf() > 0.35 else State.WANDERING)


func _setup_nodes() -> void:
	_body_collision = get_node_or_null("BodyCollision") as CollisionShape3D
	if _body_collision == null:
		_body_collision = CollisionShape3D.new()
		_body_collision.name = "BodyCollision"
		var box := BoxShape3D.new()
		box.size = Vector3(0.56, 0.94, 1.48)
		_body_collision.shape = box
		_body_collision.position = Vector3(0.0, 0.94, -0.02)
		add_child(_body_collision)

	_vital_hitbox = get_node_or_null("VitalHitbox") as Area3D
	if _vital_hitbox == null:
		_vital_hitbox = Area3D.new()
		_vital_hitbox.name = "VitalHitbox"
		_vital_hitbox.position = Vector3(0.0, 0.92, -0.22)
		var col := CollisionShape3D.new()
		col.name = "VitalShape"
		var sph := SphereShape3D.new()
		sph.radius = 0.26
		col.shape = sph
		_vital_hitbox.add_child(col)
		add_child(_vital_hitbox)
	_vital_hitbox.collision_layer = 8 # Layer 4: DeerVitals
	_vital_hitbox.collision_mask = 0
	_vital_hitbox.monitoring = false
	_vital_hitbox.monitorable = true
	_vital_hitbox.add_to_group("deer_vitals")

	_model_root = get_node_or_null("ModelRoot") as Node3D
	if _model_root == null:
		_model_root = Node3D.new()
		_model_root.name = "ModelRoot"
		add_child(_model_root)

	_animator = get_node_or_null("DeerAnimator") as DeerAnimator
	if _animator == null:
		_animator = DeerAnimator.new()
		_animator.name = "DeerAnimator"
		add_child(_animator)


func _load_deer_model() -> void:
	for c in _model_root.get_children():
		c.queue_free()

	var path := STAG_MODEL_PATH if is_stag else DOE_MODEL_PATH
	if ResourceLoader.exists(path):
		var packed := load(path) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			_model_root.add_child(inst)
			var skel := _find_skeleton(inst)
			if skel != null:
				_animator.bind_skeleton(skel)
				return

	# Clean procedural fallback deer visual so scene runs cleanly before Blender export
	_build_fallback_deer()


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		if node.name == "DeerRig":
			return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	if node is Skeleton3D:
		return node as Skeleton3D
	return null


func _build_fallback_deer() -> void:
	var coat_mat := StandardMaterial3D.new()
	coat_mat.albedo_color = Color(0.46, 0.32, 0.20) if is_stag else Color(0.54, 0.38, 0.24)
	coat_mat.roughness = 0.88

	var belly_mat := StandardMaterial3D.new()
	belly_mat.albedo_color = Color(0.86, 0.83, 0.76)
	belly_mat.roughness = 0.90

	var hoof_mat := StandardMaterial3D.new()
	hoof_mat.albedo_color = Color(0.14, 0.12, 0.11)
	hoof_mat.roughness = 0.65

	var antler_mat := StandardMaterial3D.new()
	antler_mat.albedo_color = Color(0.76, 0.70, 0.58)
	antler_mat.roughness = 0.68

	var body := Node3D.new()
	body.name = "FallbackBody"
	body.position = Vector3(0.0, 0.96, 0.0)
	_model_root.add_child(body)

	# Torso
	var torso := MeshInstance3D.new()
	var t_mesh := CapsuleMesh.new()
	t_mesh.radius = 0.26 if is_stag else 0.23
	t_mesh.height = 1.24 if is_stag else 1.12
	torso.mesh = t_mesh
	torso.material_override = coat_mat
	torso.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	body.add_child(torso)

	# Neck & Head
	var neck_pivot := Node3D.new()
	neck_pivot.position = Vector3(0.0, 0.14, -0.46)
	body.add_child(neck_pivot)

	var neck := MeshInstance3D.new()
	var n_mesh := CylinderMesh.new()
	n_mesh.top_radius = 0.10
	n_mesh.bottom_radius = 0.15
	n_mesh.height = 0.56
	neck.mesh = n_mesh
	neck.material_override = coat_mat
	neck.position = Vector3(0.0, 0.22, -0.10)
	neck.rotation_degrees = Vector3(-24.0, 0.0, 0.0)
	neck_pivot.add_child(neck)

	var head_pivot := Node3D.new()
	head_pivot.position = Vector3(0.0, 0.48, -0.22)
	neck_pivot.add_child(head_pivot)

	var head := MeshInstance3D.new()
	var h_mesh := BoxMesh.new()
	h_mesh.size = Vector3(0.16, 0.16, 0.34)
	head.mesh = h_mesh
	head.material_override = coat_mat
	head.position = Vector3(0.0, 0.0, -0.10)
	head_pivot.add_child(head)

	# Ears
	for side in [-1.0, 1.0]:
		var ear := MeshInstance3D.new()
		var e_mesh := BoxMesh.new()
		e_mesh.size = Vector3(0.05, 0.14, 0.04)
		ear.mesh = e_mesh
		ear.material_override = coat_mat
		ear.position = Vector3(0.09 * side, 0.11, 0.02)
		ear.rotation_degrees = Vector3(-12.0, 0.0, -28.0 * side)
		head_pivot.add_child(ear)

	# Antlers for Stag
	if is_stag:
		for side in [-1.0, 1.0]:
			var beam := MeshInstance3D.new()
			var b_mesh := CylinderMesh.new()
			b_mesh.top_radius = 0.012
			b_mesh.bottom_radius = 0.022
			b_mesh.height = 0.50
			beam.mesh = b_mesh
			beam.material_override = antler_mat
			beam.position = Vector3(0.14 * side, 0.28, 0.0)
			beam.rotation_degrees = Vector3(-16.0, 0.0, -34.0 * side)
			head_pivot.add_child(beam)

			var tine := MeshInstance3D.new()
			var tn_mesh := CylinderMesh.new()
			tn_mesh.top_radius = 0.006
			tn_mesh.bottom_radius = 0.014
			tn_mesh.height = 0.24
			tine.mesh = tn_mesh
			tine.material_override = antler_mat
			tine.position = Vector3(0.22 * side, 0.42, -0.09)
			tine.rotation_degrees = Vector3(24.0, 0.0, -18.0 * side)
			head_pivot.add_child(tine)

	# Tail with bright white underside (classic white-tailed deer flag!)
	var tail_pivot := Node3D.new()
	tail_pivot.position = Vector3(0.0, 0.08, 0.56)
	body.add_child(tail_pivot)

	var tail_top := MeshInstance3D.new()
	var tt_mesh := BoxMesh.new()
	tt_mesh.size = Vector3(0.09, 0.26, 0.03)
	tail_top.mesh = tt_mesh
	tail_top.material_override = coat_mat
	tail_top.position = Vector3(0.0, -0.12, 0.02)
	tail_pivot.add_child(tail_top)

	var tail_white := MeshInstance3D.new()
	var tw_mesh := BoxMesh.new()
	tw_mesh.size = Vector3(0.11, 0.25, 0.025)
	tail_white.mesh = tw_mesh
	tail_white.material_override = belly_mat
	tail_white.position = Vector3(0.0, -0.12, -0.005)
	tail_pivot.add_child(tail_white)

	# Four legs
	var leg_defs := {
		"fl": Vector3(-0.15, -0.08, -0.38),
		"fr": Vector3(0.15, -0.08, -0.38),
		"bl": Vector3(-0.15, -0.08, 0.38),
		"br": Vector3(0.15, -0.08, 0.38),
	}
	var parts: Dictionary = {
		"body": body,
		"neck": neck_pivot,
		"head": head_pivot,
		"tail": tail_pivot,
	}
	for k in leg_defs.keys():
		var pivot := Node3D.new()
		pivot.position = leg_defs[k]
		body.add_child(pivot)
		var leg := MeshInstance3D.new()
		var l_mesh := CylinderMesh.new()
		l_mesh.top_radius = 0.055
		l_mesh.bottom_radius = 0.032
		l_mesh.height = 0.88
		leg.mesh = l_mesh
		leg.material_override = coat_mat
		leg.position = Vector3(0.0, -0.44, 0.0)
		pivot.add_child(leg)

		var hoof := MeshInstance3D.new()
		var hf_mesh := CylinderMesh.new()
		hf_mesh.top_radius = 0.036
		hf_mesh.bottom_radius = 0.042
		hf_mesh.height = 0.08
		hoof.mesh = hf_mesh
		hoof.material_override = hoof_mat
		hoof.position = Vector3(0.0, -0.84, 0.0)
		pivot.add_child(hoof)
		parts[k] = pivot

	_animator.bind_fallback_rig(_model_root, parts)


func _physics_process(delta: float) -> void:
	if state == State.DOWNED:
		velocity = Vector3.ZERO
		_animator.move_speed = 0.0
		_animator.set_state(DeerAnimator.AnimState.DOWNED)
		return

	_time_since_disturbance += delta

	# Periodic visual detection check (every 0.2s)
	_vision_timer -= delta
	if _vision_timer <= 0.0:
		_vision_timer = 0.2
		_check_visual_detection()

	# Smooth suspicion decay when undisturbed
	if state != State.FLEEING and state != State.WOUNDED and _time_since_disturbance > 2.2:
		var decay := 0.085 if state == State.ALERT_LISTEN else 0.055
		suspicion = maxf(0.0, suspicion - decay * delta)

	_update_state_behavior(delta)

	# Gravity & terrain grounding
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = minf(velocity.y, 0.0)

	move_and_slide()

	# Safety clamp to terrain height in case of steep slope
	if terrain_builder != null:
		var ground_y := terrain_builder.get_height_at(global_position.x, global_position.z)
		if global_position.y < ground_y - 0.15:
			global_position.y = ground_y
			velocity.y = 0.0

	# Feed local look direction & locomotion speed to DeerAnimator
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	_animator.move_speed = horiz_speed
	if _last_noise_origin != Vector3.ZERO:
		var world_dir := (_last_noise_origin - global_position).normalized()
		_animator.look_target_dir = (global_transform.basis.inverse() * world_dir).normalized()
	else:
		_animator.look_target_dir = Vector3.FORWARD


func _update_state_behavior(delta: float) -> void:
	match state:
		State.GRAZING:
			velocity.x = lerpf(velocity.x, 0.0, 6.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 6.0 * delta)
			_state_timer -= delta
			if _state_timer <= 0.0:
				_pick_wander_target()
				_enter_state(State.WANDERING)
			_evaluate_suspicion_transitions()

		State.WANDERING:
			var to_target := _wander_target - global_position
			to_target.y = 0.0
			if to_target.length() < 1.6 or _state_timer <= 0.0:
				_enter_state(State.GRAZING)
			else:
				var desired_dir := _steer_with_avoidance(to_target.normalized(), 3.2)
				_turn_toward(desired_dir, 2.4, delta)
				var fwd := -global_transform.basis.z
				fwd.y = 0.0
				fwd = fwd.normalized()
				velocity.x = lerpf(velocity.x, fwd.x * WALK_SPEED, 4.5 * delta)
				velocity.z = lerpf(velocity.z, fwd.z * WALK_SPEED, 4.5 * delta)
				_state_timer -= delta
			_evaluate_suspicion_transitions()

		State.ALERT_LISTEN:
			velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)
			# Partially orient body if threat is directly behind
			if _last_noise_origin != Vector3.ZERO:
				var to_noise := _last_noise_origin - global_position
				to_noise.y = 0.0
				if to_noise.length_squared() > 0.1:
					var fwd := -global_transform.basis.z
					fwd.y = 0.0
					if fwd.normalized().dot(to_noise.normalized()) < 0.15:
						_turn_toward(to_noise.normalized(), 2.2, delta)
			_state_timer -= delta
			if suspicion >= 0.95:
				_enter_state(State.FLEEING)
			elif suspicion >= 0.68:
				_enter_state(State.INVESTIGATE_STARE)
			elif _state_timer <= 0.0 and suspicion < 0.28:
				_enter_state(State.GRAZING)

		State.INVESTIGATE_STARE:
			velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)
			if _last_noise_origin != Vector3.ZERO:
				var to_noise := _last_noise_origin - global_position
				to_noise.y = 0.0
				if to_noise.length_squared() > 0.1:
					_turn_toward(to_noise.normalized(), 3.5, delta)
			_state_timer -= delta
			if suspicion >= 0.95:
				_enter_state(State.FLEEING)
			elif suspicion < 0.56 and _state_timer <= 0.0:
				_enter_state(State.ALERT_LISTEN)

		State.FLEEING:
			var steer_dir := _compute_flee_direction()
			_turn_toward(steer_dir, 6.2, delta)
			var fwd := -global_transform.basis.z
			fwd.y = 0.0
			fwd = fwd.normalized()
			velocity.x = lerpf(velocity.x, fwd.x * FLEE_SPEED, 7.5 * delta)
			velocity.z = lerpf(velocity.z, fwd.z * FLEE_SPEED, 7.5 * delta)

			_flee_distance_traveled += Vector2(velocity.x, velocity.z).length() * delta
			_state_timer -= delta

			_hooves_timer -= delta
			if _hooves_timer <= 0.0:
				_hooves_timer = randf_range(0.36, 0.48)
				AudioManager.play_3d("deer_hooves", global_position, -1.5, randf_range(0.92, 1.10), 48.0)

			if _flee_distance_traveled >= _flee_distance_goal or _state_timer <= 0.0:
				home_position = global_position
				suspicion = 0.44
				_enter_state(State.ALERT_LISTEN)

		State.WOUNDED:
			_bleed_timer -= delta
			health = maxf(0.0, health - 10.0 * delta)
			var speed_factor := clampf(health / 60.0, 0.35, 1.0)
			var steer_dir := _compute_flee_direction()
			_turn_toward(steer_dir, 4.2, delta)
			var fwd := -global_transform.basis.z
			fwd.y = 0.0
			fwd = fwd.normalized()
			var spd := WOUNDED_SPEED * speed_factor
			velocity.x = lerpf(velocity.x, fwd.x * spd, 5.0 * delta)
			velocity.z = lerpf(velocity.z, fwd.z * spd, 5.0 * delta)

			_hooves_timer -= delta
			if _hooves_timer <= 0.0:
				_hooves_timer = randf_range(0.55, 0.72)
				AudioManager.play_3d("deer_hooves", global_position, -4.0, randf_range(0.84, 0.96), 36.0)

			if health <= 0.0 or _bleed_timer <= 0.0:
				_enter_downed()


func _evaluate_suspicion_transitions() -> void:
	if suspicion >= 0.95:
		_enter_state(State.FLEEING)
	elif suspicion >= 0.68:
		_enter_state(State.INVESTIGATE_STARE)
	elif suspicion >= 0.28:
		_enter_state(State.ALERT_LISTEN)


func _enter_state(new_state: State) -> void:
	var prev_state := state
	state = new_state

	match state:
		State.GRAZING:
			_state_timer = randf_range(6.0, 13.5)
			_animator.set_state(DeerAnimator.AnimState.GRAZING)

		State.WANDERING:
			_state_timer = randf_range(7.0, 14.0)
			_animator.set_state(DeerAnimator.AnimState.WANDERING)

		State.ALERT_LISTEN:
			_state_timer = randf_range(6.0, 9.0)
			_animator.set_state(DeerAnimator.AnimState.ALERT_LISTEN)
			if prev_state != State.ALERT_LISTEN and prev_state != State.INVESTIGATE_STARE:
				deer_alerted.emit(self, "alert")

		State.INVESTIGATE_STARE:
			_state_timer = randf_range(4.5, 7.0)
			_animator.set_state(DeerAnimator.AnimState.INVESTIGATE_STARE)
			AudioManager.play_3d("deer_snort", global_position, 1.0, randf_range(0.94, 1.08), 52.0)
			if prev_state != State.INVESTIGATE_STARE:
				deer_alerted.emit(self, "investigate")

		State.FLEEING:
			_flee_distance_goal = randf_range(65.0, 85.0)
			_flee_distance_traveled = 0.0
			_state_timer = randf_range(8.5, 11.5)
			_hooves_timer = 0.15
			_setup_initial_flee_dir()
			_animator.set_state(DeerAnimator.AnimState.FLEEING)
			if prev_state != State.FLEEING:
				AudioManager.play_3d("deer_snort", global_position, 2.5, randf_range(0.90, 1.06), 60.0)
				NoiseBus.emit_noise(global_position, 28.0, 0.85, "deer_alarm")
				deer_alerted.emit(self, "fleeing")

		State.WOUNDED:
			_bleed_timer = randf_range(5.0, 7.5)
			_hooves_timer = 0.25
			_setup_initial_flee_dir()
			_animator.set_state(DeerAnimator.AnimState.WOUNDED)

		State.DOWNED:
			_animator.set_state(DeerAnimator.AnimState.DOWNED)


func _enter_downed() -> void:
	if state == State.DOWNED:
		return
	state = State.DOWNED
	health = 0.0
	velocity = Vector3.ZERO
	_animator.set_state(DeerAnimator.AnimState.DOWNED)
	if _vital_hitbox:
		_vital_hitbox.monitorable = false
	if not _downed_emitted:
		_downed_emitted = true
		var res := _last_hit_result.duplicate()
		if res.is_empty():
			res = {
				"deer_name": get_deer_display_name(),
				"is_vital": false,
				"distance": 0.0,
				"downed": true,
				"health_remaining": 0.0,
			}
		else:
			res["downed"] = true
			res["health_remaining"] = 0.0
		deer_downed.emit(res)


func get_deer_display_name() -> String:
	return "White-Tailed Stag" if is_stag else "White-Tailed Doe"


func _on_noise_emitted(origin: Vector3, radius: float, intensity: float, source_type: String) -> void:
	if state == State.DOWNED:
		return

	var dist := global_position.distance_to(origin)
	# Ignore own alarm calls
	if source_type == "deer_alarm" and dist < 2.0:
		return

	var max_range := radius * 1.15
	if max_range <= 0.01 or dist > max_range:
		return

	var audibility := intensity * pow(1.0 - dist / max_range, 1.35)
	if audibility <= 0.01:
		return

	match source_type:
		"deer_alarm":
			if dist <= 28.0:
				_last_noise_origin = origin
				_time_since_disturbance = 0.0
				suspicion = 1.0
				# Copy general escape direction away from the alarm source / player
				var player := get_tree().get_first_node_in_group("player") as Node3D
				if player != null:
					_last_noise_origin = player.global_position
				if state != State.WOUNDED:
					_enter_state(State.FLEEING)
				return

		"twig_snap":
			_last_noise_origin = origin
			_time_since_disturbance = 0.0
			suspicion = clampf(suspicion + audibility * 1.35, 0.0, 1.0)
			if dist < 18.0:
				suspicion = 1.0
			elif dist < 30.0:
				suspicion = maxf(suspicion, 0.52)

		"sprint":
			_last_noise_origin = origin
			_time_since_disturbance = 0.0
			suspicion = clampf(suspicion + audibility * 1.35, 0.0, 1.0)

		"bow_twang":
			if dist <= 14.5:
				_last_noise_origin = origin
				_time_since_disturbance = 0.0
				suspicion = clampf(suspicion + maxf(audibility * 1.1, 0.42), 0.0, 1.0)

		"walk", "footstep":
			if dist <= 22.0:
				_last_noise_origin = origin
				_time_since_disturbance = 0.0
				suspicion = clampf(suspicion + audibility * 0.52, 0.0, 1.0)

		"crouch_rustle", "footstep_soft":
			if dist <= 10.5:
				_last_noise_origin = origin
				_time_since_disturbance = 0.0
				suspicion = clampf(suspicion + audibility * 0.24, 0.0, 1.0)

		"arrow_impact":
			if dist <= 18.0:
				_last_noise_origin = origin
				_time_since_disturbance = 0.0
				suspicion = clampf(suspicion + maxf(audibility * 1.2, 0.48), 0.0, 1.0)

		_:
			_last_noise_origin = origin
			_time_since_disturbance = 0.0
			suspicion = clampf(suspicion + audibility * 0.45, 0.0, 1.0)

	if state != State.FLEEING and state != State.WOUNDED:
		_evaluate_suspicion_transitions()


func _check_visual_detection() -> void:
	if state == State.FLEEING or state == State.WOUNDED or state == State.DOWNED:
		return

	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null:
		return

	var to_player := player.global_position - global_position
	var dist := to_player.length()
	if dist > 46.0:
		return

	# Determine player posture & speed
	var speed: float = 0.0
	var is_crouched: bool = false
	if player.has_method("get_movement_noise_profile"):
		var profile: Variant = player.call("get_movement_noise_profile")
		if profile is Dictionary:
			var d := profile as Dictionary
			speed = float(d.get("speed", 0.0))
			is_crouched = bool(d.get("crouched", d.get("is_crouched", d.get("is_crouching", false))))
	elif player is CharacterBody3D:
		speed = (player as CharacterBody3D).velocity.length()

	var max_sight: float = 44.0
	if is_crouched and speed < 0.25:
		max_sight = 14.0
	elif is_crouched and speed < 1.4:
		max_sight = 22.0

	if dist > max_sight:
		return

	# Vision cone check (wider when already alert/scanning)
	var flat_fwd := -global_transform.basis.z
	flat_fwd.y = 0.0
	flat_fwd = flat_fwd.normalized()
	var flat_to := Vector3(to_player.x, 0.0, to_player.z).normalized()
	var cone_cos := -0.32 if (state == State.ALERT_LISTEN or state == State.INVESTIGATE_STARE) else 0.05
	if flat_fwd.dot(flat_to) < cone_cos and dist > 7.5:
		return

	# Line-of-sight raycast against Layer 1 (World: terrain, trees, rocks, logs)
	var space_state := get_world_3d().direct_space_state
	if space_state == null:
		return
	var eye_pos := global_position + Vector3(0.0, 1.32, 0.0)
	var target_pos := player.global_position + Vector3(0.0, 0.72 if is_crouched else 1.25, 0.0)
	var query := PhysicsRayQueryParameters3D.create(eye_pos, target_pos, 1)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	var hit := space_state.intersect_ray(query)
	if not hit.is_empty():
		# Blocked by terrain, tree trunk, boulder, or fallen log!
		return

	# Unobstructed sightline — accumulate suspicion smoothly
	var proximity := clampf(1.0 - dist / max_sight, 0.08, 1.0)
	var motion_mult := 1.0 + clampf(speed / 3.2, 0.0, 1.5)
	if is_crouched and speed < 0.25:
		motion_mult = 0.45
	suspicion = clampf(suspicion + 0.22 * proximity * motion_mult, 0.0, 1.0)
	_last_noise_origin = player.global_position
	_time_since_disturbance = 0.0
	_evaluate_suspicion_transitions()


func receive_arrow_hit(damage: float, is_vital: bool, hit_pos: Vector3, shooter_pos: Vector3) -> Dictionary:
	var dist := hit_pos.distance_to(shooter_pos)
	var deer_name := get_deer_display_name()

	if state == State.DOWNED:
		return {
			"deer_name": deer_name,
			"is_vital": is_vital,
			"distance": dist,
			"downed": true,
			"health_remaining": 0.0,
		}

	_last_noise_origin = shooter_pos
	_time_since_disturbance = 0.0

	# Alert nearby herd mates immediately
	NoiseBus.emit_noise(global_position, 28.0, 0.85, "deer_alarm")

	var lethal := is_vital or damage >= 45.0
	if lethal:
		health = 0.0
	else:
		health = maxf(0.0, health - damage)

	var downed_now := health <= 0.0
	var result := {
		"deer_name": deer_name,
		"is_vital": is_vital,
		"distance": dist,
		"downed": downed_now,
		"health_remaining": health,
	}
	_last_hit_result = result
	deer_hit.emit(result)

	if downed_now:
		_enter_downed()
	else:
		AudioManager.play_3d("deer_snort", global_position, 2.0, randf_range(0.86, 0.98), 55.0)
		_enter_state(State.WOUNDED)

	return result


func _pick_wander_target() -> void:
	for _attempt in range(10):
		var angle := randf() * TAU
		var radius := randf_range(4.5, 14.5)
		var cand := home_position + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		cand.x = clampf(cand.x, -WORLD_BOUND + 8.0, WORLD_BOUND - 8.0)
		cand.z = clampf(cand.z, -WORLD_BOUND + 8.0, WORLD_BOUND - 8.0)
		if terrain_builder != null and terrain_builder.is_in_creek(cand.x, cand.z):
			continue
		_wander_target = cand
		return
	_wander_target = home_position


func _setup_initial_flee_dir() -> void:
	var away := global_position - _last_noise_origin
	away.y = 0.0
	if away.length_squared() < 0.01:
		away = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0))
	away = away.normalized()
	# Slight natural angle scatter so herd mates fan out realistically
	var jitter := randf_range(-0.35, 0.35)
	_flee_dir = away.rotated(Vector3.UP, jitter).normalized()


func _compute_flee_direction() -> Vector3:
	var dir := _flee_dir
	# Softly curve away from perimeter valley boundaries so deer stay inside the wooded valley
	var margin := WORLD_BOUND - 14.0
	var inward := Vector3.ZERO
	if global_position.x > margin:
		inward.x -= (global_position.x - margin) / 14.0
	elif global_position.x < -margin:
		inward.x += (-margin - global_position.x) / 14.0
	if global_position.z > margin:
		inward.z -= (global_position.z - margin) / 14.0
	elif global_position.z < -margin:
		inward.z += (-margin - global_position.z) / 14.0

	if inward.length_squared() > 0.01:
		dir = (dir + inward.normalized() * 0.85).normalized()
		_flee_dir = dir

	return _steer_with_avoidance(dir, 5.5)


func _steer_with_avoidance(desired: Vector3, probe_dist: float) -> Vector3:
	var space_state := get_world_3d().direct_space_state
	if space_state == null:
		return desired

	var origin := global_position + Vector3(0.0, 0.95, 0.0)
	var fwd_q := PhysicsRayQueryParameters3D.create(origin, origin + desired * probe_dist, 1)
	fwd_q.collide_with_bodies = true
	fwd_q.collide_with_areas = false
	var hit := space_state.intersect_ray(fwd_q)
	if hit.is_empty():
		return desired

	# Probe left and right angles to dodge tree trunks & boulders smoothly
	var best_dir := desired
	var best_clear := -1.0
	for angle_deg in [32.0, -32.0, 62.0, -62.0, 95.0, -95.0]:
		var cand := desired.rotated(Vector3.UP, deg_to_rad(angle_deg)).normalized()
		var q := PhysicsRayQueryParameters3D.create(origin, origin + cand * probe_dist, 1)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var h := space_state.intersect_ray(q)
		if h.is_empty():
			return cand
		var d := origin.distance_to(h["position"])
		if d > best_clear:
			best_clear = d
			best_dir = cand
	return best_dir


func _turn_toward(target_dir: Vector3, turn_speed: float, delta: float) -> void:
	if target_dir.length_squared() < 0.0001:
		return
	var target_yaw := atan2(-target_dir.x, -target_dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))
