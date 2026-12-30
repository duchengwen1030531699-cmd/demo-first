extends CharacterBody2D

signal tread_landed(point: Vector2, strength: float)
signal water_rippled(point: Vector2, speed_ratio: float, splash: bool)
signal surface_fx_emitted(effect_id: StringName, point: Vector2, strength: float)

const Stack = preload("res://scripts/tank_stack.gd")
const SQUASH := 0.5
const GUN_HEIGHT := 10.0
const BARREL_REACH := 24.0
const HIT_RADIUS := 10.0
const ROCK_FREQUENCY := 22.0
const ROCK_DAMPING := 8.0
const SIDE_LIFT_RISE := 0.105
const SIDE_LIFT_FALL := 0.165
const SIDE_LIFT_MAX := 0.16
const MAX_TERRAIN_PITCH := 0.38
const MAX_TERRAIN_ROLL := 0.32

enum ImpactFace { FRONT, REAR, LEFT, RIGHT }

class HitReaction:
	var face: ImpactFace
	var push: Vector2
	var leverage: float
	var side_strength: float
	var remaining: float

var hull: Stack
var turret: Stack
var barrel: Stack
var body_visual := Node2D.new()
var footprint := CollisionShape2D.new()
var hostile := false
var wrecked := false
var gun_heading := Vector2.RIGHT
var recoil := 0.0
var hit_flash := 0.0
var damage_level := 0
var hull_skins: Array[Texture2D] = []
var rock_pose := Vector3.ZERO
var rock_velocity := Vector3.ZERO
var lift_clock := 0.0
var lift_peak := 0.0
var lift_sign := 0.0
var landing_impulse := Vector3.ZERO
var pending_reactions: Array[HitReaction] = []

# Terrain suspension & surface physics state (visual pose only; collision stays fixed).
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
var _bump_phase := 0.0
var _bump_cooldown := 0.0
var _ripple_cooldown := 0.0
var _surface_fx_cooldown := 0.0
var _was_in_water := false
var _prev_target_pitch := 0.0
var _target_elevation := 0.0
var _target_pitch := 0.0
var _target_roll := 0.0


func _ready() -> void:
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	var shape := RectangleShape2D.new()
	shape.size = Vector2(24, 15)
	footprint.shape = shape
	add_child(footprint)

	var prefix := "enemy" if hostile else "tank"
	hull = _load_stack("TankHull", "res://assets/%s_hull.stack.json" % prefix, true)
	hull_skins.append(hull.sheet)
	for level in [1, 2]:
		var skin := load("res://assets/%s_hull_damage_%d_slices.png" % [prefix, level]) as Texture2D
		hull_skins.append(skin)
	turret = _load_stack("TankTurret", "res://assets/%s_turret.stack.json" % prefix, false)
	barrel = _load_stack("TankBarrel", "res://assets/%s_barrel.stack.json" % prefix, false)
	turret.mount_height = GUN_HEIGHT - 3.0
	barrel.mount_height = turret.mount_height
	body_visual.name = "BodyVisual"
	add_child(body_visual)
	body_visual.add_child(hull)
	body_visual.add_child(barrel)
	body_visual.add_child(turret)
	set_gun_heading(gun_heading)


