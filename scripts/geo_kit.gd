class_name GeoKit
extends RefCounted
## Procedural geometry kit: every prop is built from code, nothing loaded from disk.
##
## Geometry is assembled as non-indexed triangle soup in a small Geo buffer.
## Primitives orient their own triangles against an outward hint, so winding is
## always right; `to_mesh()` converts to Godot's clockwise-front convention.


class Geo:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()

	## Add a triangle (counter-clockwise front, three.js style) with per-vertex normals.
	func tri(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
			ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO) -> void:
		v.append(a); v.append(b); v.append(c)
		n.append(na); n.append(nb); n.append(nc)
		uv.append(ua); uv.append(ub); uv.append(uc)

	## Add a triangle facing `outward` with flat normal (skips degenerate triangles).
	func tri_flat(a: Vector3, b: Vector3, c: Vector3, outward: Vector3,
			ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO) -> void:
		var fn := (b - a).cross(c - a)
		if fn.length_squared() < 1e-14:
			return
		if fn.dot(outward) < 0.0:
			fn = -fn
			tri(a, c, b, fn.normalized(), fn.normalized(), fn.normalized(), ua, uc, ub)
		else:
			tri(a, b, c, fn.normalized(), fn.normalized(), fn.normalized(), ua, ub, uc)

	## Add a smooth-shaded triangle, oriented so its face agrees with the vertex normals.
	func tri_smooth(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
			ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO) -> void:
		var fn := (b - a).cross(c - a)
		if fn.length_squared() < 1e-14:
			return
		if fn.dot(na + nb + nc) < 0.0:
			tri(a, c, b, na, nc, nb, ua, uc, ub)
		else:
			tri(a, b, c, na, nb, nc, ua, ub, uc)

	func append(o: Geo) -> void:
		v.append_array(o.v); n.append_array(o.n); uv.append_array(o.uv)


## Basis from XYZ Euler angles, matching three.js Euler order 'XYZ' (Rx * Ry * Rz).
static func euler_xyz(r: Vector3) -> Basis:
	return Basis(Vector3.RIGHT, r.x) * Basis(Vector3.UP, r.y) * Basis(Vector3.BACK, r.z)


## Copy of `g` transformed: translate(pos) * rotate(rot XYZ) * scale(scl).
static func xg(g: Geo, pos := Vector3.ZERO, rot := Vector3.ZERO, scl := Vector3.ONE) -> Geo:
	var b := euler_xyz(rot) * Basis.from_scale(scl)
	var nb := b.inverse().transposed()
	var o := Geo.new()
	o.v.resize(g.v.size()); o.n.resize(g.n.size())
	for i in g.v.size():
		o.v[i] = b * g.v[i] + pos
		o.n[i] = (nb * g.n[i]).normalized()
	o.uv = g.uv.duplicate()
	return o


static func merge(list: Array) -> Geo:
	var o := Geo.new()
	for g in list:
		o.append(g)
	return o


static func to_mesh(g: Geo) -> ArrayMesh:
	# Godot treats clockwise triangles as front faces: swap the 2nd and 3rd vertex.
	var cnt := g.v.size()
	var v := PackedVector3Array(); v.resize(cnt)
	var n := PackedVector3Array(); n.resize(cnt)
	var uv := PackedVector2Array(); uv.resize(cnt)
	for t in range(0, cnt, 3):
		for k in 3:
			var src: int = t + ([0, 2, 1][k] as int)
			v[t + k] = g.v[src]; n[t + k] = g.n[src]; uv[t + k] = g.uv[src]
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TEX_UV] = uv
	var m := ArrayMesh.new()
	if cnt > 0:
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


# ---------------------------------------------------------------- primitives

## Flat triangle soup with the original's planar UV projection (bgFromTris).
static func from_tris(pts: PackedVector3Array, center := Vector3.ZERO) -> Geo:
	var g := Geo.new()
	for t in range(0, pts.size(), 3):
		var a := pts[t]; var b := pts[t + 1]; var c := pts[t + 2]
		var fn := (b - a).cross(c - a)
		if fn.length_squared() < 1e-14:
			continue
		var nn := fn.normalized()
		g.tri(a, b, c, nn, nn, nn, _bg_uv(a), _bg_uv(b), _bg_uv(c))
	return g


