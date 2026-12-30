class_name TruckActor
extends CharacterBody2D

# Controllable wheeled pickup. Its ply2d art is shared with the delivery scene.
# Uses TankStack so it inherits full 3D terrain pitch, roll, elevation, and water
# reflections, tuned with lighter suspension, faster road speed, deeper snow/water
# drag, and stronger ice drifting than the tracked tank.

signal water_rippled(point: Vector2, speed_ratio: float, splash: bool)
signal surface_fx_emitted(effect_id: StringName, point: Vector2, strength: float)

const Stack = preload("res://scripts/tank_stack.gd")
const SQUASH := 0.5
const SCALE := Stack.VOXEL_SIZE / 0.4
const FOOTPRINT_HALF_SIZE := Vector2(13.0, 28.8) * SCALE
const TERRAIN_CONTACT := Vector2(10.2, 17.3) * 0.707107 * SCALE
const TAIL_REACH := 26.4 * SCALE
const BASE_SPEED := 96.0
const WHEELBASE := 34.25 * SCALE
const REAR_AXLE_OFFSET := 17.78 * SCALE
const WHEEL_HALF_TRACK := 10.2 * SCALE
const WHEEL_RADIUS := 4.8 * SCALE
const STEERING_RATE := 4.0
const LOW_SPEED_STEER := 0.92
const HIGH_SPEED_STEER := 0.50
const REVERSE_SPEED_SCALE := 0.62
const ROCK_FREQUENCY := 25.0
const ROCK_DAMPING := 7.2
const MAX_TERRAIN_PITCH := 0.40
const MAX_TERRAIN_ROLL := 0.36

var body_visual := Node2D.new()
var stack: Stack
var hull: Stack  # Alias for parity with Tank / WaterZone helpers.
var _ground_shape := ConvexPolygonShape2D.new()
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
var steering_angle := 0.0

var rock_pose := Vector3.ZERO
var rock_velocity := Vector3.ZERO
var _bump_phase := 0.0
var _bump_cooldown := 0.0
var _ripple_cooldown := 0.0
var _surface_fx_cooldown := 0.0
var _was_in_water := false
var _prev_target_pitch := 0.0
var _yaw_rate := 0.0
var is_braking := false
var is_reversing := false


func _ready() -> void:
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	collision_layer = 2
	collision_mask = 1
	var col := CollisionShape2D.new()
	col.shape = _ground_shape
	add_child(col)

	body_visual.name = "BodyVisual"
	add_child(body_visual)

	stack = build_stack()
	stack.name = "TruckStack"
	body_visual.add_child(stack)
	hull = stack
	set_yaw(stack.yaw)


static func build_stack() -> Stack:
	var visual := Stack.new()
	visual.squash = SQUASH
	visual.height_shade = 0.09
	visual.shadow_color = Color(0.035, 0.07, 0.10, 0.42)
	var err := visual.load_vehicle("truck")
	assert(err == OK, "Could not load the pickup stack manifest")
	err = visual.load_front_wheels(WHEEL_HALF_TRACK, REAR_AXLE_OFFSET - WHEELBASE, roundi(2.0 * WHEEL_RADIUS / Stack.VOXEL_SIZE))
	assert(err == OK, "Could not load the pickup's steering wheel slices")
	visual.load_running_gear("truck")
	return visual


static func drive_input() -> Vector2:
	return Vector2(Input.get_axis(&"drive_left", &"drive_right"),
		Input.get_axis(&"drive_down", &"drive_up"))


func set_yaw(angle: float) -> void:
	stack.yaw = angle
	stack.sync_ground_footprint(_ground_shape, FOOTPRINT_HALF_SIZE)


func yaw_for(direction: Vector2) -> float:
	return Vector2(direction.x, direction.y / SQUASH).angle() + PI / 2


