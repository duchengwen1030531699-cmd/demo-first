class_name RiggedTree
extends StaticBody2D

# Reusable articulated pixel-art tree node inspired by Pixel Play (`pixel-play.js`).
# Core techniques ported at lightweight retro pixel resolution (no mouse drag):
#   1. Hierarchical trunk -> bough -> twig bone springs scaled by bone radius
#      (thick trunks slow & sturdy, thin twigs nimble & whippy).
#   2. Coprime dual-period Hermite spline wind (`SplineWind`) with depth lag.
#   3. Fine leaf-spray pieces weighted across multiple bones (`bind`).
#   4. 0.6px hysteresis snapping (eliminates sub-pixel shimmer AND .5-boundary flicker).
#   5. Pendulum falling leaves triggered by passing gusts or actor brushes.

const SplineWindScript = preload("res://terrain_engine/spline_wind.gd")

const HYSTERESIS := 0.6
const FREQ_TWIG := 2.5
const FREQ_TRUNK := 1.35
const DAMP_TWIG := 0.13
const DAMP_TRUNK := 0.24
const SWING_TWIG := 0.048
const SWING_TRUNK := 0.008
const MAX_RADIUS := 6.5
const MAX_LEAVES := 5

static var _rig_cache := {}

var shake_cooldown := 0.0
var _screen_pos := Vector2.ZERO
var _pivot := Vector2.ZERO
var _flip := false
var _phase_jitter := 0.0
var _ground_y := 0.0
var _canopy_h := 56.0
var _rng := RandomNumberGenerator.new()

var _visual_root: Node2D
var _leaf_layer: Node2D
var _trunk_sprite: Sprite2D

# Bone spring state
var _bone_count := 0
var _jx := PackedFloat32Array()
var _jy := PackedFloat32Array()
var _ex := PackedFloat32Array()
var _ey := PackedFloat32Array()
var _parent := PackedInt32Array()
var _depth := PackedInt32Array()
var _order: Array[int] = []
var _k := PackedFloat32Array()
var _c := PackedFloat32Array()
var _wn := PackedFloat32Array()
var _swing := PackedFloat32Array()
var _exposure := PackedFloat32Array()
var _ang := PackedFloat32Array()
var _ang_vel := PackedFloat32Array()
var _world_ang := PackedFloat32Array()
var _tx := PackedFloat32Array()
var _ty := PackedFloat32Array()
var _dx := PackedFloat32Array()
var _dy := PackedFloat32Array()
var _pending_hits: Array[Dictionary] = []

# Leaf-spray pieces
var _pieces: Array[Dictionary] = []
# Active pendulum falling leaves
var _leaves: Array[Dictionary] = []
var _clock := 0.0


static func _load_rig(rig_path: String) -> Dictionary:
	if _rig_cache.has(rig_path):
		return _rig_cache[rig_path]
	var f := FileAccess.open(rig_path, FileAccess.READ)
	if f == null:
		push_error("RiggedTree: failed to open %s" % rig_path)
		return {}
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	if not (data is Dictionary):
		push_error("RiggedTree: invalid JSON in %s" % rig_path)
		return {}
	var atlas_path := rig_path.get_base_dir().path_join(str(data.get("atlas", "")))
	var atlas_tex := load(atlas_path) as Texture2D
	if atlas_tex == null:
		push_error("RiggedTree: failed to load atlas %s" % atlas_path)
		return {}
	var entry := {"data": data, "atlas": atlas_tex}
	_rig_cache[rig_path] = entry
	return entry


