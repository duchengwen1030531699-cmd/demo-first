class_name TruckActor
extends CharacterBody2D

# Controllable wheeled delivery truck reused from main.tscn (`assets/truck.stack.json`).
# Uses TankStack so it inherits full 3D terrain pitch, roll, elevation, and water
# reflections, tuned with lighter suspension, faster road speed, deeper snow/water
# drag, and stronger ice drifting than the tracked tank.

signal water_rippled(point: Vector2, speed_ratio: float, splash: bool)
signal surface_fx_emitted(effect_id: StringName, point: Vector2, strength: float)

const Stack = preload("res://scripts/tank_stack.gd")
const SQUASH := 0.5
const BASE_SPEED := 66.0
const TURN_RATE := 9.0
const ROCK_FREQUENCY := 25.0
const ROCK_DAMPING := 7.2
const MAX_TERRAIN_PITCH := 0.40
const MAX_TERRAIN_ROLL := 0.36

var body_visual := Node2D.new()
var stack: Stack
var hull: Stack  # Alias for parity with Tank / WaterZone helpers.
var current_surface: StringName = &"flat"
var terrain_elevation := 0.0
var terrain_pitch := 0.0
var terrain_roll := 0.0
var terrain_roughness := 0.0
var water_depth := 0.0
var in_water := false
var terrain_speed_scale := 1.0
var terrain_accel_scale := 1.0
var terrain_turn_scale := 1.0
var terrain_lateral_grip := 1.0
var lateral_slip_speed := 0.0

var rock_pose := Vector3.ZERO
var rock_velocity := Vector3.ZERO
var _bump_phase := 0.0
var _bump_cooldown := 0.0
var _ripple_cooldown := 0.0
var _surface_fx_cooldown := 0.0
var _was_in_water := false
var _prev_target_pitch := 0.0


func _ready() -> void:
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	collision_layer = 2
	collision_mask = 1
	var col := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(17, 9)
	col.shape = shape
	add_child(col)

	body_visual.name = "BodyVisual"
	add_child(body_visual)

	stack = Stack.new()
	stack.name = "TruckStack"
	stack.squash = SQUASH
	stack.spacing = 1.0
	stack.height_shade = 0.15
	stack.shadow = true
	stack.shadow_color = Color(0.035, 0.07, 0.10, 0.42)
	var err := stack.load_manifest("res://assets/truck.stack.json")
	assert(err == OK, "Could not load truck stack manifest")
	body_visual.add_child(stack)
	hull = stack


func yaw_for(direction: Vector2) -> float:
	return Vector2(direction.x, direction.y / SQUASH).angle() + PI / 2


func drive(direction: Vector2, speed: float, delta: float) -> void:
	if direction != Vector2.ZERO:
		stack.yaw = rotate_toward(stack.yaw, yaw_for(direction), delta * TURN_RATE * terrain_turn_scale)
	var target_vel := direction * speed * terrain_speed_scale
	if terrain_lateral_grip >= 0.99:
		velocity = velocity.move_toward(target_vel, delta * 260.0 * terrain_accel_scale)
		lateral_slip_speed = 0.0
	else:
		# Orthonormal un-squashed lateral-friction decomposition (no diagonal blowup).
		var accel := (240.0 if direction != Vector2.ZERO else 160.0) * terrain_accel_scale
		velocity = velocity.move_toward(target_vel, delta * accel)
		var fwd := Vector2.UP.rotated(stack.yaw)
		var rgt := Vector2.RIGHT.rotated(stack.yaw)
		var unsq := Vector2(velocity.x, velocity.y / SQUASH)
		var fwd_speed := unsq.dot(fwd)
		var lat_speed := unsq.dot(rgt)
		var damp := exp(-lerpf(1.7, 22.0, clampf(terrain_lateral_grip, 0.0, 1.0)) * delta)
		lat_speed *= damp
		lateral_slip_speed = absf(lat_speed) * 0.78
		var recombined := fwd * fwd_speed + rgt * lat_speed
		velocity = Vector2(recombined.x, recombined.y * SQUASH)
		velocity = velocity.limit_length(maxf(speed * terrain_speed_scale, 1.0) * 1.15)
	move_and_slide()


