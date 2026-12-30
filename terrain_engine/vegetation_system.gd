class_name VegetationSystem
extends RefCounted

# Reusable data-driven 2D pixel-art vegetation engine.
# Architecture combines:
#   - SpriteCook 3-layer wind stack (Trunk / Inside / Clumps) + WindField gusts
#     (https://www.spritecook.ai/blog/pixel-art-trees-wind-animation)
#   - Organic pixel-perfect `canopy_rustle.gdshader` (macro sway + traveling
#     leaf-band wave + 2x2 texel micro-flutter snapped strictly to whole texels)
#   - Subtle drifting falling leaves emitted from sunlit canopies during gusts
#   - Distinct per-species silhouettes (oak_a, oak_b, maple, birch, pine,
#     snow_pine) and 3 distinct bush shapes (berry, flower, broadleaf rosette)
# Ground flora (grass tufts, wildflower tufts, ferns, broadleaf rosettes) bend
# reactively when actors pass through them.

const TerrainEngine = preload("res://terrain_engine/terrain_field.gd")
const WindField = preload("res://terrain_engine/wind_field.gd")
const SplineWindScript = preload("res://terrain_engine/spline_wind.gd")
const RiggedTreeScript = preload("res://terrain_engine/rigged_tree.gd")
const PixelPlayTreeScript = preload("res://terrain_engine/pixel_play_tree.gd")
const SWAY_SHADER := preload("res://shaders/foliage_sway.gdshader")
const RUSTLE_SHADER := preload("res://shaders/canopy_rustle.gdshader")

const MAX_FALLING_LEAVES := 24

const PP_SPECS := {
	# 7 Trees (solid trunk collision, ~85-92px tall in 384x216 world)
	"green_tree_01": { "path": "res://assets/vegetation/pixel_play/green_tree_01/green_tree_01.pptree.json", "scale": 0.45, "solid": true, "brush": 20.0 },
	"tree_birch_01": { "path": "res://assets/vegetation/pixel_play/tree_birch_01/tree_birch_01.pptree.json", "scale": 0.44, "solid": true, "brush": 20.0 },
	"tree_oak_01": { "path": "res://assets/vegetation/pixel_play/tree_oak_01/tree_oak_01.pptree.json", "scale": 0.46, "solid": true, "brush": 22.0 },
	"tree_emerald_01": { "path": "res://assets/vegetation/pixel_play/tree_emerald_01/tree_emerald_01.pptree.json", "scale": 0.45, "solid": true, "brush": 20.0 },
	"tree_frost_01": { "path": "res://assets/vegetation/pixel_play/tree_frost_01/tree_frost_01.pptree.json", "scale": 0.45, "solid": true, "brush": 20.0 },
	"tree_sakura_01": { "path": "res://assets/vegetation/pixel_play/tree_sakura_01/tree_sakura_01.pptree.json", "scale": 0.44, "solid": true, "brush": 20.0 },
	"maple_01": { "path": "res://assets/vegetation/pixel_play/maple_01/maple_01.pptree.json", "scale": 0.45, "solid": true, "brush": 22.0 },
	# 5 Bushes (walk-through, shake on brush)
	"bush_01": { "path": "res://assets/vegetation/pixel_play/bush_01/bush_01.pptree.json", "scale": 0.27, "solid": false, "brush": 18.0 },
	"bush_emerald_01": { "path": "res://assets/vegetation/pixel_play/bush_emerald_01/bush_emerald_01.pptree.json", "scale": 0.27, "solid": false, "brush": 18.0 },
	"bush_blossom_01": { "path": "res://assets/vegetation/pixel_play/bush_blossom_01/bush_blossom_01.pptree.json", "scale": 0.27, "solid": false, "brush": 18.0 },
	"bush_autumn_01": { "path": "res://assets/vegetation/pixel_play/bush_autumn_01/bush_autumn_01.pptree.json", "scale": 0.27, "solid": false, "brush": 18.0 },
	"bush_frost_01": { "path": "res://assets/vegetation/pixel_play/bush_frost_01/bush_frost_01.pptree.json", "scale": 0.27, "solid": false, "brush": 18.0 },
	# 4 Grass & Flowers (exact 0.50 = 2:1 integer scale -> zero sub-pixel shimmering!)
	"grass_meadow_01": { "path": "res://assets/vegetation/pixel_play/grass_meadow_01/grass_meadow_01.pptree.json", "scale": 0.50, "solid": false, "brush": 15.0 },
	"grass_clover_01": { "path": "res://assets/vegetation/pixel_play/grass_clover_01/grass_clover_01.pptree.json", "scale": 0.50, "solid": false, "brush": 15.0 },
	"flower_wild_01": { "path": "res://assets/vegetation/pixel_play/flower_wild_01/flower_wild_01.pptree.json", "scale": 0.50, "solid": false, "brush": 15.0 },
	"flower_lavender_01": { "path": "res://assets/vegetation/pixel_play/flower_lavender_01/flower_lavender_01.pptree.json", "scale": 0.50, "solid": false, "brush": 15.0 },
}

