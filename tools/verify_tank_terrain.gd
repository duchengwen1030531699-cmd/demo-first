extends SceneTree

const RangeScene = preload("res://scripts/tank_range.gd")
const Terrain = preload("res://scripts/terrain_field.gd")

const STEP := 1.0 / 60.0

var scene: RangeScene
var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	change_scene_to_file("res://tank_range.tscn")
	await scene_changed
	scene = current_scene as RangeScene
	scene.set_physics_process(false)
	await physics_frame

	var tank := scene.tank
	var terrain := scene.terrain

	# 1. Flat dry ground at START must remain exactly level with no water effects.
	var start_sample := terrain.sample_tank(RangeScene.START, tank.hull.yaw)
	_check(absf(float(start_sample["elevation"])) < 0.01, "START ground is flat")
	_check(absf(float(start_sample["pitch"])) < 0.01, "START pitch is zero")
	_check(absf(float(start_sample["roll"])) < 0.01, "START roll is zero")
	_check(float(start_sample["water_depth"]) == 0.0, "START is dry")
	_check(not scene.water_zone.has_visible_reflection_for(tank), "Reflection hidden far from pond")

	# 2. Bumpy / pothole zone produces measurable vibration / rocking while moving.
	var max_bump_motion := 0.0
	var max_bump_pitch := 0.0
	tank.hull.yaw = tank.yaw_for(Vector2.RIGHT)
	for tick in range(90):
		var t := float(tick) / 89.0
		var world_pos := Vector2(lerpf(-55.0, -18.0, t), 13.0)
		tank.position = scene._project(world_pos)
		tank.velocity = Vector2(46.0, 0.0)
		tank.apply_terrain(terrain.sample_tank(world_pos, tank.hull.yaw), STEP)
		tank.step_visuals(STEP)
		max_bump_motion = maxf(max_bump_motion, tank.body_visual.position.length())
		max_bump_pitch = maxf(max_bump_pitch, absf(tank.hull.terrain_pitch))
	_check(max_bump_motion > 0.05 or max_bump_pitch > 0.02,
		"Bumpy pothole zone triggers suspension shake (motion=%.3f, pitch=%.3f)" % [max_bump_motion, max_bump_pitch])

	# 3. Large crater: negative pitch going down, sunken floor, positive pitch climbing out,
	#    and lateral roll when straddling the crater rim.
	scene._reset_range()
	var min_pitch := 0.0
	var max_pitch := 0.0
	var min_elev := 0.0
	var uphill_speed_scale := 1.0
	tank.hull.yaw = tank.yaw_for(Vector2(1.0, 0.5))
	for tick in range(120):
		var t := float(tick) / 119.0
		var world_pos := Vector2(lerpf(-6.0, 46.0, t), 2.0)
		tank.position = scene._project(world_pos)
		tank.velocity = Vector2(40.0, 0.0)
		tank.apply_terrain(terrain.sample_tank(world_pos, tank.hull.yaw), STEP)
		tank.step_visuals(STEP)
		min_pitch = minf(min_pitch, tank.terrain_pitch)
		max_pitch = maxf(max_pitch, tank.terrain_pitch)
		min_elev = minf(min_elev, tank.terrain_elevation)
		if world_pos.x > 26.0 and world_pos.x < 36.0:
			uphill_speed_scale = minf(uphill_speed_scale, tank.terrain_speed_scale)
	_check(min_pitch < -0.05, "Tank pitches nose-down descending crater (min=%.3f)" % min_pitch)
	_check(max_pitch > 0.05, "Tank pitches nose-up climbing crater (max=%.3f)" % max_pitch)
	_check(min_elev < -5.0, "Tank sinks into crater floor (min_elev=%.2f)" % min_elev)
	_check(uphill_speed_scale < 0.96, "Uphill slope slows tank speed (scale=%.2f)" % uphill_speed_scale)

	# Side-slope roll check along crater rim.
	var rim_sample := terrain.sample_tank(Terrain.CRATER_CENTER + Vector2(0.0, 12.5), tank.yaw_for(Vector2(1.0, 0.5)))
	_check(absf(float(rim_sample["roll"])) > 0.04,
		"Straddling crater edge produces chassis roll (roll=%.3f)" % float(rim_sample["roll"]))

	# 4. Water basin: wading flag, ripples, entry splash, and visible reflection.
	scene._reset_range()
	tank.position = scene._project(Terrain.WATER_CENTER)
	tank.velocity = Vector2(36.0, 0.0)
	var ripple_count_before := scene.water_zone.ripples.get_child_count()
	var splash_seen := false
	for tick in range(25):
		tank.apply_terrain(terrain.sample_tank(scene._world_at(tank.position), tank.hull.yaw), STEP)
		tank.step_visuals(STEP)
		scene.water_zone.sync_reflections(scene._world_at)
		if scene.effect_nodes.get_node_or_null("WaterSplash") != null:
			splash_seen = true
	_check(tank.in_water and tank.water_depth > 0.3, "Tank registers wading depth in water basin")
	_check(scene.water_zone.has_visible_reflection_for(tank), "Water reflection activates inside pond")
	_check(scene.water_zone.ripples.get_child_count() > ripple_count_before, "Water ripples spawn inside clip mask")
	_check(splash_seen, "Water entry splash spawns from PixelFX atlas")

	# 5. Reset clears all terrain state, ripples, and reflection visibility.
	scene._reset_range()
	_check(not tank.in_water and tank.terrain_elevation == 0.0 and tank.terrain_pitch == 0.0 and tank.terrain_roll == 0.0,
		"Reset clears tank terrain state")
	_check(not scene.water_zone.has_visible_reflection_for(tank), "Reset hides pond reflection")

	print("Terrain verification: %d failure(s)" % failures.size())
	quit(1 if not failures.is_empty() else 0)


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures.append(label)
		printerr("FAIL: %s" % label)
	else:
		print("PASS: %s" % label)
