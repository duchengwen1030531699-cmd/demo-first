class_name WindField
extends RefCounted

# Direct port of SpriteCook's official Godot 4 wind field singleton (`wind.gd`):
#   https://www.spritecook.ai/blog/pixel-art-trees-wind-animation
# Produces traveling gusts punctuated by calm lulls, a broader soft breeze aura,
# and a coherent traveling wave phase so leaf clumps ripple across the forest.

const LOOP := 20.0             # Gust pattern repeats every 20 seconds
const WAVE_PERIOD := 1.54      # Seconds for a leaf clump to complete its loop
const WAVE_LENGTH := 69.0      # Pixels between wave crests along the wind vector

# [time_entered, speed_px/s, y_center, y_spread, x_spread, strength]
var gusts := [
	[1.5, 60.0, 95.0, 45.0, 30.0, 0.6],
	[6.0, 55.0, 150.0, 60.0, 34.0, 0.75],
	[7.3, 55.0, 145.0, 65.0, 30.0, 0.9],
	[8.5, 50.0, 50.0, 55.0, 30.0, 0.55],
]

var time := 0.0


func step(delta: float) -> void:
	time += delta


func along(p: Vector2) -> float:
	return p.x + 0.25 * p.y


func _field(p: Vector2, spread: float) -> float:
	# Wrap Y every 240 px so gusts sweep cleanly across the expanded 1664x920 map
	# while preserving SpriteCook's exact Gaussian gust bands.
	var py := fposmod(p.y, 240.0)
	var ap := along(p)
	var total := 0.0
	for g in gusts:
		var path: float = float(g[1]) * LOOP
		var d := fposmod(ap - float(g[1]) * (time - float(g[0])) + path * 0.5, path) - path * 0.5
		var x_w := float(g[4]) * spread
		var a: float = float(g[5]) * exp(-pow(d / x_w, 2.0))
		var y_spread := float(g[3])
		if y_spread > 0.0:
			var y_w := y_spread * (1.6 if spread > 1.0 else 1.0)
			a *= exp(-pow((py - float(g[2])) / y_w, 2.0))
		total += a
	return total


func gust(p: Vector2) -> float:
	return _field(p, 1.0)


func breeze(p: Vector2) -> float:
	return minf(1.6 * _field(p, 2.2), 1.0)


func wave_phase(p: Vector2) -> float:
	return TAU * (time / WAVE_PERIOD - along(p) / WAVE_LENGTH)
