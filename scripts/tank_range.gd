extends Node2D

const Tank = preload("res://scripts/tank_chassis.gd")
const EffectAtlas = preload("res://scripts/effect_atlas.gd")
const Feedback = preload("res://scripts/combat_feedback.gd")
const Target = preload("res://scripts/training_target.gd")
const Terrain = preload("res://scripts/terrain_field.gd")
const TerrainCatalog = preload("res://terrain_engine/terrain_catalog.gd")
const ObstacleBuilder = preload("res://terrain_engine/obstacle_builder.gd")
const VegetationSystem = preload("res://terrain_engine/vegetation_system.gd")
const WaterZone = preload("res://scripts/water_zone.gd")
const GroundTrails = preload("res://terrain_engine/ground_trails.gd")
const DayNight = preload("res://terrain_engine/day_night_cycle.gd")
const ICE_SHADER := preload("res://shaders/ice_surface.gdshader")
const SHELL_TEXTURE := preload("res://assets/pixelfx/tank-shell.png")

const ORIGIN := Vector2(192, 130)
const START := Vector2(-17, 42)
const SQUASH := 0.5
const TARGET_X := [-38.0, 2.0, 42.0]
const RELOAD_TIME := 1.55
const RELOAD_SOUND_DELAY := 0.24
const SHOT_REACH := 425.0
const VISUAL_SHELL_SPEED := 1250.0
const SHELL_SCALE := 0.33
const VIEW_FIELD := Rect2(0, 38, 384, 154)
const CAMERA_DEADZONE := Rect2(116, 68, 152, 80)

const INK := Color("#10202a")
const PAPER := Color("#e6dfc7")
const MUTED := Color("#90a6a6")
const AMBER := Color("#ffb468")
const TEAL := Color("#8bcebc")
const CARMINE := Color("#f08572")



@onready var yard: Node2D = $Yard
@onready var effect_nodes: Node2D = $Effects
@onready var hud: Node2D = $HUD/Overlay

var tank: Tank
var feedback: Feedback
var terrain := Terrain.new()
var water_zone: WaterZone
var ground_trails: GroundTrails
var day_night: DayNight
var ice_zones: Array[Polygon2D] = []
var obstacle_nodes: Array[Node2D] = []
var vegetation := VegetationSystem.new()
var camera_base := Transform2D.IDENTITY
var camera_pan := Vector2.ZERO
var _prev_camera_pan := Vector2.ZERO
var hull: SpriteStack2D
var turret: SpriteStack2D
var targets: Array[Target] = []
var muzzle_fx := EffectAtlas.new()
var impact_fx := EffectAtlas.new()
var armor_fx := EffectAtlas.new()
var wreck_fx := EffectAtlas.new()
var touchdown_fx := EffectAtlas.new()
var water_ripple_fx := EffectAtlas.new()
var water_splash_fx := EffectAtlas.new()
var grass_rustle_fx := EffectAtlas.new()
var snow_spray_fx := EffectAtlas.new()
var ice_skid_fx := EffectAtlas.new()
var font := ThemeDB.fallback_font
var aim := Vector2(205, 95)
var cursor_in_range := false
var cursor_screen := Vector2(192.0, 108.0)
var has_cursor := false
var reload_left := 0.0
var reload_notice := 0.0
var reload_mechanism_pending := false
var shots_fired := 0
var hits := 0
var cleared := 0


