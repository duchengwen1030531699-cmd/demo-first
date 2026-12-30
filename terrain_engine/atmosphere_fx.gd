class_name AtmosphereFX
extends Node2D

# Single-node pixel-art weather & vehicle exhaust atmosphere layer for exploration mode.
# Renders at z_index = 3 with light_mask = 1 so night dust motes naturally glint inside
# headlight cones while staying crisp and zero-leak (no per-particle child nodes).

const SQUASH := 0.5
const VIEW_SIZE := Vector2(384.0, 216.0)
const MARGIN := 24.0
const AMBIENT_COUNT := 72
const MAX_SMOKE := 120

var _ambient: Array[Dictionary] = []
var _smoke: Array[Dictionary] = []
var _exhaust_cd: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _snow_factor := 0.0
var _night_factor := 0.0
var _initialized := false


func _ready() -> void:
	name = "AtmosphereFX"
	z_index = 3
	light_mask = 1
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 20261231


func smoke_count() -> int:
	return _smoke.size()


func clear() -> void:
	_smoke.clear()
	_exhaust_cd.clear()
	_initialized = false
	queue_redraw()


func _ensure_ambient(camera_pan: Vector2, want_snow: bool) -> void:
	if _initialized and _ambient.size() == AMBIENT_COUNT:
		return
	_ambient.clear()
	var lo := camera_pan - Vector2(MARGIN, MARGIN)
	var hi := camera_pan + VIEW_SIZE + Vector2(MARGIN, MARGIN)
	for _i in AMBIENT_COUNT:
		_ambient.append(_make_ambient_particle(
			Vector2(_rng.randf_range(lo.x, hi.x), _rng.randf_range(lo.y, hi.y)),
			want_snow
		))
	_initialized = true


func _make_ambient_particle(pos: Vector2, is_snow: bool) -> Dictionary:
	if is_snow:
		return {
			"pos": pos,
			"vel": Vector2(_rng.randf_range(-16.0, -7.0), _rng.randf_range(18.0, 32.0)),
			"phase": _rng.randf() * TAU,
			"size": Vector2(2.0, 1.0) if _rng.randf() > 0.58 else Vector2(1.0, 1.0),
			"is_snow": true,
			"shade": _rng.randf(),
		}
	return {
		"pos": pos,
		"vel": Vector2(_rng.randf_range(8.0, 18.0), _rng.randf_range(-3.0, 4.0)),
		"phase": _rng.randf() * TAU,
		"size": Vector2(1.0, 1.0),
		"is_snow": false,
		"shade": _rng.randf(),
	}


