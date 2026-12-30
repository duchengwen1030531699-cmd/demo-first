extends SceneTree

const Battle = preload("res://scripts/tank_battle.gd")
const Enemy = preload("res://scripts/enemy_tank.gd")

var scene: Battle
var failures: Array[String] = []
var cues: Array[StringName] = []
var audio_capture: AudioEffectCapture


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	if not OS.get_cmdline_user_args().has("--tank-battle"):
		printerr("Pass -- --tank-battle to run the battle regression.")
		quit(1)
		return
	change_scene_to_file("res://tank_battle.tscn")
	await scene_changed
	scene = current_scene as Battle
	scene.feedback.cue_played.connect(_record_cue)
	if DisplayServer.get_name() != "headless":
		audio_capture = AudioEffectCapture.new()
		audio_capture.buffer_length = 10.0
		AudioServer.add_bus_effect(0, audio_capture)
	await physics_frame
	_check(scene.phase == Battle.Phase.READY and scene.enemies.size() == 3,
		"Battle opens with three enemies and waits for deployment")
	if not failures.is_empty():
		quit(1)
		return
	_check(scene.player_health == 5 and scene.enemies[2].health == 3, "Both teams have health")
	var entry := scene.enemies[0].position
	await _ticks(40)
	_check(scene.enemy_shots == 0 and scene.enemies[0].position == entry, "Enemies stay idle before deployment")
	_press(KEY_SPACE)
	await _ticks(98)
	_check(scene.phase == Battle.Phase.ACTIVE and scene.enemies[0].position.distance_to(entry) > 12,
		"Space deploys and enemies patrol")
	_check(scene.enemies[0].windup_left > 0.0 and scene.enemy_shots == 0,
		"Enemy finishes aiming before firing")
	var heading := scene.enemies[0].gun_heading
	var escape := heading.orthogonal()
	var open_lane := Vector2.RIGHT if absf(heading.y) > 0.64 else Vector2.DOWN
	if escape.dot(open_lane) < 0.0:
		escape = -escape
	scene.tank.set_hull_yaw(scene.tank.yaw_for(escape))
	_key(KEY_W, true)
	await _ticks(62)
	_key(KEY_W, false)
	_check(scene.enemy_shots == 1 and scene.player_health == 5 and cues.count(&"cannon") == 1,
		"Driving across a locked aim makes the instant shot miss")
	_check(scene.feedback.engine_power > 0.8,
		"Engine crossfades toward the driving recording while moving")
	if DisplayServer.get_name() != "headless":
		_check(scene.feedback.drive_engine.playing and
			scene.feedback.drive_engine.volume_linear > scene.feedback.idle_engine.volume_linear,
			"The real driving recording dominates while the tank is rolling")
	_press(KEY_F)
	await _ticks(2)
	_press(KEY_SPACE)
	var player_origin := scene.tank.position
	var footprint := scene.tank.footprint.transform
	var tread_cues_before := cues.count(&"tread_land")
	await _ticks(136)
	scene.tank.hull.yaw = scene.tank.yaw_for(scene.enemies[0].locked_heading) + PI * 0.5
	await _snapshot("hit-rock-00.png")
	for tick in 245:
		await physics_frame
		if scene.enemy_shots > 0:
			break
	_check(scene.tank.damage_level == 1 and scene.tank.hull.sheet == scene.tank.hull_skins[1],
		"First player hit swaps the visible armor texture")
	_check(scene.player_health == 4 and scene.enemy_shots == 1,
		"Enemy hit removes health in the same physics frame as firing")
	await _ticks(10)
	_check(scene.tank.hull.roll_angle > 0.03 and scene.tank.body_visual.transform == Transform2D.IDENTITY,
		"An actual enemy round lifts the struck side before any ground rebound")
	_check(cues.count(&"tread_land") == tread_cues_before, "There is no landing cue while the tread is raised")
	_check(scene.tank.position == player_origin and scene.tank.footprint.transform == footprint,
		"Rocking is limited to the tank art and leaves its collision pose fixed")
	await _snapshot("hit-rock-01.png")
	_check(scene.lost_cells[4] > 0.0 and scene.lost_cells[3] == 0.0 and scene.damage_flash > 0,
		"One hit highlights only the health pip that was lost")
	_check(not scene.feedback.impacts.is_empty() and scene.feedback.impacts.back().player
		and cues.count(&"received") >= 1, "Player damage uses its dedicated interior hit sound")
	await _snapshot("battle-damage.png")
	_check(scene.player_health < 5 and scene.player_health > 0, "Enemy shots damage a stationary player")
	_check(scene.enemies.all(func(enemy: Enemy) -> bool: return enemy.health == enemy.capacity),
		"Enemy shots do not damage other enemies")
	await _ticks(14)
	await _snapshot("hit-rock-02.png")
	_check(scene.tank.hull.roll_angle == 0.0 and scene.tank.body_visual.position.length() > 0.1,
		"The raised tread returns to the ground before the short rebound")
	_check(cues.count(&"tread_land") == tread_cues_before + 1
		and scene.effect_nodes.get_node_or_null("TreadDust") != null,
		"The battle plays landing audio and dust once at actual tread contact")
	await _ticks(8)
	await _snapshot("hit-rock-03.png")
	await _ticks(29)
	await _snapshot("hit-rock-04.png")
	_check(scene.tank.body_visual.position.length() < 0.12 and absf(scene.tank.body_visual.rotation) < 0.01,
		"Damping returns the hull to rest")
	await _until_finished(2000)
	_check(scene.phase == Battle.Phase.DEFEAT and scene.tank.wrecked and scene.player_health == 0,
		"Enemy fire can destroy the player and end the round")
	await _ticks(15)
	await _snapshot("battle-defeat.png")
	var defeated_shots := scene.enemy_shots
	_click(scene.enemies[0].hit_center())
	await _ticks(70)
	_check(scene.enemy_shots == defeated_shots and scene.shots_fired == 0,
		"Battle stops producing shots after defeat")

	_press(KEY_F)
	await _ticks(2)
	_check(scene.phase == Battle.Phase.READY and not scene.tank.wrecked and scene.player_health == 5
		and scene.reload_left == 0.0 and scene.enemy_shots == 0 and scene.effect_nodes.get_child_count() == 0
		and scene.tank.body_visual.transform == Transform2D.IDENTITY,
		"Restart restores teams, weapon readiness, and effects")

	cues.clear()
	_press(KEY_SPACE)
	for enemy in scene.enemies:
		var attempts := 0
		while not enemy.wrecked and scene.phase == Battle.Phase.ACTIVE and attempts < 6:
			var before := cues.count(&"reload")
			_click(enemy.hit_center())
			if scene.hits == 1:
				var blast := scene.effect_nodes.get_node_or_null("ArmorBlast") as AnimatedSprite2D
				_check(blast != null and blast.position.distance_to(enemy.hit_center()) < Enemy.HIT_RADIUS * 0.5,
					"The armor explosion starts on the tank rather than the ground")
				_check(enemy.damage_level > 0 and enemy.hull.sheet != enemy.hull_skins[0],
					"Enemy armor stays damaged after a nonfatal hit")
				await _ticks(5)
				_check(enemy.hull.roll_angle > 0.0 or enemy.body_visual.position.length() > 0.2,
					"Enemy tanks use the same directional hit response")
				await _snapshot("battle-hit.png")
				await _ticks(33)
				await _snapshot("battle-impact-smoke.png")
				_check(cues.count(&"reload_start") == 1 and cues.count(&"reload") == before and scene.reload_left > 0.0,
					"The loading recording plays during chambering and the final clunk waits")
				await _ticks(58)
				_check(cues.count(&"reload") == before + 1 and scene.reload_left == 0.0,
					"Automatic reload completes once without a key press")
			elif scene.phase == Battle.Phase.ACTIVE:
				await _ticks(96)
			attempts += 1

	_check(scene.phase == Battle.Phase.VICTORY and scene.cleared == 3 and scene.player_health > 0,
		"Player can win a live round using instant shots and reloading")
	_check(scene.hits == 7 and scene.enemies.all(func(enemy: Enemy) -> bool: return enemy.wrecked),
		"Every enemy reaches zero health and stays wrecked")
	_check(cues.count(&"impact") >= 7 and cues.count(&"cannon") >= 7,
		"Both fire and hit events trigger their audio cues")
	await _ticks(14)
	await _snapshot("battle-victory.png")
	if audio_capture != null:
		var output := audio_capture.get_buffer(audio_capture.get_frames_available())
		var peak := 0.0
		for sample in output:
			peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
		_check(peak > 0.02 and peak < 0.99, "Live audio bus receives an audible, unclipped mix")
		AudioServer.remove_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1)
	await _ticks(325)
	_check(scene.effect_nodes.get_child_count() == 0 and scene.feedback.impacts.is_empty(),
		"Temporary destruction effects are freed")
	_press(KEY_F)
	await _ticks(2)
	_check(scene.enemies.all(func(enemy: Enemy) -> bool: return not enemy.wrecked and enemy.health == enemy.capacity and enemy.damage_level == 0),
		"Restart after victory restores all enemies")
	_press(KEY_F2)
	await scene_changed
	_check(current_scene.scene_file_path == "res://tank_range.tscn", "F2 opens the static firing range")
	_press(KEY_F3)
	await scene_changed
	_check(current_scene.scene_file_path == "res://tank_battle.tscn", "F3 reopens the battle")
	print("Tank battle verification: %d failure(s)" % failures.size())
	quit(1 if not failures.is_empty() else 0)


func _record_cue(cue: StringName) -> void:
	cues.append(cue)


func _until_finished(limit: int) -> void:
	for tick in limit:
		await physics_frame
		if scene.phase != Battle.Phase.ACTIVE:
			return


func _ticks(count: int) -> void:
	for frame in count:
		await physics_frame


func _press(code: Key) -> void:
	_key(code, true)
	_key(code, false)


func _key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _click(point: Vector2) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = root.get_final_transform() * (root.canvas_transform * point)
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _check(passed: bool, label: String) -> void:
	print(("PASS " if passed else "FAIL ") + label)
	if not passed:
		failures.append(label)


func _snapshot(file_name: String) -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--photos="):
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			var path := arg.trim_prefix("--photos=").path_join(file_name)
			_check(image != null and image.save_png(path) == OK, "Rendered " + file_name)
			return