func _ready() -> void:
	hud.draw.connect(_draw_hud)
	camera_base = get_viewport().canvas_transform
	feedback = Feedback.new()
	feedback.name = "CombatFeedback"
	add_child(feedback)
	_bind_move(&"drive_left", [KEY_A, KEY_LEFT])
	_bind_move(&"drive_right", [KEY_D, KEY_RIGHT])
	_bind_move(&"drive_up", [KEY_W, KEY_UP])
	_bind_move(&"drive_down", [KEY_S, KEY_DOWN])
	muzzle_fx.load_frames(preload("res://assets/pixelfx/tank-muzzle.png"),
		"res://assets/pixelfx/tank-muzzle.json", 18.0)
	impact_fx.load_frames(preload("res://assets/pixelfx/hit-spark.png"),
		"res://assets/pixelfx/hit-spark.json", 16.0)
	armor_fx.load_frames(preload("res://assets/pixelfx/armor-impact.png"),
		"res://assets/pixelfx/armor-impact.json", 4.0)
	wreck_fx.load_frames(preload("res://assets/pixelfx/small-explosion.png"),
		"res://assets/pixelfx/small-explosion.json")
	touchdown_fx.load_frames(preload("res://assets/pixelfx/tread-landing.png"),
		"res://assets/pixelfx/tread-landing.json")
	water_ripple_fx.load_frames(preload("res://assets/pixelfx/water-ripple.png"),
		"res://assets/pixelfx/water-ripple.json")
	water_splash_fx.load_frames(preload("res://assets/pixelfx/water-splash.png"),
		"res://assets/pixelfx/water-splash.json")
	grass_rustle_fx.load_frames(preload("res://assets/pixelfx/grass-rustle.png"),
		"res://assets/pixelfx/grass-rustle.json")
	snow_spray_fx.load_frames(preload("res://assets/pixelfx/snow-spray.png"),
		"res://assets/pixelfx/snow-spray.json")
	ice_skid_fx.load_frames(preload("res://assets/pixelfx/ice-skid.png"),
		"res://assets/pixelfx/ice-skid.json")
	# Explicit Z-layer stack so tree ground shadows/fallen leaves (`z = -1`)
	# always render ABOVE the terrain & water, yet STRICTLY BELOW Y-sorted actors (`z = 0`).
	var ground := get_node_or_null("Ground") as Sprite2D
	if ground != null:
		ground.position = terrain.map_offset()
		ground.z_index = -10
	effect_nodes.z_index = 2
	water_zone = WaterZone.new()
	water_zone.name = "WaterZone"
	water_zone.z_index = -5
	add_child(water_zone)
	move_child(water_zone, yard.get_index())
	water_zone.setup(terrain, _project)
	_build_ice_zone()
	ground_trails = GroundTrails.new()
	ground_trails.z_index = -3
	add_child(ground_trails)
	move_child(ground_trails, yard.get_index())
	day_night = DayNight.new()
	day_night.setup_terrain(terrain, _world_at)
	add_child(day_night)
	obstacle_nodes = ObstacleBuilder.build_obstacles(terrain, yard, _project)
	vegetation.populate(terrain, yard, _project)
	_build_tank()
	day_night.register_headlight(tank, 39.2, 1.55, Color("#ffe6b3"), 11.1, 10.8)
	_setup_opponents()
	_reset_range()


func _setup_opponents() -> void:
	for index in TARGET_X.size():
		var target := Target.new()
		target.name = "Target%d" % (index + 1)
		target.position = _project(Vector2(TARGET_X[index], -34))
		target.capacity = index + 1
		target.number = index + 1
		yard.add_child(target)
		targets.append(target)


