class_name TerrainFieldEngine
extends RefCounted

# Reusable data-driven isometric terrain heightfield, surface query, and 2.5D
# cover ballistics engine. Reads the same `switchyard-terrain/1` JSON manifest
# consumed by tools/terrain_baker.py so visuals, movement, and cover stay exact.

const Catalog = preload("res://terrain_engine/terrain_catalog.gd")
const DEFAULT_MAP := "res://assets/maps/battle_yard.terrain.json"

const SAMPLE_HALF_LENGTH := 8.5
const SAMPLE_HALF_WIDTH := 7.0
const WALL_SEG_LENGTH := 14.0
const WALL_SEG_THICKNESS := 10.0

var map_name := "battle_yard"
var map_canvas_size := Vector2(1664, 920)
var map_origin := Vector2(832, 460)
var viewport_origin := Vector2(192, 130)
var squash := 0.5
var playable_min := Vector2(-400, -300)
var playable_max := Vector2(400, 300)
var zones: Array[Dictionary] = []
var obstacles: Array[Dictionary] = []
var vegetation_rules: Array[Dictionary] = []

var _water_zones: Array[Dictionary] = []
var _ice_zones: Array[Dictionary] = []
var _crater_zones: Array[Dictionary] = []
var _rough_zones: Array[Dictionary] = []
var _slope_zones: Array[Dictionary] = []
var _grass_zones: Array[Dictionary] = []
var _snow_zones: Array[Dictionary] = []


func _init(map_path: String = DEFAULT_MAP) -> void:
	load_map(map_path)


func load_map(path: String) -> Error:
	if not FileAccess.file_exists(path):
		push_error("Terrain map not found: %s" % path)
		return ERR_FILE_NOT_FOUND
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid terrain JSON: %s" % path)
		return ERR_PARSE_ERROR
	var data := parsed as Dictionary
	map_name = str(data.get("name", "unnamed"))
	map_canvas_size = _vec2(data.get("canvas_size", [1664, 920]))
	map_origin = _vec2(data.get("map_origin", [832, 460]))
	viewport_origin = _vec2(data.get("viewport_origin", [192, 130]))
	squash = float(data.get("squash", 0.5))
	playable_min = _vec2(data.get("playable_min", [-400, -300]))
	playable_max = _vec2(data.get("playable_max", [400, 300]))

	zones.clear()
	obstacles.clear()
	vegetation_rules.clear()
	_water_zones.clear()
	_ice_zones.clear()
	_crater_zones.clear()
	_rough_zones.clear()
	_slope_zones.clear()
	_grass_zones.clear()
	_snow_zones.clear()

	for raw: Variant in data.get("zones", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var zone := raw as Dictionary
		zones.append(zone)
		match str(zone.get("type", "")):
			"water":
				_water_zones.append(zone)
			"ice":
				_ice_zones.append(zone)
			"crater":
				_crater_zones.append(zone)
			"rough":
				_rough_zones.append(zone)
			"slope":
				_slope_zones.append(zone)
			"grass":
				_grass_zones.append(zone)
			"snow":
				_snow_zones.append(zone)

	for raw_obs: Variant in data.get("obstacles", []):
		if typeof(raw_obs) != TYPE_DICTIONARY:
			continue
		var obs := (raw_obs as Dictionary).duplicate(true)
		obs["world_rect"] = _compute_obstacle_rect(obs)
		obstacles.append(obs)

	for raw_veg: Variant in data.get("vegetation", []):
		if typeof(raw_veg) == TYPE_DICTIONARY:
			vegetation_rules.append(raw_veg as Dictionary)
	return OK


func _compute_obstacle_rect(obs: Dictionary) -> Rect2:
	var center := _vec2(obs.get("center", [0, 0]))
	if str(obs.get("type", "")) == "wall_segment":
		var segs := int(obs.get("segments", 3))
		var axis := str(obs.get("axis", "x"))
		var w := WALL_SEG_LENGTH * segs if axis == "x" else WALL_SEG_THICKNESS
		var h := WALL_SEG_THICKNESS if axis == "x" else WALL_SEG_LENGTH * segs
		return Rect2(center - Vector2(w * 0.5, h * 0.5), Vector2(w, h))
	var sz := _vec2(obs.get("size", [22, 14]))
	return Rect2(center - sz * 0.5, sz)


func canvas_size() -> Vector2:
	return map_canvas_size


func map_offset() -> Vector2:
	return viewport_origin - map_origin


func playable_bounds() -> Rect2:
	return Rect2(playable_min, playable_max - playable_min)


func water_zones() -> Array[Dictionary]:
	return _water_zones


func ice_zones() -> Array[Dictionary]:
	return _ice_zones


func _vec2(arr: Variant) -> Vector2:
	if arr is Array and arr.size() >= 2:
		return Vector2(float(arr[0]), float(arr[1]))
	return Vector2.ZERO


func _rect4(arr: Variant) -> Rect2:
	if arr is Array and arr.size() >= 4:
		return Rect2(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]))
	return Rect2()