const RIGGED_SPECS := {
	"oak_a": "res://assets/vegetation/rigged/oak_01.rig.json",
	"broadleaf_tree": "res://assets/vegetation/rigged/oak_01.rig.json",
}

const GROUND_SPECS := {
	"grass_tuft": {
		"tex": preload("res://assets/vegetation/grass_tuft.png"),
		"pivot_y": 14.0,
		"sway": 1.6,
		"speed": 2.1,
	},
	"wildflower_tuft": {
		"tex": preload("res://assets/vegetation/wildflower_tuft.png"),
		"pivot_y": 16.0,
		"sway": 1.55,
		"speed": 1.95,
	},
	"fern": {
		"tex": preload("res://assets/vegetation/fern.png"),
		"pivot_y": 14.0,
		"sway": 1.35,
		"speed": 1.75,
	},
	"bush_broadleaf": {
		"tex": preload("res://assets/vegetation/bush_broadleaf.png"),
		"pivot_y": 20.0,
		"sway": 1.25,
		"speed": 1.65,
	},
}

const STATIC_PROP_SPECS := {
	"mossy_rock": {
		"tex": preload("res://assets/vegetation/mossy_rock.png"),
		"pivot_y": 16.0,
		"solid": true,
		"col_radius": 7.5,
	},
}

const OAK_A_SPEC := {
	"base": preload("res://assets/vegetation/oak_a_base.png"),
	"inside": preload("res://assets/vegetation/oak_a_inside.png"),
	"clumps": [
		preload("res://assets/vegetation/oak_a_clump_0.png"),
		preload("res://assets/vegetation/oak_a_clump_1.png"),
		preload("res://assets/vegetation/oak_a_clump_2.png"),
		preload("res://assets/vegetation/oak_a_clump_3.png"),
		preload("res://assets/vegetation/oak_a_clump_4.png"),
		preload("res://assets/vegetation/oak_a_clump_5.png"),
		preload("res://assets/vegetation/oak_a_clump_6.png"),
		preload("res://assets/vegetation/oak_a_clump_7.png"),
	],
	"pivot_y": 76.0,
	"solid": true,
	"reactive": false,
	"col_radius": 6.5,
	"push": 2.1,
	"spring_period": 2.4,
	"damping": 0.36,
	"rustle_amp": 1.15,
	"wave_speed": 2.2,
	"pin_bottom": 0.62,
	"trunk_bend": 0.0,
	"canopy_rect": Rect2(-28.0, -64.0, 56.0, 32.0),
	"leaf_colors": [Color("#c6b95c"), Color("#9fa650"), Color("#6d8147")],
}

const BUSH_BERRY_SPEC := {
	"base": preload("res://assets/vegetation/bush_berry_base.png"),
	"inside": preload("res://assets/vegetation/bush_berry_inside.png"),
	"clumps": [
		preload("res://assets/vegetation/bush_berry_clump_0.png"),
		preload("res://assets/vegetation/bush_berry_clump_1.png"),
		preload("res://assets/vegetation/bush_berry_clump_2.png"),
	],
	"pivot_y": 22.0,
	"solid": false,
	"reactive": true,
	"col_radius": 0.0,
	"push": 1.6,
	"spring_period": 1.35,
	"damping": 0.45,
	"rustle_amp": 0.95,
	"wave_speed": 2.7,
	"pin_bottom": 0.85,
	"trunk_bend": 0.0,
	"canopy_rect": Rect2(-14.0, -18.0, 28.0, 12.0),
	"leaf_colors": [],
}

