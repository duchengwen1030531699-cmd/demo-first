class_name SplineWind
extends RefCounted

# Direct GDScript port of Pixel Play (`pixel-play.js`) non-repeating wind engine.
# Uses two coprime-period cubic Hermite splines (`4.8s` + `7.3s * 0.93`) with
# hierarchical branch depth lag (`0.055s` per level) so wind swells breathe
# naturally without mechanical sin() loops.

const PRIMARY_LEN := 4.8
const PRIMARY_KEYS := [
	[0.0, 0.0],
	[0.9, 0.85],
	[1.6, 1.0],
	[2.3, 0.55],
	[2.8, -0.25],
	[3.3, 0.15],
	[3.8, 0.35],
	[4.3, 0.05],
]

const SECONDARY_LEN := 7.3
const SECONDARY_KEYS := [
	[0.0, 0.0],
	[1.8, 0.45],
	[3.4, -0.20],
	[5.2, 0.30],
	[6.4, -0.10],
]

const DEPTH_LAG := 0.055
const SECONDARY_WEIGHT := 0.35
const SECONDARY_SPEED := 0.93
const LEAN_FLOOR := 0.55

var time := 0.0
var wind_speed := 0.62
var wind_dir := 1.0
var gust_mix := 0.55


func step(delta: float) -> void:
	time += delta


func sample_spline(keys: Array, period: float, t: float) -> float:
	var n := keys.size()
	var x := fposmod(t, period)
	var idx := 0
	for i in n:
		if float(keys[i][0]) <= x:
			idx = i
	var k0 := _key_at(keys, period, idx)
	var k1 := _key_at(keys, period, idx + 1)
	var km1 := _key_at(keys, period, idx - 1)
	var k2 := _key_at(keys, period, idx + 2)
	var span := maxf(k1.x - k0.x, 0.0001)
	var m0 := (k1.y - km1.y) / maxf(k1.x - km1.x, 0.0001) * span
	var m1 := (k2.y - k0.y) / maxf(k2.x - k0.x, 0.0001) * span
	var u := (x - k0.x) / span
	var u2 := u * u
	var u3 := u2 * u
	return (2.0 * u3 - 3.0 * u2 + 1.0) * k0.y + (u3 - 2.0 * u2 + u) * m0 + (-2.0 * u3 + 3.0 * u2) * k1.y + (u3 - u2) * m1


func _key_at(keys: Array, period: float, i: int) -> Vector2:
	var n := keys.size()
	var wrap := int(floor(float(i) / float(n)))
	var j := posmod(i, n)
	return Vector2(float(keys[j][0]) + float(wrap) * period, float(keys[j][1]))


func spatial_time(world_pos: Vector2) -> float:
	return time - (world_pos.x * 0.008 + world_pos.y * 0.003)


func bone_wave(t_local: float, depth: int) -> float:
	var p := t_local - float(depth) * DEPTH_LAG
	return (0.55 + 0.6 * gust_mix) * sample_spline(PRIMARY_KEYS, PRIMARY_LEN, p) \
		+ SECONDARY_WEIGHT * sample_spline(SECONDARY_KEYS, SECONDARY_LEN, p * SECONDARY_SPEED)


func canopy_lean(t_local: float) -> float:
	return wind_dir * wind_speed * (LEAN_FLOOR + (1.0 - LEAN_FLOOR) * sample_spline(PRIMARY_KEYS, PRIMARY_LEN, t_local))


func gust_at(world_pos: Vector2) -> float:
	return clampf(sample_spline(PRIMARY_KEYS, PRIMARY_LEN, spatial_time(world_pos)) * wind_speed, 0.0, 1.0)
