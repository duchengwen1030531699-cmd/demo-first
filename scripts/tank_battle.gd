extends "res://scripts/tank_range.gd"

const Enemy = preload("res://scripts/enemy_tank.gd")

const PLAYER_HEALTH := 5

enum Phase { READY, ACTIVE, VICTORY, DEFEAT }

var enemies: Array[Enemy] = []
var phase := Phase.READY
var player_health := PLAYER_HEALTH
var enemy_shots := 0
var damage_flash := 0.0
var lost_cells := PackedFloat32Array()


func _setup_opponents() -> void:
	tank.collision_mask = 1 | 4
	_add_enemy([
		Vector2(-58, -29), Vector2(-39, -43), Vector2(-28, -26), Vector2(-51, -12),
	], 2, 20.0, 1.6)
	_add_enemy([
		Vector2(-2, -44), Vector2(22, -44), Vector2(24, -28), Vector2(2, -26),
	], 2, 22.0, 2.8)
	_add_enemy([
		Vector2(49, -29), Vector2(60, -12), Vector2(46, 9), Vector2(35, -7),
	], 3, 19.0, 4.1)


func _add_enemy(waypoints: Array[Vector2], health: int, speed: float, opening_delay: float) -> void:
	var enemy := Enemy.new()
	enemy.name = "Enemy%d" % (enemies.size() + 1)
	enemy.hostile = true
	enemy.collision_layer = 4
	enemy.collision_mask = 2 | 4
	enemy.capacity = health
	enemy.speed = speed
	enemy.first_shot_delay = opening_delay
	enemy.shot_interval = maxf(RELOAD_TIME, 3.7 + enemies.size() * 0.37)
	for point in waypoints:
		enemy.patrol.append(_project(point))
	yard.add_child(enemy)
	enemy.fired.connect(_on_enemy_fire)
	enemy.tread_landed.connect(_on_tread_landed)
	enemy.water_rippled.connect(_on_water_rippled)
	water_zone.register_tank(enemy)
	enemies.append(enemy)


func _reset_objectives() -> void:
	phase = Phase.READY
	player_health = PLAYER_HEALTH
	enemy_shots = 0
	damage_flash = 0.0
	lost_cells.resize(PLAYER_HEALTH)
	lost_cells.fill(0.0)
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
	return phase == Phase.ACTIVE


func _advance_match(delta: float) -> void:
	damage_flash = maxf(0.0, damage_flash - delta)
	for cell in lost_cells.size():
		lost_cells[cell] = maxf(0.0, lost_cells[cell] - delta)
	if phase != Phase.ACTIVE:
		for enemy in enemies:
			enemy.step_visuals(delta)
		return
	for enemy in enemies:
		enemy.apply_terrain(terrain.sample_tank(_world_at(enemy.position), enemy.hull.yaw), delta)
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
	_resolve_shot(origin, heading, visible_muzzle if origin == muzzle else origin, true)


func _resolve_shot(origin: Vector2, direction: Vector2, flight_start: Vector2,
		hostile: bool = false) -> void:
	if phase != Phase.ACTIVE:
		return
	var endpoint := origin + direction * SHOT_REACH
	if hostile:
		var player_hit := _sweep_hit(origin, endpoint, tank.hit_center(), Tank.HIT_RADIUS)
		if player_hit >= 0.0:
			var point := origin.lerp(endpoint, player_hit)
			_damage_player(point, direction, _play_shell(flight_start, point))
		else:
			_play_shell(flight_start, _miss_endpoint(origin, direction))
		return

	var nearest := 2.0
	var victim: Enemy
	for enemy in enemies:
		if enemy.wrecked:
			continue
		var fraction := _sweep_hit(origin, endpoint, enemy.hit_center(), Tank.HIT_RADIUS)
		if fraction >= 0.0 and fraction < nearest:
			nearest = fraction
			victim = enemy
	if victim != null:
		var point := origin.lerp(endpoint, nearest)
		_damage_enemy(victim, point, direction, _play_shell(flight_start, point))
	else:
		_play_shell(flight_start, _miss_endpoint(origin, direction))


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
	tank.velocity = Vector2.ZERO
	reload_left = 0.0
	reload_mechanism_pending = false
	for enemy in enemies:
		enemy.velocity = Vector2.ZERO
		enemy.windup_left = 0.0


func _mode_caption() -> String:
	return "Tank skirmish"


func _draw_score() -> void:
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


func _draw_controls() -> void:
	hud.draw_rect(Rect2(0, 216, 384, 24), INK)
	hud.draw_line(Vector2(0, 215), Vector2(384, 215), Color("#3a5056"))
	_key_label(12, "WASD", "Drive")
	_key_label(106, "LMB", "Fire")
	_key_label(201, "F", "Restart")
	_key_label(291, "F2", "Range")


func _draw_result() -> void:
	if damage_flash > 0.0:
		var shade := Color(CARMINE, damage_flash / 0.28 * 0.56)
		hud.draw_rect(Rect2(0, 38, 384, 177), shade, false, 2.0)
	for enemy in enemies:
		if enemy.wrecked:
			continue
		var point := (enemy.position + feedback.camera_offset() + Vector2(-10, -24)).round()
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
	hud.draw_rect(Rect2(113, 177, 158, 33), INK)
	hud.draw_rect(Rect2(113, 177, 158, 33), accent, false, 1.0)
	hud.draw_string(font, Vector2(113, 191), title, HORIZONTAL_ALIGNMENT_CENTER, 158, 12, PAPER)
	hud.draw_string(font, Vector2(113, 203), hint, HORIZONTAL_ALIGNMENT_CENTER, 158, 9, accent)