const CLUMP_SPECS := {
	"oak_a": OAK_A_SPEC,
	"broadleaf_tree": OAK_A_SPEC,
	"oak_b": {
		"base": preload("res://assets/vegetation/oak_b_base.png"),
		"inside": preload("res://assets/vegetation/oak_b_inside.png"),
		"clumps": [
			preload("res://assets/vegetation/oak_b_clump_0.png"),
			preload("res://assets/vegetation/oak_b_clump_1.png"),
			preload("res://assets/vegetation/oak_b_clump_2.png"),
			preload("res://assets/vegetation/oak_b_clump_3.png"),
			preload("res://assets/vegetation/oak_b_clump_4.png"),
			preload("res://assets/vegetation/oak_b_clump_5.png"),
			preload("res://assets/vegetation/oak_b_clump_6.png"),
			preload("res://assets/vegetation/oak_b_clump_7.png"),
		],
		"pivot_y": 78.0,
		"solid": true,
		"reactive": false,
		"col_radius": 5.8,
		"push": 2.25,
		"spring_period": 2.2,
		"damping": 0.36,
		"rustle_amp": 1.15,
		"wave_speed": 2.35,
		"pin_bottom": 0.62,
		"trunk_bend": 0.0,
		"canopy_rect": Rect2(-24.0, -70.0, 48.0, 38.0),
		"leaf_colors": [Color("#8ea552"), Color("#5d8248"), Color("#3a5f42")],
	},
	"maple_tree": {
		"base": preload("res://assets/vegetation/maple_base.png"),
		"inside": preload("res://assets/vegetation/maple_inside.png"),
		"clumps": [
			preload("res://assets/vegetation/maple_clump_0.png"),
			preload("res://assets/vegetation/maple_clump_1.png"),
			preload("res://assets/vegetation/maple_clump_2.png"),
			preload("res://assets/vegetation/maple_clump_3.png"),
			preload("res://assets/vegetation/maple_clump_4.png"),
			preload("res://assets/vegetation/maple_clump_5.png"),
			preload("res://assets/vegetation/maple_clump_6.png"),
			preload("res://assets/vegetation/maple_clump_7.png"),
		],
		"pivot_y": 74.0,
		"solid": true,
		"reactive": false,
		"col_radius": 5.8,
		"push": 2.3,
		"spring_period": 2.15,
		"damping": 0.34,
		"rustle_amp": 1.25,
		"wave_speed": 2.5,
		"pin_bottom": 0.64,
		"trunk_bend": 0.0,
		"canopy_rect": Rect2(-26.0, -64.0, 52.0, 32.0),
		"leaf_colors": [Color("#e8a84b"), Color("#d46e33"), Color("#a8442a")],
	},
	"pine_tree": {
		"base": preload("res://assets/vegetation/pine_base.png"),
		"inside": preload("res://assets/vegetation/pine_inside.png"),
		"clumps": [
			preload("res://assets/vegetation/pine_clump_0.png"),
			preload("res://assets/vegetation/pine_clump_1.png"),
			preload("res://assets/vegetation/pine_clump_2.png"),
			preload("res://assets/vegetation/pine_clump_3.png"),
			preload("res://assets/vegetation/pine_clump_4.png"),
			preload("res://assets/vegetation/pine_clump_5.png"),
		],
		"pivot_y": 88.0,
		"solid": true,
		"reactive": false,
		"col_radius": 5.5,
		"push": 2.0,
		"spring_period": 2.05,
		"damping": 0.40,
		"rustle_amp": 0.90,
		"wave_speed": 2.05,
		"pin_bottom": 0.78,
		"trunk_bend": 0.18,
		"canopy_rect": Rect2(-18.0, -78.0, 36.0, 56.0),
		"leaf_colors": [],
	},
	"snow_pine": {
		"base": preload("res://assets/vegetation/snow_pine_base.png"),
		"inside": preload("res://assets/vegetation/snow_pine_inside.png"),
		"clumps": [
			preload("res://assets/vegetation/snow_pine_clump_0.png"),
			preload("res://assets/vegetation/snow_pine_clump_1.png"),
			preload("res://assets/vegetation/snow_pine_clump_2.png"),
			preload("res://assets/vegetation/snow_pine_clump_3.png"),
			preload("res://assets/vegetation/snow_pine_clump_4.png"),
			preload("res://assets/vegetation/snow_pine_clump_5.png"),
		],
		"pivot_y": 88.0,
		"solid": true,
		"reactive": false,
		"col_radius": 5.5,
		"push": 1.75,
		"spring_period": 2.25,
		"damping": 0.44,
		"rustle_amp": 0.75,
		"wave_speed": 1.9,
		"pin_bottom": 0.78,
		"trunk_bend": 0.14,
		"canopy_rect": Rect2(-18.0, -78.0, 36.0, 56.0),
		"leaf_colors": [Color("#e6f2f6"), Color("#b4cdd6")],
	},
	"birch_tree": {
		"base": preload("res://assets/vegetation/birch_base.png"),
		"inside": preload("res://assets/vegetation/birch_inside.png"),
		"clumps": [
			preload("res://assets/vegetation/birch_clump_0.png"),
			preload("res://assets/vegetation/birch_clump_1.png"),
			preload("res://assets/vegetation/birch_clump_2.png"),
			preload("res://assets/vegetation/birch_clump_3.png"),
			preload("res://assets/vegetation/birch_clump_4.png"),
			preload("res://assets/vegetation/birch_clump_5.png"),
		],
		"pivot_y": 86.0,
		"solid": true,
		"reactive": false,
		"col_radius": 4.5,
		"push": 2.6,
		"spring_period": 1.85,
		"damping": 0.32,
		"rustle_amp": 1.35,
		"wave_speed": 2.75,
		"pin_bottom": 0.60,
		"trunk_bend": 0.22,
		"canopy_rect": Rect2(-20.0, -76.0, 40.0, 36.0),
		"leaf_colors": [Color("#c4cf6b"), Color("#9ab059")],
	},
	"bush_berry": BUSH_BERRY_SPEC,
	"bush": BUSH_BERRY_SPEC,
	"bush_flower": {
		"base": preload("res://assets/vegetation/bush_flower_base.png"),
		"inside": preload("res://assets/vegetation/bush_flower_inside.png"),
		"clumps": [
			preload("res://assets/vegetation/bush_flower_clump_0.png"),
			preload("res://assets/vegetation/bush_flower_clump_1.png"),
			preload("res://assets/vegetation/bush_flower_clump_2.png"),
		],
		"pivot_y": 26.0,
		"solid": false,
		"reactive": true,
		"col_radius": 0.0,
		"push": 1.9,
		"spring_period": 1.25,
		"damping": 0.42,
		"rustle_amp": 1.15,
		"wave_speed": 2.85,
		"pin_bottom": 0.85,
		"trunk_bend": 0.0,
		"canopy_rect": Rect2(-12.0, -22.0, 24.0, 14.0),
		"leaf_colors": [],
	},
}

