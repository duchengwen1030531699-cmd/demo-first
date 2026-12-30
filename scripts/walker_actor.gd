class_name WalkerActor
extends CharacterBody2D

# Controllable NB3 8-direction pedestrian reused from main.tscn (`assets/nb3/walk.png`).
# Features nimble on-foot collisions (can weave between trees), elevation-tracking
# climbs over irregular slopes, icy foot-slide inertia, and subtle water/snow/grass FX.

signal water_rippled(point: Vector2, speed_ratio: float, splash: bool)
signal surface_fx_emitted(effect_id: StringName, point: Vector2, strength: float)

const WALK_SHEET := preload("res://assets/nb3/walk.png")
const RUN_SHEET := preload("res://assets/nb3/run.png")
const SQUASH := 0.5
const BASE_SPEED := 34.0
const RUN_SPEED := 60.0

var sprite := Sprite2D.new()
var current_surface: StringName = &"flat"
var terrain_elevation := 0.0
var terrain_roughness := 0.0
var water_depth := 0.0
var in_water := false
var is_running := false
var terrain_speed_scale := 1.0
var terrain_accel_scale := 1.0
var terrain_lateral_grip := 1.0
var lateral_slip_speed := 0.0

var heading := Vector2(0.0, 1.0)
var walk_clock := 0.0
var _facing_row := 0
var _ripple_cooldown := 0.0
var _surface_fx_cooldown := 0.0
var _was_in_water := false


func _ready() -> void:
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	collision_layer = 2
	collision_mask = 1
	var col := CollisionShape2D.new()
	var shape := CircleShape2D.new()
	shape.radius = 4.5
	col.shape = shape
	add_child(col)

	sprite.name = "NB3Sprite"
	sprite.texture = WALK_SHEET
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.hframes = 8
	sprite.vframes = 8
	sprite.offset = Vector2(0.0, -11.0)
	add_child(sprite)


func drive(direction: Vector2, speed: float, delta: float, sprint: bool = false) -> void:
	is_running = sprint and direction != Vector2.ZERO
	if direction != Vector2.ZERO:
		heading = direction.normalized()
		_facing_row = posmod(roundi(atan2(heading.x, heading.y) / (PI / 4)), 8)
	var target_vel := direction * speed * terrain_speed_scale
	if terrain_lateral_grip >= 0.99:
		var accel := 280.0 if is_running else 240.0
		velocity = velocity.move_toward(target_vel, delta * accel * terrain_accel_scale)
		lateral_slip_speed = 0.0
	else:
		var accel := ((235.0 if is_running else 190.0) if direction != Vector2.ZERO else 110.0) * terrain_accel_scale
		velocity = velocity.move_toward(target_vel, delta * accel)
		var unsq := Vector2(velocity.x, velocity.y / SQUASH)
		var h_unsq := Vector2(heading.x, heading.y / SQUASH).normalized()
		var r_unsq := Vector2(-h_unsq.y, h_unsq.x)
		var fwd_speed := unsq.dot(h_unsq)
		var lat_speed := unsq.dot(r_unsq)
		lat_speed *= exp(-lerpf(2.0, 20.0, clampf(terrain_lateral_grip, 0.0, 1.0)) * delta)
		lateral_slip_speed = absf(lat_speed) * 0.7
		var recombined := h_unsq * fwd_speed + r_unsq * lat_speed
		velocity = Vector2(recombined.x, recombined.y * SQUASH)
		velocity = velocity.limit_length(maxf(speed * terrain_speed_scale, 1.0) * 1.15)
	move_and_slide()


