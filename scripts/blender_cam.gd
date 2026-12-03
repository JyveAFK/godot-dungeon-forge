class_name BlenderCam
extends Camera3D
## Blender-style camera controller.
##
## - Right mouse (hold): fly. Mouse looks around, W/A/S/D move, E or Space goes
##   up, Q goes down, Shift moves faster, and the wheel changes the fly speed.
## - Middle mouse drag: orbit around the pivot. Shift + middle drag: pan.
## - Wheel or trackpad pinch: zoom toward the pivot.
## - Numpad 5: switch between perspective and orthographic.
## - Home or Numpad . : frame the whole dungeon (emits frame_requested).
## - Alt + left mouse works as the middle button, for trackpads and two-button mice.

## Home or Numpad . was pressed. The owner reframes the scene with frame().
signal frame_requested

@export_group("Sensitivity Settings")
@export var look_sensitivity: float = 0.003
## Pan speed multiplier. At 1.0 the point under the cursor follows the cursor.
@export var pan_sensitivity: float = 1.0
## Zoom per wheel notch, as a fraction of the distance to the pivot.
@export var zoom_sensitivity: float = 0.12

@export_group("Fly Mode Settings (RMB)")
@export var fly_move_speed: float = 10.0
@export var fly_speed_multiplier: float = 2.5

@export_group("Navigation")
## Alt + left mouse acts as the middle button (Blender's "Emulate 3 Button Mouse").
@export var emulate_three_button_mouse := true
## Switch to perspective when fly mode starts, as Blender does. Flying forward
## has no visible effect in an orthographic view.
@export var auto_perspective := true
## Near clip plane used in perspective, so walls don't clip when flying close.
@export var perspective_near := 0.05
## Distance from the camera to the point it orbits and zooms around. In
## orthographic projection it sets the view size instead, so switching
## projection keeps the same framing.
@export var orbit_distance := 150.0

## Where frame() looks from: yaw around +Y and pitch (negative looks down).
const HOME_YAW := PI / 4
const HOME_PITCH := -0.64
## In orthographic projection the camera sits this far back from the pivot.
const ORTHO_BACK := 220.0

# Navigation state trackers
var _is_flying: bool = false
var _is_orbiting: bool = false
var _is_panning: bool = false

# Rotation angles (stored in radians to prevent Gimbal Lock)
var _yaw: float = 0.0
var _pitch: float = 0.0
var _pivot := Vector3.ZERO
var _ortho_near := 1.0


func _ready() -> void:
	# Initialize rotation and pivot from the camera's transform in the scene
	_yaw = rotation.y
	_pitch = rotation.x
	_ortho_near = near
	if projection == PROJECTION_ORTHOGONAL:
		orbit_distance = size * 0.5 / _tan_half_fov()
	_pivot = global_position - global_basis.z * _back()
	_apply()


## True while the right, middle (or Alt + left) mouse button is navigating.
func is_navigating() -> bool:
	return _is_flying or _is_orbiting or _is_panning


## Look at center from the home angle so that half_height world units fit
## above and below it.
func frame(center: Vector3, half_height: float) -> void:
	_pivot = center
	_yaw = HOME_YAW
	_pitch = HOME_PITCH
	orbit_distance = half_height / _tan_half_fov()
	_apply()


func use_perspective(on: bool) -> void:
	projection = PROJECTION_PERSPECTIVE if on else PROJECTION_ORTHOGONAL
	near = perspective_near if on else _ortho_near
	_apply()


## Multiply the distance to the pivot by k (below 1 zooms in).
func zoom_by(k: float) -> void:
	orbit_distance = clampf(orbit_distance * k, 0.5, 1500.0)
	_apply()


