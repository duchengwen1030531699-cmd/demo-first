class_name TerrainCatalog
extends RefCounted

# Declarative surface physics & visual effect presets for the reusable
# Switchyard Terrain Engine. Add new surface types here and reference their
# key from any `assets/maps/*.terrain.json` zone entry.

const MATERIALS := {
	&"flat": {
		"label": "CONCRETE",
		"speed_scale": 1.0,
		"accel_scale": 1.0,
		"turn_scale": 1.0,
		"lateral_grip": 1.0,
		"sink": 0.0,
		"roughness": 0.0,
		"effect": &"",
	},
	&"grass": {
		"label": "GRASS",
		"speed_scale": 0.92,
		"accel_scale": 0.92,
		"turn_scale": 0.96,
		"lateral_grip": 0.95,
		"sink": 0.25,
		"roughness": 0.18,
		"effect": &"grass_rustle",
	},
	&"snow": {
		"label": "SNOW",
		"speed_scale": 0.70,
		"accel_scale": 0.62,
		"turn_scale": 0.78,
		"lateral_grip": 0.82,
		"sink": 0.95,
		"roughness": 0.22,
		"effect": &"snow_spray",
	},
	&"ice": {
		"label": "ICE",
		"speed_scale": 1.12,
		"accel_scale": 0.34,
		"turn_scale": 0.75,
		"lateral_grip": 0.14,
		"sink": 0.0,
		"roughness": 0.0,
		"effect": &"ice_skid",
	},
	&"slope": {
		"label": "SLOPE",
		"speed_scale": 0.96,
		"accel_scale": 0.90,
		"turn_scale": 0.92,
		"lateral_grip": 0.92,
		"sink": 0.0,
		"roughness": 0.14,
		"effect": &"",
	},
	&"rough": {
		"label": "ROUGH",
		"speed_scale": 0.86,
		"accel_scale": 0.85,
		"turn_scale": 0.90,
		"lateral_grip": 0.90,
		"sink": 0.0,
		"roughness": 1.0,
		"effect": &"",
	},
	&"crater": {
		"label": "CRATER",
		"speed_scale": 0.88,
		"accel_scale": 0.82,
		"turn_scale": 0.88,
		"lateral_grip": 0.90,
		"sink": 0.0,
		"roughness": 0.35,
		"effect": &"",
	},
	&"water": {
		"label": "WATER",
		"speed_scale": 0.76,
		"accel_scale": 0.72,
		"turn_scale": 0.82,
		"lateral_grip": 0.85,
		"sink": 0.0,
		"roughness": 0.0,
		"effect": &"water_ripple",
	},
}


static func get_material(id: StringName) -> Dictionary:
	if MATERIALS.has(id):
		return MATERIALS[id]
	return MATERIALS[&"flat"]
