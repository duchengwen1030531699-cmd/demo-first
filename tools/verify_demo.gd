extends SceneTree

const Demo = preload("res://scripts/street.gd")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	var demo := (load("res://main.tscn") as PackedScene).instantiate() as Demo
	root.add_child(demo)
	await physics_frame
	_check(demo.stack.sheet != null and demo.stack.slices == 63, "ply2d loads the 63-layer pickup")
	_check(demo.walker_sprite.hframes == 8 and demo.walker_sprite.vframes == 8, "NB3 loads the 8×8 walk atlas")
	_check(demo.effects.frames.get_frame_count(&"poof") == 27 and demo.effects.pivot == Vector2(56, 80),
		"PixelFX loads 27 frames and its pivot from JSON")

	var original_position := demo.truck.position
	var original_heading := demo.stack.yaw
	var original_tail := demo._tail_position() - original_position
	var parked_wheels := demo.stack.wheel_turns
	_send_key(KEY_D, true)
	for tick in 18:
		await physics_frame
	_check(demo.truck.position.is_equal_approx(original_position) and is_equal_approx(demo.stack.yaw, original_heading)
		and demo.truck.steering_angle > 0.0 and demo.stack.wheel_turns == parked_wheels, "Steering while parked leaves the body and wheel roll still")
	var parked_angles := demo.stack.front_wheel_angles
	_check(parked_angles.x > 0.0 and parked_angles.y > parked_angles.x,
		"Both front wheel stacks steer right while parked, with a sharper angle on the inside")
	_send_key(KEY_W, true)
	for tick in 38:
		await physics_frame
	_send_key(KEY_W, false)
	_send_key(KEY_D, false)
	_check(demo.truck.position.distance_to(original_position) > 10.0, "W drives the pickup forward")
	_check(angle_difference(original_heading, demo.stack.yaw) > 0.28, "Truck follows a curved right turn while driving")
	_check(demo.stack.wheel_turns != parked_wheels and not is_equal_approx(demo.stack.wheel_turns.x, demo.stack.wheel_turns.y),
		"Inside and outside wheels roll by different amounts in a turn")
	_check(demo.stack.front_wheel_angles.y > demo.stack.front_wheel_angles.x,
		"Front wheel stacks steer and roll at the same time")
	_check((demo._tail_position() - demo.truck.position).distance_to(original_tail) > 5,
		"Exhaust anchor moves with heading")

	_send_key(KEY_R, true)
	_send_key(KEY_R, false)
	_send_key(KEY_D, true)
	_send_key(KEY_S, true)
	for tick in 27:
		await physics_frame
	_send_key(KEY_S, false)
	_send_key(KEY_D, false)
	_check(angle_difference(original_heading, demo.stack.yaw) < -0.15,
		"Reverse flips the body's turning direction under the same steering input")
	_check(demo.stack.wheel_turns != parked_wheels, "Reverse rolls the wheels")

	# Start directly above the wall and drive into it using the ordinary input path.
	demo.truck.restore()
	demo.truck.position = demo.project(Vector2(-15, -42))
	demo.truck.set_yaw(demo.truck.yaw_for(Vector2(-1, 0.5)))
	_send_key(KEY_W, true)
	for tick in 48:
		await physics_frame
	_send_key(KEY_W, false)
	_check(demo.collision_count > 0, "Wall blocks the truck via a Godot collision")

	_send_key(KEY_R, true)
	_send_key(KEY_R, false)
	await physics_frame
	_check(demo.truck.position == original_position and demo.stop_index == 0
		and demo.stack.front_wheel_angles == Vector2.ZERO and demo.stack.wheel_turns == Vector4.ZERO,
		"R resets the demo and centers the wheels")
	_send_key(KEY_TAB, true)
	_send_key(KEY_TAB, false)
	_check(demo.show_guides, "Tab opens the projection and anchor guides")
	_send_key(KEY_TAB, true)
	_send_key(KEY_TAB, false)

	_send_key(KEY_SPACE, true)
	_send_key(KEY_SPACE, false)
	var photo_dir := _photo_directory()
	for tick in 600:
		await physics_frame
		if tick == 148 and not photo_dir.is_empty():
			await _snapshot(photo_dir.path_join("behind.png"))
		if tick == 380 and not photo_dir.is_empty():
			await _snapshot(photo_dir.path_join("ahead.png"))
	_check(demo.stop_index == demo.STOPS.size() and not demo.auto_drive, "Space completes the three-stop route")
	_check(demo.crossing_behind and demo.crossing_ahead, "NB3 walker traverses both sides of the wall")
	_check(demo.tail_emissions > 10 and demo.total_effects >= demo.tail_emissions + 3, "Dust and all delivery bursts play")
	_check(demo.effect_nodes.get_child_count() == 0, "Finished effects are freed")

	_send_key(KEY_F, true)
	_send_key(KEY_F, false)
	_check(not demo.smoke_enabled, "F toggles effects")
	print("Demo verification: %d failure(s)" % failures.size())
	quit(1 if not failures.is_empty() else 0)


func _send_key(key: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _check(passed: bool, label: String) -> void:
	print(("PASS " if passed else "FAIL ") + label)
	if not passed:
		failures.append(label)


func _photo_directory() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--photos="):
			return arg.trim_prefix("--photos=")
	return ""


func _snapshot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_check(image != null and image.save_png(path) == OK, "Rendered snapshot " + path.get_file())
