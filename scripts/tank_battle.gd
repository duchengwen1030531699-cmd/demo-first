extends "res://scripts/tank_range.gd"

const Enemy = preload("res://scripts/enemy_tank.gd")
const TruckActor = preload("res://scripts/truck_actor.gd")
const WalkerActor = preload("res://scripts/walker_actor.gd")

const PLAYER_HEALTH := 5
const TRUCK_START := Vector2(-64.0, 62.0)
const WALKER_START := Vector2(18.0, 44.0)
const VIEWPORT_CENTER := Vector2(192.0, 108.0)
const CAMERA_LOOKAHEAD_MAX := Vector2(82.0, 48.0)
const CAMERA_LOOKAHEAD_DEADZONE := 0.08
const CAMERA_LOOKAHEAD_SPEED := 7.5
const CAMERA_SWITCH_SPEED := 12.0

enum Phase { READY, ACTIVE, VICTORY, DEFEAT }

var exploration_mode := true
var enemies: Array[Enemy] = []
var truck: TruckActor
var walker: WalkerActor
var actors: Array[Node2D] = []
var active_index := 0
var phase := Phase.READY
var player_health := PLAYER_HEALTH
var enemy_shots := 0
var damage_flash := 0.0
var lost_cells := PackedFloat32Array()
var _last_shooter_z := Tank.SHOT_HEIGHT
var _camera_focus := Vector2.ZERO
var _camera_lookahead := Vector2.ZERO
var _camera_switching := false


func _ready() -> void:
	exploration_mode = not OS.get_cmdline_user_args().has("--tank-battle")
	super._ready()


func _setup_opponents() -> void:
	tank.collision_mask = (1 | 2 | 4) if exploration_mode else (1 | 4)
	if exploration_mode:
		enemies.clear()
		_setup_exploration_actors()
		return
	_add_enemy([
		Vector2(-70, -33), Vector2(-51, -47), Vector2(-40, -30), Vector2(-63, -16),
	], 2, 20.0, 1.6)
	_add_enemy([
		Vector2(0, -54), Vector2(24, -54), Vector2(26, -38), Vector2(4, -36),
	], 2, 22.0, 2.8)
	_add_enemy([
		Vector2(66, -34), Vector2(78, -17), Vector2(64, 4), Vector2(52, -12),
	], 3, 19.0, 4.1)


func _add_enemy(waypoints: Array[Vector2], health: int, speed: float, opening_delay: float) -> void:
	var enemy := Enemy.new()
	enemy.name = "Enemy%d" % (enemies.size() + 1)
	enemy.hostile = true
	enemy.collision_layer = 4
	enemy.collision_mask = 1 | 2 | 4
	enemy.capacity = health
	enemy.speed = speed
	enemy.first_shot_delay = opening_delay
	enemy.shot_interval = maxf(RELOAD_TIME, 3.7 + enemies.size() * 0.37)
	for point in waypoints:
		enemy.patrol.append(_project(point))
	yard.add_child(enemy)
	enemy.fired.connect(_on_enemy_fire)
	enemy.tread_landed.connect(_on_tread_landed)
	enemy.water_rippled.connect(_on_water_rippled.bind(enemy))
	enemy.surface_fx_emitted.connect(_on_surface_fx)
	water_zone.register_tank(enemy)
	if day_night != null:
		day_night.register_headlight(enemy, 39.2, 1.38, Color("#ffd59e"), 11.1, 10.8)
	enemies.append(enemy)


func _setup_exploration_actors() -> void:
	truck = TruckActor.new()
	truck.name = "DeliveryTruck"
	yard.add_child(truck)
	truck.collision_mask = 1 | 2
	truck.water_rippled.connect(_on_water_rippled.bind(truck))
	truck.surface_fx_emitted.connect(_on_surface_fx)
	water_zone.register_truck(truck)
	if day_night != null:
		day_night.register_headlight(truck, 33.2, 1.48, Color("#ffebc2"), 14.7, 9.3)

	walker = WalkerActor.new()
	walker.name = "NB3Walker"
	yard.add_child(walker)
	walker.collision_mask = 1 | 2
	walker.water_rippled.connect(_on_water_rippled.bind(walker))
	walker.surface_fx_emitted.connect(_on_surface_fx)
	water_zone.register_walker(walker)

	actors = [tank, truck, walker]
	active_index = 0


