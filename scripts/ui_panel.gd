class_name DungeonPanel
extends PanelContainer
## Control + telemetry panel (port of the original HTML panel), built in code.

signal forge_requested(animate: bool)
signal theme_chosen(key: String)
signal object_toggled(category: String, on: bool)
signal graph_toggled(on: bool)
signal heat_toggled(on: bool)
signal post_toggled(on: bool)
signal ceiling_mode_chosen(mode: int)

const STAGES := ["SCATTER", "SEPARATE", "DELAUNAY", "MST+LOOPS", "CARVE", "THEME"]
const C_TEXT := Color("c9cdd8")
const C_DIM := Color("6b7182")
const C_EMBER := Color("e8973f")

var seed_box: SpinBox
var rooms: HSlider
var loops: HSlider
var decor: HSlider
var t_graph: CheckBox
var t_heat: CheckBox
var t_anim: CheckBox
var t_post: CheckBox
var ceil_mode: OptionButton
var ceil_height: HSlider
## Starting values for the ceiling controls (set before the panel enters the tree).
var ceiling_mode_init := 0
var ceiling_height_init := 100
var name_label: Label
var sub_label: RichTextLabel
var theme_label: Label
var stage_labels: Array[Label] = []
var stat: Dictionary = {}
var theme_buttons: Dictionary = {}
var _body: VBoxContainer
var _collapse: Button
var _debounce: Timer


func _ready() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.055, 0.08, 0.9)
	sb.border_color = Color(1, 1, 1, 0.07)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(14)
	add_theme_stylebox_override("panel", sb)
	custom_minimum_size = Vector2(320, 0)
	position = Vector2(16, 16)

	_debounce = Timer.new()
	_debounce.one_shot = true
	_debounce.wait_time = 0.22
	_debounce.timeout.connect(func(): forge_requested.emit(false))
	add_child(_debounce)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	var head := HBoxContainer.new()
	root.add_child(head)
	var brand := _label("DUNGEON FORGE  ·  procgen core", 11, C_DIM)
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(brand)
	_collapse = Button.new()
	_collapse.text = "–"
	_collapse.tooltip_text = "Collapse panel"
	_collapse.flat = true
	_collapse.pressed.connect(_toggle_collapse)
	head.add_child(_collapse)

	name_label = _label("—", 17, Color.WHITE)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(name_label)
	sub_label = RichTextLabel.new()
	sub_label.bbcode_enabled = true
	sub_label.fit_content = true
	sub_label.scroll_active = false
	sub_label.add_theme_font_size_override("normal_font_size", 12)
	sub_label.text = "forging…"
	root.add_child(sub_label)

	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 6)
	root.add_child(_body)

	var pipe := HFlowContainer.new()
	pipe.add_theme_constant_override("h_separation", 8)
	_body.add_child(pipe)
	for s in STAGES:
		var l := _label(s, 10, C_DIM)
		pipe.add_child(l)
		stage_labels.append(l)

	# seed + forge
	var seed_row := HBoxContainer.new()
	_body.add_child(seed_row)
	seed_row.add_child(_label("SEED", 11, C_DIM))
	seed_box = SpinBox.new()
	seed_box.min_value = 0
	seed_box.max_value = 4294967295.0
	seed_box.step = 1
	seed_box.rounded = true
	seed_box.value = 1337
	seed_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_box.value_changed.connect(func(_v): forge_requested.emit(true))
	seed_row.add_child(seed_box)
	var dice := Button.new()
	dice.text = "Roll"
	dice.tooltip_text = "Random seed (R)"
	dice.pressed.connect(roll_seed)
	seed_row.add_child(dice)
	var forge := Button.new()
	forge.text = "FORGE DUNGEON"
	forge.pressed.connect(func(): forge_requested.emit(true))
	_body.add_child(forge)

	# theme chips
	var th_head := HBoxContainer.new()
	_body.add_child(th_head)
	var thl := _label("THEME", 11, C_DIM)
	thl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	th_head.add_child(thl)
	theme_label = _label("AUTO", 11, C_EMBER)
	th_head.add_child(theme_label)
	var chips := HFlowContainer.new()
	_body.add_child(chips)
	var group := ButtonGroup.new()
	for key in ["auto"] + DungeonThemes.KEYS:
		var b := Button.new()
		b.text = key.to_upper()
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = key == "auto"
		b.add_theme_font_size_override("font_size", 11)
		b.pressed.connect(func(): theme_chosen.emit(key))
		chips.add_child(b)
		theme_buttons[key] = b

	# object layers
	_body.add_child(_label("OBJECTS  (tap to toggle)", 11, C_DIM))
	var objs := HFlowContainer.new()
	_body.add_child(objs)
	for cat in ["props", "torches", "particles", "liquids", "lights"]:
		var b := Button.new()
		b.text = cat.to_upper()
		b.toggle_mode = true
		b.button_pressed = true
		b.add_theme_font_size_override("font_size", 11)
		b.toggled.connect(func(on): object_toggled.emit(cat, on))
		objs.add_child(b)

	# sliders
	rooms = _slider("ROOMS", 12, 80, 42, "")
	loops = _slider("LOOPINESS", 0, 40, 15, "%")
	decor = _slider("DECOR DENSITY", 0, 100, 60, "%")

	# ceilings
	var ceil_row := HBoxContainer.new()
	_body.add_child(ceil_row)
	var cl := _label("CEILINGS  [C]", 11, C_DIM)
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ceil_row.add_child(cl)
	ceil_mode = OptionButton.new()
	for label in DungeonCeilings.MODE_LABELS:
		ceil_mode.add_item(label)
	ceil_mode.select(ceiling_mode_init)
	ceil_mode.add_theme_font_size_override("font_size", 12)
	ceil_mode.item_selected.connect(func(i): ceiling_mode_chosen.emit(i))
	ceil_row.add_child(ceil_mode)
	ceil_height = _slider("CEILING HEIGHT", 50, 200, ceiling_height_init, "%")

	# toggles
	t_graph = _check("Graph overlay  [G]", false)
	t_graph.toggled.connect(func(on): graph_toggled.emit(on))
	t_heat = _check("Difficulty heatmap  [H]", false)
	t_heat.toggled.connect(func(on): heat_toggled.emit(on))
	t_anim = _check("Animate build  [Space skips]", true)
	t_post = _check("Post FX  [P]", true)
	t_post.toggled.connect(func(on): post_toggled.emit(on))

	# legend
	var legend := HFlowContainer.new()
	legend.add_theme_constant_override("h_separation", 10)
	_body.add_child(legend)
	for t in ["entrance", "combat", "elite", "treasure", "shrine", "boss"]:
		var row := HBoxContainer.new()
		var dot := ColorRect.new()
		dot.color = DungeonThemes.srgb(DungeonThemes.TINT[t])
		dot.custom_minimum_size = Vector2(9, 9)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(dot)
		row.add_child(_label(t.capitalize(), 11, C_TEXT))
		legend.add_child(row)

	# stats
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 14)
	_body.add_child(grid)
	for k in [["rooms", "ROOMS"], ["edges", "LINKS·LOOPS"], ["crit", "CRIT PATH"],
			["tiles", "FLOOR TILES"], ["lights", "LIGHTS"], ["ms", "GEN TIME"],
			["calls", "DRAW CALLS"], ["tris", "TRIANGLES"], ["fps", "FPS"]]:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 0)
		box.add_child(_label(k[1], 9, C_DIM))
		var v := _label("—", 14, C_TEXT)
		box.add_child(v)
		stat[k[0]] = v
		grid.add_child(box)

	if get_viewport().get_visible_rect().size.x < 640:
		_toggle_collapse()


