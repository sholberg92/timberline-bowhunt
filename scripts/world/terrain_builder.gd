class_name TerrainBuilder
extends RefCounted
## Deterministic wooded valley terrain generator for Timberline: Bowhunt.
## Builds a 260m x 260m heightmap with a sunlit central meadow, winding creek bed,
## dirt hunter trail, forested perimeter ridges, custom biome shader, and collision.

const WORLD_SIZE: float = 260.0
const HALF_SIZE: float = 130.0
const GRID_RES: int = 130

const MEADOW_CENTER := Vector2(0.0, -25.0)
const MEADOW_RADIUS_X: float = 34.0
const MEADOW_RADIUS_Z: float = 27.0

const LODGE_CENTER := Vector2(12.0, 52.0)
const LODGE_TERRACE_FLAT_RADIUS: float = 8.5
const LODGE_TERRACE_BLEND_RADIUS: float = 16.0

var _macro_noise: FastNoiseLite
var _detail_noise: FastNoiseLite
var _ridge_noise: FastNoiseLite
var _lodge_terrace_y: float = 0.0


func _init() -> void:
	_macro_noise = FastNoiseLite.new()
	_macro_noise.seed = 14827
	_macro_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_macro_noise.frequency = 0.011
	_macro_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_macro_noise.fractal_octaves = 4
	_macro_noise.fractal_gain = 0.48

	_detail_noise = FastNoiseLite.new()
	_detail_noise.seed = 50291
	_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail_noise.frequency = 0.045
	_detail_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_detail_noise.fractal_octaves = 3
	_detail_noise.fractal_gain = 0.45

	_ridge_noise = FastNoiseLite.new()
	_ridge_noise.seed = 90311
	_ridge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridge_noise.frequency = 0.018
	_ridge_noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridge_noise.fractal_octaves = 3

	_lodge_terrace_y = _get_raw_valley_height(LODGE_CENTER.x, LODGE_CENTER.y)


func get_creek_z_at_x(x: float) -> float:
	return -34.0 + sin(x * 0.032) * 14.0 + cos(x * 0.017 + 0.8) * 6.5


func get_creek_slope_at_x(x: float) -> float:
	return 0.032 * 14.0 * cos(x * 0.032) - 0.017 * 6.5 * sin(x * 0.017 + 0.8)


func get_creek_distance(x: float, z: float) -> float:
	var cz := get_creek_z_at_x(x)
	var slope := get_creek_slope_at_x(x)
	return absf(z - cz) / sqrt(1.0 + slope * slope)


func get_trail_x_at_z(z: float) -> float:
	var dz := z - 48.0
	return sin(dz * 0.065) * 4.5 + sin(dz * 0.14) * 1.4


func get_lodge_distance(x: float, z: float) -> float:
	return Vector2(x, z).distance_to(LODGE_CENTER)


func get_lodge_terrace_height() -> float:
	return _lodge_terrace_y


func _segment_distance_2d(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.0001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)


func get_lodge_spur_distance(x: float, z: float) -> float:
	# Smooth dirt footpath branching from the main hunting trail past the trailhead
	# overlook (3.5, 46.0) right up to the lodge front porch steps (~9.64, 46.16)
	var p := Vector2(x, z)
	var p0 := Vector2(get_trail_x_at_z(45.5), 45.5)
	var p1 := Vector2(4.2, 45.8)
	var p2 := Vector2(9.64, 46.16)
	var d01 := _segment_distance_2d(p, p0, p1)
	var d12 := _segment_distance_2d(p, p1, p2)
	return minf(d01, d12)


func get_trail_distance(x: float, z: float) -> float:
	var main_dist := 999.0
	if z >= -26.0 and z <= 60.0:
		var tx := get_trail_x_at_z(z)
		var dz := z - 48.0
		var slope := 0.065 * 4.5 * cos(dz * 0.065) + 0.14 * 1.4 * cos(dz * 0.14)
		var perp := absf(x - tx) / sqrt(1.0 + slope * slope)
		# Soft fade at north & south ends of the trail
		var end_fade := 0.0
		if z < -20.0:
			end_fade = (-20.0 - z) * 0.7
		elif z > 54.0:
			end_fade = (z - 54.0) * 0.7
		main_dist = perp + end_fade

	var spur_dist := get_lodge_spur_distance(x, z)
	return minf(main_dist, spur_dist)


