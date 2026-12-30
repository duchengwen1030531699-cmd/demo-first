class_name PlyTree
extends StaticBody2D

# Reusable Godot 4 component for true 2.5D volumetric `ply2d-stack/1` vegetation.
# Renders horizontal slice strips (`*_slices.png`, ground layer z=0 first) with
# the project's native 2:1 isometric projection (`squash = 0.5`), matching tanks,
# trucks, and walls 1:1. Includes:
#   - Per-slice cantilever wind sway `(3p^2 - p^3)/2` + upper-canopy flutter
#     with 0.6px hysteresis snapping (zero shimmer)
#   - Layered southeast 2.5D contact shadow (`z_index = -1`, never covers vehicles)
#   - Smooth canopy occlusion fade when an actor drives behind the trunk
#   - Pendulum falling leaves triggered by strong gusts or `shake()`
# API mirrors `PixelPlayTree` so `VegetationSystem` and `VegetationStudio` can
# switch seamlessly between Option A and Option B.

static var _cache := {}


class IsoShadow extends Node2D:
	var rx := 18.0
	var ry := 8.5

	func _draw() -> void:
		var outer := PackedVector2Array()
		var inner := PackedVector2Array()
		var segs := 20
		var shift := Vector2(rx * 0.28, ry * 0.16)
		for i in segs:
			var a := float(i) / float(segs) * TAU
			outer.append(shift + Vector2(cos(a) * rx, sin(a) * ry))
			inner.append(shift * 0.65 + Vector2(cos(a) * rx * 0.62, sin(a) * ry * 0.62))
		draw_colored_polygon(outer, Color(0.06, 0.11, 0.08, 0.25))
		draw_colored_polygon(inner, Color(0.04, 0.08, 0.06, 0.20))


class StackDrawer extends Node2D:
	var sheet: Texture2D
	var slices: int = 1
	var frame_w: int = 1
	var frame_h: int = 1
	var squash: float = 0.5
	var spacing: float = 1.15
	var yaw: float = 0.0
	var height_shade: float = 0.14
	var base_elevation: float = 0.0
	var wind_offset_x: float = 0.0
	var flutter_phase: float = 0.0
	var flutter_amp: float = 0.0
	var slice_sway: PackedFloat32Array = PackedFloat32Array()

	func _ready() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	func ensure_sway_buffer() -> void:
		if slice_sway.size() != slices:
			slice_sway.resize(slices)
			for i in slices:
				slice_sway[i] = 0.0

	func _draw() -> void:
		if sheet == null or slices <= 0 or frame_w <= 0 or frame_h <= 0:
			return
		ensure_sway_buffer()
		var dst := Rect2(-float(frame_w) * 0.5, -float(frame_h) * 0.5, float(frame_w), float(frame_h))
		var rot := Transform2D(yaw, Vector2.ZERO)
		var inv_max := 1.0 / maxf(1.0, float(slices - 1))
		for i in slices:
			var t := float(i) * inv_max
			var sx := slice_sway[i]
			var sy := -base_elevation - float(i) * spacing
			var xform := Transform2D(0.0, Vector2(1.0, squash), 0.0, Vector2(sx, sy)) * rot
			draw_set_transform_matrix(xform)
			var src := Rect2(float(i * frame_w), 0.0, float(frame_w), float(frame_h))
			var shade := lerpf(1.0 - height_shade, 1.0, t)
			draw_texture_rect_region(sheet, dst, src, Color(shade, shade, shade, 1.0))
		draw_set_transform_matrix(Transform2D.IDENTITY)


class LeafLayer extends Node2D:
	var leaves: Array[Dictionary] = []

	func _draw() -> void:
		for lf in leaves:
			var pos: Vector2 = lf["pos"]
			var col: Color = lf["color"]
			var age: float = lf["age"]
			var life: float = lf["life"]
			var alpha := clampf((1.0 - age / maxf(0.1, life)) * 1.8, 0.0, 1.0)
			var sz := Vector2(2.0, 1.0) if (int(age * 6.0) % 2 == 0) else Vector2(1.5, 1.5)
			draw_rect(Rect2(pos.round(), sz), Color(col.r, col.g, col.b, alpha))


