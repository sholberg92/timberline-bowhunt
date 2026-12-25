extends Node
## Centralized 2D & 3D audio playback with procedural AudioStreamWAV loading and safe fallback.

const SOUND_FILES: Dictionary = {
	"footstep_soft": "res://assets/audio/footstep_soft.wav",
	"footstep_walk": "res://assets/audio/footstep_walk.wav",
	"footstep_run": "res://assets/audio/footstep_run.wav",
	"twig_snap": "res://assets/audio/twig_snap.wav",
	"arrow_pull": "res://assets/audio/arrow_pull.wav",
	"arrow_nock": "res://assets/audio/arrow_nock.wav",
	"bow_creak": "res://assets/audio/bow_creak.wav",
	"bow_release": "res://assets/audio/bow_release.wav",
	"arrow_whoosh": "res://assets/audio/arrow_whoosh.wav",
	"arrow_hit_wood": "res://assets/audio/arrow_hit_wood.wav",
	"arrow_hit_flesh": "res://assets/audio/arrow_hit_flesh.wav",
	"arrow_hit_ground": "res://assets/audio/arrow_hit_ground.wav",
	"breath_in": "res://assets/audio/breath_in.wav",
	"breath_out": "res://assets/audio/breath_out.wav",
	"heartbeat": "res://assets/audio/heartbeat.wav",
	"deer_snort": "res://assets/audio/deer_snort.wav",
	"deer_hooves": "res://assets/audio/deer_hooves.wav",
	"ui_click": "res://assets/audio/ui_click.wav",
	"ui_hover": "res://assets/audio/ui_hover.wav",
	"forest_ambient": "res://assets/audio/forest_ambient.wav",
}

var _streams: Dictionary = {}
var _ambient_player: AudioStreamPlayer
var _heartbeat_player: AudioStreamPlayer
var _heartbeat_timer: float = 0.0
var _breath_active: bool = false
var _breath_stress: float = 0.0


func _ready() -> void:
	for key in SOUND_FILES.keys():
		var path: String = SOUND_FILES[key]
		if ResourceLoader.exists(path):
			_streams[key] = load(path)
	_ambient_player = AudioStreamPlayer.new()
	_ambient_player.name = "ForestAmbientPlayer"
	add_child(_ambient_player)

	_heartbeat_player = AudioStreamPlayer.new()
	_heartbeat_player.name = "HeartbeatPlayer"
	add_child(_heartbeat_player)


func _process(delta: float) -> void:
	if _breath_active and _breath_stress > 0.25:
		_heartbeat_timer -= delta
		if _heartbeat_timer <= 0.0:
			play_2d("heartbeat", lerpf(-16.0, -5.0, _breath_stress), lerpf(0.95, 1.15, _breath_stress))
			_heartbeat_timer = lerpf(0.95, 0.52, _breath_stress)
	else:
		_heartbeat_timer = 0.15


func start_ambient_forest() -> void:
	if _ambient_player.playing:
		return
	var stream: AudioStream = _streams.get("forest_ambient")
	if stream:
		if stream is AudioStreamWAV:
			(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
		_ambient_player.stream = stream
		_ambient_player.volume_db = -10.0
		_ambient_player.play()


func stop_ambient_forest() -> void:
	if _ambient_player and _ambient_player.playing:
		_ambient_player.stop()


func set_breath_loop(active: bool, stress: float = 0.0) -> void:
	_breath_active = active
	_breath_stress = clampf(stress, 0.0, 1.0)


func play_2d(sound_name: String, volume_db: float = 0.0, pitch_scale: float = 1.0) -> void:
	var stream: AudioStream = _streams.get(sound_name)
	if stream == null:
		return
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch_scale
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


func play_3d(sound_name: String, pos: Vector3, volume_db: float = 0.0, pitch_scale: float = 1.0, max_distance: float = 45.0) -> void:
	var stream: AudioStream = _streams.get(sound_name)
	if stream == null:
		return
	if get_tree() == null or get_tree().current_scene == null:
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch_scale
	p.max_distance = max_distance
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	get_tree().current_scene.add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()
