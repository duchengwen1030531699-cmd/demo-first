class_name ObstacleBuilder
extends RefCounted

# Reusable Y-sorted isometric cover obstacle builder.
# Reads the `obstacles` array parsed by TerrainFieldEngine and creates
# StaticBody2D colliders (collision_layer = 1) plus visuals inside `$Yard`.
#
const TerrainEngine = preload("res://terrain_engine/terrain_field.gd")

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

	func _draw() -> void:
		var hx := half_size.x
		var hy := half_size.y
		var corners := [Vector2(-hx, -hy), Vector2(hx, -hy), Vector2(hx, hy), Vector2(-hx, hy)]
		var pts_base := PackedVector2Array()
		var pts_top := PackedVector2Array()
		for corner: Vector2 in corners:
			pts_base.append(_iso(corner - anchor_offset, 0.0))
			pts_top.append(_iso(corner - anchor_offset, height))
		# Cast subtle ground shadow.
		draw_colored_polygon(PackedVector2Array([
			pts_base[0] + Vector2(3, 2),
			pts_base[1] + Vector2(5, 3),
			pts_base[2] + Vector2(5, 3),
			pts_base[3] + Vector2(2, 2),
		]), Color(0.05, 0.08, 0.11, 0.36))
		# Right face
		draw_colored_polygon(PackedVector2Array([pts_top[1], pts_top[2], pts_base[2], pts_base[1]]), palette[1])
		# Left face
		draw_colored_polygon(PackedVector2Array([pts_top[2], pts_top[3], pts_base[3], pts_base[2]]), palette[2])
		if wear_pattern > 0:
			_draw_wear(pts_top[1], pts_top[2], palette[1], 0.19)
			_draw_wear(pts_top[2], pts_top[3], palette[2], 0.45)
		# Top face
		draw_colored_polygon(PackedVector2Array(pts_top), palette[0])
		# Crisp lit bevel rim
		draw_polyline(PackedVector2Array([pts_top[0], pts_top[1], pts_top[2], pts_top[3], pts_top[0]]), palette[3], 1.0)
		if wear_pattern > 0:
			var chipped_at := pts_top[2].lerp(pts_top[3], 0.23 + 0.15 * (wear_pattern % 3))
			draw_line(chipped_at + Vector2(-2, -1), chipped_at + Vector2(2, 1), palette[2], 1.0)

	func _draw_wear(a: Vector2, b: Vector2, color: Color, offset: float) -> void:
		var edge := b - a
		var notch := a + edge * fposmod(offset + wear_pattern * 0.21, 0.55) + edge * 0.18
		draw_line(a + Vector2(0, 4), b + Vector2(0, 4), color.darkened(0.22), 1.0)
		draw_line(a + Vector2(0, height - 4), b + Vector2(0, height - 4), color.darkened(0.29), 1.0)
		draw_polyline(PackedVector2Array([
			notch.round() + Vector2(0, 3), notch.round() + Vector2(1, 7),
			notch.round() + Vector2(-1, 10), notch.round() + Vector2(1, 15),
		]), color.darkened(0.45), 1.0)
		draw_line(notch.round() + Vector2(-1, 10), notch.round() + Vector2(-4, 11), color.darkened(0.34), 1.0)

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
		visual.half_size = Vector2(hw, hh)
		visual.anchor_offset = anchor_world - seg_center
		visual.height = float(obs.get("height", 18.0))
		visual.squash = squash
		visual.palette = THEMES["ruin"]
		visual.wear_pattern = i + 1
		body.add_child(visual)

		var poly := CollisionPolygon2D.new()
		var verts := PackedVector2Array()
		for corner: Vector2 in [Vector2(-hw, -hh), Vector2(hw, -hh), Vector2(hw, hh), Vector2(-hw, hh)]:
			verts.append((project_fn.call(seg_center + corner) as Vector2) - seg_pos)
		poly.polygon = verts
		body.add_child(poly)
		parent.add_child(body)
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
	var anchor_world := center + Vector2(0.0, half.y)
	var anchor_screen: Vector2 = project_fn.call(anchor_world)
	body.position = anchor_screen

	var visual := IsometricBoxVisual.new()
	visual.half_size = half
	visual.anchor_offset = anchor_world - center
	visual.height = height
	visual.squash = squash
	visual.palette = THEMES.get(theme, THEMES["concrete"])
	if theme.begins_with("ruin"):
		visual.wear_pattern = 2
	body.add_child(visual)

	var poly := CollisionPolygon2D.new()
	var verts := PackedVector2Array()
	for corner: Vector2 in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), Vector2(half.x, half.y), Vector2(-half.x, half.y)]:
		verts.append((project_fn.call(center + corner) as Vector2) - anchor_screen)
	poly.polygon = verts
	body.add_child(poly)
	parent.add_child(body)
	return body
