class_name TexKit
extends RefCounted
## Procedural textures, painted in code at startup (ports of the original's
## canvas-2D textures): stone, crack, rune circle, portal swirl, light shaft, glow.


## Minimal software painter: straight-alpha RGBA float buffer with source-over
## blending, analytic anti-aliased strokes, rects and gradients.
class Painter:
	var w: int
	var h: int
	var buf := PackedFloat32Array()

	func _init(size: int, fill := Color(0, 0, 0, 0)) -> void:
		w = size
		h = size
		buf.resize(w * h * 4)
		for i in w * h:
			buf[i * 4] = fill.r; buf[i * 4 + 1] = fill.g; buf[i * 4 + 2] = fill.b; buf[i * 4 + 3] = fill.a

	func blend(x: int, y: int, c: Color, cov: float) -> void:
		if x < 0 or y < 0 or x >= w or y >= h or cov <= 0.0:
			return
		var a := clampf(c.a * cov, 0.0, 1.0)
		var o := (y * w + x) * 4
		var da := buf[o + 3]
		var oa := a + da * (1.0 - a)
		if oa <= 0.0:
			return
		buf[o] = (c.r * a + buf[o] * da * (1.0 - a)) / oa
		buf[o + 1] = (c.g * a + buf[o + 1] * da * (1.0 - a)) / oa
		buf[o + 2] = (c.b * a + buf[o + 2] * da * (1.0 - a)) / oa
		buf[o + 3] = oa

	## fillRect with fractional coverage at the edges.
	func rect(x: float, y: float, rw: float, rh: float, c: Color) -> void:
		for iy in range(floori(y), ceili(y + rh)):
			var cy := minf(iy + 1.0, y + rh) - maxf(float(iy), y)
			for ix in range(floori(x), ceili(x + rw)):
				var cx := minf(ix + 1.0, x + rw) - maxf(float(ix), x)
				blend(ix, iy, c, cx * cy)

	## Stroke a polyline (round caps and joins), coverage from distance to the path.
	func stroke(pts: Array, width: float, c: Color) -> void:
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for p in pts:
			mn = mn.min(p); mx = mx.max(p)
		var pad := width / 2.0 + 1.0
		for iy in range(maxi(0, floori(mn.y - pad)), mini(h, ceili(mx.y + pad))):
			for ix in range(maxi(0, floori(mn.x - pad)), mini(w, ceili(mx.x + pad))):
				var q := Vector2(ix + 0.5, iy + 0.5)
				var d := INF
				for i in pts.size() - 1:
					d = minf(d, _seg_dist(q, pts[i], pts[i + 1]))
				blend(ix, iy, c, clampf(width / 2.0 - d + 0.5, 0.0, 1.0))

	## Stroke a circular arc (angles in radians, canvas convention).
	func arc(center: Vector2, r: float, a0: float, a1: float, width: float, c: Color) -> void:
		var full := a1 - a0 >= TAU - 1e-3
		var e0 := center + Vector2(cos(a0), sin(a0)) * r
		var e1 := center + Vector2(cos(a1), sin(a1)) * r
		var mn := center - Vector2(r, r)
		var mx := center + Vector2(r, r)
		if not full:
			mn = e0.min(e1); mx = e0.max(e1)
			var steps := 8
			for s in steps + 1:
				var p := center + Vector2(cos(a0 + (a1 - a0) * s / steps), sin(a0 + (a1 - a0) * s / steps)) * r
				mn = mn.min(p); mx = mx.max(p)
		var pad := width / 2.0 + 1.0
		for iy in range(maxi(0, floori(mn.y - pad)), mini(h, ceili(mx.y + pad))):
			for ix in range(maxi(0, floori(mn.x - pad)), mini(w, ceili(mx.x + pad))):
				var q := Vector2(ix + 0.5, iy + 0.5)
				var rel := q - center
				var d: float
				var ang := fposmod(atan2(rel.y, rel.x) - a0, TAU)
				if full or ang <= a1 - a0:
					d = absf(rel.length() - r)
				else:
					d = minf(q.distance_to(e0), q.distance_to(e1))
				blend(ix, iy, c, clampf(width / 2.0 - d + 0.5, 0.0, 1.0))

	## Fill a disc with a radial gradient: stops = [[t, alpha], ...] of white.
	func radial(center: Vector2, r0: float, r1: float, clip_r: float, stops: Array) -> void:
		for iy in range(maxi(0, floori(center.y - clip_r)), mini(h, ceili(center.y + clip_r))):
			for ix in range(maxi(0, floori(center.x - clip_r)), mini(w, ceili(center.x + clip_r))):
				var d := Vector2(ix + 0.5, iy + 0.5).distance_to(center)
				if d > clip_r:
					continue
				var t := clampf((d - r0) / (r1 - r0), 0.0, 1.0)
				blend(ix, iy, Color(1, 1, 1, _stop_alpha(stops, t)), 1.0)

	static func _stop_alpha(stops: Array, t: float) -> float:
		for i in stops.size() - 1:
			var s0: Array = stops[i]; var s1: Array = stops[i + 1]
			if t <= s1[0]:
				return lerpf(s0[1], s1[1], (t - s0[0]) / maxf(1e-6, s1[0] - s0[0]))
		return stops[stops.size() - 1][1]

	static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
		var ab := b - a
		var l2 := ab.length_squared()
		if l2 <= 0.0:
			return p.distance_to(a)
		var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		return p.distance_to(a + ab * t)

	func to_texture(mipmaps := true) -> ImageTexture:
		var bytes := PackedByteArray()
		bytes.resize(w * h * 4)
		for i in buf.size():
			bytes[i] = clampi(int(round(buf[i] * 255.0)), 0, 255)
		var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes)
		if mipmaps:
			img.generate_mipmaps()
		return ImageTexture.create_from_image(img)


