class_name ArrowProjectile
extends Node3D
## Ballistic arrow projectile with gravity, aerodynamic drag, wind drift,
## continuous raycast sweep (prioritizing DeerVitals), realistic embedding,
## and a fading aerodynamic trail ribbon.

signal hit_confirmed(result: Dictionary)

const ARROW_MODEL_PATH := "res://assets/models/hunter/arrow.glb"
const ARROW_LENGTH := 0.78
const GRAVITY := 9.81
const DRAG_COEFF := 0.08
const WIND_DRIFT_COEFF := 0.35
const EMBED_PENETRATION := 0.14
const CLEANUP_DELAY := 45.0
const MAX_TRAIL_POINTS := 16
const TRAIL_HALF_WIDTH := 0.011

## Collision layers: Layer 1 (World=1), Layer 3 (DeerBody=4), Layer 4 (DeerVitals=8)
const HIT_MASK := 1 | 4 | 8
const VITALS_MASK := 8

## Optional RIDs to exclude from raycasts (e.g. shooter CharacterBody3D).
var exclude_rids: Array[RID] = []

## Damage multiplier from the equipped bow (e.g., 1.0 recurve, 1.35 longbow, 1.18 compound).
var damage_mult: float = 1.0

var _velocity: Vector3 = Vector3.ZERO
var _wind_vec: Vector3 = Vector3.ZERO
var _shooter_origin: Vector3 = Vector3.ZERO
var _is_flying: bool = false
var _has_hit: bool = false
var _prev_tip_pos: Vector3 = Vector3.ZERO
var _flight_time: float = 0.0
var _cleanup_timer: float = CLEANUP_DELAY

var _visual_root: Node3D
var _trail_mesh_instance: MeshInstance3D
var _trail_mesh: ImmediateMesh
var _trail_points: Array[Vector3] = []
var _trail_fade: float = 1.0
var _trail_active: bool = false


func _ready() -> void:
	_visual_root = get_node_or_null("VisualRoot") as Node3D
	if _visual_root == null:
		_visual_root = Node3D.new()
		_visual_root.name = "VisualRoot"
		add_child(_visual_root)
	if _visual_root.get_child_count() == 0:
		_build_arrow_visual(_visual_root)
	_setup_trail()


func launch(start_transform: Transform3D, initial_velocity: Vector3, shooter_origin: Vector3, wind_vec: Vector3 = Vector3.ZERO) -> void:
	global_transform = start_transform
	_velocity = initial_velocity
	_shooter_origin = shooter_origin
	_wind_vec = wind_vec
	_is_flying = true
	_has_hit = false
	_flight_time = 0.0
	_cleanup_timer = CLEANUP_DELAY

	if _velocity.length_squared() > 0.001:
		_safe_look_at(global_position + _velocity.normalized())

	_prev_tip_pos = _get_tip_world_pos()
	_trail_points.clear()
	_trail_points.append(global_position)
	_trail_fade = 1.0
	_trail_active = true


func _physics_process(delta: float) -> void:
	if _is_flying:
		_step_flight(delta)
	else:
		_step_embedded(delta)


func _step_flight(delta: float) -> void:
	_flight_time += delta
	if _flight_time > 14.0:
		queue_free()
		return

	# Gravity + aerodynamic drag + gentle lateral wind drift
	_velocity.y -= GRAVITY * delta
	var rel_vel := _velocity - _wind_vec
	_velocity -= rel_vel * (DRAG_COEFF * delta)
	_velocity += Vector3(_wind_vec.x, 0.0, _wind_vec.z) * (WIND_DRIFT_COEFF * delta)

	var next_pos := global_position + _velocity * delta
	var flight_dir := _velocity.normalized() if _velocity.length_squared() > 0.0001 else -global_transform.basis.z
	var next_tip_pos := next_pos + flight_dir * ARROW_LENGTH

	var space_state := get_world_3d().direct_space_state
	if space_state != null:
		var query := PhysicsRayQueryParameters3D.create(_prev_tip_pos, next_tip_pos, HIT_MASK)
		query.collide_with_areas = true
		query.collide_with_bodies = true
		query.hit_from_inside = false
		if not exclude_rids.is_empty():
			query.exclude = exclude_rids

		var hit := space_state.intersect_ray(query)
		if not hit.is_empty():
			_handle_impact(hit, flight_dir, space_state)
			return

	global_position = next_pos
	_safe_look_at(global_position + flight_dir)
	_prev_tip_pos = _get_tip_world_pos()
	_update_trail(global_position)


