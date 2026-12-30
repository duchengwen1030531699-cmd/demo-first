class_name DayNightCycle
extends Node2D

# Reusable 24-hour day/night lighting module extracted from vegetation_studio.gd.
# Defaults to midday (13.0, Color.WHITE) so daytime scenes stay unchanged until
# cycled with `T`. Drives vehicle PointLight2D headlights at dusk/night and pools
# transient warm flash lights for cannon fire and armor explosions.

const SQUASH := 0.5
const AUTO_SPEED := 0.45  # In-game hours per real second when AUTO is active.
const Lighting3D = preload("res://terrain_engine/lighting_3d.gd")
const BEAM_MAX_DIST := 124.0
const HEADLIGHT_DIP := 0.12  # ~7 deg realistic downward headlamp dip.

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

const PRESETS := [
	{"label": "DAY", "hour": 13.0, "auto": false},
	{"label": "DUSK", "hour": 18.75, "auto": false},
	{"label": "NIGHT", "hour": 23.0, "auto": false},
	{"label": "DAWN", "hour": 6.6, "auto": false},
	{"label": "AUTO", "hour": 17.5, "auto": true},
]

const FLASH_POOL_SIZE := 6
const BEAM_LAMP_OFFSET := 6.8
const VEHICLE_MASK_BASE_BIT := 3
const ALL_VEHICLE_BITS := (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6) | (1 << 7) | (1 << 8) | (1 << 9)

var preset_index := 0
var time_hours := 13.0
var auto_time := false
var terrain_ref: Variant = null
var world_at_fn: Callable = Callable()

var _modulate: CanvasModulate
var _light_texture: GradientTexture2D
var _beam_texture: ImageTexture
var _haze_material: CanvasItemMaterial
var _headlights: Array[Dictionary] = []
var _flashes: Array[Dictionary] = []
var _rear_lamps_overlay: Node2D
var _rear_lamp_draws: Array[Dictionary] = []


func _ready() -> void:
	name = "DayNightCycle"
	_modulate = CanvasModulate.new()
	_modulate.name = "DayNightModulate"
	add_child(_modulate)

	_light_texture = _make_radial_light_texture()
	_beam_texture = _make_headlight_beam_texture()
	_haze_material = CanvasItemMaterial.new()
	_haze_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_haze_material.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	for i in FLASH_POOL_SIZE:
		var light := PointLight2D.new()
		light.name = "FlashLight%d" % i
		light.texture = _light_texture
		light.enabled = false
		light.energy = 0.0
		light.blend_mode = Light2D.BLEND_MODE_ADD
		light.range_item_cull_mask = 1 | 4 | ALL_VEHICLE_BITS
		add_child(light)
		_flashes.append({
			"light": light,
			"life": 0.0,
			"duration": 0.2,
			"peak": 1.0,
		})

	_apply_preset(0)
	_rear_lamps_overlay = Node2D.new()
	_rear_lamps_overlay.name = "RearLampsOverlay"
	_rear_lamps_overlay.z_index = 1
	_rear_lamps_overlay.material = _haze_material
	_rear_lamps_overlay.draw.connect(_draw_rear_lamps)
	add_child(_rear_lamps_overlay)


func _draw_rear_lamps() -> void:
	for lamp: Dictionary in _rear_lamp_draws:
		var pt := (lamp["pos"] as Vector2).round()
		var col: Color = lamp["color"]
		var glow := Color(col.r, col.g, col.b, col.a * 0.38)
		_rear_lamps_overlay.draw_rect(Rect2(pt - Vector2(2.0, 1.0), Vector2(4.0, 3.0)), glow)
		_rear_lamps_overlay.draw_rect(Rect2(pt - Vector2(1.0, 0.0), Vector2(2.0, 1.0)), col)


