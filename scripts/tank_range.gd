extends Node2D

const Tank = preload("res://scripts/tank_chassis.gd")
const EffectAtlas = preload("res://scripts/effect_atlas.gd")
const Feedback = preload("res://scripts/combat_feedback.gd")
const Target = preload("res://scripts/training_target.gd")
const Terrain = preload("res://scripts/terrain_field.gd")
const WaterZone = preload("res://scripts/water_zone.gd")
const SHELL_TEXTURE := preload("res://assets/pixelfx/tank-shell.png")

const ORIGIN := Vector2(192, 130)
const START := Vector2(-17, 42)
const SQUASH := 0.5
const TARGET_X := [-38.0, 2.0, 42.0]
const RELOAD_TIME := 1.55
const RELOAD_SOUND_DELAY := 0.24
const SHOT_REACH := 425.0
const VISUAL_SHELL_SPEED := 1250.0
const VIEW_FIELD := Rect2(0, 38, 384, 177)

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
var camera_base := Transform2D.IDENTITY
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
var font := ThemeDB.fallback_font
var aim := Vector2(205, 95)
var cursor_in_range := false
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
	water_zone = WaterZone.new()
	water_zone.name = "WaterZone"
	add_child(water_zone)
	move_child(water_zone, yard.get_index())
	water_zone.setup(terrain, _project)
	_build_tank()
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


func _build_tank() -> void:
	tank = Tank.new()
	tank.name = "Tank"
	tank.collision_layer = 2
	tank.collision_mask = 1
	yard.add_child(tank)
	tank.tread_landed.connect(_on_tread_landed)
	tank.water_rippled.connect(_on_water_rippled)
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
			KEY_SPACE:
				_begin_round()


func _open_secondary_scene() -> void:
	get_tree().change_scene_to_file("res://main.tscn")


func _begin_round() -> void:
	pass


func _update_cursor(point: Vector2) -> void:
	cursor_in_range = VIEW_FIELD.has_point(point)
	Input.set_default_cursor_shape(Input.CURSOR_CROSS if cursor_in_range else Input.CURSOR_ARROW)
	if cursor_in_range:
		aim = get_viewport().canvas_transform.affine_inverse() * point


func _physics_process(delta: float) -> void:
	if _can_drive():
		_drive(delta)
	tank.apply_terrain(terrain.sample_tank(_world_at(tank.position), tank.hull.yaw), delta)
	tank.step_visuals(delta)
	_step_reload(delta)
	if not tank.wrecked:
		tank.set_gun_heading(_heading())
	_advance_match(delta)
	water_zone.sync_reflections(_world_at)
	feedback.step_engine(delta, tank.velocity.length() / 51.0, not tank.wrecked)
	feedback.step(delta)
	var view := camera_base
	view.origin += feedback.camera_offset()
	get_viewport().canvas_transform = view
	hud.queue_redraw()


func _can_drive() -> bool:
	return true


func _can_fire() -> bool:
	return cleared < targets.size()


func _advance_match(_delta: float) -> void:
	pass


func _drive(delta: float) -> void:
	var movement := Input.get_vector(&"drive_left", &"drive_right", &"drive_up", &"drive_down")
	tank.drive(movement, 51.0, delta)
	var bounded := _world_at(tank.position).clamp(Vector2(-68, -53), Vector2(68, 53))
	tank.position = _project(bounded)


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


func _play_armor_hit(point: Vector2, center: Vector2, direction: Vector2, lethal: bool,
		delay: float) -> void:
	var anchor := point.lerp(center, 0.58)
	impact_fx.emit_at(effect_nodes, anchor, 0.28, false, direction.angle(), delay)
	var blast := armor_fx.emit_at(effect_nodes, anchor, 0.48 if lethal else 0.42, false, 0.0, delay)
	blast.name = "ArmorBlast"
	if lethal:
		wreck_fx.emit_at(effect_nodes, center + Vector2(0, 4), 0.27, false, 0.0, delay)


func _on_tread_landed(point: Vector2, strength: float) -> void:
	var dust := touchdown_fx.emit_at(effect_nodes, point, lerpf(0.32, 0.43, strength))
	dust.name = "TreadDust"
	feedback.register_touchdown(strength, point.distance_to(tank.position))


