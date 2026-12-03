extends Node3D
## Dungeon Forge showcase: environment, orthographic camera rig, input,
## panel wiring, build animation timeline and live stats.

@export_group("Theme Overrides")
## When on, each theme sets the Environment's background, fog and ambient light.
## Turn off to keep the values set on the WorldEnvironment node.
@export var theme_overrides_environment := true
## When on, each theme sets the Sun's colour and energy.
## Turn off to keep the values set on the Sun node.
@export var theme_overrides_sun := true

@export_group("Ceilings")
## Starting ceiling mode (also in the panel, and C cycles it). See DungeonCeilings.Mode.
@export var ceiling_mode := DungeonCeilings.Mode.OFF
## Starting height scale: 0.5 squashes every ceiling toward the oppressive
## minimum, 2.0 doubles the height above it.
@export_range(0.5, 2.0, 0.05) var ceiling_height_scale := 1.0

@export_group("Custom Parts")
## Used for any slot a theme's own resource leaves empty (and for themes without one).
@export var default_parts: DungeonThemeParts
@export var ancient_parts: DungeonThemeParts
@export var molten_parts: DungeonThemeParts
@export var frost_parts: DungeonThemeParts
@export var grim_parts: DungeonThemeParts
@export var verdant_parts: DungeonThemeParts
@export_group("")

const BASE_HALF := 55.0  # half the visible height in world units at zoom 1
const CAM_DIST := 220.0

## Scene nodes (edit them in main.tscn): environment, key light, camera, post pass.
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun: DirectionalLight3D = $Sun
@onready var cam: Camera3D = $Camera
@onready var post_rect: ColorRect = $PostFX/Rect
var env: Environment
var view: DungeonView
var panel: DungeonPanel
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
	env = world_env.environment
	cam.make_current()

	view = DungeonView.new()
	add_child(view)
	view.setup(env, sun)

	var ui_layer := CanvasLayer.new()
	ui_layer.layer = 1
	add_child(ui_layer)
	panel = DungeonPanel.new()
	panel.ceiling_mode_init = ceiling_mode
	panel.ceiling_height_init = roundi(ceiling_height_scale * 100.0)
	ui_layer.add_child(panel)
	hints = Label.new()
	hints.text = "drag pan · wheel zoom · shift/right-drag orbit · R reforge · T theme · C ceilings · G graph · H heat · P post · Space skip"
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
	panel.ceiling_mode_chosen.connect(func(m):
		ceiling_mode = m
		forge(false))

	_update_cam()
	forge(true)


func _set_post(on: bool) -> void:
	env.glow_enabled = on
	post_rect.visible = on


func resolve_theme(seed_value: int) -> String:
	return DungeonThemes.auto_key(seed_value) if theme_sel == "auto" else theme_sel


func forge(animate: bool) -> void:
	var seed_value := int(panel.seed_box.value) & DungeonRng.MASK32
	var theme_key := resolve_theme(seed_value)
	var params := {
		"seed": seed_value,
		"room_count": int(panel.rooms.value),
		"loop_chance": panel.loops.value / 100.0,
		"decor_density": panel.decor.value / 100.0,
		"theme_key": theme_key,
	}
	var d := DungeonGenerator.generate(params)
	view.override_environment = theme_overrides_environment
	view.override_sun = theme_overrides_sun
	view.parts = get(theme_key + "_parts")
	view.default_parts = default_parts
	view.ceiling_mode = ceiling_mode
	ceiling_height_scale = panel.ceil_height.value / 100.0
	view.ceiling_scale = ceiling_height_scale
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
		var tris := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		panel.stat.tris.text = ("%.2fM" % (tris / 1e6)) if tris > 1e6 else ("%dk" % roundi(tris / 1e3))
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
		KEY_C:
			ceiling_mode = ((ceiling_mode + 1) % DungeonCeilings.Mode.size()) as DungeonCeilings.Mode
			panel.select_ceiling_mode(ceiling_mode)
			forge(false)
		KEY_SPACE:
			if animating:
				_finish_anim()
