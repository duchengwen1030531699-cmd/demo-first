class_name PixelPlayTree
extends StaticBody2D

# Reusable Godot 4 base component for Pixel Play 4-layer animated trees/shrubs.
# Loads any `*.pptree.json` exported by `tools/recolor_pixel_play_tree.py`:
#   Back-to-front layers: Ground -> Plant (idle/breeze/wind/shake) -> Grass -> Leaves (drift/fall)
# Automatically maps continuous wind speed (0.0 -> 1.6) to seamless animation states
# and plays multi-sheet `fall` leaves together with `shake` on demand.

static var _cache := {}


class IsoShadow extends Node2D:
	var rx := 18.0
	var ry := 8.0

	func _draw() -> void:
		# Soft 2.5D isometric contact shadow projected toward southeast (matches tanks/walls).
		var outer := PackedVector2Array()
		var inner := PackedVector2Array()
		var segs := 20
		for i in segs:
			var a := float(i) / float(segs) * TAU
			outer.append(Vector2(3.0 + cos(a) * rx, 2.0 + sin(a) * ry))
			inner.append(Vector2(2.0 + cos(a) * rx * 0.62, 1.5 + sin(a) * ry * 0.62))
		draw_colored_polygon(outer, Color(0.06, 0.11, 0.08, 0.28))
		draw_colored_polygon(inner, Color(0.04, 0.08, 0.06, 0.24))


var current_state: String = "idle"
var shake_cooldown := 0.0
var _visual_root: Node2D
var _plant_sprite: Sprite2D
var _leaves_sprite: Sprite2D
var _data := {}
var _textures := {}
var _frame_w := 0
var _frame_h := 0
var _plant_frame := 0.0
var _leaf_frame := 0.0
var _shaking := false
var _falling := false
var _last_plant_key := ""
var _last_leaf_key := ""
var _base_scale := 1.0
var _is_solid := true
var _canopy_rx := 42.0
var _canopy_h := 74.0
var _occlusion_alpha := 1.0


static func _load_pack(pptree_path: String) -> Dictionary:
	if _cache.has(pptree_path):
		return _cache[pptree_path]
	var f := FileAccess.open(pptree_path, FileAccess.READ)
	if f == null:
		push_error("PixelPlayTree: cannot open %s" % pptree_path)
		return {}
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	if not (data is Dictionary):
		push_error("PixelPlayTree: invalid JSON %s" % pptree_path)
		return {}
	var base_dir := pptree_path.get_base_dir()
	var tex_map := {}
	var load_tex := func(fn: String) -> void:
		if fn.is_empty() or tex_map.has(fn):
			return
		var t := load(base_dir.path_join(fn)) as Texture2D
		if t != null:
			tex_map[fn] = t
	load_tex.call(str(data.get("ground", "")))
	load_tex.call(str(data.get("grass", "")))
	for group_key in ["plant", "leaves"]:
		var grp: Dictionary = data.get(group_key, {})
		for anim_name in grp.keys():
			for fn in grp[anim_name].get("files", []):
				load_tex.call(str(fn))
	var entry := {"data": data, "textures": tex_map}
	_cache[pptree_path] = entry
	return entry