func get_meadow_weight(x: float, z: float) -> float:
	var dx := (x - MEADOW_CENTER.x) / MEADOW_RADIUS_X
	var dz := (z - MEADOW_CENTER.y) / MEADOW_RADIUS_Z
	var warp := _detail_noise.get_noise_2d(x * 0.5, z * 0.5) * 0.22
	var dist := sqrt(dx * dx + dz * dz) + warp
	return clampf(1.0 - smoothstep(0.68, 1.12, dist), 0.0, 1.0)


func is_in_creek(x: float, z: float) -> bool:
	return get_creek_distance(x, z) < 3.4


func is_on_trail(x: float, z: float) -> bool:
	return get_trail_distance(x, z) < 2.0


func is_in_meadow(x: float, z: float) -> bool:
	return get_meadow_weight(x, z) > 0.45 and not is_in_creek(x, z)


func _get_raw_valley_height(x: float, z: float) -> float:
	# Gentle rolling base relief
	var macro := _macro_noise.get_noise_2d(x, z) * 3.4
	var detail := _detail_noise.get_noise_2d(x, z) * 0.65

	# Flatten central meadow gently so deer herds and sightlines shine
	var meadow_w := get_meadow_weight(x, z)
	var base := lerpf(macro + detail + 0.9, macro * 0.24 + detail * 0.28 + 0.35, meadow_w)

	# Trailhead overlook ridge around player spawn (0, 48) giving a gentle elevated vista north
	var spawn_dist := Vector2(x * 0.75, z - 50.0).length()
	var overlook := (1.0 - smoothstep(8.0, 38.0, spawn_dist)) * 3.6
	base += overlook

	# Forested perimeter mountains enclosing the valley (+10..+24m ridges)
	var valley_pos := Vector2(x, z + 6.0)
	var radial := valley_pos.length()
	var edge_t := smoothstep(56.0, 126.0, radial)
	var ridge_mod := 0.68 + 0.52 * clampf((_ridge_noise.get_noise_2d(x, z) + 0.5), 0.0, 1.2)
	var perimeter_height := pow(edge_t, 1.65) * 21.5 * ridge_mod

	# Carve gentle creek valley notch through perimeter hills so water flows cleanly
	var creek_d := get_creek_distance(x, z)
	var creek_valley_factor := smoothstep(6.0, 26.0, creek_d)
	perimeter_height *= lerpf(0.24, 1.0, creek_valley_factor)

	return base + perimeter_height


func _get_base_valley_height(x: float, z: float) -> float:
	var h := _get_raw_valley_height(x, z)

	# Carve a level terrace centered at (12.0, 52.0) for the Hunting Lodge
	var lodge_d := get_lodge_distance(x, z)
	if lodge_d < LODGE_TERRACE_BLEND_RADIUS:
		var terrace_w := 1.0 - smoothstep(LODGE_TERRACE_FLAT_RADIUS, LODGE_TERRACE_BLEND_RADIUS, lodge_d)
		h = lerpf(h, _lodge_terrace_y, terrace_w)

	return h


func get_creek_water_y_at_x(x: float) -> float:
	var cz := get_creek_z_at_x(x)
	var base_y := _get_base_valley_height(x, cz)
	return base_y - 0.56


func get_height_at(x: float, z: float) -> float:
	var h := _get_base_valley_height(x, z)

	# Carve winding creek bed (-1.15m below surrounding terrain)
	var creek_d := get_creek_distance(x, z)
	if creek_d < 7.2:
		var bank_t := 1.0 - smoothstep(1.6, 6.8, creek_d)
		var bed_dip := bank_t * bank_t * 1.18
		h -= bed_dip

	# Subtle worn depression along the dirt hunter trail (suppressed on lodge terrace so steps stay flush)
	var trail_d := get_trail_distance(x, z)
	if trail_d < 3.2:
		var trail_t := 1.0 - smoothstep(0.6, 2.8, trail_d)
		var terrace_guard := smoothstep(7.2, 10.5, get_lodge_distance(x, z))
		h -= trail_t * 0.09 * terrace_guard

	return h


