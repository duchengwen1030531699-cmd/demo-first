class_name ObstacleBuilder
extends RefCounted

# Reusable Y-sorted isometric cover obstacle builder.
# Reads the `obstacles` array parsed by TerrainFieldEngine and creates
# StaticBody2D colliders (collision_layer = 1) plus visuals inside `$Yard`.
#
const TerrainEngine = preload("res://terrain_engine/terrain_field.gd")
const OBSTACLE_SHADER := preload("res://shaders/iso_obstacle.gdshader")

static var _face_materials: Dictionary = {}


static func _get_face_material(key: String, normal: Vector3, top_grazing: float) -> ShaderMaterial:
	if _face_materials.has(key):
		return _face_materials[key]
	var mat := ShaderMaterial.new()
	mat.shader = OBSTACLE_SHADER
	mat.set_shader_parameter(&"face_normal", normal)
	mat.set_shader_parameter(&"top_grazing", top_grazing)
	_face_materials[key] = mat
	return mat

const THEMES := {
	"concrete": [Color("#7f8c82"), Color("#4d5956"), Color("#374345"), Color("#b2bcad")],
	"snow": [Color("#d9ebf0"), Color("#8ea8b5"), Color("#6b8391"), Color("#f2fafc")],
	"ice": [Color("#a8dced"), Color("#5d93ad"), Color("#42728a"), Color("#dcf6fc")],
	"rock": [Color("#857b6c"), Color("#595148"), Color("#403a35"), Color("#b3a58f")],
	"ruin": [Color("#8e8372"), Color("#655b4e"), Color("#4e453e"), Color("#ada08a")],
	"ruin_snow": [Color("#a0aaa5"), Color("#727b78"), Color("#535b5e"), Color("#c2c8bd")],
}


