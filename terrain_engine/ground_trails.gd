class_name GroundTrails
extends Node2D

# Persistent isometric ground-decal ring buffer rendered in a single _draw() pass.
# Draws tank dual tread ruts (with transverse grouser bars), pickup dual tire
# tracks, and alternating NB3 walker boot prints, tinted by terrain biome and
# darkened when freshly exiting water. Renders at z_index = -3 (above Ground -10,
# WaterZone -5, IceZone -4; strictly below ground flora -2 and actors/walls 0).

const Tank = preload("res://scripts/tank_chassis.gd")
const TruckActor = preload("res://scripts/truck_actor.gd")

const SQUASH := 0.5
const MAX_MARKS := 900
const WET_DURATION := 3.2
const TELEPORT_DIST := 30.0
const TANK_STEP := 4.4
const TRUCK_STEP := 4.6
const WALKER_STEP := 5.5
const WALKER_RUN_STEP := 7.0

var _marks: Array[Dictionary] = []
var _states: Dictionary = {}
var _dirty := false


func _ready() -> void:
	name = "GroundTrails"
	z_index = -3
	light_mask = 1
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func mark_count() -> int:
	return _marks.size()


func add_scorch(screen_pos: Vector2, radius: float = 15.0) -> void:
	_push_mark(&"scorch", screen_pos, 0.0, radius * 2.0, radius * 2.0,
		Color(0.06, 0.05, 0.05, 0.68), Color(0.16, 0.13, 0.10, 0.45), 45.0, 12.0)
	_dirty = true
	queue_redraw()


func clear() -> void:
	_marks.clear()
	_states.clear()
	_dirty = false
	queue_redraw()


