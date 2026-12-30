extends Node2D

signal cue_played(cue: StringName)

const SOUNDS := {
	&"cannon": preload("res://assets/audio/cannon.wav"),
	&"impact": preload("res://assets/audio/impact.wav"),
	&"received": preload("res://assets/audio/received.wav"),
	&"reload_start": preload("res://assets/audio/reload_start.wav"),
	&"reload": preload("res://assets/audio/reload.wav"),
	&"tread_land": preload("res://assets/audio/tread-land.wav"),
}


const IDLE_ENGINE := preload("res://assets/audio/engine_idle.wav")
const DRIVE_ENGINE := preload("res://assets/audio/engine_drive.wav")


class Impact:
	var point: Vector2
	var lethal: bool
	var player: bool
	var age := 0.0

	func _init(hit_point: Vector2, destroyed: bool, player_hit: bool) -> void:
		point = hit_point
		lethal = destroyed
		player = player_hit

	func duration() -> float:
		if player:
			return 0.64
		return 0.42 if lethal else 0.20


var impacts: Array[Impact] = []
var shake_left := 0.0
var touchdown_shake_left := 0.0
var sound_players := Node.new()
var idle_engine: AudioStreamPlayer
var drive_engine: AudioStreamPlayer
var engine_power := 0.0
var engine_level := 0.0


func _ready() -> void:
	sound_players.name = "SoundPlayers"
	add_child(sound_players)
	if DisplayServer.get_name() != "headless":
		idle_engine = _engine_voice(IDLE_ENGINE)
		drive_engine = _engine_voice(DRIVE_ENGINE)


func _engine_voice(source: AudioStreamWAV) -> AudioStreamPlayer:
	var loop := source.duplicate() as AudioStreamWAV
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	loop.loop_begin = 0
	# The engine sources are mono PCM16. Each sample frame uses two bytes.
	loop.loop_end = loop.data.size() >> 1
	var voice := AudioStreamPlayer.new()
	voice.stream = loop
	voice.volume_linear = 0.0
	add_child(voice)
	return voice


func step_engine(delta: float, movement: float, powered: bool) -> void:
	var target := clampf(movement, 0.0, 1.0) if powered else 0.0
	var response := 2.0 if target > engine_power else 2.7
	engine_power = move_toward(engine_power, target, delta * response)
	engine_level = move_toward(engine_level, 1.0 if powered else 0.0, delta * 3.6)
	if idle_engine == null:
		return
	var load := smoothstep(0.06, 1.0, engine_power)
	idle_engine.volume_linear = lerpf(0.24, 0.06, load) * engine_level
	drive_engine.volume_linear = 0.42 * load * engine_level
	drive_engine.pitch_scale = lerpf(0.94, 1.02, load)
	for voice in [idle_engine, drive_engine]:
		if engine_level > 0.0 and not voice.playing:
			voice.play()
		elif engine_level == 0.0 and voice.playing:
			voice.stop()


func play_cue(cue: StringName, volume: float, pitch: float = 1.0) -> void:
	if DisplayServer.get_name() == "headless":
		cue_played.emit(cue)
		return
	var voice := AudioStreamPlayer.new()
	voice.stream = SOUNDS[cue]
	voice.volume_db = volume
	voice.pitch_scale = pitch
	sound_players.add_child(voice)
	voice.finished.connect(voice.queue_free)
	voice.play()
	cue_played.emit(cue)


func register_hit(point: Vector2, hostile: bool, lethal: bool, visual_delay: float = 0.0) -> void:
	var impact := Impact.new(point, lethal, hostile)
	impact.age = -visual_delay
	impacts.append(impact)
	if hostile:
		play_cue(&"received", -4.0 if lethal else -7.0)
	else:
		play_cue(&"impact", -5.0 if lethal else -8.0, 0.93 if lethal else 1.0)
	if lethal:
		shake_left = 0.13


func register_touchdown(strength: float, distance: float) -> void:
	var damping := clampf(distance / 180.0, 0.0, 1.0)
	play_cue(&"tread_land", lerpf(-16.0, -10.0, strength) - 5.0 * damping)
	touchdown_shake_left = maxf(touchdown_shake_left, lerpf(0.078, 0.105, strength))


func step(delta: float) -> void:
	shake_left = maxf(0.0, shake_left - delta)
	touchdown_shake_left = maxf(0.0, touchdown_shake_left - delta)
	for index in range(impacts.size() - 1, -1, -1):
		var impact := impacts[index]
		impact.age += delta
		if impact.age >= impact.duration():
			impacts.remove_at(index)
	queue_redraw()


func reset() -> void:
	impacts.clear()
	shake_left = 0.0
	touchdown_shake_left = 0.0
	for voice: AudioStreamPlayer in sound_players.get_children():
		voice.stop()
		voice.queue_free()
	queue_redraw()


func camera_offset() -> Vector2:
	if shake_left <= 0.0:
		if touchdown_shake_left > 0.045:
			return Vector2.DOWN
		if touchdown_shake_left > 0.02:
			return Vector2.UP
		return Vector2.ZERO
	var sweep := ceili(shake_left * 60.0)
	var direction := Vector2(1, -1) if sweep % 2 == 0 else Vector2(-1, 0)
	return direction * (2.0 if shake_left > 0.065 else 1.0)


func _draw() -> void:
	for impact in impacts:
		if impact.age >= 0.0:
			_draw_impact(impact)


func _draw_impact(impact: Impact) -> void:
	var color := Color("#ff8076") if impact.player else Color("#ffc874")
	var ring_time := 0.34 if impact.lethal else 0.16
	if impact.age < ring_time:
		var progress := impact.age / ring_time
		var radius := lerpf(3.0, 27.0 if impact.lethal else 12.0, progress)
		var ring := PackedVector2Array()
		for index in range(13):
			var vector := Vector2.RIGHT.rotated(float(index) / 12.0 * TAU)
			if impact.lethal:
				vector.y *= 0.65
			ring.append((impact.point + vector * radius).round())
		draw_polyline(ring, Color(color, 1.0 - progress), 2.0 if impact.lethal else 1.0)
	if impact.player:
		var rise := minf(1.0, impact.age / impact.duration())
		var point := (impact.point + Vector2(8, -14.0 - 15.0 * rise)).round()
		var alpha := 1.0 - smoothstep(0.45, 1.0, rise)
		draw_rect(Rect2(point - Vector2(3, 9), Vector2(17, 12)), Color("#1a202e", alpha * 0.9))
		draw_string(ThemeDB.fallback_font, point, "-1", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(color, alpha))