func _rect_factor(world_pos: Vector2, rect: Rect2, margin: float) -> float:
	var expanded := rect.grow(margin)
	if not expanded.has_point(world_pos):
		return 0.0
	var dx := minf(world_pos.x - expanded.position.x, expanded.end.x - world_pos.x)
	var dy := minf(world_pos.y - expanded.position.y, expanded.end.y - world_pos.y)
	if margin <= 0.001:
		return 1.0
	var edge := clampf(minf(dx, dy) / margin, 0.0, 1.0)
	return edge * edge * (3.0 - 2.0 * edge)


func _ellipse_norm(world_pos: Vector2, center: Vector2, radii: Vector2) -> float:
	var local := world_pos - center
	var nx := local.x / maxf(radii.x, 0.001)
	var ny := local.y / maxf(radii.y, 0.001)
	return sqrt(nx * nx + ny * ny)


static func organic_phases(seed_val: float) -> Vector4:
	return Vector4(
		seed_val * 1.13,
		seed_val * 2.41 + 0.7,
		seed_val * 3.77 + 1.9,
		seed_val * 5.03 + 3.1
	)


static func organic_scale(theta: float, phases: Vector4, amp: float) -> float:
	if amp <= 0.0:
		return 1.0
	return 1.0 + amp * (
		0.16 * sin(2.0 * theta + phases.x)
		+ 0.11 * cos(3.0 * theta + phases.y)
		+ 0.07 * sin(5.0 * theta + phases.z)
		+ 0.04 * cos(7.0 * theta + phases.w)
	)


func _organic_radial_norm(world_pos: Vector2, zone: Dictionary, radii_override: Vector2 = Vector2(-1, -1)) -> float:
	var center := _vec2(zone.get("center", [0, 0]))
	var radii := radii_override if radii_override.x > 0.0 else _vec2(zone.get("radii", [1, 1]))
	var local := world_pos - center
	var nx := local.x / maxf(radii.x, 0.001)
	var ny := local.y / maxf(radii.y, 0.001)
	var r := sqrt(nx * nx + ny * ny)
	if not bool(zone.get("organic", false)):
		return r
	var theta := atan2(ny, nx)
	var phases := organic_phases(float(zone.get("seed", 1.0)))
	var amp := float(zone.get("irregularity", 1.0))
	return r / maxf(organic_scale(theta, phases, amp), 0.35)


func roughness_at(world_pos: Vector2) -> float:
	var rough := 0.0
	for zone in _rough_zones:
		var factor := _rect_factor(world_pos, _rect4(zone.get("rect", [0, 0, 0, 0])), float(zone.get("margin", 3.0)))
		if factor > 0.0:
			rough = maxf(rough, factor)
		for hole: Dictionary in zone.get("potholes", []):
			var dist := world_pos.distance_to(Vector2(float(hole["x"]), float(hole["y"])))
			if dist < float(hole["r"]) * 1.15:
				rough = maxf(rough, 0.92)
	return rough