func _label(text: String, font_size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	return l


func _slider(title: String, lo: int, hi: int, val: int, suffix: String) -> HSlider:
	var head := HBoxContainer.new()
	_body.add_child(head)
	var l := _label(title, 11, C_DIM)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(l)
	var v := _label(str(val) + suffix, 11, Color.WHITE)
	head.add_child(v)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1
	s.value = val
	s.value_changed.connect(func(x):
		v.text = str(int(x)) + suffix
		_debounce.start())
	_body.add_child(s)
	return s


func _check(text: String, on: bool) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = on
	c.add_theme_font_size_override("font_size", 12)
	_body.add_child(c)
	return c


func _toggle_collapse() -> void:
	_body.visible = not _body.visible
	_collapse.text = "–" if _body.visible else "+"
	reset_size()


func roll_seed() -> void:
	seed_box.set_value_no_signal(1 + randi() % 999999)
	forge_requested.emit(true)


## Select a ceiling mode from code (the C hotkey) without re-emitting.
func select_ceiling_mode(mode: int) -> void:
	ceil_mode.select(mode)


func select_theme_button(key: String) -> void:
	theme_buttons[key].set_pressed_no_signal(true)


## Pipeline stepper: active stage highlighted, finished ones dimmed-accent.
func set_stage(t: float, anim_end: float) -> void:
	var bounds := [0.0, 0.3, 0.95, 1.55, 2.3, 2.3 + maxf(0.6, (anim_end - 2.3) * 0.55)]
	for i in stage_labels.size():
		var s: float = bounds[i]
		var e: float = bounds[i + 1] if i < 5 else anim_end
		var col := C_DIM
		if t >= s and t < e:
			col = Color.WHITE
		elif t >= e:
			col = C_EMBER
		stage_labels[i].add_theme_color_override("font_color", col)


func set_stage_done() -> void:
	for l in stage_labels:
		l.add_theme_color_override("font_color", C_EMBER)