func drive(throttle: float, steer: float, speed_limit: float, delta: float,
		constrain: Callable = Callable()) -> bool:
	var old_yaw := stack.yaw
	var forward := Vector2.UP.rotated(old_yaw)
	var right := Vector2.RIGHT.rotated(old_yaw)
	# Integrate in the uncompressed ground plane. The bicycle model's origin is
	# the rear axle, while the actor's position is at the center of the body.
	var planar_velocity := Vector2(velocity.x, velocity.y / SQUASH)
	var signed_speed := planar_velocity.dot(forward)
	var limit_scale := smoothstep(21.0, BASE_SPEED, absf(signed_speed))
	var max_steer := lerpf(LOW_SPEED_STEER, HIGH_SPEED_STEER, limit_scale)
	steering_angle = move_toward(steering_angle, steer * max_steer, STEERING_RATE * delta)
	var tangent := tan(steering_angle)
	var steering_split := tangent * WHEEL_HALF_TRACK / WHEELBASE
	stack.set_front_wheel_angles(Vector2(atan2(tangent, 1.0 + steering_split),
		atan2(tangent, 1.0 - steering_split)))

	var cap := speed_limit * terrain_speed_scale
	var target_speed := throttle * cap * (REVERSE_SPEED_SCALE if throttle < 0.0 else 1.0)
	var rate := 135.0 * terrain_accel_scale
	if is_zero_approx(throttle):
		rate = 95.0
	elif target_speed * signed_speed < 0.0:
		# Opposite input brakes to a stop before it picks up speed in reverse.
		target_speed = 0.0
		rate = 225.0 * terrain_accel_scale
	is_braking = target_speed * signed_speed < -1.0
	signed_speed = move_toward(signed_speed, target_speed, rate * delta)
	is_reversing = signed_speed < -2.0
	var travel := signed_speed * delta

	var grip := clampf(terrain_lateral_grip, 0.0, 1.0)
	var turn := travel * tangent * terrain_turn_scale * lerpf(0.40, 1.0, grip) / WHEELBASE
	var midway := forward.rotated(turn * 0.5)
	var slip := (planar_velocity.dot(right) - _yaw_rate * REAR_AXLE_OFFSET) * (1.0 - grip)
	slip *= exp(-lerpf(1.6, 12.0, grip) * delta)
	lateral_slip_speed = absf(slip)
	var motion := midway * travel + (forward.rotated(turn) - forward) * REAR_AXLE_OFFSET
	motion += right * slip * delta
	var step_motion := Vector2(motion.x, motion.y * SQUASH)
	velocity = step_motion / delta
	var start := position
	var collision := move_and_collide(step_motion)
	var collided := collision != null
	if collided:
		velocity = Vector2.ZERO
	if constrain.is_valid():
		position = constrain.call(position)
	var step := position - start
	var actual_travel := Vector2(step.x, step.y / SQUASH).dot(midway)
	var progress := clampf(actual_travel / travel, 0.0, 1.0) if absf(travel) > 0.001 else 0.0
	turn *= progress
	if not is_zero_approx(turn):
		set_yaw(wrapf(old_yaw + turn, -PI, PI))
		if collided and test_move(global_transform, Vector2.ZERO, null, 0.01, true):
			set_yaw(old_yaw)
			turn = 0.0
	_yaw_rate = turn / delta

	var split := turn * WHEEL_HALF_TRACK
	var rear := Vector2(actual_travel + split, actual_travel - split)
	var front_across := turn * WHEELBASE
	var front := Vector2(Vector2(rear.x, front_across).length(), Vector2(rear.y, front_across).length())
	front *= signf(actual_travel)
	stack.advance_running_gear(Vector4(front.x, front.y, rear.x, rear.y), WHEEL_RADIUS)
	return collided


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
	elif in_water and speed > 2.5 and _ripple_cooldown <= 0.0:
		_ripple_cooldown = lerpf(0.38, 0.22, speed_ratio)
		var rear := Vector2.DOWN.rotated(stack.yaw) * 10.0 * speed_ratio
		water_rippled.emit(position + Vector2(rear.x, rear.y * SQUASH), speed_ratio, speed_ratio > 0.72 and depth > 0.4)
	_was_in_water = in_water

	_surface_fx_cooldown = maxf(0.0, _surface_fx_cooldown - delta)
	var fx_id: StringName = material.get("effect", &"")
	if _surface_fx_cooldown <= 0.0 and fx_id != &"" and fx_id != &"water_ripple":
		var should_emit := (lateral_slip_speed > 5.0 or speed > 28.0) if fx_id == &"ice_skid" else (speed > 6.0)
		if should_emit:
			_surface_fx_cooldown = 0.12 if fx_id == &"ice_skid" else lerpf(0.30, 0.15, speed_ratio)
			var rear_dir := Vector2.DOWN.rotated(stack.yaw) * 12.0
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
	steering_angle = 0.0
	_yaw_rate = 0.0
	is_braking = false
	is_reversing = false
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
	stack.set_running_gear_phase(Vector4.ZERO, Vector2.ZERO)
	stack.set_front_wheel_angles(Vector2.ZERO)
	stack.set_terrain_pose(0.0, 0.0, 0.0, 0.0, stack.yaw)