func apply_terrain(sample: Dictionary, delta: float) -> void:
	var target_elev := float(sample.get("elevation", 0.0))
	var rough := clampf(float(sample.get("roughness", 0.0)), 0.0, 1.0)
	var depth := clampf(float(sample.get("water_depth", 0.0)), 0.0, 1.0)
	var slope := float(sample.get("slope_along_heading", 0.0))
	var surface: StringName = sample.get("surface", &"flat")
	var material: Dictionary = sample.get("material", {})

	current_surface = surface
	terrain_roughness = rough
	water_depth = depth
	in_water = depth > 0.08

	var base_speed := float(material.get("speed_scale", 1.0))
	if surface == &"water":
		base_speed *= 0.78
	elif surface == &"snow":
		base_speed *= 0.88
	terrain_speed_scale = base_speed * clampf(1.0 - slope * 0.55, 0.72, 1.14)
	terrain_accel_scale = float(material.get("accel_scale", 1.0))
	terrain_lateral_grip = float(material.get("lateral_grip", 1.0))

	terrain_elevation = lerpf(terrain_elevation, target_elev, clampf(delta * 14.0, 0.0, 1.0))
	if absf(target_elev) < 0.001 and absf(terrain_elevation) < 0.01:
		terrain_elevation = 0.0

	var speed := velocity.length()
	var speed_ratio := clampf(speed / BASE_SPEED, 0.0, 1.0)
	var sprint_splash := is_running and speed > 38.0

	_ripple_cooldown = maxf(0.0, _ripple_cooldown - delta)
	if in_water and not _was_in_water:
		water_rippled.emit(position, maxf(speed_ratio * 0.75, 0.30), sprint_splash)
		_ripple_cooldown = 0.20 if sprint_splash else 0.28
	elif in_water and _ripple_cooldown <= 0.0 and speed > 3.0:
		_ripple_cooldown = 0.26 if sprint_splash else lerpf(0.46, 0.30, speed_ratio)
		water_rippled.emit(position, maxf(speed_ratio * 0.65, 0.25), sprint_splash)
	_was_in_water = in_water

	_surface_fx_cooldown = maxf(0.0, _surface_fx_cooldown - delta)
	var fx_id: StringName = material.get("effect", &"")
	if _surface_fx_cooldown <= 0.0 and fx_id != &"" and fx_id != &"water_ripple":
		var should_emit := (lateral_slip_speed > 4.0 or speed > 22.0) if fx_id == &"ice_skid" else (speed > 6.0)
		if should_emit:
			_surface_fx_cooldown = 0.18 if is_running else (0.22 if fx_id == &"ice_skid" else 0.34)
			var fx_strength := 0.78 if is_running else clampf(speed_ratio * 0.65, 0.25, 0.7)
			surface_fx_emitted.emit(fx_id, position, fx_strength)


func step_visuals(delta: float) -> void:
	var speed := velocity.length()
	var bob := 0.0
	var use_run := is_running and speed > 28.0
	sprite.texture = RUN_SHEET if use_run else WALK_SHEET
	if speed > 2.5:
		var rate := 11.5 if use_run else 9.0
		walk_clock += delta * (speed / BASE_SPEED)
		sprite.frame_coords = Vector2i(int(walk_clock * rate) % 8, _facing_row)
		if use_run:
			bob = absf(sin(walk_clock * rate)) * 1.5
		elif terrain_roughness > 0.2:
			bob = absf(sin(walk_clock * rate)) * 1.1 * terrain_roughness
	else:
		sprite.frame_coords = Vector2i(0, _facing_row)
	# Sink feet slightly in deep water so wading looks grounded.
	var wade_dip := water_depth * 2.5
	sprite.offset.y = -11.0 - terrain_elevation + wade_dip - bob


func restore() -> void:
	velocity = Vector2.ZERO
	heading = Vector2(0.0, 1.0)
	_facing_row = 0
	walk_clock = 0.0
	current_surface = &"flat"
	terrain_elevation = 0.0
	terrain_roughness = 0.0
	water_depth = 0.0
	in_water = false
	is_running = false
	terrain_speed_scale = 1.0
	terrain_accel_scale = 1.0
	terrain_lateral_grip = 1.0
	lateral_slip_speed = 0.0
	_ripple_cooldown = 0.0
	_surface_fx_cooldown = 0.0
	_was_in_water = false
	sprite.texture = WALK_SHEET
	sprite.frame_coords = Vector2i.ZERO
	sprite.offset.y = -11.0