func setup(rig_path: String, _world_pos: Vector2, screen_pos: Vector2, elevation: float,
		flip: bool = false, seed_val: int = 1) -> void:
	var rig := _load_rig(rig_path)
	if rig.is_empty():
		return
	var data: Dictionary = rig["data"]
	var atlas: Texture2D = rig["atlas"]

	_screen_pos = screen_pos
	position = screen_pos
	_flip = flip
	_rng.seed = seed_val
	_phase_jitter = _rng.randf_range(0.0, 4.8)

	var p_arr: Array = data.get("pivot", [42, 76])
	_pivot = Vector2(float(p_arr[0]), float(p_arr[1]))
	_ground_y = 0.0

	collision_layer = 1
	collision_mask = 0
	var col := CollisionShape2D.new()
	var shape := CircleShape2D.new()
	shape.radius = float(data.get("col_radius", 6.5))
	col.shape = shape
	add_child(col)

	_visual_root = Node2D.new()
	_visual_root.name = "VisualRoot"
	_visual_root.position = Vector2(0.0, -elevation)
	add_child(_visual_root)

	# Shadow layer
	var s_info: Dictionary = data.get("shadow", {})
	if not s_info.is_empty():
		var sh := _make_atlas_sprite(atlas, s_info["rect"], s_info["pos"], "Shadow")
		_visual_root.add_child(sh)

	# Back leaf-spray layer (tucked behind trunk branches for genuine 3D depth)
	var back_leaves := Node2D.new()
	back_leaves.name = "BackLeaves"
	_visual_root.add_child(back_leaves)

	# Trunk + branches layer
	var t_info: Dictionary = data.get("trunk", {})
	if not t_info.is_empty():
		_trunk_sprite = _make_atlas_sprite(atlas, t_info["rect"], t_info["pos"], "Trunk")
		_visual_root.add_child(_trunk_sprite)

	# Initialize hierarchical bone springs (exact Pixel Play `U1` scaling)
	_init_bones(data.get("bones", []))

	# Front leaf-spray pieces layer
	var leaves_holder := Node2D.new()
	leaves_holder.name = "Leaves"
	_visual_root.add_child(leaves_holder)

	_pieces.clear()
	var raw_pieces: Array = data.get("pieces", [])
	for i in raw_pieces.size():
		var pd: Dictionary = raw_pieces[i]
		var sp := _make_atlas_sprite(atlas, pd["rect"], pd["pos"], "Piece_%d" % i)
		if bool(pd.get("back", false)):
			back_leaves.add_child(sp)
		else:
			leaves_holder.add_child(sp)
		var pos_arr: Array = pd["pos"]
		var rect_arr: Array = pd["rect"]
		var rest := Vector2(
			(-float(pos_arr[0]) + _pivot.x - float(rect_arr[2])) if _flip else (float(pos_arr[0]) - _pivot.x),
			float(pos_arr[1]) - _pivot.y
		)
		var col_hex := str(pd.get("color", "#9fa650"))
		_pieces.append({
			"sprite": sp,
			"rest": rest,
			"bind": pd.get("bind", []),
			"height_frac": clampf((_pivot.y - (float(pos_arr[1]) + float(rect_arr[3]) * 0.5)) / maxf(_canopy_h, 1.0), 0.0, 1.0),
			"edge": float(pd.get("edge", 0.5)),
			"color": Color(col_hex),
			"held_x": 0.0,
			"held_y": 0.0,
		})

	_leaf_layer = Node2D.new()
	_leaf_layer.name = "FallingLeaves"
	_leaf_layer.z_index = 1
	_visual_root.add_child(_leaf_layer)


func _make_atlas_sprite(atlas: Texture2D, rect_arr: Array, pos_arr: Array, node_name: String) -> Sprite2D:
	var at := AtlasTexture.new()
	at.atlas = atlas
	at.region = Rect2(float(rect_arr[0]), float(rect_arr[1]), float(rect_arr[2]), float(rect_arr[3]))
	var sp := Sprite2D.new()
	sp.name = node_name
	sp.texture = at
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sp.centered = false
	sp.flip_h = _flip
	var rx := (-float(pos_arr[0]) + _pivot.x - float(rect_arr[2])) if _flip else (float(pos_arr[0]) - _pivot.x)
	var ry := float(pos_arr[1]) - _pivot.y
	sp.position = Vector2(rx, ry)
	return sp


