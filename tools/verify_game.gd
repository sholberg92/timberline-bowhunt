extends SceneTree
## Comprehensive automated integration test for Timberline: Bowhunt (Godot 4.8).

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		printerr("[FAIL] ", msg)
	else:
		print("[PASS] ", msg)


func _initialize() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	print("=== Timberline: Bowhunt Automated Integration Verification ===")

	# 1. Verify Autoloads & Settings
	var gs := root.get_node_or_null("GameSettings")
	var nb := root.get_node_or_null("NoiseBus")
	var am := root.get_node_or_null("AudioManager")
	var sl := root.get_node_or_null("SceneLoader")
	_assert(gs != null and nb != null and am != null and sl != null, "All 4 autoloads present")

	# Test Graphics presets
	gs.apply_preset("Low")
	_assert(is_equal_approx(float(gs.graphics["foliage_density"]), 0.35), "Graphics Low preset updates foliage_density")
	gs.apply_preset("High")
	_assert(is_equal_approx(float(gs.graphics["foliage_density"]), 1.0), "Graphics High preset restores foliage_density")

	# Test Controls remapping & reset
	var orig_label: String = gs.get_action_key_label("toggle_camera")
	var test_ev := InputEventKey.new()
	test_ev.physical_keycode = KEY_B
	gs.rebind_action("toggle_camera", test_ev)
	_assert(gs.get_action_key_label("toggle_camera") == "B", "Controls remapping updates InputMap action (toggle_camera -> B)")
	gs.reset_controls_to_default()
	_assert(gs.get_action_key_label("toggle_camera") == orig_label, "Controls reset restores original binding (%s)" % orig_label)

	# 2. Verify Main Menu & Loading Screen instantiation
	var mm_scene: PackedScene = load("res://scenes/main_menu.tscn")
	_assert(mm_scene != null, "main_menu.tscn loads")
	var mm := mm_scene.instantiate()
	root.add_child(mm)
	await process_frame
	await process_frame
	mm.queue_free()
	await process_frame

	# 3. Verify Forest Level + Player + Deer + Twigs + HUD + PauseMenu
	var fl_scene: PackedScene = load("res://scenes/forest_level.tscn")
	_assert(fl_scene != null, "forest_level.tscn loads")
	var fl := fl_scene.instantiate()
	root.add_child(fl)
	for _i in range(4):
		await physics_frame

	var players := get_nodes_in_group("player")
	var deer_list := get_nodes_in_group("deer")
	_assert(players.size() == 1, "ForestLevel spawned 1 Player")
	_assert(deer_list.size() >= 6, "ForestLevel spawned deer herd (%d deer)" % deer_list.size())

	var player: Node = players[0]
	var bow: Node = player.get_node_or_null("BowController")
	var anim: Node = player.get_node_or_null("HunterAnimator")
	_assert(bow != null and anim != null, "Player has BowController and HunterAnimator")

	# Verify real GLB skeletons loaded (not fallback)
	var archer_skel := _find_skeleton(player, "ArcherRig")
	var bow_skel := _find_skeleton(player, "BowRig")
	var deer_skel := _find_skeleton(deer_list[0], "DeerRig")
	_assert(archer_skel != null and archer_skel.get_bone_count() == 20, "archer_human.glb 20-bone Skeleton3D loaded")
	_assert(bow_skel != null and bow_skel.get_bone_count() == 7, "recurve_bow.glb 7-bone Skeleton3D loaded")
	_assert(deer_skel != null and deer_skel.get_bone_count() == 20, "Deer 20-bone Skeleton3D loaded")

	# 4. Verify 1P <-> 3P camera switching & head mesh shadow-only mode
	var hud0: Dictionary = player.get_hud_state()
	_assert(hud0.has("bow_state") and hud0.has("draw_ratio") and hud0.has("breath_ratio") and hud0.has("is_first_person"), "Player get_hud_state() exposes all HUD contract keys")
	var init_fp: bool = bool(hud0["is_first_person"])
	if player.has_method("set_first_person"):
		player.set_first_person(not init_fp)
	else:
		player.is_first_person = not init_fp
	await process_frame
	await process_frame
	var hud1: Dictionary = player.get_hud_state()
	_assert(bool(hud1["is_first_person"]) == (not init_fp), "1P/3P camera mode toggles cleanly")
	if player.has_method("set_first_person"):
		player.set_first_person(false)
	else:
		player.is_first_person = false
	await process_frame

	# 5. Verify full Bow State Machine: IDLE -> REACH_QUIVER -> PULL_ARROW -> NOCK_ARROW -> DRAWING -> HOLDING -> RELEASING
	var start_arrows: int = int(player.get_hud_state().get("arrows_in_quiver", 0))
	var fired_arrows: Array = []
	bow.arrow_fired.connect(func(arr, spd): fired_arrows.append([arr, spd]))

	# Simulate holding draw_bow
	Input.action_press("draw_bow")
	var seen_states: Dictionary = {}
	for _step in range(130): # ~2.16 seconds at 60Hz
		await physics_frame
		var st: String = str(player.get_hud_state().get("bow_state", ""))
		seen_states[st] = true
		if st == "HOLDING":
			break
	print("   Observed bow draw states: ", seen_states.keys())
	_assert(seen_states.has("REACH_QUIVER") and seen_states.has("PULL_ARROW") and seen_states.has("NOCK_ARROW"), "Bow executes REACH_QUIVER -> PULL_ARROW -> NOCK_ARROW sequence")
	_assert(seen_states.has("DRAWING") and seen_states.has("HOLDING"), "Bow reaches DRAWING and HOLDING (full draw)")
	var post_pull_arrows: int = int(player.get_hud_state().get("arrows_in_quiver", 0))
	_assert(post_pull_arrows == start_arrows - 1, "Quiver arrow count decremented (%d -> %d)" % [start_arrows, post_pull_arrows])

	# Test Hold Breath while at full draw!
	var breath_before: float = float(player.get_hud_state().get("breath_ratio", 1.0))
	Input.action_press("hold_breath")
	for _b in range(30):
		await physics_frame
	var hud_breath: Dictionary = player.get_hud_state()
	_assert(bool(hud_breath.get("is_holding_breath", false)), "Hold breath activates while holding bow draw")
	_assert(float(hud_breath.get("breath_ratio", 1.0)) < breath_before, "Hold breath drains lung capacity smoothly")
	Input.action_release("hold_breath")

	# Release bow -> arrow fires!
	Input.action_release("draw_bow")
	for _r in range(25):
		await physics_frame
	_assert(fired_arrows.size() == 1, "Releasing full draw fires an ArrowProjectile (speed=%.1f m/s)" % (fired_arrows[0][1] if fired_arrows.size() > 0 else 0.0))

	# Test Let-Down (cancel_draw): press R to nock, press LMB to draw, press Q to let down cleanly
	Input.action_press("nock_arrow")
	await physics_frame
	Input.action_release("nock_arrow")
	for _n in range(60):
		await physics_frame
		if str(player.get_hud_state().get("bow_state", "")) == "READY_NOCKED":
			break
	_assert(str(player.get_hud_state().get("bow_state", "")) == "READY_NOCKED", "Manual nock_arrow (R) brings bow to READY_NOCKED")
	Input.action_press("draw_bow")
	for _d in range(25):
		await physics_frame
	Input.action_press("cancel_draw")
	await physics_frame
	Input.action_release("cancel_draw")
	Input.action_release("draw_bow")
	for _ld in range(35):
		await physics_frame
		if str(player.get_hud_state().get("bow_state", "")) == "READY_NOCKED":
			break
	_assert(str(player.get_hud_state().get("bow_state", "")) == "READY_NOCKED", "cancel_draw (Q) lets bow down back to READY_NOCKED without firing")
	_assert(fired_arrows.size() == 1, "Let-down does not fire an arrow")

	# 6. Verify Acoustic NoiseBus -> Deer Alert & Flee Response
	var test_deer: Node = deer_list[0]
	var deer_pos: Vector3 = test_deer.global_position
	# Emit twig snap 14m away from the deer!
	nb.emit_noise(deer_pos + Vector3(14.0, 0.0, 0.0), 42.0, 0.98, "twig_snap")
	for _d2 in range(10):
		await physics_frame
	var alerted_state := str(test_deer.get_state_name()) if test_deer.has_method("get_state_name") else str(test_deer.state)
	print("   Deer state after twig snap 14m away: ", alerted_state)
	_assert(alerted_state != "GRAZING" and alerted_state != "WANDERING", "Deer reacts naturally to nearby twig_snap noise (state=%s)" % alerted_state)

	# 7. Verify Vital Hit on Deer
	var hit_res: Dictionary = test_deer.receive_arrow_hit(65.0, true, deer_pos + Vector3(0, 0.9, 0), deer_pos + Vector3(0, 1.5, 35.0))
	_assert(bool(hit_res.get("is_vital", false)) and bool(hit_res.get("downed", false)), "Vital arrow hit cleanly downs deer (distance=%.1fm)" % float(hit_res.get("distance", 0.0)))

	# Clean up
	fl.queue_free()
	await process_frame
	await process_frame

	print("==============================================================")
	if _failures.is_empty():
		print("ALL INTEGRATION CHECKS PASSED!")
		quit(0)
	else:
		printerr("INTEGRATION CHECKS FAILED (%d failures):" % _failures.size())
		for f in _failures:
			printerr("  - ", f)
		quit(1)


func _find_skeleton(node: Node, hint: String) -> Skeleton3D:
	if node is Skeleton3D:
		if hint.is_empty() or node.name.contains(hint) or (node.get_parent() and node.get_parent().name.contains(hint)):
			return node as Skeleton3D
	for c in node.get_children():
		var found := _find_skeleton(c, hint)
		if found:
			return found
	return null
