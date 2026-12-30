class_name VegetationSystem
extends RefCounted

# Populates the terrain manifest with ply2d stacks and solid scenery.
const TerrainEngine = preload("res://terrain_engine/terrain_field.gd")
const SplineWindScript = preload("res://terrain_engine/spline_wind.gd")
const PlyTreeScript = preload("res://terrain_engine/ply_tree.gd")
const DEAD_TREE := "res://assets/vegetation/wasteland/dead_tree.stack.json"
const CHARRED_TREE := "res://assets/vegetation/wasteland/charred_tree.stack.json"

const PLY_SPECS := {
	"dead_tree": { "path": DEAD_TREE, "scale": 1.07, "solid": true, "brush": 14.0 },
	"charred_tree": { "path": CHARRED_TREE, "scale": 1.03, "solid": true, "brush": 12.0 },
	"dry_grass": { "path": "res://assets/vegetation/ply2d/ply_dry_grass.stack.json", "scale": 0.64, "solid": false, "brush": 10.0, "ground": true },
	"ash_fern": { "path": "res://assets/vegetation/ply2d/ply_ash_fern.stack.json", "scale": 0.70, "solid": false, "brush": 10.0, "ground": true },
	# 7 tree IDs (solid trunk collision, volumetric ply2d stacks matching tank/truck 2:1 iso)
	"green_tree_01": { "path": "res://assets/vegetation/ply2d/ply_oak_01.stack.json", "scale": 0.96, "solid": true, "brush": 20.0 },
	"tree_oak_01": { "path": "res://assets/vegetation/ply2d/ply_oak_01.stack.json", "scale": 1.05, "solid": true, "brush": 22.0 },
	"tree_emerald_01": { "path": "res://assets/vegetation/ply2d/ply_emerald_01.stack.json", "scale": 1.00, "solid": true, "brush": 20.0 },
	"maple_01": { "path": "res://assets/vegetation/ply2d/ply_maple_01.stack.json", "scale": 1.02, "solid": true, "brush": 22.0 },
	"tree_sakura_01": { "path": "res://assets/vegetation/ply2d/ply_sakura_01.stack.json", "scale": 0.98, "solid": true, "brush": 20.0 },
	"tree_birch_01": { "path": "res://assets/vegetation/ply2d/ply_birch_01.stack.json", "scale": 1.00, "solid": true, "brush": 20.0 },
	"tree_frost_01": { "path": "res://assets/vegetation/ply2d/ply_frost_01.stack.json", "scale": 1.08, "solid": true, "brush": 20.0 },
	# 5 Bushes (walk-through, sway & shake on brush)
	"bush_01": { "path": "res://assets/vegetation/ply2d/ply_bush_01.stack.json", "scale": 0.90, "solid": false, "brush": 16.0 },
	"bush_emerald_01": { "path": "res://assets/vegetation/ply2d/ply_bush_emerald_01.stack.json", "scale": 0.90, "solid": false, "brush": 16.0 },
	"bush_blossom_01": { "path": "res://assets/vegetation/ply2d/ply_bush_blossom_01.stack.json", "scale": 0.90, "solid": false, "brush": 16.0 },
	"bush_autumn_01": { "path": "res://assets/vegetation/ply2d/ply_bush_autumn_01.stack.json", "scale": 0.90, "solid": false, "brush": 16.0 },
	"bush_frost_01": { "path": "res://assets/vegetation/ply2d/ply_bush_frost_01.stack.json", "scale": 0.90, "solid": false, "brush": 16.0 },
	# Walk-through ground cover. Keep the map IDs when changing the visual assets.
	"grass_meadow_01": { "path": "res://assets/vegetation/ply2d/ply_grass_meadow_01.stack.json", "scale": 1.08, "solid": false, "brush": 13.0, "ground": true },
	"grass_clover_01": { "path": "res://assets/vegetation/ply2d/ply_fern_01.stack.json", "scale": 1.10, "solid": false, "brush": 13.0, "ground": true },
	"flower_wild_01": { "path": "res://assets/vegetation/ply2d/ply_flower_wild_01.stack.json", "scale": 1.10, "solid": false, "brush": 13.0, "ground": true },
	"flower_lavender_01": { "path": "res://assets/vegetation/ply2d/ply_flower_lavender_01.stack.json", "scale": 1.10, "solid": false, "brush": 13.0, "ground": true },
}