func _unhandled_input(event: InputEvent) -> void:
	if exploration_mode and event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1:
				_select_actor(0)
				return
			KEY_2:
				_select_actor(1)
				return
			KEY_3:
				_select_actor(2)
				return
			KEY_Q:
				_select_actor((active_index + 1) % maxi(1, actors.size()))
				return
	super._unhandled_input(event)


func _select_actor(idx: int) -> void:
	if actors.is_empty():
		return
	var next_index := clampi(idx, 0, actors.size() - 1)
	if next_index != active_index:
		active_index = next_index
		_camera_switching = true


func _active_actor() -> Node2D:
	if exploration_mode and not actors.is_empty():
		return actors[active_index]
	return tank


func _step_audio(delta: float) -> void:
	if not exploration_mode or active_index == 0:
		feedback.step_engine(delta, tank.engine_load(), not tank.wrecked)
	elif active_index == 1 and truck != null:
		feedback.step_engine(delta, truck.velocity.length() / TruckActor.BASE_SPEED * 0.72, true)
	else:
		# Quiet foot travel when controlling the NB3 walker.
		feedback.step_engine(delta, 0.0, false)


func _view_field() -> Rect2:
	if exploration_mode:
		return Rect2(0, 0, 384, 216)
	return super._view_field()


func _camera_deadzone() -> Rect2:
	if exploration_mode:
		return Rect2(132, 70, 120, 76)
	return super._camera_deadzone()


func _should_sync_cursor_aim() -> bool:
	return exploration_mode


func _step_camera(delta: float) -> void:
	if not exploration_mode:
		super._step_camera(delta)
		return
	var actor := _active_actor()
	if _camera_switching:
		_camera_focus = _camera_focus.lerp(actor.position, clampf(delta * CAMERA_SWITCH_SPEED, 0.0, 1.0))
		if _camera_focus.distance_squared_to(actor.position) < 0.25:
			_camera_focus = actor.position
			_camera_switching = false
	else:
		_camera_focus = actor.position

	var target_lookahead := Vector2.ZERO
	if has_cursor:
		var raw := Vector2(
			(cursor_screen.x - VIEWPORT_CENTER.x) / VIEWPORT_CENTER.x,
			(cursor_screen.y - VIEWPORT_CENTER.y) / VIEWPORT_CENTER.y
		)
		var r := clampf(raw.length(), 0.0, 1.0)
		if r > CAMERA_LOOKAHEAD_DEADZONE:
			var t := clampf((r - CAMERA_LOOKAHEAD_DEADZONE) / (1.0 - CAMERA_LOOKAHEAD_DEADZONE), 0.0, 1.0)
			var dir := raw / r
			target_lookahead = Vector2(dir.x * CAMERA_LOOKAHEAD_MAX.x, dir.y * CAMERA_LOOKAHEAD_MAX.y) * t
	_camera_lookahead = _camera_lookahead.lerp(target_lookahead, clampf(delta * CAMERA_LOOKAHEAD_SPEED, 0.0, 1.0))
	if _camera_lookahead.length_squared() < 0.04 and target_lookahead == Vector2.ZERO:
		_camera_lookahead = Vector2.ZERO

	camera_pan = _clamp_camera_pan(_camera_focus - VIEWPORT_CENTER + _camera_lookahead)


func _drive(delta: float) -> void:
	var actor := _active_actor()
	if actor == truck:
		var controls := TruckActor.drive_input()
		truck.drive(controls.y, controls.x, TruckActor.BASE_SPEED, delta, _constrain_to_yard)
		return
	if actor == walker:
		var movement := Input.get_vector(&"drive_left", &"drive_right", &"drive_up", &"drive_down")
		var sprint := Input.is_key_pressed(KEY_SHIFT)
		walker.drive(movement, WalkerActor.RUN_SPEED if sprint else WalkerActor.BASE_SPEED, delta, sprint)
		walker.position = _constrain_to_yard(walker.position)
	else:
		super._drive(delta)