class IsometricBoxVisual extends Node2D:
	var half_size := Vector2(12, 7)
	var height := 14.0
	var squash := 0.5
	var palette: Array = []
	var anchor_offset := Vector2.ZERO
	var wear_pattern := 0
	var theme_id := "concrete"
	var _right_face: Node2D
	var _left_face: Node2D
	var _top_face: Node2D

	func _ready() -> void:
		light_mask = 1
		_right_face = Node2D.new()
		_right_face.name = "RightFace"
		_right_face.light_mask = 4
		_right_face.material = ObstacleBuilder._get_face_material("right", Vector3(0.4472, 0.8944, 0.0), 0.15)
		_right_face.draw.connect(_draw_right_face)
		add_child(_right_face)

		_left_face = Node2D.new()
		_left_face.name = "LeftFace"
		_left_face.light_mask = 4
		_left_face.material = ObstacleBuilder._get_face_material("left", Vector3(-0.4472, 0.8944, 0.0), 0.15)
		_left_face.draw.connect(_draw_left_face)
		add_child(_left_face)

		_top_face = Node2D.new()
		_top_face.name = "TopFace"
		_top_face.light_mask = 4
		_top_face.material = ObstacleBuilder._get_face_material("top", Vector3(0.0, 0.0, 1.0), 0.32)
		_top_face.draw.connect(_draw_top_face)
		add_child(_top_face)

	func _geometry() -> Dictionary:
		var hx := half_size.x
		var hy := half_size.y
		var corners := [Vector2(-hx, -hy), Vector2(hx, -hy), Vector2(hx, hy), Vector2(-hx, hy)]
		var pts_base := PackedVector2Array()
		var pts_top := PackedVector2Array()
		for corner: Vector2 in corners:
			pts_base.append(_iso(corner - anchor_offset, 0.0))
			pts_top.append(_iso(corner - anchor_offset, height))
		return {"base": pts_base, "top": pts_top}

	func _draw() -> void:
		var g := _geometry()
		var pts_base: PackedVector2Array = g["base"]
		# Cast subtle ground shadow.
		draw_colored_polygon(PackedVector2Array([
			pts_base[0] + Vector2(3, 2),
			pts_base[1] + Vector2(5, 3),
			pts_base[2] + Vector2(5, 3),
			pts_base[3] + Vector2(2, 2),
		]), Color(0.05, 0.08, 0.11, 0.36))
		# Grounded rubble / ash skirt along the front-facing base edges.
		var skirt_color := (palette[2] as Color).darkened(0.35)
		skirt_color.a = 0.62
		draw_colored_polygon(PackedVector2Array([
			pts_base[1] + Vector2(2, 1),
			pts_base[2] + Vector2(0, 2.5),
			pts_base[3] + Vector2(-2, 1),
			pts_base[3],
			pts_base[2],
			pts_base[1],
		]), skirt_color)

	func _draw_right_face() -> void:
		var g := _geometry()
		var pts_base: PackedVector2Array = g["base"]
		var pts_top: PackedVector2Array = g["top"]
		_right_face.draw_colored_polygon(PackedVector2Array([pts_top[1], pts_top[2], pts_base[2], pts_base[1]]), palette[1])
		if wear_pattern > 0:
			_draw_wear_on(_right_face, pts_top[1], pts_top[2], palette[1], 0.19)
			_draw_base_weathering_on(_right_face, pts_base[1], pts_base[2], palette[1])

	func _draw_left_face() -> void:
		var g := _geometry()
		var pts_base: PackedVector2Array = g["base"]
		var pts_top: PackedVector2Array = g["top"]
		_left_face.draw_colored_polygon(PackedVector2Array([pts_top[2], pts_top[3], pts_base[3], pts_base[2]]), palette[2])
		if wear_pattern > 0:
			_draw_wear_on(_left_face, pts_top[2], pts_top[3], palette[2], 0.45)
			_draw_base_weathering_on(_left_face, pts_base[2], pts_base[3], palette[2])

	func _draw_top_face() -> void:
		var g := _geometry()
		var pts_top: PackedVector2Array = g["top"]
		_top_face.draw_colored_polygon(pts_top, palette[0])
		if theme_id == "snow" or theme_id == "ruin_snow":
			# Subtle snowdrift cap hugging the upper-left bevel rim.
			_top_face.draw_colored_polygon(PackedVector2Array([
				pts_top[0],
				pts_top[1],
				pts_top[1].lerp(pts_top[2], 0.32),
				pts_top[0].lerp(pts_top[3], 0.42),
			]), Color("#e2eef0"))
		# Crisp lit bevel rim
		_top_face.draw_polyline(PackedVector2Array([pts_top[0], pts_top[1], pts_top[2], pts_top[3], pts_top[0]]), palette[3], 1.0)
		if wear_pattern > 0:
			var chipped_at := pts_top[2].lerp(pts_top[3], 0.23 + 0.15 * (wear_pattern % 3))
			_top_face.draw_line(chipped_at + Vector2(-2, -1), chipped_at + Vector2(2, 1), palette[2], 1.0)
			if theme_id.begins_with("ruin"):
				_draw_rebar_stubs_on(_top_face, pts_top[0], pts_top[1], pts_top[2])

	func _draw_base_weathering_on(target: Node2D, a: Vector2, b: Vector2, color: Color) -> void:
		var soot := color.darkened(0.42)
		soot.a = 0.55
		target.draw_colored_polygon(PackedVector2Array([
			a + Vector2(0, -3),
			b + Vector2(0, -3),
			b,
			a,
		]), soot)
		# Vertical concrete panel seam
		var mid := a.lerp(b, 0.52).round()
		target.draw_line(mid + Vector2(0, -height + 3), mid + Vector2(0, -1), color.darkened(0.28), 1.0)
		# Small rust streak on weathered ruins
		if wear_pattern % 2 == 1:
			var rust_x := a.lerp(b, 0.30).round()
			target.draw_line(rust_x + Vector2(0, -height + 6), rust_x + Vector2(0, -height + 11), Color(0.44, 0.24, 0.16, 0.72), 1.0)

	func _draw_rebar_stubs_on(target: Node2D, p0: Vector2, p1: Vector2, p2: Vector2) -> void:
		var rebar_col := Color("#3b332e")
		var stub_a := p0.lerp(p1, 0.35 + 0.12 * (wear_pattern % 3)).round()
		target.draw_line(stub_a, stub_a + Vector2(0, -3), rebar_col, 1.0)
		if wear_pattern % 2 == 0:
			var stub_b := p1.lerp(p2, 0.28).round()
			target.draw_line(stub_b, stub_b + Vector2(1, -2), rebar_col, 1.0)

	func _draw_wear_on(target: Node2D, a: Vector2, b: Vector2, color: Color, offset: float) -> void:
		var edge := b - a
		var notch := a + edge * fposmod(offset + wear_pattern * 0.21, 0.55) + edge * 0.18
		target.draw_line(a + Vector2(0, 4), b + Vector2(0, 4), color.darkened(0.22), 1.0)
		target.draw_line(a + Vector2(0, height - 4), b + Vector2(0, height - 4), color.darkened(0.29), 1.0)
		target.draw_polyline(PackedVector2Array([
			notch.round() + Vector2(0, 3), notch.round() + Vector2(1, 7),
			notch.round() + Vector2(-1, 10), notch.round() + Vector2(1, 15),
		]), color.darkened(0.45), 1.0)
		target.draw_line(notch.round() + Vector2(-1, 10), notch.round() + Vector2(-4, 11), color.darkened(0.34), 1.0)

	func _iso(world_delta: Vector2, z: float) -> Vector2:
		return Vector2(world_delta.x - world_delta.y, (world_delta.x + world_delta.y) * squash - z)