func _make_radial_light_texture() -> GradientTexture2D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.35, 0.72, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 0.96, 0.90, 0.62),
		Color(1.0, 0.92, 0.80, 0.16),
		Color(1.0, 0.90, 0.75, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	return tex


func _make_headlight_beam_texture() -> ImageTexture:
	const SIZE := 256
	const CENTER := 128.0
	const MAX_DIST := 124.0
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for py in SIZE:
		var dist_fwd := CENTER - (float(py) + 0.5)
		if dist_fwd < 0.0 or dist_fwd > MAX_DIST:
			continue
		var near_fade := smoothstep(0.0, 2.5, dist_fwd)
		var core_w := 1.6 + dist_fwd * 0.22
		var outer_w := 2.8 + dist_fwd * 0.46
		for px in SIZE:
			var dx := absf((float(px) + 0.5) - CENTER)
			var r := sqrt(dx * dx + dist_fwd * dist_fwd)
			var long_fall := pow(clampf(1.0 - r / MAX_DIST, 0.0, 1.0), 1.32)
			var core := smoothstep(0.0, 0.62, clampf(1.0 - dx / core_w, 0.0, 1.0))
			var outer := smoothstep(0.0, 0.78, clampf(1.0 - dx / outer_w, 0.0, 1.0))
			var beam := clampf((outer * 0.72 + core * 0.52) * long_fall * near_fade, 0.0, 1.0)
			if beam > 0.002:
				img.set_pixel(px, py, Color(1.0, 1.0, 1.0, beam))
	return ImageTexture.create_from_image(img)


func _sample_color_curve(keys: Array, hour: float) -> Color:
	var h := fposmod(hour, 24.0)
	for i in range(keys.size() - 1):
		var a: Array = keys[i]
		var b: Array = keys[i + 1]
		var ha := float(a[0])
		var hb := float(b[0])
		if h >= ha and h <= hb:
			var t := clampf((h - ha) / maxf(0.001, hb - ha), 0.0, 1.0)
			return (a[1] as Color).lerp(b[1] as Color, t)
	return Color.WHITE


func _apply_preset(index: int) -> void:
	preset_index = posmod(index, PRESETS.size())
	var preset: Dictionary = PRESETS[preset_index]
	time_hours = float(preset["hour"])
	auto_time = bool(preset["auto"])
	_sync_lighting()


func cycle_preset() -> String:
	_apply_preset(preset_index + 1)
	return preset_label()


func preset_label() -> String:
	return str((PRESETS[preset_index] as Dictionary)["label"])


func night_factor() -> float:
	if time_hours >= 20.5 or time_hours <= 5.5:
		return 1.0
	if time_hours > 17.8:
		return clampf((time_hours - 17.8) / 2.7, 0.0, 1.0)
	if time_hours < 7.6:
		return clampf((7.6 - time_hours) / 2.1, 0.0, 1.0)
	return 0.0


func _sync_lighting() -> void:
	if _modulate != null:
		_modulate.color = _sample_color_curve(TIME_KEYS, time_hours)


func setup_terrain(terrain: Variant, world_at: Callable) -> void:
	terrain_ref = terrain
	world_at_fn = world_at


func _set_actor_light_mask(actor: Node2D, mask: int) -> void:
	var body := actor.get(&"body_visual") as Node
	if body == null:
		return
	for child in body.get_children():
		if child is CanvasItem:
			(child as CanvasItem).light_mask = mask


func _create_headlight_light(node_name: String, color: Color, cull_mask: int) -> PointLight2D:
	var light := PointLight2D.new()
	light.name = node_name
	light.texture = _beam_texture
	light.color = color
	light.texture_scale = 1.0
	light.blend_mode = Light2D.BLEND_MODE_ADD
	# Illuminate ground/trees/rocks/walkers (bit 0 = 1), walls/bunkers (bit 2 = 4),
	# and OTHER vehicles while excluding the emitter's own bit so headlights never
	# wash over its own roof. Cast shadows ONLY on bit 0 so ground/walkers behind
	# walls are shadowed without walls or vehicles self-shadowing their front faces.
	light.range_z_min = -100
	light.range_z_max = 10
	light.range_item_cull_mask = cull_mask
	light.shadow_enabled = true
	light.shadow_item_cull_mask = 1
	light.shadow_color = Color(0.0, 0.0, 0.0, 0.0)
	light.shadow_filter = PointLight2D.SHADOW_FILTER_PCF5
	light.shadow_filter_smooth = 1.2
	light.energy = 0.0
	light.enabled = false
	add_child(light)
	return light


func _create_headlight_haze(node_name: String) -> Sprite2D:
	var haze := Sprite2D.new()
	haze.name = node_name
	haze.texture = _beam_texture
	haze.material = _haze_material
	haze.z_index = 1
	haze.visible = false
	add_child(haze)
	return haze


func register_headlight(actor: Node2D, offset_forward: float = 39.2,
		radius_scale: float = 1.55, color: Color = Color("#ffe6b3"),
		beam_height: float = 11.1, lamp_half_track: float = 10.8) -> void:
	# Assign each registered vehicle a unique light_mask bit so its own twin
	# beams illuminate every OTHER vehicle, the walker, walls, and ground
	# without washing over its own hull, turret, or barrel.
	var slot := _headlights.size()
	var own_bit := 1 << (VEHICLE_MASK_BASE_BIT + (slot % 7))
	_set_actor_light_mask(actor, own_bit)
	var cull_mask := (1 | 4 | ALL_VEHICLE_BITS) & ~own_bit

	var light_l := _create_headlight_light("HeadlightL_%s" % actor.name, color, cull_mask)
	var light_r := _create_headlight_light("HeadlightR_%s" % actor.name, color, cull_mask)
	var haze_l := _create_headlight_haze("HeadlightHazeL_%s" % actor.name)
	var haze_r := _create_headlight_haze("HeadlightHazeR_%s" % actor.name)
	var tail_light := PointLight2D.new()
	tail_light.name = "TailLight_%s" % actor.name
	tail_light.texture = _light_texture
	tail_light.blend_mode = Light2D.BLEND_MODE_ADD
	tail_light.range_z_min = -100
	tail_light.range_z_max = 10
	tail_light.range_item_cull_mask = cull_mask
	tail_light.shadow_enabled = false
	tail_light.energy = 0.0
	tail_light.enabled = false
	add_child(tail_light)

	_headlights.append({
		"actor": actor,
		"light_l": light_l,
		"light_r": light_r,
		"haze_l": haze_l,
		"haze_r": haze_r,
		"tail_light": tail_light,
		"color": color,
		"offset": offset_forward,
		"base_scale": radius_scale,
		"beam_height": beam_height,
		"lamp_half_track": lamp_half_track,
	})


func flash_at(world_screen_pos: Vector2, radius_scale: float = 1.6,
		color: Color = Color("#ffbe6b"), duration: float = 0.22) -> void:
	if _flashes.is_empty():
		return
	# Pick an inactive light, or overwrite the one with the least remaining life.
	var chosen: Dictionary = _flashes[0]
	for entry: Dictionary in _flashes:
		if float(entry["life"]) <= 0.0:
			chosen = entry
			break
		if float(entry["life"]) < float(chosen["life"]):
			chosen = entry
	var light := chosen["light"] as PointLight2D
	light.position = world_screen_pos
	light.color = color
	light.texture_scale = radius_scale
	light.enabled = true
	var peak := lerpf(0.75, 1.65, night_factor())
	light.energy = peak
	chosen["life"] = duration
	chosen["duration"] = maxf(0.01, duration)
	chosen["peak"] = peak


func step(delta: float) -> void:
	if auto_time:
		time_hours = fposmod(time_hours + delta * AUTO_SPEED, 24.0)
	_sync_lighting()

	var nf := night_factor()
	var ambient := _modulate.color if _modulate != null else Color.WHITE
	_rear_lamp_draws.clear()
	for entry: Dictionary in _headlights:
		var actor := entry["actor"] as Node2D
		var light_l := entry["light_l"] as PointLight2D
		var light_r := entry["light_r"] as PointLight2D
		var haze_l := entry["haze_l"] as Sprite2D
		var haze_r := entry["haze_r"] as Sprite2D
		var tail_light := entry.get("tail_light", null) as PointLight2D
		if actor == null or not is_instance_valid(actor):
			light_l.enabled = false
			light_r.enabled = false
			if tail_light != null:
				tail_light.enabled = false
			if is_instance_valid(haze_l):
				haze_l.visible = false
			if is_instance_valid(haze_r):
				haze_r.visible = false
			continue
		var hull_node := actor.get(&"hull") as Node2D
		var wrecked := bool(actor.get(&"wrecked")) if actor.get(&"wrecked") != null else false

		# Update rear tail / brake / reverse lights (also active in daytime for brake/reverse).
		if not wrecked and hull_node != null and tail_light != null:
			var is_rev := bool(actor.get(&"is_reversing")) if actor.get(&"is_reversing") != null else false
			var is_brk := bool(actor.get(&"is_braking")) if actor.get(&"is_braking") != null else false
			var r_col := Color.TRANSPARENT
			var r_energy := 0.0
			var r_scale := 0.58
			if is_rev:
				r_col = Color("#fff0cc")
				r_energy = lerpf(0.32, 0.72, nf)
				r_scale = 0.75
			elif is_brk:
				r_col = Color("#ff3030")
				r_energy = lerpf(0.38, 0.85, nf)
				r_scale = 0.82
			elif nf > 0.05:
				r_col = Color("#d92626")
				r_energy = 0.30 * nf
				r_scale = 0.58
			if r_energy > 0.01:
				var yaw_r := float(hull_node.get(&"yaw")) if hull_node.get(&"yaw") != null else 0.0
				var is_tank_r := actor.get(&"turret") != null
				var rear_y := 37.5 if is_tank_r else 33.0
				var rear_ht := 14.0 if is_tank_r else 11.0
				var rear_z := 12.0 if is_tank_r else 10.0
				var back_pt := actor.position + (hull_node.call(&"project_body_point", Vector2(0.0, rear_y + 6.0), 2.0) as Vector2)
				tail_light.position = back_pt
				tail_light.color = r_col
				tail_light.energy = r_energy
				tail_light.texture_scale = r_scale
				tail_light.enabled = true
				# Draw pixel lamp lenses when rear faces camera / sideways (never floating over front hood).
				if cos(yaw_r) > -0.35:
					var lamp_col := r_col
					lamp_col.a = clampf(0.55 + r_energy * 0.65, 0.0, 1.0)
					for side: float in [-1.0, 1.0]:
						var lp := actor.position + (hull_node.call(&"project_body_point", Vector2(rear_ht * side, rear_y), rear_z) as Vector2)
						_rear_lamp_draws.append({"pos": lp, "color": lamp_col})
			else:
				tail_light.enabled = false
				tail_light.energy = 0.0
		elif tail_light != null:
			tail_light.enabled = false
			tail_light.energy = 0.0

		if wrecked or nf <= 0.02 or hull_node == null:
			light_l.enabled = false
			light_r.enabled = false
			light_l.energy = 0.0
			light_r.energy = 0.0
			if is_instance_valid(haze_l):
				haze_l.visible = false
			if is_instance_valid(haze_r):
				haze_r.visible = false
			if hull_node != null:
				hull_node.call(&"set_headlight_glow", 0.0, ambient)
			continue
		hull_node.call(&"set_headlight_glow", nf, ambient)

		var yaw := float(hull_node.get(&"yaw")) if hull_node.get(&"yaw") != null else 0.0
		var max_range := float(entry["base_scale"]) * BEAM_MAX_DIST
		var solve := Lighting3D.solve_spotlight(
			actor,
			hull_node,
			float(entry["offset"]),
			float(entry["beam_height"]),
			float(entry["lamp_half_track"]),
			max_range,
			HEADLIGHT_DIP,
			BEAM_LAMP_OFFSET,
			BEAM_MAX_DIST,
			terrain_ref,
			world_at_fn,
			SQUASH
		)

		var beam_energy := nf * 0.95 * float(solve["ground_energy_scale"])
		light_l.transform = solve["left_light_transform"]
		light_r.transform = solve["right_light_transform"]
		light_l.energy = beam_energy
		light_r.energy = beam_energy
		light_l.enabled = true
		light_r.enabled = true

		var air_vis := smoothstep(-0.20, 0.25, -cos(yaw))
		var c: Color = entry["color"]
		var haze_tint := Color(c.r, c.g, c.b, 0.15 * nf * air_vis * float(solve["air_energy_scale"]))
		if is_instance_valid(haze_l):
			haze_l.transform = solve["left_haze_transform"]
			haze_l.modulate = haze_tint
			haze_l.visible = haze_tint.a > 0.01
		if is_instance_valid(haze_r):
			haze_r.transform = solve["right_haze_transform"]
			haze_r.modulate = haze_tint
			haze_r.visible = haze_tint.a > 0.01

	for entry: Dictionary in _flashes:
		var life := float(entry["life"])
		if life <= 0.0:
			continue
		life = maxf(0.0, life - delta)
		entry["life"] = life
		var light := entry["light"] as PointLight2D
		if life <= 0.0:
			light.enabled = false
			light.energy = 0.0
		else:
			var frac := life / float(entry["duration"])
			light.energy = float(entry["peak"]) * frac * frac
	if _rear_lamps_overlay != null:
		_rear_lamps_overlay.queue_redraw()


func clear_flashes() -> void:
	for entry: Dictionary in _flashes:
		entry["life"] = 0.0
		var light := entry["light"] as PointLight2D
		light.enabled = false
		light.energy = 0.0
