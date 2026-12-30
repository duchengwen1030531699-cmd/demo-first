class_name TerrainField
extends "res://terrain_engine/terrain_field.gd"

# Compatibility facade wrapping the reusable data-driven TerrainFieldEngine.
# Default map coordinates match assets/maps/battle_yard.terrain.json (10x arena).

const CRATER_CENTER := Vector2(20.0, 2.0)
const CRATER_OUTER_RADIUS := 18.5
const CRATER_INNER_RADIUS := 10.5
const CRATER_RIM_RADIUS := 21.0
const CRATER_DEPTH := 8.0
const WATER_CENTER := Vector2(40.0, 38.0)
const WATER_RADII := Vector2(20.0, 11.5)
const GRASS_TEST_POS := Vector2(-240.0, -40.0)
const SNOW_TEST_POS := Vector2(240.0, -160.0)
const ICE_TEST_POS := Vector2(195.0, 115.0)
const SLOPE_HILL_CENTER := Vector2(-165.0, -165.0)
const BLOCKING_HILL_CENTER := Vector2(-115.0, -55.0)
const WALL_TEST_CENTER := Vector2(-88.0, 24.0)