func _reset_objectives() -> void:
	phase = Phase.ACTIVE if exploration_mode else Phase.READY
	player_health = PLAYER_HEALTH
	enemy_shots = 0
	damage_flash = 0.0
	lost_cells.resize(PLAYER_HEALTH)
	lost_cells.fill(0.0)
	if exploration_mode or enemies.is_empty():
		active_index = 0
		if truck != null:
			truck.position = _project(TRUCK_START)
			truck.restore()
			truck.set_yaw(truck.yaw_for(Vector2(1.0, -0.5)))
			truck.reset_physics_interpolation()
		if walker != null:
			walker.position = _project(WALKER_START)
			walker.restore()
			walker.reset_physics_interpolation()
		if exploration_mode:
			_camera_focus = _active_actor().position
			_camera_lookahead = Vector2.ZERO
			_camera_switching = false
			camera_pan = _clamp_camera_pan(_camera_focus - VIEWPORT_CENTER)
			_prev_camera_pan = camera_pan
			var view := camera_base
			view.origin += -camera_pan
			get_viewport().canvas_transform = view
		aim = tank.position + Vector2(60, -20)
		return
	for enemy in enemies:
		enemy.reset_patrol()
		enemy.set_gun_heading(enemy.gun_pivot().direction_to(tank.hit_center()))
	aim = enemies[0].hit_center()


func _begin_round() -> void:
	if phase == Phase.READY:
		phase = Phase.ACTIVE


func _open_secondary_scene() -> void:
	get_tree().change_scene_to_file("res://tank_range.tscn")


func _can_drive() -> bool:
	return phase == Phase.ACTIVE


func _can_fire() -> bool:
	if exploration_mode:
		return phase == Phase.ACTIVE and active_index == 0
	return phase == Phase.ACTIVE


func _advance_match(delta: float) -> void:
	damage_flash = maxf(0.0, damage_flash - delta)
	for cell in lost_cells.size():
		lost_cells[cell] = maxf(0.0, lost_cells[cell] - delta)
	if exploration_mode:
		# Gently coast inactive vehicles/actors to rest & keep their terrain synced.
		for actor in actors:
			if actor == tank:
				if active_index != 0:
					tank.drive_tracks(0.0, 0.0, delta, _constrain_to_yard)
				continue
			if actor != _active_actor():
				if actor == truck:
					truck.drive(0.0, 0.0, TruckActor.BASE_SPEED, delta, _constrain_to_yard)
				else:
					walker.drive(Vector2.ZERO, 0.0, delta)
			var world_pos := _world_at(actor.position)
			if actor == truck:
				truck.apply_terrain(terrain.sample_tank(world_pos, truck.stack.yaw, TruckActor.TERRAIN_CONTACT), delta)
			else:
				walker.apply_terrain(terrain.sample_tank(world_pos, 0.0), delta)
			actor.call("step_visuals", delta)
		return
	if phase != Phase.ACTIVE:
		for enemy in enemies:
			enemy.step_visuals(delta)
		return
	for enemy in enemies:
		enemy.apply_terrain(terrain.sample_tank(_world_at(enemy.position), enemy.hull.yaw, Tank.TERRAIN_CONTACT), delta)
		enemy.step_ai(delta, tank.hit_center())
		if phase != Phase.ACTIVE:
			break


func _on_enemy_fire(shooter: Enemy, heading: Vector2) -> void:
	if phase != Phase.ACTIVE:
		return
	var muzzle := shooter.muzzle()
	var visible_muzzle := shooter.visual_muzzle()
	var pivot := shooter.gun_pivot()
	var origin := pivot if (tank.hit_center() - pivot).dot(heading) < pivot.distance_to(muzzle) else muzzle
	_play_muzzle(visible_muzzle, heading, 0.40)
	feedback.play_cue(&"cannon", -13.0, 0.96)
	enemy_shots += 1
	_last_shooter_z = shooter.terrain_elevation + Tank.SHOT_HEIGHT
	_resolve_shot(origin, heading, visible_muzzle if origin == muzzle else origin, true)