func get_normal_at(x: float, z: float) -> Vector3:
	const EPS: float = 0.35
	var h_l := get_height_at(x - EPS, z)
	var h_r := get_height_at(x + EPS, z)
	var h_d := get_height_at(x, z - EPS)
	var h_u := get_height_at(x, z + EPS)
	return Vector3(h_l - h_r, 2.0 * EPS, h_d - h_u).normalized()


func _compute_biome_color(x: float, z: float, normal: Vector3) -> Color:
	# R = dirt trail / creekbank, G = sunlit meadow grass, B = rocky steep slope, A = pine needle forest floor
	var creek_d := get_creek_distance(x, z)
	var trail_d := get_trail_distance(x, z)
	var meadow_w := get_meadow_weight(x, z)
	var lodge_d := get_lodge_distance(x, z)

	var lodge_yard_w := (1.0 - smoothstep(5.4, 8.6, lodge_d)) * 0.72
	var dirt_w := maxf(
		maxf(
			1.0 - smoothstep(1.2, 2.6, trail_d),
			1.0 - smoothstep(2.4, 5.4, creek_d)
		),
		lodge_yard_w
	)
	var rock_w := smoothstep(0.18, 0.48, 1.0 - clampf(normal.y, 0.0, 1.0))
	var grass_w := meadow_w * (1.0 - dirt_w * 0.85) * (1.0 - rock_w * 0.7)
	var forest_w := clampf(1.0 - maxf(grass_w, maxf(dirt_w, rock_w)), 0.0, 1.0)

	# Blend forest floor slightly into meadow perimeter for organic transition
	var total := dirt_w + grass_w + rock_w + forest_w
	if total <= 0.0001:
		return Color(0.0, 0.0, 0.0, 1.0)
	return Color(
		clampf(dirt_w / total, 0.0, 1.0),
		clampf(grass_w / total, 0.0, 1.0),
		clampf(rock_w / total, 0.0, 1.0),
		clampf(forest_w / total, 0.0, 1.0)
	)


func build_terrain_node() -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "ForestTerrain"
	body.collision_layer = 1
	body.collision_mask = 0

	var verts_per_side := GRID_RES + 1
	var step := WORLD_SIZE / float(GRID_RES)
	var vert_count := verts_per_side * verts_per_side

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	vertices.resize(vert_count)
	normals.resize(vert_count)
	uvs.resize(vert_count)
	colors.resize(vert_count)

	for iz in range(verts_per_side):
		var z := -HALF_SIZE + float(iz) * step
		for ix in range(verts_per_side):
			var x := -HALF_SIZE + float(ix) * step
			var idx := iz * verts_per_side + ix
			var y := get_height_at(x, z)
			var n := get_normal_at(x, z)
			vertices[idx] = Vector3(x, y, z)
			normals[idx] = n
			uvs[idx] = Vector2(float(ix) / float(GRID_RES), float(iz) / float(GRID_RES))
			colors[idx] = _compute_biome_color(x, z, n)

	var indices := PackedInt32Array()
	var quad_count := GRID_RES * GRID_RES
	indices.resize(quad_count * 6)
	var tri_faces := PackedVector3Array()
	tri_faces.resize(quad_count * 6)

	var ptr := 0
	for iz in range(GRID_RES):
		for ix in range(GRID_RES):
			var i00 := iz * verts_per_side + ix
			var i10 := i00 + 1
			var i01 := i00 + verts_per_side
			var i11 := i01 + 1

			# Counter-clockwise / Godot front-face winding (+Y up)
			indices[ptr] = i00
			indices[ptr + 1] = i10
			indices[ptr + 2] = i11
			indices[ptr + 3] = i00
			indices[ptr + 4] = i11
			indices[ptr + 5] = i01

			tri_faces[ptr] = vertices[i00]
			tri_faces[ptr + 1] = vertices[i10]
			tri_faces[ptr + 2] = vertices[i11]
			tri_faces[ptr + 3] = vertices[i00]
			tri_faces[ptr + 4] = vertices[i11]
			tri_faces[ptr + 5] = vertices[i01]
			ptr += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _create_terrain_material())

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "TerrainMesh"
	mesh_instance.mesh = mesh
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body.add_child(mesh_instance)

	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(tri_faces)
	var col := CollisionShape3D.new()
	col.name = "TerrainCollision"
	col.shape = shape
	body.add_child(col)

	return body


