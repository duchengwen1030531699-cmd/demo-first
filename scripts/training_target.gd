extends StaticBody2D

const LIVE := preload("res://assets/target.png")
const WRECK := preload("res://assets/target_wreck.png")
const RADIUS := 8.0
const FACE_OFFSET := Vector2(0, -14)

var capacity: int
var health: int
var number: int
var blink := 0.0
var art := Sprite2D.new()
var footprint := CollisionShape2D.new()


func _ready() -> void:
	art.centered = false
	art.position = Vector2(-15, -29)
	add_child(art)
	var pad := RectangleShape2D.new()
	pad.size = Vector2(18, 8)
	footprint.shape = pad
	add_child(footprint)
	reset()


func reset() -> void:
	health = capacity
	blink = 0.0
	art.texture = LIVE
	art.modulate = Color.WHITE
	footprint.set_deferred(&"disabled", false)
	queue_redraw()


func face() -> Vector2:
	return position + FACE_OFFSET


func take_hit() -> void:
	health -= 1
	blink = 0.12
	if health == 0:
		art.texture = WRECK
		footprint.set_deferred(&"disabled", true)
	queue_redraw()


func _process(delta: float) -> void:
	if blink > 0.0:
		blink = maxf(0, blink - delta)
		art.modulate = Color(1.85, 1.52, 1.25) if blink > 0.0 else Color.WHITE


func _draw() -> void:
	var ink := Color("#152630")
	var accent := Color("#ffb468") if health > 0 else Color("#8bcebc")
	draw_rect(Rect2(-16, -39, 32, 9), ink)
	draw_string(ThemeDB.fallback_font, Vector2(-13, -32), "%02d" % number, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, accent)
	for cell in capacity:
		var color := accent if cell < health else Color("#425359")
		draw_rect(Rect2(1 + cell * 4, -36, 3, 3), color)
