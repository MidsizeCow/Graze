extends SceneTree
# Flame glow sources self-check (pixel_v1.gd + glow_source.gdshader).
# Run: <godot_console.exe> --headless --path . --script res://tests/flame_glow_check.gd   (prints CHECK PASS/FAIL)

var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _initialize() -> void:
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame   # TexelRenderer builds the render nodes in _ready
	await _frames(5)
	var pv = main.get_node("TexelRenderer/PixelV1")
	var S: RenderSettings = pv.S
	var L: int = pv.GLOW_LAYER

	var braziers := get_nodes_in_group("brazier")
	var sources := braziers.filter(func(l): return l.get_node_or_null("Flame/GlowSource") != null)
	check(braziers.size() > 0 and sources.size() == braziers.size(), "one glow source per flame (%d / %d)" % [sources.size(), braziers.size()])
	check(sources.all(func(l): return l.get_node("Flame/GlowSource").layers == L), "glow sources only on the glow layer")

	# A torch spawned later, joining the group in its own _ready (after it entered the tree).
	var late := OmniLight3D.new()
	var flame := MeshInstance3D.new()
	flame.name = "Flame"
	flame.mesh = SphereMesh.new()
	late.add_child(flame)
	main.add_child(late)
	late.add_to_group(&"brazier")
	await _frames(2)
	check(flame.get_children().filter(func(c): return c.name == "GlowSource").size() == 1, "torch spawned later gets one glow source")

	S.render_mode = RenderSettings.RenderMode.SPLAT
	await _frames(3)
	check(pv.cam.cull_mask & L, "Splat main view sees the glow layer")
	check(pv._splat_env.glow_enabled and pv._splat_env.glow_hdr_threshold >= 1.0, "Splat view glows above HDR 1 only")
	var cams: Array = main.find_children("*", "Camera3D", true, false).filter(func(c): return c != pv.cam)
	check(cams.all(func(c): return not (c.cull_mask & L) or c == get_root().get_camera_3d()), "no probe/character camera sees the glow layer (%d cams)" % cams.size())

	S.render_mode = RenderSettings.RenderMode.PIXEL_V1
	await _frames(3)
	check(not (pv.cam.cull_mask & L), "PixelV1 view doesn't draw glow sources (world env glows there)")
	S.render_mode = RenderSettings.RenderMode.SPLAT

	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL: %s" % ", ".join(fails))
	quit(0 if fails.is_empty() else 1)