func _handle_impact(hit: Dictionary, flight_dir: Vector3, space_state: PhysicsDirectSpaceState3D) -> void:
	_is_flying = false
	_has_hit = true
	_cleanup_timer = CLEANUP_DELAY

	var hit_pos: Vector3 = hit.get("position", _prev_tip_pos)
	var collider: Object = hit.get("collider", null)
	var deer_root: Node = _find_deer_root(collider)
	var is_vital := _is_vital_collider(collider)

	# If we struck a deer's outer body (Layer 3), cast a short penetration ray on Layer 4
	# (DeerVitals) along the arrow's line of travel so heart/lung shots register reliably.
	if deer_root != null and not is_vital and space_state != null:
		var vital_query := PhysicsRayQueryParameters3D.create(
			_prev_tip_pos,
			hit_pos + flight_dir * 0.48,
			VITALS_MASK
		)
		vital_query.collide_with_areas = true
		vital_query.collide_with_bodies = false
		vital_query.hit_from_inside = true
		if not exclude_rids.is_empty():
			vital_query.exclude = exclude_rids
		var vital_hit := space_state.intersect_ray(vital_query)
		if not vital_hit.is_empty():
			var vital_collider: Object = vital_hit.get("collider", null)
			if _find_deer_root(vital_collider) == deer_root:
				is_vital = true

	# Embed arrow cleanly at impact point
	var impact_speed := _velocity.length()
	var embed_depth := EMBED_PENETRATION + clampf(impact_speed / 120.0, 0.0, 0.10)
	global_position = hit_pos - flight_dir * (ARROW_LENGTH - embed_depth)
	_safe_look_at(global_position + flight_dir)
	_update_trail(global_position)

	if deer_root != null:
		var speed_t := clampf((impact_speed - 26.0) / (68.0 - 26.0), 0.0, 1.0)
		var base_damage := lerpf(60.0, 100.0, speed_t) if is_vital else lerpf(24.0, 42.0, speed_t)
		var damage := base_damage * damage_mult
		var deer_res: Variant = deer_root.call("receive_arrow_hit", damage, is_vital, hit_pos, _shooter_origin)

		var result: Dictionary = {
			"hit": true,
			"is_vital": is_vital,
			"damage": damage,
			"distance": _shooter_origin.distance_to(hit_pos),
			"hit_pos": hit_pos,
			"impact_speed": impact_speed,
			"deer": deer_root,
		}
		if deer_res is Dictionary:
			for k in (deer_res as Dictionary).keys():
				result[k] = deer_res[k]

		AudioManager.play_3d("arrow_hit_flesh", hit_pos, -1.0, randf_range(0.94, 1.06), 38.0)
		NoiseBus.emit_noise(hit_pos, 11.0, 0.28, "arrow_impact")

		# Reparent cleanly to the moving deer so the arrow remains embedded
		var attach_node: Node3D = null
		if collider is Node3D and not (collider is Area3D):
			attach_node = collider as Node3D
		elif deer_root is Node3D:
			attach_node = deer_root as Node3D
		if attach_node != null and is_instance_valid(attach_node) and attach_node.is_inside_tree():
			reparent(attach_node, true)

		hit_confirmed.emit(result)
	else:
		var is_wood := _is_wood_collider(collider)
		var sound_name := "arrow_hit_wood" if is_wood else "arrow_hit_ground"
		AudioManager.play_3d(sound_name, hit_pos, -2.5, randf_range(0.92, 1.08), 36.0)
		NoiseBus.emit_noise(hit_pos, 15.0, 0.34, "arrow_impact")


func _step_embedded(delta: float) -> void:
	if _trail_active:
		_trail_fade = maxf(0.0, _trail_fade - delta * 3.2)
		_rebuild_trail_mesh()
		if _trail_fade <= 0.0:
			_trail_active = false
			if is_instance_valid(_trail_mesh_instance):
				_trail_mesh_instance.queue_free()
				_trail_mesh_instance = null

	if _has_hit:
		_cleanup_timer -= delta
		if _cleanup_timer <= 0.0:
			queue_free()


