extends Node
## Asynchronous threaded scene loader that routes transitions through loading_screen.tscn.

const LOADING_SCREEN_PATH := "res://scenes/loading_screen.tscn"

var target_scene_path: String = ""
var is_loading: bool = false


func load_scene(scene_path: String) -> void:
	if is_loading:
		return
	target_scene_path = scene_path
	is_loading = true
	get_tree().paused = false
	if ResourceLoader.exists(LOADING_SCREEN_PATH):
		get_tree().change_scene_to_file(LOADING_SCREEN_PATH)
	else:
		is_loading = false
		get_tree().change_scene_to_file(scene_path)
