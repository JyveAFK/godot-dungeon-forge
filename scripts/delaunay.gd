class_name Delaunay
extends RefCounted
## Bowyer-Watson Delaunay triangulation over 2D points given as [x, y] arrays
## (plain floats, so no Vector2 single-precision rounding).
## Returns unique undirected edges as [lo, hi] index pairs, in the same order
## as the JavaScript original (edge order feeds the seeded loop selection).


static func edges(pts: Array) -> Array:
	var n := pts.size()
	if n < 2:
		return []
	if n == 2:
		return [[0, 1]]
	# Points 0..n-1 are real; n, n+1, n+2 are the super-triangle.
	var px := PackedFloat64Array()
	var py := PackedFloat64Array()
	px.resize(n + 3)
	py.resize(n + 3)
	var min_x := 1e18
	var min_y := 1e18
	var max_x := -1e18
	var max_y := -1e18
	for i in n:
		var p: Array = pts[i]
		px[i] = float(p[0]) + fmod(i * 0.618033, 1.0) * 1e-3
		py[i] = float(p[1]) + fmod(i * 0.414213, 1.0) * 1e-3
		min_x = minf(min_x, px[i]); max_x = maxf(max_x, px[i])
		min_y = minf(min_y, py[i]); max_y = maxf(max_y, py[i])
	var dm := maxf(maxf(max_x - min_x, max_y - min_y), 1.0)
	var mx := (min_x + max_x) / 2.0
	var my := (min_y + max_y) / 2.0
	px[n] = mx - 30.0 * dm; py[n] = my - dm
	px[n + 1] = mx; py[n + 1] = my + 30.0 * dm
	px[n + 2] = mx + 30.0 * dm; py[n + 2] = my - dm

	# Triangle = [a, b, c, ccx, ccy, r2]
	var tris: Array = [_mk_tri(px, py, n, n + 1, n + 2)]
	for pi in n:
		var x := px[pi]
		var y := py[pi]
		var bad: Array = []
		var keep: Array = []
		for t in tris:
			var dx: float = x - t[3]
			var dy: float = y - t[4]
			if dx * dx + dy * dy < t[5]:
				bad.append(t)
			else:
				keep.append(t)
		var e_list: Array = []
		for t in bad:
			for e in 3:
				e_list.append([t[e], t[(e + 1) % 3]])
		var poly: Array = []
		for i in e_list.size():
			var shared := false
			var a: Array = e_list[i]
			for j in e_list.size():
				if i == j:
					continue
				var b: Array = e_list[j]
				if (a[0] == b[0] and a[1] == b[1]) or (a[0] == b[1] and a[1] == b[0]):
					shared = true
					break
			if not shared:
				poly.append(a)
		tris = keep
		for e in poly:
			tris.append(_mk_tri(px, py, e[0], e[1], pi))

	var seen := {}
	var out: Array = []
	for t in tris:
		if t[0] >= n or t[1] >= n or t[2] >= n:
			continue
		for e in 3:
			var a: int = t[e]
			var b: int = t[(e + 1) % 3]
			var lo := mini(a, b)
			var hi := maxi(a, b)
			var k := lo * 4096 + hi
			if not seen.has(k):
				seen[k] = true
				out.append([lo, hi])
	return out


static func _mk_tri(px: PackedFloat64Array, py: PackedFloat64Array, a: int, b: int, c: int) -> Array:
	var ax := px[a]; var ay := py[a]
	var bx := px[b]; var by := py[b]
	var cx := px[c]; var cy := py[c]
	var d := 2.0 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
	if absf(d) < 1e-12:
		return [a, b, c, 0.0, 0.0, INF]
	var a2 := ax * ax + ay * ay
	var b2 := bx * bx + by * by
	var c2 := cx * cx + cy * cy
	var ccx := (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d
	var ccy := (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d
	var r2 := (ax - ccx) * (ax - ccx) + (ay - ccy) * (ay - ccy)
	return [a, b, c, ccx, ccy, r2]
