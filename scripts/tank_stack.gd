extends "res://addons/ply2d/SpriteStack2D.gd"

# Use ply2d horizontal strips. Vehicle texels are smaller than a map pixel,
# while terrain tilt and contact roll operate in the map's world units.
# When reflection_pass is enabled, slices mirror vertically across the water
# plane so WaterZone can display a real-time distorted tank reflection.
const VEHICLE_ASSETS := "res://assets/vehicles/wasteland/"
const VOXEL_SIZE := 0.4
const RUNNING_GEAR_SHADER := preload("res://shaders/ply_running_gear.gdshader")
const TRACK_LINK_LENGTH := 3.29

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
var plan_scale := Vector2.ONE
var wheel_turns := Vector4.ZERO
var belt_links := Vector2.ZERO
var front_wheel_angles := Vector2.ZERO

var _footprint_yaw := INF
var _gear_mask: Texture2D
var _hub_tex: Texture2D
var _gear_material: ShaderMaterial
var _front_wheel_sheet: Texture2D
var _front_axle := Vector2.ZERO
var _front_wheel_layers := 0


func load_vehicle(asset_name: String) -> Error:
	spacing = VOXEL_SIZE
	plan_scale = Vector2.ONE * VOXEL_SIZE
	return load_manifest(VEHICLE_ASSETS.path_join(asset_name + ".stack.json"))


func load_running_gear(gear_name: String) -> void:
	var paint := ShaderMaterial.new()
	paint.shader = RUNNING_GEAR_SHADER
	var mask := load(VEHICLE_ASSETS.path_join(gear_name + "_running_gear.png")) as Texture2D
	var hub := load(VEHICLE_ASSETS.path_join(gear_name + "_hub.png")) as Texture2D
	_attach_running_gear(mask, hub, paint)


func load_front_wheels(half_track: float, axle_y: float, layers: int) -> Error:
	var wheels := load(VEHICLE_ASSETS.path_join("truck_front_wheels_slices.png")) as Texture2D
	if wheels == null or sheet == null or wheels.get_size() != sheet.get_size():
		return ERR_INVALID_DATA
	_front_wheel_sheet = wheels
	_front_axle = Vector2(half_track, axle_y)
	_front_wheel_layers = layers
	queue_redraw()
	return OK


func set_front_wheel_angles(angles: Vector2) -> void:
	if front_wheel_angles.is_equal_approx(angles):
		return
	front_wheel_angles = angles
	if _front_wheel_sheet != null:
		queue_redraw()


func mirror_running_gear(source: Node2D, reflection_material: ShaderMaterial) -> void:
	_front_wheel_sheet = source._front_wheel_sheet
	_front_axle = source._front_axle
	_front_wheel_layers = source._front_wheel_layers
	front_wheel_angles = source.front_wheel_angles
	if source._gear_mask == null:
		return
	_attach_running_gear(source._gear_mask, source._hub_tex, reflection_material.duplicate() as ShaderMaterial)


func _attach_running_gear(mask: Texture2D, hub: Texture2D, paint: ShaderMaterial) -> void:
	if mask == null or hub == null:
		return
	_gear_mask = mask
	_hub_tex = hub
	_gear_material = paint
	paint.set_shader_parameter(&"running_gear", true)
	paint.set_shader_parameter(&"running_mask", mask)
	paint.set_shader_parameter(&"hub_texture", hub)
	material = paint


func advance_running_gear(wheel_distance: Vector4, radius: float, track_distance := Vector2.ZERO) -> void:
	var turns := wheel_turns + wheel_distance / (TAU * radius)
	var links := belt_links + track_distance / TRACK_LINK_LENGTH
	set_running_gear_phase(
		Vector4(fposmod(turns.x, 1), fposmod(turns.y, 1), fposmod(turns.z, 1), fposmod(turns.w, 1)),
		Vector2(fposmod(links.x, 1), fposmod(links.y, 1)))


func set_running_gear_phase(turns: Vector4, links: Vector2) -> void:
	if wheel_turns == turns and belt_links == links:
		return
	wheel_turns = turns
	belt_links = links
	if _gear_material != null:
		_gear_material.set_shader_parameter(&"wheel_turns", turns)
		_gear_material.set_shader_parameter(&"belt_links", links)