func _resolve_shot(origin: Vector2, direction: Vector2, flight_start: Vector2,
		hostile: bool = false) -> void:
	if phase != Phase.ACTIVE:
		return
	var endpoint := origin + direction * SHOT_REACH
	var origin_world := _world_at(origin)
	var end_world := _world_at(endpoint)
	if hostile:
		var shooter_z := _last_shooter_z
		var player_hit := _sweep_hit(origin, endpoint, tank.hit_center(), Tank.HIT_RADIUS)
		var target_z := tank.terrain_elevation + Tank.SHOT_HEIGHT
		var cover := terrain.raycast_cover(origin_world, shooter_z,
			_world_at(origin.lerp(endpoint, player_hit)) if player_hit >= 0.0 else end_world, target_z)
		if bool(cover["hit"]) and (player_hit < 0.0 or float(cover["fraction"]) < 1.0):
			var block_screen := _project(cover["world_pos"]) - Vector2(0.0, float(cover["height"]) * 0.55)
			_play_cover_hit(block_screen, direction, cover["kind"], _play_shell(flight_start, block_screen))
			return
		if player_hit >= 0.0:
			var point := origin.lerp(endpoint, player_hit)
			_damage_player(point, direction, _play_shell(flight_start, point))
		else:
			_play_shell(flight_start, _miss_endpoint(origin, direction))
		return

	var p_shooter_z := tank.terrain_elevation + Tank.SHOT_HEIGHT
	var nearest := 2.0
	var victim: Enemy
	for enemy in enemies:
		if enemy.wrecked:
			continue
		var fraction := _sweep_hit(origin, endpoint, enemy.hit_center(), Tank.HIT_RADIUS)
		if fraction >= 0.0 and fraction < nearest:
			nearest = fraction
			victim = enemy

	var hit_point := origin.lerp(endpoint, nearest) if victim != null else endpoint
	var end_z := victim.terrain_elevation + Tank.SHOT_HEIGHT if victim != null else p_shooter_z
	var p_cover := terrain.raycast_cover(origin_world, p_shooter_z, _world_at(hit_point), end_z)
	if bool(p_cover["hit"]):
		var block_screen := _project(p_cover["world_pos"]) - Vector2(0.0, float(p_cover["height"]) * 0.55)
		_play_cover_hit(block_screen, direction, p_cover["kind"], _play_shell(flight_start, block_screen))
		return

	if victim != null:
		_damage_enemy(victim, hit_point, direction, _play_shell(flight_start, hit_point))
	else:
		_play_shell(flight_start, _miss_endpoint(origin, direction))


func _minimap_enemies() -> Array[Vector2]:
	var pts: Array[Vector2] = []
	for enemy in enemies:
		if not enemy.wrecked:
			pts.append(_world_at(enemy.position))
	return pts


func _active_tanks() -> Array:
	var list: Array = []
	if tank != null:
		list.append(tank)
	if truck != null:
		list.append(truck)
	if walker != null:
		list.append(walker)
	for enemy in enemies:
		if not enemy.wrecked:
			list.append(enemy)
	return list


func _minimap_allies() -> Array[Vector2]:
	var pts: Array[Vector2] = []
	if not exploration_mode:
		return pts
	var current := _active_actor()
	for actor in actors:
		if actor != current:
			pts.append(_world_at(actor.position))
	return pts


func _damage_player(point: Vector2, direction: Vector2, delay: float) -> void:
	player_health -= 1
	damage_flash = 0.28
	lost_cells[player_health] = 0.58
	tank.react_to_hit(point, direction, delay)
	tank.update_damage_skin(player_health, PLAYER_HEALTH)
	feedback.register_hit(point, true, player_health == 0, delay)
	_play_armor_hit(point, tank.hit_center(), direction, player_health == 0, delay)
	if player_health == 0:
		tank.wreck()
		_finish(Phase.DEFEAT)


func _damage_enemy(enemy: Enemy, point: Vector2, direction: Vector2, delay: float) -> void:
	hits += 1
	enemy.take_hit(point, direction, delay)
	feedback.register_hit(point, false, enemy.wrecked, delay)
	_play_armor_hit(point, enemy.hit_center(), direction, enemy.wrecked, delay)
	if enemy.wrecked:
		cleared += 1
		if cleared == enemies.size():
			_finish(Phase.VICTORY)


