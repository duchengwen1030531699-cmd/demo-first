extends Node2D

const TruckStack = preload("res://addons/ply2d/SpriteStack2D.gd")
const EffectAtlas = preload("res://scripts/effect_atlas.gd")
const WALK_SHEET = preload("res://assets/nb3/walk.png")
const WALL_TEXTURE = preload("res://assets/wall.png")

const ORIGIN := Vector2(192, 132)
const SQUASH := 0.5
const SPAWN := Vector2(-53, 20)
const STOPS: Array[Vector2] = [Vector2(-53, -33), Vector2(53, -33), Vector2(49, 32)]
const WALK_ROUTE: Array[Vector2] = [
	Vector2(-33, -12), Vector2(34, -12), Vector2(34, 15), Vector2(-33, 15),
]
const INK := Color("#10202a")
const PAPER := Color("#e6dfc7")
const MUTED := Color("#90a6a6")
const AMBER := Color("#ffb468")
const TEAL := Color("#8bcebc")

@onready var ground: Sprite2D = $Ground
@onready var markers: Node2D = $Markers
@onready var street: Node2D = $Street
@onready var hud_layer: CanvasLayer = $HUD

var truck: CharacterBody2D
var stack: SpriteStack2D
var walker: Node2D
var walker_sprite: Sprite2D
var hud := Node2D.new()
var effects := EffectAtlas.new()
var effect_nodes: Node2D
var font := ThemeDB.fallback_font
var stop_index := 0
var walk_target := 1
var walk_clock := 0.0
var elapsed := 0.0
var trail_cooldown := 0.0
var auto_drive := false
var show_guides := false
var smoke_enabled := true
var collision_count := 0
var crossing_behind := false
var crossing_ahead := false
var tail_emissions := 0
var total_effects := 0


func _ready() -> void:
	ground.texture = preload("res://assets/yard.png")
	markers.draw.connect(_draw_markers)
	hud_layer.add_child(hud)
	hud.draw.connect(_draw_hud)
	_bind_move(&"drive_left", [KEY_A, KEY_LEFT])
	_bind_move(&"drive_right", [KEY_D, KEY_RIGHT])
	_bind_move(&"drive_up", [KEY_W, KEY_UP])
	_bind_move(&"drive_down", [KEY_S, KEY_DOWN])
	effects.load_frames()
	effect_nodes = Node2D.new()
	effect_nodes.name = "PixelFX"
	effect_nodes.y_sort_enabled = true
	street.add_child(effect_nodes)
	_build_wall()
	_build_walker()
	_build_truck()
	_reset()


func project(ground_point: Vector2) -> Vector2:
	return ORIGIN + Vector2(ground_point.x - ground_point.y, (ground_point.x + ground_point.y) * SQUASH)


func _ground_at(screen_point: Vector2) -> Vector2:
	var relative := screen_point - ORIGIN
	return Vector2(relative.y + relative.x * 0.5, relative.y - relative.x * 0.5)


