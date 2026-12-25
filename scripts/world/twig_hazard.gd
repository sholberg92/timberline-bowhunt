class_name TwigHazard
extends Area3D
## Forest floor dry twig cluster hazard.
## Slow crouched movement only causes a faint rustle; normal walking, sprinting,
## or fast crouching snaps the twigs with a loud 42m acoustic alert to nearby deer.

const TWIG_MODEL_PATH := "res://assets/models/nature/twig_cluster.glb"
const TRIGGER_RADIUS: float = 0.75
const SNAP_RESET_SECONDS: float = 60.0

var _snapped: bool = false
var _reset_timer: float = 0.0
var _visual_root: Node3D
var _overlapping_player: Node3D = null
var _rustle_cooldown: float = 0.0


func _ready() -> void:
	collision_layer = 32 # Layer 6: TwigHazard
	collision_mask = 2   # Layer 2: Player
	monitoring = true
	monitorable = false

	_ensure_collision_shape()
	_build_visual()

	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)


func _ensure_collision_shape() -> void:
	for child in get_children():
		if child is CollisionShape3D:
			return
	var col := CollisionShape3D.new()
	col.name = "TriggerShape"
	var cyl := CylinderShape3D.new()
	cyl.radius = TRIGGER_RADIUS
	cyl.height = 0.65
	col.shape = cyl
	col.position = Vector3(0.0, 0.25, 0.0)
	add_child(col)


func _build_visual() -> void:
	_visual_root = Node3D.new()
	_visual_root.name = "TwigVisual"
	add_child(_visual_root)

	if ResourceLoader.exists(TWIG_MODEL_PATH):
		var scene: PackedScene = load(TWIG_MODEL_PATH) as PackedScene
		if scene:
			var inst := scene.instantiate()
			_visual_root.add_child(inst)
			return

	# Clean procedural fallback: cluster of pale dry weathered sticks visible against pine needles
	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color(0.56, 0.45, 0.31)
	bark_mat.roughness = 0.92

	var pale_mat := StandardMaterial3D.new()
	pale_mat.albedo_color = Color(0.68, 0.58, 0.42)
	pale_mat.roughness = 0.88

	var stick_specs := [
		{"pos": Vector3(-0.08, 0.035, 0.02), "rot": Vector3(0.06, 0.42, 1.48), "len": 0.68, "rad": 0.017, "pale": false},
		{"pos": Vector3(0.11, 0.042, -0.05), "rot": Vector3(-0.08, -0.78, 1.54), "len": 0.58, "rad": 0.014, "pale": true},
		{"pos": Vector3(0.02, 0.055, 0.09), "rot": Vector3(0.12, 1.28, 1.45), "len": 0.52, "rad": 0.013, "pale": false},
		{"pos": Vector3(-0.16, 0.028, -0.10), "rot": Vector3(-0.05, 2.05, 1.52), "len": 0.44, "rad": 0.011, "pale": true},
		{"pos": Vector3(0.14, 0.032, 0.14), "rot": Vector3(0.04, -1.65, 1.50), "len": 0.40, "rad": 0.010, "pale": false},
	]

	for i in range(stick_specs.size()):
		var spec: Dictionary = stick_specs[i]
		var cyl := CylinderMesh.new()
		cyl.top_radius = float(spec["rad"]) * 0.65
		cyl.bottom_radius = float(spec["rad"])
		cyl.height = float(spec["len"])
		cyl.radial_segments = 6

		var mi := MeshInstance3D.new()
		mi.name = "Stick_%d" % i
		mi.mesh = cyl
		mi.material_override = pale_mat if bool(spec["pale"]) else bark_mat
		mi.position = spec["pos"]
		mi.rotation = spec["rot"]
		_visual_root.add_child(mi)


func align_to_normal(normal: Vector3, yaw: float = 0.0) -> void:
	var up := normal.normalized()
	var ref_fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var right := up.cross(ref_fwd)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	else:
		right = right.normalized()
	var fwd := right.cross(up).normalized()
	global_transform.basis = Basis(right, up, fwd).orthonormalized()


func _physics_process(delta: float) -> void:
	if _rustle_cooldown > 0.0:
		_rustle_cooldown = maxf(0.0, _rustle_cooldown - delta)

	if _snapped:
		_reset_timer -= delta
		if _reset_timer <= 0.0:
			_reset_twig()
		return

	if _overlapping_player and is_instance_valid(_overlapping_player):
		_evaluate_player_step(_overlapping_player)


func _on_body_entered(body: Node3D) -> void:
	if not body.is_in_group("player"):
		return
	_overlapping_player = body
	if not _snapped:
		_evaluate_player_step(body)


func _on_body_exited(body: Node3D) -> void:
	if body == _overlapping_player:
		_overlapping_player = null