func _finish(result: Phase) -> void:
	phase = result
	tank.stop_drive()
	reload_left = 0.0
	reload_mechanism_pending = false
	for enemy in enemies:
		enemy.velocity = Vector2.ZERO
		enemy.windup_left = 0.0


func _mode_caption() -> String:
	return "Free exploration" if exploration_mode else "Tank skirmish"


func _draw_status() -> void:
	if exploration_mode:
		if active_index == 0 and reload_left > 0.0:
			var fill := 122.0 * (1.0 - reload_left / RELOAD_TIME)
			hud.draw_rect(Rect2(138, 30, 122, 2), Color("#34494e"))
			hud.draw_rect(Rect2(138, 30, fill, 2), AMBER)
		return
	super._draw_status()


func _draw_score() -> void:
	if exploration_mode:
		var actor := _active_actor()
		var wp := _world_at(actor.position)
		var elev: float = float(actor.get("terrain_elevation"))
		var spd: int = roundi((actor as CharacterBody2D).velocity.length())
		hud.draw_string(font, Vector2(228, 15), "POS  %d, %d" % [roundi(wp.x), roundi(wp.y)],
			HORIZONTAL_ALIGNMENT_RIGHT, 143, 9, TEAL)
		hud.draw_string(font, Vector2(228, 29), "ELEV %+.1f   SPD %d" % [elev, spd],
			HORIZONTAL_ALIGNMENT_RIGHT, 143, 9, MUTED)
		# Compact actor switcher pills [1 TANK] [2 CAR] [3 WALK]
		var labels := ["1 TANK", "2 CAR", "3 WALK"]
		for i in labels.size():
			var x := 142 + i * 42
			var selected := i == active_index
			hud.draw_rect(Rect2(x, 12, 38, 14), Color("#2b454b") if selected else Color("#18272e"))
			hud.draw_rect(Rect2(x, 12, 38, 14), AMBER if selected else Color("#3a5056"), false, 1.0)
			hud.draw_string(font, Vector2(x, 22), labels[i], HORIZONTAL_ALIGNMENT_CENTER, 38, 8, AMBER if selected else MUTED)
		return
	var recently_hit := damage_flash > 0.0
	var hull_caption := "HULL -1" if recently_hit else "HULL"
	hud.draw_string(font, Vector2(225, 14), hull_caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
		CARMINE if recently_hit else MUTED)
	for cell in PLAYER_HEALTH:
		var color := TEAL if cell < player_health else Color("#33494c")
		if lost_cells[cell] > 0.0:
			color = color.lerp(CARMINE, minf(1.0, lost_cells[cell] * 3.4))
		hud.draw_rect(Rect2(226 + cell * 8, 19, 6, 7), color)
	hud.draw_string(font, Vector2(281, 15), "ENEMIES  %d" % (enemies.size() - cleared),
		HORIZONTAL_ALIGNMENT_RIGHT, 90, 10, CARMINE if phase == Phase.ACTIVE else MUTED)
	hud.draw_string(font, Vector2(281, 29), "HITS  %d / %d" % [hits, shots_fired],
		HORIZONTAL_ALIGNMENT_RIGHT, 90, 9, MUTED)