func grass_factor_at(world_pos: Vector2) -> float:
	var best := 0.0
	for zone in _grass_zones:
		best = maxf(best, _rect_factor(world_pos, _rect4(zone.get("rect", [0, 0, 0, 0])), float(zone.get("margin", 4.0))))
	return best


func snow_factor_at(world_pos: Vector2) -> float:
	var best := 0.0
	for zone in _snow_zones:
		best = maxf(best, _rect_factor(world_pos, _rect4(zone.get("rect", [0, 0, 0, 0])), float(zone.get("margin", 4.0))))
	return best


func ice_factor_at(world_pos: Vector2) -> float:
	var best := 0.0
	for zone in _ice_zones:
		var r := _organic_radial_norm(world_pos, zone)
		if r < 1.0:
			best = maxf(best, smoothstep(1.0, 0.85, r))
	return best


func water_depth_at(world_pos: Vector2) -> float:
	var best := 0.0
	for zone in _water_zones:
		var r := _organic_radial_norm(world_pos, zone)
		if r < 1.0:
			best = maxf(best, smoothstep(1.0, 0.25, r))
	return best


func water_zone_index_at(world_pos: Vector2) -> int:
	for i in _water_zones.size():
		if _organic_radial_norm(world_pos, _water_zones[i]) < 1.05:
			return i
	return 0 if not _water_zones.is_empty() else -1


func slope_factor_at(world_pos: Vector2) -> float:
	var best := 0.0
	for zone in _slope_zones:
		var r_out := _organic_radial_norm(world_pos, zone, _vec2(zone.get("outer_radii", [1, 1])))
		if r_out < 1.0:
			best = maxf(best, smoothstep(1.0, 0.72, r_out))
	return best


func _is_on_blocking_slope(world_pos: Vector2) -> bool:
	for zone in _slope_zones:
		if not bool(zone.get("blocks_shots", false)):
			continue
		if _organic_radial_norm(world_pos, zone, _vec2(zone.get("outer_radii", [1, 1]))) < 1.0:
			return true
	return false


func crater_factor_at(world_pos: Vector2) -> float:
	var best := 0.0
	for zone in _crater_zones:
		var d := world_pos.distance_to(_vec2(zone.get("center", [0, 0])))
		var rim := float(zone.get("rim_radius", zone.get("outer_radius", 18.0)))
		if d <= rim:
			best = 1.0
	return best


func is_near_water(world_pos: Vector2, margin_override: float = -1.0) -> bool:
	for zone in _water_zones:
		var margin := float(zone.get("reflection_margin", 10.0)) if margin_override < 0.0 else margin_override
		var radii := _vec2(zone.get("radii", [1, 1])) + Vector2(margin, margin)
		if _organic_radial_norm(world_pos, zone, radii) <= 1.0:
			return true
	return false


func is_near_water_zone(index: int, world_pos: Vector2, margin_override: float = -1.0) -> bool:
	if index < 0 or index >= _water_zones.size():
		return false
	var zone := _water_zones[index]
	var margin := float(zone.get("reflection_margin", 10.0)) if margin_override < 0.0 else margin_override
	var radii := _vec2(zone.get("radii", [1, 1])) + Vector2(margin, margin)
	return _organic_radial_norm(world_pos, zone, radii) <= 1.0


