class_name DungeonView
extends Node3D
## Turns generator data into a scene: instanced tiles and props (MultiMesh),
## liquids, particles, light shafts, point lights, graph overlay, and the
## stage-by-stage build reveal. Port of buildScene() and friends.

## Light-energy scale factors. three.js r155+ is physically based (the original
## scales its authored intensities by 4*PI and divides diffuse by PI), so its
## effective direct/ambient gain is about 4x the authored theme values. Godot
## applies energy without that 1/PI, hence these factors. Tweak to taste.
const OMNI_K := 4.0
const DIR_K := 4.0
const AMBIENT_K := 4.0

const D_STEP := 0.016
const TINT := DungeonThemes.TINT
const FLOOR := DungeonGenerator.FLOOR
const WALL := DungeonGenerator.WALL
const POOL := DungeonGenerator.POOL

## Which instanced sets belong to each "objects" toggle (floor/wall/cap are always shown).
const OBJ_MESHES := {
	"props": ["pillar", "arch", "archL", "debrisA", "debrisB", "debrisC", "chest", "chestTrim", "chestGlow",
		"grave", "sarco", "candle", "bone", "icicle", "shardIce", "roots", "moss", "crackD", "skirt",
		"bannerRod", "bannerCloth", "emblem", "spawn1", "spawn2", "spawn3", "band2", "band3",
		"crystal", "ring", "plinth", "platform", "basin", "bossGlow", "bossRock"],
	"torches": ["torchArm", "flame", "flameCore", "brazier", "coals"],
}


## Per-set instance data with reveal delays (port of instSet()).
class InstSet:
	var px := PackedFloat32Array(); var py := PackedFloat32Array(); var pz := PackedFloat32Array()
	var sx := PackedFloat32Array(); var sy := PackedFloat32Array(); var sz := PackedFloat32Array()
	var rx := PackedFloat32Array(); var ry := PackedFloat32Array(); var rz := PackedFloat32Array()
	var col: Array[Color] = []
	var delay := PackedFloat32Array()
	var n := 0

	func add(x: float, y: float, z: float, s_x: float, s_y: float, s_z: float, r_y: float, c: Color, d: float) -> void:
		add_t(x, y, z, s_x, s_y, s_z, 0.0, r_y, 0.0, c, d)

	func add_t(x: float, y: float, z: float, s_x: float, s_y: float, s_z: float,
			r_x: float, r_y: float, r_z: float, c: Color, d: float) -> void:
		px.append(x); py.append(y); pz.append(z)
		sx.append(s_x); sy.append(s_y); sz.append(s_z)
		rx.append(r_x); ry.append(r_y); rz.append(r_z)
		col.append(c); delay.append(d)
		n += 1


## One instanced mesh plus its reveal settings.
class Batch:
	var node: Node3D  # MultiMeshInstance3D, or a container of scene instances
	var mm: MultiMesh
	var inst: InstSet
	var mode: String  # "rise" grows in Y, "pop" scales in with overshoot
	var dur: float
	var settled := false
	var nodes: Array[Node3D] = []  # INSTANCE_NODES mode: one scene instance per placement

	func set_xform(i: int, t: Transform3D) -> void:
		if mm:
			mm.set_instance_transform(i, t)
		else:
			nodes[i].transform = t


var geo: Dictionary
var tex: Dictionary
var mat: Dictionary = {}
var liquid_mat: ShaderMaterial
var part_mat: ShaderMaterial

var env: Environment
var sun: DirectionalLight3D

## Whether forging a theme writes its fog/background/ambient into the Environment,
## and its colour/energy into the sun. Set from the Main node's inspector.
var override_environment := true
var override_sun := true
## Custom art for the current theme, then the fallback for every theme (either may be null).
var parts: DungeonThemeParts
var default_parts: DungeonThemeParts
## Ceilings (DungeonCeilings.Mode) and the height scale (1 = as planned).
var ceiling_mode := DungeonCeilings.Mode.OFF
var ceiling_scale := 1.0
## The ceiling plan of the current dungeon (empty when ceilings are off).
var ceiling_plan: Dictionary = {}
var ceiling: MeshInstance3D
var _ceiling_reveal := Vector2.ZERO  # build-animation window (start, end) in seconds

var D: Dictionary = {}
var group: Node3D
var batches: Dictionary = {}
var lights: Array[OmniLight3D] = []
var fx := {"liquids": [], "shafts": [], "spinners": [], "parts": null}
var overlay: Dictionary = {}
var floor_colors_base: Array[Color] = []
var floor_colors_heat: Array[Color] = []
var anim_end := 0.0
var obj_vis := {"props": true, "torches": true, "particles": true, "liquids": true, "lights": true}


func setup(environment: Environment, sun_light: DirectionalLight3D) -> void:
	env = environment
	sun = sun_light
	geo = GeoKit.build_all()
	tex = TexKit.build_all()
	_build_materials()


static func lin(hex: int) -> Color:
	return DungeonThemes.lin(hex)


static func mulc(c: Color, k: float) -> Color:
	return Color(c.r * k, c.g * k, c.b * k, 1.0)


static func lerpc(a: int, b: int, t: float) -> Color:
	return lin(a).lerp(lin(b), t)