func _get_tip_world_pos() -> Vector3:
	return global_transform * Vector3(0.0, 0.0, -ARROW_LENGTH)


func _safe_look_at(target: Vector3) -> void:
	var dir := target - global_position
	if dir.length_squared() < 0.000001:
		return
	dir = dir.normalized()
	var up := Vector3.UP
	if absf(dir.dot(up)) > 0.992:
		up = Vector3.RIGHT if absf(dir.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	look_at(target, up)


func _find_deer_root(obj: Object) -> Node:
	if not (obj is Node):
		return null
	var cur: Node = obj as Node
	while cur != null:
		if cur.has_method("receive_arrow_hit"):
			return cur
		cur = cur.get_parent()
	return null


func _is_vital_collider(obj: Object) -> bool:
	if obj == null:
		return false
	if obj is CollisionObject3D:
		if ((obj as CollisionObject3D).collision_layer & VITALS_MASK) != 0:
			return true
	if obj is Node:
		var n := obj as Node
		if n.is_in_group("deer_vitals"):
			return true
		var lower := n.name.to_lower()
		if lower.contains("vital") or lower.contains("heart") or lower.contains("lung"):
			return true
	return false


func _is_wood_collider(obj: Object) -> bool:
	if not (obj is Node):
		return false
	var cur: Node = obj as Node
	for _i in range(4):
		if cur == null:
			break
		if cur.is_in_group("wood") or cur.is_in_group("tree") or cur.is_in_group("trees"):
			return true
		var lower := cur.name.to_lower()
		if lower.contains("tree") or lower.contains("trunk") or lower.contains("wood") or lower.contains("log") or lower.contains("pine") or lower.contains("spruce") or lower.contains("birch") or lower.contains("stump"):
			return true
		cur = cur.get_parent()
	return false


func _setup_trail() -> void:
	_trail_mesh = ImmediateMesh.new()
	_trail_mesh_instance = MeshInstance3D.new()
	_trail_mesh_instance.name = "FlightTrail"
	_trail_mesh_instance.mesh = _trail_mesh
	_trail_mesh_instance.top_level = true
	_trail_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.95, 0.96, 0.92, 0.45)
	_trail_mesh_instance.material_override = mat
	add_child(_trail_mesh_instance)


func _update_trail(world_pos: Vector3) -> void:
	if not _trail_active or not is_instance_valid(_trail_mesh_instance):
		return
	if _trail_points.is_empty() or _trail_points[_trail_points.size() - 1].distance_squared_to(world_pos) > 0.015:
		_trail_points.append(world_pos)
		if _trail_points.size() > MAX_TRAIL_POINTS:
			_trail_points.remove_at(0)
	_rebuild_trail_mesh()


func _rebuild_trail_mesh() -> void:
	if _trail_mesh == null:
		return
	_trail_mesh.clear_surfaces()
	var count := _trail_points.size()
	if count < 2 or _trail_fade <= 0.001:
		return

	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	var cam_pos := cam.global_position if cam != null else _trail_points[count - 1] + Vector3.UP

	_trail_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in range(count):
		var t := float(i) / float(count - 1)
		var p := _trail_points[i]
		var tangent: Vector3
		if i == 0:
			tangent = (_trail_points[1] - p).normalized()
		elif i == count - 1:
			tangent = (p - _trail_points[i - 1]).normalized()
		else:
			tangent = (_trail_points[i + 1] - _trail_points[i - 1]).normalized()

		var to_cam := (cam_pos - p).normalized()
		var side := tangent.cross(to_cam)
		if side.length_squared() < 0.0001:
			side = Vector3.UP
		else:
			side = side.normalized()

		var half_w := TRAIL_HALF_WIDTH * sin(t * PI)
		var alpha := t * t * 0.42 * _trail_fade
		var col := Color(0.96, 0.95, 0.88, alpha)

		_trail_mesh.surface_set_color(col)
		_trail_mesh.surface_add_vertex(p + side * half_w)
		_trail_mesh.surface_set_color(col)
		_trail_mesh.surface_add_vertex(p - side * half_w)
	_trail_mesh.surface_end()


