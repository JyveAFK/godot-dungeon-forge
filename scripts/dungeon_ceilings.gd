class_name DungeonCeilings
## Plans a ceiling for every room and for the corridors, from the same room data
## the generator uses (type, size class, shape, difficulty, lake, crypt).
##
## Pure data, like DungeonGenerator. It draws from its own seeded stream, so the
## dungeon layout, props and parity with the JavaScript original don't change
## when ceilings are on.
##
## Heights are in world units (1 unit = 1 tile; the original walls are ~2 tall).
## A region's height at a point is spring + rise * profile, where the profile is
## 0 for a flat ceiling, a half-cylinder across the short axis for a barrel
## vault, and a half-ellipsoid over the room for a dome.

enum Mode {
	## No ceilings; walls as in the original.
	OFF,
	## Walls rise to each room's planned height, but nothing covers the rooms.
	RAISED_WALLS,
	## Raised walls plus ceilings that face down: seen from inside, invisible
	## from above, and they cast no shadow, so the overhead view still works.
	CUTAWAY,
	## Raised walls plus closed roofs with an outer shell that casts shadows.
	SOLID,
}

const MODE_LABELS := ["Off", "Raised walls", "Cutaway ceilings", "Solid roofs"]

const FLAT := "flat"
const VAULT := "vault"
const DOME := "dome"

## Lowest ceiling: just clears the wall torches (lights hang at 1.7).
const MIN_H := 2.1
## Height classes, lowest to tallest, as apex ranges at height scale 1.
const CLASS_NAMES := ["oppressive", "low", "medium", "high", "cathedral"]
const CLASS_RANGE := [[2.1, 2.5], [2.6, 3.3], [3.5, 4.8], [5.4, 7.2], [8.5, 11.5]]
const OPPRESSIVE := 0
const LOW := 1
const MEDIUM := 2
const HIGH := 3
const CATHEDRAL := 4
## Thickness of the outer shell in SOLID mode.
const SHELL := 0.3


## Plan every region. height_scale stretches heights above MIN_H (0.5 squashes
## them, 2.0 doubles them). Returns {regions: Array (one per room, same index),
## corridor: Dictionary}. Each region has: cls (class index), style, spring,
## rise, apex, cx, cy (centre in cells), ax, ay (half extents in cells, to the
## room's outer edge) and along_x (vault axis).
static func plan(d: Dictionary, height_scale := 1.0) -> Dictionary:
	var rng := DungeonRng.new((int(d.seed) ^ 0x5EA1C0DE) & DungeonRng.MASK32)
	var regions: Array = []
	for r in d.rooms:
		regions.append(_room_region(r, rng, height_scale))
	# corridors: one low, oppressive height per dungeon
	var ch := _scaled(rng.f(2.15, 2.6), height_scale)
	var corridor := {"cls": OPPRESSIVE, "style": FLAT, "spring": ch, "rise": 0.0, "apex": ch,
		"cx": 0.0, "cy": 0.0, "ax": 1.0, "ay": 1.0, "along_x": true}
	return {"regions": regions, "corridor": corridor}


static func _scaled(h: float, k: float) -> float:
	return MIN_H + maxf(0.0, h - MIN_H) * k


static func _weighted(rng: DungeonRng, classes: Array, weights: Array) -> int:
	var t := rng.raw()
	for i in classes.size():
		t -= weights[i]
		if t < 0.0:
			return classes[i]
	return classes[-1]


## Dome for round rooms, a mix for octagons, mostly flat or vaulted for rectangles.
static func _shape_style(r: Dictionary, rng: DungeonRng) -> String:
	var t := rng.raw()
	match r.shape:
		"ellipse":
			return DOME
		"oct":
			return DOME if t < 0.6 else (VAULT if t < 0.8 else FLAT)
	return FLAT if t < 0.5 else (VAULT if t < 0.85 else DOME)


