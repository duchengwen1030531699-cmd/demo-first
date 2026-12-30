extends "res://scripts/tank_chassis.gd"

signal fired(shooter: CharacterBody2D, heading: Vector2)

const WINDUP_TIME := 0.82

var patrol: PackedVector2Array
var capacity := 2
var health := 2
var speed := 20.0
var first_shot_delay := 2.0
var shot_interval := 3.8
var windup_left := 0.0

var waypoint := 1
var time_to_shot := 0.0
var locked_heading := Vector2.RIGHT


func reset_patrol() -> void:
	position = patrol[0]
	health = capacity
	windup_left = 0.0
	time_to_shot = first_shot_delay
	waypoint = 1
	restore()
	set_hull_yaw(yaw_for(position.direction_to(patrol[waypoint])))
	reset_physics_interpolation()


func step_ai(delta: float, player_center: Vector2) -> void:
	step_visuals(delta)
	if wrecked:
		return
	if windup_left > 0.0:
		drive(Vector2.ZERO, speed, delta)
		set_gun_heading(locked_heading)
		windup_left = maxf(0.0, windup_left - delta)
		if windup_left == 0.0:
			fired.emit(self, locked_heading)
			kick()
			time_to_shot = shot_interval
		return

	var heading := gun_pivot().direction_to(player_center)
	if heading != Vector2.ZERO:
		set_gun_heading(heading)
	if position.distance_to(patrol[waypoint]) < 3.0:
		waypoint = (waypoint + 1) % patrol.size()
	drive(position.direction_to(patrol[waypoint]), speed, delta)
	if last_collision != null:
		waypoint = (waypoint + 1) % patrol.size()

	time_to_shot -= delta
	if time_to_shot <= 0.0 and heading != Vector2.ZERO:
		locked_heading = gun_pivot().direction_to(player_center)
		set_gun_heading(locked_heading)
		windup_left = WINDUP_TIME


func take_hit(point: Vector2, direction: Vector2, delay: float) -> void:
	health -= 1
	update_damage_skin(health, capacity)
	react_to_hit(point, direction, delay)
	if health == 0:
		windup_left = 0.0
		wreck()