var squash := 0.5
var spacing := 1.15
var yaw := 0.0
var height_shade := 0.14
var current_state: String = "idle"
var shake_cooldown := 0.0

var _visual_root: Node2D
var _shadow: IsoShadow
var _drawer: StackDrawer
var _leaf_layer: LeafLayer
var _meta := {}
var _base_scale := 1.0
var _elevation := 0.0
var _is_solid := true
var _is_bush := false
var _wind_response := 1.0
var _canopy_rx := 22.0
var _canopy_h := 46.0
var _leaf_colors: Array[Color] = []

var _occlusion_alpha := 1.0
var _phase := 0.0
var _clock := 0.0
var _shake_x := 0.0
var _shake_vel := 0.0
var _gust_smooth := 0.0
var _rng := RandomNumberGenerator.new()


static func _load_stack(manifest_path: String) -> Dictionary:
	if _cache.has(manifest_path):
		return _cache[manifest_path]
	var text := FileAccess.get_file_as_string(manifest_path)
	if text.is_empty():
		push_error("PlyTree: cannot open %s" % manifest_path)
		return {}
	var data = JSON.parse_string(text)
	if not (data is Dictionary):
		push_error("PlyTree: invalid JSON %s" % manifest_path)
		return {}
	var files: Dictionary = data.get("files", {})
	var rel_png := str(files.get("slices", ""))
	if rel_png.is_empty():
		push_error("PlyTree: missing files.slices in %s" % manifest_path)
		return {}
	var png_path := manifest_path.get_base_dir().path_join(rel_png)
	var sheet: Texture2D = null
	if ResourceLoader.exists(png_path):
		sheet = load(png_path) as Texture2D
	if sheet == null:
		var abs_path := ProjectSettings.globalize_path(png_path)
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			sheet = ImageTexture.create_from_image(img)
	if sheet == null:
		push_error("PlyTree: cannot load sheet %s" % png_path)
		return {}

	var size_arr: Array = data.get("size", [44, 44, 38])
	var slices := maxi(1, int(data.get("slices", size_arr[2] if size_arr.size() >= 3 else 1)))
	var frame_w := maxi(1, int(sheet.get_width() / slices))
	var frame_h := maxi(1, sheet.get_height())
	var entry := {
		"sheet": sheet,
		"slices": slices,
		"frame_w": frame_w,
		"frame_h": frame_h,
		"meta": data.get("meta", {}),
	}
	_cache[manifest_path] = entry
	return entry


