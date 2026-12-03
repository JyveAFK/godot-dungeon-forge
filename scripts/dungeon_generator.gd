class_name DungeonGenerator
extends RefCounted
## Deterministic procedural dungeon generator (pure data, no rendering).
##
## Pipeline: scatter -> separate -> Delaunay -> MST + loops -> semantics
##           -> carve -> rasterize + BFS -> decorate.
## One DungeonRng stream is threaded through every stage, in the same order as
## the three.js original, so a given seed + settings rebuilds the same dungeon.
##
## Usage:
##   var d := DungeonGenerator.generate({"seed": 1337, "room_count": 42,
##       "loop_chance": 0.15, "decor_density": 0.6, "theme_key": "ancient"})
##   d.grid[y * d.W + x] == DungeonGenerator.FLOOR

const VOID := 0
const FLOOR := 1
const WALL := 2
const POOL := 3

const ENTRANCE := "entrance"
const COMBAT := "combat"
const ELITE := "elite"
const TREASURE := "treasure"
const SHRINE := "shrine"
const BOSS := "boss"

const NAME_C := ["Mal", "Vor", "Ash", "Ker", "Ul", "Dra", "Noth", "Zar", "Bel", "Mor", "Gol", "Ith"]
const NAME_D := ["goth", "ath", "ruk", "esh", "mir", "gul", "dan", "oth", "ek", "ash", "uzek", "arim"]


