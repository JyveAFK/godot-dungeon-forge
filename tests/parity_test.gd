extends SceneTree
## Generator parity test against the original three.js generator.
##
## tests/parity_cases.json was produced by running the unmodified JavaScript
## generator (src/main.js, tryGenerate/generateDungeon) under Node for a grid of
## seeds, room counts, loopiness, decor density and themes. This test runs the
## GDScript port on the same inputs and compares the results field by field,
## including an FNV-1a hash of the whole tile grid.
##
## One deliberate difference: doorway arches. The port fixes the original's arch
## placement (frames turned along corridors or standing in open floor), so
## "arches" and "archHash" in the fixture come from tests/tools/fixed_arches.mjs,
## which applies the fixed algorithm to the JS generator's own output.
## "archesOriginal" keeps the unmodified JS count for reference.
##
## Run from the project folder:
##   godot --headless --import                       # first time: builds the class cache
##   godot --headless -s res://tests/parity_test.gd

const FIELDS := ["valid", "finalSeed", "name", "W", "H", "entrance", "boss", "maxDepth", "edges", "loops",
	"critLen", "floorTiles", "attempts", "gridHash", "props", "spawns", "torches", "pools", "lakeCells",
	"arches", "archHash", "maxBfs", "roomTypes", "propKinds"]


func _init() -> void:
	var f := FileAccess.open("res://tests/parity_cases.json", FileAccess.READ)
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	var cases: Array = data.cases
	var failed := 0
	var t0 := Time.get_ticks_msec()
	for c in cases:
		var d := DungeonGenerator.generate({
			"seed": int(c.seed), "room_count": int(c.roomCount), "loop_chance": float(c.loopChance),
			"decor_density": float(c.decorDensity), "theme_key": c.theme})
		var got := summarize(d)
		var want: Dictionary = c.out
		var diffs: Array = []
		for k in FIELDS:
			if not _eq(got[k], want[k]):
				diffs.append("%s: got %s, want %s" % [k, got[k], want[k]])
		if diffs.is_empty():
			print("ok    seed=%d rooms=%d theme=%s  %s" % [c.seed, c.roomCount, c.theme, d.name])
		else:
			failed += 1
			print("FAIL  seed=%d rooms=%d loops=%s decor=%s theme=%s" % [c.seed, c.roomCount, c.loopChance, c.decorDensity, c.theme])
			for line in diffs:
				print("        " + line)
	print("\n%d/%d cases match the JavaScript original (%d ms)" % [cases.size() - failed, cases.size(), Time.get_ticks_msec() - t0])
	quit(1 if failed > 0 else 0)


static func fnv(arr: PackedByteArray) -> int:
	var h := 2166136261
	for b in arr:
		h ^= b & 255
		h = DungeonRng.imul(h, 16777619)
	return h


## Mirrors archHash() in tests/tools/fixed_arches.mjs.
static func arch_hash(arches: Array) -> int:
	var h := 0
	for a in arches:
		var v: int = ((int(a.x * 2) * 512 + int(a.y * 2)) * 2 + int(a.px)) * 4 + int(a.len)
		h = (h * 31 + v) % 4294967296
	return h


static func summarize(d: Dictionary) -> Dictionary:
	var kinds := {}
	for p in d.props:
		kinds[p.kind] = kinds.get(p.kind, 0) + 1
	var types := ""
	for r in d.rooms:
		types += String(r.type)[0]
	return {
		"valid": d.valid, "finalSeed": d.seed, "name": d.name, "W": d.W, "H": d.H,
		"entrance": d.entrance, "boss": d.boss, "maxDepth": d.max_depth,
		"edges": d.stats.edges, "loops": d.stats.loops, "critLen": d.stats.crit_len,
		"floorTiles": d.stats.floor_tiles, "attempts": d.stats.attempts, "gridHash": fnv(d.grid),
		"props": d.props.size(), "propKinds": kinds, "spawns": d.spawns.size(), "torches": d.torches.size(),
		"pools": d.pools.size(), "lakeCells": d.lake_cells.size(), "arches": d.arches.size(), "archHash": arch_hash(d.arches),
		"maxBfs": d.max_bfs, "roomTypes": types,
	}


## JSON numbers come back as floats; compare numerically, dictionaries key by key.
static func _eq(a, b) -> bool:
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for k in b:
			if not a.has(k) or not _eq(a[k], b[k]):
				return false
		return true
	if (a is int or a is float) and (b is int or b is float):
		return is_equal_approx(float(a), float(b))
	return a == b