func _bind_move(action: StringName, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for key in keys:
		var event := InputEventKey.new()
		event.physical_keycode = key
		if not InputMap.action_has_event(action, event):
			InputMap.action_add_event(action, event)


func _build_wall() -> void:
	for index in 4:
		var segment := StaticBody2D.new()
		segment.name = "Wall%d" % (index + 1)
		var center := Vector2(-21 + index * 14, 0)
		# Ground origin is the front edge, where the base meets the street.
		segment.position = project(center + Vector2(0, 5))
		var tile := Sprite2D.new()
		tile.texture = WALL_TEXTURE
		tile.centered = false
		tile.position = -Vector2(27, 34) + project(center) - segment.position
		segment.add_child(tile)
		var collision := CollisionPolygon2D.new()
		var vertices := PackedVector2Array()
		for edge: Vector2 in [Vector2(-7, -5), Vector2(7, -5), Vector2(7, 5), Vector2(-7, 5)]:
			vertices.append(project(center + edge) - segment.position)
		collision.polygon = vertices
		segment.add_child(collision)
		street.add_child(segment)


func _build_walker() -> void:
	walker = Node2D.new()
	walker.name = "NB3Walker"
	walker_sprite = Sprite2D.new()
	walker_sprite.texture = WALK_SHEET
	walker_sprite.hframes = 8
	walker_sprite.vframes = 8
	walker_sprite.offset.y = -11
	walker.add_child(walker_sprite)
	street.add_child(walker)


func _build_truck() -> void:
	truck = CharacterBody2D.new()
	truck.name = "DeliveryTruck"
	truck.motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	truck.collision_layer = 2
	truck.collision_mask = 1
	var collision := CollisionShape2D.new()
	var footprint := RectangleShape2D.new()
	footprint.size = Vector2(17, 9)
	collision.shape = footprint
	truck.add_child(collision)
	stack = TruckStack.new()
	stack.name = "SpriteStack2D"
	stack.squash = SQUASH
	stack.spacing = 1.0
	stack.height_shade = 0.15
	stack.shadow_color = Color(0.035, 0.07, 0.10, 0.40)
	var result := stack.load_manifest("res://assets/truck.stack.json")
	assert(result == OK, "The ply2d manifest could not be loaded")
	truck.add_child(stack)
	street.add_child(truck)


func _reset() -> void:
	truck.position = project(SPAWN)
	truck.velocity = Vector2.ZERO
	stack.yaw = Vector2(1, -1).angle() + PI / 2
	walker.position = project(WALK_ROUTE[0])
	walker_sprite.frame = 0
	walk_target = 1
	walk_clock = 0.0
	stop_index = 0
	collision_count = 0
	crossing_behind = false
	crossing_ahead = false
	tail_emissions = 0
	total_effects = 0
	trail_cooldown = 0.0
	auto_drive = false
	for sprite in effect_nodes.get_children():
		sprite.queue_free()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_F3:
			get_tree().change_scene_to_file("res://tank_battle.tscn")
		KEY_F2:
			get_tree().change_scene_to_file("res://tank_range.tscn")
		KEY_SPACE:
			if stop_index == STOPS.size():
				_reset()
			auto_drive = not auto_drive
		KEY_R:
			_reset()
		KEY_TAB:
			show_guides = not show_guides
		KEY_F:
			smoke_enabled = not smoke_enabled
			if not smoke_enabled:
				for sprite in effect_nodes.get_children():
					sprite.queue_free()


func _physics_process(delta: float) -> void:
	elapsed += delta
	_step_walker(delta)
	var direction := Input.get_vector(&"drive_left", &"drive_right", &"drive_up", &"drive_down")
	if direction.length_squared() > 0.0:
		auto_drive = false
	elif auto_drive and stop_index < STOPS.size():
		direction = truck.position.direction_to(project(STOPS[stop_index]))
	_step_truck(direction, delta)
	_check_stop()
	markers.queue_redraw()
	hud.queue_redraw()


func _step_walker(delta: float) -> void:
	var target := project(WALK_ROUTE[walk_target])
	var motion := walker.position.direction_to(target)
	walker.position = walker.position.move_toward(target, 22.0 * delta)
	if walker.position.is_equal_approx(target):
		walk_target = (walk_target + 1) % WALK_ROUTE.size()
	var row := posmod(roundi(atan2(motion.x, motion.y) / (PI / 4)), 8)
	walk_clock += delta
	walker_sprite.frame_coords = Vector2i(int(walk_clock * 9.0) % 8, row)
	# Compare feet to the wall segment along the walking lane.
	var ground_point := _ground_at(walker.position)
	if absf(ground_point.x) < 19.0:
		crossing_behind = crossing_behind or ground_point.y < -9.0
		crossing_ahead = crossing_ahead or ground_point.y > 12.0


func _step_truck(direction: Vector2, delta: float) -> void:
	if direction != Vector2.ZERO:
		var uncompressed := Vector2(direction.x, direction.y / SQUASH)
		stack.yaw = rotate_toward(stack.yaw, uncompressed.angle() + PI / 2, delta * 9.0)

	truck.velocity = truck.velocity.move_toward(direction * 57.0, 260.0 * delta)
	var before := truck.position
	if truck.move_and_slide():
		collision_count += 1
	var limits := _ground_at(truck.position).clamp(Vector2(-72, -56), Vector2(72, 56))
	truck.position = project(limits)

	trail_cooldown -= delta
	if smoke_enabled and trail_cooldown <= 0.0 and before.distance_to(truck.position) > 16.0 * delta:
		effects.emit_at(effect_nodes, _tail_position() + Vector2(0, -2), 0.22, true)
		trail_cooldown = 0.20
		tail_emissions += 1
		total_effects += 1


func _tail_position() -> Vector2:
	var rear := Vector2(0, 13).rotated(stack.yaw)
	return truck.position + Vector2(rear.x, rear.y * SQUASH)


func _check_stop() -> void:
	if stop_index == STOPS.size():
		return
	var point := project(STOPS[stop_index])
	if truck.position.distance_to(point) > 8.0:
		return
	if smoke_enabled:
		effects.emit_at(effect_nodes, point, 0.32, false)
		total_effects += 1
	stop_index += 1
	if stop_index == STOPS.size():
		auto_drive = false


func _draw_markers() -> void:
	if show_guides:
		var route := PackedVector2Array([project(SPAWN)])
		for stop in STOPS:
			route.append(project(stop))
		markers.draw_polyline(route, Color("#82ad9c"))
	for index in STOPS.size():
		var center := project(STOPS[index])
		var color := AMBER if index == stop_index else Color("#7e968b")
		if index < stop_index:
			color = TEAL
		var radius := 10.0 + floorf((sin(elapsed * 4.0) + 1.0) * 1.2) if index == stop_index else 8.0
		var ring := PackedVector2Array([
			center + Vector2(-radius, 0), center + Vector2(0, -radius * 0.5),
			center + Vector2(radius, 0), center + Vector2(0, radius * 0.5),
		])
		markers.draw_colored_polygon(ring, Color(color, 0.16))
		ring.append(ring[0])
		markers.draw_polyline(ring, color)
		if index < stop_index:
			markers.draw_polyline(PackedVector2Array([
				center + Vector2(-3, -1), center + Vector2(-1, 1), center + Vector2(3, -2),
			]), color)
		elif index == stop_index:
			markers.draw_circle(center, 1.0, color)


func _draw_hud() -> void:
	hud.draw_rect(Rect2(0, 0, 384, 37), INK)
	hud.draw_line(Vector2(0, 37), Vector2(384, 37), Color("#394e54"))
	hud.draw_rect(Rect2(12, 10, 20, 19), Color("#263a42"))
	hud.draw_polyline(PackedVector2Array([
		Vector2(15, 17), Vector2(22, 13), Vector2(29, 17), Vector2(22, 21), Vector2(15, 17),
	]), AMBER)
	hud.draw_polyline(PackedVector2Array([
		Vector2(15, 21), Vector2(22, 25), Vector2(29, 21),
	]), AMBER)
	hud.draw_string(font, Vector2(39, 19), "Switchyard", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, PAPER)
	hud.draw_string(font, Vector2(40, 30), "Delivery test  /  F2 Tank range", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)
	var mode := "ROUTE COMPLETE" if stop_index == STOPS.size() else ("AUTO DRIVE" if auto_drive else "MANUAL DRIVE")
	hud.draw_string(font, Vector2(236, 16), mode, HORIZONTAL_ALIGNMENT_RIGHT, 134, 9, TEAL if auto_drive else MUTED)
	hud.draw_string(font, Vector2(236, 29), "DELIVERIES  %d / %d" % [stop_index, STOPS.size()], HORIZONTAL_ALIGNMENT_RIGHT, 134, 11, PAPER)

	hud.draw_rect(Rect2(0, 216, 384, 24), INK)
	hud.draw_line(Vector2(0, 215), Vector2(384, 215), Color("#394e54"))
	_key_label(12, "WASD", "Drive")
	_key_label(90, "SPACE", "Auto")
	_key_label(175, "TAB", "Guides")
	_key_label(258, "F", "FX")
	_key_label(316, "R", "Reset")
	if show_guides:
		hud.draw_circle(truck.position.round(), 2, AMBER)
		hud.draw_circle(_tail_position().round(), 2, Color("#f68983"))
		hud.draw_circle(walker.position.round(), 2, TEAL)
		var heading := "Yaw %03d  /  %d slices" % [posmod(roundi(rad_to_deg(stack.yaw)), 360), stack.slices]
		hud.draw_string(font, Vector2(12, 51), heading, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, AMBER)
		hud.draw_string(font, Vector2(12, 63), "Foot + tail anchors", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)
	if stop_index == STOPS.size():
		hud.draw_rect(Rect2(99, 181, 186, 25), INK)
		hud.draw_rect(Rect2(99, 181, 186, 25), TEAL, false, 1.0)
		hud.draw_string(font, Vector2(99, 197), "All stops reached. R to reset.", HORIZONTAL_ALIGNMENT_CENTER, 186, 10, PAPER)


func _key_label(x: int, key: String, caption: String) -> void:
	var width := font.get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x + 8
	hud.draw_rect(Rect2(x, 221, width, 14), Color("#273a44"))
	hud.draw_string(font, Vector2(x + 4, 231), key, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, AMBER)
	hud.draw_string(font, Vector2(x + width + 5, 231), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, MUTED)