const CLEAR_RECT := Rect2(-74.0, -56.0, 148.0, 114.0)

var nodes: Array[Node2D] = []
var tree_count := 0
var wind := WindField.new()
var spline_wind := SplineWindScript.new()
var rigged_trees: Array = []
var pp_trees: Array[Dictionary] = []
var reactive_grass: Array[Dictionary] = []
var clump_plants: Array[Dictionary] = []
var falling_leaves: Array[Dictionary] = []
var _leaf_layer: Node2D
var _leaf_rng := RandomNumberGenerator.new()


func populate(terrain: TerrainEngine, parent: Node2D, project_fn: Callable) -> int:
	nodes.clear()
	reactive_grass.clear()
	clump_plants.clear()
	rigged_trees.clear()
	pp_trees.clear()
	falling_leaves.clear()
	tree_count = 0
	wind = WindField.new()
	spline_wind = SplineWindScript.new()
	_leaf_rng.seed = 2026

	_leaf_layer = Node2D.new()
	_leaf_layer.name = "FallingLeavesLayer"
	_leaf_layer.z_index = 2
	parent.add_child(_leaf_layer)

	var zone_by_id := {}
	for zone in terrain.zones:
		zone_by_id[str(zone.get("id", ""))] = zone

	for rule in terrain.vegetation_rules:
		var zid := str(rule.get("zone_id", ""))
		if not zone_by_id.has(zid):
			continue
		var zone: Dictionary = zone_by_id[zid]
		var count := int(rule.get("count", 10))
		var weights: Dictionary = rule.get("weights", {"grass_tuft": 1})
		var rng := RandomNumberGenerator.new()
		rng.seed = int(rule.get("seed", 42))

		var placed: Array[Vector2] = []
		var tries := 0
		while placed.size() < count and tries < count * 10:
			tries += 1
			var world_pos := _pick_point_in_zone(zone, rng)
			if not _is_valid_spot(world_pos, terrain, placed):
				continue
			var kind := _pick_weighted(weights, rng)
			var is_pp_tree := PP_SPECS.has(kind) and bool(PP_SPECS[kind]["solid"])
			var is_tree := is_pp_tree or RIGGED_SPECS.has(kind) or (CLUMP_SPECS.has(kind) and bool(CLUMP_SPECS[kind]["solid"]))
			var is_rock := STATIC_PROP_SPECS.has(kind) and bool(STATIC_PROP_SPECS[kind]["solid"])
			if is_tree and _too_close_to_trees(world_pos, placed, 30.0 if is_pp_tree else 28.0):
				continue
			if is_rock and _too_close_to_trees(world_pos, placed, 16.0):
				continue
			placed.append(world_pos)
			var elev := terrain.height_at(world_pos)
			if PP_SPECS.has(kind):
				var cfg: Dictionary = PP_SPECS[kind]
				var sp: Vector2 = project_fn.call(world_pos)
				var pt := PixelPlayTreeScript.new()
				pt.name = "PP_%s_%d" % [kind, nodes.size()]
				var is_solid := bool(cfg["solid"])
				var sc := float(cfg["scale"]) * (rng.randf_range(0.92, 1.08) if is_solid else 1.0)
				pt.setup(str(cfg["path"]), sp, elev, sc, rng.randi(), is_solid)
				parent.add_child(pt)
				nodes.append(pt)
				var br := float(cfg["brush"])
				pp_trees.append({"node": pt, "pos": sp, "brush_sq": br * br})
				if is_solid:
					tree_count += 1
			elif RIGGED_SPECS.has(kind):
				var rt := RiggedTreeScript.new()
				rt.name = "RigTree_%s_%d" % [kind, tree_count]
				rt.setup(RIGGED_SPECS[kind], world_pos, project_fn.call(world_pos), elev, rng.randf() < 0.5, rng.randi())
				parent.add_child(rt)
				nodes.append(rt)
				rigged_trees.append(rt)
				tree_count += 1
			elif GROUND_SPECS.has(kind):
				_spawn_grass(kind, GROUND_SPECS[kind], world_pos, elev, rng, parent, project_fn)
			elif STATIC_PROP_SPECS.has(kind):
				_spawn_static_prop(kind, STATIC_PROP_SPECS[kind], world_pos, elev, rng, parent, project_fn)
			elif CLUMP_SPECS.has(kind):
				_spawn_clump_plant(kind, CLUMP_SPECS[kind], world_pos, elev, rng, parent, project_fn)
	return nodes.size()