static func _bg_uv(p: Vector3) -> Vector2:
	return Vector2((p.x + p.z) * 0.53 + 0.5, p.y * 0.61 + (p.x - p.z) * 0.21)


## Box with a chamfered top edge, base at y=0 (port of chamferBox, CCW winding).
static func chamfer_box(w: float, h: float, d: float, ch: float) -> Geo:
	var hw := w / 2.0; var hd := d / 2.0
	var iw := maxf(0.01, hw - ch); var idd := maxf(0.01, hd - ch); var hb := maxf(0.01, h - ch)
	var v: Array = []  # plain Array: shared by reference with the lambda below
	var q := func(a: Vector3, b: Vector3, c: Vector3, e: Vector3) -> void:
		v.append_array([a, b, c, a, c, e])
	var b0 := Vector3(-hw, 0, -hd); var b1 := Vector3(hw, 0, -hd); var b2 := Vector3(hw, 0, hd); var b3 := Vector3(-hw, 0, hd)
	var m0 := Vector3(-hw, hb, -hd); var m1 := Vector3(hw, hb, -hd); var m2 := Vector3(hw, hb, hd); var m3 := Vector3(-hw, hb, hd)
	var t0 := Vector3(-iw, h, -idd); var t1 := Vector3(iw, h, -idd); var t2 := Vector3(iw, h, idd); var t3 := Vector3(-iw, h, idd)
	q.call(b1, b0, m0, m1); q.call(b3, b2, m2, m3); q.call(b2, b1, m1, m2); q.call(b0, b3, m3, m0)
	q.call(m1, m0, t0, t1); q.call(m3, m2, t2, t3); q.call(m2, m1, t1, t2); q.call(m0, m3, t3, t0)
	q.call(t3, t2, t1, t0); q.call(b0, b1, b2, b3)
	return _orient_out(from_tris(PackedVector3Array(v)), Vector3(0, h * 0.5, 0))


## Twisted four-sided crystal spire (port of spireGeo).
static func spire(r_base: float, h: float, twist: float) -> Geo:
	var rings := [[r_base, 0.0, 0.0], [r_base * 0.8, h * 0.45, twist * 0.5], [r_base * 0.48, h * 0.78, twist]]
	var pt := func(r: float, y: float, a: float, k: int) -> Vector3:
		var ang := a + k * PI / 2.0 + PI / 4.0
		return Vector3(cos(ang) * r, y, sin(ang) * r)
	var v: Array = []
	for i in rings.size() - 1:
		var A: Array = rings[i]; var B: Array = rings[i + 1]
		for k in 4:
			var a0: Vector3 = pt.call(A[0], A[1], A[2], k); var a1: Vector3 = pt.call(A[0], A[1], A[2], k + 1)
			var c0: Vector3 = pt.call(B[0], B[1], B[2], k); var c1: Vector3 = pt.call(B[0], B[1], B[2], k + 1)
			v.append_array([a1, a0, c0, a1, c0, c1])
	var T: Array = rings[rings.size() - 1]
	for k in 4:
		v.append_array([pt.call(T[0], T[1], T[2], k + 1), pt.call(T[0], T[1], T[2], k), Vector3(0, h, 0)])
	for k in 4:
		v.append_array([pt.call(r_base, 0.0, 0.0, k), pt.call(r_base, 0.0, 0.0, k + 1), Vector3.ZERO])
	return _orient_out(from_tris(PackedVector3Array(v)), Vector3(0, h * 0.4, 0))


## Re-orient every flat triangle so it faces away from `center` (convex-ish shapes).
static func _orient_out(g: Geo, center: Vector3) -> Geo:
	var o := Geo.new()
	for t in range(0, g.v.size(), 3):
		var a := g.v[t]; var b := g.v[t + 1]; var c := g.v[t + 2]
		var out := (a + b + c) / 3.0 - center
		o.tri_flat(a, b, c, out, g.uv[t], g.uv[t + 1], g.uv[t + 2])
	return o


