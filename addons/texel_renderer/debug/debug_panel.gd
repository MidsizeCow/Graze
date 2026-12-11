extends CanvasLayer
class_name DebugPanel
# Live visual tuning (keyboard only). F1 panel, F4 slow-mo, F6 debug view, F7 debug dump,
# FPS readout, presets.
# Controls are built from RenderSettings' exported vars, so a new @export var (with
# @export_range for a slider) shows up here by itself. Groups become collapsible sections.

static var is_open := false   # free_cam.gd ignores input while true

const PRESET_DIR := "user://presets/"
const SLOWMO := 0.25
const RES_PRESETS := {
	"180p": Vector2i(320, 180), "240p": Vector2i(426, 240),
	"270p": Vector2i(480, 270), "360p": Vector2i(640, 360),
}

# Runtime load, not a const preload: must be the same instance the render scripts read.
var S: RenderSettings = RenderSettings.active()
var level: Node   # the game level (set by TexelRenderer; null = this scene's root)
var controls := {}   # setting name -> Callable that re-reads the value from S
var slowmo := false
var visual_debug := preload("res://addons/texel_renderer/debug/visual_debug.gd").new()

var _panel := PanelContainer.new()
var _fps := Label.new()
var _name := LineEdit.new()
var _presets := OptionButton.new()
var _status := Label.new()

