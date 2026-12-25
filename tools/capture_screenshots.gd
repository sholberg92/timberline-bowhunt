extends SceneTree
## Renders real Forward+ visual verification screenshots of Timberline: Bowhunt.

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
	# 1. Main Menu
	var mm := (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	root.add_child(mm)
	for _i in range(12):
		await process_frame
	await _save_shot("shot_1_main_menu.png")
	mm.queue_free()
	await process_frame

	# 2. Forest Level -> 3rd Person Hunter drawing bow
	var fl := (load("res://scenes/forest_level.tscn") as PackedScene).instantiate()
	root.add_child(fl)
	for _i in range(15):
		await physics_frame

	var player: Node = get_nodes_in_group("player")[0]
	var deer_list := get_nodes_in_group("deer")

	# Draw bow to full draw!
	Input.action_press("aim_focus")
	Input.action_press("draw_bow")
	for _s in range(115):
		await physics_frame
		if str(player.get_hud_state().get("bow_state", "")) == "HOLDING":
			break
	for _f in range(8):
		await process_frame
	await _save_shot("shot_2_third_person_draw.png")

	# 3. Switch to 1st Person + Hold Breath at full draw!
	if player.has_method("set_first_person"):
		player.set_first_person(true)
	else:
		player.is_first_person = true
	Input.action_press("hold_breath")
	for _f in range(20):
		await physics_frame
	await _save_shot("shot_3_first_person_aim.png")

	Input.action_release("hold_breath")
	Input.action_release("draw_bow")
	Input.action_release("aim_focus")

	# 4. Scenic close-up of a Stag & Doe deer in the wooded meadow
	var stag: Node3D = null
	for d in deer_list:
		if d.get("is_stag") == true:
			stag = d as Node3D
			break
	if stag == null and deer_list.size() > 0:
		stag = deer_list[0] as Node3D

	if stag != null:
		var showcase_cam := Camera3D.new()
		showcase_cam.fov = 52.0
		fl.add_child(showcase_cam)
		var pos := stag.global_position + Vector3(4.2, 2.0, 5.2)
		showcase_cam.global_position = pos
		showcase_cam.look_at(stag.global_position + Vector3(0.0, 1.05, 0.0), Vector3.UP)
		showcase_cam.current = true
		# Hide HUD for pure scenic shot
		var hud := fl.get_node_or_null("HuntHUD")
		if hud:
			hud.visible = false
		for _f in range(10):
			await process_frame
		await _save_shot("shot_4_deer_meadow.png")

		# 5. Also capture a 3/4 portrait of the Hunter at full draw so we can inspect the human, quiver, and flexing bow up close!
		if player.has_method("set_first_person"):
			player.set_first_person(false)
		else:
			player.is_first_person = false
		Input.action_press("draw_bow")
		for _s2 in range(115):
			await physics_frame
			if str(player.get_hud_state().get("bow_state", "")) == "HOLDING":
				break
		var p_pos: Vector3 = (player as Node3D).global_position
		var p_fwd: Vector3 = -(player as Node3D).global_transform.basis.z
		var p_right: Vector3 = (player as Node3D).global_transform.basis.x
		showcase_cam.global_position = p_pos + p_fwd * 2.1 + p_right * 1.45 + Vector3(0, 1.48, 0)
		showcase_cam.look_at(p_pos + Vector3(0, 1.28, 0), Vector3.UP)
		for _f in range(8):
			await process_frame
		await _save_shot("shot_5_hunter_closeup.png")
		Input.action_release("draw_bow")

	fl.queue_free()
	await process_frame
	print("All screenshots captured successfully!")
	quit(0)