func setup(pptree_path: String, screen_pos: Vector2, elevation: float = 0.0,
		visual_scale: float = 1.0, seed_val: int = 1, solid: bool = true) -> void:
	var pack := _load_pack(pptree_path)
	if pack.is_empty():
		return
	_data = pack["data"]
	_textures = pack["textures"]
	_base_scale = visual_scale
	_is_solid = solid
	position = screen_pos

	var frame_d: Dictionary = _data.get("frame", {})
	_frame_w = int(frame_d.get("width", 64))
	_frame_h = int(frame_d.get("height", 64))
	_canopy_rx = float(_frame_w) * visual_scale * 0.42
	_canopy_h = float(_frame_h) * visual_scale * 0.88
	var piv_d: Dictionary = _data.get("pivot", {})
	var pivot := Vector2(float(piv_d.get("x", _frame_w * 0.5)), float(piv_d.get("y", _frame_h)))

	collision_mask = 0
	if solid:
		collision_layer = 1
		var col := CollisionShape2D.new()
		var shape := CircleShape2D.new()
		shape.radius = maxf(4.0, 12.0 * visual_scale)
		col.shape = shape
		add_child(col)
	else:
		collision_layer = 0

	_visual_root = Node2D.new()
	_visual_root.name = "VisualRoot"
	_visual_root.position = Vector2(0.0, -elevation)
	_visual_root.scale = Vector2(visual_scale, visual_scale)
	add_child(_visual_root)

	# 0. Soft 2.5D isometric contact shadow (always below vehicles/actors).
	var iso_sh := IsoShadow.new()
	iso_sh.name = "IsoShadow"
	iso_sh.z_index = -1
	if solid:
		iso_sh.rx = float(_frame_w) * 0.24
		iso_sh.ry = float(_frame_w) * 0.095
	else:
		iso_sh.rx = float(_frame_w) * 0.20
		iso_sh.ry = float(_frame_w) * 0.08
	_visual_root.add_child(iso_sh)

	var layer_offset := -pivot

	# 1. Ground fallen-leaves layer (z_index = -1 so flat ground NEVER covers tanks/actors).
	var ground_fn := str(_data.get("ground", ""))
	if _textures.has(ground_fn):
		var g_sp := Sprite2D.new()
		g_sp.name = "Ground"
		g_sp.texture = _textures[ground_fn]
		g_sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		g_sp.centered = false
		g_sp.offset = layer_offset
		g_sp.z_index = -1
		_visual_root.add_child(g_sp)

	# 2. Animated plant layer
	_plant_sprite = Sprite2D.new()
	_plant_sprite.name = "Plant"
	_plant_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_plant_sprite.centered = false
	_plant_sprite.offset = layer_offset
	_plant_sprite.region_enabled = true
	_visual_root.add_child(_plant_sprite)

	# 3. Foreground ground grass strip (z_index = -1 to stay under passing actors).
	var grass_fn := str(_data.get("grass", ""))
	if _textures.has(grass_fn):
		var gr_sp := Sprite2D.new()
		gr_sp.name = "Grass"
		gr_sp.texture = _textures[grass_fn]
		gr_sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		gr_sp.centered = false
		gr_sp.offset = layer_offset
		gr_sp.z_index = -1
		_visual_root.add_child(gr_sp)

	# 4. Falling / drifting leaves layer
	_leaves_sprite = Sprite2D.new()
	_leaves_sprite.name = "Leaves"
	_leaves_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_leaves_sprite.centered = false
	_leaves_sprite.offset = layer_offset
	_leaves_sprite.region_enabled = true
	_leaves_sprite.visible = false
	_visual_root.add_child(_leaves_sprite)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	_plant_frame = rng.randf_range(0.0, 40.0)
	_leaf_frame = rng.randf_range(0.0, 40.0)
	_apply_plant_frame("idle", 0)


func shake(force: bool = false) -> void:
	if not force and shake_cooldown > 0.0:
		return
	shake_cooldown = 1.8
	_shaking = true
	_plant_frame = 0.0
	_falling = true
	_leaf_frame = 0.0


func update_occlusion(actors: Array, delta: float) -> void:
	if not _is_solid or _plant_sprite == null:
		return
	var occluded := false
	for actor in actors:
		if actor == null:
			continue
		var ap := (actor as Node2D).position
		# Actor is behind the trunk base yet inside the canopy silhouette.
		if ap.y < position.y - 1.0 and ap.y > position.y - _canopy_h and absf(ap.x - position.x) < _canopy_rx:
			occluded = true
			break
	var target_alpha := 0.42 if occluded else 1.0
	if absf(target_alpha - _occlusion_alpha) > 0.005:
		_occlusion_alpha = lerpf(_occlusion_alpha, target_alpha, clampf(delta * 9.0, 0.0, 1.0))
		_plant_sprite.modulate.a = _occlusion_alpha
		if _leaves_sprite != null:
			_leaves_sprite.modulate.a = _occlusion_alpha


func apply_parallax(view_center: Vector2) -> void:
	if not _is_solid or _plant_sprite == null:
		return
	var dv := position - view_center
	var ox := clampf(dv.x * 0.012, -2.2, 2.2)
	var oy := clampf(dv.y * 0.008, -1.2, 1.2)
	var shift := Vector2(roundf(ox), roundf(oy)) / maxf(_base_scale, 0.01)
	if _visual_root != null and _visual_root.scale.x < 0.0:
		shift.x = -shift.x
	_plant_sprite.position = shift
	if _leaves_sprite != null:
		_leaves_sprite.position = shift