func drive(direction: Vector2, speed: float, delta: float) -> void:
	if direction != Vector2.ZERO:
		hull.yaw = rotate_toward(hull.yaw, yaw_for(direction), delta * 7.0 * terrain_turn_scale)
	var target_vel := direction * speed * terrain_speed_scale
	if terrain_lateral_grip >= 0.99:
		# Crisp stock response on concrete so existing combat/dodge timings stay exact.
		velocity = velocity.move_toward(target_vel, delta * 210.0 * terrain_accel_scale)
		lateral_slip_speed = 0.0
	else:
		# Top-down lateral-friction drift model (adapted from open-source Godot 4
		# DriftCarG4 lateral velocity decomposition): decompose strictly in
		# un-squashed space where fwd and rgt are orthonormal (fwd.dot(rgt) == 0),
		# then re-apply isometric SQUASH so velocity can never amplify diagonally.
		var accel := (210.0 if direction != Vector2.ZERO else 145.0) * terrain_accel_scale
		velocity = velocity.move_toward(target_vel, delta * accel)
		var fwd := Vector2.UP.rotated(hull.yaw)
		var rgt := Vector2.RIGHT.rotated(hull.yaw)
		var unsq := Vector2(velocity.x, velocity.y / SQUASH)
		var fwd_speed := unsq.dot(fwd)
		var lat_speed := unsq.dot(rgt)
		var damp := exp(-lerpf(2.2, 22.0, clampf(terrain_lateral_grip, 0.0, 1.0)) * delta)
		lat_speed *= damp
		lateral_slip_speed = absf(lat_speed) * 0.75
		var recombined := fwd * fwd_speed + rgt * lat_speed
		velocity = Vector2(recombined.x, recombined.y * SQUASH)
		velocity = velocity.limit_length(maxf(speed * terrain_speed_scale, 1.0) * 1.12)
	move_and_slide()