func height_at(world_pos: Vector2) -> float:
	var h := 0.0

	for zone in _rough_zones:
		var rough := _rect_factor(world_pos, _rect4(zone.get("rect", [0, 0, 0, 0])), float(zone.get("margin", 3.0)))
		if rough > 0.0:
			var corrugation := (
				sin(world_pos.x * 0.62 + world_pos.y * 0.25) * 0.55
				+ sin(world_pos.y * 0.85 - world_pos.x * 0.31) * 0.45
			)
			h += corrugation * 0.75 * rough
		for hole: Dictionary in zone.get("potholes", []):
			var hr := float(hole["r"])
			var dist := world_pos.distance_to(Vector2(float(hole["x"]), float(hole["y"])))
			if dist < hr:
				var t := 1.0 - dist / hr
				h -= float(hole["depth"]) * t * t * (3.0 - 2.0 * t)

	for zone in _slope_zones:
		var outer := _vec2(zone.get("outer_radii", [1, 1]))
		var inner := _vec2(zone.get("inner_radii", [0.5, 0.5]))
		var hill_h := float(zone.get("height", 8.0))
		var r_out := _organic_radial_norm(world_pos, zone, outer)
		if r_out >= 1.0:
			continue
		var r_in := _organic_radial_norm(world_pos, zone, inner)
		if r_in <= 1.0:
			h += hill_h
		else:
			var ratio := inner.x / maxf(outer.x, 0.001)
			h += hill_h * smoothstep(1.0, ratio, r_out)

	for zone in _crater_zones:
		var center := _vec2(zone.get("center", [0, 0]))
		var inner_r := float(zone.get("inner_radius", 10.5))
		var outer_r := float(zone.get("outer_radius", 18.5))
		var rim_r := float(zone.get("rim_radius", 21.0))
		var depth := float(zone.get("depth", 8.0))
		var rim_h := float(zone.get("rim_height", 1.1))
		var d := world_pos.distance_to(center)
		if d <= inner_r:
			h -= depth
		elif d < outer_r:
			h -= depth * (1.0 - smoothstep(inner_r, outer_r, d))
		elif d < rim_r:
			var rim_t := (d - outer_r) / maxf(rim_r - outer_r, 0.001)
			h += sin(rim_t * PI) * rim_h

	for zone in _water_zones:
		var r := _organic_radial_norm(world_pos, zone)
		if r < 1.0:
			h -= float(zone.get("bed_depth", 2.0)) * smoothstep(1.0, 0.25, r)

	var snow := snow_factor_at(world_pos)
	if snow > 0.0:
		h -= float(Catalog.get_material(&"snow")["sink"]) * snow
	var grass := grass_factor_at(world_pos)
	if grass > 0.0:
		h -= float(Catalog.get_material(&"grass")["sink"]) * grass

	return h


func primary_surface_at(world_pos: Vector2) -> StringName:
	if water_depth_at(world_pos) > 0.08:
		return &"water"
	if ice_factor_at(world_pos) > 0.15:
		return &"ice"
	if roughness_at(world_pos) > 0.25:
		return &"rough"
	if crater_factor_at(world_pos) > 0.5:
		return &"crater"
	if snow_factor_at(world_pos) > 0.25:
		return &"snow"
	if grass_factor_at(world_pos) > 0.25:
		return &"grass"
	if slope_factor_at(world_pos) > 0.15:
		return &"slope"
	return &"flat"


func _ellipse_polygon_screen(zone: Dictionary, project_fn: Callable, segments: int) -> PackedVector2Array:
	var center := _vec2(zone.get("center", [0, 0]))
	var radii := _vec2(zone.get("radii", [1, 1]))
	var is_organic := bool(zone.get("organic", false))
	var phases := organic_phases(float(zone.get("seed", 1.0)))
	var amp := float(zone.get("irregularity", 1.0)) if is_organic else 0.0
	var points := PackedVector2Array()
	points.resize(segments)
	for i in segments:
		var angle := (float(i) / float(segments)) * TAU
		var s := organic_scale(angle, phases, amp)
		var world := center + Vector2(cos(angle) * radii.x * s, sin(angle) * radii.y * s)
		points[i] = project_fn.call(world)
	return points


func water_polygon_screen(project_fn: Callable, segments: int = 40) -> PackedVector2Array:
	if _water_zones.is_empty():
		return PackedVector2Array()
	return _ellipse_polygon_screen(_water_zones[0], project_fn, segments)


