class_name DestructibleProps
extends Node2D

# Wasteland destructible props for exploration mode:
#   - Red fuel barrels: explode on cannon fire with staggered chain detonation.
#   - Wooden crates: shatter on cannon fire OR get crushed immediately by a moving Tank.
# Uses StaticBody2D colliders (collision_layer = 1) that disable cleanly on destruction,
# leaving flattened scorched drums / scattered planks at z_index = -2.

signal barrel_detonated(screen_pos: Vector2)
signal crate_shattered(screen_pos: Vector2)

const TerrainEngine = preload("res://terrain_engine/terrain_field.gd")
const SQUASH := 0.5
const CHAIN_RADIUS := 54.0
const CHAIN_DELAY := 0.14
const CRUSH_DIST := 42.0

const PROP_LAYOUT := [
	# Fuel depot west of south_barricade (3-barrel chain cluster).
	{"kind": "barrel", "pos": Vector2(-48.0, 86.0)},
	{"kind": "barrel", "pos": Vector2(-66.0, 90.0)},
	{"kind": "barrel", "pos": Vector2(-56.0, 104.0)},
	# Wooden crates east of south_barricade.
	{"kind": "crate", "pos": Vector2(28.0, 88.0)},
	{"kind": "crate", "pos": Vector2(40.0, 96.0)},
	# Open concrete crate lane north of START (ideal for tank crushing).
	{"kind": "crate", "pos": Vector2(-42.0, -32.0)},
	{"kind": "crate", "pos": Vector2(-28.0, -32.0)},
	{"kind": "crate", "pos": Vector2(-14.0, -32.0)},
	# Fuel depot north of central_west_wall.
	{"kind": "barrel", "pos": Vector2(-96.0, -6.0)},
	{"kind": "barrel", "pos": Vector2(-80.0, -10.0)},
	{"kind": "barrel", "pos": Vector2(-88.0, -22.0)},
	# Fuel depot east of north_bunker.
	{"kind": "barrel", "pos": Vector2(-24.0, -122.0)},
	{"kind": "barrel", "pos": Vector2(-10.0, -116.0)},
	{"kind": "barrel", "pos": Vector2(-18.0, -134.0)},
	# Snow bunker supply crates.
	{"kind": "crate", "pos": Vector2(212.0, -112.0)},
	{"kind": "crate", "pos": Vector2(226.0, -110.0)},
	# Meadow ruin outpost.
	{"kind": "crate", "pos": Vector2(-192.0, 42.0)},
	{"kind": "barrel", "pos": Vector2(-180.0, 48.0)},
]


class PropVisual extends Node2D:
	var kind: StringName = &"barrel"
	var destroyed := false
	var elevation := 0.0

	func _ready() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		light_mask = 1

	func _draw() -> void:
		if destroyed:
			if kind == &"barrel":
				_draw_wrecked_barrel()
			else:
				_draw_wrecked_crate()
			return
		if kind == &"barrel":
			_draw_barrel()
		else:
			_draw_crate()

	func _draw_barrel() -> void:
		var y0 := -elevation
		# Contact shadow.
		draw_colored_polygon(PackedVector2Array([
			Vector2(-6, y0 + 1), Vector2(2, y0 - 2), Vector2(9, y0 + 2), Vector2(1, y0 + 5),
		]), Color(0.04, 0.07, 0.09, 0.40))
		# Cylinder body.
		draw_rect(Rect2(-5, y0 - 11, 10, 12), Color("#8c2d22"))
		draw_rect(Rect2(-5, y0 - 11, 4, 12), Color("#ad3c2d"))
		draw_rect(Rect2(2, y0 - 11, 3, 12), Color("#631d16"))
		# Hazard stripe + metal ribs.
		draw_rect(Rect2(-5, y0 - 7, 10, 3), Color("#e6b34c"))
		draw_rect(Rect2(2, y0 - 7, 3, 3), Color("#b58732"))
		draw_line(Vector2(-5, y0 - 3), Vector2(4, y0 - 3), Color("#4f1812"), 1.0)
		draw_line(Vector2(-5, y0 - 9), Vector2(4, y0 - 9), Color("#4f1812"), 1.0)
		# Metallic top lid (2:1 isometric ellipse).
		draw_colored_polygon(PackedVector2Array([
			Vector2(-5, y0 - 11), Vector2(-3, y0 - 13), Vector2(3, y0 - 13),
			Vector2(5, y0 - 11), Vector2(3, y0 - 9), Vector2(-3, y0 - 9),
		]), Color("#8f9696"))
		draw_rect(Rect2(-2, y0 - 12, 2, 1), Color("#c2c9c7"))
		draw_rect(Rect2(1, y0 - 11, 2, 1), Color("#3b4244"))

	func _draw_wrecked_barrel() -> void:
		var y0 := -elevation
		draw_colored_polygon(PackedVector2Array([
			Vector2(-6, y0 + 1), Vector2(0, y0 - 2), Vector2(7, y0 + 1), Vector2(0, y0 + 4),
		]), Color(0.10, 0.08, 0.07, 0.72))
		draw_rect(Rect2(-4, y0 - 1, 7, 3), Color("#3b231f"))
		draw_rect(Rect2(1, y0, 4, 2), Color("#59524c"))

	func _draw_crate() -> void:
		var y0 := -elevation
		# Contact shadow.
		draw_colored_polygon(PackedVector2Array([
			Vector2(-8, y0 + 1), Vector2(2, y0 - 4), Vector2(11, y0 + 1), Vector2(1, y0 + 6),
		]), Color(0.04, 0.07, 0.09, 0.36))
		# Isometric wooden box corners.
		var b_l := Vector2(-8, y0)
		var b_c := Vector2(0, y0 + 4)
		var b_r := Vector2(8, y0)
		var t_t := Vector2(0, y0 - 13)
		var t_l := Vector2(-8, y0 - 9)
		var t_c := Vector2(0, y0 - 5)
		var t_r := Vector2(8, y0 - 9)
		# Top face.
		draw_colored_polygon(PackedVector2Array([t_t, t_r, t_c, t_l]), Color("#a88454"))
		# Left face.
		draw_colored_polygon(PackedVector2Array([t_l, t_c, b_c, b_l]), Color("#785a35"))
		# Right face.
		draw_colored_polygon(PackedVector2Array([t_c, t_r, b_r, b_c]), Color("#5a4227"))
		# Plank seams & diagonal brace.
		draw_polyline(PackedVector2Array([t_t, t_r, t_c, t_l, t_t]), Color("#c7a675"), 1.0)
		draw_line(t_l, b_c, Color("#4a351e"), 1.0)
		draw_line(t_c, b_r, Color("#3a2816"), 1.0)
		draw_line(t_c, b_c, Color("#3d2b18"), 1.0)

	func _draw_wrecked_crate() -> void:
		var y0 := -elevation
		draw_rect(Rect2(-6, y0 - 1, 7, 2), Color("#6e5230"))
		draw_rect(Rect2(-1, y0 + 1, 6, 2), Color("#4e3921"))
		draw_rect(Rect2(2, y0 - 2, 5, 2), Color("#85643b"))
		draw_rect(Rect2(-4, y0 + 2, 4, 1), Color("#3b2a17"))


