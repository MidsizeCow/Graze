extends Camera3D
# Demo fly camera, the view the render pipeline follows (it copies whatever camera is current).
# WASD + mouse, Shift fast, Q/E down/up, T torch in hand. Physical keys, so no input map is needed.
# Swap in your own game camera: anything current in the root viewport works.

const SPEED := 6.0
const FAST := 4.0
const MOUSE := 0.003

var _yaw := 0.0
var _pitch := 0.0

func _ready() -> void:
	_yaw = global_rotation.y
	_pitch = global_rotation.x
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _input(event: InputEvent) -> void:
	if current and not DebugPanel.is_open and event is InputEventMouseMotion:
		_yaw -= event.relative.x * MOUSE
		_pitch = clampf(_pitch - event.relative.y * MOUSE, -1.55, 1.55)

func _process(delta: float) -> void:
	if not current or DebugPanel.is_open:
		return
	global_rotation = Vector3(_pitch, _yaw, 0)
	var k := func(key): return 1.0 if Input.is_physical_key_pressed(key) else 0.0
	var dir: Vector3 = global_basis * Vector3(k.call(KEY_D) - k.call(KEY_A), 0, k.call(KEY_S) - k.call(KEY_W))
	dir.y += k.call(KEY_E) - k.call(KEY_Q)
	var speed := SPEED * (FAST if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
	# Real time, so slow-mo/hitstop don't slow the camera.
	global_position += dir.limit_length() * speed * delta / maxf(Engine.time_scale, 0.01)
	if _torch:   # flicker, stepped like the braziers' (flicker_step_fps)
		var t := RenderSettings.active().flicker_time()
		_torch.light_energy = TORCH_ENERGY * (1.0 + 0.12 * sin(t * 13.0) + 0.08 * sin(t * 7.3))

# A torch in hand: a moving light. TexelRenderer finds it (under a moving node) and re-captures
# what it lights as it moves. Not a "brazier": those all get the wall torches' energy and range.
const TORCH_ENERGY := 1.2
var _torch: OmniLight3D

func _unhandled_key_input(event: InputEvent) -> void:
	if event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_T:
		toggle_torch()

func toggle_torch() -> void:
	if _torch:
		_torch.queue_free()
		_torch = null
		return
	_torch = OmniLight3D.new()
	_torch.name = "Torch"
	_torch.position = Vector3(0.3, -0.3, -0.7)   # lower right of the view
	_torch.light_color = Color("ff8a3c")
	_torch.light_energy = TORCH_ENERGY
	_torch.omni_range = 6.0
	var src := get_tree().get_first_node_in_group(&"brazier")
	var flame := src.get_node_or_null("Flame") as MeshInstance3D if src else null
	if flame:   # the wall torches' flame mesh, smaller
		var f := MeshInstance3D.new()
		f.name = "Flame"
		f.mesh = flame.mesh
		f.scale = Vector3.ONE * 0.35
		f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_torch.add_child(f)
	add_child(_torch)