func setup(manifest_path: String, screen_pos: Vector2, elevation: float = 0.0,
		visual_scale: float = 1.0, seed_val: int = 1, solid: bool = true) -> void:
	var pack := _load_stack(manifest_path)
	if pack.is_empty():
		return
	_meta = pack["meta"]
	_base_scale = visual_scale
	_elevation = elevation
	_is_solid = solid
	_is_bush = str(_meta.get("kind", "tree")) == "bush"
	_wind_response = float(_meta.get("wind_response", 1.0))
	spacing = float(_meta.get("slice_spacing", spacing))
	position = screen_pos

	_rng.seed = seed_val
	_phase = _rng.randf() * TAU
	yaw = _rng.randf() * TAU

	_leaf_colors.clear()
	for hex_c in _meta.get("leaf_colors", []):
		_leaf_colors.append(Color(str(hex_c)))

	var slices: int = pack["slices"]
	var frame_w: int = pack["frame_w"]
	var frame_h: int = pack["frame_h"]
	var c_rad := float(_meta.get("canopy_radius", float(frame_w) * 0.44))
	var shadow_radius := float(_meta.get("shadow_radius", c_rad * (0.96 if _is_bush else 0.92)))
	_canopy_rx = c_rad * visual_scale
	_canopy_h = float(slices) * spacing * visual_scale

	collision_mask = 0
	if solid:
		collision_layer = 1
		var col := CollisionShape2D.new()
		var shape := CircleShape2D.new()
		shape.radius = maxf(4.5, 5.5 * visual_scale)
		col.shape = shape
		add_child(col)
	else:
		collision_layer = 0

	_visual_root = Node2D.new()
	_visual_root.name = "VisualRoot"
	_visual_root.scale = Vector2(visual_scale, visual_scale)
	add_child(_visual_root)

	# 0. Soft 2.5D southeast contact shadow (z_index = -1 stays under vehicles).
	_shadow = IsoShadow.new()
	_shadow.name = "IsoShadow"
	_shadow.z_index = -1
	_shadow.position = Vector2(0.0, -elevation)
	_shadow.rx = shadow_radius
	_shadow.ry = shadow_radius * squash
	_visual_root.add_child(_shadow)

	# 1. Volumetric horizontal slice stack.
	_drawer = StackDrawer.new()
	_drawer.name = "StackDrawer"
	_drawer.sheet = pack["sheet"]
	_drawer.slices = slices
	_drawer.frame_w = frame_w
	_drawer.frame_h = frame_h
	_drawer.squash = squash
	_drawer.spacing = spacing
	_drawer.yaw = yaw
	_drawer.height_shade = height_shade
	_drawer.base_elevation = elevation
	_drawer.ensure_sway_buffer()
	_visual_root.add_child(_drawer)

	# 2. Pendulum falling leaves layer.
	_leaf_layer = LeafLayer.new()
	_leaf_layer.name = "LeafLayer"
	_leaf_layer.z_index = 1
	_visual_root.add_child(_leaf_layer)

	_update_slice_sway(0.0, 1.0, false)


func shake(force: bool = false) -> void:
	if not force and shake_cooldown > 0.0:
		return
	shake_cooldown = 1.6
	var dir := 1.0 if _rng.randf() > 0.5 else -1.0
	_shake_vel += dir * (38.0 if not _is_bush else 28.0)
	var burst := 5 if not _is_bush else 3
	for _i in burst:
		_spawn_leaf(dir)


func _spawn_leaf(wind_dir: float) -> void:
	if _leaf_layer == null or _leaf_colors.is_empty() or _leaf_layer.leaves.size() >= 12:
		return
	var c_rad := float(_meta.get("canopy_radius", 16.0))
	var top_y := -_elevation - float(_drawer.slices) * spacing
	var start_pos := Vector2(
		_rng.randf_range(-c_rad * 0.75, c_rad * 0.75),
		_rng.randf_range(top_y * 0.92, top_y * 0.45)
	)
	_leaf_layer.leaves.append({
		"pos": start_pos,
		"vx": wind_dir * _rng.randf_range(12.0, 24.0),
		"vy": _rng.randf_range(9.0, 15.0),
		"age": 0.0,
		"life": _rng.randf_range(1.6, 2.7),
		"phase": _rng.randf() * TAU,
		"color": _leaf_colors[_rng.randi_range(0, _leaf_colors.size() - 1)],
	})


func update_occlusion(actors: Array, delta: float) -> void:
	if not _is_solid or _drawer == null:
		return
	var occluded := false
	for actor in actors:
		if actor == null:
			continue
		var ap := (actor as Node2D).position
		if ap.y < position.y - 2.0 and ap.y > position.y - _canopy_h and absf(ap.x - position.x) < _canopy_rx:
			occluded = true
			break
	var target_alpha := 0.42 if occluded else 1.0
	if absf(target_alpha - _occlusion_alpha) > 0.005:
		_occlusion_alpha = lerpf(_occlusion_alpha, target_alpha, clampf(delta * 9.0, 0.0, 1.0))
		_drawer.modulate.a = _occlusion_alpha


