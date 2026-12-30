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

	# 1. Flat dry ground at START must remain level with camera at rest.
	var start_sample := terrain.sample_tank(RangeScene.START, tank.hull.yaw)
	_check(start_sample["surface"] == &"flat", "START surface is flat concrete")
	_check(absf(float(start_sample["elevation"])) < 0.01, "START ground is flat")
	_check(absf(float(start_sample["pitch"])) < 0.01, "START pitch is zero")
	_check(absf(float(start_sample["roll"])) < 0.01, "START roll is zero")
	_check(float(start_sample["water_depth"]) == 0.0, "START is dry")
	_check(scene.camera_pan == Vector2.ZERO, "Camera pan stays zero inside central deadzone")
	_check(not scene.water_zone.has_visible_reflection_for(tank), "Reflection hidden far from pond")

	# 2. Bumpy / pothole zone produces measurable vibration / rocking while moving.
	var max_bump_motion := 0.0
	var max_bump_pitch := 0.0
	tank.hull.yaw = tank.yaw_for(Vector2.RIGHT)
	for tick in range(90):
		var t := float(tick) / 89.0
		var world_pos := Vector2(lerpf(-55.0, -18.0, t), 11.0)
		tank.position = scene._project(world_pos)
		tank.velocity = Vector2(46.0, 0.0)
		tank.apply_terrain(terrain.sample_tank(world_pos, tank.hull.yaw), STEP)
		tank.step_visuals(STEP)
		max_bump_motion = maxf(max_bump_motion, tank.body_visual.position.length())
		max_bump_pitch = maxf(max_bump_pitch, absf(tank.hull.terrain_pitch))
	_check(max_bump_motion > 0.05 or max_bump_pitch > 0.02,
		"Bumpy pothole zone triggers suspension shake (motion=%.3f, pitch=%.3f)" % [max_bump_motion, max_bump_pitch])

	# 3. Large crater: negative pitch down, sunken floor, positive pitch up, side roll.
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

	var rim_sample := terrain.sample_tank(Terrain.CRATER_CENTER + Vector2(0.0, 12.5), tank.yaw_for(Vector2(1.0, 0.5)))
	_check(absf(float(rim_sample["roll"])) > 0.04,
		"Straddling crater edge produces chassis roll (roll=%.3f)" % float(rim_sample["roll"]))

	# 4. Water basin: wading, ripples, splash, reflection.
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

	# 5. Grass meadow: surface tag, moderate drag, leaf rustle FX.
	scene._reset_range()
	tank.position = scene._project(Terrain.GRASS_TEST_POS)
	tank.velocity = Vector2(36.0, 0.0)
	var grass_fx_seen := false
	for tick in range(25):
		tank.apply_terrain(terrain.sample_tank(scene._world_at(tank.position), tank.hull.yaw), STEP)
		if scene.effect_nodes.get_node_or_null("GrassRustle") != null:
			grass_fx_seen = true
	_check(tank.current_surface == &"grass", "Meadow reports grass surface")
	_check(tank.terrain_speed_scale < 0.96 and tank.terrain_speed_scale > 0.85, "Grass applies gentle drag")
	_check(grass_fx_seen, "Grass rustle FX spawns while driving")

	# 6. Snowfield: surface tag, strong drag, slight sink, powder spray FX.
	scene._reset_range()
	tank.position = scene._project(Terrain.SNOW_TEST_POS)
	tank.velocity = Vector2(30.0, 0.0)
	var snow_fx_seen := false
	for tick in range(30):
		tank.apply_terrain(terrain.sample_tank(scene._world_at(tank.position), tank.hull.yaw), STEP)
		if scene.effect_nodes.get_node_or_null("SnowSpray") != null:
			snow_fx_seen = true
	_check(tank.current_surface == &"snow", "Snowfield reports snow surface")
	_check(tank.terrain_speed_scale < 0.78 and tank.terrain_elevation < -0.4,
		"Snow slows tank and sinks treads (scale=%.2f, elev=%.2f)" % [tank.terrain_speed_scale, tank.terrain_elevation])
	_check(snow_fx_seen, "Snow spray FX spawns while driving")

	# 7. Sloped hill: positive pitch climbing up, elevated plateau, negative pitch descending.
	scene._reset_range()
	var hill_max_pitch := 0.0
	var hill_min_pitch := 0.0
	var hill_max_elev := 0.0
	tank.hull.yaw = tank.yaw_for(Vector2(1.0, 0.5))
	for tick in range(120):
		var t := float(tick) / 119.0
		var wp := Vector2(lerpf(-265.0, -65.0, t), -165.0)
		tank.position = scene._project(wp)
		tank.velocity = Vector2(35.0, 0.0)
		tank.apply_terrain(terrain.sample_tank(wp, tank.hull.yaw), STEP)
		hill_max_pitch = maxf(hill_max_pitch, tank.terrain_pitch)
		hill_min_pitch = minf(hill_min_pitch, tank.terrain_pitch)
		hill_max_elev = maxf(hill_max_elev, tank.terrain_elevation)
	_check(hill_max_elev > 8.0, "Hill raises tank elevation at plateau (max=%.2f)" % hill_max_elev)
	_check(hill_max_pitch > 0.05 and hill_min_pitch < -0.05,
		"Hill tilts tank up and down (min=%.3f, max=%.3f)" % [hill_min_pitch, hill_max_pitch])

	# 8. Frozen ice lake: low lateral grip, sliding drift, ice skid sparks.
	scene._reset_range()
	tank.position = scene._project(Terrain.ICE_TEST_POS)
	tank.velocity = Vector2(42.0, 0.0)
	var max_slip := 0.0
	var ice_skid_seen := false
	for tick in range(30):
		tank.apply_terrain(terrain.sample_tank(scene._world_at(tank.position), tank.hull.yaw), STEP)
		tank.drive(Vector2(0.0, 1.0), 51.0, STEP)
		max_slip = maxf(max_slip, tank.lateral_slip_speed)
		if scene.effect_nodes.get_node_or_null("IceSkid") != null:
			ice_skid_seen = true
	_check(tank.current_surface == &"ice" and tank.terrain_lateral_grip < 0.20, "Ice sheet applies low lateral grip")
	_check(max_slip > 5.0, "Ice turning produces measurable lateral drift (slip=%.2f)" % max_slip)
	_check(ice_skid_seen, "Ice skid spark FX spawns while drifting")

	# 8b. Diagonal-driving stability across grass, snow, slope, and ice (regression for velocity blowup).
	var diagonal_ok := true
	var max_diag_ratio := 0.0
	for test_case in [
		[Terrain.GRASS_TEST_POS, Vector2(0.707, 0.707)],
		[Terrain.SNOW_TEST_POS, Vector2(-0.707, 0.707)],
		[Terrain.SLOPE_HILL_CENTER, Vector2(0.707, -0.707)],
		[Terrain.ICE_TEST_POS, Vector2(-0.707, -0.707)],
	]:
		scene._reset_range()
		tank.position = scene._project(test_case[0])
		var move_dir: Vector2 = test_case[1]
		for tick in range(90):
			tank.apply_terrain(terrain.sample_tank(scene._world_at(tank.position), tank.hull.yaw), STEP)
			tank.drive(move_dir, 51.0, STEP)
			var cap := 51.0 * tank.terrain_speed_scale * 1.15
			max_diag_ratio = maxf(max_diag_ratio, tank.velocity.length() / maxf(cap, 0.01))
			if tank.velocity.length() > cap:
				diagonal_ok = false
	_check(diagonal_ok, "Diagonal driving stays within speed cap on all biomes (max_ratio=%.3f)" % max_diag_ratio)

	# 9. Expanded 10x bounds, multi-zone water/ice, cover walls & slope ballistics.
	var bounds := terrain.playable_bounds()
	_check(bounds.size.x >= 800.0 and bounds.size.y >= 600.0, "Playable bounds expanded to 10x area")
	_check(scene.water_zone.pond_count() == 3 and scene.ice_zones.size() == 2, "Multiple water and ice zones mounted")
	_check(scene.obstacle_nodes.size() >= 10, "Cover walls and bunkers instantiated in Yard")
	_check(scene.vegetation.nodes.size() >= 80 and scene.vegetation.tree_count >= 12,
		"Vegetation system populated hills and biomes (%d plants, %d trees)" % [scene.vegetation.nodes.size(), scene.vegetation.tree_count])
	var wall_block := terrain.raycast_obstacles(Terrain.WALL_TEST_CENTER + Vector2(0, 35), Terrain.WALL_TEST_CENTER - Vector2(0, 35))
	_check(bool(wall_block["hit"]) and wall_block["kind"] == &"wall", "Cover wall blocks incoming shot")
	var slope_block := terrain.raycast_terrain_slope(Terrain.BLOCKING_HILL_CENTER + Vector2(-65, 0), 5.5,
		Terrain.BLOCKING_HILL_CENTER + Vector2(65, 0), 5.5)
	_check(bool(slope_block["hit"]) and slope_block["kind"] == &"slope", "Tall earthen slope blocks flat-ground shot")
	var high_ground_shot := terrain.raycast_terrain_slope(Terrain.BLOCKING_HILL_CENTER, 18.0,
		Terrain.BLOCKING_HILL_CENTER + Vector2(65, 0), 5.5)
	_check(not bool(high_ground_shot["hit"]), "Firing from hill top clears the descending slope")

	# 10. Deadzone follow camera.
	tank.position = scene._project(Vector2(180.0, 90.0))
	for tick in range(45):
		scene._step_camera(STEP)
	_check(scene.camera_pan.length() > 8.0, "Camera smoothly pans outside central deadzone")

	# 10. Reset clears all terrain state, camera pan, ripples, and reflection.
	scene._reset_range()
	_check(not tank.in_water and tank.current_surface == &"flat" and tank.terrain_elevation == 0.0
		and tank.terrain_pitch == 0.0 and tank.terrain_roll == 0.0 and scene.camera_pan == Vector2.ZERO,
		"Reset clears tank terrain state and camera pan")
	_check(not scene.water_zone.has_visible_reflection_for(tank), "Reset hides pond reflection")

	print("Terrain verification: %d failure(s)" % failures.size())
	quit(1 if not failures.is_empty() else 0)


func _check(condition: bool, label: String) -> void:
	if not condition:
		failures.append(label)
		printerr("FAIL: %s" % label)
	else:
		print("PASS: %s" % label)
