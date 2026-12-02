extends Node3D
## Dungeon Forge showcase: environment, orthographic camera rig, input,
## panel wiring, build animation timeline and live stats.

const BASE_HALF := 55.0  # half the visible height in world units at zoom 1
const CAM_DIST := 220.0

var env: Environment
var sun: DirectionalLight3D
var cam: Camera3D
var view: DungeonView
var panel: DungeonPanel
var post_rect: ColorRect
var hints: Label

var yaw := PI / 4
var pitch := 0.64
var zoom := 1.0
var cam_target := Vector3.ZERO
var dragging := false
var orbiting := false

var theme_sel := "auto"
var animating := false
var anim_t := INF
var elapsed := 0.0
var fps_frames := 0
var fps_time := 0.0


func _ready() -> void:
	# environment: ACES tone map, bloom (glow), exponential fog, flat ambient
	env = Environment.new()
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.08
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_strength = 1.0
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 0.85
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# warm key light with shadows
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	add_child(sun)
	sun.look_at_from_position(Vector3(72, 78, 46), Vector3.ZERO, Vector3.UP)

	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.near = 1.0
	cam.far = 800.0
	add_child(cam)
	cam.current = true

	view = DungeonView.new()
	add_child(view)
	view.setup(env, sun)

	# screen-space finishing pass (tilt-shift, grade, vignette, grain)
	var post_layer := CanvasLayer.new()
	post_layer.layer = 0
	add_child(post_layer)
	post_rect = ColorRect.new()
	post_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	post_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pm := ShaderMaterial.new()
	pm.shader = preload("res://shaders/post.gdshader")
	post_rect.material = pm
	post_layer.add_child(post_rect)

	var ui_layer := CanvasLayer.new()
	ui_layer.layer = 1
	add_child(ui_layer)
	panel = DungeonPanel.new()
	ui_layer.add_child(panel)
	hints = Label.new()
	hints.text = "drag pan · wheel zoom · shift/right-drag orbit · R reforge · T theme · G graph · H heat · P post · Space skip"
	hints.add_theme_font_size_override("font_size", 11)
	hints.add_theme_color_override("font_color", Color(0.6, 0.63, 0.7, 0.8))
	hints.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_KEEP_SIZE, 16)
	hints.grow_vertical = Control.GROW_DIRECTION_BEGIN
	ui_layer.add_child(hints)

	panel.forge_requested.connect(forge)
	panel.theme_chosen.connect(func(k):
		theme_sel = k
		forge(true))
	panel.object_toggled.connect(func(cat, on):
		view.obj_vis[cat] = on
		view.apply_object_vis())
	panel.graph_toggled.connect(func(_on):
		if not animating:
			view.set_overlay_static(panel.t_graph.button_pressed))
	panel.heat_toggled.connect(func(on): view.apply_heat(on))
	panel.post_toggled.connect(_set_post)

	_update_cam()
	forge(true)


func _set_post(on: bool) -> void:
	env.glow_enabled = on
	post_rect.visible = on


func resolve_theme(seed: int) -> String:
	return DungeonThemes.auto_key(seed) if theme_sel == "auto" else theme_sel


func forge(animate: bool) -> void:
	var seed := int(panel.seed_box.value) & DungeonRng.MASK32
	var theme_key := resolve_theme(seed)
	var params := {
		"seed": seed,
		"room_count": int(panel.rooms.value),
		"loop_chance": panel.loops.value / 100.0,
		"decor_density": panel.decor.value / 100.0,
		"theme_key": theme_key,
	}
	var d := DungeonGenerator.generate(params)
	view.build(d)
	view.apply_object_vis()

	var TH: Dictionary = DungeonThemes.get_theme(theme_key)
	var accent := DungeonThemes.srgb(TH.accent)
	panel.theme_label.text = ("AUTO · " + TH.label) if theme_sel == "auto" else TH.label
	panel.theme_label.add_theme_color_override("font_color", accent)
	panel.name_label.text = d.name
	var st: Dictionary = d.stats
	var sub := "seed %d · [color=#%s]%s[/color] · floor %d · " % [d.seed, accent.to_html(false), TH.label.to_lower(), (int(d.seed) % 9) + 2]
	sub += "[color=#59d68f]connected ✓[/color]" if d.valid else "[color=#d8433a]unresolved[/color]"
	if st.attempts > 1:
		sub += " · reroll ×%d" % (st.attempts - 1)
	panel.sub_label.text = sub
	panel.stat.rooms.text = str(st.rooms)
	panel.stat.edges.text = "%d · %d" % [st.edges, st.loops]
	panel.stat.crit.text = "%d rm" % st.crit_len
	panel.stat.tiles.text = str(st.floor_tiles)
	panel.stat.lights.text = str(view.lights.size())
	panel.stat.ms.text = "%.1fms" % st.gen_ms
	view.apply_heat(panel.t_heat.button_pressed)

	# frame the whole dungeon
	cam_target = Vector3.ZERO
	var fit := BASE_HALF / (maxf(d.W, d.H) * 0.62)
	zoom = clampf(fit, 0.22, 2.2)
	_update_cam()

	if animate and panel.t_anim.button_pressed:
		animating = true
		anim_t = 0.0
		view.unsettle_all()
		view.set_fx_ramp(0.0)
	else:
		_finish_anim()