func apply_parallax(_view_center: Vector2) -> void:
	# True 2.5D stacked slices already provide authentic depth parallax.
	pass


func _snap_hyst(current: float, target: float, threshold: float = 0.6) -> float:
	if absf(target - current) > threshold:
		return roundf(target)
	return current


func _update_slice_sway(wind_speed: float, wind_dir: float, allow_snap: bool = true) -> bool:
	if _drawer == null:
		return false
	var slices := _drawer.slices
	var inv_max := 1.0 / maxf(1.0, float(slices - 1))
	var trunk_top := float(_meta.get("trunk_top", 12)) * inv_max
	var max_lean := wind_speed * (2.6 if not _is_bush else 1.8) * wind_dir
	var ripple_amp := wind_speed * (0.95 if not _is_bush else 0.7)
	var changed := false
	for i in slices:
		var p := float(i) * inv_max
		# Cantilever bend: root stays locked at 0, upper crown sweeps smoothly.
		var bend := (3.0 * p * p - p * p * p) * 0.5
		var target := (max_lean + _shake_x * 0.16) * bend * _wind_response
		if p > trunk_top:
			var leaf_w := clampf((p - trunk_top) / maxf(0.1, 1.0 - trunk_top), 0.0, 1.0)
			target += sin(_clock * 3.1 + _phase + float(i) * 0.48) * ripple_amp * leaf_w * _wind_response
		var prev := _drawer.slice_sway[i]
		var next_val := _snap_hyst(prev, target, 0.6) if allow_snap else roundf(target)
		if next_val != prev:
			_drawer.slice_sway[i] = next_val
			changed = true
	return changed


func step_wind(wind_speed: float, wind_dir: float, delta: float) -> void:
	if _drawer == null:
		return
	var dt := minf(delta, 0.05)
	_clock += dt
	shake_cooldown = maxf(0.0, shake_cooldown - dt)

	# Smoothly track wind gusts and damped spring shake impulse.
	_gust_smooth = lerpf(_gust_smooth, wind_speed, clampf(dt * 4.5, 0.0, 1.0))
	var k := 38.0 if not _is_bush else 52.0
	var damp := 5.2 if not _is_bush else 6.8
	_shake_vel += (-k * _shake_x - damp * _shake_vel) * dt
	_shake_x += _shake_vel * dt

	if absf(_shake_x) > 1.2 or absf(_shake_vel) > 5.0:
		current_state = "shake"
	elif wind_speed < 0.08:
		current_state = "idle"
	elif wind_speed < 0.85:
		current_state = "breeze"
	else:
		current_state = "wind"

	if _update_slice_sway(_gust_smooth, wind_dir, true):
		_drawer.queue_redraw()

	# Ambient gust leaf shedding.
	if wind_speed > 0.55 and not _leaf_colors.is_empty():
		var chance := dt * (wind_speed - 0.45) * (0.42 if not _is_bush else 0.18)
		if _rng.randf() < chance:
			_spawn_leaf(wind_dir)

	# Update falling leaves.
	if _leaf_layer != null and not _leaf_layer.leaves.is_empty():
		for i in range(_leaf_layer.leaves.size() - 1, -1, -1):
			var lf: Dictionary = _leaf_layer.leaves[i]
			var age := float(lf["age"]) + dt
			var life := float(lf["life"])
			if age >= life:
				_leaf_layer.leaves.remove_at(i)
				continue
			lf["age"] = age
			var pos: Vector2 = lf["pos"]
			pos.x += (float(lf["vx"]) + sin(age * 5.8 + float(lf["phase"])) * 7.5) * dt
			pos.y += (float(lf["vy"]) + cos(age * 3.9 + float(lf["phase"])) * 2.0) * dt
			lf["pos"] = pos
		_leaf_layer.queue_redraw()
