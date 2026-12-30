extends Node2D

# High-Precision Vegetation Debug Studio (`res://vegetation_studio.tscn`, 640x360 16:9).
# Dynamically sets `content_scale_size = Vector2i(640, 360)` on enter and restores
# `Vector2i(384, 216)` on exit so `F4` back to `tank_battle.tscn` stays seamless.
# The first specimen compares the dead and charred trees used in the map.

const SplineWindScript = preload("res://terrain_engine/spline_wind.gd")
const RiggedTreeScript = preload("res://terrain_engine/rigged_tree.gd")
const PixelPlayTreeScript = preload("res://terrain_engine/pixel_play_tree.gd")
const PlyTreeScript = preload("res://terrain_engine/ply_tree.gd")
const Vegetation = preload("res://terrain_engine/vegetation_system.gd")

const VIEW_W := 640.0
const VIEW_H := 360.0
const ANCHOR_1X := Vector2(320.0, 278.0)
const ANCHOR_2X := Vector2(320.0, 304.0)

const PANEL := Color(0.06, 0.11, 0.14, 0.82)
const BORDER := Color("#3d5961")
const PAPER := Color("#eae3cc")
const MUTED := Color("#8ca3a6")
const AMBER := Color("#ffb468")
const TEAL := Color("#7fd1be")
const CYAN := Color("#7de2f5")