func water_polygons_screen(project_fn: Callable, segments: int = 40) -> Array[PackedVector2Array]:
	var result: Array[PackedVector2Array] = []
	for zone in _water_zones:
		result.append(_ellipse_polygon_screen(zone, project_fn, segments))
	return result


func ice_polygon_screen(project_fn: Callable, segments: int = 40) -> PackedVector2Array:
	if _ice_zones.is_empty():
		return PackedVector2Array()
	return _ellipse_polygon_screen(_ice_zones[0], project_fn, segments)


func ice_polygons_screen(project_fn: Callable, segments: int = 40) -> Array[PackedVector2Array]:
	var result: Array[PackedVector2Array] = []
	for zone in _ice_zones:
		result.append(_ellipse_polygon_screen(zone, project_fn, segments))
	return result


# --- 2.5D Ballistics: Walls & Tall Earthen Slopes Blocking Attacks ---

func _segment_intersects_rect(p0: Vector2, p1: Vector2, rect: Rect2) -> float:
	# Exact slab ray-vs-AABB intersection returning [0..1] or -1.0 if missed.
	var d := p1 - p0
	var tmin := 0.0
	var tmax := 1.0
	if absf(d.x) < 1e-6:
		if p0.x < rect.position.x or p0.x > rect.end.x:
			return -1.0
	else:
		var tx1 := (rect.position.x - p0.x) / d.x
		var tx2 := (rect.end.x - p0.x) / d.x
		tmin = maxf(tmin, minf(tx1, tx2))
		tmax = minf(tmax, maxf(tx1, tx2))
	if absf(d.y) < 1e-6:
		if p0.y < rect.position.y or p0.y > rect.end.y:
			return -1.0
	else:
		var ty1 := (rect.position.y - p0.y) / d.y
		var ty2 := (rect.end.y - p0.y) / d.y
		tmin = maxf(tmin, minf(ty1, ty2))
		tmax = minf(tmax, maxf(ty1, ty2))
	if tmax >= tmin and tmin >= 0.0 and tmin <= 1.0:
		return tmin
	return -1.0


func raycast_obstacles(origin_world: Vector2, target_world: Vector2) -> Dictionary:
	var best_t := 2.0
	var best_obs: Dictionary = {}
	for obs in obstacles:
		if not bool(obs.get("blocks_shots", true)):
			continue
		var rect: Rect2 = obs["world_rect"]
		var t := _segment_intersects_rect(origin_world, target_world, rect)
		if t >= 0.0 and t < best_t:
			best_t = t
			best_obs = obs
	if best_t <= 1.0:
		return {
			"hit": true,
			"fraction": best_t,
			"world_pos": origin_world.lerp(target_world, best_t),
			"height": float(best_obs.get("height", 14.0)) * 0.55,
			"kind": &"wall",
			"id": str(best_obs.get("id", "")),
		}
	return {"hit": false, "fraction": 2.0}


func raycast_terrain_slope(origin_world: Vector2, origin_z: float,
		target_world: Vector2, target_z: float, samples: int = 56) -> Dictionary:
	var prev_t := 0.03
	var hit_t := -1.0
	for i in range(1, samples + 1):
		var t := lerpf(0.03, 0.97, float(i) / float(samples))
		var p := origin_world.lerp(target_world, t)
		var ray_z := lerpf(origin_z, target_z, t)
		if _is_on_blocking_slope(p) and height_at(p) > ray_z + 0.35:
			var lo := prev_t
			var hi := t
			for _iter in 5:
				var mid := (lo + hi) * 0.5
				var mp := origin_world.lerp(target_world, mid)
				var mz := lerpf(origin_z, target_z, mid)
				if _is_on_blocking_slope(mp) and height_at(mp) > mz + 0.35:
					hi = mid
				else:
					lo = mid
			hit_t = hi
			break
		prev_t = t
	if hit_t >= 0.0:
		var hit_pos := origin_world.lerp(target_world, hit_t)
		return {
			"hit": true,
			"fraction": hit_t,
			"world_pos": hit_pos,
			"height": height_at(hit_pos),
			"kind": &"slope",
			"id": "slope",
		}
	return {"hit": false, "fraction": 2.0}