func _init_bones(raw_bones: Array) -> void:
	_bone_count = raw_bones.size()
	_jx.resize(_bone_count)
	_jy.resize(_bone_count)
	_ex.resize(_bone_count)
	_ey.resize(_bone_count)
	_parent.resize(_bone_count)
	_depth.resize(_bone_count)
	_k.resize(_bone_count)
	_c.resize(_bone_count)
	_wn.resize(_bone_count)
	_swing.resize(_bone_count)
	_exposure.resize(_bone_count)
	_ang.resize(_bone_count)
	_ang_vel.resize(_bone_count)
	_world_ang.resize(_bone_count)
	_tx.resize(_bone_count)
	_ty.resize(_bone_count)
	_dx.resize(_bone_count)
	_dy.resize(_bone_count)
	_order.clear()

	var radii := PackedFloat32Array()
	radii.resize(_bone_count)
	var max_y := -1e6
	var min_y := 1e6
	for i in _bone_count:
		var b: Dictionary = raw_bones[i]
		var jx := float(b["jx"]) - _pivot.x
		var ex := float(b["ex"]) - _pivot.x
		if _flip:
			jx = -jx
			ex = -ex
		_jx[i] = jx
		_jy[i] = float(b["jy"]) - _pivot.y
		_ex[i] = ex
		_ey[i] = float(b["ey"]) - _pivot.y
		_parent[i] = int(b["parent"])
		_depth[i] = int(b["depth"])
		radii[i] = float(b["radius"])
		max_y = maxf(max_y, maxf(_jy[i], _ey[i]))
		min_y = minf(min_y, minf(_jy[i], _ey[i]))
	_canopy_h = maxf(1.0, max_y - min_y)

	# Topological parent-before-child evaluation order.
	var visited := PackedByteArray()
	visited.resize(_bone_count)
	while _order.size() < _bone_count:
		var progressed := false
		for i in _bone_count:
			if visited[i] == 0 and (_parent[i] < 0 or visited[_parent[i]] == 1):
				visited[i] = 1
				_order.append(i)
				progressed = true
		if not progressed:
			break

	var r_max := MAX_RADIUS
	for i in _bone_count:
		var p := clampf((radii[i] - 0.5) / maxf(r_max - 0.5, 0.5), 0.0, 1.0)
		var wn := TAU * lerpf(FREQ_TWIG, FREQ_TRUNK, p)
		var damp := lerpf(DAMP_TWIG, DAMP_TRUNK, p)
		_wn[i] = wn
		_k[i] = wn * wn
		_c[i] = 2.0 * damp * wn
		_swing[i] = lerpf(SWING_TWIG, SWING_TRUNK, sqrt(p))
		var mid_y := (_jy[i] + _ey[i]) * 0.5
		var h_norm := clampf((max_y - mid_y) / _canopy_h, 0.0, 1.0)
		_exposure[i] = pow(1.0 - p, 0.65) * (0.45 + 0.55 * h_norm) * _rng.randf_range(0.84, 1.16)
		_ang[i] = 0.0
		_ang_vel[i] = 0.0


func _snap(held: float, target: float) -> float:
	# 0.6px hysteresis snapping (direct from Pixel Play `F1` / `$`).
	return roundf(target) if absf(target - held) > HYSTERESIS else held


func shake(dir_x: float, strength: float = 1.0) -> void:
	if shake_cooldown > 0.0:
		return
	shake_cooldown = 0.75
	var dir := 1.0 if dir_x >= 0.0 else -1.0
	for i in _bone_count:
		var dv := dir * strength * _swing[i] * _wn[i] * (0.45 + 0.55 * _exposure[i])
		_pending_hits.append({"at": _clock + float(_depth[i]) * 0.028, "b": i, "dw": dv})
	_spawn_leaf(dir, true)
	if _rng.randf() < 0.65:
		_spawn_leaf(dir, true)