static func _g(v: float, a: float) -> Color:
	var c := minf(v, 255.0) / 255.0
	return Color(c, c, c, a)


static func build_all() -> Dictionary:
	var rnd := DungeonRng.new(0xC0FFEE)
	var T := {}

	# stone: speckled grey with dark flecks and hairline cracks
	var p := Painter.new(256, Color8(0xc9, 0xc9, 0xc9))
	for i in 2600:
		var v := float(int(170 + rnd.raw() * 110))
		var x := rnd.raw() * 256; var y := rnd.raw() * 256
		var rw := 1 + rnd.raw() * 3.4; var rh := 1 + rnd.raw() * 3.4
		p.rect(x, y, rw, rh, _g(v, 0.16))
	for i in 420:
		var a := 0.05 + rnd.raw() * 0.10
		var x := rnd.raw() * 256; var y := rnd.raw() * 256
		var rw := 1 + rnd.raw() * 2; var rh := 1 + rnd.raw() * 2
		p.rect(x, y, rw, rh, Color(40 / 255.0, 40 / 255.0, 48 / 255.0, a))
	for i in 7:
		var x := rnd.raw() * 256; var y := rnd.raw() * 256
		var pts: Array = [Vector2(x, y)]
		for s in 6:
			x += (rnd.raw() - 0.5) * 46; y += (rnd.raw() - 0.5) * 46
			pts.append(Vector2(x, y))
		p.stroke(pts, 1.0, Color(30 / 255.0, 30 / 255.0, 36 / 255.0, 0.20))
	T.stone = p.to_texture()

	# crack: recursive white branches (tinted per instance)
	p = Painter.new(128)
	var segs: Array = []
	_crack_branch(rnd, segs, Vector2(64, 64), 0.0, 3.0, 6, true)
	T.crack = _paint_segments(p, segs)

	# rune circle for the boss room
	p = Painter.new(256)
	var c := Vector2(128, 128)
	p.arc(c, 104, 0, TAU, 3.0, Color(1, 1, 1, 0.85))
	p.arc(c, 76, 0, TAU, 1.6, Color(1, 1, 1, 0.85))
	for i in 20:
		var th := i / 20.0 * TAU
		var x := -4 + rnd.raw() * 8
		var y := -7.0
		var pts: Array = [_rune_xf(c, th, x, y)]
		for s in 3:
			x += (rnd.raw() - 0.5) * 12; y += 4 + rnd.raw() * 4
			pts.append(_rune_xf(c, th, x, y))
		p.stroke(pts, 2.6, Color(1, 1, 1, 0.85))
	T.rune = p.to_texture()

	# portal swirl
	p = Painter.new(256)
	for arm in 3:
		for i in 44:
			var t0 := i / 44.0
			var a := arm * 2.094 + t0 * 4.4
			var r := 6 + t0 * 112
			p.arc(c, r, a, a + 0.32, 7 * (1 - t0) + 1.5, Color(1, 1, 1, 0.55 * (1 - t0)))
	p.radial(c, 0, 36, 36, [[0.0, 0.9], [1.0, 0.0]])
	T.swirl = p.to_texture()

	# light shaft: vertical fade (bright at the top / ceiling)
	p = Painter.new(64)
	for y in 64:
		for x in 64:
			p.blend(x, y, Color(1, 1, 1, lerpf(0.7, 0.0, (y + 0.5) / 64.0)), 1.0)
	T.shaft = p.to_texture()

	# soft glow disc
	p = Painter.new(128)
	p.radial(Vector2(64, 64), 3, 62, 62, [[0.0, 0.85], [0.35, 0.28], [1.0, 0.0]])
	T.glow = p.to_texture()
	return T


## Canvas transform of the original: translate(128) * rotate(th) * translate(90,0) * rotate(90deg).
static func _rune_xf(c: Vector2, th: float, x: float, y: float) -> Vector2:
	var q := Vector2(90.0 - y, x)  # rotate(90deg) then translate(90, 0)
	return c + q.rotated(th)


static func _crack_branch(rnd: DungeonRng, segs: Array, start: Vector2, _a: float, w: float, d: int, root: bool) -> void:
	if root:
		for i in 3:
			_crack_rec(rnd, segs, start, rnd.raw() * 6.28, 3.0, 6)
	else:
		_crack_rec(rnd, segs, start, _a, w, d)


static func _crack_rec(rnd: DungeonRng, segs: Array, p: Vector2, a: float, w: float, d: int) -> void:
	if d <= 0 or w < 0.4:
		return
	var length := 9 + rnd.raw() * 15
	var np := p + Vector2(cos(a), sin(a)) * length
	segs.append([p, np, w, 0.45 + 0.5 * minf(1.0, w / 3.0)])
	_crack_rec(rnd, segs, np, a + (rnd.raw() - 0.5) * 1.0, w * 0.76, d - 1)
	if rnd.raw() < 0.55:
		_crack_rec(rnd, segs, np, a + (rnd.raw() - 0.5) * 2.2, w * 0.55, d - 2)


static func _paint_segments(p: Painter, segs: Array) -> ImageTexture:
	for s in segs:
		p.stroke([s[0], s[1]], s[2], Color(1, 1, 1, s[3]))
	return p.to_texture()