func _unhandled_input(event: InputEvent) -> void:
	# Handle mouse buttons & capture states
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_RIGHT:
				_is_flying = mb.pressed
				if _is_flying and auto_perspective and projection == PROJECTION_ORTHOGONAL:
					use_perspective(true)
				_update_mouse_mode()

			MOUSE_BUTTON_MIDDLE:
				_set_drag(mb.pressed, mb.shift_pressed)

			MOUSE_BUTTON_LEFT:
				if emulate_three_button_mouse and (mb.alt_pressed if mb.pressed else (_is_orbiting or _is_panning)):
					_set_drag(mb.pressed, mb.shift_pressed)

			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
					var notches := maxf(mb.factor, 1.0)
					if _is_flying:
						# Like Blender's fly mode, the wheel sets the speed while flying
						fly_move_speed = clampf(fly_move_speed * exp(dir * 0.15 * notches), 0.5, 200.0)
					else:
						zoom_by(exp(-dir * zoom_sensitivity * notches))

	elif event is InputEventMagnifyGesture:
		zoom_by(1.0 / maxf((event as InputEventMagnifyGesture).factor, 0.01))

	# Handle mouse motion
	elif event is InputEventMouseMotion:
		var rel := (event as InputEventMouseMotion).relative
		if _is_flying:
			# Look around from where the camera is; the pivot moves with the view
			var eye := global_position
			_turn(rel)
			rotation = Vector3(_pitch, _yaw, 0.0)
			_pivot = eye - global_basis.z * _back()
			_apply()
		elif _is_orbiting:
			_turn(rel)
			_apply()
		elif _is_panning:
			# Shift + MMB: Pan horizontally and vertically relative to view
			var world_per_px := 2.0 * _half_height() / get_viewport().get_visible_rect().size.y
			_pivot += global_basis * Vector3(-rel.x, rel.y, 0.0) * world_per_px * pan_sensitivity
			_apply()

	elif event is InputEventKey:
		var key := event as InputEventKey
		if _is_flying:
			# Fly keys belong to the camera while the right button is held
			get_viewport().set_input_as_handled()
		elif key.pressed and not key.echo:
			match key.keycode:
				KEY_KP_5:
					use_perspective(projection == PROJECTION_ORTHOGONAL)
					get_viewport().set_input_as_handled()
				KEY_HOME, KEY_KP_PERIOD:
					frame_requested.emit()
					get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _is_flying:
		_handle_fly_movement(delta)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_is_flying = false
		_is_orbiting = false
		_is_panning = false
		if is_inside_tree():
			_update_mouse_mode()


func _handle_fly_movement(delta: float) -> void:
	var input_dir := Vector3.ZERO

	if Input.is_key_pressed(KEY_W): input_dir.z -= 1.0
	if Input.is_key_pressed(KEY_S): input_dir.z += 1.0
	if Input.is_key_pressed(KEY_A): input_dir.x -= 1.0
	if Input.is_key_pressed(KEY_D): input_dir.x += 1.0
	if Input.is_key_pressed(KEY_E) or Input.is_key_pressed(KEY_SPACE): input_dir.y += 1.0
	if Input.is_key_pressed(KEY_Q): input_dir.y -= 1.0

	if input_dir != Vector3.ZERO:
		input_dir = input_dir.normalized()
		var speed := fly_move_speed
		if Input.is_key_pressed(KEY_SHIFT):
			speed *= fly_speed_multiplier

		# Move relative to current orientation; the pivot travels with the camera
		var step := global_basis * input_dir * speed * delta
		_pivot += step
		global_position += step


func _set_drag(pressed: bool, shift: bool) -> void:
	_is_panning = pressed and shift
	_is_orbiting = pressed and not shift
	_update_mouse_mode()


func _turn(rel: Vector2) -> void:
	_yaw -= rel.x * look_sensitivity
	_pitch = clampf(_pitch - rel.y * look_sensitivity, deg_to_rad(-89.0), deg_to_rad(89.0))


func _apply() -> void:
	rotation = Vector3(_pitch, _yaw, 0.0)
	if projection == PROJECTION_ORTHOGONAL:
		size = 2.0 * _half_height()
	global_position = _pivot + global_basis.z * _back()


func _back() -> float:
	return ORTHO_BACK if projection == PROJECTION_ORTHOGONAL else orbit_distance


func _tan_half_fov() -> float:
	return tan(deg_to_rad(fov) * 0.5)


## Half the visible height, in world units, at the pivot.
func _half_height() -> float:
	return orbit_distance * _tan_half_fov()


func _update_mouse_mode() -> void:
	if is_navigating():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