func step(actors: Array, delta: float) -> void:
	var dt := maxf(delta, 0.0)
	var changed := false

	# Age and prune expired decals.
	var write_idx := 0
	for i in _marks.size():
		var m: Dictionary = _marks[i]
		var next_age := float(m["age"]) + dt
		var total_life := float(m["hold"]) + float(m["fade"])
		if next_age >= total_life:
			changed = true
			continue
		if next_age > float(m["hold"]):
			changed = true
		m["age"] = next_age
		_marks[write_idx] = m
		write_idx += 1
	if write_idx < _marks.size():
		_marks.resize(write_idx)

	for actor in actors:
		if actor == null or not is_instance_valid(actor):
			continue
		var node := actor as Node2D
		if node == null:
			continue
		var wrecked_v: Variant = node.get(&"wrecked")
		if wrecked_v != null and bool(wrecked_v):
			continue

		var id := node.get_instance_id()
		var pos := node.position
		var yaw := _actor_yaw(node)
		var in_water := bool(node.get(&"in_water")) if node.get(&"in_water") != null else false
		var depth := float(node.get(&"water_depth")) if node.get(&"water_depth") != null else 0.0
		var surface_v: Variant = node.get(&"current_surface")
		var surface: StringName = surface_v if surface_v != null else &"flat"
		var elev := float(node.get(&"terrain_elevation")) if node.get(&"terrain_elevation") != null else 0.0
		var slip := float(node.get(&"lateral_slip_speed")) if node.get(&"lateral_slip_speed") != null else 0.0

		if not _states.has(id):
			_states[id] = {
				"prev_pos": pos,
				"prev_yaw": yaw,
				"dist_accum": 0.0,
				"step_side": 1.0,
				"wet_timer": WET_DURATION if in_water else 0.0,
			}
			continue

		var st: Dictionary = _states[id]
		if in_water:
			st["wet_timer"] = WET_DURATION
		else:
			st["wet_timer"] = maxf(0.0, float(st["wet_timer"]) - dt)

		var prev_pos: Vector2 = st["prev_pos"]
		var prev_yaw: float = float(st["prev_yaw"])
		st["prev_pos"] = pos
		st["prev_yaw"] = yaw

		# Ignore teleport/reset jumps.
		if pos.distance_to(prev_pos) > TELEPORT_DIST:
			st["dist_accum"] = 0.0
			continue

		# Do not stamp dry ground marks while submerged in deep water.
		if depth > 0.16:
			continue

		var unsq_delta := Vector2(pos.x - prev_pos.x, (pos.y - prev_pos.y) / SQUASH)
		var travel := unsq_delta.length()
		var wet_frac := clampf(float(st["wet_timer"]) / WET_DURATION, 0.0, 1.0)
		var is_tank := node.get(&"turret") != null
		var is_truck := (not is_tank) and node.get(&"stack") != null

		if is_tank:
			var pivot_dist := absf(angle_difference(prev_yaw, yaw)) * 20.0
			var acc := float(st["dist_accum"]) + travel + pivot_dist
			if acc >= TANK_STEP:
				acc = fmod(acc, TANK_STEP)
				var palette := _colors_for(surface, wet_frac, slip, &"tank")
				var right := Vector2.RIGHT.rotated(yaw)
				var half_track := Tank.TREAD_HALF_WIDTH * 0.78
				for side: float in [-1.0, 1.0]:
					var offset_flat := right * (half_track * side)
					var mark_pos := pos + Vector2(offset_flat.x, offset_flat.y * SQUASH - elev)
					_push_mark(&"tank", mark_pos, yaw, 6.6, 3.2, palette[0], palette[1], 18.0, 8.0)
				changed = true
			st["dist_accum"] = acc
		elif is_truck:
			var acc := float(st["dist_accum"]) + travel
			if acc >= TRUCK_STEP:
				acc = fmod(acc, TRUCK_STEP)
				var palette := _colors_for(surface, wet_frac, slip, &"truck")
				var right := Vector2.RIGHT.rotated(yaw)
				var half_track := TruckActor.WHEEL_HALF_TRACK * 0.90
				for side: float in [-1.0, 1.0]:
					var offset_flat := right * (half_track * side)
					var mark_pos := pos + Vector2(offset_flat.x, offset_flat.y * SQUASH - elev)
					_push_mark(&"truck", mark_pos, yaw, 3.2, 5.0, palette[0], palette[1], 15.0, 7.0)
				changed = true
			st["dist_accum"] = acc
		elif node.get(&"sprite") != null:
			var is_running := bool(node.get(&"is_running")) if node.get(&"is_running") != null else false
			var stride := WALKER_RUN_STEP if is_running else WALKER_STEP
			var acc := float(st["dist_accum"]) + travel
			if acc >= stride:
				acc = fmod(acc, stride)
				var step_side := -float(st["step_side"])
				st["step_side"] = step_side
				var palette := _colors_for(surface, wet_frac, slip, &"boot")
				var right := Vector2.RIGHT.rotated(yaw)
				var offset_flat := right * (step_side * 2.2)
				var mark_pos := pos + Vector2(offset_flat.x, offset_flat.y * SQUASH - elev)
				_push_mark(&"boot", mark_pos, yaw, 2.0, 2.8, palette[0], palette[1], 10.0, 6.0)
				changed = true
			st["dist_accum"] = acc

	if changed or _dirty:
		_dirty = false
		queue_redraw()


func _actor_yaw(node: Node2D) -> float:
	if node.get(&"hull") != null:
		var hull := node.get(&"hull") as Node2D
		if hull != null and hull.get(&"yaw") != null:
			return float(hull.get(&"yaw"))
	if node.get(&"stack") != null:
		var stack := node.get(&"stack") as Node2D
		if stack != null and stack.get(&"yaw") != null:
			return float(stack.get(&"yaw"))
	var h_v: Variant = node.get(&"heading")
	if h_v is Vector2:
		var h: Vector2 = h_v
		if h.length_squared() > 0.0001:
			return Vector2(h.x, h.y / SQUASH).angle() + PI * 0.5
	return 0.0