func _std(rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = rough
	m.metallic = metal
	return m


func _additive(t: Texture2D, opacity: float, instance_color: bool, tint := Color.WHITE) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/additive.gdshader")
	m.set_shader_parameter("tex", t)
	m.set_shader_parameter("opacity", opacity)
	m.set_shader_parameter("use_instance_color", 1.0 if instance_color else 0.0)
	m.set_shader_parameter("tint", tint)
	return m


func _build_materials() -> void:
	var stone := _std(0.92, 0.02)
	stone.albedo_texture = tex.stone
	stone.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.stone = stone
	mat.trim = _std(0.38, 0.75)
	var glow := ShaderMaterial.new()
	glow.shader = preload("res://shaders/glow.gdshader")
	mat.glow = glow
	var cloth := _std(1.0, 0.0)
	cloth.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	cloth.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.cloth = cloth
	var ice := _std(0.16, 0.02)
	ice.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ice.albedo_color = Color(1, 1, 1, 0.88)
	mat.ice = ice
	var moss := _std(1.0, 0.0)
	moss.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	mat.moss = moss
	mat.bark = _std(0.95, 0.0)
	var ceil_mat := ShaderMaterial.new()
	ceil_mat.shader = preload("res://shaders/ceiling.gdshader")
	ceil_mat.set_shader_parameter("stone", tex.stone)
	mat.ceiling = ceil_mat
	mat.crack = _additive(tex.crack, 1.0, true)
	mat.rune = _additive(tex.rune, 0.85, false, DungeonThemes.srgb(0xff5040))
	mat.portal = _additive(tex.swirl, 0.9, false, DungeonThemes.srgb(0x3fd0bb))
	mat.shaft = _additive(tex.shaft, 0.13, false)
	mat.skirt = _additive(tex.glow, 0.5, true)
	liquid_mat = ShaderMaterial.new()
	liquid_mat.shader = preload("res://shaders/liquid.gdshader")
	part_mat = ShaderMaterial.new()
	part_mat.shader = preload("res://shaders/particles.gdshader")


# ------------------------------------------------------------------ build

func clear_level() -> void:
	if group:
		group.queue_free()
	group = null
	ceiling = null
	ceiling_plan = {}
	batches = {}
	lights = []
	overlay = {}
	fx = {"liquids": [], "shafts": [], "spinners": [], "parts": null}


func apply_theme_env(TH: Dictionary) -> void:
	if override_sun:
		sun.light_color = DungeonThemes.srgb(TH.dir[0])
		sun.light_energy = TH.dir[1] * DIR_K
	if not override_environment:
		return
	env.background_mode = Environment.BG_COLOR
	env.background_color = DungeonThemes.srgb(TH.bg)
	env.fog_enabled = true
	env.fog_light_color = DungeonThemes.srgb(TH.fog)
	# three.js FogExp2 is exp(-(d*z)^2) at a fixed ~220u camera distance; Godot's
	# fog is exp(-d*z), so match the haze at that distance.
	env.fog_density = TH.fogD * TH.fogD * 220.0
	env.fog_sky_affect = 0.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var sky := DungeonThemes.srgb(TH.hemi[0])
	var ground := DungeonThemes.srgb(TH.hemi[1])
	env.ambient_light_color = sky.lerp(ground, 0.2)  # mostly up-facing surfaces: lean to sky
	env.ambient_light_energy = TH.hemi[2] * AMBIENT_K


func build(d: Dictionary) -> void:
	clear_level()
	D = d
	var TH: Dictionary = DungeonThemes.get_theme(d.params.theme_key)
	apply_theme_env(TH)
	group = Node3D.new()
	group.name = "Level"
	add_child(group)

	var W: int = d.W
	var H: int = d.H
	var grid: PackedByteArray = d.grid
	var room_id: PackedInt32Array = d.room_id
	var corridor: PackedByteArray = d.corridor
	var doorway: PackedByteArray = d.doorway
	var bfs: PackedInt32Array = d.bfs
	var max_bfs: int = d.max_bfs
	var rooms: Array = d.rooms
	var lake_mask: PackedByteArray = d.lake_mask
	var hw := W / 2.0
	var hh := H / 2.0
	var wx := func(x: float) -> float: return x - hw + 0.5
	var wz := func(y: float) -> float: return y - hh + 0.5
	var cell_rng := DungeonRng.new(int(d.seed) ^ 0x9e3779b9)

	# moss + pool adjacency masks for floor tinting
	var moss_mask := {}
	for p in d.props:
		if p.kind == "moss":
			moss_mask[p.y * W + p.x] = true
	var pool_adj := func(x: int, y: int) -> bool:
		var c := y * W + x
		return (x < W - 1 and grid[c + 1] == POOL) or (x > 0 and grid[c - 1] == POOL) \
			or (y < H - 1 and grid[c + W] == POOL) or (y > 0 and grid[c - W] == POOL)

	# floors
	var fs := InstSet.new()
	floor_colors_base = []
	floor_colors_heat = []
	var heat_a := lin(0x2f4bb0)
	var heat_b := lin(0xe8502f)
	var lava: bool = TH.pools != null and TH.pools.mode == 0
	for y in H:
		for x in W:
			var c := y * W + x
			if grid[c] != FLOOR or lake_mask[c] != 0:
				continue
			var walls8 := 0
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					if ox == 0 and oy == 0:
						continue
					var nx := x + ox
					var ny := y + oy
					if nx < 0 or ny < 0 or nx >= W or ny >= H or grid[ny * W + nx] == WALL:
						walls8 += 1
			var rid := room_id[c]
			var base := lin(TH.corridor if corridor[c] != 0 else TH.floor)
			if rid >= 0 and rooms[rid].type != DungeonGenerator.COMBAT:
				base = base.lerp(lin(TINT[rooms[rid].type]), 0.17)
			if doorway[c] != 0:
				base = mulc(base, 1.14)
			if moss_mask.has(c):
				base = base.lerp(lin(0x4c7a42), 0.32)
			if lava and pool_adj.call(x, y):
				base = base.lerp(lin(0xff7a33), 0.3)
			base = mulc(base, 1.0 - 0.11 * mini(walls8, 4))
			base = mulc(base, 0.965 if ((x + y) & 1) == 1 else 1.0)
			base = mulc(base, cell_rng.f(0.94, 1.06))
			floor_colors_base.append(base)
			var diff: float = rooms[rid].difficulty if rid >= 0 else (float(bfs[c]) / max_bfs if max_bfs > 0 else 0.5)
			floor_colors_heat.append(mulc(heat_a.lerp(heat_b, minf(1.0, diff)), 0.55 + 0.45 * (1.0 - 0.09 * mini(walls8, 4))))
			fs.add(wx.call(x), cell_rng.f(-0.02, 0.008), wz.call(y), 1, 1, 1, 0, base, maxi(0, bfs[c]) * D_STEP)
	batches.floor = _batch("floor", fs, geo.floor, mat.stone, "pop", 0.34, 2)

	# walls + trim caps
	var near_floor_bfs := func(x: int, y: int) -> int:
		var b := 10000
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var nx := x + ox
				var ny := y + oy
				if nx >= 0 and ny >= 0 and nx < W and ny < H and bfs[ny * W + nx] >= 0:
					b = mini(b, bfs[ny * W + nx])
		return 0 if b == 10000 else b
	# with ceilings on, each wall rises to the tallest ceiling corner next to it
	var ceil_on := ceiling_mode != DungeonCeilings.Mode.OFF
	var solid := ceiling_mode == DungeonCeilings.Mode.SOLID
	var wall_need := PackedFloat32Array()
	if ceil_on:
		ceiling_plan = DungeonCeilings.plan(d, ceiling_scale)
		wall_need = _wall_heights(d, ceiling_plan, DungeonCeilings.SHELL if solid else 0.0)
	var ws := InstSet.new()
	var cs := InstSet.new()
	for y in H:
		for x in W:
			if grid[y * W + x] != WALL:
				continue
			# rng draws stay in the original order, so props match with ceilings on or off
			var jitter := cell_rng.f(-0.25, 0.25)
			var h := 2.0 + jitter
			var dl: float = near_floor_bfs.call(x, y) * D_STEP + 0.30
			var wcol := mulc(lin(TH.wall), cell_rng.f(0.9, 1.08))
			var ccol := mulc(lin(TH.cap), cell_rng.f(0.92, 1.1))
			if ceil_on and wall_need[y * W + x] > 0.0:
				h = wall_need[y * W + x] + 0.1 + absf(jitter) * 0.5
			# tall walls are stacked from ~2-unit blocks so the stone isn't stretched
			var n := 1 if h <= 2.4 else ceili(h / 2.2)
			var seg := h / n
			for k in n:
				ws.add(wx.call(x), k * seg, wz.call(y), 1, seg, 1, 0, wcol, dl + k * 0.05)
			cs.add(wx.call(x), h, wz.call(y), 1, 1, 1, 0, ccol, dl + 0.12 + (n - 1) * 0.05)
	batches.wall = _batch("wall", ws, geo.wall, mat.stone, "rise", 0.42, 1)
	batches.wallCap = _batch("wallCap", cs, geo.wallCap, mat.stone, "pop", 0.3, 1)
	if ceiling_mode == DungeonCeilings.Mode.CUTAWAY or solid:
		ceiling = _build_ceiling(d, ceiling_plan, TH, solid)
		group.add_child(ceiling)
		_ceiling_reveal = Vector2(max_bfs * D_STEP + 0.5, max_bfs * D_STEP + 1.2)

	# prop instance sets
	var S := {}
	for k in ["pillar", "arch", "archL", "torchArm", "flame", "flameCore", "debrisA", "debrisB", "debrisC",
			"chest", "chestTrim", "chestGlow", "grave", "sarco", "candle", "bone", "icicle", "shardIce",
			"roots", "moss", "crackD", "skirt", "bannerRod", "bannerCloth", "emblem", "spawn1", "spawn2",
			"spawn3", "band2", "band3", "crystal", "ring", "plinth", "platform", "brazier", "coals", "basin",
			"bossGlow", "bossRock"]:
		S[k] = InstSet.new()
	var pd := func(x: int, y: int) -> float: return maxi(0, bfs[y * W + x]) * D_STEP + 0.62
	var shaft_at: Array = []
	var portal_xz = null
	var rune_xz = null
	var acc_c := lin(TH.accent)

	for p in d.props:
		var X: float = wx.call(p.x)
		var Z: float = wz.call(p.y)
		var dl: float = pd.call(p.x, p.y)
		match p.kind:
			"pillar":
				var s: float = p.scale * 1.15
				S.pillar.add(X, 0, Z, s, s, s, cell_rng.i(0, 3) * PI / 2, lin(TH.pillar), dl)
			"debris":
				var dset: InstSet = [S.debrisA, S.debrisB, S.debrisC][int(p.get("v", 0))]
				dset.add(X, 0, Z, p.scale, p.scale * 0.85, p.scale, p.rot, lerpc(TH.debris[0], TH.debris[1], cell_rng.raw()), dl)
			"chest":
				S.chest.add(X, 0, Z, 1, 1, 1, p.rot, lin(0x8a5a2c), dl)
				S.chestTrim.add(X, 0, Z, 1, 1, 1, p.rot, lin(0xc8a24a), dl)
				S.chestGlow.add(X, 0, Z, 1, 1, 1, p.rot, lin(0xffd27a), dl + 0.15)
			"shrineCrystal":
				S.plinth.add(X, 0, Z, 1, 1, 1, p.rot, lerpc(TH.pillar, 0xffffff, 0.12), dl)
				S.crystal.add(X, 1.4, Z, 1.05, 1.05, 1.05, p.rot, lin(0x8fbcff), dl + 0.2)
				for k in 4:
					var a := k * PI / 2 + PI / 4
					var cx := X + cos(a) * 0.36
					var cz := Z + sin(a) * 0.36
					S.candle.add(cx, 0.5, cz, 0.8, 0.8, 0.8, 0, lin(0xd8cba8), dl + 0.15)
					S.flameCore.add(cx, 0.65, cz, 0.5, 0.5, 0.5, 0, lin(TH.flameCore), dl + 0.25)
				shaft_at.append([X, Z, 1.0])
			"ring":
				S.platform.add(X, -0.02, Z, 1, 1, 1, 0, lerpc(TH.floor, 0xffffff, 0.1), dl)
				S.ring.add(X, 0.16, Z, 1, 1, 1, 0, lin(0x3fd0bb), dl + 0.1)
				S.pillar.add(X - 1.45, 0.1, Z, 0.72, 0.72, 0.72, 0, lin(TH.pillar), dl + 0.15)
				S.pillar.add(X + 1.45, 0.1, Z, 0.72, 0.72, 0.72, 0, lin(TH.pillar), dl + 0.15)
				portal_xz = Vector2(X, Z)
				shaft_at.append([X, Z, 0.9])
			"bossCrystal":
				S.bossGlow.add(X, 0, Z, 1.15, 1.15, 1.15, p.rot, lin(0xff4636), dl)
				S.bossGlow.add(X + 0.55, 0, Z - 0.42, 0.6, 0.75, 0.6, p.rot + 1.2, lin(0xff6a45), dl + 0.12)
				S.bossRock.add_t(X - 0.62, 0, Z + 0.42, 0.75, 0.8, 0.75, 0.05, p.rot + 2.1, -0.06, lin(0x4a3336), dl + 0.15)
				S.bossRock.add_t(X + 0.75, 0, Z + 0.55, 0.55, 0.6, 0.55, -0.06, p.rot + 3.6, 0.05, lin(0x51383a), dl + 0.2)
				S.bossRock.add_t(X - 0.5, 0, Z - 0.62, 0.5, 0.55, 0.5, 0.04, p.rot + 4.9, 0.04, lin(0x452f31), dl + 0.24)
				var r: Dictionary = rooms[p.room_id]
				rune_xz = [X, Z, minf(1.6, maxf(0.8, (mini(r.w, r.h) / 2.0 - 1.5) / 2.3))]
			"brazier":
				S.brazier.add(X, 0, Z, 1, 1, 1, cell_rng.f(0, 6.28), lin(0x3a3f4a), dl)
				S.coals.add(X, 0, Z, 1, 1, 1, 0, lin(0xff7a30), dl + 0.1)
				S.flame.add(X, 0.62, Z, 1.35, 1.35, 1.35, 0, lin(TH.flame), dl + 0.12)
				S.flameCore.add(X, 0.66, Z, 1.3, 1.3, 1.3, 0, lin(TH.flameCore), dl + 0.12)
			"grave":
				var rx := cell_rng.f(-0.08, 0.08)
				var rz := cell_rng.f(-0.13, 0.13)
				S.grave.add_t(X, 0, Z, p.scale, p.scale, p.scale, rx, p.rot, rz, lerpc(TH.wall, 0xffffff, 0.15), dl)
			"sarco":
				S.sarco.add(X, 0, Z, 1, 1, 1, p.rot, lerpc(TH.pillar, 0xffffff, 0.08), dl)
			"candle":
				S.candle.add(X, 0, Z, p.scale, p.scale, p.scale, 0, lin(0xd8cba8), dl)
				S.flameCore.add(X, 0.19 * p.scale, Z, 0.55, 0.55, 0.55, 0, lin(TH.flameCore), dl + 0.1)
			"icicle":
				S.icicle.add(X + p.dx * 0.42, 1.75, Z + p.dy * 0.42, p.scale, p.scale, p.scale, p.rot,
					lin(0xbfe2ff), near_floor_bfs.call(p.x, p.y) * D_STEP + 0.7)
			"shardIce":
				var rx := cell_rng.f(-0.15, 0.15)
				var rz := cell_rng.f(-0.15, 0.15)
				S.shardIce.add_t(X, -0.1, Z, p.scale, p.scale, p.scale, rx, p.rot, rz, lin(0xcfeaff), dl)
			"roots":
				S.roots.add(X, 0, Z, p.scale, p.scale, p.scale, atan2(p.dx, p.dy),
					lin(0x5a4632), near_floor_bfs.call(p.x, p.y) * D_STEP + 0.6)
			"moss":
				S.moss.add(X, 0, Z, p.scale, p.scale, p.scale, p.rot, lerpc(0x3f6b3a, 0x5a8a4a, cell_rng.raw()), dl)
			"crack":
				# centred on the pool/lake edge so branches radiate outward
				var cx: float = X - p.get("dx", 0) * 0.5
				var cz: float = Z - p.get("dy", 0) * 0.5
				var vc := 0x9fd8ff if p.get("ice", false) else (0x86c05a if TH.pools != null and TH.pools.mode == 3 else 0xff6a28)
				S.crackD.add(cx, 0, cz, p.scale, p.scale, p.scale, p.rot, lin(vc), dl)
			"bones":
				S.bone.add(X, 0, Z, p.scale, p.scale, p.scale, p.rot, lin(0xcfc4a4), dl)
			"banner":
				var ry := atan2(p.dx, p.dy)
				var bx: float = X + p.dx * 0.54
				var bz: float = Z + p.dy * 0.54
				var bdl: float = near_floor_bfs.call(p.x, p.y) * D_STEP + 0.7
				S.bannerRod.add(bx, 1.98, bz, 1, 1, 1, ry, lin(0x6a5a3a), bdl)
				S.bannerCloth.add(bx + p.dx * 0.03, 1.96, bz + p.dy * 0.03, 1, 1, 1, ry, lin(TH.cloth), bdl + 0.05)
				S.emblem.add(bx + p.dx * 0.06, 1.6, bz + p.dy * 0.06, 1, 1, 1, ry, acc_c, bdl + 0.1)

	# torches
	for t in d.torches:
		var ry := atan2(t.dx, t.dy)
		var X: float = wx.call(t.x) + t.dx * 0.5
		var Z: float = wz.call(t.y) + t.dy * 0.5
		var dl: float = near_floor_bfs.call(t.x, t.y) * D_STEP + 0.66
		S.torchArm.add(X, 1.02, Z, 1, 1, 1, ry, lin(0x4a4038), dl)
		S.flame.add(X + t.dx * 0.16, 1.5, Z + t.dy * 0.16, 1.2, 1.2, 1.2, 0, lin(TH.flame), dl + 0.08)
		S.flameCore.add(X + t.dx * 0.16, 1.53, Z + t.dy * 0.16, 1.2, 1.2, 1.2, 0, lin(TH.flameCore), dl + 0.08)

	# spawn markers: three authored tiers
	for sp in d.spawns:
		var X: float = wx.call(sp.x)
		var Z: float = wz.call(sp.y)
		var dl: float = pd.call(sp.x, sp.y) + 0.1
		var rot := cell_rng.f(0, 6.28)
		if sp.tier == 1:
			S.spawn1.add(X, 0, Z, 1, 1, 1, rot, lin(0x5f4b45), dl)
			S.band2.add(X, 0.14, Z, 0.7, 0.7, 0.7, rot, lin(0xb03a2a), dl + 0.08)
		elif sp.tier == 2:
			S.spawn2.add(X, 0, Z, 1, 1, 1, rot, lin(0x5a4348), dl)
			S.band2.add(X, 0.55, Z, 1, 1, 1, rot, lin(0xd8433a), dl + 0.1)
		else:
			S.spawn3.add(X, 0, Z, 1, 1, 1, rot, lin(0x4c4258), dl)
			S.band3.add(X, 0.62, Z, 1, 1, 1, rot, lin(0x9b6cf0), dl + 0.1)
			S.crystal.add(X, 1.98, Z, 0.42, 0.42, 0.42, rot, lin(0xb794ff), dl + 0.2)

	# doorway arches
	for a in d.arches:
		var X: float = wx.call(a.x)
		var Z: float = wz.call(a.y)
		var half: float = a.len / 2.0 + 0.15
		var dl_a: float = near_floor_bfs.call(DungeonRng.js_round(a.x), DungeonRng.js_round(a.y)) * D_STEP + 0.7
		var col := lerpc(TH.wall, 0xffffff, 0.12)
		if a.px == 1:
			S.arch.add(X - half, 0, Z, 1, 1, 1, 0, col, dl_a)
			S.arch.add(X + half, 0, Z, 1, 1, 1, 0, col, dl_a)
			S.archL.add(X, 1.62, Z, a.len + 0.42, 1, 1, 0, col, dl_a + 0.1)
		else:
			S.arch.add(X, 0, Z - half, 1, 1, 1, 0, col, dl_a)
			S.arch.add(X, 0, Z + half, 1, 1, 1, 0, col, dl_a)
			S.archL.add(X, 1.62, Z, a.len + 0.42, 1, 1, PI / 2, col, dl_a + 0.1)

	# liquid pockets + frozen lakes
	if TH.pools != null:
		liquid_mat.set_shader_parameter("u_mode", float(TH.pools.mode))
		liquid_mat.set_shader_parameter("u_col_a", DungeonThemes.srgb(TH.pools.colA))
		liquid_mat.set_shader_parameter("u_col_b", DungeonThemes.srgb(TH.pools.colB))
		liquid_mat.set_shader_parameter("u_glow", float(TH.pools.glow))
	if d.pools.size() > 0:
		var skirt_c := 0xff5a1f if TH.pools.mode == 0 else (0x33531e if TH.pools.mode == 3 else 0x11463c)
		for p in d.pools:
			var dl: float = near_floor_bfs.call(p.x, p.y) * D_STEP + 0.5
			S.basin.add(wx.call(p.x), 0, wz.call(p.y), 1, 1, 1, 0, lerpc(TH.wall, 0x000000, 0.35), dl)
			var sx := cell_rng.f(0.85, 1.25)
			var sz := cell_rng.f(0.85, 1.25)
			S.skirt.add(wx.call(p.x), 0, wz.call(p.y), sx, 1, sz, cell_rng.f(0, 6.28), lin(skirt_c), dl + 0.15)
		var m := _liquid_mesh(d.pools, wx, wz, -0.08)
		group.add_child(m)
		fx.liquids.append(m)
	if d.lake_cells.size() > 0:
		var m := _liquid_mesh(d.lake_cells, wx, wz, -0.12)
		group.add_child(m)
		fx.liquids.append(m)

	var set_defs := [
		["pillar", "pillar", "stone", "rise", 0.4, 1], ["arch", "archPost", "stone", "rise", 0.45, 1],
		["archL", "archLintel", "stone", "pop", 0.35, 1], ["torchArm", "torch", "trim", "pop", 0.3, 0],
		["flame", "flame", "glow", "pop", 0.3, 0], ["flameCore", "flameCore", "glow", "pop", 0.3, 0],
		["debrisA", "debrisA", "stone", "pop", 0.3, 2], ["debrisB", "debrisB", "stone", "pop", 0.3, 2],
		["debrisC", "debrisC", "stone", "pop", 0.3, 2], ["chest", "chestBody", "stone", "pop", 0.35, 1],
		["chestTrim", "chestTrim", "trim", "pop", 0.35, 0], ["chestGlow", "chestSeam", "glow", "pop", 0.4, 0],
		["grave", "grave", "stone", "rise", 0.4, 1], ["sarco", "sarco", "stone", "pop", 0.4, 1],
		["candle", "candle", "stone", "pop", 0.3, 0], ["bone", "bone", "stone", "pop", 0.3, 0],
		["icicle", "icicle", "ice", "pop", 0.35, 0], ["shardIce", "shard", "ice", "pop", 0.35, 0],
		["roots", "roots", "bark", "rise", 0.5, 1], ["moss", "moss", "moss", "pop", 0.4, 0],
		["crackD", "crack", "crack", "pop", 0.4, 0], ["skirt", "skirt", "skirt", "pop", 0.5, 0],
		["bannerRod", "bannerRod", "trim", "pop", 0.3, 0], ["bannerCloth", "bannerCloth", "cloth", "rise", 0.4, 0],
		["emblem", "emblem", "glow", "pop", 0.3, 0], ["spawn1", "spawn1", "stone", "rise", 0.4, 1],
		["spawn2", "spawn2", "stone", "rise", 0.4, 1], ["spawn3", "spawn3", "stone", "rise", 0.4, 1],
		["band2", "band2", "glow", "pop", 0.3, 0], ["band3", "band3", "glow", "pop", 0.3, 0],
		["crystal", "crystal", "glow", "pop", 0.4, 0], ["ring", "ring", "glow", "pop", 0.4, 0],
		["plinth", "plinth", "stone", "pop", 0.4, 1], ["platform", "platform", "stone", "pop", 0.45, 2],
		["brazier", "brazier", "trim", "pop", 0.35, 1], ["coals", "coals", "glow", "pop", 0.35, 0],
		["basin", "basin", "stone", "pop", 0.3, 0], ["bossGlow", "bossShard", "glow", "rise", 0.5, 0],
		["bossRock", "bossShard", "stone", "rise", 0.5, 1],
	]
	for sd in set_defs:
		batches[sd[0]] = _batch(sd[0], S[sd[0]], geo[sd[1]], mat[sd[2]], sd[3], sd[4], sd[5])

	# hero single meshes: portal swirl, boss rune ring, god-ray shafts
	if portal_xz != null:
		var m := _single("portal", geo.portal, mat.portal)
		m.position = Vector3(portal_xz.x, 0.12, portal_xz.y)
		fx.spinners.append([m, 0.55])
	if rune_xz != null:
		var m := _single("runeRing", geo.runeRing, mat.rune)
		m.position = Vector3(rune_xz[0], 0.06, rune_xz[1])
		m.scale = Vector3.ONE * rune_xz[2]
		fx.spinners.append([m, -0.16])
	if DungeonThemes.flag(TH, "shafts"):
		var big: Array = []
		for r in rooms:
			if r.type == DungeonGenerator.COMBAT and not r.lake:
				big.append(r)
		big.sort_custom(func(a, b): return a.w * a.h > b.w * b.h)
		for i in mini(2, big.size()):
			shaft_at.append([wx.call(big[i].cx), wz.call(big[i].cy), 1.3])
	for s in shaft_at:
		var m := _single("shaft", geo.shaft, mat.shaft)
		m.position = Vector3(s[0], 0, s[1])
		m.scale = Vector3.ONE * s[2]
		if ceiling:
			# stop the shaft (6 units tall) at the ceiling
			var c := clampi(roundi(s[1] + hh - 0.5), 0, H - 1) * W + clampi(roundi(s[0] + hw - 0.5), 0, W - 1)
			var reg := DungeonCeilings.region_of(ceiling_plan, room_id, c)
			m.scale.y = minf(s[2], DungeonCeilings.height_at(reg, s[0] + hw - 0.5, s[1] + hh - 0.5) / 6.0)
		fx.shafts.append(m)

	_build_particles(d, TH, cell_rng, wx, wz, shaft_at)

	# directional-light shadow coverage
	sun.directional_shadow_max_distance = 220.0 + maxf(W, H) * 1.3 + 40.0

	# lights: key lights + farthest-point sample of torches
	var budget := 12
	var keys: Array = []
	keys.append({"x": rooms[d.entrance].cx, "y": rooms[d.entrance].cy, "col": 0x3fd0bb, "i": 1.0, "dist": 13.0, "ry": 1.6})
	keys.append({"x": rooms[d.boss].cx, "y": rooms[d.boss].cy, "col": 0xff4030, "i": 1.7, "dist": 17.0, "ry": 2.2})
	for r in rooms:
		if r.type == DungeonGenerator.SHRINE:
			keys.append({"x": r.cx, "y": r.cy, "col": 0x6f9dff, "i": 1.0, "dist": 12.0, "ry": 1.6})
			break
	var tb := maxi(4, budget - keys.size())
	var chosen: Array = []
	if d.torches.size() > 0:
		chosen.append(d.torches[0])
		while chosen.size() < mini(tb, d.torches.size()):
			var best = null
			var bd := -1
			for t in d.torches:
				var dm := 1000000000
				for c in chosen:
					dm = mini(dm, (t.x - c.x) * (t.x - c.x) + (t.y - c.y) * (t.y - c.y))
				if dm > bd:
					bd = dm
					best = t
			chosen.append(best)
	var li := 0
	for k in keys:
		_add_light(Vector3(wx.call(k.x), k.ry, wz.call(k.y)), k.col, k.i, k.dist, li * 2.1)
		li += 1
	for t in chosen:
		_add_light(Vector3(wx.call(t.x) + t.dx * 0.6, 1.7, wz.call(t.y) + t.dy * 0.6),
			TH.torchLight[0], TH.torchLight[1], TH.torchLight[2], li * 1.7)
		li += 1

	_build_overlay(d, wx, wz)
	anim_end = 2.3 + (max_bfs * D_STEP + 1.2) + 0.8


func _add_light(pos: Vector3, col: int, intensity: float, dist: float, ph: float) -> void:
	var L := OmniLight3D.new()
	L.light_color = DungeonThemes.srgb(col)
	L.omni_range = dist
	L.omni_attenuation = 2.0  # inverse-square, like three.js decay = 2
	L.shadow_enabled = false
	L.position = pos
	L.set_meta("base", intensity)
	L.set_meta("ph", ph)
	L.set_meta("ramp", 1.0)
	L.light_energy = intensity * OMNI_K
	group.add_child(L)
	lights.append(L)


## The custom part for a set and the DungeonThemeParts that supplied it:
## the theme's resource first, then the default one. [null, null] when none.
func _custom_part(set_key: String) -> Array:
	for p in [parts, default_parts]:
		if p != null:
			var r: Resource = p.part_for(set_key)
			if r != null:
				return [r, p]
	return [null, null]


## Height each wall cell must reach: the highest ceiling corner of any covered
## (floor or pool) cell around it, plus `extra`. 0 where no covered cell touches.
static func _wall_heights(d: Dictionary, p: Dictionary, extra: float) -> PackedFloat32Array:
	var W: int = d.W
	var H: int = d.H
	var grid: PackedByteArray = d.grid
	var room_id: PackedInt32Array = d.room_id
	var top := PackedFloat32Array()
	top.resize(W * H)
	for y in H:
		for x in W:
			var c := y * W + x
			if grid[c] == FLOOR or grid[c] == POOL:
				var hs := DungeonCeilings.cell_corners(DungeonCeilings.region_of(p, room_id, c), x, y)
				top[c] = maxf(maxf(hs[0], hs[1]), maxf(hs[2], hs[3])) + extra
	var need := PackedFloat32Array()
	need.resize(W * H)
	for y in H:
		for x in W:
			if grid[y * W + x] != WALL:
				continue
			var m := 0.0
			for oy in range(-1, 2):
				for ox in range(-1, 2):
					var nx := x + ox
					var ny := y + oy
					if nx >= 0 and ny >= 0 and nx < W and ny < H:
						m = maxf(m, top[ny * W + nx])
			need[y * W + x] = m
	return need


## One mesh for every ceiling: a quad per covered cell at its corner heights
## (facing down), step faces where two regions of different height meet, and in
## SOLID mode an outer shell facing up.
func _build_ceiling(d: Dictionary, p: Dictionary, TH: Dictionary, solid: bool) -> MeshInstance3D:
	var W: int = d.W
	var H: int = d.H
	var grid: PackedByteArray = d.grid
	var room_id: PackedInt32Array = d.room_id
	var hw := W / 2.0
	var hh := H / 2.0
	var shell := DungeonCeilings.SHELL if solid else 0.0
	var crng := DungeonRng.new((int(d.seed) ^ 0x2C3E1105) & DungeonRng.MASK32)
	var base := mulc(lin(TH.wall), 0.9)
	var covered := func(c: int) -> bool: return grid[c] == FLOOR or grid[c] == POOL
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for y in H:
		for x in W:
			var c := y * W + x
			if not covered.call(c):
				continue
			var reg := DungeonCeilings.region_of(p, room_id, c)
			var hs := DungeonCeilings.cell_corners(reg, x, y)
			var col := mulc(base, crng.f(0.86, 1.04))
			var gx := [x - 0.5, x + 0.5, x + 0.5, x - 0.5]
			var gy := [y - 0.5, y - 0.5, y + 0.5, y + 0.5]
			var pts: Array[Vector3] = []
			var nrm: Array[Vector3] = []
			for i in 4:
				pts.append(Vector3(gx[i] - hw + 0.5, hs[i], gy[i] - hh + 0.5))
				nrm.append(DungeonCeilings.normal_at(reg, gx[i], gy[i]))
			_quad(st, pts, nrm, col, Vector3.DOWN)
			if solid:
				var up: Array[Vector3] = []
				var un: Array[Vector3] = []
				for i in 4:
					up.append(pts[i] + Vector3(0, shell, 0))
					un.append(-nrm[i])
				_quad(st, up, un, mulc(lin(TH.cap), crng.f(0.9, 1.05)), Vector3.UP)
			# steps to the right (+x) and below (+y) neighbours of another region
			for dir in [Vector2i(1, 0), Vector2i(0, 1)]:
				var nx: int = x + dir.x
				var ny: int = y + dir.y
				if nx >= W or ny >= H:
					continue
				var nc := ny * W + nx
				if not covered.call(nc) or room_id[nc] == room_id[c]:
					continue
				var nh := DungeonCeilings.cell_corners(DungeonCeilings.region_of(p, room_id, nc), nx, ny)
				# shared edge: this cell's corners 1,2 (right) or 3,2 (below);
				# the neighbour's 0,3 (left) or 0,1 (top)
				var a := [1, 2] if dir.x == 1 else [3, 2]
				var b := [0, 3] if dir.x == 1 else [0, 1]
				var e0: Vector3 = pts[a[0]]
				var e1: Vector3 = pts[a[1]]
				var lo0 := minf(hs[a[0]], nh[b[0]])
				var hi0 := maxf(hs[a[0]], nh[b[0]]) + shell
				var lo1 := minf(hs[a[1]], nh[b[1]])
				var hi1 := maxf(hs[a[1]], nh[b[1]]) + shell
				if hi0 - lo0 < 0.01 and hi1 - lo1 < 0.01:
					continue
				var q: Array[Vector3] = [Vector3(e0.x, lo0, e0.z), Vector3(e1.x, lo1, e1.z),
					Vector3(e1.x, hi1, e1.z), Vector3(e0.x, hi0, e0.z)]
				var n := Vector3(dir.x, 0, dir.y)
				_quad(st, q, [n, n, n, n], col, n)
				_quad(st, q, [-n, -n, -n, -n], col, -n)
	var mi := MeshInstance3D.new()
	mi.name = "Ceiling"
	mi.mesh = st.commit()
	# fake bounce light from the floor, in the theme's floor colour
	var cm: ShaderMaterial = mat.ceiling
	cm.set_shader_parameter("bounce_color", DungeonThemes.srgb(TH.floor))
	mi.material_override = cm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if solid else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Two triangles for quad p0..p3, wound so the front face points along `facing`.
static func _quad(st: SurfaceTool, p: Array[Vector3], n: Array[Vector3], col: Color, facing: Vector3) -> void:
	for t in [[0, 1, 2], [0, 2, 3]]:
		var i0: int = t[0]
		var i1: int = t[1]
		var i2: int = t[2]
		# Godot's front face is clockwise; Plane(a, b, c) gives its normal
		if (p[i0] - p[i2]).cross(p[i0] - p[i1]).dot(facing) < 0.0:
			var tmp := i1
			i1 = i2
			i2 = tmp
		for i in [i0, i1, i2]:
			st.set_color(col)
			st.set_normal(n[i])
			st.add_vertex(p[i])


func _batch(key: String, s: InstSet, mesh: Mesh, material: Material, mode: String, dur: float, shadow: int) -> Batch:
	var b := Batch.new()
	b.inst = s
	b.mode = mode
	b.dur = dur
	var override_mat: Material = material
	var custom := _custom_part(key)
	if custom[0] != null:
		var src: DungeonThemeParts = custom[1]
		if custom[0] is PackedScene and src.scene_mode == DungeonThemeParts.SceneMode.INSTANCE_NODES:
			var holder := Node3D.new()
			holder.name = key
			for i in s.n:
				var inst: Node3D = (custom[0] as PackedScene).instantiate()
				holder.add_child(inst)
				b.nodes.append(inst)
			b.node = holder
			group.add_child(holder)
			write_instances(b, INF)
			return b
		var cm: Mesh = custom[0] if custom[0] is Mesh else PartMeshes.flatten_scene(custom[0])
		mesh = PartMeshes.with_fallback_materials(cm, material)
		override_mat = material if src.use_theme_tint else null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true  # must be set before instance_count
	mm.mesh = mesh
	mm.instance_count = maxi(s.n, 1)
	mm.visible_instance_count = s.n
	for i in s.n:
		mm.set_instance_color(i, s.col[i])
	b.mm = mm
	var node := MultiMeshInstance3D.new()
	node.name = key
	node.multimesh = mm
	node.material_override = override_mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow == 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b.node = node
	group.add_child(node)
	write_instances(b, INF)
	return b


## One-off mesh (portal, rune ring, light shaft), or its custom Mesh/PackedScene.
func _single(key: String, mesh: Mesh, material: Material) -> Node3D:
	var custom := _custom_part(key)
	if custom[0] is PackedScene:
		var inst: Node3D = (custom[0] as PackedScene).instantiate()
		group.add_child(inst)
		return inst
	var m := MeshInstance3D.new()
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if custom[0] is Mesh:
		m.mesh = PartMeshes.with_fallback_materials(custom[0], material)
		if (custom[1] as DungeonThemeParts).use_theme_tint:
			m.material_override = material
	else:
		m.mesh = mesh
		m.material_override = material
	group.add_child(m)
	return m


static func ease_out_cubic(t: float) -> float:
	return 1.0 - pow(1.0 - t, 3.0)


static func ease_out_back(t: float) -> float:
	var c := 1.70158
	return 1.0 + (c + 1.0) * pow(t - 1.0, 3.0) + c * pow(t - 1.0, 2.0)


## Write every instance's transform for reveal time `t` (INF = fully built).
func write_instances(b: Batch, t: float) -> void:
	var s := b.inst
	var all_done := true
	for i in s.n:
		var k := (t - s.delay[i]) / b.dur
		if k < 1.0:
			all_done = false
		k = clampf(k, 0.0001, 1.0)
		var sc: Vector3
		if b.mode == "rise":
			sc = Vector3(s.sx[i], s.sy[i] * maxf(ease_out_cubic(k), 0.0001), s.sz[i])
		else:
			var m := maxf(ease_out_back(k) * minf(1.0, k * 8.0), 0.0001)
			sc = Vector3(s.sx[i] * m, s.sy[i] * m, s.sz[i] * m)
		var bas := GeoKit.euler_xyz(Vector3(s.rx[i], s.ry[i], s.rz[i])) * Basis.from_scale(sc)
		b.set_xform(i, Transform3D(bas, Vector3(s.px[i], s.py[i], s.pz[i])))
	b.settled = all_done


func settle_all() -> void:
	for k in batches:
		write_instances(batches[k], INF)
	_reveal_ceiling(INF)


## The ceiling grows up from the floor once the walls are up.
func _reveal_ceiling(tt: float) -> void:
	if not ceiling:
		return
	var k := ease_out_cubic(clampf((tt - _ceiling_reveal.x) / (_ceiling_reveal.y - _ceiling_reveal.x), 0.0, 1.0))
	ceiling.visible = k > 0.0
	ceiling.scale = Vector3(1, maxf(k, 0.0001), 1)


func unsettle_all() -> void:
	for k in batches:
		batches[k].settled = false
	_reveal_ceiling(-1e9)


# ------------------------------------------------------------------ liquids / particles

func _liquid_mesh(cells: Array, wx: Callable, wz: Callable, y: float) -> MeshInstance3D:
	var key := {}
	for c in cells:
		key[c] = true
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var cols := PackedColorArray()
	var ce := [Vector2(-0.5, -0.5), Vector2(-0.5, 0.5), Vector2(0.5, 0.5), Vector2(-0.5, -0.5), Vector2(0.5, 0.5), Vector2(0.5, -0.5)]
	for c in cells:
		var x0: float = wx.call(c.x) - 0.51
		var x1: float = wx.call(c.x) + 0.51
		var z0: float = wz.call(c.y) - 0.51
		var z1: float = wz.call(c.y) + 0.51
		v.append_array(PackedVector3Array([Vector3(x0, y, z0), Vector3(x0, y, z1), Vector3(x1, y, z1),
			Vector3(x0, y, z0), Vector3(x1, y, z1), Vector3(x1, y, z0)]))
		for e in ce:
			uv.append(e)
		var m := Color(
			0.0 if key.has(c + Vector2i(-1, 0)) else 1.0, 0.0 if key.has(c + Vector2i(1, 0)) else 1.0,
			0.0 if key.has(c + Vector2i(0, -1)) else 1.0, 0.0 if key.has(c + Vector2i(0, 1)) else 1.0)
		for k in 6:
			cols.append(m)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = liquid_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Ambient particles, emitted from sources that make physical sense per theme.
func _build_particles(d: Dictionary, TH: Dictionary, cell_rng: DungeonRng, wx: Callable, wz: Callable, shaft_at: Array) -> void:
	var spec: Dictionary = TH.particles
	var W: int = d.W
	var H: int = d.H
	var grid: PackedByteArray = d.grid
	var pts: Array = []  # Vector3(x, y, z)
	var kind: int = spec.kind
	if kind == 1:
		for p in d.pools:
			pts.append(Vector3(wx.call(p.x) + cell_rng.f(-0.3, 0.3), -0.02, wz.call(p.y) + cell_rng.f(-0.3, 0.3)))
		for t in d.torches:
			pts.append(Vector3(wx.call(t.x) + t.dx * 0.66, 1.5, wz.call(t.y) + t.dy * 0.66))
		for p in d.props:
			if p.kind == "brazier":
				pts.append(Vector3(wx.call(p.x), 0.62, wz.call(p.y)))
	elif kind == 3:
		for p in d.props:
			if p.kind == "grave" or p.kind == "sarco":
				var ox := cell_rng.f(-0.2, 0.2)
				var oz := cell_rng.f(-0.2, 0.2)
				pts.append(Vector3(wx.call(p.x) + ox, 0.3, wz.call(p.y) + oz))
			elif p.kind == "candle":
				pts.append(Vector3(wx.call(p.x), 0.25, wz.call(p.y)))
			elif p.kind == "bones":
				pts.append(Vector3(wx.call(p.x), 0.1, wz.call(p.y)))
		for p in d.pools:
			pts.append(Vector3(wx.call(p.x), 0, wz.call(p.y)))
	elif kind == 4:
		for p in d.props:
			if p.kind == "moss":
				var ox := cell_rng.f(-0.25, 0.25)
				var oz := cell_rng.f(-0.25, 0.25)
				pts.append(Vector3(wx.call(p.x) + ox, 0.05, wz.call(p.y) + oz))
			elif p.kind == "roots":
				pts.append(Vector3(wx.call(p.x) + p.dx * 0.8, cell_rng.f(0.2, 1.4), wz.call(p.y) + p.dy * 0.8))
		for p in d.pools:
			pts.append(Vector3(wx.call(p.x), 0, wz.call(p.y)))
	elif kind == 0:
		for s in shaft_at:
			for k in 10:
				var ox: float = cell_rng.f(-0.8, 0.8) * s[2]
				var oz: float = cell_rng.f(-0.8, 0.8) * s[2]
				pts.append(Vector3(s[0] + ox, cell_rng.f(0.3, 2.4), s[1] + oz))
		for t in d.torches:
			pts.append(Vector3(wx.call(t.x) + t.dx * 0.7, cell_rng.f(1.2, 1.9), wz.call(t.y) + t.dy * 0.7))
	else:
		for y in H:
			for x in W:
				if grid[y * W + x] == FLOOR and cell_rng.chance(0.25):
					pts.append(Vector3(wx.call(x), 0, wz.call(y)))
	if pts.is_empty():
		for y in H:
			for x in W:
				if grid[y * W + x] == FLOOR and cell_rng.chance(0.1):
					pts.append(Vector3(wx.call(x), 0, wz.call(y)))
	if pts.is_empty():
		return
	var n := mini(int(spec.n), maxi(40, pts.size() * 6))
	var v := PackedVector3Array(); v.resize(n)
	var uv := PackedVector2Array(); uv.resize(n)
	for i in n:
		v[i] = pts[cell_rng.i(0, pts.size() - 1)]
		uv[i] = Vector2(cell_rng.raw(), 0)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arr)
	part_mat.set_shader_parameter("u_kind", float(kind))
	part_mat.set_shader_parameter("u_color", DungeonThemes.srgb(spec.color))
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = part_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-1000, -50, -1000), Vector3(2000, 100, 2000))  # never frustum-cull
	group.add_child(mi)
	fx.parts = mi


