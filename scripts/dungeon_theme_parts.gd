@tool
class_name DungeonThemeParts
extends Resource
## Optional custom art for the dungeon parts of one theme.
##
## Each slot takes a Mesh or a PackedScene. Leave a slot empty to use the
## procedurally generated part. Assign this resource to one of the theme slots
## on the Main node (or to "Default Parts" to apply to every theme); a slot left
## empty in a theme's resource falls back to the default resource, then to the
## generated mesh.
##
## Authoring conventions (1 unit = 1 grid tile, +Y up, origin at the base):
## - floor_tile: top surface at y = 0 (the generated slab sits below 0).
## - wall: a 1 x 1 x 1 block from y = 0 to 1. It is stretched in Y to the wall
##   height (about 2 units), and wall_cap sits on top of it.
## - wall-mounted parts (torch, banner_*, icicle, roots) face +Z, away from the wall.
## - everything else stands on y = 0 at its tile centre.

## How a PackedScene slot is used.
enum SceneMode {
	## Flatten every MeshInstance3D in the scene into one mesh and draw it with a
	## MultiMesh. Fast even for thousands of tiles; scripts, lights and collision
	## in the scene are ignored.
	MERGE_MESHES,
	## Instance the whole scene once per placement. Keeps scripts, lights,
	## collision and animation, but costs one node tree per placement (thousands
	## for floor and wall tiles).
	INSTANCE_NODES,
}

@export var scene_mode: SceneMode = SceneMode.MERGE_MESHES
## When on, custom parts are drawn with the theme's generated material and
## colours (stone texture, per-tile tint, heatmap). When off, they keep their own
## materials; surfaces without a material still get the generated one.
@export var use_theme_tint := false

const _PART := "Mesh,PackedScene"

@export_group("Architecture")
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var floor_tile: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var wall: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var wall_cap: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var pillar: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var arch_post: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var arch_lintel: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var pool_basin: Resource

@export_group("Lighting")
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var torch: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var flame: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var flame_core: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var brazier: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var coals: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var candle: Resource

@export_group("Props")
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var debris_a: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var debris_b: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var debris_c: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var chest: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var chest_trim: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var chest_glow: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var banner_rod: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var banner_cloth: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var banner_emblem: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var bones: Resource

@export_group("Theme Props")
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var grave: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var sarcophagus: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var icicle: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var ice_shard: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var roots: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var moss: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var crack_decal: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var pool_glow: Resource

@export_group("Rooms & Spawns")
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var entrance_platform: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var entrance_ring: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var entrance_portal: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var shrine_plinth: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var crystal: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var boss_crystal: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var boss_rock: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var boss_rune_ring: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var light_shaft: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var spawn_tier1: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var spawn_tier2: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var spawn_tier3: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var spawn_band_small: Resource
@export_custom(PROPERTY_HINT_RESOURCE_TYPE, _PART) var spawn_band_large: Resource

## Renderer set name -> slot name above.
const SLOT_FOR := {
	"floor": "floor_tile", "wall": "wall", "wallCap": "wall_cap", "pillar": "pillar",
	"arch": "arch_post", "archL": "arch_lintel", "basin": "pool_basin",
	"torchArm": "torch", "flame": "flame", "flameCore": "flame_core", "brazier": "brazier",
	"coals": "coals", "candle": "candle",
	"debrisA": "debris_a", "debrisB": "debris_b", "debrisC": "debris_c",
	"chest": "chest", "chestTrim": "chest_trim", "chestGlow": "chest_glow",
	"bannerRod": "banner_rod", "bannerCloth": "banner_cloth", "emblem": "banner_emblem", "bone": "bones",
	"grave": "grave", "sarco": "sarcophagus", "icicle": "icicle", "shardIce": "ice_shard",
	"roots": "roots", "moss": "moss", "crackD": "crack_decal", "skirt": "pool_glow",
	"platform": "entrance_platform", "ring": "entrance_ring", "portal": "entrance_portal",
	"plinth": "shrine_plinth", "crystal": "crystal", "bossGlow": "boss_crystal", "bossRock": "boss_rock",
	"runeRing": "boss_rune_ring", "shaft": "light_shaft",
	"spawn1": "spawn_tier1", "spawn2": "spawn_tier2", "spawn3": "spawn_tier3",
	"band2": "spawn_band_small", "band3": "spawn_band_large",
}


## The Mesh or PackedScene assigned for a renderer set, or null.
func part_for(set_key: String) -> Resource:
	var slot: String = SLOT_FOR.get(set_key, "")
	if slot.is_empty():
		return null
	var r = get(slot)
	return r if (r is Mesh or r is PackedScene) else null