func apply_terrain(sample: Dictionary, delta: float) -> void:
	if wrecked:
		return
	var target_elev := float(sample.get("elevation", 0.0))
	var target_pitch := clampf(float(sample.get("pitch", 0.0)) * 1.35, -MAX_TERRAIN_PITCH, MAX_TERRAIN_PITCH)
	var target_roll := clampf(float(sample.get("roll", 0.0)) * 1.25, -MAX_TERRAIN_ROLL, MAX_TERRAIN_ROLL)
	var rough := clampf(float(sample.get("roughness", 0.0)), 0.0, 1.0)
	var depth := clampf(float(sample.get("water_depth", 0.0)), 0.0, 1.0)
	var slope := float(sample.get("slope_along_heading", 0.0))
	var surface: StringName = sample.get("surface", &"flat")
	var material: Dictionary = sample.get("material", {})

	current_surface = surface
	_target_elevation = target_elev
	_target_pitch = target_pitch
	_target_roll = target_roll
	terrain_roughness = rough
	water_depth = depth
	in_water = depth > 0.08

	var speed := velocity.length()
	var speed_ratio := clampf(speed / 51.0, 0.0, 1.0)

	# Combine material preset multipliers with slope torque (uphill drag / downhill assist).
	var slope_scale := clampf(1.0 - slope * 0.95, 0.65, 1.18)
	var base_speed := float(material.get("speed_scale", 1.0))
	terrain_speed_scale = base_speed * slope_scale
	terrain_accel_scale = float(material.get("accel_scale", 1.0))
	terrain_turn_scale = float(material.get("turn_scale", 1.0))
	terrain_lateral_grip = float(material.get("lateral_grip", 1.0))

	# Smooth suspension follow toward sampled ground pose (supports hills + craters).
	var elev_rate := clampf(delta * 11.0, 0.0, 1.0)
	var ang_rate := clampf(delta * 9.0, 0.0, 1.0)
	terrain_elevation = lerpf(terrain_elevation, target_elev, elev_rate)
	terrain_pitch = lerpf(terrain_pitch, target_pitch, ang_rate)
	terrain_roll = lerpf(terrain_roll, target_roll, ang_rate)

	# Tactile rim/bottoming jolt when crossing the crater lip or hill crest.
	var pitch_delta := target_pitch - _prev_target_pitch
	if absf(pitch_delta) > 0.045 and speed > 6.0 and lift_peak <= 0.0:
		var jolt_sign := -1.0 if pitch_delta < 0.0 else 1.0
		_add_rock(Vector3(0.0, jolt_sign * 1.1 * speed_ratio, clampf(target_roll * 0.05, -0.04, 0.04)))
	_prev_target_pitch = target_pitch

	# Bumpy / pothole / grass / snow vibration while moving.
	var wobble_pitch := 0.0
	var wobble_roll := 0.0
	_bump_cooldown = maxf(0.0, _bump_cooldown - delta)
	if rough > 0.06 and speed > 4.0:
		_bump_phase += delta * lerpf(6.0, 16.5, speed_ratio)
		wobble_pitch = sin(_bump_phase) * 0.055 * rough * speed_ratio
		wobble_roll = cos(_bump_phase * 1.37) * 0.048 * rough * speed_ratio
		if _bump_cooldown <= 0.0 and lift_peak <= 0.0:
			_bump_cooldown = lerpf(0.24, 0.11, speed_ratio)
			var vertical := (sin(_bump_phase * 2.1) * 0.55 + 0.35) * rough * speed_ratio
			var sway := cos(_bump_phase * 1.7) * 0.028 * rough * speed_ratio
			_add_rock(Vector3(cos(_bump_phase) * 0.25 * rough, vertical * 1.3, sway))

	# Snap tiny residual values back to exact zero so flat ground stays crisp.
	if absf(target_elev) < 0.001 and absf(terrain_elevation) < 0.01:
		terrain_elevation = 0.0
	if absf(target_pitch) < 0.001 and absf(terrain_pitch) < 0.002 and is_zero_approx(wobble_pitch):
		terrain_pitch = 0.0
	if absf(target_roll) < 0.001 and absf(terrain_roll) < 0.002 and is_zero_approx(wobble_roll):
		terrain_roll = 0.0

	var final_pitch := clampf(terrain_pitch + wobble_pitch, -MAX_TERRAIN_PITCH, MAX_TERRAIN_PITCH)
	var final_roll := clampf(terrain_roll + wobble_roll, -MAX_TERRAIN_ROLL, MAX_TERRAIN_ROLL)
	for part in [hull, turret, barrel]:
		part.set_terrain_pose(final_pitch, final_roll, terrain_elevation, depth, hull.yaw)

	# Emit water ripples & entry splash when wading.
	_ripple_cooldown = maxf(0.0, _ripple_cooldown - delta)
	if in_water and not _was_in_water:
		water_rippled.emit(position, maxf(speed_ratio, 0.35), true)
		_ripple_cooldown = 0.22
	elif in_water and _ripple_cooldown <= 0.0:
		var interval := lerpf(0.75, 0.20, speed_ratio)
		_ripple_cooldown = interval
		var rear := Vector2.DOWN.rotated(hull.yaw) * 6.0 * speed_ratio
		var wake_point := position + Vector2(rear.x, rear.y * SQUASH)
		water_rippled.emit(wake_point, speed_ratio, speed_ratio > 0.72 and depth > 0.4)
	_was_in_water = in_water

	# Emit biome surface particles (grass rustle, snow spray, ice skid shards).
	_surface_fx_cooldown = maxf(0.0, _surface_fx_cooldown - delta)
	var fx_id: StringName = material.get("effect", &"")
	if _surface_fx_cooldown <= 0.0 and fx_id != &"" and fx_id != &"water_ripple":
		var should_emit := false
		var fx_strength := speed_ratio
		if fx_id == &"ice_skid":
			should_emit = lateral_slip_speed > 5.5 or speed > 28.0
			fx_strength = clampf(maxf(lateral_slip_speed / 28.0, speed_ratio * 0.65), 0.35, 1.0)
		else:
			should_emit = speed > 6.0
		if should_emit:
			_surface_fx_cooldown = 0.14 if fx_id == &"ice_skid" else lerpf(0.32, 0.16, speed_ratio)
			var rear_dir := Vector2.DOWN.rotated(hull.yaw) * 7.0
			var fx_point := position + Vector2(rear_dir.x, rear_dir.y * SQUASH)
			surface_fx_emitted.emit(fx_id, fx_point, fx_strength)


func yaw_for(direction: Vector2) -> float:
	return Vector2(direction.x, direction.y / SQUASH).angle() + PI / 2


func gun_pivot() -> Vector2:
	return position - Vector2(0, GUN_HEIGHT)


func hit_center() -> Vector2:
	return position - Vector2(0, 7)


func set_gun_heading(heading: Vector2) -> void:
	gun_heading = heading
	turret.yaw = yaw_for(heading)
	turret.position = -Vector2(0, GUN_HEIGHT - 3.0)
	barrel.yaw = turret.yaw
	barrel.position = turret.position - _gun_axis(recoil)