func _draw_hud() -> void:
	if not exploration_mode:
		super._draw_hud()
		return
	var panel_bg := Color(INK.r, INK.g, INK.b, 0.72)
	var border := Color("#3a5056")
	# Top-left: compact actor switcher pills.
	var labels := ["1 TANK", "2 CAR", "3 WALK"]
	for i in labels.size():
		var x := 6 + i * 41
		var selected := i == active_index
		hud.draw_rect(Rect2(x, 6, 38, 13), Color("#243d44", 0.86) if selected else panel_bg)
		hud.draw_rect(Rect2(x, 6, 38, 13), AMBER if selected else border, false, 1.0)
		hud.draw_string(font, Vector2(x, 15.5), labels[i], HORIZONTAL_ALIGNMENT_CENTER, 38, 8, AMBER if selected else MUTED)
	if active_index == 0 and reload_left > 0.0:
		var fill := 120.0 * (1.0 - reload_left / RELOAD_TIME)
		hud.draw_rect(Rect2(6, 20, 120, 2), Color("#34494e", 0.8))
		hud.draw_rect(Rect2(6, 20, fill, 2), AMBER)
	# Below switcher: surface biome pill.
	_draw_surface_badge(Vector2(6, 24 if (active_index == 0 and reload_left > 0.0) else 22))
	# Top-right: translucent telemetry readout.
	var actor := _active_actor()
	var wp := _world_at(actor.position)
	var elev: float = float(actor.get("terrain_elevation"))
	var spd: int = roundi((actor as CharacterBody2D).velocity.length())
	var run_tag := "  RUN" if (actor == walker and walker.is_running and spd > 28) else ""
	hud.draw_rect(Rect2(250, 6, 128, 22), panel_bg)
	hud.draw_rect(Rect2(250, 6, 128, 22), border, false, 1.0)
	hud.draw_string(font, Vector2(255, 15), "POS %d, %d" % [roundi(wp.x), roundi(wp.y)],
		HORIZONTAL_ALIGNMENT_RIGHT, 118, 8, TEAL)
	hud.draw_string(font, Vector2(255, 24.5), "ELEV %+.1f  SPD %d%s" % [elev, spd, run_tag],
		HORIZONTAL_ALIGNMENT_RIGHT, 118, 8, AMBER if not run_tag.is_empty() else MUTED)
	# Bottom-left: compact single-line translucent key hint.
	var tod := day_night.preset_label() if day_night != null else "DAY"
	hud.draw_rect(Rect2(6, 197, 290, 14), panel_bg)
	hud.draw_rect(Rect2(6, 197, 290, 14), border, false, 1.0)
	var controls := "W/S A/D  1-3 Swap  T:%s  F4 Studio  F Reset" % tod
	if actor == walker:
		controls = "WASD Shift Run  1-3 Swap  T:%s  F4 Studio  F Reset" % tod
	hud.draw_string(font, Vector2(11, 207), controls,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 8, PAPER)
	# Bottom-right: compact translucent minimap.
	_draw_minimap(Rect2(304, 154, 74, 56), 0.72)


func _draw_controls() -> void:
	hud.draw_rect(Rect2(0, 192, 384, 24), INK)
	hud.draw_line(Vector2(0, 191), Vector2(384, 191), Color("#3a5056"))
	_key_label(12, "W/S", "Drive")
	_key_label(80, "A/D", "Turn")
	_key_label(148, "LMB", "Fire")
	_key_label(225, "F", "Restart")
	_key_label(292, "T", day_night.preset_label() if day_night != null else "DAY")
	_key_label(340, "F2", "Range")


func _draw_result() -> void:
	if damage_flash > 0.0:
		var shade := Color(CARMINE, damage_flash / 0.28 * 0.56)
		hud.draw_rect(Rect2(0, 38, 384, 154), shade, false, 2.0)
	for enemy in enemies:
		if enemy.wrecked:
			continue
		var point := (get_viewport().canvas_transform * enemy.position + Vector2(-10, -24)).round()
		hud.draw_rect(Rect2(point - Vector2(1, 1), Vector2(22, 5)), INK)
		for cell in enemy.capacity:
			var segment := 20.0 / enemy.capacity
			var shade := CARMINE if cell < enemy.health else Color("#445155")
			hud.draw_rect(Rect2(point + Vector2(roundf(cell * segment), 0), Vector2(floorf(segment) - 1, 3)), shade)

	match phase:
		Phase.READY:
			_banner("Clear the yard", "SPACE to deploy", TEAL)
		Phase.VICTORY:
			_banner("Yard secured", "F to play again", TEAL)
		Phase.DEFEAT:
			_banner("Tank destroyed", "F to retry", CARMINE)


func _banner(title: String, hint: String, accent: Color) -> void:
	hud.draw_rect(Rect2(113, 153, 158, 33), INK)
	hud.draw_rect(Rect2(113, 153, 158, 33), accent, false, 1.0)
	hud.draw_string(font, Vector2(113, 167), title, HORIZONTAL_ALIGNMENT_CENTER, 158, 12, PAPER)
	hud.draw_string(font, Vector2(113, 179), hint, HORIZONTAL_ALIGNMENT_CENTER, 158, 9, accent)