func build_creek_water_node() -> MeshInstance3D:
	var segs := 140
	var half_width := 4.35
	var x_start := -HALF_SIZE + 2.0
	var x_end := HALF_SIZE - 2.0

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	for i in range(segs + 1):
		var t := float(i) / float(segs)
		var x := lerpf(x_start, x_end, t)
		var cz := get_creek_z_at_x(x)
		var slope := get_creek_slope_at_x(x)
		var tangent := Vector2(1.0, slope).normalized()
		var perp := Vector2(-tangent.y, tangent.x)
		var wy := get_creek_water_y_at_x(x)

		var p_left := Vector3(x + perp.x * half_width, wy, cz + perp.y * half_width)
		var p_right := Vector3(x - perp.x * half_width, wy, cz - perp.y * half_width)
		verts.append(p_left)
		verts.append(p_right)
		norms.append(Vector3.UP)
		norms.append(Vector3.UP)
		uvs.append(Vector2(t * 28.0, 0.0))
		uvs.append(Vector2(t * 28.0, 1.0))

	for i in range(segs):
		var b := i * 2
		indices.append(b)
		indices.append(b + 2)
		indices.append(b + 1)
		indices.append(b + 1)
		indices.append(b + 2)
		indices.append(b + 3)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var water_mesh := ArrayMesh.new()
	water_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	water_mesh.surface_set_material(0, _create_water_material())

	var mi := MeshInstance3D.new()
	mi.name = "CreekWater"
	mi.mesh = water_mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _create_terrain_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

varying vec3 v_world_pos;
varying vec3 v_world_norm;
varying vec4 v_biome;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.05 + vec2(11.3, 7.1);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_norm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_biome = COLOR;
}