func _gun_axis(length: float) -> Vector2:
	var axis := Vector2(0, -length).rotated(turret.yaw)
	return Vector2(axis.x, axis.y * SQUASH)


func muzzle() -> Vector2:
	return position + _local_muzzle()


func visual_muzzle() -> Vector2:
	return position + body_visual.transform * barrel.project_mount_point(_local_muzzle(), GUN_HEIGHT)


func _local_muzzle() -> Vector2:
	return barrel.position + _gun_axis(BARREL_REACH) - Vector2(0, 3.0)


func kick() -> void:
	recoil = 5.0
	set_gun_heading(gun_heading)


func step_visuals(delta: float) -> void:
	_step_hit_reactions(delta)
	_step_impact_pose(delta)
	if wrecked:
		return
	if recoil > 0.0:
		recoil = move_toward(recoil, 0.0, delta * 28.0)
		set_gun_heading(gun_heading)
	hit_flash = maxf(0.0, hit_flash - delta)
	var tint := Color(1.85, 1.45, 1.33) if hit_flash > 0.0 else Color.WHITE
	hull.modulate = tint
	turret.modulate = tint
	barrel.modulate = tint


func classify_impact(direction: Vector2) -> ImpactFace:
	# Undo the viewport squash before comparing against the hull's axes.
	var push := Vector2(direction.x, direction.y / SQUASH).normalized()
	var side := push.dot(Vector2.RIGHT.rotated(hull.yaw))
	var forward := push.dot(Vector2.UP.rotated(hull.yaw))
	if absf(side) > absf(forward) + 0.0001:
		return ImpactFace.LEFT if side > 0.0 else ImpactFace.RIGHT
	return ImpactFace.FRONT if forward <= 0.0 else ImpactFace.REAR


func react_to_hit(point: Vector2, direction: Vector2, delay: float = 0.0) -> void:
	var reaction := HitReaction.new()
	reaction.face = classify_impact(direction)
	reaction.push = direction.normalized()
	reaction.leverage = (point - hit_center()).cross(reaction.push) / HIT_RADIUS
	var unprojected_push := Vector2(direction.x, direction.y / SQUASH).normalized()
	reaction.side_strength = absf(unprojected_push.dot(Vector2.RIGHT.rotated(hull.yaw)))
	reaction.remaining = delay
	if delay > 0.0:
		pending_reactions.append(reaction)
	else:
		_begin_reaction(reaction)


func _step_hit_reactions(delta: float) -> void:
	for index in range(pending_reactions.size() - 1, -1, -1):
		var reaction := pending_reactions[index]
		reaction.remaining -= delta
		if reaction.remaining <= 0.0:
			pending_reactions.remove_at(index)
			_begin_reaction(reaction)


func _begin_reaction(reaction: HitReaction) -> void:
	hit_flash = 0.115
	var push := reaction.push
	var face := reaction.face
	var lateral := face == ImpactFace.LEFT or face == ImpactFace.RIGHT
	var lean := clampf(push.x * 0.65 + reaction.leverage * 0.45, -1.0, 1.0)
	if not lateral:
		var impulse := Vector3(push.x * 3.5, push.y * 3.5, 0.0)
		if lift_peak > 0.0:
			landing_impulse += impulse * 0.45
		else:
			_add_rock(impulse)
		return

	var rebound := Vector3(push.x * 2.9, push.y * 2.9, lean * 0.063)
	if lift_peak > 0.0:
		landing_impulse += rebound * 0.5
		return

	lift_sign = -1.0 if face == ImpactFace.LEFT else 1.0
	lift_peak = SIDE_LIFT_MAX * lerpf(0.72, 1.0, smoothstep(0.707, 1.0, reaction.side_strength))
	lift_clock = 0.0
	landing_impulse = rebound
	rock_pose = Vector3.ZERO
	rock_velocity = Vector3.ZERO
	body_visual.transform = Transform2D.IDENTITY


