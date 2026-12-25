class_name BowCatalog
extends RefCounted
## Central catalog of selectable hunting bows displayed in the hunting lodge & usable by the player.

const BOW_ORDER: Array[String] = ["recurve", "longbow", "compound"]

const BOWS: Dictionary = {
	"recurve": {
		"id": "recurve",
		"display_name": "Timberline Recurve",
		"short_name": "Recurve",
		"tagline": "Balanced laminated walnut hunter",
		"model_path": "res://assets/models/hunter/recurve_bow.glb",
		"draw_time": 0.72,
		"min_speed": 28.0,
		"max_speed": 68.0,
		"max_pull_dist": 0.54,
		"hold_fatigue_start": 4.8,
		"hold_max_time": 10.0,
		"sway_mult": 1.0,
		"damage_mult": 1.0,
		"has_sight_pin": true,
		"limb_flex_scale": 1.0,
		"power_rating": 0.72,
		"speed_rating": 0.86,
		"stability_rating": 0.78,
	},
	"longbow": {
		"id": "longbow",
		"display_name": "Ashwood War Longbow",
		"short_name": "Longbow",
		"tagline": "Heavy traditional draw, flat flight",
		"model_path": "res://assets/models/hunter/longbow.glb",
		"draw_time": 0.96,
		"min_speed": 32.0,
		"max_speed": 84.0,
		"max_pull_dist": 0.58,
		"hold_fatigue_start": 3.4,
		"hold_max_time": 7.5,
		"sway_mult": 1.18,
		"damage_mult": 1.35,
		"has_sight_pin": false,
		"limb_flex_scale": 1.18,
		"power_rating": 0.98,
		"speed_rating": 0.58,
		"stability_rating": 0.62,
	},
	"compound": {
		"id": "compound",
		"display_name": "Apex Hunting Compound",
		"short_name": "Compound",
		"tagline": "75% let-off cams, surgical hold",
		"model_path": "res://assets/models/hunter/compound_bow.glb",
		"draw_time": 0.80,
		"min_speed": 34.0,
		"max_speed": 79.0,
		"max_pull_dist": 0.52,
		"hold_fatigue_start": 10.5,
		"hold_max_time": 18.0,
		"sway_mult": 0.64,
		"damage_mult": 1.18,
		"has_sight_pin": true,
		"limb_flex_scale": 0.68,
		"power_rating": 0.88,
		"speed_rating": 0.76,
		"stability_rating": 0.96,
	},
}


static func get_bow(bow_id: String) -> Dictionary:
	if BOWS.has(bow_id):
		return BOWS[bow_id]
	return BOWS["recurve"]


static func get_stats_dict(bow_id: String) -> Dictionary:
	var b := get_bow(bow_id)
	return {
		"Power": float(b["power_rating"]),
		"Draw": float(b["speed_rating"]),
		"Steady": float(b["stability_rating"]),
	}