func _on_water_rippled(point: Vector2, speed_ratio: float, splash: bool) -> void:
	var ripple_scale := lerpf(0.42, 0.62, speed_ratio)
	var ripple := water_ripple_fx.emit_at(water_zone.ripples, point, ripple_scale)
	ripple.name = "WaterRipple"
	ripple.modulate.a = lerpf(0.62, 0.90, speed_ratio)
	if splash:
		var burst := water_splash_fx.emit_at(effect_nodes, point, lerpf(0.30, 0.46, speed_ratio))
		burst.name = "WaterSplash"


func _play_shell(origin: Vector2, destination: Vector2) -> float:
	var distance := origin.distance_to(destination)
	if distance < 1.0:
		return 0.0
	var flight_time := clampf(distance / VISUAL_SHELL_SPEED, 0.035, 0.13)
	var shell := Sprite2D.new()
	shell.texture = SHELL_TEXTURE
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
	var distance := SHOT_REACH
	if direction.x > 0.0:
		distance = minf(distance, (VIEW_FIELD.end.x - origin.x) / direction.x)
	elif direction.x < 0.0:
		distance = minf(distance, (VIEW_FIELD.position.x - origin.x) / direction.x)
	if direction.y > 0.0:
		distance = minf(distance, (VIEW_FIELD.end.y - origin.y) / direction.y)
	elif direction.y < 0.0:
		distance = minf(distance, (VIEW_FIELD.position.y - origin.y) / direction.y)
	return origin + direction * maxf(0.0, distance)


func _resolve_shot(origin: Vector2, direction: Vector2, flight_start: Vector2,
		_hostile: bool = false) -> void:
	var endpoint := origin + direction * SHOT_REACH
	var nearest := 2.0
	var hit_target: Target
	for target in targets:
		if target.health <= 0:
			continue
		var fraction := _sweep_hit(origin, endpoint, target.face(), Target.RADIUS)
		if fraction >= 0.0 and fraction < nearest:
			nearest = fraction
			hit_target = target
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
	hull.yaw = tank.yaw_for(Vector2(1, -0.5))
	reload_left = 0.0
	reload_notice = 0.0
	reload_mechanism_pending = false
	shots_fired = 0
	hits = 0
	cleared = 0
	feedback.reset()
	get_viewport().canvas_transform = camera_base
	water_zone.clear_ripples()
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

	_draw_score()
	_draw_controls()
	_draw_result()


func _mode_caption() -> String:
	return "Tank range  /  F3 Battle"


func _draw_score() -> void:
	hud.draw_string(font, Vector2(255, 15), "TARGETS  %d / %d" % [cleared, targets.size()],
		HORIZONTAL_ALIGNMENT_RIGHT, 116, 10, TEAL)
	hud.draw_string(font, Vector2(255, 29), "HITS  %d / %d" % [hits, shots_fired],
		HORIZONTAL_ALIGNMENT_RIGHT, 116, 9, MUTED)


func _draw_controls() -> void:
	hud.draw_rect(Rect2(0, 216, 384, 24), INK)
	hud.draw_line(Vector2(0, 215), Vector2(384, 215), Color("#3a5056"))
	_key_label(12, "WASD", "Drive")
	_key_label(106, "LMB", "Fire")
	_key_label(201, "F", "Reset")
	_key_label(291, "F2", "Delivery")


func _draw_result() -> void:
	if cleared == targets.size():
		hud.draw_rect(Rect2(103, 190, 178, 21), INK)
		hud.draw_rect(Rect2(103, 190, 178, 21), TEAL, false, 1.0)
		hud.draw_string(font, Vector2(103, 204), "Range clear  /  F to reset", HORIZONTAL_ALIGNMENT_CENTER, 178, 10, PAPER)


func _key_label(x: int, key: String, caption: String) -> void:
	var width := font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x + 8
	hud.draw_rect(Rect2(x, 221, width, 14), Color("#273a44"))
	hud.draw_string(font, Vector2(x + 4, 231), key, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, AMBER)
	hud.draw_string(font, Vector2(x + width + 5, 231), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, PAPER)