func raycast_cover(origin_world: Vector2, origin_z: float,
		target_world: Vector2, target_z: float) -> Dictionary:
	var wall_hit := raycast_obstacles(origin_world, target_world)
	var slope_hit := raycast_terrain_slope(origin_world, origin_z, target_world, target_z)
	if bool(wall_hit["hit"]) and bool(slope_hit["hit"]):
		return wall_hit if float(wall_hit["fraction"]) <= float(slope_hit["fraction"]) else slope_hit
	if bool(wall_hit["hit"]):
		return wall_hit
	if bool(slope_hit["hit"]):
		return slope_hit
	return {"hit": false, "fraction": 2.0}


func _unprojected_to_world(vec: Vector2) -> Vector2:
	var sy := vec.y * squash
	return Vector2(sy + vec.x * 0.5, sy - vec.x * 0.5)


func sample_tank(world_pos: Vector2, yaw: float) -> Dictionary:
	var forward := _unprojected_to_world(Vector2.UP.rotated(yaw)).normalized()
	var right := _unprojected_to_world(Vector2.RIGHT.rotated(yaw)).normalized()

	var fl := world_pos + forward * SAMPLE_HALF_LENGTH - right * SAMPLE_HALF_WIDTH
	var fr := world_pos + forward * SAMPLE_HALF_LENGTH + right * SAMPLE_HALF_WIDTH
	var rl := world_pos - forward * SAMPLE_HALF_LENGTH - right * SAMPLE_HALF_WIDTH
	var rr := world_pos - forward * SAMPLE_HALF_LENGTH + right * SAMPLE_HALF_WIDTH

	var h_fl := height_at(fl)
	var h_fr := height_at(fr)
	var h_rl := height_at(rl)
	var h_rr := height_at(rr)

	var front_avg := (h_fl + h_fr) * 0.5
	var rear_avg := (h_rl + h_rr) * 0.5
	var left_avg := (h_fl + h_rl) * 0.5
	var right_avg := (h_fr + h_rr) * 0.5

	var elevation := (h_fl + h_fr + h_rl + h_rr) * 0.25
	var pitch := atan2(front_avg - rear_avg, SAMPLE_HALF_LENGTH * 2.0)
	var roll := atan2(right_avg - left_avg, SAMPLE_HALF_WIDTH * 2.0)

	var surface := primary_surface_at(world_pos)
	var material := Catalog.get_material(surface)
	var rough := maxf(roughness_at(world_pos), maxf(maxf(roughness_at(fl), roughness_at(fr)), maxf(roughness_at(rl), roughness_at(rr))))
	rough = maxf(rough, float(material["roughness"]) * 0.65)
	var center_depth := water_depth_at(world_pos)
	var edge_depth := maxf(maxf(water_depth_at(fl), water_depth_at(fr)), maxf(water_depth_at(rl), water_depth_at(rr)))
	var water_depth := maxf(center_depth, edge_depth * 0.65)

	return {
		"elevation": elevation,
		"pitch": pitch,
		"roll": roll,
		"roughness": rough,
		"water_depth": water_depth,
		"center_water_depth": center_depth,
		"slope_along_heading": (front_avg - rear_avg) / (SAMPLE_HALF_LENGTH * 2.0),
		"in_crater": crater_factor_at(world_pos) > 0.5,
		"near_water": is_near_water(world_pos),
		"surface": surface,
		"material": material,
		"ice_factor": ice_factor_at(world_pos),
		"snow_factor": snow_factor_at(world_pos),
		"grass_factor": grass_factor_at(world_pos),
		"slope_factor": slope_factor_at(world_pos),
	}