# ------------------------------------------------------------------ graph overlay

func _line_mat(col: int, priority: int, point_size := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.albedo_color = DungeonThemes.srgb(col)
	m.render_priority = priority
	if point_size > 0.0:
		m.use_point_size = true
		m.point_size = point_size
	return m


func _overlay_lines(pairs: Array, col: int, y: float, wx: Callable, wz: Callable, priority: int) -> MeshInstance3D:
	var im := ImmediateMesh.new()
	if pairs.size() > 0:
		im.surface_begin(Mesh.PRIMITIVE_LINES)
		for e in pairs:
			var a: Dictionary = D.rooms[e.a]
			var b: Dictionary = D.rooms[e.b]
			im.surface_set_color(Color.WHITE)
			im.surface_add_vertex(Vector3(wx.call(a.cx), y, wz.call(a.cy)))
			im.surface_set_color(Color.WHITE)
			im.surface_add_vertex(Vector3(wx.call(b.cx), y, wz.call(b.cy)))
		im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	mi.material_override = _line_mat(col, priority)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	overlay.node.add_child(mi)
	return mi


func _build_overlay(d: Dictionary, wx: Callable, wz: Callable) -> void:
	var node := Node3D.new()
	node.name = "GraphOverlay"
	group.add_child(node)
	overlay = {"node": node, "wx": wx, "wz": wz}
	var centers: Array = []
	for r in d.rooms:
		centers.append([float(r.cx), float(r.cy)])
	var del_pairs: Array = []
	for e in Delaunay.edges(centers):
		del_pairs.append({"a": e[0], "b": e[1]})
	var mst: Array = []
	var loop: Array = []
	var crit: Array = []
	for e in d.edges:
		if e.is_loop: loop.append(e)
		else: mst.append(e)
		if e.is_critical: crit.append(e)
	overlay.del = _overlay_lines(del_pairs, 0x6a7385, 2.5, wx, wz, 10)
	overlay.mst = _overlay_lines(mst, 0xdfe4f0, 2.6, wx, wz, 11)
	overlay.loop = _overlay_lines(loop, 0x39d5e0, 2.65, wx, wz, 12)
	overlay.crit = _overlay_lines(crit, 0xff4d4d, 2.75, wx, wz, 13)
	# room dots
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_POINTS)
	for r in d.rooms:
		im.surface_set_color(DungeonThemes.srgb(TINT[r.type]))
		im.surface_add_vertex(Vector3(wx.call(r.cx), 2.85, wz.call(r.cy)))
	im.surface_end()
	var pts := MeshInstance3D.new()
	pts.mesh = im
	pts.material_override = _line_mat(0xffffff, 14, 6.0)
	node.add_child(pts)
	overlay.pts = pts
	# room rectangles (animated during the scatter/separate stages)
	var rects := MeshInstance3D.new()
	rects.mesh = ImmediateMesh.new()
	rects.material_override = _line_mat(0xffffff, 15)
	node.add_child(rects)
	overlay.rects = rects
	update_rects(1000.0)