func _ready() -> void:
	layer = 100
	is_open = false
	DirAccess.make_dir_recursive_absolute(PRESET_DIR)

	_fps.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_fps.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_fps.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps.add_theme_constant_override("outline_size", 4)
	add_child(_fps)
	add_child(visual_debug)

	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = -440
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN   # widen leftward if rows need more room
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true   # d-pad navigation scrolls to the focused row
	_panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	box.add_child(_label("F1 close   F4 slow-mo
F6 debug view   F7 debug dump"))
	_build_presets(box)
	_build_settings(box)
	_panel.visible = false
	add_child(_panel)
	_sync()

func _exit_tree() -> void:
	is_open = false   # static: don't leave the camera input-blocked after a restart

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_F1: set_open(not is_open)
		KEY_F4: slowmo = not slowmo
		KEY_F6:
			_write("debug_view", (S.debug_view + 1) % RenderSettings.DebugView.size())
			_sync()
		KEY_F7: _status.text = "Dumped to " + visual_debug.dump()
		_: return
	get_viewport().set_input_as_handled()

func _process(_delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	_fps.text = "%d fps  %.1f ms" % [fps, 1000.0 / maxf(fps, 1.0)]
	Engine.time_scale = SLOWMO if slowmo else 1.0

func set_open(open: bool, focus := false) -> void:
	is_open = open
	_panel.visible = open
	if open and focus:
		_panel.find_next_valid_focus().grab_focus()
	elif not open:
		get_viewport().gui_release_focus()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	if open:
		_sync()

# --- settings controls ---------------------------------------------------------

func _build_settings(box: VBoxContainer) -> void:
	var group := ""
	var section: VBoxContainer = null
	for p in S.get_property_list():
		if p.usage & PROPERTY_USAGE_CATEGORY:
			group = ""
		elif p.usage & PROPERTY_USAGE_GROUP:
			group = p.name
			section = null
		elif p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and p.usage & PROPERTY_USAGE_EDITOR:
			if section == null:   # created lazily so Resource's own groups don't add empty sections
				var fold := FoldableContainer.new()
				fold.title = group if group else "Other"
				section = VBoxContainer.new()
				fold.add_child(section)
				box.add_child(fold)
			section.add_child(_row(p))

func _row(p: Dictionary) -> HBoxContainer:
	var n: String = p.name
	var row := HBoxContainer.new()
	var label := _label(n.capitalize())
	label.custom_minimum_size.x = 160
	label.clip_text = true
	row.add_child(label)
	match p.type:
		TYPE_BOOL:
			var c := CheckButton.new()   # CheckBox's unchecked icon is invisible on the dark panel
			c.toggled.connect(func(on): _write(n, on))
			controls[n] = func(): c.set_pressed_no_signal(S.get(n))
			row.add_child(c)
		TYPE_INT when p.hint == PROPERTY_HINT_ENUM:
			var o := OptionButton.new()
			for item: String in p.hint_string.split(","):   # "NAME:value" or "NAME"
				var kv := item.split(":")
				o.add_item(kv[0].capitalize(), int(kv[1]) if kv.size() > 1 else o.item_count)
			o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			o.item_selected.connect(func(i): _write(n, o.get_item_id(i)))
			controls[n] = func(): o.select(o.get_item_index(S.get(n)))
			row.add_child(o)
		TYPE_INT, TYPE_FLOAT:
			var r: PackedStringArray = p.hint_string.split(",") if p.hint == PROPERTY_HINT_RANGE else PackedStringArray()
			var s: Range = HSlider.new() if r.size() >= 2 else SpinBox.new()
			if r.size() >= 2:
				s.min_value = float(r[0])
				s.max_value = float(r[1])
			else:
				s.allow_greater = true
				s.allow_lesser = true
			s.step = (float(r[2]) if r.size() > 2 else 1.0) if p.type == TYPE_INT else 0.0
			s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			var val := _label("")
			val.custom_minimum_size.x = 56
			s.value_changed.connect(func(v):
				_write(n, int(v) if p.type == TYPE_INT else v)
				val.text = _fmt(S.get(n)))
			controls[n] = func():
				s.set_value_no_signal(S.get(n))
				val.text = _fmt(S.get(n))
			row.add_child(s)
			row.add_child(val)
		TYPE_COLOR:
			var c := ColorPickerButton.new()
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.color_changed.connect(func(col): _write(n, col))
			controls[n] = func(): c.color = S.get(n)
			row.add_child(c)
		TYPE_VECTOR2I:
			var x := SpinBox.new()
			var y := SpinBox.new()
			var opt: OptionButton = null
			if n == "internal_resolution":
				opt = OptionButton.new()
				for k in RES_PRESETS:
					opt.add_item(k)
				opt.add_item("Custom")
				opt.item_selected.connect(func(i):
					if i < RES_PRESETS.size():
						_write(n, RES_PRESETS.values()[i])
					controls[n].call())
				row.add_child(opt)
			var push := func(_v):
				_write(n, Vector2i(int(x.value), int(y.value)))
				controls[n].call()
			for sb: SpinBox in [x, y]:
				sb.min_value = 16
				sb.max_value = 4096
				sb.value_changed.connect(push)
				row.add_child(sb)
			controls[n] = func():
				var v: Vector2i = S.get(n)
				x.set_value_no_signal(v.x)
				y.set_value_no_signal(v.y)
				if opt:
					var i := RES_PRESETS.values().find(v)
					opt.select(i if i >= 0 else RES_PRESETS.size())
		_:
			row.add_child(_label("(set in inspector)"))
	return row

func _write(n: String, v: Variant) -> void:
	S.set(n, v)
	S.emit_changed()   # the texel splat probe re-captures on this
	if n == "time_of_day":
		S.apply_time_of_day()
		_sync()

func _sync() -> void:
	for refresh: Callable in controls.values():
		refresh.call()

# --- presets ---------------------------------------------------------------------

func _build_presets(box: VBoxContainer) -> void:
	var r1 := HBoxContainer.new()
	_name.placeholder_text = "preset name"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_name)
	r1.add_child(_button("Save", func(): save_preset(_name.text)))
	var r2 := HBoxContainer.new()
	_presets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(_presets)
	r2.add_child(_button("Load", _load_selected))
	var r3 := HBoxContainer.new()
	r3.add_child(_button("Copy as text", func():
		DisplayServer.clipboard_set(settings_text())
		_status.text = "Copied"))
	r3.add_child(_button("Paste", func():
		_status.text = "Pasted" if apply_text(DisplayServer.clipboard_get()) else "Clipboard isn't settings text"))
	r3.add_child(_button("Save as defaults", func():
		_status.text = "Saved to " + S.resource_path.get_file() if save_defaults() else "Save failed (see output)"))
	var r4 := HBoxContainer.new()
	# Demo hook: a scene script with a static `use_testbed` gets an arena toggle button.
	var host: Node = level if level else owner
	var main_script = host.get_script() if host else null
	if main_script and "use_testbed" in main_script:
		r4.add_child(_button("Courtyard" if main_script.use_testbed else "Testbed rooms", func():
			main_script.use_testbed = not main_script.use_testbed
			get_tree().reload_current_scene()))
	for r in [r1, r2, r3, r4, _status]:
		box.add_child(r)
	_refresh_presets()

# Plain var_to_str of the settings: the preset file and the clipboard text are the same.
func settings_text() -> String:
	var d := {}
	for p in S.get_property_list():
		if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and p.usage & PROPERTY_USAGE_EDITOR and p.type != TYPE_OBJECT:
			d[p.name] = S.get(p.name)
	return var_to_str(d)

func apply_text(text: String) -> bool:
	if "Object(" in text or "Resource(" in text:   # str_to_var would build objects
		return false
	var d = str_to_var(text)
	if not d is Dictionary:
		return false
	for k in d:
		if typeof(S.get(k)) == typeof(d[k]):   # unknown keys read as null, so they're skipped
			S.set(k, d[k])
	S.emit_changed()
	_sync()
	return true

func save_preset(preset: String) -> bool:
	preset = preset.strip_edges().validate_filename()
	if preset.is_empty():
		return false
	var f := FileAccess.open(PRESET_DIR + preset + ".txt", FileAccess.WRITE)
	if f == null:
		push_warning("Can't save preset %s: %s" % [preset, error_string(FileAccess.get_open_error())])
		return false
	f.store_string(settings_text())
	f.close()
	_refresh_presets(preset)
	return true

# Writes the live values into the active settings file (mood.gd's hot reload
# then re-reads the same values, harmless).
# `path` is for tests, so they never touch the real file.
func save_defaults(path := "") -> bool:
	path = path if path else S.resource_path
	var err := ResourceSaver.save(S, path)
	if err != OK:
		push_warning("Can't save %s: %s" % [path, error_string(err)])
	return err == OK

func load_preset(preset: String) -> bool:
	return apply_text(FileAccess.get_file_as_string(PRESET_DIR + preset + ".txt"))

func _load_selected() -> void:
	if _presets.selected >= 0:
		load_preset(_presets.get_item_text(_presets.selected))

func _refresh_presets(select := "") -> void:
	_presets.clear()
	for f in DirAccess.get_files_at(PRESET_DIR):
		if f.ends_with(".txt"):
			_presets.add_item(f.get_basename())
			if f.get_basename() == select:
				_presets.select(_presets.item_count - 1)

# --- helpers -----------------------------------------------------------------------

func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l

func _button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	return b

func _fmt(v: Variant) -> String:
	return "%.3f" % v if v is float else str(v)