func sync_ground_footprint(shape: ConvexPolygonShape2D, half_size: Vector2) -> void:
	if is_equal_approx(_footprint_yaw, yaw):
		return
	_footprint_yaw = yaw
	var points := PackedVector2Array()
	for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var point := (half_size * corner).rotated(yaw)
		points.append(Vector2(point.x, point.y * squash))
	shape.points = points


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
	if not _has_custom_projection() and plan_scale == Vector2.ONE:
		super._draw()
		return
	if sheet == null or sheet.get_width() % slices != 0:
		return

	var width := float(sheet.get_width()) / slices
	var depth := float(sheet.get_height())
	var rect := Rect2(-width * 0.5, -depth * 0.5, width, depth)
	var flat_mount := Vector2(position.x, (position.y + mount_height) / squash)
	var step := spacing * maxf(0.1, spread + _spread_offset)
	var texture_axis_x := (Vector2.RIGHT * plan_scale.x).rotated(yaw)
	var texture_axis_y := (Vector2.DOWN * plan_scale.y).rotated(yaw)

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
	var front_wheels: Array[Transform2D] = []
	if _front_wheel_sheet != null:
		front_wheels.append(_front_wheel_transform(flat_mount, texture_x, texture_y, -1.0, front_wheel_angles.x, for_shadow))
		front_wheels.append(_front_wheel_transform(flat_mount, texture_x, texture_y, 1.0, front_wheel_angles.y, for_shadow))
	var indices := range(slices - 1, -1, -stride) if reflection_pass else range(0, slices, stride)
	for layer: int in indices:
		var ground_slice := _project_point(flat_mount, mount_height + layer * step, for_shadow)
		var shade := 1.0 - height_shade * (1.0 - float(layer) / maxi(1, slices - 1))
		var layer_tint := tint if for_shadow else Color(shade, shade, shade)
		if reflection_pass:
			# Soften reflection brightness near the top (drawn furthest down in water).
			var ref_fade := lerpf(0.88, 0.42, float(layer) / maxi(1, slices - 1))
			layer_tint = Color(shade * 0.72, shade * 0.92, shade * 1.0, ref_fade)
		var region := Rect2(float(layer) * rect.size.x, 0.0, rect.size.x, rect.size.y)
		if not front_wheels.is_empty() and layer < _front_wheel_layers:
			_draw_front_wheels(rect, region, front_wheels, ground_slice - position, layer_tint)
		draw_set_transform_matrix(Transform2D(x_axis, y_axis, ground_slice - position))
		draw_texture_rect_region(sheet, rect, region, layer_tint)


func _front_wheel_transform(flat_mount: Vector2, texture_x: Vector2, texture_y: Vector2,
		side: float, angle: float, for_shadow: bool) -> Transform2D:
	var pivot := Vector2(_front_axle.x * side, _front_axle.y).rotated(yaw)
	var origin := _project_point(flat_mount, mount_height, for_shadow)
	# Rotate each cutout in the ground plane about its axle, then apply the
	# same pitch, roll and projection as the rest of this horizontal slice.
	var shifted_mount := flat_mount + pivot - pivot.rotated(angle)
	var shifted_origin := _project_point(shifted_mount, mount_height, for_shadow)
	var right := _project_point(shifted_mount + texture_x.rotated(angle), mount_height, for_shadow) - shifted_origin
	var down := _project_point(shifted_mount + texture_y.rotated(angle), mount_height, for_shadow) - shifted_origin
	return Transform2D(right, down, shifted_origin - origin)


func _draw_front_wheels(rect: Rect2, region: Rect2, transforms: Array[Transform2D],
		slice_origin: Vector2, tint: Color) -> void:
	var half_frame := Vector2(rect.size.x * 0.5, rect.size.y)
	for index in transforms.size():
		var transform := transforms[index]
		transform.origin += slice_origin
		draw_set_transform_matrix(transform)
		var offset := Vector2(index * half_frame.x, 0.0)
		draw_texture_rect_region(_front_wheel_sheet, Rect2(rect.position + offset, half_frame),
			Rect2(region.position + offset, half_frame), tint)