func _step_impact_pose(delta: float) -> void:
	if lift_peak > 0.0:
		lift_clock += delta
		if lift_clock < SIDE_LIFT_RISE + SIDE_LIFT_FALL:
			var curve := 0.0
			if lift_clock <= SIDE_LIFT_RISE:
				curve = sin(lift_clock / SIDE_LIFT_RISE * PI * 0.5)
			else:
				var descent := (lift_clock - SIDE_LIFT_RISE) / SIDE_LIFT_FALL
				curve = 1.0 - descent * descent
			_set_side_roll(lift_peak * curve)
			return

		var overrun := lift_clock - SIDE_LIFT_RISE - SIDE_LIFT_FALL
		var strength := lift_peak / SIDE_LIFT_MAX
		lift_peak = 0.0
		_set_side_roll(0.0)
		# Add a small downstroke on contact before the suspension oscillates back.
		_add_rock(landing_impulse + Vector3(0.0, 1.35 * strength, 0.0))
		landing_impulse = Vector3.ZERO
		_step_rock(overrun)
		var tread := Vector2.RIGHT.rotated(hull.yaw) * lift_sign * hull.contact_half_width
		tread_landed.emit(position + Vector2(tread.x, tread.y * SQUASH), strength)
		return
	_step_rock(delta)


func _set_side_roll(angle: float) -> void:
	var struck_side := Vector2.RIGHT.rotated(hull.yaw) * lift_sign
	hull.set_contact_roll(struck_side, angle)
	turret.set_contact_roll(struck_side, angle)
	barrel.set_contact_roll(struck_side, angle)


func _add_rock(impulse: Vector3) -> void:
	rock_velocity += impulse * ROCK_FREQUENCY
	rock_velocity = rock_velocity.clamp(Vector3(-150, -115, -4.3), Vector3(150, 115, 4.3))


func _step_rock(delta: float) -> void:
	if rock_pose == Vector3.ZERO and rock_velocity == Vector3.ZERO:
		return
	# Advance a damped spring without moving the live collision body or changing its heading.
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


func update_damage_skin(health: int, maximum: int) -> void:
	var level := 0
	if health < maximum:
		level = 2 if health * 2 <= maximum else 1
	if level != damage_level:
		damage_level = level
		hull.sheet = hull_skins[level]


func wreck() -> void:
	wrecked = true
	velocity = Vector2.ZERO
	footprint.set_deferred(&"disabled", true)
	hull.modulate = Color("#626775")
	turret.modulate = Color("#4b505b")
	barrel.modulate = turret.modulate
	turret.position += Vector2(2, 2)
	turret.yaw += 0.37
	barrel.position = turret.position - _gun_axis(recoil)
	barrel.yaw = turret.yaw


func restore() -> void:
	wrecked = false
	velocity = Vector2.ZERO
	hit_flash = 0.0
	recoil = 0.0
	rock_pose = Vector3.ZERO
	rock_velocity = Vector3.ZERO
	lift_clock = 0.0
	lift_peak = 0.0
	lift_sign = 0.0
	landing_impulse = Vector3.ZERO
	pending_reactions.clear()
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
	_target_elevation = 0.0
	_target_pitch = 0.0
	_target_roll = 0.0
	_set_side_roll(0.0)
	for part in [hull, turret, barrel]:
		part.set_terrain_pose(0.0, 0.0, 0.0, 0.0, hull.yaw)
	body_visual.transform = Transform2D.IDENTITY
	update_damage_skin(1, 1)
	hull.modulate = Color.WHITE
	turret.modulate = Color.WHITE
	barrel.modulate = Color.WHITE
	footprint.set_deferred(&"disabled", false)
	set_gun_heading(gun_heading)


func _load_stack(node_name: String, path: String, shadow: bool) -> Stack:
	var part := Stack.new()
	part.name = node_name
	part.squash = SQUASH
	part.spacing = 1.0
	part.shadow = shadow
	part.shadow_color = Color(0.035, 0.07, 0.10, 0.48)
	part.height_shade = 0.18
	var result := part.load_manifest(path)
	assert(result == OK, "Could not load stack: %s" % path)
	return part