func _finish_anim() -> void:
	animating = false
	anim_t = INF
	view.settle_all()
	view.set_overlay_static(panel.t_graph.button_pressed)
	panel.set_stage_done()


func _update_cam() -> void:
	var cp := cos(pitch)
	var sp := sin(pitch)
	var f := Vector3(cp * sin(yaw), sp, cp * cos(yaw))
	cam.size = 2.0 * BASE_HALF / zoom
	cam.look_at_from_position(cam_target + f * CAM_DIST, cam_target, Vector3.UP)


func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	elapsed += dt
	if animating:
		anim_t += dt
		view.apply_reveal(anim_t, panel.t_graph.button_pressed)
		panel.set_stage(anim_t, view.anim_end)
		if anim_t > view.anim_end + 0.35:
			_finish_anim()
	var px_per_unit := get_viewport().get_visible_rect().size.y / cam.size
	view.live_update(elapsed, anim_t - 2.3 if animating else INF, px_per_unit)
	(post_rect.material as ShaderMaterial).set_shader_parameter("time", elapsed)

	fps_frames += 1
	fps_time += dt
	if fps_time >= 0.5:
		panel.stat.fps.text = str(roundi(Engine.get_frames_per_second()))
		panel.stat.calls.text = str(int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		var tr := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		panel.stat.tris.text = ("%.2fM" % (tr / 1e6)) if tr > 1e6 else ("%dk" % roundi(tr / 1e3))
		fps_frames = 0
		fps_time = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
				zoom = clampf(zoom * exp(dir * 0.12 * maxf(mb.factor, 1.0)), 0.12, 6.0)
				_update_cam()
		elif mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				orbiting = mb.button_index == MOUSE_BUTTON_RIGHT or mb.shift_pressed
				dragging = mb.button_index == MOUSE_BUTTON_LEFT and not mb.shift_pressed
			else:
				dragging = false
				orbiting = false
	elif event is InputEventMagnifyGesture:
		zoom = clampf(zoom * (event as InputEventMagnifyGesture).factor, 0.12, 6.0)
		_update_cam()
	elif event is InputEventMouseMotion and (dragging or orbiting):
		var rel := (event as InputEventMouseMotion).relative
		if orbiting:
			yaw -= rel.x * 0.005
			pitch = clampf(pitch + rel.y * 0.005, 0.32, 1.15)
		else:
			var wpp := (2.0 * BASE_HALF / zoom) / get_viewport().get_visible_rect().size.y
			var fx := sin(yaw)
			var fz := cos(yaw)
			cam_target.x += (-rel.x * fz - rel.y * fx) * wpp
			cam_target.z += (rel.x * fx - rel.y * fz) * wpp
		_update_cam()
	elif event is InputEventKey and event.pressed and not event.echo:
		_on_key((event as InputEventKey).keycode)


func _on_key(key: Key) -> void:
	match key:
		KEY_R:
			panel.roll_seed()
		KEY_G:
			panel.t_graph.button_pressed = not panel.t_graph.button_pressed
		KEY_H:
			panel.t_heat.button_pressed = not panel.t_heat.button_pressed
		KEY_T:
			var order: Array = ["auto"] + DungeonThemes.KEYS
			theme_sel = order[(order.find(theme_sel) + 1) % order.size()]
			panel.select_theme_button(theme_sel)
			forge(true)
		KEY_P:
			panel.t_post.button_pressed = not panel.t_post.button_pressed
		KEY_SPACE:
			if animating:
				_finish_anim()