static func _room_region(r: Dictionary, rng: DungeonRng, k: float) -> Dictionary:
	var cls := MEDIUM
	var style := FLAT
	match r.type:
		DungeonGenerator.BOSS:
			cls = CATHEDRAL
			style = DOME if (r.shape != "rect" or rng.chance(0.6)) else VAULT
		DungeonGenerator.SHRINE:
			cls = HIGH if rng.chance(0.7) else CATHEDRAL
			style = DOME
		DungeonGenerator.ENTRANCE:
			cls = _weighted(rng, [MEDIUM, HIGH], [0.6, 0.4])
			style = FLAT if rng.chance(0.5) else VAULT
		DungeonGenerator.TREASURE:
			cls = _weighted(rng, [OPPRESSIVE, LOW], [0.5, 0.5])
			style = VAULT if rng.chance(0.55) else FLAT
		DungeonGenerator.ELITE:
			cls = _weighted(rng, [MEDIUM, HIGH, CATHEDRAL], [0.45, 0.4, 0.15])
			style = _shape_style(r, rng)
		_:
			# combat rooms: the size class sets the range, harder rooms reach higher
			match r.arch:
				"s":
					cls = _weighted(rng, [OPPRESSIVE, LOW, MEDIUM], [0.4, 0.4, 0.2])
				"m":
					cls = _weighted(rng, [LOW, MEDIUM, HIGH], [0.3, 0.45, 0.25])
				_:
					cls = _weighted(rng, [MEDIUM, HIGH, CATHEDRAL], [0.3, 0.45, 0.25])
			if float(r.difficulty) > 0.7 and rng.chance(0.4):
				cls = mini(cls + 1, CATHEDRAL)
			style = _shape_style(r, rng)
	if r.grave:
		# crypts: low barrel vaults
		cls = _weighted(rng, [LOW, MEDIUM], [0.6, 0.4])
		style = VAULT
	if r.lake:
		# lake halls: tall domes over the water
		cls = maxi(cls, HIGH)
		style = DOME
	var rg: Array = CLASS_RANGE[cls]
	var apex := _scaled(rng.f(rg[0], rg[1]), k)
	var ax: float = r.w / 2.0 + 0.5
	var ay: float = r.h / 2.0 + 0.5
	var rise := 0.0
	if style == DOME:
		rise = minf(apex - MIN_H, minf(ax, ay) * rng.f(0.55, 0.95))
	elif style == VAULT:
		rise = minf(apex - MIN_H, minf(ax, ay) * rng.f(0.6, 1.0))
	return {"cls": cls, "style": style, "spring": apex - rise, "rise": rise, "apex": apex,
		"cx": float(r.cx), "cy": float(r.cy), "ax": ax, "ay": ay, "along_x": r.w >= r.h}


## The region covering cell c: its room, or the corridor region.
static func region_of(p: Dictionary, room_id: PackedInt32Array, c: int) -> Dictionary:
	var rid := room_id[c]
	return p.regions[rid] if rid >= 0 else p.corridor


## Ceiling height of a region at grid point (gx, gy), in cell coordinates
## (cell x spans gx = x - 0.5 .. x + 0.5).
static func height_at(reg: Dictionary, gx: float, gy: float) -> float:
	var rise: float = reg.rise
	if rise <= 0.0:
		return reg.spring
	var u: float = (gx - reg.cx) / reg.ax
	var v: float = (gy - reg.cy) / reg.ay
	var q := 0.0
	if reg.style == DOME:
		q = 1.0 - u * u - v * v
	elif reg.style == VAULT:
		q = 1.0 - (v * v if reg.along_x else u * u)
	return reg.spring + rise * sqrt(maxf(0.0, q))


## Downward-facing normal of the ceiling at (gx, gy). The grid's x and y map to
## world x and z.
static func normal_at(reg: Dictionary, gx: float, gy: float) -> Vector3:
	if float(reg.rise) <= 0.0:
		return Vector3.DOWN
	const E := 0.05
	var hx := (height_at(reg, gx + E, gy) - height_at(reg, gx - E, gy)) / (2.0 * E)
	var hz := (height_at(reg, gx, gy + E) - height_at(reg, gx, gy - E)) / (2.0 * E)
	return Vector3(hx, -1.0, hz).normalized()


## Heights of cell (x, y)'s four corners: (-,-), (+,-), (+,+), (-,+).
static func cell_corners(reg: Dictionary, x: int, y: int) -> PackedFloat32Array:
	return PackedFloat32Array([
		height_at(reg, x - 0.5, y - 0.5), height_at(reg, x + 0.5, y - 0.5),
		height_at(reg, x + 0.5, y + 0.5), height_at(reg, x - 0.5, y + 0.5)])
