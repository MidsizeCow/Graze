extends Label
# Visual debug readout (F1 > Debug > Debug Overlay) and F7 snapshot dumps.
# Overlay: camera, probe origins, fade, how high the probe sits above the floor. Marker spheres
# at the grid (green) and previous (blue) probe origins sit on the splat layer: the main view sees them, the probe cameras don't, so they never get captured.
# dump(): screenshot + this text + every probe face (colour + depth) into user://debug_dumps/<time>/.

var S: RenderSettings = RenderSettings.active()
var _markers: Array[MeshInstance3D] = []

func _ready() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2(8, 60)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("outline_size", 4)
	for c in [Color(0, 1, 0), Color(0.2, 0.4, 1)]:
		var m := MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = 0.12
		s.height = 0.24
		m.mesh = s
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = c
		m.material_override = mat
		m.layers = TexelLayers.SPLAT
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.top_level = true
		add_child(m)
		_markers.append(m)

func _rig() -> Node:
	return get_tree().get_first_node_in_group(&"texel_probe_rig")

func _process(_delta: float) -> void:
	visible = S.debug_overlay
	var rig := _rig()
	_markers[0].visible = visible and rig != null and rig.origin != Vector3.INF
	_markers[1].visible = visible and rig != null and rig.fade < 1.0
	if not visible:
		return
	text = info()
	if rig:
		_markers[0].global_position = rig.origin
		if rig.prev_faces:
			_markers[1].global_position = rig.prev_faces[0].cam_c.global_position

func info() -> String:
	var lines := []
	var cam := get_viewport().get_camera_3d()
	var rig := _rig()
	if cam:
		lines.append("camera  %s   looking %s" % [_v(cam.global_position), _v(-cam.global_basis.z)])   # enough to replay a dump
	if rig and rig.origin != Vector3.INF:
		lines.append("grid probe  %s   floor below: %s" % [_v(rig.origin), _floor_below(rig.origin)])
		lines.append("prev probe  %s   fade %.2f" % [_v(rig.prev_faces[0].cam_c.global_position), rig.fade])
		lines.append("eye probe  %s  res %d" % ["on" if S.eye_probe_enabled else "off", S.eye_probe_res])
	lines.append("view %s   mode %s" % [RenderSettings.DebugView.keys()[S.debug_view], RenderSettings.RenderMode.keys()[S.render_mode]])
	return "\n".join(lines)

# Distance to the first surface under p, or "none" (p is under or inside the floor).
func _floor_below(p: Vector3) -> String:
	var hit := get_viewport().world_3d.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(p, p + Vector3.DOWN * 50.0))
	return "%.2f m" % (p.y - hit.position.y) if hit else "none"

func _v(p: Vector3) -> String:
	return "(%.2f, %.2f, %.2f)" % [p.x, p.y, p.z]

func dump() -> String:
	var dir := "user://debug_dumps/%s/" % Time.get_datetime_string_from_system().replace(":", "-")
	DirAccess.make_dir_recursive_absolute(dir)
	var shot := get_viewport().get_texture().get_image()   # null when headless
	if shot:
		shot.save_png(dir + "screen.png")
	var f := FileAccess.open(dir + "info.txt", FileAccess.WRITE)
	f.store_string(info() + "\n")
	f.close()
	var rig := _rig()
	if rig:
		var probes := [["grid", rig.faces], ["prev", rig.prev_faces], ["eye", rig.eye_faces]]
		if S.prop_layers != 0:
			probes.append(["prop", rig.prop_faces])
		for probe in probes:
			for i in probe[1].size():
				for kind in ["color", "depth"]:
					var img: Image = probe[1][i][kind].get_texture().get_image()
					if img == null:
						continue
					img.convert(Image.FORMAT_RGBA8)   # depth is a float buffer; PNG wants 8 bit
					img.save_png(dir + "%s_face%d_%s.png" % [probe[0], i, kind])
	var path := ProjectSettings.globalize_path(dir)
	print("debug dump: ", path)
	return path
