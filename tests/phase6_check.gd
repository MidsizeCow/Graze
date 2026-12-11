extends SceneTree
# Phase 6 self-check: probe rig, grid snap, capture only on change, render mode A/B.
# Run: <godot_console.exe> --headless --path . --script res://tests/phase6_check.gd   (prints CHECK PASS/FAIL)
# Look check (real window): debug/phase6_shot.gd.

var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _capturing(rig) -> bool:
	return rig.faces.all(func(f): return f.color.render_target_update_mode == SubViewport.UPDATE_ALWAYS \
			and f.depth.render_target_update_mode == SubViewport.UPDATE_ALWAYS)

func _idle(rig) -> bool:
	return rig.faces.all(func(f): return f.color.render_target_update_mode == SubViewport.UPDATE_DISABLED \
			and f.depth.render_target_update_mode == SubViewport.UPDATE_DISABLED)

func _cap_mask(rig) -> int:
	var m := 0
	for i in rig.faces.size():
		if rig.faces[i].color.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
			m |= 1 << i
	return m

func _initialize() -> void:
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame   # TexelRenderer builds the render nodes in _ready
	var rig = main.get_node("TexelRenderer/ProbeRig")
	var v1 = main.get_node("TexelRenderer/PixelV1")
	var S: RenderSettings = rig.S
	check(S == v1.S and S == main.get_node("TexelRenderer/DebugPanel").S, "one shared settings instance")
	S.render_mode = RenderSettings.RenderMode.SPLAT
	S.probe_capture_every_frame = false
	S.flicker_amount = 0.0   # flickering braziers make the grid capture live
	S.flicker_hue = 0.0
	S.probe_cell_size = 2.0
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.make_current()
	cam.position = Vector3(0.9, 2.1, 7.7)
	await _frames(3)

	check(rig.faces.size() == 6, "6 cube faces")
	var f0: Dictionary = rig.faces[0]
	check(f0.color.size == Vector2i(S.probe_texel_res, S.probe_texel_res) * S.probe_supersample, "face colour viewport is (res * supersample)^2")
	check(f0.mmi.multimesh.instance_count == S.probe_texel_res * S.probe_texel_res, "one quad per texel")
	# Demo props (demo_settings prop_layers) are in the prop pair's depth only (its colour sees all).
	var world := TexelLayers.GAME & ~S.prop_layers
	var pf: Dictionary = rig.prop_faces[0]
	check(f0.mmi.layers == TexelLayers.SPLAT and f0.cam_c.cull_mask == (world | TexelLayers.CAPTURE_POST) and f0.cam_d.cull_mask == (world | TexelLayers.DEPTH), "layers: splats, colour cams world+capture post, depth cams world+3")
	check(S.prop_layers != 0 and pf.cam_c.cull_mask == (TexelLayers.GAME | TexelLayers.CAPTURE_POST) and pf.cam_d.cull_mask == (S.prop_layers | TexelLayers.DEPTH) and pf.mmi.multimesh.instance_count == S.probe_texel_res * S.probe_texel_res, "prop pair: colour sees all, depth only the prop layers, sized")
	check(rig.faces.all(func(f): return is_equal_approx(f.cam_c.fov, 90.0) and is_equal_approx(f.cam_d.far, S.probe_max_dist)), "cameras 90 deg, far = max_dist")
	var fwd: Array = rig.faces.map(func(f): return (-f.cam_c.global_basis.z).round())
	check(fwd.has(Vector3.UP) and fwd.has(Vector3.DOWN) and fwd.has(Vector3.LEFT) and fwd.has(Vector3.BACK), "faces look along all 6 axes")
	check(f0.depth.use_hdr_2d and not f0.color.use_hdr_2d, "depth viewports are HDR (linear)")
	check(rig.origin == Vector3(0, 2.5, 8), "probe snapped to the 2 m grid, 0.5 m step above the camera (%s)" % rig.origin)
	check(f0.cam_c.global_position == rig.origin, "cameras sit at the probe")
	check(_capturing(rig), "captures right after a move")
	check(rig.prev_faces.all(func(f): return f.has("captured_at")), "the other grid probe rendered once up front (first cell crossing hitched 25 ms)")
	check(v1.cam.cull_mask & ~TexelLayers.POST == (TexelLayers.SPLAT | TexelLayers.COMPOSITE | v1.GLOW_LAYER) and v1.screen.material == null, "main view: splats + character layer (7) + flame glow (21) (+ silhouette quad, 5), no screen post")

	await _frames(rig.SETTLE_FRAMES + 2)
	check(_idle(rig), "stops capturing once settled (on-change mode)")
	cam.rotate_y(1.3)
	cam.rotate_object_local(Vector3.RIGHT, -0.4)
	await _frames(2)
	check(_idle(rig) and rig.origin == Vector3(0, 2.5, 8), "rotating in place: no re-capture, probe fixed")
	cam.global_position = Vector3(-0.8, 2.4, 8.9)
	await _frames(2)
	check(_idle(rig) and rig.origin == Vector3(0, 2.5, 8), "moving within the cell: no re-capture, probe fixed")
	cam.global_position = Vector3(1.04, 2.4, 8.9)
	await _frames(2)
	check(_idle(rig) and rig.origin == Vector3(0, 2.5, 8), "a sway (4 cm) past the cell boundary: probe stays (hysteresis)")
	cam.global_position = Vector3(1.1, 2.4, 8.9)
	await _frames(1)
	check(rig.origin == Vector3(2, 2.5, 8), "10 cm past it: probe moves (same spot walking in or out)")
	cam.global_position = Vector3(0.9, 2.4, 8.9)
	await _frames(1)
	check(rig.origin == Vector3(0, 2.5, 8), "10 cm back past it: probe moves back")
	cam.global_position = Vector3(1.6, 2.4, 8.9)
	await _frames(1)
	var first := _cap_mask(rig)
	await _frames(1)
	check(rig.origin == Vector3(2, 2.5, 8) and first != 0x3F and first | _cap_mask(rig) == 0x3F, "crossing into the next cell re-captures, in two halves over two frames")
	cam.global_position = Vector3(2.1, 3.2, 8.0)
	await _frames(2)
	check(rig.origin.y == 3.5, "open sky: probe snaps up above the camera (%s)" % rig.origin)
	cam.global_position = Vector3(2.1, 3.2, 22.0)
	await _frames(2)
	check(rig.origin.y == 3.0, "under the colonnade roof: probe stays below it, not inside (%s)" % rig.origin)
	cam.global_position = Vector3(1.2, 2.6, 8.9)
	await _frames(2)

	await _frames(rig.SETTLE_FRAMES + 2)
	S.probe_capture_every_frame = true
	await _frames(2)
	check(_capturing(rig), "every-frame mode keeps capturing")
	var moon: Light3D = main.find_child("Moon", true, false)
	check(moon.shadow_caster_mask & TexelLayers.CHARACTERS, "every-frame: characters cast shadows into the capture")
	S.probe_capture_every_frame = false
	await _frames(2)
	check(not (moon.shadow_caster_mask & TexelLayers.CHARACTERS), "on-change: character shadows off (they'd freeze)")

	await _frames(rig.SETTLE_FRAMES + 2)
	main.get_node("TexelRenderer/DebugPanel")._write("brazier_energy", 4.0)
	await _frames(1)
	check(_capturing(rig), "a panel edit re-captures")

	var saved_res := S.probe_texel_res
	S.probe_texel_res = 128
	await _frames(2)
	check(f0.color.size == Vector2i(128, 128) * S.probe_supersample and f0.mmi.multimesh.instance_count == 128 * 128, "texel res change applied live")
	S.probe_texel_res = saved_res

	S.render_mode = RenderSettings.RenderMode.PIXEL_V1
	await _frames(2)
	check(rig.faces.all(func(f): return not f.mmi.visible) and _idle(rig), "PixelV1: splats hidden, no captures")
	check(v1.sub.size == S.internal_resolution and v1.screen.material != null and v1.cam.environment == null, "PixelV1: low-res + post restored")
	check(moon.shadow_caster_mask & TexelLayers.CHARACTERS, "PixelV1: character shadows back")

	var enum_opts: Array = main.get_node("TexelRenderer/DebugPanel").find_children("*", "OptionButton", true, false).filter(func(o): return o.item_count == 2 and o.get_item_text(1) == "Splat")
	check(enum_opts.size() == 1, "panel has a PixelV1/Splat dropdown")
	if enum_opts:
		enum_opts[0].select(1)
		enum_opts[0].item_selected.emit(1)
		check(S.render_mode == RenderSettings.RenderMode.SPLAT, "dropdown switches render mode")

	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL " + str(fails))
	quit(0 if fails.is_empty() else 1)