func _set_alpha(mi: MeshInstance3D, a: float) -> void:
	var m: StandardMaterial3D = mi.material_override
	var c := m.albedo_color
	c.a = a
	m.albedo_color = c
	mi.visible = a > 0.001


func update_rects(t: float) -> void:
	var im: ImmediateMesh = overlay.rects.mesh
	im.clear_surfaces()
	var k := ease_out_cubic(clampf(t / 0.95, 0.0, 1.0))
	var wx: Callable = overlay.wx
	var wz: Callable = overlay.wz
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for r in D.rooms:
		var cx: float = r.sx0 + (r.cx - r.sx0) * k
		var cy: float = r.sy0 + (r.cy - r.sy0) * k
		var x0: float = wx.call(cx - r.w / 2.0)
		var x1: float = wx.call(cx + r.w / 2.0)
		var z0: float = wz.call(cy - r.h / 2.0)
		var z1: float = wz.call(cy + r.h / 2.0)
		var y := 0.35
		var col := DungeonThemes.srgb(TINT[r.type])
		for seg in [[x0, z0, x1, z0], [x1, z0, x1, z1], [x1, z1, x0, z1], [x0, z1, x0, z0]]:
			im.surface_set_color(col)
			im.surface_add_vertex(Vector3(seg[0], y, seg[1]))
			im.surface_set_color(col)
			im.surface_add_vertex(Vector3(seg[2], y, seg[3]))
	im.surface_end()