static func create_arrow_visual() -> Node3D:
	var holder := Node3D.new()
	holder.name = "ArrowVisual"
	_build_arrow_visual(holder)
	return holder


static func _build_arrow_visual(parent: Node3D) -> void:
	if ResourceLoader.exists(ARROW_MODEL_PATH):
		var packed := ResourceLoader.load(ARROW_MODEL_PATH) as PackedScene
		if packed != null:
			var inst := packed.instantiate()
			parent.add_child(inst)
			return

	# Clean procedural fallback: 0.78m cedar shaft, steel broadhead, nock & 3 fletching vanes
	# Origin (0,0,0) at nock, pointing forward along -Z.
	var shaft_mat := StandardMaterial3D.new()
	shaft_mat.albedo_color = Color(0.56, 0.36, 0.20)
	shaft_mat.roughness = 0.65

	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.62, 0.65, 0.68)
	steel_mat.metallic = 0.88
	steel_mat.roughness = 0.28

	var fletch_red := StandardMaterial3D.new()
	fletch_red.albedo_color = Color(0.74, 0.16, 0.14)
	fletch_red.roughness = 0.85
	fletch_red.cull_mode = BaseMaterial3D.CULL_DISABLED

	var fletch_cream := StandardMaterial3D.new()
	fletch_cream.albedo_color = Color(0.92, 0.88, 0.78)
	fletch_cream.roughness = 0.85
	fletch_cream.cull_mode = BaseMaterial3D.CULL_DISABLED

	var nock_mat := StandardMaterial3D.new()
	nock_mat.albedo_color = Color(0.90, 0.42, 0.12)
	nock_mat.roughness = 0.4

	# Cedar shaft
	var shaft := MeshInstance3D.new()
	var shaft_cyl := CylinderMesh.new()
	shaft_cyl.top_radius = 0.0044
	shaft_cyl.bottom_radius = 0.0044
	shaft_cyl.height = 0.72
	shaft_cyl.radial_segments = 8
	shaft.mesh = shaft_cyl
	shaft.material_override = shaft_mat
	shaft.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	shaft.position = Vector3(0.0, 0.0, -0.37)
	parent.add_child(shaft)

	# Nock cap at z = 0
	var nock := MeshInstance3D.new()
	var nock_cyl := CylinderMesh.new()
	nock_cyl.top_radius = 0.0048
	nock_cyl.bottom_radius = 0.0038
	nock_cyl.height = 0.022
	nock_cyl.radial_segments = 8
	nock.mesh = nock_cyl
	nock.material_override = nock_mat
	nock.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	nock.position = Vector3(0.0, 0.0, -0.011)
	parent.add_child(nock)

	# Broadhead cone + 3 razor blades at z = -0.73..-0.78
	var tip := MeshInstance3D.new()
	var tip_cone := CylinderMesh.new()
	tip_cone.top_radius = 0.0005
	tip_cone.bottom_radius = 0.0068
	tip_cone.height = 0.052
	tip_cone.radial_segments = 6
	tip.mesh = tip_cone
	tip.material_override = steel_mat
	tip.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	tip.position = Vector3(0.0, 0.0, -0.754)
	parent.add_child(tip)

	for b in range(3):
		var blade := MeshInstance3D.new()
		var b_mesh := BoxMesh.new()
		b_mesh.size = Vector3(0.0014, 0.018, 0.044)
		blade.mesh = b_mesh
		blade.material_override = steel_mat
		var pivot := Node3D.new()
		pivot.rotation_degrees = Vector3(0.0, 0.0, float(b) * 120.0)
		blade.position = Vector3(0.0, 0.008, -0.748)
		pivot.add_child(blade)
		parent.add_child(pivot)

	# 3 turkey feather fletching vanes near z = -0.04..-0.14
	for f in range(3):
		var vane := MeshInstance3D.new()
		var v_mesh := BoxMesh.new()
		v_mesh.size = Vector3(0.0015, 0.017, 0.095)
		vane.mesh = v_mesh
		vane.material_override = fletch_cream if f == 0 else fletch_red
		var pivot := Node3D.new()
		pivot.rotation_degrees = Vector3(0.0, 0.0, float(f) * 120.0)
		vane.position = Vector3(0.0, 0.011, -0.092)
		pivot.add_child(vane)
		parent.add_child(pivot)