func _pick_point_in_zone(zone: Dictionary, rng: RandomNumberGenerator) -> Vector2:
	if zone.has("rect"):
		var r: Array = zone["rect"]
		return Vector2(
			rng.randf_range(float(r[0]) + 5.0, float(r[0]) + float(r[2]) - 5.0),
			rng.randf_range(float(r[1]) + 5.0, float(r[1]) + float(r[3]) - 5.0)
		)
	var c_arr: Array = zone.get("center", [0, 0])
	var center := Vector2(float(c_arr[0]), float(c_arr[1]))
	var rad_arr: Array = zone.get("outer_radii", zone.get("radii", [20, 20]))
	var angle := rng.randf() * TAU
	var frac := sqrt(rng.randf()) * 0.88
	var is_org := bool(zone.get("organic", false))
	var amp := float(zone.get("irregularity", 1.0)) if is_org else 0.0
	var s := TerrainEngine.organic_scale(angle, TerrainEngine.organic_phases(float(zone.get("seed", 1.0))), amp)
	return center + Vector2(cos(angle) * float(rad_arr[0]) * s * frac, sin(angle) * float(rad_arr[1]) * s * frac)


func _is_valid_spot(world_pos: Vector2, terrain: TerrainEngine, placed: Array[Vector2]) -> bool:
	if CLEAR_RECT.has_point(world_pos):
		return false
	if terrain.water_depth_at(world_pos) > 0.01:
		return false
	if terrain.ice_factor_at(world_pos) > 0.01:
		return false
	if terrain.crater_factor_at(world_pos) > 0.1:
		return false
	if terrain.roughness_at(world_pos) > 0.45:
		return false
	for obs in terrain.obstacles:
		var rect: Rect2 = obs["world_rect"]
		if rect.grow(8.0).has_point(world_pos):
			return false
	for existing in placed:
		if existing.distance_squared_to(world_pos) < 81.0:
			return false
	return true


func _too_close_to_trees(pos: Vector2, placed: Array[Vector2], min_dist: float) -> bool:
	var min_sq := min_dist * min_dist
	for p in placed:
		if p.distance_squared_to(pos) < min_sq:
			return true
	return false


func _pick_weighted(weights: Dictionary, rng: RandomNumberGenerator) -> String:
	var total := 0.0
	for key in weights.keys():
		total += float(weights[key])
	var roll := rng.randf() * total
	var acc := 0.0
	for key in weights.keys():
		acc += float(weights[key])
		if roll <= acc:
			return str(key)
	return "grass_tuft"


func _spawn_grass(kind: String, cfg: Dictionary, world_pos: Vector2, elevation: float, rng: RandomNumberGenerator,
		parent: Node2D, project_fn: Callable) -> void:
	var tex: Texture2D = cfg["tex"]
	var screen_pos: Vector2 = project_fn.call(world_pos)
	var root := Node2D.new()
	root.name = "Foliage_%s_%d" % [kind, nodes.size()]
	root.position = screen_pos

	var sprite := Sprite2D.new()
	sprite.texture = tex
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.centered = false
	sprite.offset = Vector2(-roundf(tex.get_width() * 0.5), -float(cfg["pivot_y"]) - elevation)
	if rng.randf() < 0.5:
		sprite.flip_h = true

	var mat := ShaderMaterial.new()
	mat.shader = SWAY_SHADER
	mat.set_shader_parameter("sway_strength", float(cfg["sway"]))
	mat.set_shader_parameter("sway_speed", float(cfg["speed"]) * rng.randf_range(0.85, 1.18))
	mat.set_shader_parameter("phase_offset", rng.randf() * TAU)
	mat.set_shader_parameter("bend_amount", 0.0)
	sprite.material = mat
	root.add_child(sprite)

	parent.add_child(root)
	nodes.append(root)
	reactive_grass.append({
		"pos": screen_pos,
		"material": mat,
		"bend": 0.0,
	})