## Axis-aligned box centred on the origin.
static func box(w: float, h: float, d: float) -> Geo:
	var g := Geo.new()
	var hx := w / 2.0; var hy := h / 2.0; var hz := d / 2.0
	var faces := [
		[Vector3(1, 0, 0), [Vector3(hx, -hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz), Vector3(hx, -hy, hz)]],
		[Vector3(-1, 0, 0), [Vector3(-hx, -hy, -hz), Vector3(-hx, -hy, hz), Vector3(-hx, hy, hz), Vector3(-hx, hy, -hz)]],
		[Vector3(0, 1, 0), [Vector3(-hx, hy, -hz), Vector3(-hx, hy, hz), Vector3(hx, hy, hz), Vector3(hx, hy, -hz)]],
		[Vector3(0, -1, 0), [Vector3(-hx, -hy, -hz), Vector3(hx, -hy, -hz), Vector3(hx, -hy, hz), Vector3(-hx, -hy, hz)]],
		[Vector3(0, 0, 1), [Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz)]],
		[Vector3(0, 0, -1), [Vector3(-hx, -hy, -hz), Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, -hy, -hz)]],
	]
	for f in faces:
		var p: Array = f[1]
		g.tri_flat(p[0], p[1], p[2], f[0], Vector2(0, 1), Vector2(0, 0), Vector2(1, 0))
		g.tri_flat(p[0], p[2], p[3], f[0], Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
	return g


## Cylinder / cone centred on the origin (y from -h/2 to h/2), like three.js
## CylinderGeometry, including partial sweeps (theta_start, theta_len).
static func cylinder(r_top: float, r_bot: float, h: float, radial: int, open_ended := false,
		theta_start := 0.0, theta_len := TAU) -> Geo:
	var g := Geo.new()
	var hy := h / 2.0
	var slope := (r_bot - r_top) / h
	for i in radial:
		var u0 := float(i) / radial
		var u1 := float(i + 1) / radial
		var th0 := theta_start + u0 * theta_len
		var th1 := theta_start + u1 * theta_len
		var s0 := Vector3(sin(th0), 0, cos(th0)); var s1 := Vector3(sin(th1), 0, cos(th1))
		var t0 := s0 * r_top + Vector3(0, hy, 0); var t1 := s1 * r_top + Vector3(0, hy, 0)
		var b0 := s0 * r_bot - Vector3(0, hy, 0); var b1 := s1 * r_bot - Vector3(0, hy, 0)
		var n0 := Vector3(s0.x, slope, s0.z).normalized(); var n1 := Vector3(s1.x, slope, s1.z).normalized()
		g.tri_smooth(t0, b0, b1, n0, n0, n1, Vector2(u0, 0), Vector2(u0, 1), Vector2(u1, 1))
		g.tri_smooth(t0, b1, t1, n0, n1, n1, Vector2(u0, 0), Vector2(u1, 1), Vector2(u1, 0))
		if not open_ended:
			if r_top > 0.0:
				g.tri_flat(Vector3(0, hy, 0), t0, t1, Vector3.UP, Vector2(0.5, 0.5), Vector2(0.5 + s0.x * 0.5, 0.5 + s0.z * 0.5), Vector2(0.5 + s1.x * 0.5, 0.5 + s1.z * 0.5))
			if r_bot > 0.0:
				g.tri_flat(Vector3(0, -hy, 0), b0, b1, Vector3.DOWN, Vector2(0.5, 0.5), Vector2(0.5 + s0.x * 0.5, 0.5 + s0.z * 0.5), Vector2(0.5 + s1.x * 0.5, 0.5 + s1.z * 0.5))
	return g


static func cone(r: float, h: float, radial: int) -> Geo:
	return cylinder(0.0, r, h, radial)


static func icosahedron(r: float) -> Geo:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var p := [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	for i in p.size():
		p[i] = (p[i] as Vector3).normalized() * r
	var f := [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
	var v := PackedVector3Array()
	for i in f:
		v.append(p[i])
	return _orient_out(from_tris(v), Vector3.ZERO)


static func octahedron(r: float) -> Geo:
	var p := [Vector3(r, 0, 0), Vector3(-r, 0, 0), Vector3(0, r, 0), Vector3(0, -r, 0), Vector3(0, 0, r), Vector3(0, 0, -r)]
	var f := [0, 2, 4, 0, 4, 3, 0, 3, 5, 0, 5, 2, 1, 2, 5, 1, 5, 3, 1, 3, 4, 1, 4, 2]
	var v := PackedVector3Array()
	for i in f:
		v.append(p[i])
	return _orient_out(from_tris(v), Vector3.ZERO)


static func sphere(r: float, ws: int, hs: int) -> Geo:
	var g := Geo.new()
	var pt := func(i: int, j: int) -> Vector3:
		var phi := float(i) / ws * TAU
		var th := float(j) / hs * PI
		return Vector3(-cos(phi) * sin(th), cos(th), sin(phi) * sin(th))
	for j in hs:
		for i in ws:
			var a: Vector3 = pt.call(i, j); var b: Vector3 = pt.call(i + 1, j)
			var c: Vector3 = pt.call(i + 1, j + 1); var d: Vector3 = pt.call(i, j + 1)
			g.tri_smooth(a * r, d * r, c * r, a, d, c)
			g.tri_smooth(a * r, c * r, b * r, a, c, b)
	return g


## Torus in the XY plane (around Z), optional partial arc, like three.js TorusGeometry.
static func torus(R: float, tube_r: float, radial: int, tubular: int, arc := TAU) -> Geo:
	var g := Geo.new()
	var pt := func(i: int, j: int) -> Array:
		var u := float(i) / tubular * arc
		var vv := float(j) / radial * TAU
		var c := Vector3(R * cos(u), R * sin(u), 0)
		var p := Vector3((R + tube_r * cos(vv)) * cos(u), (R + tube_r * cos(vv)) * sin(u), tube_r * sin(vv))
		return [p, (p - c).normalized()]
	for j in radial:
		for i in tubular:
			var a: Array = pt.call(i, j); var b: Array = pt.call(i + 1, j)
			var c: Array = pt.call(i + 1, j + 1); var d: Array = pt.call(i, j + 1)
			g.tri_smooth(a[0], b[0], c[0], a[1], b[1], c[1])
			g.tri_smooth(a[0], c[0], d[0], a[1], c[1], d[1])
	return g


## Flat disc (or sector) in the XY plane facing +Z.
static func circle(r: float, segs: int, theta_start := 0.0, theta_len := TAU) -> Geo:
	var g := Geo.new()
	for i in segs:
		var a0 := theta_start + float(i) / segs * theta_len
		var a1 := theta_start + float(i + 1) / segs * theta_len
		var p0 := Vector3(cos(a0), sin(a0), 0); var p1 := Vector3(cos(a1), sin(a1), 0)
		g.tri_flat(Vector3.ZERO, p0 * r, p1 * r, Vector3.BACK, Vector2(0.5, 0.5),
			Vector2(0.5 + p0.x * 0.5, 0.5 - p0.y * 0.5), Vector2(0.5 + p1.x * 0.5, 0.5 - p1.y * 0.5))
	return g


## Annulus in the XY plane facing +Z (UVs span the outer square).
static func ring(inner: float, outer: float, segs: int) -> Geo:
	var g := Geo.new()
	for i in segs:
		var a0 := float(i) / segs * TAU
		var a1 := float(i + 1) / segs * TAU
		var d0 := Vector3(cos(a0), sin(a0), 0); var d1 := Vector3(cos(a1), sin(a1), 0)
		var pts := [d0 * inner, d0 * outer, d1 * outer, d1 * inner]
		var uvs := []
		for p in pts:
			uvs.append(Vector2(0.5 + p.x / outer * 0.5, 0.5 - p.y / outer * 0.5))
		g.tri_flat(pts[0], pts[1], pts[2], Vector3.BACK, uvs[0], uvs[1], uvs[2])
		g.tri_flat(pts[0], pts[2], pts[3], Vector3.BACK, uvs[0], uvs[2], uvs[3])
	return g


## Plane in the XY plane facing +Z, UV (0,0) at top-left.
static func plane(w: float, h: float) -> Geo:
	var g := Geo.new()
	var a := Vector3(-w / 2, -h / 2, 0); var b := Vector3(w / 2, -h / 2, 0)
	var c := Vector3(w / 2, h / 2, 0); var d := Vector3(-w / 2, h / 2, 0)
	g.tri_flat(a, b, c, Vector3.BACK, Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
	g.tri_flat(a, c, d, Vector3.BACK, Vector2(0, 1), Vector2(1, 0), Vector2(0, 0))
	return g


## Convex polygon (XY plane, facing +Z), fan-triangulated.
static func polygon(pts: Array) -> Geo:
	var g := Geo.new()
	for i in range(1, pts.size() - 1):
		var a: Vector2 = pts[0]; var b: Vector2 = pts[i]; var c: Vector2 = pts[i + 1]
		g.tri_flat(Vector3(a.x, a.y, 0), Vector3(b.x, b.y, 0), Vector3(c.x, c.y, 0), Vector3.BACK)
	return g


## Open tube along a quadratic Bezier (a -> b -> c), like TubeGeometry.
static func tube(a: Vector3, b: Vector3, c: Vector3, segs := 7, radius := 0.055, radial := 6) -> Geo:
	var g := Geo.new()
	var rings: Array = []
	for i in segs + 1:
		var t := float(i) / segs
		var p := a * (1 - t) * (1 - t) + b * 2.0 * (1 - t) * t + c * t * t
		var tng := ((b - a) * 2.0 * (1 - t) + (c - b) * 2.0 * t).normalized()
		var ref := Vector3.BACK if absf(tng.z) < 0.9 else Vector3.RIGHT
		var nn := tng.cross(ref).normalized()
		var bb := tng.cross(nn).normalized()
		var ring_pts: Array = []
		for k in radial:
			var ang := float(k) / radial * TAU
			var dir := nn * cos(ang) + bb * sin(ang)
			ring_pts.append([p + dir * radius, dir])
		rings.append(ring_pts)
	for i in segs:
		for k in radial:
			var k1 := (k + 1) % radial
			var p00: Array = rings[i][k]; var p01: Array = rings[i][k1]
			var p10: Array = rings[i + 1][k]; var p11: Array = rings[i + 1][k1]
			g.tri_smooth(p00[0], p10[0], p11[0], p00[1], p10[1], p11[1])
			g.tri_smooth(p00[0], p11[0], p01[0], p00[1], p11[1], p01[1])
	return g


# ---------------------------------------------------------------- the kit

static func _v(x: float, y: float, z: float) -> Vector3:
	return Vector3(x, y, z)


## Port of the original `xg()` helper: position, XYZ rotation, scale (sy/sz default to sx).
static func _x(g: Geo, x := 0.0, y := 0.0, z := 0.0, rx := 0.0, ry := 0.0, rz := 0.0,
		sx := 1.0, sy := -1.0, sz := -1.0) -> Geo:
	return xg(g, Vector3(x, y, z), Vector3(rx, ry, rz), Vector3(sx, sx if sy < 0.0 else sy, sx if sz < 0.0 else sz))


static func _t(g: Geo, offset: Vector3) -> Geo:
	return xg(g, offset)


static func _rx(g: Geo, a: float) -> Geo:
	return xg(g, Vector3.ZERO, Vector3(a, 0, 0))


static func _ry(g: Geo, a: float) -> Geo:
	return xg(g, Vector3.ZERO, Vector3(0, a, 0))


static func _rz(g: Geo, a: float) -> Geo:
	return xg(g, Vector3.ZERO, Vector3(0, 0, a))


## Build every mesh the renderer needs; returns name -> ArrayMesh.
static func build_all() -> Dictionary:
	var G := {}
	G.floor = _t(chamfer_box(0.96, 0.22, 0.96, 0.05), _v(0, -0.22, 0))
	G.wall = chamfer_box(1, 1, 1, 0.07)
	G.wallCap = chamfer_box(1.09, 0.13, 1.09, 0.035)
	G.basin = _t(box(1, 0.55, 1), _v(0, -0.43, 0))
	G.pillar = merge([
		chamfer_box(0.68, 0.15, 0.68, 0.035),
		_x(cylinder(0.19, 0.25, 1.5, 10), 0, 0.89, 0),
		_x(cylinder(0.27, 0.27, 0.07, 10), 0, 1.68, 0),
		_x(chamfer_box(0.55, 0.14, 0.55, 0.03), 0, 1.72, 0)])
	G.archPost = chamfer_box(0.24, 1.74, 0.24, 0.045)
	G.archLintel = chamfer_box(1, 0.22, 0.36, 0.05)
	G.torch = merge([
		_x(box(0.07, 0.36, 0.07), 0, 0.16, 0.07, -0.42),
		_x(cylinder(0.11, 0.05, 0.16, 7), 0, 0.36, 0.15)])
	G.flame = _t(cone(0.13, 0.42, 7), _v(0, 0.21, 0))
	G.flameCore = _t(cone(0.065, 0.26, 7), _v(0, 0.13, 0))
	G.debrisA = _x(icosahedron(0.15), 0, 0.05, 0)
	G.debrisB = merge([
		_x(icosahedron(0.13), 0, 0.05, 0, 0.3, 0.5, 0),
		_x(icosahedron(0.09), 0.17, 0.04, 0.05, 0, 1.1, 0.4),
		_x(icosahedron(0.07), -0.12, 0.03, 0.13, 0.7, 0, 0)])
	G.debrisC = _x(chamfer_box(0.34, 0.07, 0.28, 0.02), 0, 0, 0, 0, 0.4, 0.06)
	G.chestBody = merge([
		chamfer_box(0.8, 0.36, 0.52, 0.04),
		_x(_rz(cylinder(0.25, 0.25, 0.78, 10, false, 0, PI), PI / 2), 0, 0.36, 0),
		_x(circle(0.25, 8, 0, PI), 0.39, 0.36, 0, 0, PI / 2, 0),
		_x(circle(0.25, 8, 0, PI), -0.39, 0.36, 0, 0, -PI / 2, 0)])
	G.chestTrim = merge([
		_x(box(0.07, 0.4, 0.55), -0.2, 0.2, 0),
		_x(box(0.07, 0.4, 0.55), 0.2, 0.2, 0),
		_x(_ry(torus(0.26, 0.036, 6, 10, PI), PI / 2), -0.2, 0.36, 0),
		_x(_ry(torus(0.26, 0.036, 6, 10, PI), PI / 2), 0.2, 0.36, 0),
		_x(box(0.11, 0.16, 0.06), 0, 0.33, 0.26)])
	G.chestSeam = _t(box(0.6, 0.045, 0.03), _v(0, 0.36, 0.25))
	G.grave = merge([
		_x(box(0.36, 0.5, 0.09), 0, 0.25, 0),
		_x(_rz(_rx(cylinder(0.18, 0.18, 0.09, 10, false, 0, PI), PI / 2), PI / 2), 0, 0.5, 0)])
	G.sarco = merge([
		chamfer_box(1.5, 0.44, 0.8, 0.06),
		_x(chamfer_box(1.38, 0.16, 0.68, 0.05), 0, 0.44, 0)])
	G.candle = _t(cylinder(0.05, 0.065, 0.18, 6), _v(0, 0.09, 0))
	G.icicle = merge([
		_x(_rx(cone(0.075, 0.5, 6), PI), 0, -0.25, 0),
		_x(_rx(cone(0.05, 0.34, 6), PI), 0.11, -0.17, 0.04),
		_x(_rx(cone(0.04, 0.26, 5), PI), -0.09, -0.13, -0.05)])
	G.shard = spire(0.17, 0.6, 0.6)
	G.roots = merge([
		tube(_v(0, 1.75, -0.1), _v(0.05, 1.1, 0.42), _v(0.5, 0.02, 0.75)),
		tube(_v(-0.1, 1.6, -0.1), _v(-0.3, 0.9, 0.4), _v(-0.55, 0.02, 0.9)),
		tube(_v(0.12, 1.45, -0.08), _v(0.15, 0.8, 0.3), _v(0.05, 0.02, 1.1)),
		tube(_v(-0.02, 1.2, -0.05), _v(-0.5, 0.7, 0.3), _v(-0.2, 0.02, 0.55))])
	G.moss = _t(_rx(circle(0.42, 9), -PI / 2), _v(0, 0.013, 0))
	G.crack = _t(_rx(plane(1.2, 1.2), -PI / 2), _v(0, 0.016, 0))
	G.skirt = _t(_rx(plane(2.7, 2.7), -PI / 2), _v(0, 0.02, 0))
	G.bannerRod = _rz(cylinder(0.028, 0.028, 0.74, 6), PI / 2)
	G.bannerCloth = polygon([Vector2(-0.27, 0), Vector2(0.27, 0), Vector2(0.27, -0.62), Vector2(0, -0.8), Vector2(-0.27, -0.62)])
	G.emblem = _rz(plane(0.17, 0.17), PI / 4)
	G.spawn1 = merge([
		_x(cone(0.1, 0.5, 5), 0, 0.24, 0, 0, 0, 0.24),
		_x(cone(0.085, 0.42, 5), 0.16, 0.2, -0.06, 0.3, 0, -0.3),
		_x(cone(0.07, 0.34, 5), -0.13, 0.17, 0.11, -0.28, 0, 0.22)])
	G.spawn2 = spire(0.17, 1.15, 0.5)
	G.band2 = chamfer_box(0.26, 0.07, 0.26, 0.015)
	G.spawn3 = spire(0.22, 1.65, 0.85)
	G.band3 = chamfer_box(0.33, 0.09, 0.33, 0.02)
	G.bossShard = spire(0.34, 2.3, 0.7)
	G.plinth = chamfer_box(0.92, 0.5, 0.92, 0.06)
	G.platform = chamfer_box(2.35, 0.14, 2.35, 0.06)
	G.crystal = merge([
		_x(octahedron(0.3), 0, 0, 0, 0, 0, 0, 1, 1.45, 1),
		_x(octahedron(0.16), 0, 0.34, 0, 0, 0.6, 0, 1, 1.4, 1)])
	G.ring = _rx(torus(0.95, 0.07, 8, 30), -PI / 2)
	G.portal = _rx(circle(0.86, 24), -PI / 2)
	G.runeRing = _rx(ring(1.5, 2.3, 48), -PI / 2)
	G.shaft = _t(cylinder(0.45, 1.7, 6, 12, true), _v(0, 3, 0))
	G.brazier = merge([
		_x(box(0.07, 0.5, 0.07), 0.16, 0.25, 0, 0, 0, -0.25),
		_x(box(0.07, 0.5, 0.07), -0.08, 0.25, 0.14, 0.22, 0, 0.13),
		_x(box(0.07, 0.5, 0.07), -0.08, 0.25, -0.14, -0.22, 0, 0.13),
		_x(cylinder(0.32, 0.16, 0.26, 9), 0, 0.52, 0)])
	G.coals = merge([
		_x(icosahedron(0.09), 0, 0.63, 0.03),
		_x(icosahedron(0.07), 0.1, 0.62, -0.06, 0, 0.5, 0),
		_x(icosahedron(0.06), -0.1, 0.61, -0.02, 0.4, 0, 0)])
	G.bone = merge([
		_x(_rz(cylinder(0.024, 0.024, 0.34, 5), PI / 2), 0, 0.03, 0, 0, 0.4, 0),
		_x(_rz(cylinder(0.02, 0.02, 0.3, 5), PI / 2), 0.04, 0.05, 0.06, 0, -0.7, 0),
		_x(sphere(0.08, 7, 6), -0.12, 0.08, -0.09),
		_x(box(0.07, 0.05, 0.06), -0.12, 0.03, -0.03)])

	var out := {}
	for k in G:
		out[k] = to_mesh(G[k])
	return out