# ------------------------------------------------------------------ reveal + live animation

static func phase(t: float, a: float, b: float) -> float:
	return clampf((t - a) / (b - a), 0.0, 1.0)


func apply_reveal(t: float, graph_on: bool) -> void:
	update_rects(minf(t, 1.0))
	_set_alpha(overlay.rects, 0.9 * (1.0 - phase(t, 2.5, 3.2)))
	_set_alpha(overlay.del, 0.13 * phase(t, 0.95, 1.45) * (1.0 if graph_on else 1.0 - phase(t, 3.0, 3.6)))
	var resolved := phase(t, 1.55, 2.15)
	_set_alpha(overlay.mst, 0.7 * resolved * (1.0 if graph_on else 1.0 - phase(t, 3.2, 3.9)))
	_set_alpha(overlay.loop, 0.9 * resolved * (1.0 if graph_on else 1.0 - phase(t, 3.2, 3.9)))
	_set_alpha(overlay.crit, 0.95 * phase(t, 1.9, 2.35) * (1.0 if graph_on else 1.0 - phase(t, 3.4, 4.1)))
	_set_alpha(overlay.pts, 0.95 * phase(t, 0.15, 0.5) * (1.0 if graph_on else 1.0 - phase(t, 3.0, 3.6)))
	var tt := t - 2.3
	for k in batches:
		var b: Batch = batches[k]
		if not b.settled:
			write_instances(b, tt)
	_reveal_ceiling(tt)
	var light_ramp := phase(t, 2.6, anim_end * 0.85)
	for L in lights:
		L.set_meta("ramp", light_ramp)
	set_fx_ramp(phase(t, 2.7, maxf(3.6, anim_end * 0.8)))


