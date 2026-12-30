extends RefCounted

const TEXTURE = preload("res://assets/pixelfx/poof.png")
const MANIFEST = "res://assets/pixelfx/poof.json"

var frames := SpriteFrames.new()
var pivot := Vector2.ZERO


func load_frames(texture: Texture2D = TEXTURE, manifest: String = MANIFEST, height: float = 0.0) -> void:
	var data := JSON.parse_string(FileAccess.get_file_as_string(manifest)) as Dictionary
	var source: Array = data["frames"]
	var settings: Dictionary = data["meta"]["pixelfx"]
	frames.add_animation(&"poof")
	frames.set_animation_loop(&"poof", settings["loop"])
	var fps := float(settings["fps"])
	frames.set_animation_speed(&"poof", fps)
	var origin: Array = settings["pivot"]
	pivot = Vector2(origin[0], origin[1] - height)
	for entry: Dictionary in source:
		var rect: Dictionary = entry["frame"]
		var atlas := AtlasTexture.new()
		atlas.atlas = texture
		atlas.region = Rect2(rect["x"], rect["y"], rect["w"], rect["h"])
		frames.add_frame(&"poof", atlas, float(entry["duration"]) * fps / 1000.0)


func emit_at(parent: Node2D, point: Vector2, factor: float, is_trail: bool = false,
		turn: float = 0.0, delay: float = 0.0) -> AnimatedSprite2D:
	var sprite := AnimatedSprite2D.new()
	sprite.sprite_frames = frames
	sprite.centered = false
	sprite.offset = -pivot
	sprite.position = point.round()
	sprite.scale = Vector2.ONE * factor
	sprite.rotation = turn
	if is_trail:
		sprite.modulate.a = 0.63
	parent.add_child(sprite)
	sprite.animation_finished.connect(sprite.queue_free)
	if delay > 0.0:
		sprite.hide()
		var entrance := sprite.create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
		entrance.tween_interval(delay)
		entrance.tween_callback(_start_sprite.bind(sprite, is_trail))
	else:
		_start_sprite(sprite, is_trail)
	return sprite


func _start_sprite(sprite: AnimatedSprite2D, is_trail: bool) -> void:
	sprite.show()
	sprite.play(&"poof", 1.7 if is_trail else 1.0)
	if is_trail:
		sprite.set_frame_and_progress(4, 0.0)
