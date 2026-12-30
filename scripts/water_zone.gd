class_name WaterZone
extends Node2D

# Renders the animated pixel-art water surface, clipped PixelFX wake ripples,
# and real-time distorted tank reflections mirrored across the water plane.

const Tank = preload("res://scripts/tank_chassis.gd")
const Stack = preload("res://scripts/tank_stack.gd")
const Terrain = preload("res://scripts/terrain_field.gd")
const WATER_SHADER := preload("res://shaders/water_surface.gdshader")
const REFLECTION_SHADER := preload("res://shaders/water_reflection.gdshader")

var terrain: Terrain
var clip_mask := Polygon2D.new()
var surface := Polygon2D.new()
var reflections := Node2D.new()
var ripples := Node2D.new()
var _entries: Array[Dictionary] = []
var _reflection_material := ShaderMaterial.new()


func setup(terrain_field: Terrain, project_fn: Callable) -> void:
	terrain = terrain_field
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var polygon := terrain.water_polygon_screen(project_fn, 40)

	# Use a plain opaque Polygon2D mask with CLIP_CHILDREN_ONLY so shader
	# compatibility across GL Compatibility drivers never interferes with clipping.
	clip_mask.name = "WaterMask"
	clip_mask.polygon = polygon
	clip_mask.color = Color.WHITE
	clip_mask.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	add_child(clip_mask)

	var surface_material := ShaderMaterial.new()
	surface_material.shader = WATER_SHADER
	var center_screen: Vector2 = project_fn.call(Terrain.WATER_CENTER)
	var min_pt := polygon[0]
	var max_pt := polygon[0]
	for p in polygon:
		min_pt = min_pt.min(p)
		max_pt = max_pt.max(p)
	var screen_radii := (max_pt - min_pt) * 0.5
	surface_material.set_shader_parameter("water_center", center_screen)
	surface_material.set_shader_parameter("water_radii", screen_radii)

	surface.name = "WaterSurface"
	surface.polygon = polygon
	surface.material = surface_material
	clip_mask.add_child(surface)

	_reflection_material.shader = REFLECTION_SHADER

	reflections.name = "WaterReflections"
	clip_mask.add_child(reflections)

	ripples.name = "WaterRipples"
	clip_mask.add_child(ripples)


func register_tank(tank: Tank) -> void:
	var proxy := Node2D.new()
	proxy.name = "Reflection_%s" % tank.name
	proxy.visible = false
	reflections.add_child(proxy)

	var parts: Array[Stack] = []
	for source: Stack in [tank.hull, tank.barrel, tank.turret]:
		var copy := Stack.new()
		copy.name = "%sRef" % source.name
		copy.sheet = source.sheet
		copy.slices = source.slices
		copy.squash = source.squash
		copy.spacing = source.spacing
		copy.height_shade = source.height_shade
		copy.shadow = false
		copy.mount_height = source.mount_height
		copy.contact_half_width = source.contact_half_width
		copy.reflection_pass = true
		copy.reflection_y_offset = 4.0
		copy.material = _reflection_material
		proxy.add_child(copy)
		parts.append(copy)

	_entries.append({
		"tank": tank,
		"proxy": proxy,
		"parts": parts,
		"sources": [tank.hull, tank.barrel, tank.turret],
	})


func sync_reflections(world_at_fn: Callable) -> void:
	if terrain == null:
		return
	for entry in _entries:
		var tank: Tank = entry["tank"]
		var proxy: Node2D = entry["proxy"]
		var world_pos: Vector2 = world_at_fn.call(tank.position)
		var near := terrain.is_near_water(world_pos)
		proxy.visible = near
		if not near:
			continue
		proxy.position = tank.position + Vector2(0.0, 2.0)
		proxy.rotation = tank.body_visual.rotation
		var sources: Array = entry["sources"]
		var parts: Array = entry["parts"]
		for i in parts.size():
			var src: Stack = sources[i]
			var dst: Stack = parts[i]
			dst.sheet = src.sheet
			dst.yaw = src.yaw
			# Flip vertical mount offset across the water plane.
			dst.position = Vector2(src.position.x, -src.position.y * 0.45)
			dst.set_contact_roll(src.roll_side, src.roll_angle)
			dst.set_terrain_pose(src.terrain_pitch, src.terrain_roll,
				src.terrain_elevation, src.water_submerge, src.tilt_yaw)


func clear_ripples() -> void:
	for child in ripples.get_children():
		child.queue_free()


func has_visible_reflection_for(tank: Tank) -> bool:
	for entry in _entries:
		if entry["tank"] == tank:
			return (entry["proxy"] as Node2D).visible
	return false
