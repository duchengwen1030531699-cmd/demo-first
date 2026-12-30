extends SceneTree

const Battle = preload("res://scripts/tank_battle.gd")
const Tank = preload("res://scripts/tank_chassis.gd")

const STEP := 1.0 / 60.0
const CAPTURE_FRAMES := [0, 3, 6, 12, 18, 23, 34, 49]

var scene: Battle
var failures: Array[String] = []
var landing_cues := 0


func _initialize() -> void:
	call_deferred("_verify")


func _verify() -> void:
	change_scene_to_file("res://tank_battle.tscn")
	await scene_changed
	scene = current_scene as Battle
	scene.set_physics_process(false)
	scene.feedback.cue_played.connect(_record_cue)
	await physics_frame

	var angles := [0.0, 0.91, PI * 0.5]
	for yaw: float in angles:
		var right := Vector2.RIGHT.rotated(yaw)
		var forward := Vector2.UP.rotated(yaw)
		for face in [Tank.ImpactFace.LEFT, Tank.ImpactFace.RIGHT, Tank.ImpactFace.FRONT, Tank.ImpactFace.REAR]:
			var incoming := right
			var note := "left"
			if face == Tank.ImpactFace.RIGHT:
				incoming = -right
				note = "right"
			elif face == Tank.ImpactFace.FRONT:
				incoming = -forward
				note = "front"
			elif face == Tank.ImpactFace.REAR:
				incoming = forward
				note = "rear"
			var capture := is_equal_approx(yaw, 0.91) and (note == "left" or note == "front")
			await _check_pose(yaw, incoming, face, note, capture)
		await _check_pose(yaw, (-forward + right * 0.55).normalized(), Tank.ImpactFace.FRONT, "oblique front", false)

	var tank := scene.tank
	scene._reset_range()
	tank.hull.yaw = 0.0
	var cues_before := landing_cues
	tank.react_to_hit(tank.hit_center() - Vector2.RIGHT * Tank.HIT_RADIUS, Vector2.RIGHT)
	tank.step_visuals(0.08)
	_check(tank.hull.roll_angle > 0.0, "The tread is airborne before the reset")
	scene._reset_range()
	tank.step_visuals(0.5)
	_check(landing_cues == cues_before and scene.feedback.camera_offset() == Vector2.ZERO,
		"Resetting mid-lift cancels the pending touchdown")

	print("Directional contact verification: %d failure(s)" % failures.size())
	quit(1 if not failures.is_empty() else 0)


func _check_pose(yaw: float, incoming: Vector2, face: Tank.ImpactFace, label: String, capture: bool) -> void:
	scene._reset_range()
	await process_frame
	var tank := scene.tank
	tank.hull.yaw = yaw
	tank.set_gun_heading(_project(Vector2.UP.rotated(yaw)).normalized())
	var root_pose := tank.transform
	var collider := tank.footprint.transform
	var direction := _project(incoming).normalized()
	var side_hit := face == Tank.ImpactFace.LEFT or face == Tank.ImpactFace.RIGHT
	_check(tank.classify_impact(direction) == face, "%s classified at hull yaw %.2f" % [label, yaw])

	if capture:
		await _snapshot("%s-00.png" % label)
	tank.react_to_hit(tank.hit_center() - direction * Tank.HIT_RADIUS, direction)
	var rise := 0.0
	var ground_error := 0.0
	var landed_and_rocked := false
	var saw_airborne := false
	var motion := 0.0
	var cues_before := landing_cues
	var airborne_was_quiet := true
	var shake_on_landing := false
	var shake_rebounded := false
	var dust_on_ground := false
	var expected_tread := tank.position - _project(incoming * tank.hull.contact_half_width)
	for tick in range(1, 56):
		tank.step_visuals(STEP)
		scene.feedback.step(STEP)
		var camera_dip := scene.feedback.camera_offset()
		var view := scene.camera_base
		view.origin += camera_dip
		root.canvas_transform = view
		shake_on_landing = shake_on_landing or camera_dip == Vector2.DOWN
		shake_rebounded = shake_rebounded or camera_dip == Vector2.UP
		var dust := scene.effect_nodes.get_node_or_null("TreadDust") as AnimatedSprite2D
		var stack := tank.hull
		if stack.roll_angle > 0.0:
			saw_airborne = true
			airborne_was_quiet = (airborne_was_quiet and landing_cues == cues_before
				and dust == null and camera_dip == Vector2.ZERO)
			var struck_track := _project(stack.roll_side * stack.contact_half_width)
			var opposite := -struck_track
			var near_delta := stack.project_mount_point(struck_track, 0.0) - struck_track
			var far_delta := stack.project_mount_point(opposite, 0.0) - opposite
			rise = maxf(rise, -near_delta.y)
			ground_error = maxf(ground_error, far_delta.length())
		elif saw_airborne and tank.body_visual.position.length() > 0.08:
			landed_and_rocked = true
		if (dust != null and stack.roll_angle == 0.0
				and dust.position.distance_to(expected_tread) < 1.0
				and dust.sprite_frames.get_frame_count(&"poof") == 27):
			dust_on_ground = true
		motion = maxf(motion, tank.body_visual.position.length())
		if capture and tick in CAPTURE_FRAMES:
			await _snapshot("%s-%02d.png" % [label, CAPTURE_FRAMES.find(tick)])
	if side_hit:
		_check(rise > 2.5 and rise < 6.0 and ground_error < 0.01 and landed_and_rocked,
			"%s lifts one tread, lands on it, then rebounds while the other stays grounded" % label)
		_check(airborne_was_quiet and landing_cues == cues_before + 1 and dust_on_ground
			and shake_on_landing and shake_rebounded, "%s produces one ground puff, thud and short dip at touchdown" % label)
	else:
		_check(not saw_airborne and is_zero_approx(rise) and motion > 0.8, "%s shakes without lifting either tread" % label)
		_check(landing_cues == cues_before and not dust_on_ground and not shake_on_landing and not shake_rebounded
			and scene.effect_nodes.get_node_or_null("TreadDust") == null, "%s produces no touchdown effects" % label)
	_check(tank.transform == root_pose and tank.footprint.transform == collider
		and tank.hull.roll_angle == 0.0 and tank.body_visual.position.length() < 0.10
		and scene.feedback.camera_offset() == Vector2.ZERO,
		"%s settles without changing the collision transform" % label)


func _record_cue(cue: StringName) -> void:
	if cue == &"tread_land":
		landing_cues += 1


func _project(flat: Vector2) -> Vector2:
	return Vector2(flat.x, flat.y * Tank.SQUASH)


func _check(passed: bool, label: String) -> void:
	print(("PASS " if passed else "FAIL ") + label)
	if not passed:
		failures.append(label)


func _snapshot(file_name: String) -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--photos="):
			await RenderingServer.frame_post_draw
			var photo := root.get_texture().get_image()
			_check(photo != null and photo.save_png(arg.trim_prefix("--photos=").path_join(file_name)) == OK,
				"Rendered " + file_name)
			return