func step(delta: float, camera_pan: Vector2, actors: Array,
		active_surface: StringName, night_factor: float) -> void:
	var dt := minf(maxf(delta, 0.0), 0.05)
	_clock += dt
	_night_factor = clampf(night_factor, 0.0, 1.0)
	var target_snow := 1.0 if (active_surface == &"snow" or active_surface == &"ice") else 0.0
	_snow_factor = move_toward(_snow_factor, target_snow, dt * 1.4)
	var want_snow := _snow_factor > 0.35

	_ensure_ambient(camera_pan, want_snow)

	var lo := camera_pan - Vector2(MARGIN, MARGIN)
	var hi := camera_pan + VIEW_SIZE + Vector2(MARGIN, MARGIN)
	var span := hi - lo
	for i in _ambient.size():
		var p: Dictionary = _ambient[i]
		var pos: Vector2 = p["pos"]
		var vel: Vector2 = p["vel"]
		var ph := float(p["phase"])
		var is_snow := bool(p["is_snow"])
		if is_snow:
			pos.x += (vel.x + sin(_clock * 1.8 + ph) * 7.0) * dt
			pos.y += vel.y * dt
		else:
			pos.x += vel.x * dt
			pos.y += (vel.y + sin(_clock * 0.9 + ph) * 3.0) * dt

		var wrapped := false
		if pos.x < lo.x:
			pos.x += span.x
			wrapped = true
		elif pos.x > hi.x:
			pos.x -= span.x
			wrapped = true
		if pos.y < lo.y:
			pos.y += span.y
			wrapped = true
		elif pos.y > hi.y:
			pos.y -= span.y
			wrapped = true

		if wrapped and is_snow != want_snow:
			_ambient[i] = _make_ambient_particle(pos, want_snow)
		else:
			p["pos"] = pos
			_ambient[i] = p

	# Age exhaust smoke puffs.
	var write_idx := 0
	for i in _smoke.size():
		var s: Dictionary = _smoke[i]
		var age := float(s["age"]) + dt
		var life := float(s["life"])
		if age >= life:
			continue
		var pos: Vector2 = s["pos"]
		var vel: Vector2 = s["vel"]
		vel *= exp(-1.8 * dt)
		pos += vel * dt
		s["age"] = age
		s["pos"] = pos
		s["vel"] = vel
		_smoke[write_idx] = s
		write_idx += 1
	if write_idx < _smoke.size():
		_smoke.resize(write_idx)

	# Emit exhaust puffs from live vehicles.
	for actor in actors:
		if actor == null or not is_instance_valid(actor):
			continue
		var node := actor as Node2D
		if node == null:
			continue
		var wrecked_v: Variant = node.get(&"wrecked")
		if wrecked_v != null and bool(wrecked_v):
			continue
		var is_tank := node.get(&"turret") != null
		var is_truck := (not is_tank) and node.get(&"stack") != null
		if not is_tank and not is_truck:
			continue

		var id := node.get_instance_id()
		var cd := maxf(0.0, float(_exhaust_cd.get(id, 0.0)) - dt)
		if cd > 0.0:
			_exhaust_cd[id] = cd
			continue

		var spd := (node as CharacterBody2D).velocity.length() if node is CharacterBody2D else 0.0
		var spd_ratio := clampf(spd / 70.0, 0.0, 1.0)
		_exhaust_cd[id] = lerpf(0.36, 0.10, spd_ratio)

		var hull_node := node.get(&"hull") as Node2D
		var yaw := float(hull_node.get(&"yaw")) if hull_node != null and hull_node.get(&"yaw") != null else 0.0
		var back_dir := Vector2.DOWN.rotated(yaw)
		var back_screen := Vector2(back_dir.x, back_dir.y * SQUASH)
		if is_tank:
			for side: float in [-10.5, 10.5]:
				var puff_pos := _exhaust_point(node, hull_node, Vector2(side, 34.0), 14.0, back_screen * 18.0)
				_spawn_smoke(puff_pos, back_screen * lerpf(6.0, 16.0, spd_ratio), spd_ratio)
		else:
			var puff_pos := _exhaust_point(node, hull_node, Vector2(8.5, 32.0), 5.5, back_screen * 16.0)
			_spawn_smoke(puff_pos, back_screen * lerpf(7.0, 18.0, spd_ratio), spd_ratio)

	queue_redraw()


func _exhaust_point(actor: Node2D, hull_node: Node2D, local_flat: Vector2, local_z: float,
		fallback_off: Vector2) -> Vector2:
	if hull_node != null and hull_node.has_method(&"project_body_point"):
		return actor.position + (hull_node.call(&"project_body_point", local_flat, local_z) as Vector2)
	return actor.position + fallback_off + Vector2(0.0, -local_z)


func _spawn_smoke(pos: Vector2, drift: Vector2, spd_ratio: float) -> void:
	if _smoke.size() >= MAX_SMOKE:
		_smoke.remove_at(0)
	_smoke.append({
		"pos": pos + Vector2(_rng.randf_range(-1.2, 1.2), _rng.randf_range(-1.0, 1.0)),
		"vel": drift + Vector2(_rng.randf_range(-4.0, 4.0), _rng.randf_range(-22.0, -12.0)),
		"age": 0.0,
		"life": _rng.randf_range(0.65, 0.95),
		"dark": spd_ratio,
	})


func _draw() -> void:
	# 1. Exhaust smoke puffs.
	for s: Dictionary in _smoke:
		var t := clampf(float(s["age"]) / maxf(0.01, float(s["life"])), 0.0, 1.0)
		var alpha := (1.0 - t) * lerpf(0.32, 0.56, float(s["dark"]))
		if alpha <= 0.02:
			continue
		var shade := lerpf(0.62, 0.34, float(s["dark"]))
		shade = lerpf(shade, 0.72, t * 0.45)
		var col := Color(shade, shade * 0.98, shade * 0.94, alpha)
		var sz := Vector2(roundf(lerpf(2.0, 5.0, t)), roundf(lerpf(2.0, 4.0, t)))
		var p := (s["pos"] as Vector2 - sz * 0.5).round()
		draw_rect(Rect2(p, sz), col)

	# 2. Ambient snow or wasteland dust motes.
	for p: Dictionary in _ambient:
		var pos := (p["pos"] as Vector2).round()
		var sz: Vector2 = p["size"]
		var sh := float(p["shade"])
		if bool(p["is_snow"]):
			var col := Color("#edf6fc") if sh > 0.45 else Color("#c8dfec")
			col.a = lerpf(0.55, 0.85, sh)
			draw_rect(Rect2(pos, sz), col)
		else:
			var col := Color("#c9b79c") if sh > 0.45 else Color("#9c8c76")
			col.a = lerpf(0.24, 0.44, sh) * lerpf(1.0, 1.35, _night_factor)
			draw_rect(Rect2(pos, sz), col)
