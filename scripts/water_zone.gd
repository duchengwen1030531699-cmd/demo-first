class_name WaterZone
extends Node2D

# Renders all animated pixel-art water basins defined in the terrain manifest,
# each with its own clipped WaterSurface shader, WaterRipples container, and
# real-time distorted tank reflection proxies.

const Tank = preload("res://scripts/tank_chassis.gd")
const Stack = preload("res://scripts/tank_stack.gd")
const Terrain = preload("res://scripts/terrain_field.gd")
const WATER_SHADER := preload("res://shaders/water_surface.gdshader")
const REFLECTION_SHADER := preload("res://shaders/water_reflection.gdshader")

var terrain: Terrain
var ripples: Node2D  # Convenience pointer to the first pond's ripple container.
var _ponds: Array[Dictionary] = []
var _registered_tanks: Array[Tank] = []
var _reflection_material := ShaderMaterial.new()


func setup(terrain_field: Terrain, project_fn: Callable) -> void:
	terrain = terrain_field
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_reflection_material.shader = REFLECTION_SHADER
	ripples = null
	_ponds.clear()

	var zones := terrain.water_zones()
	var polygons := terrain.water_polygons_screen(project_fn, 64)
	for i in zones.size():
		var zone := zones[i]
		var polygon := polygons[i]
		var clip_mask := Polygon2D.new()
		clip_mask.name = "WaterMask_%d" % i
		clip_mask.polygon = polygon
		clip_mask.color = Color.WHITE
		clip_mask.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
		add_child(clip_mask)

		var surface_material := ShaderMaterial.new()
		surface_material.shader = WATER_SHADER
		var center_arr: Array = zone.get("center", [0, 0])
		var radii_arr: Array = zone.get("radii", [1, 1])
		var is_org := bool(zone.get("organic", false))
		var seed_val := float(zone.get("seed", 1.0))
		var amp := float(zone.get("irregularity", 1.0)) if is_org else 0.0
		surface_material.set_shader_parameter("water_center", Vector2(float(center_arr[0]), float(center_arr[1])))
		surface_material.set_shader_parameter("water_radii", Vector2(float(radii_arr[0]), float(radii_arr[1])))
		surface_material.set_shader_parameter("viewport_origin", terrain.viewport_origin)
		surface_material.set_shader_parameter("squash", terrain.squash)
		surface_material.set_shader_parameter("organic_phases", Terrain.organic_phases(seed_val))
		surface_material.set_shader_parameter("organic_amp", amp)
		var style := str(zone.get("water_style", "pond"))
		match style:
			"puddle":
				# Calm static inland rainwater puddle: no moving wave bands, no sea foam.
				surface_material.set_shader_parameter("shallow_color", Color(0.24, 0.34, 0.36, 0.44))
				surface_material.set_shader_parameter("mid_color", Color(0.18, 0.28, 0.31, 0.60))
				surface_material.set_shader_parameter("deep_color", Color(0.14, 0.23, 0.26, 0.72))
				surface_material.set_shader_parameter("edge_color", Color(0.29, 0.38, 0.38, 0.58))
				surface_material.set_shader_parameter("wave_speed", 0.0)
				surface_material.set_shader_parameter("caustic_strength", 0.0)
				surface_material.set_shader_parameter("foam_strength", 0.0)
				surface_material.set_shader_parameter("glint_strength", 0.0)
			"marsh":
				# Quiet mossy marsh pond with muted green-teal tint & ultra-slow dappling.
				surface_material.set_shader_parameter("shallow_color", Color(0.22, 0.36, 0.33, 0.48))
				surface_material.set_shader_parameter("mid_color", Color(0.16, 0.29, 0.28, 0.68))
				surface_material.set_shader_parameter("deep_color", Color(0.10, 0.21, 0.22, 0.80))
				surface_material.set_shader_parameter("caustic_color", Color(0.42, 0.58, 0.52, 1.0))
				surface_material.set_shader_parameter("edge_color", Color(0.32, 0.44, 0.37, 0.62))
				surface_material.set_shader_parameter("wave_speed", 0.22)
				surface_material.set_shader_parameter("caustic_strength", 0.10)
				surface_material.set_shader_parameter("foam_strength", 0.15)
				surface_material.set_shader_parameter("glint_strength", 0.06)
			_:
				# Calm freshwater pond: soft inland teal, subtle slow underwater light dapple.
				surface_material.set_shader_parameter("shallow_color", Color(0.21, 0.39, 0.43, 0.46))
				surface_material.set_shader_parameter("mid_color", Color(0.16, 0.32, 0.38, 0.66))
				surface_material.set_shader_parameter("deep_color", Color(0.11, 0.24, 0.31, 0.78))
				surface_material.set_shader_parameter("caustic_color", Color(0.48, 0.68, 0.70, 1.0))
				surface_material.set_shader_parameter("edge_color", Color(0.34, 0.49, 0.50, 0.62))
				surface_material.set_shader_parameter("wave_speed", 0.28)
				surface_material.set_shader_parameter("caustic_strength", 0.14)
				surface_material.set_shader_parameter("foam_strength", 0.18)
				surface_material.set_shader_parameter("glint_strength", 0.10)

		var surface := Polygon2D.new()
		surface.name = "WaterSurface_%d" % i
		surface.polygon = polygon
		surface.material = surface_material
		clip_mask.add_child(surface)

		var reflections := Node2D.new()
		reflections.name = "WaterReflections_%d" % i
		clip_mask.add_child(reflections)

		var pond_ripples := Node2D.new()
		pond_ripples.name = "WaterRipples_%d" % i
		clip_mask.add_child(pond_ripples)
		if i == 0:
			ripples = pond_ripples

		_ponds.append({
			"index": i,
			"clip_mask": clip_mask,
			"reflections": reflections,
			"ripples": pond_ripples,
			"entries": [],
		})