func step_wind(wind: SplineWindScript, delta: float) -> void:
	var dt := minf(delta, 0.04)
	_clock += dt
	shake_cooldown = maxf(0.0, shake_cooldown - dt)

	if not _pending_hits.is_empty():
		var remaining: Array[Dictionary] = []
		for h in _pending_hits:
			if float(h["at"]) <= _clock:
				_ang_vel[int(h["b"])] += float(h["dw"])
			else:
				remaining.append(h)
		_pending_hits = remaining

	var t_local := wind.spatial_time(_screen_pos) + _phase_jitter
	# Two substeps keep stiff trunk/twig springs crisp and overshoot-free.
	var sub_dt := dt * 0.5
	for _s in 2:
		for i in _bone_count:
			var target_ang := wind.wind_dir * wind.wind_speed * _swing[i] * _exposure[i] * wind.bone_wave(t_local, _depth[i]) * 3.8
			var accel := -_k[i] * (_ang[i] - target_ang) - _c[i] * _ang_vel[i]
			_ang_vel[i] += accel * sub_dt
			_ang[i] += _ang_vel[i] * sub_dt

	# Forward kinematics: accumulate parent -> child rotation & joint shift.
	for b in _order:
		var p := _parent[b]
		var p_ang := _world_ang[p] if p >= 0 else 0.0
		var p_tx := _tx[p] if p >= 0 else 0.0
		var p_ty := _ty[p] if p >= 0 else 0.0
		var local_ang := _ang[b]
		var cl := cos(local_ang)
		var sl := sin(local_ang)
		var lx := _jx[b] - (cl * _jx[b] - sl * _jy[b])
		var ly := _jy[b] - (sl * _jx[b] + cl * _jy[b])
		var cp := cos(p_ang)
		var sp := sin(p_ang)
		_world_ang[b] = p_ang + local_ang
		_tx[b] = cp * lx - sp * ly + p_tx
		_ty[b] = sp * lx + cp * ly + p_ty

		var cw := cos(_world_ang[b])
		var sw := sin(_world_ang[b])
		_dx[b] = cw * _ex[b] - sw * _ey[b] + _tx[b] - _ex[b]
		_dy[b] = sw * _ex[b] + cw * _ey[b] + _ty[b] - _ey[b]

	# Gentle cantilever lean from Pixel Play `V1`: (3p² - p³) / 2.
	var lean_px := wind.canopy_lean(t_local) * 2.4

	# Update leaf-spray piece positions with 0.6px hysteresis snapping.
	for piece in _pieces:
		var sx := 0.0
		var sy := 0.0
		var binds: Array = piece["bind"]
		for pair in binds:
			var bi := int(pair[0])
			var w := float(pair[1])
			sx += _dx[bi] * w
			sy += _dy[bi] * w
		var hp := clampf((float(piece["height_frac"]) - 0.06) / 0.94, 0.0, 1.0)
		sx += lean_px * (3.0 * hp * hp - hp * hp * hp) * 0.5
		var hx := _snap(float(piece["held_x"]), sx)
		var hy := _snap(float(piece["held_y"]), sy)
		if hx != float(piece["held_x"]) or hy != float(piece["held_y"]):
			piece["held_x"] = hx
			piece["held_y"] = hy
			(piece["sprite"] as Sprite2D).position = (piece["rest"] as Vector2) + Vector2(hx, hy)

	var gust := wind.gust_at(_screen_pos)
	if gust > 0.42 and _leaves.size() < MAX_LEAVES and _rng.randf() < dt * gust * 0.48:
		_spawn_leaf(wind.wind_dir, false)
	_step_leaves(dt, gust)


func get_debug_bones() -> Array:
	var list: Array = []
	for b in _order:
		var p := _parent[b]
		var p_ang := _world_ang[p] if p >= 0 else 0.0
		var p_tx := _tx[p] if p >= 0 else 0.0
		var p_ty := _ty[p] if p >= 0 else 0.0
		var cp := cos(p_ang)
		var sp := sin(p_ang)
		var a := Vector2(cp * _jx[b] - sp * _jy[b] + p_tx, sp * _jx[b] + cp * _jy[b] + p_ty)
		var cw := cos(_world_ang[b])
		var sw := sin(_world_ang[b])
		var b_pt := Vector2(cw * _ex[b] - sw * _ey[b] + _tx[b], sw * _ex[b] + cw * _ey[b] + _ty[b])
		list.append({"a": a, "b": b_pt, "depth": _depth[b]})
	return list


