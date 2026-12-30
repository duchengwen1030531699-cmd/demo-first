extends "res://addons/ply2d/SpriteStack2D.gd"

# Keep the stock slice renderer for level dry poses. Side impacts rotate all
# visible parts about the opposite tread, and terrain driving adds 3D hull
# pitch, roll, and elevation before projecting to the 2D isometric viewport.
# When reflection_pass is enabled, slices mirror vertically across the water
# plane so WaterZone can display a real-time distorted tank reflection.
var mount_height := 0.0
var contact_half_width := 14.0
var roll_side := Vector2.RIGHT
var roll_angle := 0.0

var tilt_yaw := 0.0
var terrain_pitch := 0.0
var terrain_roll := 0.0
var terrain_elevation := 0.0
var water_submerge := 0.0
var reflection_pass := false
var reflection_y_offset := 0.0


func set_contact_roll(side: Vector2, angle: float) -> void:
	if roll_side.is_equal_approx(side) and is_equal_approx(roll_angle, angle):
		return
	roll_side = side
	roll_angle = angle
	queue_redraw()


func set_terrain_pose(pitch: float, roll: float, elevation: float, submerge: float = 0.0,
		axis_yaw: float = tilt_yaw) -> void:
	if (is_equal_approx(terrain_pitch, pitch)
			and is_equal_approx(terrain_roll, roll)
			and is_equal_approx(terrain_elevation, elevation)
			and is_equal_approx(water_submerge, submerge)
			and is_equal_approx(tilt_yaw, axis_yaw)):
		return
	terrain_pitch = pitch
	terrain_roll = roll
	terrain_elevation = elevation
	water_submerge = clampf(submerge, 0.0, 1.0)
	tilt_yaw = axis_yaw
	queue_redraw()


func _has_custom_projection() -> bool:
	return (not is_zero_approx(roll_angle)
		or not is_zero_approx(terrain_pitch)
		or not is_zero_approx(terrain_roll)
		or not is_zero_approx(terrain_elevation)
		or reflection_pass)


func project_mount_point(point: Vector2, height: float) -> Vector2:
	if not _has_custom_projection():
		return point
	var flat := Vector2(point.x, (point.y + height) / squash)
	return _project_point(flat, height, false)


func _apply_terrain_tilt(flat: Vector2, height: float) -> Vector3:
	if is_zero_approx(terrain_pitch) and is_zero_approx(terrain_roll) and is_zero_approx(terrain_elevation):
		return Vector3(flat.x, flat.y, height)
	var fwd := Vector2.UP.rotated(tilt_yaw)
	var rgt := Vector2.RIGHT.rotated(tilt_yaw)
	var f := flat.dot(fwd)
	var r := flat.dot(rgt)
	var h := height

	# Pitch around hull right axis: positive pitch lifts the nose (f > 0).
	if not is_zero_approx(terrain_pitch):
		var cp := cos(terrain_pitch)
		var sp := sin(terrain_pitch)
		var nf := f * cp - h * sp
		var nh := f * sp + h * cp
		f = nf
		h = nh

	# Roll around hull forward axis: positive roll lifts the right tread (r > 0).
	if not is_zero_approx(terrain_roll):
		var cr := cos(terrain_roll)
		var sr := sin(terrain_roll)
		var nr := r * cr - h * sr
		var nh2 := r * sr + h * cr
		r = nr
		h = nh2

	var tilted_flat := fwd * f + rgt * r
	return Vector3(tilted_flat.x, tilted_flat.y, h + terrain_elevation)


func _project_point(flat: Vector2, height: float, for_shadow: bool) -> Vector2:
	var posed := _apply_terrain_tilt(flat, height)
	var p_flat := Vector2(posed.x, posed.y)
	var p_height := posed.z

	if not is_zero_approx(roll_angle):
		var distance_from_contact := contact_half_width + p_flat.dot(roll_side)
		var across := distance_from_contact * cos(roll_angle) - p_height * sin(roll_angle)
		var elevation := distance_from_contact * sin(roll_angle) + p_height * cos(roll_angle)
		p_flat += roll_side * (across - distance_from_contact)
		p_height = elevation

	if reflection_pass:
		# Mirror vertically across the water surface so higher slices reflect lower.
		return Vector2(p_flat.x, p_flat.y * squash + p_height * 0.85 + reflection_y_offset)

	if for_shadow:
		p_flat += shadow_offset * maxf(0.0, p_height - terrain_elevation)
		return Vector2(p_flat.x, p_flat.y * squash - terrain_elevation)

	return Vector2(p_flat.x, p_flat.y * squash - p_height)


func _draw() -> void:
	if not _has_custom_projection():
		super._draw()
		return
	if sheet == null or sheet.get_width() % slices != 0:
		return

	var width := float(sheet.get_width()) / slices
	var depth := float(sheet.get_height())
	var rect := Rect2(-width * 0.5, -depth * 0.5, width, depth)
	var flat_mount := Vector2(position.x, (position.y + mount_height) / squash)
	var step := spacing * spread
	var texture_axis_x := Vector2.RIGHT.rotated(yaw)
	var texture_axis_y := Vector2.DOWN.rotated(yaw)

	if shadow and not reflection_pass:
		var shadow_fade := 1.0 - water_submerge * 0.72
		if shadow_fade > 0.05:
			var stride := ceili(slices / 16.0)
			var base_a := clampf(shadow_color.a * shadow_fade, 0.0, 1.0)
			var opacity := 1.0 - pow(1.0 - base_a, 1.0 / ceilf(float(slices) / stride))
			_draw_layers(rect, flat_mount, texture_axis_x, texture_axis_y, step, stride, Color(shadow_color, opacity), true)
	_draw_layers(rect, flat_mount, texture_axis_x, texture_axis_y, step, 1, Color.WHITE, false)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_layers(rect: Rect2, flat_mount: Vector2, texture_x: Vector2, texture_y: Vector2,
		step: float, stride: int, tint: Color, for_shadow: bool) -> void:
	var base_point := _project_point(flat_mount, mount_height, for_shadow)
	var x_axis := _project_point(flat_mount + texture_x, mount_height, for_shadow) - base_point
	var y_axis := _project_point(flat_mount + texture_y, mount_height, for_shadow) - base_point
	var indices := range(slices - 1, -1, -stride) if reflection_pass else range(0, slices, stride)
	for layer: int in indices:
		var ground_slice := _project_point(flat_mount, mount_height + layer * step, for_shadow)
		var shade := 1.0 - height_shade * (1.0 - float(layer) / maxi(1, slices - 1))
		var layer_tint := tint if for_shadow else Color(shade, shade, shade)
		if reflection_pass:
			# Soften reflection brightness near the top (drawn furthest down in water).
			var ref_fade := lerpf(0.88, 0.42, float(layer) / maxi(1, slices - 1))
			layer_tint = Color(shade * 0.72, shade * 0.92, shade * 1.0, ref_fade)
		draw_set_transform_matrix(Transform2D(x_axis, y_axis, ground_slice - position))
		var region := Rect2(float(layer) * rect.size.x, 0.0, rect.size.x, rect.size.y)
		draw_texture_rect_region(sheet, rect, region, layer_tint)
