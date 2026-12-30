extends SceneTree

const TankRange = preload("res://scripts/tank_range.gd")
const Target = preload("res://scripts/training_target.gd")

var failures: Array[String] = []
var scene: TankRange


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	change_scene_to_file("res://tank_range.tscn")
	await scene_changed
	scene = current_scene as TankRange
	await physics_frame
	_check(scene.hull.slices == 36 and scene.turret.slices == 26 and scene.tank.barrel.slices == 24,
		"Independent high-density hull, turret, and barrel stacks are loaded")
	_check(scene.reload_left == 0.0 and scene.targets.size() == 3, "Tank starts ready with three targets")
	_check(scene.muzzle_fx.frames.get_frame_count(&"poof") == 45
		and scene.armor_fx.frames.get_frame_count(&"poof") == 43
		and scene.impact_fx.frames.get_frame_count(&"poof") == 16
		and scene.wreck_fx.frames.get_frame_count(&"poof") == 98, "Four PixelFX atlases load")
	await _snapshot("tank-ready.png")

	var begin := scene.tank.position
	var hull_yaw := scene.hull.yaw
	var tracks_before: Vector2 = scene.tank.hull.belt_links
	_key(KEY_D)
	await _ticks(24)
	_key(KEY_D, false)
	var pivot_angle := angle_difference(hull_yaw, scene.hull.yaw)
	_check(scene.tank.position.is_equal_approx(begin) and pivot_angle > 0.12 and pivot_angle < 0.35,
		"D gradually pivots the hull without translating")
	_check(scene.tank.hull.belt_links != tracks_before and not is_equal_approx(scene.tank.hull.belt_links.x, scene.tank.hull.belt_links.y),
		"Counter-rotating belts advance independently during neutral steering")
	await _ticks(6)
	_check(angle_difference(hull_yaw, scene.hull.yaw) > pivot_angle, "The hull eases out of the turn after release")
	await _ticks(18)
	hull_yaw = scene.hull.yaw
	var heading := Vector2.UP.rotated(hull_yaw)
	var projected := Vector2(heading.x, heading.y * scene.hull.squash).normalized()
	_key(KEY_W)
	await _ticks(36)
	_key(KEY_W, false)
	var travelled := scene.tank.position - begin
	_check(travelled.dot(projected) > 8.0 and absf(travelled.cross(projected)) < 0.45,
		"W advances along the hull heading")
	_key(KEY_S)
	await _ticks(6)
	_check(scene.tank.velocity.dot(projected) > 0.0, "S brakes the moving tank before reversing")
	await _ticks(36)
	_key(KEY_S, false)
	_check(scene.tank.velocity.dot(projected) < -5.0, "Holding S reverses along the hull heading")
	_key(KEY_F)
	_key(KEY_F, false)
	await _ticks(2)

	hull_yaw = scene.hull.yaw
	var turret_yaw := scene.turret.yaw
	_move_mouse(scene.targets[0].face())
	await _ticks(2)
	_check(is_equal_approx(scene.hull.yaw, hull_yaw) and
		absf(angle_difference(scene.turret.yaw, turret_yaw)) > 0.2, "Mouse turns the turret independently")

	var turret_position := scene.turret.position
	var barrel_rest := scene.tank.barrel.position
	_click(Vector2(61, 74))
	_check(scene.reload_left == TankRange.RELOAD_TIME and scene.shots_fired == 1, "One shot begins automatic loading")
	_check(scene.turret.position == turret_position and scene.tank.barrel.position.distance_to(barrel_rest) > 2,
		"Recoil moves the barrel while the turret base stays fixed")
	_check(scene.tank.body_visual.transform == Transform2D.IDENTITY,
		"Firing leaves the hull suspension at rest")
	_check(scene.tank.barrel.position == turret_position - scene.tank._gun_axis(scene.tank.recoil),
		"Barrel recoil stays on the projected barrel axis")
	var reload_remaining := scene.reload_left
	_key(KEY_R)
	_key(KEY_R, false)
	_check(scene.reload_left == reload_remaining, "R has no reload action")
	_mouse_button(Vector2(61, 74), true)
	_check(scene.shots_fired == 1, "A second press is blocked while loading")
	await _ticks(15)
	var muzzle := scene.effect_nodes.get_node_or_null("MuzzleBlast") as AnimatedSprite2D
	_check(muzzle != null and muzzle.frame > 3 and muzzle.position.distance_to(scene.tank.muzzle()) < 7,
		"Cannon smoke plays at the muzzle after the flash")
	await _snapshot("tank-muzzle-smoke.png")
	await _snapshot("tank-reload.png")
	await _ticks(83)
	_check(scene.reload_left == 0.0 and scene.shots_fired == 1, "Holding fire across reload never shoots again")
	_mouse_button(Vector2(61, 74), false)
	_check(scene.hits == 0, "A missed shot causes no damage")
	_check(scene.tank.barrel.position == scene.turret.position and scene.tank.recoil == 0,
		"Barrel returns to its rest position without moving the turret")

	_click(scene.targets[0].face())
	_check(scene.targets[0].health == 0 and scene.cleared == 1, "A direct hit resolves immediately")
	await _snapshot("tank-recoil.png")
	await _ticks(13)
	_check(scene.effect_nodes.get_child_count() >= 3, "Shot plays muzzle, impact, and destruction effects")
	await _ticks(5)
	await _snapshot("tank-impact.png")
	await _ticks(81)

	await _shoot_at(scene.targets[1])
	_check(scene.targets[1].health == 1 and scene.cleared == 1, "Reinforced target loses one health per hit")
	await _shoot_at(scene.targets[1])
	_check(scene.targets[1].health == 0 and scene.reload_left == 0.0, "The weapon automatically returns to ready")

	for shot in 3:
		await _shoot_at(scene.targets[2])
	_check(scene.cleared == 3 and scene.hits == 6 and scene.shots_fired == 7, "All targets can be cleared, with consistent tally")
	await _ticks(325)
	_check(scene.effect_nodes.get_child_count() == 0, "Finished effects remove themselves")

	_key(KEY_F)
	_key(KEY_F, false)
	await _ticks(2)
	_check(scene.cleared == 0 and scene.targets[2].health == 3 and scene.reload_left == 0.0, "Reset restores targets and the ready state")
	await _snapshot("shell-flight-00.png")
	_click(scene.targets[2].face())
	var shell := scene.effect_nodes.get_node_or_null("FlyingShell") as Sprite2D
	var blast := scene.effect_nodes.get_node_or_null("ArmorBlast") as AnimatedSprite2D
	_check(shell != null and blast != null and not blast.visible and scene.targets[2].health == 2,
		"Damage resolves immediately and the blast waits for the visual shell")
	if shell != null:
		var launch_point := shell.position
		var impact_target := scene.targets[2].face()
		_check(shell.texture.get_width() > shell.texture.get_height()
			and not shell.centered and absf(angle_difference(shell.rotation, launch_point.angle_to_point(impact_target))) < 0.01,
			"The elongated shell points along its path with the nose leading")
		var shell_size := shell.texture.get_size() * shell.scale
		_check(shell_size.x <= 5.0 and shell_size.y <= 3.0, "The visible shell fits the narrow cannon muzzle")
		await _snapshot("shell-flight-01.png")
		await _ticks(2)
		_check(is_instance_valid(shell) and shell.position.distance_to(impact_target) < launch_point.distance_to(impact_target),
			"The visible shell travels from the muzzle toward the target")
		await _snapshot("shell-flight-02.png")
		await _ticks(1)
		await _snapshot("shell-flight-03.png")
	await _ticks(6)
	_check(not is_instance_valid(shell) and blast != null and blast.visible,
		"Shell is removed at impact and armor blast appears")
	await _snapshot("shell-flight-04.png")
	await _ticks(11)
	await _snapshot("shell-flight-05.png")
	_key(KEY_F2)
	_key(KEY_F2, false)
	await scene_changed
	_check(current_scene.scene_file_path == "res://main.tscn", "F2 opens the original delivery demo")
	_key(KEY_F2)
	_key(KEY_F2, false)
	await scene_changed
	_check(current_scene.scene_file_path == "res://tank_range.tscn", "F2 returns to the firing range")
	print("Tank range verification: %d failure(s)" % failures.size())
	quit(1 if not failures.is_empty() else 0)


func _shoot_at(target: Target) -> void:
	_click(target.face())
	await _ticks(96)


func _ticks(count: int) -> void:
	for frame in count:
		await physics_frame


func _key(code: Key, pressed := true) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _move_mouse(point: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = root.get_final_transform() * (root.canvas_transform * point)
	event.global_position = event.position
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _click(point: Vector2) -> void:
	_mouse_button(point, true)
	_mouse_button(point, false)


func _mouse_button(point: Vector2, pressed: bool) -> void:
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
			var screenshot := root.get_texture().get_image()
			var path := arg.trim_prefix("--photos=").path_join(file_name)
			_check(screenshot != null and screenshot.save_png(path) == OK, "Rendered " + file_name)
			return