static func build_obstacles(terrain: TerrainEngine, parent: Node2D, project_fn: Callable) -> Array[Node2D]:
	var built: Array[Node2D] = []
	for obs in terrain.obstacles:
		var obs_type := str(obs.get("type", ""))
		if obs_type == "wall_segment":
			built.append_array(_build_wall_segments(obs, terrain.squash, parent, project_fn))
		elif obs_type == "bunker_block" or obs_type == "rock_barrier":
			built.append(_build_block(obs, terrain.squash, parent, project_fn))
	return built


static func _build_wall_segments(obs: Dictionary, squash: float, parent: Node2D, project_fn: Callable) -> Array[Node2D]:
	var nodes: Array[Node2D] = []
	var id := str(obs.get("id", "Wall"))
	var center_arr: Array = obs.get("center", [0, 0])
	var origin := Vector2(float(center_arr[0]), float(center_arr[1]))
	var axis := str(obs.get("axis", "x"))
	var count := int(obs.get("segments", 3))
	var step_len := TerrainEngine.WALL_SEG_LENGTH
	var half_thick := TerrainEngine.WALL_SEG_THICKNESS * 0.5
	var start_offset := -float(count - 1) * 0.5 * step_len

	for i in count:
		var seg_center := origin + (Vector2(start_offset + i * step_len, 0.0) if axis == "x" else Vector2(0.0, start_offset + i * step_len))
		var body := StaticBody2D.new()
		body.name = "%s_%d" % [id, i + 1]
		body.collision_layer = 1
		body.collision_mask = 0
		# Anchor Y-sort at the front-bottom edge where the wall meets the ground.
		var anchor_world := seg_center + Vector2(half_thick if axis == "y" else 0.0, half_thick if axis == "x" else 0.0)
		var seg_pos: Vector2 = project_fn.call(anchor_world)
		body.position = seg_pos

		var hw := step_len * 0.5 if axis == "x" else half_thick
		var hh := half_thick if axis == "x" else step_len * 0.5
		var visual := IsometricBoxVisual.new()
		visual.light_mask = 4
		visual.half_size = Vector2(hw, hh)
		visual.anchor_offset = anchor_world - seg_center
		visual.height = float(obs.get("height", 18.0))
		visual.squash = squash
		visual.palette = THEMES["ruin"]
		visual.theme_id = "ruin"
		visual.wear_pattern = i + 1

		var visual_root := Node2D.new()
		visual_root.name = "%s_Visual" % body.name
		visual_root.position = seg_pos
		visual_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		visual_root.add_child(visual)

		var poly := CollisionPolygon2D.new()
		var verts := PackedVector2Array()
		for corner: Vector2 in [Vector2(-hw, -hh), Vector2(hw, -hh), Vector2(hw, hh), Vector2(-hw, hh)]:
			verts.append((project_fn.call(seg_center + corner) as Vector2) - seg_pos)
		poly.polygon = verts
		body.add_child(poly)
		_add_occluder(body, verts)
		var seg_rect := Rect2(seg_center - Vector2(hw, hh), Vector2(hw * 2.0, hh * 2.0))
		body.set_meta(&"world_rect", seg_rect)
		body.set_meta(&"visual_root", visual_root)
		body.set_meta(&"visual", visual)
		body.set_meta(&"anchor_screen", seg_pos)
		body.set_meta(&"half_screen", Vector2(hw + hh + 6.0, (hw + hh) * squash + visual.height + 6.0))
		parent.add_child(body)
		parent.add_child(visual_root)
		nodes.append(body)
	return nodes