func _evaluate_player_step(player: Node3D) -> void:
	var speed: float = 0.0
	var is_crouched: bool = false
	var is_slow_walking: bool = false

	if player.has_method("get_movement_noise_profile"):
		var profile: Variant = player.call("get_movement_noise_profile")
		if profile is Dictionary:
			var d := profile as Dictionary
			speed = float(d.get("speed", 0.0))
			is_crouched = bool(d.get("crouched", d.get("is_crouched", d.get("is_crouching", false))))
			is_slow_walking = bool(d.get("is_slow_walk", d.get("slow_walk", d.get("is_slow_walking", d.get("slow", speed < 1.35)))))
			if speed <= 0.001 and player is CharacterBody3D:
				speed = (player as CharacterBody3D).velocity.length()
	elif player is CharacterBody3D:
		var vel := (player as CharacterBody3D).velocity
		speed = Vector2(vel.x, vel.z).length()
		var crouch_prop: Variant = player.get("is_crouching")
		if crouch_prop == null:
			crouch_prop = player.get("crouching")
		if crouch_prop != null:
			is_crouched = bool(crouch_prop)
		is_slow_walking = speed < 1.35

	# Standing nearly motionless on the twig does not trigger it
	if speed < 0.14:
		return

	# Crouched AND slow-walking (< 1.35 m/s): quiet rustle only, does NOT snap
	if is_crouched and speed < 1.35 and (is_slow_walking or speed < 1.35):
		if _rustle_cooldown <= 0.0:
			_rustle_cooldown = 1.25
			NoiseBus.emit_noise(global_position, 6.0, 0.22, "crouch_rustle")
			AudioManager.play_3d("footstep_soft", global_position, -7.5, randf_range(0.94, 1.08), 14.0)
			_play_rustle_wiggle()
		return

	# Normal walk, sprint, or fast crouch (>= 1.35 m/s): SNAP!
	_snap_twig()


func _snap_twig() -> void:
	_snapped = true
	_reset_timer = SNAP_RESET_SECONDS

	AudioManager.play_3d("twig_snap", global_position, 2.5, randf_range(0.92, 1.12), 55.0)
	NoiseBus.emit_noise(global_position, 42.0, 0.98, "twig_snap")

	_animate_snap_burst()
	_spawn_wood_splinters()


func _play_rustle_wiggle() -> void:
	if not _visual_root:
		return
	var tw := create_tween()
	tw.tween_property(_visual_root, "rotation:z", 0.06, 0.07)
	tw.tween_property(_visual_root, "rotation:z", -0.04, 0.09)
	tw.tween_property(_visual_root, "rotation:z", 0.0, 0.1)


func _animate_snap_burst() -> void:
	if not _visual_root:
		return
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_visual_root, "position:y", 0.12, 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(_visual_root, "scale", Vector3(1.18, 0.55, 1.18), 0.12)
	tw.tween_property(_visual_root, "rotation:x", 0.28, 0.10)
	tw.chain().tween_property(_visual_root, "position:y", -0.02, 0.16).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)


func _spawn_wood_splinters() -> void:
	var splinter_mat := StandardMaterial3D.new()
	splinter_mat.albedo_color = Color(0.76, 0.64, 0.44)
	splinter_mat.roughness = 0.85

	for i in range(3):
		var splinter := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.024, 0.014, randf_range(0.10, 0.16))
		splinter.mesh = box
		splinter.material_override = splinter_mat
		add_child(splinter)
		splinter.position = Vector3(randf_range(-0.12, 0.12), 0.06, randf_range(-0.12, 0.12))

		var angle := float(i) * TAU / 3.0 + randf_range(-0.4, 0.4)
		var out_dist := randf_range(0.32, 0.65)
		var apex := splinter.position + Vector3(cos(angle) * out_dist * 0.5, randf_range(0.28, 0.48), sin(angle) * out_dist * 0.5)
		var land := Vector3(cos(angle) * out_dist, 0.015, sin(angle) * out_dist)
		var spin := Vector3(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0), randf_range(-8.0, 8.0))

		var tw := create_tween()
		tw.set_parallel(true)
		tw.tween_property(splinter, "position", apex, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(splinter, "rotation", spin * 0.45, 0.16)
		tw.chain().set_parallel(true)
		tw.tween_property(splinter, "position", land, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_property(splinter, "rotation", spin, 0.22)
		tw.chain().tween_interval(1.2)
		tw.chain().tween_property(splinter, "scale", Vector3.ZERO, 0.25)
		tw.chain().tween_callback(splinter.queue_free)


func _reset_twig() -> void:
	_snapped = false
	if _visual_root:
		_visual_root.position = Vector3.ZERO
		_visual_root.rotation = Vector3.ZERO
		_visual_root.scale = Vector3.ONE