func _colors_for(surface: StringName, wet: float, slip: float, kind: StringName) -> Array[Color]:
	var fill := Color(0.13, 0.15, 0.16, 0.12 if kind == &"boot" else 0.24)
	var rim := Color(0.0, 0.0, 0.0, 0.0)
	match surface:
		&"snow":
			fill = Color(0.48, 0.57, 0.65, 0.48 if kind == &"boot" else 0.56)
			rim = Color(0.88, 0.94, 0.98, 0.22 if kind == &"boot" else 0.28)
		&"grass":
			fill = Color(0.17, 0.21, 0.12, 0.36 if kind == &"boot" else 0.44)
		&"ice":
			var a := clampf(0.28 + slip * 0.025, 0.28, 0.56)
			if kind == &"boot":
				a *= 0.65
			fill = Color(0.82, 0.93, 0.98, a)
		&"rough", &"slope":
			fill = Color(0.16, 0.13, 0.10, 0.38 if kind == &"boot" else 0.46)
	if wet > 0.01:
		var wet_color := Color(0.08, 0.12, 0.14, 0.40 if kind == &"boot" else 0.52)
		fill = fill.lerp(wet_color, clampf(wet * 0.85, 0.0, 0.85))
		fill.a = maxf(fill.a, (0.34 if kind == &"boot" else 0.46) * wet)
	return [fill, rim]


func _push_mark(kind: StringName, pos: Vector2, yaw: float, width: float, length: float,
		color: Color, rim_color: Color, hold: float, fade: float) -> void:
	if _marks.size() >= MAX_MARKS:
		_marks.remove_at(0)
	_marks.append({
		"kind": kind,
		"pos": pos,
		"yaw": yaw,
		"width": width,
		"length": length,
		"color": color,
		"rim_color": rim_color,
		"age": 0.0,
		"hold": hold,
		"fade": fade,
	})


func _iso_quad(center: Vector2, yaw: float, hw: float, hl: float) -> PackedVector2Array:
	var r := Vector2.RIGHT.rotated(yaw)
	var f := Vector2.UP.rotated(yaw)
	var pts := PackedVector2Array()
	for corner: Vector2 in [Vector2(-hw, -hl), Vector2(hw, -hl), Vector2(hw, hl), Vector2(-hw, hl)]:
		var d := r * corner.x + f * corner.y
		pts.append(center + Vector2(d.x, d.y * SQUASH))
	return pts


func _draw() -> void:
	for m: Dictionary in _marks:
		var age := float(m["age"])
		var hold := float(m["hold"])
		var fade := float(m["fade"])
		var alpha_scale := 1.0
		if age > hold:
			alpha_scale = clampf(1.0 - (age - hold) / maxf(0.01, fade), 0.0, 1.0)
		if alpha_scale <= 0.01:
			continue

		var pos: Vector2 = m["pos"]
		var yaw := float(m["yaw"])
		var hw := float(m["width"]) * 0.5
		var hl := float(m["length"]) * 0.5
		var col: Color = m["color"]
		col.a *= alpha_scale
		if m["kind"] == &"scorch":
			var rim_scorch: Color = m["rim_color"]
			rim_scorch.a *= alpha_scale
			const SEGS := 18
			var outer_pts := PackedVector2Array()
			var inner_pts := PackedVector2Array()
			for i in SEGS:
				var a := float(i) / float(SEGS) * TAU
				var d := Vector2(cos(a), sin(a) * SQUASH)
				outer_pts.append(pos + d * (hw * 1.15))
				inner_pts.append(pos + d * (hw * 0.62))
			draw_colored_polygon(outer_pts, rim_scorch)
			draw_colored_polygon(inner_pts, col)
			continue
		var rim: Color = m["rim_color"]
		if rim.a > 0.01:
			rim.a *= alpha_scale
			draw_colored_polygon(_iso_quad(pos, yaw, hw + 0.85, hl + 0.65), rim)
		draw_colored_polygon(_iso_quad(pos, yaw, hw, hl), col)

		if m["kind"] == &"tank":
			var grouser := col.darkened(0.28)
			grouser.a = minf(1.0, col.a * 1.15)
			var r := Vector2.RIGHT.rotated(yaw)
			var p0 := pos + Vector2(-r.x * (hw * 0.92), -r.y * (hw * 0.92) * SQUASH)
			var p1 := pos + Vector2(r.x * (hw * 0.92), r.y * (hw * 0.92) * SQUASH)
			draw_line(p0, p1, grouser, 1.0)