static func _build_block(obs: Dictionary, squash: float, parent: Node2D, project_fn: Callable) -> Node2D:
	var id := str(obs.get("id", "Bunker"))
	var center_arr: Array = obs.get("center", [0, 0])
	var size_arr: Array = obs.get("size", [22, 14])
	var center := Vector2(float(center_arr[0]), float(center_arr[1]))
	var sz := Vector2(float(size_arr[0]), float(size_arr[1]))
	var half := sz * 0.5
	var height := float(obs.get("height", 14.0))
	var theme := str(obs.get("theme", "concrete"))

	var body := StaticBody2D.new()
	body.name = id
	body.collision_layer = 1
	body.collision_mask = 0
	var anchor_world := center
	var anchor_screen: Vector2 = project_fn.call(anchor_world)
	body.position = anchor_screen

	var visual := IsometricBoxVisual.new()
	visual.light_mask = 4
	visual.half_size = half
	visual.anchor_offset = Vector2.ZERO
	visual.height = height
	visual.squash = squash
	visual.palette = THEMES.get(theme, THEMES["concrete"])
	visual.theme_id = theme
	if theme.begins_with("ruin"):
		visual.wear_pattern = 2

	var visual_root := Node2D.new()
	visual_root.name = "%s_Visual" % body.name
	visual_root.position = anchor_screen
	visual_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	visual_root.add_child(visual)

	var poly := CollisionPolygon2D.new()
	var verts := PackedVector2Array()
	for corner: Vector2 in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), Vector2(half.x, half.y), Vector2(-half.x, half.y)]:
		verts.append((project_fn.call(center + corner) as Vector2) - anchor_screen)
	poly.polygon = verts
	body.add_child(poly)
	_add_occluder(body, verts)
	var block_rect := Rect2(center - half, sz)
	body.set_meta(&"world_rect", block_rect)
	body.set_meta(&"visual_root", visual_root)
	body.set_meta(&"visual", visual)
	body.set_meta(&"anchor_screen", anchor_screen)
	body.set_meta(&"half_screen", Vector2(half.x + half.y + 6.0, (half.x + half.y) * squash + height + 6.0))
	parent.add_child(body)
	parent.add_child(visual_root)
	return body


static func update_sorting(obstacle_nodes: Array[Node2D], actors: Array, world_at_fn: Callable) -> void:
	for body in obstacle_nodes:
		if body == null or not is_instance_valid(body):
			continue
		var visual_root := body.get_meta(&"visual_root", null) as Node2D
		var visual := body.get_meta(&"visual", null) as Node2D
		if visual_root == null or visual == null:
			continue
		var anchor: Vector2 = body.get_meta(&"anchor_screen", body.position)
		var rect: Rect2 = body.get_meta(&"world_rect", Rect2())
		var half_scr: Vector2 = body.get_meta(&"half_screen", Vector2(36.0, 36.0))
		var sort_y := anchor.y
		for actor in actors:
			if actor == null or not is_instance_valid(actor):
				continue
			var ap: Vector2 = (actor as Node2D).position
			if absf(ap.x - anchor.x) > half_scr.x + 48.0 or absf(ap.y - anchor.y) > half_scr.y + 42.0:
				continue
			var ap_world: Vector2 = world_at_fn.call(ap)
			var front_dist := maxf(ap_world.x - rect.end.x, ap_world.y - rect.end.y)
			var back_dist := maxf(rect.position.x - ap_world.x, rect.position.y - ap_world.y)
			if front_dist > back_dist:
				if ap.y <= sort_y + 2.0:
					sort_y = minf(sort_y, ap.y - 1.0)
			else:
				if ap.y >= sort_y - 2.0:
					sort_y = maxf(sort_y, ap.y + 1.0)
		visual_root.position = Vector2(anchor.x, sort_y)
		visual.position = Vector2(0.0, anchor.y - sort_y)


static func _add_occluder(body: StaticBody2D, verts: PackedVector2Array) -> void:
	var occ := LightOccluder2D.new()
	occ.name = "LightOccluder"
	var poly := OccluderPolygon2D.new()
	poly.polygon = verts
	poly.closed = true
	# Walls sit on light_mask 4 and are excluded from shadow_item_cull_mask (1),
	# so keep solid double-sided occlusion for crisp shadows behind the obstacle.
	poly.cull_mode = OccluderPolygon2D.CULL_DISABLED
	occ.occluder = poly
	occ.sdf_collision = false
	body.add_child(occ)