const SPECIMENS := [
	{"id": "wasteland", "label": "DEAD TREE & CHARRED TREE", "kind": "multi_ply", "scale": 2.25, "items": [
		{"path": Vegetation.DEAD_TREE, "offset": Vector2(-82, -6)},
		{"path": Vegetation.CHARRED_TREE, "offset": Vector2(82, -6)},
	]},
	{"id": "ply2d_suite", "label": "PLY2D 2.5D SUITE (4X)", "kind": "multi_ply", "scale": 1.75, "items": [
		{"path": "res://assets/vegetation/ply2d/ply_oak_01.stack.json", "offset": Vector2(-215, -5)},
		{"path": "res://assets/vegetation/ply2d/ply_birch_01.stack.json", "offset": Vector2(-72, -2)},
		{"path": "res://assets/vegetation/ply2d/ply_maple_01.stack.json", "offset": Vector2(72, 6)},
		{"path": "res://assets/vegetation/ply2d/ply_frost_01.stack.json", "offset": Vector2(215, -2), "scale": 2.0},
	]},
	{"id": "ply2d_oak", "label": "PLY2D 2.5D OAK (1X)", "kind": "ply", "scale": 2.55, "offset": Vector2(0, -18), "path": "res://assets/vegetation/ply2d/ply_oak_01.stack.json"},
	{"id": "tree_woodland_suite", "label": "TREE SUITE: WOODLAND", "kind": "multi_pptree", "scale": 0.56, "items": [
		{"path": "res://assets/vegetation/pixel_play/tree_birch_01/tree_birch_01.pptree.json", "offset": Vector2(-225, -4)},
		{"path": "res://assets/vegetation/pixel_play/green_tree_01/green_tree_01.pptree.json", "offset": Vector2(-75, 6)},
		{"path": "res://assets/vegetation/pixel_play/tree_oak_01/tree_oak_01.pptree.json", "offset": Vector2(75, 6)},
		{"path": "res://assets/vegetation/pixel_play/tree_emerald_01/tree_emerald_01.pptree.json", "offset": Vector2(225, -4)},
	]},
	{"id": "tree_seasons_suite", "label": "TREE SUITE: SEASONS", "kind": "multi_pptree", "scale": 0.56, "items": [
		{"path": "res://assets/vegetation/pixel_play/tree_sakura_01/tree_sakura_01.pptree.json", "offset": Vector2(-225, -4)},
		{"path": "res://assets/vegetation/pixel_play/tree_oak_01/tree_oak_01.pptree.json", "offset": Vector2(-75, 6)},
		{"path": "res://assets/vegetation/pixel_play/maple_01/maple_01.pptree.json", "offset": Vector2(75, 6)},
		{"path": "res://assets/vegetation/pixel_play/tree_frost_01/tree_frost_01.pptree.json", "offset": Vector2(225, -4)},
	]},
	{"id": "tree_birch_01", "label": "TREE: WHITE BIRCH", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/tree_birch_01/tree_birch_01.pptree.json"},
	{"id": "tree_oak_01", "label": "TREE: SUMMER OAK", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/tree_oak_01/tree_oak_01.pptree.json"},
	{"id": "tree_emerald_01", "label": "TREE: DEEP EMERALD", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/tree_emerald_01/tree_emerald_01.pptree.json"},
	{"id": "tree_frost_01", "label": "TREE: WINTER FROST", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/tree_frost_01/tree_frost_01.pptree.json"},
	{"id": "tree_sakura_01", "label": "TREE: SPRING SAKURA", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/tree_sakura_01/tree_sakura_01.pptree.json"},
	{"id": "green_tree_01", "label": "GREEN TREE #1 (BASE)", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/green_tree_01/green_tree_01.pptree.json"},
	{"id": "maple_01", "label": "MAPLE (PIXEL PLAY)", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/maple_01/maple_01.pptree.json"},
	{"id": "grass_flower_suite", "label": "GRASS & FLOWERS (4X)", "kind": "multi_pptree", "scale": 1.3, "items": [
		{"path": "res://assets/vegetation/pixel_play/grass_meadow_01/grass_meadow_01.pptree.json", "offset": Vector2(-210, -4)},
		{"path": "res://assets/vegetation/pixel_play/grass_clover_01/grass_clover_01.pptree.json", "offset": Vector2(-70, 6)},
		{"path": "res://assets/vegetation/pixel_play/flower_wild_01/flower_wild_01.pptree.json", "offset": Vector2(70, 6)},
		{"path": "res://assets/vegetation/pixel_play/flower_lavender_01/flower_lavender_01.pptree.json", "offset": Vector2(210, -4)},
	]},
	{"id": "mini_meadow", "label": "MINI MEADOW (ALL)", "kind": "multi_pptree", "scale": 1.0, "items": [
		{"path": "res://assets/vegetation/pixel_play/green_tree_01/green_tree_01.pptree.json", "offset": Vector2(0, -18), "scale": 1.05},
		{"path": "res://assets/vegetation/pixel_play/bush_01/bush_01.pptree.json", "offset": Vector2(-118, -6), "scale": 0.68},
		{"path": "res://assets/vegetation/pixel_play/bush_blossom_01/bush_blossom_01.pptree.json", "offset": Vector2(124, -4), "scale": 0.66},
		{"path": "res://assets/vegetation/pixel_play/grass_meadow_01/grass_meadow_01.pptree.json", "offset": Vector2(-168, 12), "scale": 0.95},
		{"path": "res://assets/vegetation/pixel_play/flower_wild_01/flower_wild_01.pptree.json", "offset": Vector2(-62, 16), "scale": 0.95},
		{"path": "res://assets/vegetation/pixel_play/flower_lavender_01/flower_lavender_01.pptree.json", "offset": Vector2(68, 16), "scale": 0.95},
		{"path": "res://assets/vegetation/pixel_play/grass_clover_01/grass_clover_01.pptree.json", "offset": Vector2(174, 12), "scale": 0.95},
	]},
	{"id": "grass_meadow_01", "label": "GRASS: MEADOW", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/grass_meadow_01/grass_meadow_01.pptree.json"},
	{"id": "grass_clover_01", "label": "GRASS: FOREST FERN", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/grass_clover_01/grass_clover_01.pptree.json"},
	{"id": "flower_wild_01", "label": "FLOWERS: WILD", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/flower_wild_01/flower_wild_01.pptree.json"},
	{"id": "flower_lavender_01", "label": "FLOWERS: LAVENDER", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/flower_lavender_01/flower_lavender_01.pptree.json"},
	{"id": "bush_suite", "label": "BUSH SUITE (4X)", "kind": "multi_pptree", "scale": 0.72, "items": [
		{"path": "res://assets/vegetation/pixel_play/bush_01/bush_01.pptree.json", "offset": Vector2(-210, -4)},
		{"path": "res://assets/vegetation/pixel_play/bush_emerald_01/bush_emerald_01.pptree.json", "offset": Vector2(-70, 8)},
		{"path": "res://assets/vegetation/pixel_play/bush_blossom_01/bush_blossom_01.pptree.json", "offset": Vector2(70, 8)},
		{"path": "res://assets/vegetation/pixel_play/bush_autumn_01/bush_autumn_01.pptree.json", "offset": Vector2(210, -4)},
	]},
	{"id": "bush_01", "label": "BUSH: MEADOW", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/bush_01/bush_01.pptree.json"},
	{"id": "bush_emerald_01", "label": "BUSH: EMERALD", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/bush_emerald_01/bush_emerald_01.pptree.json"},
	{"id": "bush_blossom_01", "label": "BUSH: BLOSSOM", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/bush_blossom_01/bush_blossom_01.pptree.json"},
	{"id": "bush_autumn_01", "label": "BUSH: AUTUMN", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/bush_autumn_01/bush_autumn_01.pptree.json"},
	{"id": "bush_frost_01", "label": "BUSH: FROST SNOW", "kind": "pptree", "path": "res://assets/vegetation/pixel_play/bush_frost_01/bush_frost_01.pptree.json"},
	{"id": "oak_01", "label": "OAK #1 (RIGGED)", "kind": "rigged", "rig": "res://assets/vegetation/rigged/oak_01.rig.json"},
]

const TIME_KEYS := [
	[0.0, Color("#3a4870")],
	[5.5, Color("#625e85")],
	[7.0, Color("#f2c29d")],
	[12.5, Color("#ffffff")],
	[17.5, Color("#f5d9b2")],
	[19.0, Color("#de9472")],
	[21.0, Color("#49567d")],
	[24.0, Color("#3a4870")],
]

const SKY_KEYS := [
	[0.0, Color("#0d1528")],
	[5.5, Color("#242a4a")],
	[7.0, Color("#8aa4b8")],
	[12.5, Color("#6ea4be")],
	[17.5, Color("#7ba0b3")],
	[19.0, Color("#b87564")],
	[21.0, Color("#1f2847")],
	[24.0, Color("#0d1528")],
]

var font := ThemeDB.fallback_font
var wind := SplineWindScript.new()

var specimen_idx := 0
var zoom_2x := false
var show_bones := false
var auto_time := false
var time_hours := 13.0
var wind_speed := 0.55
var wind_dir := 1.0

var _world_root: Node2D
var _backdrop: Node2D
var _stage_anchor: Node2D
var _bone_overlay: Node2D
var _fireflies_node: Node2D
var _modulate: CanvasModulate
var _hud: Node2D

var _current_node: Node2D
var _current_pptrees: Array = []
var _current_rig: Node2D
var _fireflies: Array[Dictionary] = []
var _clock := 0.0

# Interactive UI rects laid out cleanly on 640x360
var _btn_prev := Rect2(12, 10, 26, 22)
var _label_box := Rect2(41, 10, 186, 22)
var _btn_next := Rect2(230, 10, 26, 22)
var _btn_zoom := Rect2(264, 10, 42, 22)
var _btn_bones := Rect2(310, 10, 56, 22)
var _btn_shake := Rect2(370, 10, 58, 22)
var _status_box := Rect2(436, 10, 114, 22)
var _btn_world := Rect2(554, 10, 74, 22)

var _wind_panel := Rect2(12, 296, 302, 54)
var _wind_dir_btn := Rect2(270, 302, 36, 16)
var _wind_slider := Rect2(20, 321, 286, 10)
var _wind_presets := [
	{"label": "CALM", "val": 0.0, "rect": Rect2(20, 334, 68, 12)},
	{"label": "BREEZE", "val": 0.45, "rect": Rect2(92, 334, 70, 12)},
	{"label": "WIND", "val": 0.95, "rect": Rect2(166, 334, 68, 12)},
	{"label": "STORM", "val": 1.55, "rect": Rect2(238, 334, 68, 12)},
]

var _time_panel := Rect2(326, 296, 302, 54)
var _auto_btn := Rect2(574, 302, 46, 16)
var _time_slider := Rect2(334, 321, 286, 10)
var _time_presets := [
	{"label": "DAWN", "val": 6.8, "rect": Rect2(334, 334, 68, 12)},
	{"label": "DAY", "val": 13.0, "rect": Rect2(406, 334, 68, 12)},
	{"label": "DUSK", "val": 18.6, "rect": Rect2(478, 334, 68, 12)},
	{"label": "NIGHT", "val": 23.0, "rect": Rect2(550, 334, 70, 12)},
]

var _dragging := ""


func _ready() -> void:
	get_tree().root.content_scale_size = Vector2i(int(VIEW_W), int(VIEW_H))

	_world_root = Node2D.new()
	_world_root.name = "WorldRoot"
	add_child(_world_root)

	_modulate = CanvasModulate.new()
	_modulate.name = "DayNightModulate"
	add_child(_modulate)

	_backdrop = Node2D.new()
	_backdrop.name = "Backdrop"
	_backdrop.draw.connect(_draw_backdrop)
	_world_root.add_child(_backdrop)

	_stage_anchor = Node2D.new()
	_stage_anchor.name = "StageAnchor"
	_stage_anchor.position = ANCHOR_1X
	_world_root.add_child(_stage_anchor)

	_bone_overlay = Node2D.new()
	_bone_overlay.name = "BoneOverlay"
	_bone_overlay.z_index = 5
	_bone_overlay.draw.connect(_draw_bones)
	_stage_anchor.add_child(_bone_overlay)

	_fireflies_node = Node2D.new()
	_fireflies_node.name = "NightFireflies"
	_fireflies_node.z_index = 4
	_fireflies_node.draw.connect(_draw_fireflies)
	_world_root.add_child(_fireflies_node)

	var hud_layer := CanvasLayer.new()
	hud_layer.name = "HUDLayer"
	add_child(hud_layer)
	_hud = Node2D.new()
	_hud.name = "HUD"
	_hud.draw.connect(_draw_hud)
	hud_layer.add_child(_hud)

	var rng := RandomNumberGenerator.new()
	rng.seed = 404
	for _i in 24:
		_fireflies.append({
			"base": Vector2(rng.randf_range(50.0, 590.0), rng.randf_range(64.0, 276.0)),
			"phase": rng.randf() * TAU,
			"speed": rng.randf_range(0.8, 1.8),
			"radius": rng.randf_range(8.0, 20.0),
		})

	_spawn_specimen(specimen_idx)
	_sync_lighting()


func _exit_tree() -> void:
	if get_tree() != null and get_tree().root != null:
		get_tree().root.content_scale_size = Vector2i(384, 216)


func _spawn_specimen(idx: int) -> void:
	specimen_idx = posmod(idx, SPECIMENS.size())
	if _current_node != null:
		_current_node.queue_free()
		_current_node = null
	_current_pptrees.clear()
	_current_rig = null

	var spec: Dictionary = SPECIMENS[specimen_idx]
	if spec["kind"] == "ply":
		var pt := PlyTreeScript.new()
		pt.name = "ActivePlyTree"
		pt.setup(str(spec["path"]), spec.get("offset", Vector2.ZERO), 0.0, float(spec.get("scale", 2.8)), 1001)
		_stage_anchor.add_child(pt)
		_stage_anchor.move_child(pt, 0)
		_current_node = pt
		_current_pptrees.append(pt)
	elif spec["kind"] == "multi_ply":
		var group := Node2D.new()
		group.name = "ActiveMultiPly"
		var items: Array = spec.get("items", [])
		var s: float = float(spec.get("scale", 2.0))
		for i in items.size():
			var item: Dictionary = items[i]
			var pt := PlyTreeScript.new()
			pt.name = "PlyProp_%d" % i
			var item_scale: float = float(item.get("scale", s))
			pt.setup(str(item["path"]), item["offset"], 0.0, item_scale, 1001 + i * 37)
			group.add_child(pt)
			_current_pptrees.append(pt)
		_stage_anchor.add_child(group)
		_stage_anchor.move_child(group, 0)
		_current_node = group
	elif spec["kind"] == "pptree":
		var pt := PixelPlayTreeScript.new()
		pt.name = "ActivePPTree"
		pt.setup(str(spec["path"]), Vector2.ZERO, 0.0, 1.0, 1001)
		_stage_anchor.add_child(pt)
		_stage_anchor.move_child(pt, 0)
		_current_node = pt
		_current_pptrees.append(pt)
	elif spec["kind"] == "multi_pptree":
		var group := Node2D.new()
		group.name = "ActiveMultiPPTree"
		var items: Array = spec.get("items", [])
		var s: float = float(spec.get("scale", 0.72))
		for i in items.size():
			var item: Dictionary = items[i]
			var pt := PixelPlayTreeScript.new()
			pt.name = "Prop_%d" % i
			var item_scale: float = float(item.get("scale", s))
			pt.setup(str(item["path"]), item["offset"], 0.0, item_scale, 1001 + i * 37)
			group.add_child(pt)
			_current_pptrees.append(pt)
		_stage_anchor.add_child(group)
		_stage_anchor.move_child(group, 0)
		_current_node = group
	elif spec["kind"] == "rigged":
		var rt := RiggedTreeScript.new()
		rt.name = "ActiveRigTree"
		rt.setup(str(spec["rig"]), Vector2.ZERO, Vector2.ZERO, 0.0, false, 1001)
		_stage_anchor.add_child(rt)
		_stage_anchor.move_child(rt, 0)
		_current_node = rt
		_current_rig = rt

	_apply_zoom()


func _apply_zoom() -> void:
	if zoom_2x:
		_stage_anchor.scale = Vector2(2.0, 2.0)
		_stage_anchor.position = ANCHOR_2X
	else:
		_stage_anchor.scale = Vector2(1.0, 1.0)
		_stage_anchor.position = ANCHOR_1X


func _sample_color_curve(keys: Array, hour: float) -> Color:
	var h := fposmod(hour, 24.0)
	for i in keys.size() - 1:
		var h0: float = keys[i][0]
		var h1: float = keys[i + 1][0]
		if h >= h0 and h <= h1:
			var t := (h - h0) / maxf(h1 - h0, 0.001)
			return (keys[i][1] as Color).lerp(keys[i + 1][1] as Color, t)
	return keys[0][1]


func _sync_lighting() -> void:
	_modulate.color = _sample_color_curve(TIME_KEYS, time_hours)
	_backdrop.queue_redraw()


func _night_factor() -> float:
	if time_hours >= 20.5 or time_hours <= 5.5:
		return 1.0
	if time_hours > 18.0:
		return clampf((time_hours - 18.0) / 2.5, 0.0, 1.0)
	if time_hours < 7.5:
		return clampf((7.5 - time_hours) / 2.0, 0.0, 1.0)
	return 0.0


func _process(delta: float) -> void:
	_clock += delta
	if auto_time:
		time_hours = fposmod(time_hours + delta * 1.4, 24.0)
		_sync_lighting()

	wind.wind_speed = wind_speed
	wind.wind_dir = wind_dir
	wind.gust_mix = clampf(0.35 + wind_speed * 0.45, 0.25, 1.0)
	wind.step(delta)

	for pt in _current_pptrees:
		pt.step_wind(wind_speed, wind_dir, delta)
	if _current_rig != null:
		_current_rig.step_wind(wind, delta)

	_bone_overlay.queue_redraw()
	_fireflies_node.queue_redraw()
	_hud.queue_redraw()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_F4, KEY_ESCAPE:
				get_tree().change_scene_to_file("res://tank_battle.tscn")
			KEY_LEFT, KEY_Q:
				_spawn_specimen(specimen_idx - 1)
			KEY_RIGHT, KEY_E:
				_spawn_specimen(specimen_idx + 1)
			KEY_Z:
				zoom_2x = not zoom_2x
				_apply_zoom()
			KEY_B:
				show_bones = not show_bones
			KEY_SPACE:
				_trigger_shake()
			KEY_T:
				auto_time = not auto_time
			KEY_1:
				auto_time = false; time_hours = 6.8; _sync_lighting()
			KEY_2:
				auto_time = false; time_hours = 13.0; _sync_lighting()
			KEY_3:
				auto_time = false; time_hours = 18.6; _sync_lighting()
			KEY_4:
				auto_time = false; time_hours = 23.0; _sync_lighting()
			KEY_A, KEY_MINUS:
				wind_speed = clampf(wind_speed - 0.15, 0.0, 1.6)
			KEY_D, KEY_EQUAL:
				wind_speed = clampf(wind_speed + 0.15, 0.0, 1.6)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var pt: Vector2 = event.position
		if event.pressed:
			_handle_click(pt)
		else:
			_dragging = ""
	elif event is InputEventMouseMotion and _dragging != "":
		_update_slider(event.position)


func _handle_click(pt: Vector2) -> void:
	if _btn_prev.has_point(pt):
		_spawn_specimen(specimen_idx - 1)
	elif _btn_next.has_point(pt):
		_spawn_specimen(specimen_idx + 1)
	elif _btn_zoom.has_point(pt):
		zoom_2x = not zoom_2x
		_apply_zoom()
	elif _btn_bones.has_point(pt):
		show_bones = not show_bones
	elif _btn_shake.has_point(pt):
		_trigger_shake()
	elif _btn_world.has_point(pt):
		get_tree().change_scene_to_file("res://tank_battle.tscn")
	elif _wind_dir_btn.has_point(pt):
		wind_dir = -wind_dir
	elif _auto_btn.has_point(pt):
		auto_time = not auto_time
	elif _wind_slider.grow(4.0).has_point(pt):
		_dragging = "wind"
		_update_slider(pt)
	elif _time_slider.grow(4.0).has_point(pt):
		_dragging = "time"
		auto_time = false
		_update_slider(pt)
	else:
		for wp in _wind_presets:
			if (wp["rect"] as Rect2).has_point(pt):
				wind_speed = float(wp["val"])
				return
		for tp in _time_presets:
			if (tp["rect"] as Rect2).has_point(pt):
				auto_time = false
				time_hours = float(tp["val"])
				_sync_lighting()
				return


func _update_slider(pt: Vector2) -> void:
	if _dragging == "wind":
		var f := clampf((pt.x - _wind_slider.position.x) / _wind_slider.size.x, 0.0, 1.0)
		wind_speed = f * 1.6
	elif _dragging == "time":
		var f := clampf((pt.x - _time_slider.position.x) / _time_slider.size.x, 0.0, 1.0)
		time_hours = f * 24.0
		_sync_lighting()


func _trigger_shake() -> void:
	for pt in _current_pptrees:
		pt.shake(true)
	if _current_rig != null:
		_current_rig.shake(wind_dir, 1.15)


func _draw_backdrop() -> void:
	var sky := _sample_color_curve(SKY_KEYS, time_hours)
	_backdrop.draw_rect(Rect2(0, 0, VIEW_W, 224), sky)
	_backdrop.draw_rect(Rect2(0, 0, VIEW_W, 86), sky.darkened(0.16))
	_backdrop.draw_rect(Rect2(0, 174, VIEW_W, 50), sky.lightened(0.12))

	# Distant soft treeline silhouette
	var hill_col := Color("#2c4a3e")
	for x in range(0, 640, 22):
		var r := 18.0 + float((x * 11) % 14)
		_backdrop.draw_circle(Vector2(x + 11, 224), r, hill_col)

	# Clean meadow floor
	_backdrop.draw_rect(Rect2(0, 222, VIEW_W, 138), Color("#476e42"))
	_backdrop.draw_rect(Rect2(0, 222, VIEW_W, 24), Color("#3c5e3c"))
	_backdrop.draw_rect(Rect2(0, 266, VIEW_W, 38), Color("#527b48"))
	_backdrop.draw_rect(Rect2(0, 276, VIEW_W, 3), Color("#5f8a4f"))

	# Anchor marker
	var anchor := ANCHOR_2X if zoom_2x else ANCHOR_1X
	_backdrop.draw_rect(Rect2(anchor.x - 24, anchor.y - 1, 48, 1), Color("#7da661", 0.45))


func _draw_bones() -> void:
	if not show_bones or _current_rig == null:
		return
	var bones: Array = _current_rig.get_debug_bones()
	for b in bones:
		var a: Vector2 = b["a"]
		var end_pt: Vector2 = b["b"]
		var d: int = int(b["depth"])
		var col := CYAN if d <= 1 else (AMBER if d == 2 else Color("#ff8f70"))
		_bone_overlay.draw_line(a, end_pt, col, 1.0)
		_bone_overlay.draw_rect(Rect2(a - Vector2(1, 1), Vector2(2, 2)), Color.WHITE)


func _draw_fireflies() -> void:
	var nf := _night_factor()
	if nf <= 0.05:
		return
	for ff in _fireflies:
		var ph := _clock * float(ff["speed"]) + float(ff["phase"])
		var pos: Vector2 = (ff["base"] as Vector2) + Vector2(sin(ph) * float(ff["radius"]), cos(ph * 0.7) * 6.0)
		var pulse := 0.35 + 0.65 * (0.5 + 0.5 * sin(ph * 2.3))
		var a := nf * pulse
		_fireflies_node.draw_rect(Rect2(pos.round(), Vector2(2, 2)), Color(1.0, 0.94, 0.58, a))
		_fireflies_node.draw_rect(Rect2(pos.round() - Vector2(2, 2), Vector2(6, 6)), Color(0.95, 0.85, 0.35, a * 0.22))


func _draw_button(rect: Rect2, label: String, active: bool = false, accent: Color = AMBER, fs: int = 10) -> void:
	_hud.draw_rect(rect, Color("#243d45", 0.92) if active else PANEL)
	_hud.draw_rect(rect, accent if active else BORDER, false, 1.0)
	var text_y := rect.position.y + rect.size.y * 0.5 + fs * 0.38
	_hud.draw_string(font, Vector2(rect.position.x, text_y), label, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs, accent if active else PAPER)


func _format_time() -> String:
	var total_min := int(round(fposmod(time_hours, 24.0) * 60.0)) % 1440
	return "%02d:%02d" % [total_min / 60, total_min % 60]


func _state_label() -> String:
	if not _current_pptrees.is_empty():
		return str(_current_pptrees[0].current_state).to_upper()
	return "RIG"


func _draw_hud() -> void:
	# Top-left specimen controls
	_draw_button(_btn_prev, "<")
	_hud.draw_rect(_label_box, PANEL)
	_hud.draw_rect(_label_box, BORDER, false, 1.0)
	_hud.draw_string(font, Vector2(_label_box.position.x, 25), str(SPECIMENS[specimen_idx]["label"]),
		HORIZONTAL_ALIGNMENT_CENTER, _label_box.size.x, 10, TEAL)
	_draw_button(_btn_next, ">")
	_draw_button(_btn_zoom, "2X" if zoom_2x else "1X", zoom_2x, CYAN)
	_draw_button(_btn_bones, "BONES", show_bones, CYAN)
	_draw_button(_btn_shake, "SHAKE", false, AMBER)

	# Top-right readout & return
	_hud.draw_rect(_status_box, PANEL)
	_hud.draw_rect(_status_box, BORDER, false, 1.0)
	_hud.draw_string(font, Vector2(_status_box.position.x + 6, 25), "%s  %s" % [_state_label(), _format_time()],
		HORIZONTAL_ALIGNMENT_CENTER, _status_box.size.x - 12, 10, MUTED)
	_draw_button(_btn_world, "F4 WORLD", false, TEAL)

	# Bottom-left Wind panel
	_hud.draw_rect(_wind_panel, PANEL)
	_hud.draw_rect(_wind_panel, BORDER, false, 1.0)
	_hud.draw_string(font, Vector2(20, 314), "WIND  %.2f" % wind_speed, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TEAL)
	_draw_button(_wind_dir_btn, "->" if wind_dir >= 0.0 else "<-", false, TEAL, 9)
	_hud.draw_rect(_wind_slider, Color("#1c2e34"))
	var w_frac := clampf(wind_speed / 1.6, 0.0, 1.0)
	_hud.draw_rect(Rect2(_wind_slider.position, Vector2(_wind_slider.size.x * w_frac, _wind_slider.size.y)), TEAL)
	_hud.draw_rect(_wind_slider, BORDER, false, 1.0)
	var wk_x := _wind_slider.position.x + _wind_slider.size.x * w_frac - 3.0
	_hud.draw_rect(Rect2(wk_x, _wind_slider.position.y - 2, 6, _wind_slider.size.y + 4), PAPER)
	for wp in _wind_presets:
		var is_cur := absf(wind_speed - float(wp["val"])) < 0.08
		_draw_button(wp["rect"], str(wp["label"]), is_cur, TEAL, 8)

	# Bottom-right Day / Night lighting panel
	_hud.draw_rect(_time_panel, PANEL)
	_hud.draw_rect(_time_panel, BORDER, false, 1.0)
	_hud.draw_string(font, Vector2(334, 314), "TIME  %s" % _format_time(), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, AMBER)
	_draw_button(_auto_btn, "AUTO", auto_time, AMBER, 8)
	_hud.draw_rect(Rect2(334, 321, 70, 10), Color("#2c3c66"))
	_hud.draw_rect(Rect2(404, 321, 34, 10), Color("#d69a74"))
	_hud.draw_rect(Rect2(438, 321, 94, 10), Color("#7eb8d4"))
	_hud.draw_rect(Rect2(532, 321, 40, 10), Color("#cc7e62"))
	_hud.draw_rect(Rect2(572, 321, 48, 10), Color("#2c3c66"))
	_hud.draw_rect(_time_slider, BORDER, false, 1.0)
	var t_frac := clampf(time_hours / 24.0, 0.0, 1.0)
	var tk_x := _time_slider.position.x + _time_slider.size.x * t_frac - 3.0
	_hud.draw_rect(Rect2(tk_x, _time_slider.position.y - 2, 6, _time_slider.size.y + 4), Color.WHITE)
	for tp in _time_presets:
		var is_cur := not auto_time and absf(time_hours - float(tp["val"])) < 0.6
		_draw_button(tp["rect"], str(tp["label"]), is_cur, AMBER, 8)
