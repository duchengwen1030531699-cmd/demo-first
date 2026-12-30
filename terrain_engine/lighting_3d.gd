class_name Lighting3D
extends RefCounted

# Smooth, continuous 3D-oriented spotlight solver for Switchyard's 2.5D ply2d vehicles.
# Computes exact 3D headlamp positions and beam ray from the tilted/rolled/bumped
# chassis without discontinuous single-ray clamping. Real physical wall shadows
# are cast per-pixel by Godot's GPU 2D shadow pipeline (LightOccluder2D on cover
# obstacles + PointLight2D.shadow_enabled).


static func project_iso(p: Vector3, squash: float = 0.5) -> Vector2:
	return Vector2(p.x, p.y * squash - p.z)


static func solve_spotlight(
	actor: Node2D,
	hull: Node2D,
	offset_forward: float,
	beam_height: float,
	lamp_half_track: float,
	max_range: float,
	dip_angle: float,
	beam_lamp_offset: float,
	tex_max_dist: float,
	_terrain: Variant,
	_world_at_fn: Callable,
	squash: float = 0.5
) -> Dictionary:
	# 1) Query exact 3D points on the tilted, rolled, and suspension-bumping chassis.
	var l_3d: Vector3 = hull.call(&"body_point_3d", Vector2(-lamp_half_track, -offset_forward), beam_height)
	var r_3d: Vector3 = hull.call(&"body_point_3d", Vector2(lamp_half_track, -offset_forward), beam_height)
	var c_3d: Vector3 = hull.call(&"body_point_3d", Vector2(0.0, -offset_forward), beam_height)
	var m_3d := (l_3d + r_3d) * 0.5
	var f_raw: Vector3 = (hull.call(&"body_point_3d", Vector2(0.0, -(offset_forward + 10.0)), beam_height) as Vector3) - c_3d
	var u_raw: Vector3 = (hull.call(&"body_point_3d", Vector2(0.0, -offset_forward), beam_height + 10.0) as Vector3) - c_3d
	var f_3d := f_raw.normalized() if f_raw.length_squared() > 1e-6 else Vector3(0.0, -1.0, 0.0)
	var u_3d := u_raw.normalized() if u_raw.length_squared() > 1e-6 else Vector3(0.0, 0.0, 1.0)

	# 2) Smooth 3D headlight beam direction with realistic ~7° downward dip.
	var d_3d := (f_3d * cos(dip_angle) - u_3d * sin(dip_angle)).normalized()

	# 3) Build exact, continuous 2D affine transforms locked onto the 3D midpoint
	# of the twin lamps. Because the spotlight texture is anchored at (0, 0),
	# using an orthogonal width axis keeps the cone full at every slope/roll
	# angle while NEVER shifting its origin off the glowing front headlamps.
	var bv := actor.get(&"body_visual") as Node2D
	var bv_xform := bv.transform if bv != null else Transform2D.IDENTITY
	var p_left := actor.position + bv_xform * project_iso(l_3d, squash)
	var p_right := actor.position + bv_xform * project_iso(r_3d, squash)
	var p_mid := (p_left + p_right) * 0.5

	var p_end := actor.position + bv_xform * project_iso(m_3d + f_3d * max_range, squash)
	# Keep the horizontal heading strictly forward so north-facing downhill pitch
	# (f_3d.y < 0, d_3d.z < 0) can NEVER cancel out and reverse the beam backward.
	var fwd_flat := Vector2(f_3d.x, f_3d.y)
	if fwd_flat.length_squared() < 1e-4:
		fwd_flat = Vector2.UP
	else:
		fwd_flat = fwd_flat.normalized()
	var base_dir_screen := Vector2(fwd_flat.x, fwd_flat.y * squash)
	var pitch_len := clampf(1.0 + d_3d.z * 0.65, 0.62, 1.32)
	var pitch_y_tilt := clampf(-d_3d.z * 0.24, -0.18, 0.18)
	var beam_vec := (base_dir_screen + Vector2(0.0, pitch_y_tilt)) * (max_range * pitch_len)
	var y_axis := -beam_vec / tex_max_dist
	if y_axis.length_squared() < 0.002:
		y_axis = -(p_end - p_mid) / tex_max_dist

	var fwd_unit := (-y_axis).normalized()
	var perp := Vector2(-fwd_unit.y, fwd_unit.x)
	var base_width := max_range / tex_max_dist
	var x_axis := perp * (base_width * 0.76)

	# Smooth continuous brightness attenuation from true 3D pitch angle:
	# slightly brighter when aiming down into the road, softer when pointing up.
	var ground_energy_scale := clampf(1.0 - d_3d.z * 0.85, 0.55, 1.32)

	return {
		"left_light_transform": Transform2D(x_axis, y_axis, p_left),
		"right_light_transform": Transform2D(x_axis, y_axis, p_right),
		# Volumetric near-lens air cones for crisp night atmosphere without poking far past walls.
		"left_haze_transform": Transform2D(x_axis, y_axis * 0.40, p_left),
		"right_haze_transform": Transform2D(x_axis, y_axis * 0.40, p_right),
		"ground_energy_scale": ground_energy_scale,
		"air_energy_scale": clampf(1.0 + d_3d.z * 0.4, 0.75, 1.25),
	}