func _spawn_static_prop(kind: String, cfg: Dictionary, world_pos: Vector2, elevation: float,
		rng: RandomNumberGenerator, parent: Node2D, project_fn: Callable) -> void:
	var tex: Texture2D = cfg["tex"]
	var screen_pos: Vector2 = project_fn.call(world_pos)
	var root_node: Node2D
	if bool(cfg["solid"]):
		var body := StaticBody2D.new()
		body.name = "Prop_%s_%d" % [kind, nodes.size()]
		body.collision_layer = 1
		body.collision_mask = 0
		var col := CollisionShape2D.new()
		var circle := CircleShape2D.new()
		circle.radius = float(cfg["col_radius"])
		col.shape = circle
		body.add_child(col)
		root_node = body
	else:
		root_node = Node2D.new()
		root_node.name = "Prop_%s_%d" % [kind, nodes.size()]

	root_node.position = screen_pos
	var sprite := Sprite2D.new()
	sprite.texture = tex
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.centered = false
	sprite.offset = Vector2(-roundf(tex.get_width() * 0.5), -float(cfg["pivot_y"]) - elevation)
	if rng.randf() < 0.5:
		sprite.flip_h = true
	root_node.add_child(sprite)

	parent.add_child(root_node)
	nodes.append(root_node)


