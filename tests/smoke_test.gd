extends SceneTree
## Smoke test: loads the main scene, forges every theme with animation, toggles
## every overlay/object layer and hotkey, and runs frames through the build reveal.
## Run: godot --headless -s res://tests/smoke_test.gd   (watch for SCRIPT ERROR lines)


func _init() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(5)
	for key in ["auto", "ancient", "molten", "frost", "grim", "verdant"]:
		main.theme_sel = key
		for rooms in [12, 80]:
			main.panel.rooms.set_value_no_signal(rooms)
			main.forge(true)
			await _frames(30)
			main._on_key(KEY_G)
			main._on_key(KEY_H)
			await _frames(3)
			main._on_key(KEY_SPACE)
			main._on_key(KEY_G)
			main._on_key(KEY_H)
			main._on_key(KEY_P)
			main._on_key(KEY_P)
			for cat in ["props", "torches", "particles", "liquids", "lights"]:
				main.view.obj_vis[cat] = false
			main.view.apply_object_vis()
			for cat in ["props", "torches", "particles", "liquids", "lights"]:
				main.view.obj_vis[cat] = true
			main.view.apply_object_vis()
			await _frames(3)
			print("forged %-8s rooms=%d  %s  lights=%d" % [key, rooms, main.panel.name_label.text, main.view.lights.size()])
	main._on_key(KEY_T)
	main._on_key(KEY_R)
	await _frames(10)

	# theme override toggles: values set on the nodes must survive a forge
	main.theme_overrides_environment = false
	main.theme_overrides_sun = false
	main.env.background_color = Color.MAGENTA
	main.sun.light_energy = 0.123
	main.theme_sel = "molten"
	main.forge(false)
	_check(main.env.background_color == Color.MAGENTA, "environment kept when override is off")
	_check(is_equal_approx(main.sun.light_energy, 0.123), "sun kept when override is off")
	main.theme_overrides_environment = true
	main.theme_overrides_sun = true
	main.forge(false)
	_check(main.env.background_color != Color.MAGENTA, "environment set when override is on")

	# custom parts: a Mesh, a merged PackedScene, and per-placement scene nodes
	var parts := DungeonThemeParts.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.95, 0.1, 0.95)
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.6, 0.2, 0.2)
	box.material = red
	parts.floor_tile = box
	parts.pillar = _scene_with_mesh(CylinderMesh.new(), false)
	main.molten_parts = parts
	var defaults := DungeonThemeParts.new()
	defaults.scene_mode = DungeonThemeParts.SceneMode.INSTANCE_NODES
	defaults.torch = _scene_with_mesh(SphereMesh.new(), true)
	main.default_parts = defaults
	main.forge(true)
	await _frames(40)
	main._on_key(KEY_SPACE)
	main._on_key(KEY_H)
	await _frames(3)
	var v: DungeonView = main.view
	_check(v.batches.floor.mm.mesh.surface_get_material(0) == red, "custom floor mesh keeps its material")
	_check(v.batches.floor.node.material_override == null, "custom floor is not re-tinted")
	_check(v.batches.pillar.mm.mesh.get_surface_count() == 1, "pillar scene merged into one mesh")
	_check(v.batches.torchArm.mm == null and v.batches.torchArm.nodes.size() == v.batches.torchArm.inst.n, "torch scene instanced per placement")
	_check(v.batches.torchArm.nodes.size() > 0 and v.batches.torchArm.nodes[0].get_child_count() == 2, "torch instance keeps its light")
	_check(v.batches.wall.mm.mesh == v.geo.wall, "unset slot falls back to the generated mesh")
	main.theme_sel = "ancient"
	main.forge(false)
	_check(v.batches.floor.mm.mesh == v.geo.floor, "theme without its own floor uses the generated one")
	_check(v.batches.torchArm.mm == null, "default parts apply to every theme")
	main.default_parts = null
	main.molten_parts = null

	# ceilings: every mode, animated and not; props and floors don't change
	main.theme_sel = "auto"
	main.ceiling_mode = DungeonCeilings.Mode.OFF
	main.forge(false)
	var base_pillars: int = v.batches.pillar.inst.n
	var base_floor_y: float = v.batches.floor.inst.py[0]
	var base_walls: int = v.batches.wall.inst.n
	_check(v.ceiling == null and v.ceiling_plan.is_empty(), "ceilings off: no ceiling")
	for m in [DungeonCeilings.Mode.RAISED_WALLS, DungeonCeilings.Mode.CUTAWAY, DungeonCeilings.Mode.SOLID]:
		main.ceiling_mode = m
		main.forge(true)
		await _frames(40)
		main._on_key(KEY_SPACE)
		await _frames(2)
		var top := 0.0
		for i in v.batches.wallCap.inst.n:
			top = maxf(top, v.batches.wallCap.inst.py[i])
		var label: String = DungeonCeilings.MODE_LABELS[m]
		_check(top > 6.0, label + ": walls rise to cathedral height (%.1f)" % top)
		_check(v.batches.wall.inst.n > base_walls, label + ": tall walls are stacked")
		_check(v.batches.pillar.inst.n == base_pillars and is_equal_approx(v.batches.floor.inst.py[0], base_floor_y), label + ": props and floors unchanged")
		if m == DungeonCeilings.Mode.RAISED_WALLS:
			_check(v.ceiling == null, label + ": no ceiling mesh")
		else:
			_check(v.ceiling != null and v.ceiling.visible and v.ceiling.mesh.get_surface_count() == 1, label + ": ceiling mesh built and shown")
			var solid: bool = m == DungeonCeilings.Mode.SOLID
			_check((v.ceiling.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON) == solid, label + ": shadows only for solid roofs")
	var styles := {}
	var classes := {}
	var lowest := INF
	for reg in v.ceiling_plan.regions:
		styles[reg.style] = true
		classes[reg.cls] = true
		lowest = minf(lowest, reg.spring)
	_check(lowest >= DungeonCeilings.MIN_H - 0.001, "no ceiling below the minimum")
	_check(styles.size() == 3, "flat, vault and dome ceilings all appear")
	_check(classes.size() >= 4, "ceiling heights span oppressive to cathedral")
	var boss_apex: float = v.ceiling_plan.regions[v.D.boss].apex
	_check(v.ceiling_plan.regions[v.D.boss].cls == DungeonCeilings.CATHEDRAL, "boss room is cathedral height")
	main.panel.ceil_height.value = 200
	main.forge(false)
	_check(v.ceiling_plan.regions[v.D.boss].apex > boss_apex * 1.5, "height scale raises ceilings")
	main.panel.ceil_height.value = 50
	main.forge(false)
	_check(v.ceiling_plan.regions[v.D.boss].apex < boss_apex, "height scale lowers ceilings")
	_check(DungeonCeilings.plan(v.D, 0.5).hash() == v.ceiling_plan.hash(), "ceiling plan is deterministic")
	main.panel.ceil_height.value = 100
	main._on_key(KEY_C)
	_check(main.ceiling_mode == DungeonCeilings.Mode.OFF and main.panel.ceil_mode.selected == 0, "C cycles ceiling mode")
	main.forge(false)
	_check(v.ceiling == null and v.batches.wall.inst.n == base_walls, "back to the original walls")
	# camera: BlenderCam drives the Camera node
	var cam: BlenderCam = main.cam
	_check(cam.projection == Camera3D.PROJECTION_ORTHOGONAL, "camera starts orthographic")
	var d0 := cam.orbit_distance
	cam._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_UP, true))
	_check(cam.orbit_distance < d0, "wheel zooms in")
	_check(is_equal_approx(cam.size, 2.0 * cam.orbit_distance * tan(deg_to_rad(cam.fov) * 0.5)), "ortho size follows zoom")
	var pos0 := cam.global_position
	cam._unhandled_input(_mouse(MOUSE_BUTTON_MIDDLE, true))
	cam._unhandled_input(_motion(Vector2(40, 10)))
	cam._unhandled_input(_mouse(MOUSE_BUTTON_MIDDLE, false))
	_check(cam.global_position.distance_to(pos0) > 1.0 and not cam.is_navigating(), "middle drag orbits")
	var pivot0: Vector3 = cam._pivot
	var shift_mmb := _mouse(MOUSE_BUTTON_MIDDLE, true)
	shift_mmb.shift_pressed = true
	cam._unhandled_input(shift_mmb)
	cam._unhandled_input(_motion(Vector2(30, 0)))
	cam._unhandled_input(_mouse(MOUSE_BUTTON_MIDDLE, false))
	_check(cam._pivot.distance_to(pivot0) > 0.5, "shift + middle drag pans")
	var alt_lmb := _mouse(MOUSE_BUTTON_LEFT, true)
	alt_lmb.alt_pressed = true
	cam._unhandled_input(alt_lmb)
	_check(cam._is_orbiting, "alt + left mouse orbits")
	cam._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, false))
	_check(not cam.is_navigating(), "left release ends emulated orbit")
	cam._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true))
	_check(cam.projection == Camera3D.PROJECTION_PERSPECTIVE and cam._is_flying, "right mouse flies in perspective")
	var speed0 := cam.fly_move_speed
	cam._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_UP, true))
	_check(cam.fly_move_speed > speed0, "wheel sets fly speed while flying")
	var eye := cam.global_position
	cam._unhandled_input(_motion(Vector2(-25, 15)))
	_check(cam.global_position.distance_to(eye) < 0.001, "fly look turns in place")
	await _frames(5)
	cam._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, false))
	var kp5 := InputEventKey.new()
	kp5.keycode = KEY_KP_5
	kp5.pressed = true
	cam._unhandled_input(kp5)
	_check(cam.projection == Camera3D.PROJECTION_ORTHOGONAL, "numpad 5 toggles projection")
	var home := InputEventKey.new()
	home.keycode = KEY_HOME
	home.pressed = true
	cam._unhandled_input(home)
	_check(cam._pivot.is_zero_approx() and is_equal_approx(cam._yaw, BlenderCam.HOME_YAW), "home frames the dungeon")
	cam._pivot = Vector3(5, 0, 5)
	cam._apply()
	main.theme_sel = "frost"
	main.forge(false)
	_check(cam._pivot == Vector3(5, 0, 5), "theme change keeps the view")
	main._on_key(KEY_R)
	_check(cam._pivot.is_zero_approx(), "new seed reframes")
	cam.use_perspective(true)
	await _frames(5)
	cam.use_perspective(false)
	print("SMOKE DONE, %d check failures" % _failures)
	quit(1 if _failures > 0 else 0)


var _failures := 0


func _check(ok: bool, what: String) -> void:
	print(("ok    " if ok else "FAIL  ") + what)
	if not ok:
		_failures += 1


func _scene_with_mesh(mesh: Mesh, with_light: bool) -> PackedScene:
	var base := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Vector3(0, 0.5, 0)
	mi.scale = Vector3(0.3, 0.5, 0.3)
	base.add_child(mi)
	mi.owner = base
	if with_light:
		var l := OmniLight3D.new()
		base.add_child(l)
		l.owner = base
	var ps := PackedScene.new()
	ps.pack(base)
	base.free()
	return ps


func _mouse(button: MouseButton, pressed: bool) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.factor = 1.0
	return e


func _motion(rel: Vector2) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.relative = rel
	return e