# Let existing terrain manifests resolve older species IDs to current assets.
const SPECIES_ALIASES := {
	"broadleaf_tree": "green_tree_01",
	"oak_a": "tree_oak_01",
	"oak_b": "tree_emerald_01",
	"maple_tree": "maple_01",
	"birch_tree": "tree_birch_01",
	"pine_tree": "tree_frost_01",
	"snow_pine": "tree_frost_01",
	"bush": "bush_01",
	"bush_berry": "bush_autumn_01",
	"bush_flower": "bush_blossom_01",
	"bush_broadleaf": "bush_01",
	"grass_tuft": "grass_meadow_01",
	"wildflower_tuft": "flower_wild_01",
	"fern": "grass_clover_01",
}

const STATIC_PROP_SPECS := {
	"mossy_rock": {
		"tex": preload("res://assets/vegetation/mossy_rock.png"),
		"pivot_y": 16.0,
		"solid": true,
		"col_radius": 7.5,
	},
	"ash_rock": {
		"tex": preload("res://assets/vegetation/ash_rock.png"),
		"pivot_y": 16.0,
		"solid": true,
		"col_radius": 7.5,
	},
}

const CLEAR_RECT := Rect2(-74.0, -56.0, 148.0, 114.0)

var nodes: Array[Node2D] = []
var tree_count := 0
var spline_wind := SplineWindScript.new()
var _plants: Array[Dictionary] = []


func populate(terrain: TerrainEngine, parent: Node2D, project_fn: Callable) -> int:
	nodes.clear()
	_plants.clear()
	tree_count = 0
	spline_wind = SplineWindScript.new()

	var zone_by_id := {}
	for zone in terrain.zones:
		zone_by_id[str(zone.get("id", ""))] = zone

	for rule in terrain.vegetation_rules:
		var zone_id := str(rule.get("zone_id", ""))
		if not zone_by_id.has(zone_id):
			continue
		var zone: Dictionary = zone_by_id[zone_id]
		var count := int(rule.get("count", 10))
		var weights: Dictionary = rule.get("weights", {"grass_meadow_01": 1})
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
			kind = SPECIES_ALIASES.get(kind, kind)
			var spec: Dictionary = PLY_SPECS.get(kind, {})
			var prop: Dictionary = STATIC_PROP_SPECS.get(kind, {})
			if spec.is_empty() and prop.is_empty():
				continue
			var is_tree := bool(spec.get("solid", false))
			if is_tree and _too_close_to_trees(world_pos, placed, 30.0):
				continue
			if bool(prop.get("solid", false)) and _too_close_to_trees(world_pos, placed, 16.0):
				continue

			placed.append(world_pos)
			var elevation := terrain.height_at(world_pos)
			if not spec.is_empty():
				_spawn_plant(kind, spec, project_fn.call(world_pos), elevation, rng, parent)
			else:
				_spawn_static_prop(kind, prop, world_pos, elevation, rng, parent, project_fn)
	return nodes.size()


func _spawn_plant(kind: String, spec: Dictionary, screen_pos: Vector2, elevation: float,
		rng: RandomNumberGenerator, parent: Node2D) -> void:
	var is_tree := bool(spec["solid"])
	var plant_scale := float(spec["scale"])
	if not bool(spec.get("ground", false)):
		plant_scale *= rng.randf_range(0.90, 1.12) if is_tree else rng.randf_range(0.88, 1.08)

	var plant := PlyTreeScript.new()
	plant.name = "Ply_%s_%d" % [kind, nodes.size()]
	plant.setup(str(spec["path"]), screen_pos, elevation, plant_scale, rng.randi(), is_tree)
	if not is_tree:
		# Walk-through ground cover / low shrubs stay above terrain (-10) and water (-5),
		# yet strictly below actors, vehicles, and walls pushed behind vehicles (-1).
		plant.z_index = -2
	parent.add_child(plant)
	nodes.append(plant)

	var brush := float(spec["brush"])
	_plants.append({"node": plant, "pos": screen_pos, "brush_sq": brush * brush})
	if is_tree:
		tree_count += 1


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


func step_interaction(actors: Array, delta: float) -> void:
	spline_wind.step(delta)
	var dt := minf(delta, 0.05)
	for entry in _plants:
		var plant: PlyTree = entry["node"]
		var sp: Vector2 = entry["pos"]
		var gust := spline_wind.gust_at(sp)
		var local_wind := clampf(0.28 + 0.72 * gust, 0.20, 1.15)
		plant.step_wind(local_wind, 1.0, dt)
		plant.update_occlusion(actors, dt)
		var brush_sq: float = entry["brush_sq"]
		for actor in actors:
			if actor is CharacterBody2D and sp.distance_squared_to(actor.position) < brush_sq and actor.velocity.length() > 8.0:
				plant.shake()