func _exit_tree() -> void:
	get_viewport().canvas_transform = camera_base
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _bind_move(action: StringName, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for key in keys:
		var event := InputEventKey.new()
		event.physical_keycode = key
		if not InputMap.action_has_event(action, event):
			InputMap.action_add_event(action, event)


func _build_ice_zone() -> void:
	ice_zones.clear()
	var polygons := terrain.ice_polygons_screen(_project, 64)
	for i in polygons.size():
		var polygon := polygons[i]
		if polygon.is_empty():
			continue
		var ice := Polygon2D.new()
		ice.name = "IceZone_%d" % i
		ice.z_index = -4
		ice.polygon = polygon
		ice.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var min_pt := polygon[0]
		var max_pt := polygon[0]
		for p in polygon:
			min_pt = min_pt.min(p)
			max_pt = max_pt.max(p)
		var ice_mat := ShaderMaterial.new()
		ice_mat.shader = ICE_SHADER
		ice_mat.set_shader_parameter("ice_center", (min_pt + max_pt) * 0.5)
		ice_mat.set_shader_parameter("ice_radii", (max_pt - min_pt) * 0.5)
		ice.material = ice_mat
		add_child(ice)
		move_child(ice, yard.get_index())
		ice_zones.append(ice)


func _build_tank() -> void:
	tank = Tank.new()
	tank.name = "Tank"
	tank.collision_layer = 2
	tank.collision_mask = 1
	yard.add_child(tank)
	tank.tread_landed.connect(_on_tread_landed)
	tank.water_rippled.connect(_on_water_rippled.bind(tank))
	tank.surface_fx_emitted.connect(_on_surface_fx)
	water_zone.register_tank(tank)
	hull = tank.hull
	turret = tank.turret


func _project(point: Vector2) -> Vector2:
	return ORIGIN + Vector2(point.x - point.y, (point.x + point.y) * SQUASH)


func _world_at(point: Vector2) -> Vector2:
	var offset := point - ORIGIN
	return Vector2(offset.y + offset.x * 0.5, offset.y - offset.x * 0.5)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_update_cursor(event.position)
	elif event is InputEventMouseButton:
		_update_cursor(event.position)
		if cursor_in_range and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_fire()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_F:
				_reset_range()
			KEY_F2:
				_open_secondary_scene()
			KEY_F3:
				get_tree().change_scene_to_file("res://tank_battle.tscn")
			KEY_F4:
				get_tree().change_scene_to_file("res://vegetation_studio.tscn")
			KEY_T:
				if day_night != null:
					day_night.cycle_preset()
			KEY_SPACE:
				_begin_round()


func _open_secondary_scene() -> void:
	get_tree().change_scene_to_file("res://main.tscn")


func _begin_round() -> void:
	pass


func _view_field() -> Rect2:
	return VIEW_FIELD


func _camera_deadzone() -> Rect2:
	return CAMERA_DEADZONE


func _update_cursor(point: Vector2) -> void:
	cursor_screen = point
	has_cursor = true
	cursor_in_range = _view_field().has_point(point)
	Input.set_default_cursor_shape(Input.CURSOR_CROSS if cursor_in_range else Input.CURSOR_ARROW)
	if cursor_in_range:
		aim = get_viewport().canvas_transform.affine_inverse() * point


func _physics_process(delta: float) -> void:
	if _can_drive():
		_drive(delta)
	tank.apply_terrain(terrain.sample_tank(_world_at(tank.position), tank.hull.yaw, Tank.TERRAIN_CONTACT), delta)
	tank.step_visuals(delta)
	_step_reload(delta)
	if not tank.wrecked:
		tank.set_gun_heading(_heading())
	_advance_match(delta)
	vegetation.step_interaction(_active_tanks(), delta)
	ground_trails.step(_active_tanks(), delta)
	ObstacleBuilder.update_sorting(obstacle_nodes, _active_tanks(), _world_at)
	water_zone.sync_reflections(_world_at)
	_prev_camera_pan = camera_pan
	_step_camera(delta)
	_step_audio(delta)
	feedback.step(delta)
	if day_night != null:
		day_night.step(delta)
	hud.queue_redraw()


func _process(_delta: float) -> void:
	var frac := Engine.get_physics_interpolation_fraction()
	var smooth_pan := _prev_camera_pan.lerp(camera_pan, frac)
	var view := camera_base
	view.origin += -smooth_pan + feedback.camera_offset()
	get_viewport().canvas_transform = view
	if _should_sync_cursor_aim() and has_cursor and cursor_in_range:
		aim = view.affine_inverse() * cursor_screen


func _active_actor() -> Node2D:
	return tank


func _step_audio(delta: float) -> void:
	feedback.step_engine(delta, tank.engine_load(), not tank.wrecked)


func _should_sync_cursor_aim() -> bool:
	return false


func _clamp_camera_pan(pan: Vector2) -> Vector2:
	var offset := terrain.map_offset()
	var size := terrain.canvas_size()
	var min_pan := offset
	var max_pan := offset + size - Vector2(384.0, 216.0)
	return Vector2(clampf(pan.x, min_pan.x, max_pan.x), clampf(pan.y, min_pan.y, max_pan.y))


func _step_camera(delta: float) -> void:
	# Keep camera_pan == ZERO while inside the central deadzone so classic yard
	# shots and existing combat tests stay pixel-identical.
	var actor := _active_actor()
	var dz := _camera_deadzone()
	var local := actor.position - camera_pan
	var target := camera_pan
	if local.x < dz.position.x:
		target.x += local.x - dz.position.x
	elif local.x > dz.end.x:
		target.x += local.x - dz.end.x
	if local.y < dz.position.y:
		target.y += local.y - dz.position.y
	elif local.y > dz.end.y:
		target.y += local.y - dz.end.y

	target = _clamp_camera_pan(target)
	camera_pan = camera_pan.lerp(target, clampf(delta * 6.5, 0.0, 1.0))
	if camera_pan.length_squared() < 0.04 and target == Vector2.ZERO:
		camera_pan = Vector2.ZERO


func _can_drive() -> bool:
	return true


func _can_fire() -> bool:
	return cleared < targets.size()


func _advance_match(_delta: float) -> void:
	pass


func _drive(delta: float) -> void:
	var throttle := Input.get_axis(&"drive_down", &"drive_up")
	var steering := Input.get_axis(&"drive_left", &"drive_right")
	tank.drive_tracks(throttle, steering, delta, _constrain_to_yard)


func _constrain_to_yard(point: Vector2) -> Vector2:
	var bounds := terrain.playable_bounds()
	return _project(_world_at(point).clamp(bounds.position, bounds.end))


func _heading() -> Vector2:
	var direction := aim - tank.gun_pivot()
	return direction.normalized() if direction.length_squared() > 1.0 else Vector2.RIGHT


func _fire() -> void:
	if reload_left > 0.0 or not _can_fire():
		return

	var heading := _heading()
	tank.set_gun_heading(heading)
	var muzzle := tank.muzzle()
	var visible_muzzle := tank.visual_muzzle()
	var pivot := tank.gun_pivot()
	# Close targets can be inside the decorative barrel.
	var origin := pivot if aim.distance_squared_to(pivot) < muzzle.distance_squared_to(pivot) else muzzle
	_play_muzzle(visible_muzzle, heading, 0.46)
	feedback.play_cue(&"cannon", -7.0)
	reload_notice = 0.0
	reload_left = RELOAD_TIME
	reload_mechanism_pending = true
	shots_fired += 1
	tank.kick()
	_resolve_shot(origin, heading, visible_muzzle if origin == muzzle else origin)


func _step_reload(delta: float) -> void:
	reload_notice = maxf(0.0, reload_notice - delta)
	if reload_left <= 0.0:
		return
	reload_left = maxf(0.0, reload_left - delta)
	if reload_mechanism_pending and reload_left <= RELOAD_TIME - RELOAD_SOUND_DELAY:
		reload_mechanism_pending = false
		feedback.play_cue(&"reload_start", -6.0)
	if is_zero_approx(reload_left):
		reload_left = 0.0
		reload_notice = 0.62
		feedback.play_cue(&"reload", -5.0)


func _play_muzzle(point: Vector2, heading: Vector2, scale_factor: float) -> void:
	var sprite := muzzle_fx.emit_at(effect_nodes, point, scale_factor)
	sprite.name = "MuzzleBlast"
	# Mirroring left-facing shots keeps the lifting smoke upright.
	if heading.x < 0.0:
		sprite.scale.x = -scale_factor
		sprite.rotation = (-heading).angle()
	else:
		sprite.rotation = heading.angle()
	if day_night != null:
		day_night.flash_at(point, 1.35, Color("#ffd184"), 0.14)


func _play_armor_hit(point: Vector2, center: Vector2, direction: Vector2, lethal: bool,
		delay: float) -> void:
	var anchor := point.lerp(center, 0.58)
	impact_fx.emit_at(effect_nodes, anchor, 0.28, false, direction.angle(), delay)
	var blast := armor_fx.emit_at(effect_nodes, anchor, 0.48 if lethal else 0.42, false, 0.0, delay)
	blast.name = "ArmorBlast"
	if lethal:
		wreck_fx.emit_at(effect_nodes, center + Vector2(0, 4), 0.27, false, 0.0, delay)
	if day_night != null:
		var flash_radius := 2.1 if lethal else 1.55
		var flash_dur := 0.34 if lethal else 0.20
		if delay > 0.0:
			var flash_tween := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
			flash_tween.tween_interval(delay)
			flash_tween.tween_callback(day_night.flash_at.bind(anchor, flash_radius, Color("#ff9c42"), flash_dur))
		else:
			day_night.flash_at(anchor, flash_radius, Color("#ff9c42"), flash_dur)


func _on_tread_landed(point: Vector2, strength: float) -> void:
	var dust := touchdown_fx.emit_at(effect_nodes, point, lerpf(0.32, 0.43, strength))
	dust.name = "TreadDust"
	feedback.register_touchdown(strength, point.distance_to(tank.position))


func _on_water_rippled(point: Vector2, speed_ratio: float, splash: bool, actor: Node2D = null) -> void:
	var wp := _world_at(point)
	if actor != null and actor.get(&"turret") != null:
		var hull_node := actor.get(&"hull") as Node2D
		var yaw := float(hull_node.get(&"yaw")) if hull_node != null and hull_node.get(&"yaw") != null else 0.0
		var vel: Vector2 = (actor as CharacterBody2D).velocity if actor is CharacterBody2D else Vector2.ZERO
		var fwd_dir := Vector2.UP.rotated(yaw)
		var fwd_speed := Vector2(vel.x, vel.y / SQUASH).dot(fwd_dir)
		var travel_sign := -1.0 if fwd_speed < -1.0 else 1.0
		var rear_off := -fwd_dir * travel_sign * 18.0
		var wake_pt := point + Vector2(rear_off.x, rear_off.y * SQUASH)
		water_zone.spawn_wake(
			_world_at(wake_pt),
			wake_pt,
			yaw,
			travel_sign,
			Tank.TREAD_HALF_WIDTH * 1.02,
			lerpf(18.0, 26.0, speed_ratio),
			lerpf(16.0, 26.0, speed_ratio),
			1.15,
			lerpf(0.72, 0.94, speed_ratio)
		)
		if splash:
			water_zone.spawn_ripple(wp, point, 18.0, 42.0, 1.0, 0.82)
			var burst := water_splash_fx.emit_at(effect_nodes, wake_pt, lerpf(0.30, 0.46, speed_ratio))
			burst.name = "WaterSplash"
			burst.z_as_relative = false
			burst.z_index = -3
	elif actor != null and actor.get(&"stack") != null:
		var stack_node := actor.get(&"stack") as Node2D
		var yaw := float(stack_node.get(&"yaw")) if stack_node != null and stack_node.get(&"yaw") != null else 0.0
		var vel: Vector2 = (actor as CharacterBody2D).velocity if actor is CharacterBody2D else Vector2.ZERO
		var fwd_dir := Vector2.UP.rotated(yaw)
		var fwd_speed := Vector2(vel.x, vel.y / SQUASH).dot(fwd_dir)
		var travel_sign := -1.0 if fwd_speed < -1.0 else 1.0
		var rear_off := -fwd_dir * travel_sign * 15.0
		var wake_pt := point + Vector2(rear_off.x, rear_off.y * SQUASH)
		var half_track := float(actor.get(&"WHEEL_HALF_TRACK")) * 1.08 if actor.get(&"WHEEL_HALF_TRACK") != null else 14.0
		water_zone.spawn_wake(
			_world_at(wake_pt),
			wake_pt,
			yaw,
			travel_sign,
			half_track,
			lerpf(14.0, 20.0, speed_ratio),
			lerpf(12.0, 19.0, speed_ratio),
			1.0,
			lerpf(0.68, 0.90, speed_ratio)
		)
		if splash:
			water_zone.spawn_ripple(wp, point, 12.0, 30.0, 0.90, 0.78)
			var burst := water_splash_fx.emit_at(effect_nodes, wake_pt, lerpf(0.26, 0.40, speed_ratio))
			burst.name = "WaterSplash"
			burst.z_as_relative = false
			burst.z_index = -3
	else:
		water_zone.spawn_ripple(wp, point, 3.0, lerpf(12.0, 16.5, speed_ratio), 0.85, lerpf(0.62, 0.84, speed_ratio))
		if splash:
			var burst := water_splash_fx.emit_at(effect_nodes, point, lerpf(0.18, 0.28, speed_ratio))
			burst.name = "WaterSplash"
			burst.z_as_relative = false
			burst.z_index = -3


func _on_surface_fx(effect_id: StringName, point: Vector2, strength: float) -> void:
	var atlas: EffectAtlas
	var node_name := ""
	var scale_factor := 0.5
	match effect_id:
		&"grass_rustle":
			atlas = grass_rustle_fx
			node_name = "GrassRustle"
			scale_factor = lerpf(0.38, 0.52, strength)
		&"snow_spray":
			atlas = snow_spray_fx
			node_name = "SnowSpray"
			scale_factor = lerpf(0.42, 0.58, strength)
		&"ice_skid":
			atlas = ice_skid_fx
			node_name = "IceSkid"
			scale_factor = lerpf(0.40, 0.56, strength)
		_:
			return
	var sprite := atlas.emit_at(effect_nodes, point, scale_factor)
	sprite.name = node_name


func _play_shell(origin: Vector2, destination: Vector2) -> float:
	var distance := origin.distance_to(destination)
	if distance < 1.0:
		return 0.0
	var flight_time := clampf(distance / VISUAL_SHELL_SPEED, 0.035, 0.13)
	var shell := Sprite2D.new()
	shell.texture = SHELL_TEXTURE
	shell.scale = Vector2.ONE * SHELL_SCALE
	shell.centered = false
	# The pointed nose leads the sprite and meets the exact contact point.
	shell.offset = Vector2(1 - SHELL_TEXTURE.get_width(), -floorf(SHELL_TEXTURE.get_height() * 0.5))
	shell.position = origin
	shell.rotation = origin.angle_to_point(destination)
	shell.z_index = 1
	effect_nodes.add_child(shell)
	shell.name = "FlyingShell"
	var flight := shell.create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	flight.tween_property(shell, "position", destination, flight_time)
	flight.tween_callback(shell.queue_free)
	return flight_time


func _miss_endpoint(origin: Vector2, direction: Vector2) -> Vector2:
	var vf := _view_field()
	var field := Rect2(vf.position + camera_pan, vf.size)
	var distance := SHOT_REACH
	if direction.x > 0.0:
		distance = minf(distance, (field.end.x - origin.x) / direction.x)
	elif direction.x < 0.0:
		distance = minf(distance, (field.position.x - origin.x) / direction.x)
	if direction.y > 0.0:
		distance = minf(distance, (field.end.y - origin.y) / direction.y)
	elif direction.y < 0.0:
		distance = minf(distance, (field.position.y - origin.y) / direction.y)
	return origin + direction * maxf(0.0, distance)


func _play_cover_hit(point: Vector2, direction: Vector2, kind: StringName, delay: float) -> void:
	if kind == &"slope":
		var dust := touchdown_fx.emit_at(effect_nodes, point, 0.42, false, 0.0, delay)
		dust.name = "SlopeImpact"
	else:
		impact_fx.emit_at(effect_nodes, point, 0.28, false, direction.angle(), delay)
	var blast := armor_fx.emit_at(effect_nodes, point, 0.34, false, 0.0, delay)
	blast.name = "CoverBlast"
	feedback.play_cue(&"impact", -11.0, 0.85 if kind == &"slope" else 1.05)


func _resolve_shot(origin: Vector2, direction: Vector2, flight_start: Vector2,
		_hostile: bool = false) -> void:
	var endpoint := origin + direction * SHOT_REACH
	var origin_world := _world_at(origin)
	var end_world := _world_at(endpoint)
	var shooter_z := tank.terrain_elevation + Tank.SHOT_HEIGHT
	var cover := terrain.raycast_cover(origin_world, shooter_z, end_world, shooter_z)

	var nearest := 2.0
	var hit_target: Target
	for target in targets:
		if target.health <= 0:
			continue
		var fraction := _sweep_hit(origin, endpoint, target.face(), Target.RADIUS)
		if fraction >= 0.0 and fraction < nearest:
			nearest = fraction
			hit_target = target

	if bool(cover["hit"]) and (hit_target == null or float(cover["fraction"]) < nearest):
		var block_screen := _project(cover["world_pos"]) - Vector2(0.0, float(cover["height"]) * 0.55)
		var delay := _play_shell(flight_start, block_screen)
		_play_cover_hit(block_screen, direction, cover["kind"], delay)
		return

	if hit_target != null:
		var point := origin.lerp(endpoint, nearest)
		_register_hit(hit_target, point, direction, _play_shell(flight_start, point))
	else:
		_play_shell(flight_start, _miss_endpoint(origin, direction))


func _sweep_hit(origin: Vector2, endpoint: Vector2, center: Vector2, radius: float) -> float:
	if origin.distance_squared_to(center) <= radius * radius:
		return 0.0
	return Geometry2D.segment_intersects_circle(origin, endpoint, center, radius)


func _register_hit(target: Target, point: Vector2, direction: Vector2, delay: float) -> void:
	hits += 1
	target.take_hit()
	feedback.register_hit(point, false, target.health == 0, delay)
	_play_armor_hit(point, target.face(), direction, target.health == 0, delay)
	if target.health == 0:
		cleared += 1


func _reset_range() -> void:
	tank.position = _project(START)
	tank.restore()
	tank.set_hull_yaw(tank.yaw_for(Vector2(1, -0.5)))
	tank.reset_physics_interpolation()
	reload_left = 0.0
	reload_notice = 0.0
	reload_mechanism_pending = false
	shots_fired = 0
	hits = 0
	cleared = 0
	feedback.reset()
	if day_night != null:
		day_night.clear_flashes()
	camera_pan = Vector2.ZERO
	_prev_camera_pan = camera_pan
	cursor_screen = Vector2(192.0, 108.0)
	has_cursor = false
	get_viewport().canvas_transform = camera_base
	water_zone.clear_ripples()
	if ground_trails != null:
		ground_trails.clear()
	for effect in effect_nodes.get_children():
		effect.queue_free()
	_reset_objectives()
	tank.set_gun_heading(_heading())
	water_zone.sync_reflections(_world_at)


func _reset_objectives() -> void:
	aim = targets[1].face()
	for target in targets:
		target.reset()


func _draw_hud() -> void:
	hud.draw_rect(Rect2(0, 0, 384, 37), INK)
	hud.draw_line(Vector2(0, 37), Vector2(384, 37), Color("#3a5056"))
	hud.draw_rect(Rect2(12, 10, 20, 19), Color("#263a42"))
	hud.draw_arc(Vector2(22, 19), 5.0, 0.0, TAU, 16, AMBER)
	hud.draw_line(Vector2(15, 19), Vector2(29, 19), AMBER)
	hud.draw_line(Vector2(22, 12), Vector2(22, 26), AMBER)
	hud.draw_string(font, Vector2(39, 19), "Switchyard", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, PAPER)
	hud.draw_string(font, Vector2(40, 30), _mode_caption(), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)

	_draw_status()
	_draw_score()
	_draw_surface_badge()
	_draw_minimap()
	_draw_controls()
	_draw_result()


func _draw_status() -> void:
	var status := "READY"
	var status_color := TEAL
	if reload_left > 0.0:
		status = "RELOADING"
		status_color = AMBER
	elif reload_notice > 0.0:
		status = "LOADED"
	if not _can_fire():
		status = "STANDBY"
		status_color = MUTED
	hud.draw_string(font, Vector2(163, 14), status, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, status_color)
	hud.draw_rect(Rect2(164, 23, 48, 3), Color("#34494e"))
	if _can_fire():
		var fill := 48.0 * (1.0 - reload_left / RELOAD_TIME)
		hud.draw_rect(Rect2(164, 23, fill, 3), status_color)


func _minimap_enemies() -> Array[Vector2]:
	return []


func _minimap_allies() -> Array[Vector2]:
	return []


func _active_tanks() -> Array:
	return [tank] if tank != null else []


func _draw_minimap(custom_rect: Rect2 = Rect2(298, 130, 78, 56), alpha: float = 0.80) -> void:
	if terrain == null:
		return
	var map_rect := custom_rect
	var bounds := terrain.playable_bounds()
	hud.draw_rect(map_rect, Color(INK.r, INK.g, INK.b, alpha))
	for zone in terrain.zones:
		var ztype := str(zone.get("type", ""))
		var zcol := Color("#556664")
		match ztype:
			"grass": zcol = Color("#7e7061", 0.72)
			"snow": zcol = Color("#b3bfc0", 0.72)
			"ice": zcol = Color("#88a9b4", 0.78)
			"water": zcol = Color("#3d636c", 0.85)
			"slope": zcol = Color("#958473", 0.82)
			"crater": zcol = Color("#3a322a", 0.85)
			"rough": zcol = Color("#635645", 0.78)
		if zone.has("rect"):
			var r: Array = zone["rect"]
			var p0 := _to_minimap(Vector2(float(r[0]), float(r[1])), bounds, map_rect)
			var p1 := _to_minimap(Vector2(float(r[0]) + float(r[2]), float(r[1]) + float(r[3])), bounds, map_rect)
			hud.draw_rect(Rect2(p0, p1 - p0), zcol)
		elif zone.has("center"):
			var c: Array = zone["center"]
			var mc := _to_minimap(Vector2(float(c[0]), float(c[1])), bounds, map_rect)
			var rad := 3.0
			if zone.has("outer_radii"):
				rad = clampf(float(zone["outer_radii"][0]) / bounds.size.x * map_rect.size.x, 2.0, 12.0)
			elif zone.has("radii"):
				rad = clampf(float(zone["radii"][0]) / bounds.size.x * map_rect.size.x, 2.0, 12.0)
			elif zone.has("outer_radius"):
				rad = clampf(float(zone["outer_radius"]) / bounds.size.x * map_rect.size.x, 1.8, 8.0)
			hud.draw_circle(mc, rad, zcol)
	# Obstacles as bright cream ticks.
	for obs in terrain.obstacles:
		var wr: Rect2 = obs["world_rect"]
		var o0 := _to_minimap(wr.position, bounds, map_rect)
		var o1 := _to_minimap(wr.end, bounds, map_rect)
		hud.draw_rect(Rect2(o0, (o1 - o0).max(Vector2(1.5, 1.5))), PAPER)
	# Enemy markers.
	for ep in _minimap_enemies():
		hud.draw_rect(Rect2(_to_minimap(ep, bounds, map_rect) - Vector2(1, 1), Vector2(3, 3)), CARMINE)
	# Inactive parked actors.
	for ap in _minimap_allies():
		hud.draw_rect(Rect2(_to_minimap(ap, bounds, map_rect) - Vector2(1, 1), Vector2(2.5, 2.5)), TEAL)
	# Active player marker.
	var actor := _active_actor()
	if actor != null:
		var pp := _to_minimap(_world_at(actor.position), bounds, map_rect)
		hud.draw_rect(Rect2(pp - Vector2(1.5, 1.5), Vector2(3, 3)), Color("#fff2a6"))
	hud.draw_rect(map_rect, Color("#496369"), false, 1.0)


func _to_minimap(world_pos: Vector2, bounds: Rect2, rect: Rect2) -> Vector2:
	var nx := clampf((world_pos.x - bounds.position.x) / maxf(bounds.size.x, 1.0), 0.0, 1.0)
	var ny := clampf((world_pos.y - bounds.position.y) / maxf(bounds.size.y, 1.0), 0.0, 1.0)
	return rect.position + Vector2(nx * rect.size.x, ny * rect.size.y)


func _draw_surface_badge(pos: Vector2 = Vector2(10, 44)) -> void:
	var actor := _active_actor()
	if actor == null:
		return
	var surface: StringName = actor.get("current_surface")
	if surface == &"flat":
		return
	var mat := TerrainCatalog.get_material(surface)
	var label := str(mat.get("label", ""))
	if label.is_empty():
		return
	var accent := TEAL
	match surface:
		&"ice":
			accent = Color("#a8e6f5")
		&"snow":
			accent = Color("#dceef5")
		&"grass":
			accent = Color("#87c47a")
		&"slope":
			accent = Color("#b8c98e")
		&"rough", &"crater":
			accent = AMBER
		&"water":
			accent = Color("#6fc3d6")
	var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x + 10
	hud.draw_rect(Rect2(pos.x, pos.y, w, 13), Color(INK.r, INK.g, INK.b, 0.72))
	hud.draw_rect(Rect2(pos.x, pos.y, w, 13), accent, false, 1.0)
	hud.draw_string(font, Vector2(pos.x + 5, pos.y + 9), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, accent)


func _mode_caption() -> String:
	return "Tank range  /  F3 Battle"


func _draw_score() -> void:
	hud.draw_string(font, Vector2(255, 15), "TARGETS  %d / %d" % [cleared, targets.size()],
		HORIZONTAL_ALIGNMENT_RIGHT, 116, 10, TEAL)
	hud.draw_string(font, Vector2(255, 29), "HITS  %d / %d" % [hits, shots_fired],
		HORIZONTAL_ALIGNMENT_RIGHT, 116, 9, MUTED)


func _draw_controls() -> void:
	hud.draw_rect(Rect2(0, 192, 384, 24), INK)
	hud.draw_line(Vector2(0, 191), Vector2(384, 191), Color("#3a5056"))
	_key_label(12, "W/S", "Drive")
	_key_label(80, "A/D", "Turn")
	_key_label(148, "LMB", "Fire")
	_key_label(225, "F", "Reset")
	_key_label(293, "F2", "Delivery")


func _draw_result() -> void:
	if cleared == targets.size():
		hud.draw_rect(Rect2(103, 166, 178, 21), INK)
		hud.draw_rect(Rect2(103, 166, 178, 21), TEAL, false, 1.0)
		hud.draw_string(font, Vector2(103, 180), "Range clear  /  F to reset", HORIZONTAL_ALIGNMENT_CENTER, 178, 10, PAPER)


func _key_label(x: int, key: String, caption: String) -> void:
	var width := font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x + 8
	hud.draw_rect(Rect2(x, 197, width, 14), Color("#273a44"))
	hud.draw_string(font, Vector2(x + 4, 207), key, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, AMBER)
	hud.draw_string(font, Vector2(x + width + 5, 207), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, PAPER)
