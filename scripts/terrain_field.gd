class_name TerrainField
extends RefCounted

# Shared world-space terrain heightfield, potholes, crater pit, and water basin
# for both tank_range.tscn and tank_battle.tscn.
#
# Coordinates match tank_range.gd's isometric space:
#   ORIGIN = Vector2(192, 130), SQUASH = 0.5
# Keep START = Vector2(-17, 42) and initial enemy patrol centers clear of deep
# hazards so existing combat/contact tests stay deterministic on flat ground.

const ROUGH_RECT := Rect2(-56.0, 0.0, 38.0, 22.0)
const ROUGH_MARGIN := 3.0

# Each pothole is Vector3(world_x, world_y, radius) with paired depth below.
const POTHOLES := [
	Vector3(-46.0, 7.0, 4.4),
	Vector3(-33.0, 13.0, 5.0),
	Vector3(-24.0, 7.0, 3.8),
	Vector3(-41.0, 18.0, 4.2),
]
const POTHOLE_DEPTHS := [1.9, 2.3, 1.6, 2.0]

const CRATER_CENTER := Vector2(20.0, 2.0)
const CRATER_OUTER_RADIUS := 18.5
const CRATER_INNER_RADIUS := 10.5
const CRATER_RIM_RADIUS := 21.0
const CRATER_DEPTH := 8.0
const CRATER_RIM_HEIGHT := 1.1

const WATER_CENTER := Vector2(40.0, 38.0)
const WATER_RADII := Vector2(20.0, 11.5)
const WATER_BED_DEPTH := 2.0
const WATER_REFLECTION_MARGIN := 10.0

const SAMPLE_HALF_LENGTH := 8.5
const SAMPLE_HALF_WIDTH := 7.0


func height_at(world_pos: Vector2) -> float:
	var h := 0.0

	# 1. Bumpy / rutted dirt zone with discrete small potholes.
	var rough := roughness_at(world_pos)
	if rough > 0.0:
		var corrugation := (
			sin(world_pos.x * 0.62 + world_pos.y * 0.25) * 0.55
			+ sin(world_pos.y * 0.85 - world_pos.x * 0.31) * 0.45
		)
		h += corrugation * 0.75 * rough

	for i in POTHOLES.size():
		var hole: Vector3 = POTHOLES[i]
		var dist := world_pos.distance_to(Vector2(hole.x, hole.y))
		if dist < hole.z:
			var t := 1.0 - dist / hole.z
			h -= POTHOLE_DEPTHS[i] * t * t * (3.0 - 2.0 * t)

	# 2. Large crater / pit with a slightly raised earthen rim.
	var crater_dist := world_pos.distance_to(CRATER_CENTER)
	if crater_dist <= CRATER_INNER_RADIUS:
		h -= CRATER_DEPTH
	elif crater_dist < CRATER_OUTER_RADIUS:
		var s := smoothstep(CRATER_INNER_RADIUS, CRATER_OUTER_RADIUS, crater_dist)
		h -= CRATER_DEPTH * (1.0 - s)
	elif crater_dist < CRATER_RIM_RADIUS:
		var rim_t := (crater_dist - CRATER_OUTER_RADIUS) / (CRATER_RIM_RADIUS - CRATER_OUTER_RADIUS)
		h += sin(rim_t * PI) * CRATER_RIM_HEIGHT

	# 3. Shallow water basin bed depression.
	var depth := water_depth_at(world_pos)
	if depth > 0.0:
		h -= WATER_BED_DEPTH * depth

	return h


func roughness_at(world_pos: Vector2) -> float:
	var expanded := ROUGH_RECT.grow(ROUGH_MARGIN)
	if not expanded.has_point(world_pos):
		return 0.0
	var dx := minf(world_pos.x - expanded.position.x, expanded.end.x - world_pos.x)
	var dy := minf(world_pos.y - expanded.position.y, expanded.end.y - world_pos.y)
	var edge := clampf(minf(dx, dy) / ROUGH_MARGIN, 0.0, 1.0)
	var base := edge * edge * (3.0 - 2.0 * edge)
	for i in POTHOLES.size():
		var hole: Vector3 = POTHOLES[i]
		if world_pos.distance_to(Vector2(hole.x, hole.y)) < hole.z * 1.15:
			base = maxf(base, 0.92)
	return base


func water_depth_at(world_pos: Vector2) -> float:
	var local := world_pos - WATER_CENTER
	var nx := local.x / WATER_RADII.x
	var ny := local.y / WATER_RADII.y
	var r := sqrt(nx * nx + ny * ny)
	if r >= 1.0:
		return 0.0
	return smoothstep(1.0, 0.25, r)


func is_near_water(world_pos: Vector2, margin: float = WATER_REFLECTION_MARGIN) -> bool:
	var local := world_pos - WATER_CENTER
	var nx := local.x / (WATER_RADII.x + margin)
	var ny := local.y / (WATER_RADII.y + margin)
	return (nx * nx + ny * ny) <= 1.0


func water_polygon_screen(project_fn: Callable, segments: int = 36) -> PackedVector2Array:
	var points := PackedVector2Array()
	points.resize(segments)
	for i in segments:
		var angle := (float(i) / float(segments)) * TAU
		var world := WATER_CENTER + Vector2(cos(angle) * WATER_RADII.x, sin(angle) * WATER_RADII.y)
		points[i] = project_fn.call(world)
	return points


func _unprojected_to_world(vec: Vector2) -> Vector2:
	# Invert isometric screen projection (wx - wy, (wx + wy) * 0.5) for an
	# un-squashed hull-space direction (vec.x, vec.y * 0.5).
	var sy := vec.y * 0.5
	return Vector2(sy + vec.x * 0.5, sy - vec.x * 0.5)


func sample_tank(world_pos: Vector2, yaw: float) -> Dictionary:
	# Map the hull's un-squashed forward/right axes into isometric world space.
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
	# Positive pitch = nose up (climbing out); negative pitch = nose down (descending in).
	var pitch := atan2(front_avg - rear_avg, SAMPLE_HALF_LENGTH * 2.0)
	# Positive roll = right tread higher than left tread.
	var roll := atan2(right_avg - left_avg, SAMPLE_HALF_WIDTH * 2.0)

	var rough := maxf(roughness_at(world_pos), maxf(maxf(roughness_at(fl), roughness_at(fr)), maxf(roughness_at(rl), roughness_at(rr))))
	var center_depth := water_depth_at(world_pos)
	var edge_depth := maxf(maxf(water_depth_at(fl), water_depth_at(fr)), maxf(water_depth_at(rl), water_depth_at(rr)))
	var water_depth := maxf(center_depth, edge_depth * 0.65)
	var crater_dist := world_pos.distance_to(CRATER_CENTER)

	return {
		"elevation": elevation,
		"pitch": pitch,
		"roll": roll,
		"roughness": rough,
		"water_depth": water_depth,
		"center_water_depth": center_depth,
		"slope_along_heading": (front_avg - rear_avg) / (SAMPLE_HALF_LENGTH * 2.0),
		"in_crater": crater_dist <= CRATER_OUTER_RADIUS + 2.0,
		"near_water": is_near_water(world_pos),
	}