void fragment() {
	vec2 wp = v_world_pos.xz;
	float macro = fbm(wp * 0.055);
	float mid = fbm(wp * 0.34);
	float micro = vnoise(wp * 2.6);
	float grit = vnoise(wp * 9.5);

	// 1. Pine needle & woodland moss floor (A)
	vec3 pine_needle = mix(vec3(0.19, 0.14, 0.09), vec3(0.28, 0.21, 0.12), mid);
	vec3 forest_moss = mix(vec3(0.14, 0.21, 0.10), vec3(0.22, 0.28, 0.13), micro);
	float moss_mask = smoothstep(0.46, 0.72, macro * 0.7 + mid * 0.3);
	vec3 forest_col = mix(pine_needle, forest_moss, moss_mask * 0.68);
	forest_col *= 0.84 + 0.28 * grit;

	// 2. Sunlit meadow grass (G) - golden-olive wild grass, zero plastic green
	vec3 meadow_deep = vec3(0.20, 0.27, 0.11);
	vec3 meadow_warm = vec3(0.36, 0.37, 0.16);
	vec3 meadow_dry = vec3(0.42, 0.36, 0.20);
	vec3 meadow_col = mix(meadow_deep, meadow_warm, smoothstep(0.25, 0.78, macro * 0.6 + mid * 0.4));
	meadow_col = mix(meadow_col, meadow_dry, smoothstep(0.62, 0.88, micro) * 0.42);
	meadow_col *= 0.88 + 0.24 * grit;

	// 3. Dirt hunter trail & creekbank pebbles (R)
	vec3 soil_dark = vec3(0.22, 0.16, 0.11);
	vec3 soil_light = vec3(0.35, 0.27, 0.18);
	vec3 pebble_col = vec3(0.32, 0.31, 0.28);
	vec3 dirt_col = mix(soil_dark, soil_light, mid * 0.75 + micro * 0.25);
	float pebble_mask = smoothstep(0.66, 0.84, grit * 0.65 + micro * 0.35);
	dirt_col = mix(dirt_col, pebble_col, pebble_mask * 0.45);

	// Dampen creekbed & creekbanks when depressed low
	float creek_z = -34.0 + sin(wp.x * 0.032) * 14.0 + cos(wp.x * 0.017 + 0.8) * 6.5;
	float creek_dist = abs(wp.y - creek_z);
	float wet_mask = (1.0 - smoothstep(2.2, 5.2, creek_dist)) * v_biome.r;
	dirt_col = mix(dirt_col, dirt_col * 0.56, wet_mask * 0.75);

	// 4. Rocky steep slope (B)
	vec3 rock_base = mix(vec3(0.27, 0.27, 0.25), vec3(0.41, 0.39, 0.35), mid);
	vec3 rock_crevice = vec3(0.16, 0.17, 0.15);
	vec3 rock_col = mix(rock_crevice, rock_base, smoothstep(0.22, 0.72, micro * 0.6 + grit * 0.4));
	rock_col = mix(rock_col, forest_moss * 0.85, smoothstep(0.55, 0.85, v_world_norm.y) * 0.35);

	// Weighted biome blend sharpened slightly by noise for organic seams
	vec4 w = v_biome;
	w.r = max(0.0, w.r + (mid - 0.5) * 0.14);
	w.g = max(0.0, w.g + (macro - 0.5) * 0.16);
	w.b = max(0.0, w.b + (micro - 0.5) * 0.15);
	w.a = max(0.0, w.a + (0.5 - mid) * 0.14);
	float wsum = max(0.0001, w.r + w.g + w.b + w.a);
	w /= wsum;

	vec3 albedo = dirt_col * w.r + meadow_col * w.g + rock_col * w.b + forest_col * w.a;

	// Natural roughness variation per biome + wet creek stones
	float r_forest = mix(0.88, 0.96, grit);
	float r_meadow = mix(0.82, 0.93, micro);
	float r_dirt = mix(mix(0.84, 0.94, grit), 0.38, wet_mask);
	float r_rock = mix(0.76, 0.90, micro);
	float rough = r_dirt * w.r + r_meadow * w.g + r_rock * w.b + r_forest * w.a;

	// Subtle procedural micro-normal relief for golden-hour raking light
	float h0 = vnoise(wp * 3.8) * 0.65 + vnoise(wp * 11.0) * 0.35;
	float hx = vnoise((wp + vec2(0.08, 0.0)) * 3.8) * 0.65 + vnoise((wp + vec2(0.08, 0.0)) * 11.0) * 0.35;
	float hz = vnoise((wp + vec2(0.0, 0.08)) * 3.8) * 0.65 + vnoise((wp + vec2(0.0, 0.08)) * 11.0) * 0.35;
	vec3 bump_n = normalize(vec3((h0 - hx) * 1.15, 1.0, (h0 - hz) * 1.15));
	NORMAL_MAP = bump_n * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = mix(0.32, 0.68, w.b + w.r * 0.4);

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.30, 0.98);
	SPECULAR = mix(0.24, 0.55, wet_mask);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	return mat


func _create_water_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

void fragment() {
	vec2 flow_uv1 = UV * vec2(2.6, 4.0) + vec2(-TIME * 0.42, TIME * 0.06);
	vec2 flow_uv2 = UV * vec2(4.8, 6.2) + vec2(-TIME * 0.72, -TIME * 0.11);
	float r1 = vnoise(flow_uv1);
	float r2 = vnoise(flow_uv2);
	float ripple = (r1 + r2) * 0.5;

	float edge_fade = sin(clamp(UV.y, 0.0, 1.0) * 3.14159265);
	float foam = smoothstep(0.68, 0.88, ripple) * (1.0 - edge_fade) * 0.55;

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	vec3 shallow_col = vec3(0.14, 0.24, 0.21);
	vec3 sky_reflect = vec3(0.76, 0.68, 0.54);
	vec3 col = mix(shallow_col, sky_reflect, fresnel * 0.65);
	col = mix(col, vec3(0.88, 0.90, 0.86), foam);

	vec3 n_map = normalize(vec3((r1 - 0.5) * 0.32, 1.0, (r2 - 0.5) * 0.32));
	NORMAL_MAP = n_map * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.55;

	ALBEDO = col;
	ROUGHNESS = mix(0.09, 0.26, foam);
	SPECULAR = 0.78;
	ALPHA = clamp(edge_fade * 0.74 + fresnel * 0.18 + foam * 0.2, 0.0, 0.88);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	return mat