## params: seed (int), room_count (int), loop_chance (0..1), decor_density (0..1), theme_key (String)
static func generate(params: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var attempt := 0
	var seed_value: int = int(params.seed) & DungeonRng.MASK32
	var d: Dictionary = {}
	while attempt < 5:
		d = _try_generate(seed_value, params)
		if d.valid:
			break
		seed_value = (DungeonRng.imul(seed_value, 9301) + 49297) & DungeonRng.MASK32
		attempt += 1
	d.stats.gen_ms = (Time.get_ticks_usec() - t0) / 1000.0
	d.stats.attempts = attempt + 1
	return d


static func dungeon_name(rng: DungeonRng, th: Dictionary) -> String:
	return "The " + rng.pick(th.nameA) + " " + rng.pick(th.nameB) + " of " + rng.pick(NAME_C) + "’" + rng.pick(NAME_D)


## Stable sort of an int array by a key callable (GDScript's sort is not stable,
## JavaScript's is; ties must keep insertion order to stay seed-compatible).
static func _stable_sort(arr: Array, key: Callable) -> void:
	for i in range(1, arr.size()):
		var v = arr[i]
		var kv: float = key.call(v)
		var j := i - 1
		while j >= 0 and float(key.call(arr[j])) > kv:
			arr[j + 1] = arr[j]
			j -= 1
		arr[j + 1] = v


static func _shuffle(rng: DungeonRng, arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.i(0, i)
		var t = arr[i]
		arr[i] = arr[j]
		arr[j] = t


## Distance with V8's exact Math.hypot algorithm (scale by max, Kahan sum, sqrt * max).
## Plain sqrt(dx*dx + dy*dy) can differ in the last bit, which flips MST tie-breaks.
static func _hypot(ax: float, ay: float, bx: float, by: float) -> float:
	var x := absf(ax - bx)
	var y := absf(ay - by)
	var mx := maxf(x, y)
	if mx == 0.0:
		return 0.0
	var sum := 0.0
	var comp := 0.0
	for v in [x, y]:
		var n: float = v / mx
		var summand := n * n - comp
		var prelim := sum + summand
		comp = (prelim - sum) - summand
		sum = prelim
	return sqrt(sum) * mx


static func _try_generate(seed_value: int, params: Dictionary) -> Dictionary:
	var rng := DungeonRng.new(seed_value)
	var N: int = params.room_count
	var TH: Dictionary = DungeonThemes.get_theme(params.theme_key)
	var loop_chance: float = params.loop_chance
	var decor: float = params.decor_density

	# -- 1. scatter --
	var R := sqrt(N) * 4.6
	var rooms: Array = []
	var large: Array = []
	var CX := PackedFloat64Array(); CX.resize(N)
	var CY := PackedFloat64Array(); CY.resize(N)
	for i in N:
		var t := rng.raw()
		var w: int
		var h: int
		var arch: String
		if t < 0.45:
			arch = "s"; w = rng.i(5, 7); h = rng.i(5, 7)
		elif t < 0.85:
			arch = "m"; w = rng.i(8, 12); h = rng.i(8, 12)
		else:
			arch = "l"; w = rng.i(13, 18); h = rng.i(13, 18); large.append(i)
		var st := rng.raw()
		var shape := "rect" if st < 0.60 else ("ellipse" if st < 0.82 else "oct")
		var ang := rng.f(0.0, PI * 2.0)
		var rad := R * sqrt(rng.raw())
		CX[i] = cos(ang) * rad
		CY[i] = sin(ang) * rad
		rooms.append({
			"id": i, "cx": 0, "cy": 0, "w": w, "h": h, "arch": arch, "shape": shape,
			"sx0": CX[i], "sy0": CY[i], "type": COMBAT, "depth": 0, "difficulty": 0.2,
			"degree": 0, "lake": false, "grave": false,
		})
	while large.size() < 2:
		var j := rng.i(0, N - 1)
		if rooms[j].arch != "l":
			rooms[j].arch = "l"
			rooms[j].w = rng.i(13, 18)
			rooms[j].h = rng.i(13, 18)
			rooms[j].shape = "rect"
			large.append(j)

	# -- 2. separate --
	const PAD := 2.0
	var HW := PackedFloat64Array(); HW.resize(N)
	var HH := PackedFloat64Array(); HH.resize(N)
	for i in N:
		HW[i] = rooms[i].w / 2.0 + PAD / 2.0
		HH[i] = rooms[i].h / 2.0 + PAD / 2.0
	for _iter in 300:
		var moved := false
		for i in N:
			for j in range(i + 1, N):
				var ox := HW[i] + HW[j] - absf(CX[i] - CX[j])
				if ox <= 0.0:
					continue
				var oy := HH[i] + HH[j] - absf(CY[i] - CY[j])
				if oy <= 0.0:
					continue
				moved = true
				if ox < oy:
					var s := -1.0 if CX[i] <= CX[j] else 1.0
					CX[i] += s * ox / 2.0
					CX[j] -= s * ox / 2.0
				else:
					var s := -1.0 if CY[i] <= CY[j] else 1.0
					CY[i] += s * oy / 2.0
					CY[j] -= s * oy / 2.0
		if not moved:
			break
	for i in N:
		rooms[i].cx = DungeonRng.js_round(CX[i])
		rooms[i].cy = DungeonRng.js_round(CY[i])

	# -- 3. graph: Delaunay -> MST -> loops --
	var centers: Array = []
	for r in rooms:
		centers.append([float(r.cx), float(r.cy)])
	var del_edges: Array = Delaunay.edges(centers)
	if del_edges.is_empty():
		for i in N - 1:
			del_edges.append([i, i + 1])
	var elen := func(e: Array) -> float:
		return _hypot(centers[e[0]][0], centers[e[0]][1], centers[e[1]][0], centers[e[1]][1])

	var adj: Array = []
	for i in N:
		adj.append([])
	for idx in del_edges.size():
		var e: Array = del_edges[idx]
		var w: float = elen.call(e)
		adj[e[0]].append({"b": e[1], "w": w, "idx": idx})
		adj[e[1]].append({"b": e[0], "w": w, "idx": idx})
	var in_t := PackedByteArray(); in_t.resize(N)
	in_t[0] = 1
	var in_count := 1
	var mst_idx := {}
	while in_count < N:
		var best = null
		for a in N:
			if in_t[a] == 0:
				continue
			for e in adj[a]:
				if in_t[e.b] == 0 and (best == null or e.w < best.w):
					best = e
		if best == null:
			break
		in_t[best.b] = 1
		in_count += 1
		mst_idx[best.idx] = true
	if in_count < N:
		return {"valid": false, "stats": {}}

	var mst_len_sum := 0.0
	for i in mst_idx:
		mst_len_sum += elen.call(del_edges[i])
	var mst_mean := mst_len_sum / maxf(1.0, mst_idx.size())

	var edges: Array = []
	for idx in del_edges.size():
		var e: Array = del_edges[idx]
		if mst_idx.has(idx):
			edges.append({"a": e[0], "b": e[1], "is_loop": false, "is_critical": false})
		elif elen.call(e) < mst_mean * 2.2 and rng.chance(loop_chance):
			edges.append({"a": e[0], "b": e[1], "is_loop": true, "is_critical": false})
	for e in edges:
		rooms[e.a].degree += 1
		rooms[e.b].degree += 1

	# leaf guard: dungeons need dead ends - prune loop edges until >= 3 leaves
	if N >= 20:
		var leaf_count := 0
		for i in N:
			if rooms[i].degree == 1:
				leaf_count += 1
		while leaf_count < 3:
			var bi := -1
			var bs := -1.0
			for i in edges.size():
				var e: Dictionary = edges[i]
				if not e.is_loop:
					continue
				var s := (1 if rooms[e.a].degree == 2 else 0) + (1 if rooms[e.b].degree == 2 else 0)
				var L := _hypot(centers[e.a][0], centers[e.a][1], centers[e.b][0], centers[e.b][1])
				var score := s * 10000.0 + L
				if score > bs:
					bs = score
					bi = i
			if bi < 0:
				break
			var rm: Dictionary = edges[bi]
			rooms[rm.a].degree -= 1
			if rooms[rm.a].degree == 1:
				leaf_count += 1
			rooms[rm.b].degree -= 1
			if rooms[rm.b].degree == 1:
				leaf_count += 1
			edges.remove_at(bi)

	# -- 4. semantics before carving --
	var g_adj: Array = []
	for i in N:
		g_adj.append([])
	for i in edges.size():
		var e: Dictionary = edges[i]
		g_adj[e.a].append({"b": e.b, "i": i})
		g_adj[e.b].append({"b": e.a, "i": i})

	var boss := 0
	for i in range(1, N):
		if rooms[i].w * rooms[i].h > rooms[boss].w * rooms[boss].h:
			boss = i

	var dist_from := func(src: int) -> PackedInt32Array:
		var D := PackedInt32Array(); D.resize(N); D.fill(-1)
		D[src] = 0
		var q: Array = [src]
		var hd := 0
		while hd < q.size():
			var a: int = q[hd]; hd += 1
			for e in g_adj[a]:
				if D[e.b] < 0:
					D[e.b] = D[a] + 1
					q.append(e.b)
		return D
	var dB: PackedInt32Array = dist_from.call(boss)
	var entrance := -1
	var best_d := -1
	for i in N:
		if i != boss and rooms[i].degree == 1 and dB[i] > best_d:
			best_d = dB[i]; entrance = i
	if entrance < 0:
		for i in N:
			if i != boss and dB[i] > best_d:
				best_d = dB[i]; entrance = i

	var dE: PackedInt32Array = dist_from.call(entrance)
	var max_depth := 1
	for i in N:
		max_depth = maxi(max_depth, dE[i])
	for i in N:
		var r: Dictionary = rooms[i]
		r.depth = maxi(0, dE[i])
		r.difficulty = minf(1.0, 0.15 + 0.85 * (float(r.depth) / max_depth))
	rooms[entrance].type = ENTRANCE; rooms[entrance].difficulty = 0.0
	rooms[boss].type = BOSS; rooms[boss].difficulty = 1.0

	var par := PackedInt32Array(); par.resize(N); par.fill(-1)
	var pe := PackedInt32Array(); pe.resize(N); pe.fill(-1)
	if true:
		var q: Array = [entrance]
		var vis := PackedByteArray(); vis.resize(N)
		vis[entrance] = 1
		var hd := 0
		while hd < q.size():
			var a: int = q[hd]; hd += 1
			for e in g_adj[a]:
				if vis[e.b] == 0:
					vis[e.b] = 1; par[e.b] = a; pe[e.b] = e.i; q.append(e.b)
	var crit_list: Array = []  # insertion order matters (boss -> entrance)
	var crit_set := {}
	var crit_len := 0
	var cur := boss
	while cur != -1:
		crit_list.append(cur); crit_set[cur] = true
		if pe[cur] >= 0:
			edges[pe[cur]].is_critical = true
			crit_len += 1
		if cur == entrance:
			break
		cur = par[cur]

	var leaves: Array = []
	for i in N:
		if i != entrance and i != boss and rooms[i].degree == 1:
			leaves.append(i)
	_stable_sort(leaves, func(i): return -rooms[i].depth)
	for k in mini(4, leaves.size()):
		rooms[leaves[k]].type = TREASURE

	var shrine_c: Array = []
	for i in N:
		var r: Dictionary = rooms[i]
		if r.type == COMBAT and not crit_set.has(i) and r.depth > max_depth * 0.3 and r.depth < max_depth * 0.85:
			shrine_c.append(i)
	var k2 := 0
	while k2 < 2 and shrine_c.size() > 0:
		var j: int = shrine_c.pop_at(rng.i(0, shrine_c.size() - 1))
		rooms[j].type = SHRINE
		k2 += 1
	var elite_c: Array = []
	for i in crit_list:
		var r: Dictionary = rooms[i]
		if r.type == COMBAT and r.depth >= max_depth * 0.55 and r.depth <= max_depth * 0.85:
			elite_c.append(i)
	_stable_sort(elite_c, func(i): return rooms[i].depth)
	for k in mini(2, elite_c.size()):
		rooms[elite_c[elite_c.size() - 1 - k]].type = ELITE

	# -- 4.5 theme room mutations --
	if DungeonThemes.flag(TH, "lakes"):
		var lc: Array = []
		for i in N:
			var r: Dictionary = rooms[i]
			if (r.type == COMBAT or r.type == ELITE) and mini(r.w, r.h) >= 9:
				lc.append(i)
		var k := 0
		while k < 2 and lc.size() > 0:
			rooms[lc.pop_at(rng.i(0, lc.size() - 1))].lake = true
			k += 1
	if DungeonThemes.flag(TH, "graveyards"):
		var gc: Array = []
		for i in N:
			var r: Dictionary = rooms[i]
			if r.type == COMBAT and r.shape != "ellipse" and mini(r.w, r.h) >= 8:
				gc.append(i)
		var k := 0
		while k < 3 and gc.size() > 0:
			rooms[gc.pop_at(rng.i(0, gc.size() - 1))].grave = true
			k += 1

	# -- 5. carve + rasterize --
	var min_x := 1000000000
	var min_y := 1000000000
	var max_x := -1000000000
	var max_y := -1000000000
	for r in rooms:
		min_x = mini(min_x, r.cx - ceili(r.w / 2.0)); max_x = maxi(max_x, r.cx + ceili(r.w / 2.0))
		min_y = mini(min_y, r.cy - ceili(r.h / 2.0)); max_y = maxi(max_y, r.cy + ceili(r.h / 2.0))
	const PADG := 5
	var off_x := PADG - min_x
	var off_y := PADG - min_y
	var W := (max_x - min_x) + PADG * 2 + 1
	var H := (max_y - min_y) + PADG * 2 + 1
	for r in rooms:
		r.cx += off_x; r.cy += off_y; r.sx0 += off_x; r.sy0 += off_y

	var grid := PackedByteArray(); grid.resize(W * H)
	var room_id := PackedInt32Array(); room_id.resize(W * H); room_id.fill(-1)
	var corridor := PackedByteArray(); corridor.resize(W * H)

	for r in rooms:
		var rx: float = r.w / 2.0
		var ry: float = r.h / 2.0
		var sh: String = r.shape
		var ch := minf(rx, ry) * 0.55
		var irx2 := 1.0 / (rx * rx)
		var iry2 := 1.0 / (ry * ry)
		var y0 := maxi(0, floori(r.cy - ry))
		var y1 := mini(H - 1, ceili(r.cy + ry))
		var x0 := maxi(0, floori(r.cx - rx))
		var x1 := mini(W - 1, ceili(r.cx + rx))
		for y in range(y0, y1 + 1):
			var dy := float(y - r.cy)
			var ady := absf(dy)
			if ady > ry:
				continue
			for x in range(x0, x1 + 1):
				var dx := float(x - r.cx)
				var adx := absf(dx)
				if adx > rx:
					continue
				var ok := true
				if sh == "ellipse":
					ok = dx * dx * irx2 + dy * dy * iry2 <= 1.0
				elif sh == "oct":
					ok = adx <= rx - ch or ady <= ry - ch or (adx - (rx - ch)) + (ady - (ry - ch)) <= ch
				if ok:
					grid[y * W + x] = FLOOR
					room_id[y * W + x] = r.id

	for e in edges:
		var A: Dictionary = rooms[e.a]
		var B: Dictionary = rooms[e.b]
		var w := 3 if e.is_critical else 2
		if not e.is_critical and (A.type == TREASURE or B.type == TREASURE) and rng.chance(0.4):
			w = 1
		var dx: int = absi(A.cx - B.cx)
		var dy: int = absi(A.cy - B.cy)
		var ov_x := minf(A.cx + A.w / 2.0, B.cx + B.w / 2.0) - maxf(A.cx - A.w / 2.0, B.cx - B.w / 2.0)
		var ov_y := minf(A.cy + A.h / 2.0, B.cy + B.h / 2.0) - maxf(A.cy - A.h / 2.0, B.cy - B.h / 2.0)
		if ov_x >= w + 2 and dy > 0:
			var x := DungeonRng.js_round((maxf(A.cx - A.w / 2.0, B.cx - B.w / 2.0) + minf(A.cx + A.w / 2.0, B.cx + B.w / 2.0)) / 2.0)
			_line(grid, corridor, W, H, A.cy, B.cy, x, w, false)
		elif ov_y >= w + 2 and dx > 0:
			var y := DungeonRng.js_round((maxf(A.cy - A.h / 2.0, B.cy - B.h / 2.0) + minf(A.cy + A.h / 2.0, B.cy + B.h / 2.0)) / 2.0)
			_line(grid, corridor, W, H, A.cx, B.cx, y, w, true)
		elif rng.chance(0.5):
			_line(grid, corridor, W, H, A.cx, B.cx, A.cy, w, true)
			_line(grid, corridor, W, H, A.cy, B.cy, B.cx, w, false)
		else:
			_line(grid, corridor, W, H, A.cy, B.cy, A.cx, w, false)
			_line(grid, corridor, W, H, A.cx, B.cx, B.cy, w, true)

	for y in H:
		for x in W:
			if grid[y * W + x] != FLOOR:
				continue
			for ny in range(maxi(0, y - 1), mini(H - 1, y + 1) + 1):
				for nx in range(maxi(0, x - 1), mini(W - 1, x + 1) + 1):
					if grid[ny * W + nx] == VOID:
						grid[ny * W + nx] = WALL

	var doorway := PackedByteArray(); doorway.resize(W * H)
	for y in H:
		for x in W:
			var c := y * W + x
			if corridor[c] == 0:
				continue
			if (x < W - 1 and room_id[c + 1] >= 0) or (x > 0 and room_id[c - 1] >= 0) \
					or (y < H - 1 and room_id[c + W] >= 0) or (y > 0 and room_id[c - W] >= 0):
				doorway[c] = 1

	# -- 5.5 theme carving: liquid pockets, frozen lakes, arches --
	var pools: Array = []  # Array of Vector2i
	var tp = TH.pools
	if tp != null and tp.amount > 0:
		var cand: Array = []
		for y in range(1, H - 1):
			for x in range(1, W - 1):
				var c := y * W + x
				if grid[c] != WALL or _near(doorway, W, H, x, y, 2):
					continue
				var nf := 0
				if grid[c + 1] == FLOOR: nf += 1
				if grid[c - 1] == FLOOR: nf += 1
				if grid[c + W] == FLOOR: nf += 1
				if grid[c - W] == FLOOR: nf += 1
				if nf == 1:
					cand.append(Vector2i(x, y))
		_shuffle(rng, cand)
		var target := DungeonRng.js_round(cand.size() * float(tp.amount))
		for s in cand:
			if pools.size() >= target:
				break
			var close := false
			for p in pools:
				if maxi(absi(p.x - s.x), absi(p.y - s.y)) < 3:
					close = true
					break
			if close:
				continue
			grid[s.y * W + s.x] = POOL
			pools.append(s)
		for p in pools:
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					var nx: int = p.x + ox
					var ny: int = p.y + oy
					if nx >= 0 and ny >= 0 and nx < W and ny < H and grid[ny * W + nx] == VOID:
						grid[ny * W + nx] = WALL

	# Interior liquid pits: single floor cells sunk into lava/water/miasma.
	if tp != null and int(tp.get("pits", 0)) > 0:
		for r in rooms:
			if (r.type != COMBAT and r.type != ELITE) or r.lake or r.grave:
				continue
			var n := mini(int(tp.pits), floori(r.w * r.h / 45.0) + 1)
			var guard := 0
			while n > 0:
				guard += 1
				if guard > 40:
					break
				var x := rng.i(floori(r.cx - r.w / 2.0) + 2, ceili(r.cx + r.w / 2.0) - 2)
				var y := rng.i(floori(r.cy - r.h / 2.0) + 2, ceili(r.cy + r.h / 2.0) - 2)
				if not (x >= 0 and y >= 0 and x < W and y < H):
					continue
				var c := y * W + x
				if room_id[c] != r.id or grid[c] != FLOOR or doorway[c] != 0:
					continue
				var ok := _all_floor_3x3(grid, W, H, x, y)
				if ok:
					for p in pools:
						if maxi(absi(p.x - x), absi(p.y - y)) < 4:
							ok = false
							break
				if not ok:
					continue
				grid[c] = POOL
				pools.append(Vector2i(x, y))
				n -= 1

	# Frozen lakes: interior floor cells stay walkable but render as ice.
	var lake_mask := PackedByteArray(); lake_mask.resize(W * H)
	var lake_cells: Array = []
	for r in rooms:
		if not r.lake:
			continue
		for y in range(floori(r.cy - r.h / 2.0) + 2, ceili(r.cy + r.h / 2.0) - 2 + 1):
			for x in range(floori(r.cx - r.w / 2.0) + 2, ceili(r.cx + r.w / 2.0) - 2 + 1):
				if not (x >= 0 and y >= 0 and x < W and y < H):
					continue
				var c := y * W + x
				if room_id[c] != r.id or grid[c] != FLOOR or doorway[c] != 0:
					continue
				if _all_floor_3x3(grid, W, H, x, y):
					lake_mask[c] = 1
					lake_cells.append(Vector2i(x, y))

	# Doorway arches: one frame per straight opening between a corridor and a room.
	# Deliberate fix over the JS original, which picked the run axis from the first
	# room neighbour it found (east/west before north/south) and never checked the
	# frame's ends. Corridor cells that run alongside a room, or that turn the corner
	# into it, then got frames standing in the open floor and turned along the
	# corridor. Here a run only grows over doorway cells that face the room on the
	# same side, and an arch is kept only when both posts land on non-floor cells,
	# so every frame sits in a gap in a wall, across the way in. This uses no RNG,
	# so everything else stays seed-identical to the original.
	var arches: Array = []
	if true:
		var aseen := PackedByteArray(); aseen.resize(W * H)
		var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
		for y in H:
			for x in W:
				var c := y * W + x
				if doorway[c] == 0 or aseen[c] != 0:
					continue
				for r: Vector2i in dirs:
					if not _is_room(room_id, W, H, x + r.x, y + r.y):
						continue
					var px := 1 if r.y != 0 else 0
					var py := 1 if r.x != 0 else 0
					var x0 := x; var y0 := y; var x1 := x; var y1 := y
					while _door_run(doorway, aseen, room_id, W, H, x0 - px, y0 - py, r):
						x0 -= px; y0 -= py
					while _door_run(doorway, aseen, room_id, W, H, x1 + px, y1 + py, r):
						x1 += px; y1 += py
					var length := absi(x1 - x0) + absi(y1 - y0) + 1
					if length > 3 or not _solid(grid, W, H, x0 - px, y0 - py) or not _solid(grid, W, H, x1 + px, y1 + py):
						continue
					var ax := x0; var ay := y0
					while true:
						aseen[ay * W + ax] = 1
						if ax == x1 and ay == y1:
							break
						ax += px; ay += py
					arches.append({"x": (x0 + x1) / 2.0, "y": (y0 + y1) / 2.0, "px": px, "py": py, "len": length})
					break
				aseen[c] = 1

	# -- 6. BFS field + validation --
	var total := W * H
	var bfs := PackedInt32Array(); bfs.resize(total); bfs.fill(-1)
	var ei: int = rooms[entrance].cy * W + rooms[entrance].cx
	var floor_total := grid.count(FLOOR)
	var reach := 0
	var max_bfs := 0
	if grid[ei] == FLOOR:
		var q := PackedInt32Array(); q.resize(floor_total)
		var qh := 0
		var qt := 0
		q[qt] = ei; qt += 1
		bfs[ei] = 0
		reach = 1
		while qh < qt:
			var cc := q[qh]; qh += 1
			var x := cc % W
			var b := bfs[cc] + 1
			for n in [cc - 1 if x > 0 else -1, cc + 1 if x < W - 1 else -1, cc - W if cc >= W else -1, cc + W if cc < total - W else -1]:
				if n >= 0 and grid[n] == FLOOR and bfs[n] < 0:
					bfs[n] = b; q[qt] = n; qt += 1; reach += 1
		max_bfs = bfs[q[qt - 1]]  # FIFO: last enqueued cell is farthest
	var valid := reach == floor_total and floor_total > 0

	# -- 7. decoration (pure data) --
	var props: Array = []
	var spawns: Array = []
	var occ := PackedByteArray(); occ.resize(W * H)
	for r in rooms:
		var cix: int = r.cy * W + r.cx
		if r.type == ENTRANCE:
			_put(props, occ, W, "ring", r.cx, r.cy, 0.0, 1.0, r.id)
		if r.type == BOSS:
			_put(props, occ, W, "bossCrystal", r.cx, r.cy, rng.f(0, 6.28), 1.0, r.id)
			var rr := maxf(2.5, mini(r.w, r.h) / 2.0 - 2.0)
			var a0 := rng.f(0, 1)
			for k in 6:
				var a := a0 + k * PI / 3.0
				var bx := DungeonRng.js_round(r.cx + cos(a) * rr)
				var by := DungeonRng.js_round(r.cy + sin(a) * rr)
				if _in(W, H, bx, by) and grid[by * W + bx] == FLOOR and occ[by * W + bx] == 0 and not _near(doorway, W, H, bx, by, 1):
					_put(props, occ, W, "brazier", bx, by, 0.0, 1.0, r.id)
		if r.type == TREASURE and grid[cix] == FLOOR:
			_put(props, occ, W, "chest", r.cx, r.cy, rng.i(0, 3) * PI / 2.0, 1.0, r.id)
		if r.type == SHRINE and grid[cix] == FLOOR:
			_put(props, occ, W, "shrineCrystal", r.cx, r.cy, rng.f(0, 6.28), 1.0, r.id)

		if (r.type == COMBAT or r.type == ELITE) and mini(r.w, r.h) >= 10 and r.shape != "ellipse" and not r.grave and not r.lake:
			var step := 4 if mini(r.w, r.h) >= 14 else 3
			var y := ceili(r.cy - r.h / 2.0) + 2
			while y <= r.cy + r.h / 2.0 - 2:
				var x := ceili(r.cx - r.w / 2.0) + 2
				while x <= r.cx + r.w / 2.0 - 2:
					if (x - r.cx) % step == 0 and (y - r.cy) % step == 0 and not (x == r.cx and y == r.cy):
						if _all_floor_3x3(grid, W, H, x, y) and occ[y * W + x] == 0 and not _near(doorway, W, H, x, y, 2):
							_put(props, occ, W, "pillar", x, y, 0.0, rng.f(0.94, 1.06), r.id)
					x += 1
				y += 1
		if r.grave:
			var gy := ceili(r.cy - r.h / 2.0) + 2
			while gy <= r.cy + r.h / 2.0 - 2:
				var gx := ceili(r.cx - r.w / 2.0) + 2
				while gx <= r.cx + r.w / 2.0 - 2:
					if not (absi(gx - r.cx) <= 1 and absi(gy - r.cy) <= 1):
						if _all_floor_3x3(grid, W, H, gx, gy) and occ[gy * W + gx] == 0 and not _near(doorway, W, H, gx, gy, 2) and rng.chance(0.8):
							_put(props, occ, W, "grave", gx, gy, rng.f(-0.3, 0.3), rng.f(0.85, 1.15), r.id)
					gx += 2
				gy += 2
			if mini(r.w, r.h) >= 10 and grid[cix] == FLOOR and occ[cix] == 0:
				_put(props, occ, W, "sarco", r.cx, r.cy, 0.0 if rng.chance(0.5) else PI / 2.0, 1.0, r.id)
			for _cd in 4:
				var x := rng.i(floori(r.cx - r.w / 2.0) + 1, ceili(r.cx + r.w / 2.0) - 1)
				var y := rng.i(floori(r.cy - r.h / 2.0) + 1, ceili(r.cy + r.h / 2.0) - 1)
				if _in(W, H, x, y) and room_id[y * W + x] == r.id and grid[y * W + x] == FLOOR and occ[y * W + x] == 0:
					_put(props, occ, W, "candle", x, y, 0.0, rng.f(0.85, 1.2), r.id)
		if r.type == COMBAT or r.type == ELITE or r.type == BOSS:
			var area := 0
			for y in range(floori(r.cy - r.h / 2.0), ceili(r.cy + r.h / 2.0) + 1):
				for x in range(floori(r.cx - r.w / 2.0), ceili(r.cx + r.w / 2.0) + 1):
					if _in(W, H, x, y) and room_id[y * W + x] == r.id:
						area += 1
			var count := DungeonRng.js_round((area / 18.0) * (0.5 + r.difficulty))
			if r.type == ELITE:
				count = maxi(2, DungeonRng.js_round(count * 0.6))
			if r.type == BOSS:
				count = rng.i(2, 3)
			var tier := 3 if r.type == ELITE else maxi(1, ceili(r.difficulty * 3.0))
			var guard := 0
			while count > 0:
				guard += 1
				if guard > 220:
					break
				var x := rng.i(floori(r.cx - r.w / 2.0) + 1, ceili(r.cx + r.w / 2.0) - 1)
				var y := rng.i(floori(r.cy - r.h / 2.0) + 1, ceili(r.cy + r.h / 2.0) - 1)
				if not _in(W, H, x, y):
					continue
				var c := y * W + x
				if room_id[c] == r.id and grid[c] == FLOOR and occ[c] == 0 and doorway[c] == 0 and lake_mask[c] == 0:
					spawns.append({"x": x, "y": y, "tier": tier, "room_id": r.id})
					occ[c] = 1
					count -= 1

	var torch_cand: Array = []
	for y in H:
		for x in W:
			var c := y * W + x
			if grid[c] != WALL:
				continue
			var d := _floor_dir(grid, W, H, x, y)
			if d != Vector2i.ZERO:
				torch_cand.append({"x": x, "y": y, "dx": d.x, "dy": d.y})
	_shuffle(rng, torch_cand)
	var torches: Array = []
	for cnd in torch_cand:
		var ok := true
		for t in torches:
			if maxi(absi(t.x - cnd.x), absi(t.y - cnd.y)) < 4:
				ok = false
				break
		if ok:
			torches.append(cnd)
	for y in H:
		for x in W:
			var c := y * W + x
			if grid[c] != FLOOR or occ[c] != 0 or doorway[c] != 0 or lake_mask[c] != 0:
				continue
			var rid := room_id[c]
			var diff: float = rooms[rid].difficulty if rid >= 0 else 0.5
			var p := decor * 0.045 * (1.25 - 0.6 * diff)
			if corridor[c] != 0:
				p *= 0.45
			if rng.chance(p):
				var rot := rng.f(0, 6.28)
				var sc := rng.f(0.6, 1.35)
				props.append({"kind": "debris", "x": x, "y": y, "rot": rot, "scale": sc, "room_id": rid, "v": rng.i(0, 2)})

	# -- 7.5 theme prop sweeps --
	if DungeonThemes.flag(TH, "icicles"):
		for y in H:
			for x in W:
				if grid[y * W + x] != WALL:
					continue
				var d := _floor_dir(grid, W, H, x, y)
				if d != Vector2i.ZERO and rng.chance(0.06 + 0.08 * decor):
					var rot := rng.f(0, 6.28)
					props.append({"kind": "icicle", "x": x, "y": y, "dx": d.x, "dy": d.y, "rot": rot, "scale": rng.f(0.7, 1.3)})
		for lc in lake_cells:
			if rng.chance(0.05):
				var rot := rng.f(0, 6.28)
				props.append({"kind": "shardIce", "x": lc.x, "y": lc.y, "rot": rot, "scale": rng.f(0.6, 1.2)})
	if DungeonThemes.flag(TH, "roots"):
		var sites: Array = []
		for y in range(1, H - 1):
			for x in range(1, W - 1):
				if grid[y * W + x] != WALL:
					continue
				var d := _floor_dir(grid, W, H, x, y)
				if d != Vector2i.ZERO and room_id[(y + d.y) * W + x + d.x] >= 0:
					sites.append({"x": x, "y": y, "dx": d.x, "dy": d.y})
		_shuffle(rng, sites)
		var breaches: Array = []
		for s in sites:
			if breaches.size() >= 5:
				break
			var close := false
			for b in breaches:
				if maxi(absi(b.x - s.x), absi(b.y - s.y)) < 7:
					close = true
					break
			if not close:
				breaches.append(s)
		var moss_mask := PackedByteArray(); moss_mask.resize(W * H)
		for b in breaches:
			props.append({"kind": "roots", "x": b.x, "y": b.y, "dx": b.dx, "dy": b.dy, "rot": 0.0, "scale": rng.f(0.9, 1.2)})
			for oy in range(-2, 3):
				for ox in range(-2, 3):
					var nx: int = b.x + ox
					var ny: int = b.y + oy
					if not _in(W, H, nx, ny):
						continue
					var c := ny * W + nx
					if grid[c] == FLOOR and moss_mask[c] == 0 and rng.chance(0.75):
						moss_mask[c] = 1
						var rot := rng.f(0, 6.28)
						props.append({"kind": "moss", "x": nx, "y": ny, "rot": rot, "scale": rng.f(0.7, 1.4)})
		for y in H:
			for x in W:
				var c := y * W + x
				if grid[c] != FLOOR or moss_mask[c] != 0 or lake_mask[c] != 0:
					continue
				var nw := 0
				if x < W - 1 and grid[c + 1] == WALL: nw += 1
				if x > 0 and grid[c - 1] == WALL: nw += 1
				if y < H - 1 and grid[c + W] == WALL: nw += 1
				if y > 0 and grid[c - W] == WALL: nw += 1
				if nw > 0 and rng.chance(0.12 * decor):
					moss_mask[c] = 1
					var rot := rng.f(0, 6.28)
					props.append({"kind": "moss", "x": x, "y": y, "rot": rot, "scale": rng.f(0.6, 1.3)})
	if DungeonThemes.flag(TH, "bones"):
		for y in H:
			for x in W:
				var c := y * W + x
				if grid[c] != FLOOR or occ[c] != 0 or doorway[c] != 0 or corridor[c] != 0:
					continue
				var rid := room_id[c]
				if rid >= 0 and rooms[rid].depth > 1 and rng.chance(0.018 + 0.02 * decor):
					var rot := rng.f(0, 6.28)
					props.append({"kind": "bones", "x": x, "y": y, "rot": rot, "scale": rng.f(0.8, 1.2), "room_id": rid})
	# liquid veins: crack decals anchored to pool edges / lake shores
	var DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	if tp != null and (tp.mode == 0 or tp.mode == 3):
		var pv := 0.8 if tp.mode == 0 else 0.45
		for p in pools:
			for dv in DIRS:
				var nx: int = p.x + dv.x
				var ny: int = p.y + dv.y
				if not _in(W, H, nx, ny) or grid[ny * W + nx] != FLOOR:
					continue
				if rng.chance(pv):
					var rot := rng.f(0, 6.28)
					props.append({"kind": "crack", "x": nx, "y": ny, "dx": dv.x, "dy": dv.y, "rot": rot, "scale": rng.f(0.9, 1.5)})
	if DungeonThemes.flag(TH, "lakes"):
		for lc in lake_cells:
			for dv in DIRS:
				var nx: int = lc.x + dv.x
				var ny: int = lc.y + dv.y
				if not _in(W, H, nx, ny):
					continue
				var c2 := ny * W + nx
				if grid[c2] != FLOOR or lake_mask[c2] != 0:
					continue
				if rng.chance(0.3):
					var rot := rng.f(0, 6.28)
					props.append({"kind": "crack", "x": nx, "y": ny, "dx": dv.x, "dy": dv.y, "rot": rot, "scale": rng.f(0.7, 1.2), "ice": true})
	for r in rooms:
		if r.type != ELITE and r.type != BOSS:
			continue
		var cand: Array = []
		for y in range(floori(r.cy - r.h / 2.0) - 1, ceili(r.cy + r.h / 2.0) + 1 + 1):
			for x in range(floori(r.cx - r.w / 2.0) - 1, ceili(r.cx + r.w / 2.0) + 1 + 1):
				if not _in(W, H, x, y) or grid[y * W + x] != WALL:
					continue
				var d := _floor_dir(grid, W, H, x, y)
				if d != Vector2i.ZERO and room_id[(y + d.y) * W + x + d.x] == r.id:
					cand.append({"x": x, "y": y, "dx": d.x, "dy": d.y})
		_shuffle(rng, cand)
		var placed: Array = []
		var limit := 4 if r.type == BOSS else 2
		for s in cand:
			if placed.size() >= limit:
				break
			var close := false
			for p in placed:
				if maxi(absi(p.x - s.x), absi(p.y - s.y)) < 4:
					close = true
					break
			if not close:
				placed.append(s)
				props.append({"kind": "banner", "x": s.x, "y": s.y, "dx": s.dx, "dy": s.dy, "rot": 0.0, "scale": 1.0})

	var loops := 0
	for e in edges:
		if e.is_loop:
			loops += 1
	return {
		"valid": valid, "params": params, "seed": seed_value, "name": dungeon_name(rng, TH),
		"W": W, "H": H, "grid": grid, "room_id": room_id, "corridor": corridor, "doorway": doorway,
		"bfs": bfs, "max_bfs": max_bfs,
		"rooms": rooms, "edges": edges, "entrance": entrance, "boss": boss, "max_depth": max_depth,
		"props": props, "spawns": spawns, "torches": torches, "pools": pools,
		"lake_cells": lake_cells, "lake_mask": lake_mask, "arches": arches,
		"stats": {"rooms": N, "edges": edges.size(), "loops": loops, "crit_len": crit_len,
			"floor_tiles": floor_total, "reach": reach, "gen_ms": 0.0, "attempts": 1},
	}


## Stamp a 1-3 cell wide corridor line (horizontal: a..b along x at `fixed` y).
## Packed arrays are passed by reference, so this writes into the caller's grid.
static func _line(grid: PackedByteArray, corridor: PackedByteArray, W: int, H: int,
		a: int, b: int, fixed: int, w: int, horizontal: bool) -> void:
	var o: Array = [0] if w == 1 else ([0, 1] if w == 2 else [-1, 0, 1])
	for t in range(mini(a, b), maxi(a, b) + 1):
		for k in o:
			var x: int = t if horizontal else fixed + k
			var y: int = fixed + k if horizontal else t
			if x >= 0 and y >= 0 and x < W and y < H and grid[y * W + x] != FLOOR:
				grid[y * W + x] = FLOOR
				corridor[y * W + x] = 1


static func _put(props: Array, occ: PackedByteArray, W: int, kind: String, x: int, y: int,
		rot: float, scale: float, rid: int) -> void:
	props.append({"kind": kind, "x": x, "y": y, "rot": rot, "scale": scale, "room_id": rid})
	occ[y * W + x] = 1


static func _in(W: int, H: int, x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < W and y < H


static func _is_room(room_id: PackedInt32Array, W: int, H: int, x: int, y: int) -> bool:
	return _in(W, H, x, y) and room_id[y * W + x] >= 0


## A cell can extend a doorway run if it is an unclaimed doorway that faces the room on side r.
static func _door_run(doorway: PackedByteArray, aseen: PackedByteArray, room_id: PackedInt32Array,
		W: int, H: int, x: int, y: int, r: Vector2i) -> bool:
	return _in(W, H, x, y) and doorway[y * W + x] != 0 and aseen[y * W + x] == 0 \
			and _is_room(room_id, W, H, x + r.x, y + r.y)


## True for in-bounds cells that are not walkable floor (wall, void or pool): a post can stand there.
static func _solid(grid: PackedByteArray, W: int, H: int, x: int, y: int) -> bool:
	return _in(W, H, x, y) and grid[y * W + x] != FLOOR


static func _near(doorway: PackedByteArray, W: int, H: int, x: int, y: int, d: int) -> bool:
	for oy in range(-d, d + 1):
		for ox in range(-d, d + 1):
			var nx := x + ox
			var ny := y + oy
			if nx >= 0 and ny >= 0 and nx < W and ny < H and doorway[ny * W + nx] != 0:
				return true
	return false


## True when the 3x3 block around (x, y) is all FLOOR (out of bounds counts as not floor).
static func _all_floor_3x3(grid: PackedByteArray, W: int, H: int, x: int, y: int) -> bool:
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			var nx := x + ox
			var ny := y + oy
			if nx < 0 or ny < 0 or nx >= W or ny >= H or grid[ny * W + nx] != FLOOR:
				return false
	return true


## Direction from a wall cell to its first adjacent floor cell (+x, -x, +y, -y), or ZERO.
static func _floor_dir(grid: PackedByteArray, W: int, H: int, x: int, y: int) -> Vector2i:
	var c := y * W + x
	if x < W - 1 and grid[c + 1] == FLOOR: return Vector2i(1, 0)
	if x > 0 and grid[c - 1] == FLOOR: return Vector2i(-1, 0)
	if y < H - 1 and grid[c + W] == FLOOR: return Vector2i(0, 1)
	if y > 0 and grid[c - W] == FLOOR: return Vector2i(0, -1)
	return Vector2i.ZERO