func apply_terrain(sample: Dictionary, delta: float) -> void:
	var target_elev := float(sample.get("elevation", 0.0))
	var target_pitch := clampf(float(sample.get("pitch", 0.0)) * 1.45, -MAX_TERRAIN_PITCH, MAX_TERRAIN_PITCH)
	var target_roll := clampf(float(sample.get("roll", 0.0)) * 1.38, -MAX_TERRAIN_ROLL, MAX_TERRAIN_ROLL)
	var rough := clampf(float(sample.get("roughness", 0.0)), 0.0, 1.0)
	var depth := clampf(float(sample.get("water_depth", 0.0)), 0.0, 1.0)
	var slope := float(sample.get("slope_along_heading", 0.0))
	var surface: StringName = sample.get("surface", &"flat")
	var material: Dictionary = sample.get("material", {})

	current_surface = surface
	terrain_roughness = rough
	water_depth = depth
	in_water = depth > 0.08

	var speed := velocity.length()
	var speed_ratio := clampf(speed / BASE_SPEED, 0.0, 1.0)

	# Wheeled car loses extra traction in deep snow/water and slides more on ice.
	var base_speed := float(material.get("speed_scale", 1.0))
	if surface == &"snow":
		base_speed *= 0.85
	elif surface == &"water":
		base_speed *= 0.88
	var slope_scale := clampf(1.0 - slope * 1.08, 0.62, 1.22)
	terrain_speed_scale = base_speed * slope_scale
	terrain_accel_scale = float(material.get("accel_scale", 1.0)) * (0.85 if surface == &"ice" else 1.0)
	terrain_turn_scale = float(material.get("turn_scale", 1.0))
	terrain_lateral_grip = float(material.get("lateral_grip", 1.0)) * (0.72 if surface == &"ice" else 1.0)

	terrain_elevation = lerpf(terrain_elevation, target_elev, clampf(delta * 12.0, 0.0, 1.0))
	terrain_pitch = lerpf(terrain_pitch, target_pitch, clampf(delta * 10.0, 0.0, 1.0))
	terrain_roll = lerpf(terrain_roll, target_roll, clampf(delta * 10.0, 0.0, 1.0))

	var pitch_delta := target_pitch - _prev_target_pitch
	if absf(pitch_delta) > 0.04 and speed > 6.0:
		_add_rock(Vector3(0.0, (-1.0 if pitch_delta < 0.0 else 1.0) * 1.55 * speed_ratio, clampf(target_roll * 0.07, -0.05, 0.05)))
	_prev_target_pitch = target_pitch

	# Bouncier wheeled suspension over potholes and rough terrain.
	var wobble_pitch := 0.0
	var wobble_roll := 0.0
	_bump_cooldown = maxf(0.0, _bump_cooldown - delta)
	if rough > 0.05 and speed > 4.0:
		_bump_phase += delta * lerpf(8.0, 20.0, speed_ratio)
		wobble_pitch = sin(_bump_phase) * 0.075 * rough * speed_ratio
		wobble_roll = cos(_bump_phase * 1.45) * 0.068 * rough * speed_ratio
		if _bump_cooldown <= 0.0:
			_bump_cooldown = lerpf(0.20, 0.09, speed_ratio)
			_add_rock(Vector3(cos(_bump_phase) * 0.35 * rough, (sin(_bump_phase * 2.1) * 0.6 + 0.4) * rough * speed_ratio * 1.75, cos(_bump_phase * 1.6) * 0.042 * rough * speed_ratio))

	if absf(target_elev) < 0.001 and absf(terrain_elevation) < 0.01:
		terrain_elevation = 0.0
	if absf(target_pitch) < 0.001 and absf(terrain_pitch) < 0.002 and is_zero_approx(wobble_pitch):
		terrain_pitch = 0.0
	if absf(target_roll) < 0.001 and absf(terrain_roll) < 0.002 and is_zero_approx(wobble_roll):
		terrain_roll = 0.0

	stack.set_terrain_pose(
		clampf(terrain_pitch + wobble_pitch, -MAX_TERRAIN_PITCH, MAX_TERRAIN_PITCH),
		clampf(terrain_roll + wobble_roll, -MAX_TERRAIN_ROLL, MAX_TERRAIN_ROLL),
		terrain_elevation,
		depth,
		stack.yaw
	)

	_ripple_cooldown = maxf(0.0, _ripple_cooldown - delta)
	if in_water and not _was_in_water:
		water_rippled.emit(position, maxf(speed_ratio, 0.30), true)
		_ripple_cooldown = 0.22
	elif in_water and _ripple_cooldown <= 0.0:
		_ripple_cooldown = lerpf(0.80, 0.18, speed_ratio)
		var rear := Vector2.DOWN.rotated(stack.yaw) * 5.0 * speed_ratio
		water_rippled.emit(position + Vector2(rear.x, rear.y * SQUASH), speed_ratio, speed_ratio > 0.72 and depth > 0.4)
	_was_in_water = in_water

	_surface_fx_cooldown = maxf(0.0, _surface_fx_cooldown - delta)
	var fx_id: StringName = material.get("effect", &"")
	if _surface_fx_cooldown <= 0.0 and fx_id != &"" and fx_id != &"water_ripple":
		var should_emit := (lateral_slip_speed > 5.0 or speed > 28.0) if fx_id == &"ice_skid" else (speed > 6.0)
		if should_emit:
			_surface_fx_cooldown = 0.12 if fx_id == &"ice_skid" else lerpf(0.30, 0.15, speed_ratio)
			var rear_dir := Vector2.DOWN.rotated(stack.yaw) * 6.0
			surface_fx_emitted.emit(fx_id, position + Vector2(rear_dir.x, rear_dir.y * SQUASH), clampf(speed_ratio, 0.35, 1.0))