func set_fx_ramp(v: float) -> void:
	liquid_mat.set_shader_parameter("u_op", v)
	part_mat.set_shader_parameter("u_ramp", v)
	mat.shaft.set_shader_parameter("opacity", 0.13 * v)
	mat.skirt.set_shader_parameter("opacity", 0.5 * v)
	mat.rune.set_shader_parameter("opacity", 0.85 * v)
	mat.portal.set_shader_parameter("opacity", 0.9 * v)


func set_overlay_static(graph_on: bool) -> void:
	set_fx_ramp(1.0)
	if overlay.is_empty():
		return
	update_rects(1000.0)
	_set_alpha(overlay.rects, 0.35 if graph_on else 0.0)
	_set_alpha(overlay.del, 0.13 if graph_on else 0.0)
	_set_alpha(overlay.mst, 0.7 if graph_on else 0.0)
	_set_alpha(overlay.loop, 0.9 if graph_on else 0.0)
	_set_alpha(overlay.crit, 0.95 if graph_on else 0.0)
	_set_alpha(overlay.pts, 0.95 if graph_on else 0.0)
	for L in lights:
		L.set_meta("ramp", 1.0)


## Per-frame: flicker flames, bob/spin crystals, drive shader time, flicker lights.
func live_update(time: float, tt: float, px_per_unit: float) -> void:
	for key in ["flame", "flameCore"]:
		if not batches.has(key):
			continue
		var b: Batch = batches[key]
		var s := b.inst
		for i in s.n:
			var k := clampf((tt - s.delay[i]) / b.dur, 0.0, 1.0)
			var g := maxf(0.0001, 1.0 if k >= 1.0 else ease_out_back(k) * minf(1.0, k * 8.0))
			var fl := 0.86 + 0.22 * sin(time * 11.0 + i * 2.7) * sin(time * 5.3 + i * 1.31)
			var sc := Vector3(s.sx[i] * g * (0.92 + 0.12 * sin(time * 13.0 + i * 3.1)), s.sy[i] * g * fl, s.sz[i] * g)
			b.set_xform(i, Transform3D(Basis.from_scale(sc),
				Vector3(s.px[i], s.py[i] + 0.03 * sin(time * 7.0 + i), s.pz[i])))
	if batches.has("crystal"):
		var b: Batch = batches.crystal
		var s := b.inst
		for i in s.n:
			var k := clampf((tt - s.delay[i]) / b.dur, 0.0, 1.0)
			var g := maxf(0.0001, 1.0 if k >= 1.0 else ease_out_back(k) * minf(1.0, k * 8.0))
			var bas := Basis(Vector3.UP, s.ry[i] + time * 0.9) * Basis.from_scale(Vector3(s.sx[i], s.sy[i], s.sz[i]) * g)
			b.set_xform(i, Transform3D(bas, Vector3(s.px[i], s.py[i] + 0.08 * sin(time * 2.1 + i * 1.7), s.pz[i])))
	liquid_mat.set_shader_parameter("u_time", time)
	part_mat.set_shader_parameter("u_time", time)
	part_mat.set_shader_parameter("u_zoom", px_per_unit)
	for sp in fx.spinners:
		sp[0].rotation.y = time * sp[1]
	for L in lights:
		var ph: float = L.get_meta("ph")
		L.light_energy = float(L.get_meta("base")) * OMNI_K * float(L.get_meta("ramp")) \
			* (0.84 + 0.22 * sin(time * 9.0 + ph) * sin(time * 4.7 + ph * 1.7))


# ------------------------------------------------------------------ toggles

func apply_heat(on: bool) -> void:
	if not batches.has("floor"):
		return
	var src := floor_colors_heat if on else floor_colors_base
	var mm: MultiMesh = batches.floor.mm
	if mm == null:  # custom floor instanced as scene nodes: no per-tile colours
		return
	for i in src.size():
		mm.set_instance_color(i, src[i])


func apply_object_vis() -> void:
	for cat in OBJ_MESHES:
		for k in OBJ_MESHES[cat]:
			if batches.has(k):
				batches[k].node.visible = obj_vis[cat]
	if fx.parts:
		fx.parts.visible = obj_vis.particles
	for m in fx.shafts:
		m.visible = obj_vis.particles
	for m in fx.liquids:
		m.visible = obj_vis.liquids
	for sp in fx.spinners:
		sp[0].visible = obj_vis.props
	for L in lights:
		L.visible = obj_vis.lights