class DebrisBurst extends Node2D:
	var chips: Array[Dictionary] = []
	var age := 0.0
	var duration := 0.55

	func setup(origin: Vector2, colors: Array[Color], count: int = 12) -> void:
		position = origin
		z_index = 2
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		for _i in count:
			var a := rng.randf() * TAU
			var spd := rng.randf_range(22.0, 56.0)
			chips.append({
				"pos": Vector2(rng.randf_range(-3.0, 3.0), rng.randf_range(-6.0, -2.0)),
				"vel": Vector2(cos(a) * spd, sin(a) * spd * 0.45 - rng.randf_range(28.0, 52.0)),
				"col": colors[rng.randi_range(0, colors.size() - 1)],
				"sz": Vector2(2.0, 1.0) if rng.randf() > 0.35 else Vector2(2.0, 2.0),
			})

	func _process(delta: float) -> void:
		age += delta
		if age >= duration:
			queue_free()
			return
		for c: Dictionary in chips:
			var v: Vector2 = c["vel"]
			v.y += 145.0 * delta
			c["vel"] = v
			c["pos"] = (c["pos"] as Vector2) + v * delta
		queue_redraw()

	func _draw() -> void:
		var fade := clampf(1.0 - age / duration, 0.0, 1.0)
		for c: Dictionary in chips:
			var col: Color = c["col"]
			col.a *= fade
			draw_rect(Rect2((c["pos"] as Vector2).round(), c["sz"]), col)


var _props: Array[Dictionary] = []
var _yard: Node2D


func populate(terrain: TerrainEngine, yard: Node2D, project_fn: Callable) -> void:
	_yard = yard
	_props.clear()
	for i in PROP_LAYOUT.size():
		var spec: Dictionary = PROP_LAYOUT[i]
		var kind := StringName(str(spec["kind"]))
		var wp: Vector2 = spec["pos"]
		var sp: Vector2 = project_fn.call(wp)
		var elev := terrain.height_at(wp)

		var body := StaticBody2D.new()
		body.name = "Prop_%s_%d" % [str(kind), i]
		body.position = sp
		body.collision_layer = 1
		body.collision_mask = 0

		var col := CollisionShape2D.new()
		var circle := CircleShape2D.new()
		circle.radius = 6.5 if kind == &"barrel" else 7.5
		col.shape = circle
		body.add_child(col)

		var vis := PropVisual.new()
		vis.name = "Visual"
		vis.kind = kind
		vis.elevation = elev
		body.add_child(vis)

		yard.add_child(body)
		_props.append({
			"kind": kind,
			"body": body,
			"col": col,
			"vis": vis,
			"pos": sp,
			"hit_pos": sp + Vector2(0.0, -elev - 6.0),
			"hit_radius": 10.0 if kind == &"barrel" else 11.0,
			"destroyed": false,
			"pending": -1.0,
		})