func step_visuals(delta: float) -> void:
	if rock_pose == Vector3.ZERO and rock_velocity == Vector3.ZERO:
		return
	var time := delta * ROCK_FREQUENCY
	var decay := exp(-ROCK_DAMPING * delta)
	var wave := (rock_velocity + rock_pose * ROCK_DAMPING) / ROCK_FREQUENCY
	var next_pose := (rock_pose * cos(time) + wave * sin(time)) * decay
	rock_velocity = (wave * cos(time) - rock_pose * sin(time)) * ROCK_FREQUENCY * decay - next_pose * ROCK_DAMPING
	rock_pose = next_pose
	if rock_pose.length_squared() < 0.0004 and rock_velocity.length_squared() < 0.08:
		rock_pose = Vector3.ZERO
		rock_velocity = Vector3.ZERO
	body_visual.position = Vector2(rock_pose.x, rock_pose.y)
	body_visual.rotation = rock_pose.z


func _add_rock(impulse: Vector3) -> void:
	rock_velocity += impulse * ROCK_FREQUENCY
	rock_velocity = rock_velocity.clamp(Vector3(-150, -120, -4.5), Vector3(150, 120, 4.5))


func restore() -> void:
	velocity = Vector2.ZERO
	rock_pose = Vector3.ZERO
	rock_velocity = Vector3.ZERO
	current_surface = &"flat"
	terrain_elevation = 0.0
	terrain_pitch = 0.0
	terrain_roll = 0.0
	terrain_roughness = 0.0
	water_depth = 0.0
	in_water = false
	terrain_speed_scale = 1.0
	terrain_accel_scale = 1.0
	terrain_turn_scale = 1.0
	terrain_lateral_grip = 1.0
	lateral_slip_speed = 0.0
	_bump_phase = 0.0
	_bump_cooldown = 0.0
	_ripple_cooldown = 0.0
	_surface_fx_cooldown = 0.0
	_was_in_water = false
	_prev_target_pitch = 0.0
	body_visual.transform = Transform2D.IDENTITY
	stack.set_terrain_pose(0.0, 0.0, 0.0, 0.0, stack.yaw)
