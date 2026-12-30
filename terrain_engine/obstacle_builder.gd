class_name ObstacleBuilder
extends RefCounted

# Reusable Y-sorted isometric cover obstacle builder.
# Reads the `obstacles` array parsed by TerrainFieldEngine and creates
# StaticBody2D colliders (collision_layer = 1) plus visuals inside `$Yard`.
#
# - `wall_segment`: reuses the project's existing res://assets/wall.png
#   segmented wall pattern from scripts/street.gd.
# - `bunker_block` / `rock_barrier`: procedural shaded isometric 3D block.

const WALL_TEXTURE := preload("res://assets/wall.png")
const TerrainEngine = preload("res://terrain_engine/terrain_field.gd")

const THEMES := {
	"concrete": [Color("#7f8c82"), Color("#4d5956"), Color("#374345"), Color("#b2bcad")],
	"snow": [Color("#d9ebf0"), Color("#8ea8b5"), Color("#6b8391"), Color("#f2fafc")],
	"ice": [Color("#a8dced"), Color("#5d93ad"), Color("#42728a"), Color("#dcf6fc")],
	"rock": [Color("#857b6c"), Color("#595148"), Color("#403a35"), Color("#b3a58f")],
}


class IsometricBoxVisual extends Node2D:
	var half_size := Vector2(12, 7)
	var height := 14.0
	var squash := 0.5
	var palette: Array = []

	func _draw() -> void:
		var hx := half_size.x
		var hy := half_size.y
		var front_y := hy
		var pts_base := [
			_iso(Vector2(-hx, -hy - front_y), 0.0),
			_iso(Vector2(hx, -hy - front_y), 0.0),
			_iso(Vector2(hx, hy - front_y), 0.0),
			_iso(Vector2(-hx, hy - front_y), 0.0),
		]
		var pts_top := [
			_iso(Vector2(-hx, -hy - front_y), height),
			_iso(Vector2(hx, -hy - front_y), height),
			_iso(Vector2(hx, hy - front_y), height),
			_iso(Vector2(-hx, hy - front_y), height),
		]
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
		# Top face
		draw_colored_polygon(PackedVector2Array(pts_top), palette[0])
		# Crisp lit bevel rim
		draw_polyline(PackedVector2Array([pts_top[0], pts_top[1], pts_top[2], pts_top[3], pts_top[0]]), palette[3], 1.0)

	func _iso(world_delta: Vector2, z: float) -> Vector2:
		return Vector2(world_delta.x - world_delta.y, (world_delta.x + world_delta.y) * squash - z)


static func build_obstacles(terrain: TerrainEngine, parent: Node2D, project_fn: Callable) -> Array[Node2D]:
	var built: Array[Node2D] = []
	for obs in terrain.obstacles:
		var obs_type := str(obs.get("type", ""))
		if obs_type == "wall_segment":
			built.append_array(_build_wall_segments(obs, parent, project_fn))
		elif obs_type == "bunker_block" or obs_type == "rock_barrier":
			built.append(_build_block(obs, terrain.squash, parent, project_fn))
	return built


static func _build_wall_segments(obs: Dictionary, parent: Node2D, project_fn: Callable) -> Array[Node2D]:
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

		var sprite := Sprite2D.new()
		sprite.texture = WALL_TEXTURE
		sprite.centered = false
		sprite.position = -Vector2(27, 34) + (project_fn.call(seg_center) as Vector2) - seg_pos
		body.add_child(sprite)

		var hw := step_len * 0.5 if axis == "x" else half_thick
		var hh := half_thick if axis == "x" else step_len * 0.5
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
	visual.height = height
	visual.squash = squash
	visual.palette = THEMES.get(theme, THEMES["concrete"])
	body.add_child(visual)

	var poly := CollisionPolygon2D.new()
	var verts := PackedVector2Array()
	for corner: Vector2 in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), Vector2(half.x, half.y), Vector2(-half.x, half.y)]:
		verts.append((project_fn.call(center + corner) as Vector2) - anchor_screen)
	poly.polygon = verts
	body.add_child(poly)
	parent.add_child(body)
	return body