func raycast_hit(origin: Vector2, endpoint: Vector2) -> Dictionary:
	var seg := endpoint - origin
	var seg_len_sq := seg.length_squared()
	if seg_len_sq < 0.001:
		return {"hit": false}
	var best_t := 2.0
	var best_prop: Dictionary = {}
	var best_pt := Vector2.ZERO
	for entry: Dictionary in _props:
		if bool(entry["destroyed"]):
			continue
		var center: Vector2 = entry["hit_pos"]
		var r := float(entry["hit_radius"])
		var oc := origin - center
		var b := 2.0 * oc.dot(seg)
		var c := oc.dot(oc) - r * r
		var disc := b * b - 4.0 * seg_len_sq * c
		if disc < 0.0:
			continue
		var t := (-b - sqrt(disc)) / (2.0 * seg_len_sq)
		if t >= 0.0 and t <= 1.0 and t < best_t:
			best_t = t
			best_prop = entry
			best_pt = origin + seg * t
	if best_prop.is_empty():
		return {"hit": false}
	return {"hit": true, "prop": best_prop, "fraction": best_t, "point": best_pt}


func trigger_hit(entry: Dictionary, delay: float = 0.0) -> void:
	if bool(entry["destroyed"]):
		return
	var cur := float(entry["pending"])
	if cur >= 0.0 and cur <= delay:
		return
	entry["pending"] = maxf(0.0, delay)


func step(delta: float, tank: Node2D) -> void:
	# 1. Fire pending delayed / chain-reaction destructions.
	for entry: Dictionary in _props:
		if bool(entry["destroyed"]):
			continue
		var pend := float(entry["pending"])
		if pend < 0.0:
			continue
		pend -= delta
		entry["pending"] = pend
		if pend <= 0.0:
			_destroy_prop(entry)

	# 2. Heavy tank crushes wooden crates on contact or overlap.
	if tank != null and is_instance_valid(tank):
		var wrecked := bool(tank.get(&"wrecked")) if tank.get(&"wrecked") != null else false
		var speed := (tank as CharacterBody2D).velocity.length() if tank is CharacterBody2D else 0.0
		var last_col: KinematicCollision2D = tank.get(&"last_collision")
		var hit_body: Object = last_col.get_collider() if last_col != null else null
		if not wrecked:
			for entry: Dictionary in _props:
				if bool(entry["destroyed"]) or entry["kind"] != &"crate":
					continue
				var dist := (entry["pos"] as Vector2).distance_to(tank.position)
				if (hit_body == entry["body"]) or (speed > 14.0 and dist <= CRUSH_DIST):
					_destroy_prop(entry)


func _destroy_prop(entry: Dictionary) -> void:
	if bool(entry["destroyed"]):
		return
	entry["destroyed"] = true
	entry["pending"] = -1.0
	var col := entry["col"] as CollisionShape2D
	col.set_deferred(&"disabled", true)
	var vis := entry["vis"] as PropVisual
	vis.destroyed = true
	vis.z_index = -2
	vis.queue_redraw()
	var body := entry["body"] as StaticBody2D
	body.z_index = -2

	var sp: Vector2 = entry["pos"]
	var hit_sp: Vector2 = entry["hit_pos"]
	if _yard != null and is_instance_valid(_yard):
		var debris := DebrisBurst.new()
		if entry["kind"] == &"barrel":
			debris.setup(hit_sp, [Color("#d94c38"), Color("#ffbe5c"), Color("#423834"), Color("#8c8d8e")], 14)
		else:
			debris.setup(hit_sp, [Color("#a88454"), Color("#785a35"), Color("#5a4227"), Color("#c7a675")], 12)
		_yard.add_child(debris)

	if entry["kind"] == &"barrel":
		barrel_detonated.emit(sp)
		# Trigger staggered chain reaction on nearby barrels and shatter nearby crates.
		for other: Dictionary in _props:
			if bool(other["destroyed"]) or other == entry:
				continue
			if (other["pos"] as Vector2).distance_to(sp) <= CHAIN_RADIUS:
				trigger_hit(other, CHAIN_DELAY)
	else:
		crate_shattered.emit(sp)


func intact_count(kind: StringName = &"") -> int:
	var count := 0
	for entry: Dictionary in _props:
		if bool(entry["destroyed"]):
			continue
		if kind == &"" or entry["kind"] == kind:
			count += 1
	return count


func reset() -> void:
	for entry: Dictionary in _props:
		entry["destroyed"] = false
		entry["pending"] = -1.0
		var col := entry["col"] as CollisionShape2D
		col.set_deferred(&"disabled", false)
		var body := entry["body"] as StaticBody2D
		body.z_index = 0
		var vis := entry["vis"] as PropVisual
		vis.destroyed = false
		vis.z_index = 0
		vis.queue_redraw()