func pond_count() -> int:
	return _ponds.size()


func ripples_for(world_pos: Vector2) -> Node2D:
	if _ponds.is_empty():
		return null
	var idx := terrain.water_zone_index_at(world_pos)
	if idx >= 0 and idx < _ponds.size():
		return _ponds[idx]["ripples"]
	return _ponds[0]["ripples"]


func register_tank(tank: Tank) -> void:
	_registered_tanks.append(tank)
	for pond in _ponds:
		var proxy := Node2D.new()
		proxy.name = "Reflection_%s" % tank.name
		proxy.visible = false
		(pond["reflections"] as Node2D).add_child(proxy)

		var parts: Array[Stack] = []
		for source: Stack in [tank.hull, tank.barrel, tank.turret]:
			var copy := Stack.new()
			copy.name = "%sRef" % source.name
			copy.sheet = source.sheet
			copy.slices = source.slices
			copy.squash = source.squash
			copy.spacing = source.spacing
			copy.plan_scale = source.plan_scale
			copy.height_shade = source.height_shade
			copy.shadow = false
			copy.mount_height = source.mount_height
			copy.contact_half_width = source.contact_half_width
			copy.reflection_pass = true
			copy.reflection_y_offset = 4.0
			copy.material = _reflection_material
			copy.mirror_running_gear(source, _reflection_material)
			proxy.add_child(copy)
			parts.append(copy)

		(pond["entries"] as Array).append({
			"kind": "stack",
			"tank": tank,
			"proxy": proxy,
			"parts": parts,
			"sources": [tank.hull, tank.barrel, tank.turret],
		})


func register_truck(truck: Node2D) -> void:
	var src: Stack = truck.get("stack")
	if src == null:
		return
	for pond in _ponds:
		var proxy := Node2D.new()
		proxy.name = "Reflection_%s" % truck.name
		proxy.visible = false
		(pond["reflections"] as Node2D).add_child(proxy)
		var copy := Stack.new()
		copy.name = "TruckRef"
		copy.sheet = src.sheet
		copy.slices = src.slices
		copy.squash = src.squash
		copy.spacing = src.spacing
		copy.plan_scale = src.plan_scale
		copy.height_shade = src.height_shade
		copy.shadow = false
		copy.reflection_pass = true
		copy.reflection_y_offset = 4.0
		copy.material = _reflection_material
		copy.mirror_running_gear(src, _reflection_material)
		proxy.add_child(copy)
		(pond["entries"] as Array).append({
			"kind": "stack",
			"tank": truck,
			"proxy": proxy,
			"parts": [copy],
			"sources": [src],
		})


func register_walker(walker: Node2D) -> void:
	var src: Sprite2D = walker.get("sprite")
	if src == null:
		return
	for pond in _ponds:
		var proxy := Node2D.new()
		proxy.name = "Reflection_%s" % walker.name
		proxy.visible = false
		(pond["reflections"] as Node2D).add_child(proxy)
		var copy := Sprite2D.new()
		copy.name = "WalkerRef"
		copy.texture = src.texture
		copy.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		copy.hframes = src.hframes
		copy.vframes = src.vframes
		copy.flip_v = true
		copy.offset = Vector2(0.0, 9.0)
		copy.material = _reflection_material
		proxy.add_child(copy)
		(pond["entries"] as Array).append({
			"kind": "sprite",
			"tank": walker,
			"proxy": proxy,
			"sprite": copy,
			"source": src,
		})


func sync_reflections(world_at_fn: Callable) -> void:
	if terrain == null:
		return
	for pond in _ponds:
		var idx: int = pond["index"]
		for entry: Dictionary in pond["entries"]:
			var actor: Node2D = entry["tank"]
			var proxy: Node2D = entry["proxy"]
			var world_pos: Vector2 = world_at_fn.call(actor.position)
			var near := terrain.is_near_water_zone(idx, world_pos)
			proxy.visible = near
			if not near:
				continue
			proxy.position = actor.position + Vector2(0.0, 2.0)
			if str(entry.get("kind", "stack")) == "sprite":
				var src_sp: Sprite2D = entry["source"]
				var dst_sp: Sprite2D = entry["sprite"]
				dst_sp.frame_coords = src_sp.frame_coords
				continue
			var bv := actor.get("body_visual") as Node2D
			proxy.rotation = bv.rotation if bv != null else 0.0
			var sources: Array = entry["sources"]
			var parts: Array = entry["parts"]
			for i in parts.size():
				var src: Stack = sources[i]
				var dst: Stack = parts[i]
				dst.sheet = src.sheet
				dst.yaw = src.yaw
				dst.position = src.position
				dst.set_running_gear_phase(src.wheel_turns, src.belt_links)
				dst.set_front_wheel_angles(src.front_wheel_angles)
				dst.set_contact_roll(src.roll_side, src.roll_angle)
				dst.set_terrain_pose(src.terrain_pitch, src.terrain_roll,
					src.terrain_elevation, src.water_submerge, src.tilt_yaw)


func clear_ripples() -> void:
	for pond in _ponds:
		for child in (pond["ripples"] as Node2D).get_children():
			child.queue_free()


func has_visible_reflection_for(tank: Tank) -> bool:
	for pond in _ponds:
		for entry: Dictionary in pond["entries"]:
			if entry["tank"] == tank and (entry["proxy"] as Node2D).visible:
				return true
	return false
