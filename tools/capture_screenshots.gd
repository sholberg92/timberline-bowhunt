extends SceneTree
## Renders Forward+ visual verification screenshots of Timberline: Bowhunt v2
## (Refined Minimalist UI, 2-Bone IK Archery, Hunting Lodge, Wall Bow Rack, Sleep Cycle).

const OUT_DIR := "C:/Users/sholberg/.gemini/antigravity/brain/8a4de6aa-0d12-4467-90c4-7a49789bcd6e/scratch"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	call_deferred("_capture_all")


func _save_shot(filename: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img:
		var path := OUT_DIR + "/" + filename
		img.save_png(path)
		print("Saved screenshot: ", path)


func _capture_all() -> void:
	# 1. Refined Main Menu
	var mm := (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	root.add_child(mm)
	for _i in range(18):
		await process_frame
	await _save_shot("v2_1_main_menu.png")
	mm.queue_free()
	await process_frame

	# 2. Forest Level -> Trailhead looking toward Hunting Lodge + Meadow + Minimalist HUD
	var fl := (load("res://scenes/forest_level.tscn") as PackedScene).instantiate()
	root.add_child(fl)
	for _i in range(16):
		await physics_frame

	var player: Node3D = get_nodes_in_group("player")[0] as Node3D
	var lodge: Node3D = fl.get_node_or_null("HuntingLodge") as Node3D
	var hud: Node = fl.get_node_or_null("HuntHUD")

	# Turn player slightly right to frame both Hunting Lodge & sunlit meadow
	player.set("_yaw", deg_to_rad(-28.0))
	player.rotation.y = deg_to_rad(-28.0)
	for _i in range(10):
		await physics_frame
	await _save_shot("v2_2_lodge_exterior_hud.png")

	# 3. Inside Hunting Lodge looking at Wall Bow Rack + Hearth + Bed with [E] Equip prompt!
	if lodge != null:
		# Place player inside lodge looking toward the left bow-rack wall + hearth
		var interior_pos := lodge.to_global(Vector3(-1.35, 0.38, -0.35))
		player.global_position = interior_pos
		if player.has_method("set_first_person"):
			player.set_first_person(true)
		# Face the bow rack on left interior wall (-X in lodge local)
		var rack_world := lodge.to_global(Vector3(-3.76, 1.82, -0.10))
		var to_rack := (rack_world - (interior_pos + Vector3(0.0, 1.64, 0.0)))
		var yaw_to_rack := atan2(-to_rack.x, -to_rack.z)
		player.set("_yaw", yaw_to_rack)
		player.rotation.y = yaw_to_rack
		player.set("_pitch", -0.05)
		for _i in range(14):
			await physics_frame
		await _save_shot("v2_3_lodge_bowrack_prompt.png")

		# Also capture wide architectural interior shot (Hearth + Antlers + Bed + Bow Rack!)
		var interior_cam := Camera3D.new()
		interior_cam.fov = 68.0
		fl.add_child(interior_cam)
		interior_cam.global_position = lodge.to_global(Vector3(0.15, 2.25, -2.95))
		interior_cam.look_at(lodge.to_global(Vector3(-0.35, 1.45, 1.45)), Vector3.UP)
		interior_cam.current = true
		if hud:
			hud.visible = false
		for _i in range(10):
			await process_frame
		await _save_shot("v2_4_lodge_interior_wide.png")
		interior_cam.queue_free()
		if hud:
			hud.visible = true

	# 4. First-Person Aiming with Apex Hunting Compound Bow + Hold Breath Curved Reticle Arcs!
	player.global_position = Vector3(3.5, fl.terrain_builder.get_height_at(3.5, 46.0) + 0.12, 46.0)
	player.set("_yaw", deg_to_rad(12.0))
	player.rotation.y = deg_to_rad(12.0)
	player.set("_pitch", -0.05)
	if player.has_method("equip_bow"):
		player.equip_bow("compound")
	if player.has_method("set_first_person"):
		player.set_first_person(true)
	Input.action_press("aim_focus")
	Input.action_press("draw_bow")
	for _s in range(120):
		await physics_frame
		if str(player.get_hud_state().get("bow_state", "")) == "HOLDING":
			break
	Input.action_press("hold_breath")
	for _f in range(18):
		await physics_frame
	await _save_shot("v2_5_first_person_compound.png")
	Input.action_release("hold_breath")

	# 5. Close-up 3/4 portrait of Hunter at full draw verifying 2-Bone IK (Hand.R locked to string nock at cheek!)
	if player.has_method("equip_bow"):
		player.equip_bow("recurve")
	if player.has_method("set_first_person"):
		player.set_first_person(false)
	Input.action_release("draw_bow")
	await physics_frame
	Input.action_press("draw_bow")
	for _s2 in range(120):
		await physics_frame
		if str(player.get_hud_state().get("bow_state", "")) == "HOLDING":
			break
	var portrait_cam := Camera3D.new()
	portrait_cam.fov = 48.0
	fl.add_child(portrait_cam)
	var p_fwd := -player.global_transform.basis.z
	var p_right := player.global_transform.basis.x
	portrait_cam.global_position = player.global_position + p_fwd * 1.95 + p_right * 1.35 + Vector3(0.0, 1.50, 0.0)
	portrait_cam.look_at(player.global_position + Vector3(0.0, 1.36, 0.0), Vector3.UP)
	portrait_cam.current = true
	if hud:
		hud.visible = false
	for _f in range(10):
		await process_frame
	await _save_shot("v2_6_hunter_2bone_ik_draw.png")
	Input.action_release("draw_bow")
	Input.action_release("aim_focus")

	# 6. Sleep twice -> Dawn Mist lighting over lush meadow grass & Deer herd!
	if fl.has_method("_apply_sleep_advance"):
		fl._apply_sleep_advance() # Golden Hour -> Twilight Dusk
		fl._apply_sleep_advance() # Twilight Dusk -> Dawn Mist
	for _f in range(12):
		await physics_frame
	var deer_list := get_nodes_in_group("deer")
	var stag: Node3D = null
	for d in deer_list:
		if d.get("is_stag") == true:
			stag = d as Node3D
			break
	if stag == null and deer_list.size() > 0:
		stag = deer_list[0] as Node3D
	if stag != null:
		portrait_cam.global_position = stag.global_position + Vector3(4.8, 1.95, 5.4)
		portrait_cam.look_at(stag.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
		for _f in range(10):
			await process_frame
		await _save_shot("v2_7_dawn_mist_deer_meadow.png")

	portrait_cam.queue_free()
	fl.queue_free()
	await process_frame
	print("All v2 screenshots captured successfully!")
	quit(0)
