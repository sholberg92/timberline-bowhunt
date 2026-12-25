extends Node
## Global acoustic propagation bus connecting player movement, twigs, bow shots, and deer hearing.

signal noise_emitted(origin: Vector3, radius: float, intensity: float, source_type: String)

var current_player_noise_level: float = 0.0
var last_noise_label: String = ""
var _label_timer: float = 0.0


func _process(delta: float) -> void:
	current_player_noise_level = maxf(0.0, current_player_noise_level - delta * 0.65)
	if _label_timer > 0.0:
		_label_timer -= delta
		if _label_timer <= 0.0:
			last_noise_label = ""


func emit_noise(origin: Vector3, radius: float, intensity: float, source_type: String = "footstep") -> void:
	var clamped_intensity := clampf(intensity, 0.0, 1.0)
	if source_type != "deer_alarm":
		current_player_noise_level = maxf(current_player_noise_level, clamped_intensity)
		match source_type:
			"twig_snap":
				last_noise_label = "TWIG SNAP!"
				_label_timer = 1.8
			"sprint":
				last_noise_label = "Heavy Footsteps"
				_label_timer = 0.9
			"walk":
				last_noise_label = "Footsteps"
				_label_timer = 0.6
			"bow_twang":
				last_noise_label = "Bowstring Twang"
				_label_timer = 0.9
			"crouch_rustle":
				last_noise_label = "Faint Rustle"
				_label_timer = 0.5
	noise_emitted.emit(origin, radius, clamped_intensity, source_type)