func _make_rustle_material(phase: float, amp: float, speed: float, pin_bottom: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = RUSTLE_SHADER
	mat.set_shader_parameter("wind_gust", 0.0)
	mat.set_shader_parameter("wind_breeze", 0.25)
	mat.set_shader_parameter("sway_x", 0.0)
	mat.set_shader_parameter("phase_offset", phase)
	mat.set_shader_parameter("rustle_amp", amp)
	mat.set_shader_parameter("wave_speed", speed)
	mat.set_shader_parameter("pin_bottom", pin_bottom)
	return mat


func _spawn_clump_plant(kind: String, cfg: Dictionary, world_pos: Vector2, elevation: float,
		rng: RandomNumberGenerator, parent: Node2D, project_fn: Callable) -> void:
	var base_tex: Texture2D = cfg["base"]
	var inside_tex: Texture2D = cfg["inside"]
	var clump_textures: Array = cfg["clumps"]
	var screen_pos: Vector2 = project_fn.call(world_pos)

	var root_node: Node2D
	if bool(cfg["solid"]):
		var body := StaticBody2D.new()
		body.name = "Tree_%s_%d" % [kind, tree_count]
		body.collision_layer = 1
		body.collision_mask = 0
		var col := CollisionShape2D.new()
		var circle := CircleShape2D.new()
		circle.radius = float(cfg["col_radius"])
		col.shape = circle
		body.add_child(col)
		root_node = body
		tree_count += 1
	else:
		root_node = Node2D.new()
		root_node.name = "Foliage_%s_%d" % [kind, nodes.size()]

	root_node.position = screen_pos
	var flip := rng.randf() < 0.5
	var sprite_offset := Vector2(-roundf(base_tex.get_width() * 0.5), -float(cfg["pivot_y"]) - elevation)
	var plant_phase := rng.randf() * TAU
	var rustle_amp := float(cfg["rustle_amp"])
	var wave_speed := float(cfg["wave_speed"]) * rng.randf_range(0.9, 1.12)
	var pin_bottom := float(cfg["pin_bottom"])

	# Layer 1: Grounded trunk & gnarled roots (optional gentle bend on conifers/birch).
	var trunk_sprite := Sprite2D.new()
	trunk_sprite.name = "Trunk"
	trunk_sprite.texture = base_tex
	trunk_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	trunk_sprite.centered = false
	trunk_sprite.offset = sprite_offset
	trunk_sprite.flip_h = flip
	root_node.add_child(trunk_sprite)

	# Layer 2: Shadowed inner canopy core with gentler rustle shader.
	var inside_mat := _make_rustle_material(plant_phase, rustle_amp * 0.55, wave_speed * 0.9, pin_bottom)
	var inside_sprite := Sprite2D.new()
	inside_sprite.name = "Inside"
	inside_sprite.texture = inside_tex
	inside_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	inside_sprite.centered = false
	inside_sprite.offset = sprite_offset
	inside_sprite.flip_h = flip
	inside_sprite.material = inside_mat
	root_node.add_child(inside_sprite)

	# Layer 3: Individual leaf clumps with staggered pixel-perfect rustle materials.
	var clump_holder := Node2D.new()
	clump_holder.name = "Clumps"
	root_node.add_child(clump_holder)

	var clump_sprites: Array[Sprite2D] = []
	var materials: Array[ShaderMaterial] = [inside_mat]
	var prev_clump_x: Array[float] = []
	for i in clump_textures.size():
		var mat := _make_rustle_material(plant_phase + i * 1.17, rustle_amp, wave_speed, pin_bottom)
		var clump := Sprite2D.new()
		clump.name = "Clump_%d" % i
		clump.texture = clump_textures[i] as Texture2D
		clump.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		clump.centered = false
		clump.offset = sprite_offset
		clump.flip_h = flip
		clump.material = mat
		clump_holder.add_child(clump)
		clump_sprites.append(clump)
		materials.append(mat)
		prev_clump_x.append(0.0)

	parent.add_child(root_node)
	nodes.append(root_node)
	clump_plants.append({
		"screen_pos": screen_pos,
		"elevation": elevation,
		"trunk": trunk_sprite,
		"inside": inside_sprite,
		"clumps": clump_sprites,
		"materials": materials,
		"prev_clump_x": prev_clump_x,
		"push": float(cfg["push"]),
		"spring_period": float(cfg["spring_period"]),
		"damping": float(cfg["damping"]),
		"trunk_bend": float(cfg["trunk_bend"]),
		"reactive": bool(cfg["reactive"]),
		"canopy_rect": cfg["canopy_rect"],
		"leaf_colors": cfg["leaf_colors"],
		"disp": 0.0,
		"vel": 0.0,
		"react_push": 0.0,
		"prev_trunk_x": 0.0,
	})


func _spawn_falling_leaf(plant: Dictionary) -> void:
	if _leaf_layer == null or falling_leaves.size() >= MAX_FALLING_LEAVES:
		return
	var colors: Array = plant["leaf_colors"]
	if colors.is_empty():
		return
	var rect: Rect2 = plant["canopy_rect"]
	var sp: Vector2 = plant["screen_pos"]
	var elev: float = plant["elevation"]
	var start_pos := sp + Vector2(
		_leaf_rng.randf_range(rect.position.x, rect.end.x),
		_leaf_rng.randf_range(rect.position.y, rect.end.y) - elev
	)
	var leaf := ColorRect.new()
	leaf.size = Vector2(2.0, 1.0)
	leaf.color = colors[_leaf_rng.randi_range(0, colors.size() - 1)]
	leaf.position = start_pos.round()
	_leaf_layer.add_child(leaf)
	falling_leaves.append({
		"node": leaf,
		"pos": start_pos,
		"vx": _leaf_rng.randf_range(14.0, 26.0),
		"vy": _leaf_rng.randf_range(8.0, 14.0),
		"age": 0.0,
		"life": _leaf_rng.randf_range(1.8, 2.8),
		"phase": _leaf_rng.randf() * TAU,
	})


func step_interaction(tanks: Array, delta: float, view_center: Vector2 = Vector2.ZERO) -> void:
	wind.step(delta)
	spline_wind.step(delta)
	var dt := minf(delta, 0.05)

	# -1. High-precision 4-layer `PixelPlayTree` suite driven by `SplineWind`,
	# with 2.5D canopy occlusion fade and subtle height parallax.
	for entry in pp_trees:
		var pt := entry["node"] as PixelPlayTree
		var sp: Vector2 = entry["pos"]
		var gust := spline_wind.gust_at(sp)
		var local_wind := clampf(0.28 + 0.72 * gust, 0.20, 1.15)
		pt.step_wind(local_wind, 1.0, dt)
		pt.update_occlusion(tanks, dt)
		if view_center != Vector2.ZERO:
			pt.apply_parallax(view_center)
		var brush_sq: float = float(entry["brush_sq"])
		for actor in tanks:
			if actor == null:
				continue
			var dv: Vector2 = sp - (actor as Node2D).position
			if dv.length_squared() < brush_sq:
				var spd := (actor as CharacterBody2D).velocity.length() if actor is CharacterBody2D else 0.0
				if spd > 8.0:
					pt.shake(false)

	# 0. Articulated bone-spring trees (`RiggedTree` + coprime `SplineWind`).
	for rt in rigged_trees:
		rt.step_wind(spline_wind, dt)
		for actor in tanks:
			if actor == null:
				continue
			var dv: Vector2 = (rt as Node2D).position - (actor as Node2D).position
			if dv.length_squared() < 324.0:
				var spd := (actor as CharacterBody2D).velocity.length() if actor is CharacterBody2D else 0.0
				if spd > 8.0:
					rt.shake(1.0 if dv.x >= 0.0 else -1.0, clampf(spd / 45.0, 0.5, 1.1))

	# 1. Trees & shrubs: spring-mass displacement fed smoothly into rustle shaders.
	for plant in clump_plants:
		var sp: Vector2 = plant["screen_pos"]
		var g_val := wind.gust(sp)
		var b_val := wind.breeze(sp)

		var disp: float = plant["disp"]
		var vel: float = plant["vel"]
		var omega := TAU / float(plant["spring_period"])
		var accel := -omega * omega * (disp - g_val * float(plant["push"])) - float(plant["damping"]) * vel
		vel += accel * dt
		disp += vel * dt
		plant["disp"] = disp
		plant["vel"] = vel

		var trunk_bend: float = plant["trunk_bend"]
		if trunk_bend > 0.0:
			var tx := roundf(disp * trunk_bend)
			if tx != float(plant["prev_trunk_x"]):
				plant["prev_trunk_x"] = tx
				(plant["trunk"] as Sprite2D).position.x = tx

		var react_push: float = plant["react_push"]
		if bool(plant["reactive"]):
			var target_push := 0.0
			for tank in tanks:
				if tank == null:
					continue
				var dv: Vector2 = sp - (tank as Node2D).position
				var dist_sq := dv.length_squared()
				if dist_sq < 484.0:
					var s := 1.0 - sqrt(dist_sq) / 22.0
					target_push += (1.0 if dv.x >= 0.0 else -1.0) * s * 2.4
			react_push = lerpf(react_push, clampf(target_push, -2.5, 2.5), clampf(dt * 8.0, 0.0, 1.0))
			plant["react_push"] = react_push

		var sway_total := disp + react_push
		var materials: Array = plant["materials"]
		for m in materials:
			var sm := m as ShaderMaterial
			sm.set_shader_parameter("wind_gust", g_val)
			sm.set_shader_parameter("wind_breeze", b_val)
			sm.set_shader_parameter("sway_x", sway_total)

		# Subtle whole-clump drift only during strong gusts (keeps silhouette fluid).
		var drift_px := clampf(roundf(disp * 0.45), -1.0, 1.0) if absf(disp) > 1.3 else 0.0
		var clumps: Array = plant["clumps"]
		var prev_cx: Array = plant["prev_clump_x"]
		for i in clumps.size():
			if drift_px != float(prev_cx[i]):
				prev_cx[i] = drift_px
				(clumps[i] as Sprite2D).position.x = drift_px

		# Emit occasional drifting leaf / snow flake when a strong gust sweeps through.
		var colors: Array = plant["leaf_colors"]
		if not colors.is_empty() and g_val > 0.35:
			if _leaf_rng.randf() < dt * g_val * 0.65:
				_spawn_falling_leaf(plant)

	# 2. Step drifting falling leaves.
	for i in range(falling_leaves.size() - 1, -1, -1):
		var item: Dictionary = falling_leaves[i]
		var age: float = float(item["age"]) + dt
		var life: float = float(item["life"])
		var node := item["node"] as ColorRect
		if age >= life:
			node.queue_free()
			falling_leaves.remove_at(i)
			continue
		item["age"] = age
		var pos: Vector2 = item["pos"]
		pos.x += (float(item["vx"]) + sin(age * 6.5 + float(item["phase"])) * 8.0) * dt
		pos.y += (float(item["vy"]) + cos(age * 4.2 + float(item["phase"])) * 2.5) * dt
		item["pos"] = pos
		node.position = pos.round()
		node.modulate.a = clampf((1.0 - age / life) * 1.8, 0.0, 1.0)

	# 3. Ground flora (grass, wildflowers, ferns, broadleaf rosettes): shader sway + push.
	for item in reactive_grass:
		var plant_pos: Vector2 = item["pos"]
		var target_bend := 0.0
		for tank in tanks:
			if tank == null:
				continue
			var delta_vec: Vector2 = plant_pos - (tank as Node2D).position
			var dist_sq := delta_vec.length_squared()
			if dist_sq < 324.0:
				var strength := 1.0 - sqrt(dist_sq) / 18.0
				var sign_x := 1.0 if delta_vec.x >= 0.0 else -1.0
				target_bend += sign_x * strength * 5.2
		target_bend = clampf(target_bend, -5.5, 5.5)
		var current_bend: float = item["bend"]
		if absf(target_bend - current_bend) > 0.02:
			current_bend = lerpf(current_bend, target_bend, clampf(dt * 10.0, 0.0, 1.0))
			if absf(current_bend) < 0.03 and is_zero_approx(target_bend):
				current_bend = 0.0
			item["bend"] = current_bend
			(item["material"] as ShaderMaterial).set_shader_parameter("bend_amount", current_bend)