func step_wind(wind_speed: float, wind_dir: float, delta: float) -> void:
	if _visual_root == null:
		return
	shake_cooldown = maxf(0.0, shake_cooldown - delta)
	var dir_sign := 1.0 if wind_dir >= 0.0 else -1.0
	_visual_root.scale = Vector2(_base_scale * dir_sign, _base_scale)

	var base_fps := float(_data.get("fps", 12.0))
	var plant_grp: Dictionary = _data.get("plant", {})

	# Plant state machine: shake -> idle / breeze / wind
	if _shaking and plant_grp.has("shake"):
		var s_meta: Dictionary = plant_grp["shake"]
		var s_total := int(s_meta.get("frames", 1))
		_plant_frame += delta * base_fps
		var s_idx := int(_plant_frame)
		if s_idx >= s_total:
			_shaking = false
			_plant_frame = 0.0
		else:
			current_state = "shake"
			_apply_plant_frame("shake", s_idx)

	if not _shaking:
		if wind_speed < 0.08:
			current_state = "idle"
			_apply_plant_frame("idle", 0)
		elif wind_speed < 0.85:
			current_state = "breeze"
			var b_meta: Dictionary = plant_grp.get("breeze", {})
			var b_total := maxi(1, int(b_meta.get("frames", 1)))
			var b_fps := lerpf(7.0, 12.0, (wind_speed - 0.08) / 0.77)
			_plant_frame = fposmod(_plant_frame + delta * b_fps, float(b_total))
			_apply_plant_frame("breeze", int(_plant_frame))
		else:
			current_state = "wind"
			var w_meta: Dictionary = plant_grp.get("wind", {})
			var w_total := maxi(1, int(w_meta.get("frames", 1)))
			var w_fps := lerpf(11.0, 18.0, clampf((wind_speed - 0.85) / 0.75, 0.0, 1.0))
			_plant_frame = fposmod(_plant_frame + delta * w_fps, float(w_total))
			_apply_plant_frame("wind", int(_plant_frame))

	# Leaves state machine: fall (multi-sheet) -> drift -> hidden
	var leaves_grp: Dictionary = _data.get("leaves", {})
	if _falling and leaves_grp.has("fall"):
		var f_meta: Dictionary = leaves_grp["fall"]
		var f_total := int(f_meta.get("frames", 1))
		_leaf_frame += delta * base_fps
		var f_idx := int(_leaf_frame)
		if f_idx >= f_total:
			_falling = false
			_leaf_frame = 0.0
		else:
			_leaves_sprite.visible = true
			_apply_leaf_frame("fall", f_idx)

	if not _falling:
		if wind_speed >= 0.22 and leaves_grp.has("drift"):
			var d_meta: Dictionary = leaves_grp["drift"]
			var d_total := maxi(1, int(d_meta.get("frames", 1)))
			var d_fps := lerpf(8.0, 16.0, clampf(wind_speed / 1.6, 0.0, 1.0))
			_leaf_frame = fposmod(_leaf_frame + delta * d_fps, float(d_total))
			_leaves_sprite.visible = true
			_apply_leaf_frame("drift", int(_leaf_frame))
		else:
			_leaves_sprite.visible = false


func _apply_plant_frame(anim: String, frame_idx: int) -> void:
	var key := "%s:%d" % [anim, frame_idx]
	if key == _last_plant_key:
		return
	_last_plant_key = key
	var meta: Dictionary = _data.get("plant", {}).get(anim, {})
	if meta.is_empty():
		return
	_bind_sheet_frame(_plant_sprite, meta, frame_idx)


func _apply_leaf_frame(anim: String, frame_idx: int) -> void:
	var key := "%s:%d" % [anim, frame_idx]
	if key == _last_leaf_key:
		return
	_last_leaf_key = key
	var meta: Dictionary = _data.get("leaves", {}).get(anim, {})
	if meta.is_empty():
		return
	_bind_sheet_frame(_leaves_sprite, meta, frame_idx)


func _bind_sheet_frame(sprite: Sprite2D, meta: Dictionary, frame_idx: int) -> void:
	var files: Array = meta.get("files", [])
	if files.is_empty():
		return
	var cols := maxi(1, int(meta.get("columns", 1)))
	var rows := maxi(1, int(meta.get("rows", 1)))
	var per_sheet := cols * rows
	var sheet_idx := clampi(frame_idx / per_sheet, 0, files.size() - 1)
	var local_idx := frame_idx % per_sheet
	var fn := str(files[sheet_idx])
	if not _textures.has(fn):
		return
	var tex: Texture2D = _textures[fn]
	if sprite.texture != tex:
		sprite.texture = tex
	var col := local_idx % cols
	var row := local_idx / cols
	sprite.region_rect = Rect2(col * _frame_w, row * _frame_h, _frame_w, _frame_h)