func _spawn_leaf(dir_x: float, forced: bool) -> void:
	if _leaf_layer == null or _leaves.size() >= MAX_LEAVES or _pieces.is_empty():
		return
	# Prefer exposed outer leaf sprays (`edge > 0.55`).
	var piece := _pieces[_rng.randi_range(0, _pieces.size() - 1)]
	for _try in 3:
		var cand := _pieces[_rng.randi_range(0, _pieces.size() - 1)]
		if float(cand["edge"]) >= float(piece["edge"]):
			piece = cand
	var start: Vector2 = (piece["rest"] as Vector2) + Vector2(float(piece["held_x"]) + 6.0, float(piece["held_y"]) + 4.0)
	var rect := ColorRect.new()
	rect.size = Vector2(2.0, 1.0)
	rect.color = piece["color"]
	rect.position = start.round()
	_leaf_layer.add_child(rect)
	_leaves.append({
		"node": rect,
		"phase": "air",
		"x": start.x,
		"y": start.y,
		"rx": roundf(start.x),
		"ry": roundf(start.y),
		"vx": dir_x * _rng.randf_range(8.0, 18.0) + _rng.randf_range(-4.0, 4.0),
		"vy": -_rng.randf_range(8.0, 16.0) if forced else -_rng.randf_range(2.0, 7.0),
		"pop": 0.18 if forced else 0.08,
		"fall": _rng.randf_range(9.0, 14.0),
		"arm": _rng.randf_range(5.0, 8.5),
		"swing": _rng.randf_range(0.55, 0.90),
		"omega": TAU / _rng.randf_range(1.25, 1.85),
		"pivot_x": start.x,
		"pivot_y": start.y,
		"drift": dir_x * _rng.randf_range(4.0, 10.0),
		"t": 0.0,
		"tau": 0.0,
		"rest_life": 1.4,
	})


func _step_leaves(dt: float, gust: float) -> void:
	for i in range(_leaves.size() - 1, -1, -1):
		var lf: Dictionary = _leaves[i]
		var node := lf["node"] as ColorRect
		lf["t"] = float(lf["t"]) + dt
		if lf["phase"] == "air":
			var t_val := float(lf["t"])
			if t_val < float(lf["pop"]):
				lf["vy"] = float(lf["vy"]) + 58.0 * dt
				lf["x"] = float(lf["x"]) + (float(lf["vx"]) + gust * 14.0) * dt
				lf["y"] = float(lf["y"]) + float(lf["vy"]) * dt
				lf["pivot_x"] = lf["x"]
				lf["pivot_y"] = float(lf["y"]) - float(lf["arm"])
			else:
				var tau := float(lf["tau"]) + dt
				lf["tau"] = tau
				lf["pivot_y"] = float(lf["pivot_y"]) + float(lf["fall"]) * dt
				lf["pivot_x"] = float(lf["pivot_x"]) + (float(lf["drift"]) + gust * 18.0) * dt
				lf["drift"] = float(lf["drift"]) * exp(-0.8 * dt)
				var sw_ang := float(lf["swing"]) * sin(float(lf["omega"]) * tau)
				lf["x"] = float(lf["pivot_x"]) + float(lf["arm"]) * sin(sw_ang)
				lf["y"] = float(lf["pivot_y"]) + float(lf["arm"]) * cos(sw_ang)
				# Flip leaf squash slightly as pendulum swings to edge.
				var frac := absf(sw_ang) / maxf(float(lf["swing"]), 0.01)
				node.size.y = 2.0 if frac < 0.45 else 1.0
			var rx := _snap(float(lf["rx"]), float(lf["x"]))
			var ry := _snap(float(lf["ry"]), float(lf["y"]))
			lf["rx"] = rx
			lf["ry"] = ry
			node.position = Vector2(rx, ry)
			if ry >= _ground_y:
				lf["phase"] = "rest"
				lf["ry"] = _ground_y
				lf["t"] = 0.0
				node.size.y = 1.0
				node.position.y = _ground_y
		else:
			var age := float(lf["t"])
			var life := float(lf["rest_life"])
			if age >= life:
				node.queue_free()
				_leaves.remove_at(i)
				continue
			if gust > 0.55:
				lf["x"] = float(lf["x"]) + gust * 10.0 * dt
				var rx2 := _snap(float(lf["rx"]), float(lf["x"]))
				lf["rx"] = rx2
				node.position.x = rx2
			node.modulate.a = clampf((1.0 - age / life) * 1.6, 0.0, 1.0)
