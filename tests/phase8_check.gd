extends SceneTree
# Phase 8 self-check: previous-probe crossfade, amortized captures, eye probe.
# Run: <godot_console.exe> --headless --path . --script res://tests/phase8_check.gd   (prints CHECK PASS/FAIL)
# Look check (real window): debug/phase8_shot.gd.

var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _mode(probe: Array) -> int:
	return probe[0].color.render_target_update_mode

func _initialize() -> void:
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame   # TexelRenderer builds the render nodes in _ready
	var rig = main.get_node("TexelRenderer/ProbeRig")
	var S: RenderSettings = rig.S
	S.render_mode = RenderSettings.RenderMode.SPLAT
	S.probe_capture_every_frame = false
	S.flicker_amount = 0.0   # flickering braziers make the grid capture live
	S.flicker_hue = 0.0
	S.probe_cell_size = 2.0
	S.band_light = true   # the default; set here so the band light check below never depends on it
	S.probe_crossfade_time = 0.25
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.make_current()
	cam.position = Vector3(0.9, 2.1, 7.7)
	cam.fov = 100.0
	await _frames(rig.SETTLE_FRAMES + 3)

	check(rig.fade == 1.0 and rig.prev_faces.all(func(f): return not f.mmi.visible), "first capture: no crossfade, old probe hidden")
	# The camera looks along -Z with a 100 deg vertical fov: it sees every face but the one behind it (+Z).
	var eye_in_view: Array = range(6).map(func(i): return rig.eye_faces[i].mmi.visible and rig.eye_faces[i].color.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	check(eye_in_view == [true, true, true, true, false, true], "eye probe: only the faces in view drawn and captured (%s)" % [eye_in_view])
	check(_mode(rig.eye_faces) == SubViewport.UPDATE_ALWAYS and _mode(rig.faces) == SubViewport.UPDATE_DISABLED, "eye captures every frame while the grid is idle")
	check(rig.eye_faces[0].cam_c.global_position == cam.global_position, "eye probe sits at the camera")
	check(rig.eye_faces[0].color.size == Vector2i(S.eye_probe_res, S.eye_probe_res) * S.probe_supersample, "eye probe res from settings")
	check(rig.eye_faces[0].mat.get_shader_parameter("depth_bias") > 0.0 and rig.faces[0].mat.get_shader_parameter("depth_bias") == null, "eye splats biased behind, grid not")

	var old: Array = rig.faces
	# Long time-fade from the crossing on: the travel check below needs the fade driven by travel. Set
	# mid-fade, the fade so far (kept by max) hid the travel step depending on frame timing.
	S.probe_crossfade_time = 20.0
	cam.global_position = Vector3(1.6, 2.1, 7.7)   # past the cell boundary + hysteresis
	await _frames(1)
	check(rig.prev_faces == old and rig.faces != old, "cell change: old probe becomes the previous probe")
	check(rig.fade < 0.2 and rig.prev_faces[5].mmi.visible and not rig.prev_faces[4].mmi.visible, "crossfade starts, old probe still drawn (faces in view only)")
	check(rig.faces.all(func(f): return f.cam_c.global_position == Vector3(2, 2.5, 8)), "every face of the new probe moves, drawn or not")
	check(old[0].mat.get_shader_parameter("probe_origin") == Vector3(0, 2.5, 8) and old[0].cam_c.global_position == Vector3(0, 2.5, 8), "old probe keeps its origin")
	check(rig.faces[0].mat.get_shader_parameter("probe_origin") == Vector3(2, 2.5, 8), "new probe at the new cell")
	check(_mode(rig.faces) == SubViewport.UPDATE_ALWAYS and _mode(rig.prev_faces) == SubViewport.UPDATE_DISABLED, "on-change: new probe captures, old stays frozen")
	check(rig.prev_faces[0].mat.get_shader_parameter("fade_in") == false and rig.faces[0].mat.get_shader_parameter("fade_in") == true, "complementary dither masks")
	# Turning around mid-fade: the old probe's back face was captured but never drawn while current.
	# Drawn now, it must splat from where it was captured (it kept the shader's default origin,
	# and whole walls showed up metres away).
	cam.rotation.y = PI
	await _frames(1)
	check(rig.fade < 1.0 and rig.prev_faces[4].mmi.visible and rig.prev_faces[4].mat.get_shader_parameter("probe_origin") == Vector3(0, 2.5, 8), "old probe face first drawn mid-fade splats from where it was captured (%s)" % [rig.prev_faces[4].mat.get_shader_parameter("probe_origin")])
	cam.rotation.y = 0.0

	# The fade follows camera travel: a few cm past the cell edge only starts it (a fixed 0.4 s made
	# that one fast jump). Standing still, it ends after crossfade_time.
	await _frames(rig.FADE_DELAY_FRAMES + 1)
	var f0: float = rig.fade
	for i in 3:
		cam.global_position.x += 0.05
		await _frames(1)
	check(rig.fade - f0 > 0.12 and rig.fade - f0 < 0.2, "crossfade follows travel: 15 cm of a 1 m crossfade_distance moves it ~15%% (%.2f -> %.2f)" % [f0, rig.fade])
	S.probe_crossfade_time = 0.25
	await create_timer(0.4).timeout
	await _frames(1)
	check(rig.fade == 1.0 and rig.prev_faces.all(func(f): return not f.mmi.visible), "standing still: crossfade done after crossfade_time, old probe hidden")

	# Amortize: in every-frame mode both grid probes alternate during a fade.
	S.probe_capture_every_frame = true
	cam.global_position = Vector3(3.6, 2.1, 7.7)
	var both := 0
	var grid_n := 0
	var prev_n := 0
	for i in 8:
		await _frames(1)
		var g := _mode(rig.faces) == SubViewport.UPDATE_ALWAYS
		var p := _mode(rig.prev_faces) == SubViewport.UPDATE_ALWAYS
		both += int(g and p)
		grid_n += int(g)
		prev_n += int(p)
	check(both == 0 and grid_n >= 3 and prev_n >= 3, "every-frame fade: grid and old probe take turns (%d/%d)" % [grid_n, prev_n])
	S.probe_capture_every_frame = false

	S.probe_crossfade_time = 0.0
	cam.global_position = Vector3(5.6, 2.1, 7.7)
	await _frames(1)
	check(rig.fade == 1.0 and rig.prev_faces.all(func(f): return not f.mmi.visible), "crossfade 0: hard cut")
	S.probe_crossfade_time = 0.25

	# Sprint: travel during the capture delay after a crossing counts, so the fade ends within
	# crossfade_distance (1 m) of the crossing. Lost, it was ~1 m short and the old probe's last
	# 20% popped off at the next crossing. With flickering braziers (live) the new probe captures every
	# frame until the fade starts, the frame after the crossing: taking turns with the old probe, the
	# old one's blurry texels showed 4 frames, then cut to the new (flicker running at a wall).
	S.probe_crossfade_time = 20.0
	S.flicker_amount = 0.25
	cam.global_position = Vector3(7.1, 2.1, 7.7)   # into the x = 8 cell
	await _frames(1)
	check(rig.prop_prev_faces[0].cam_c.position == rig.prev_faces[0].cam_c.position and rig.prop_faces[0].cam_c.position == rig.faces[0].cam_c.position, "prop pair swaps with the grid pair on a crossing")
	var fades: Array[float] = []
	for i in 4:
		cam.global_position.x += 0.3
		await _frames(1)
		fades.append(rig.fade)
	check(fades[0] > 0.0, "sprint: crossfade starts the frame after the crossing (%s)" % [fades])
	check(rig.origin.x == 8.0 and rig.fade == 1.0, "sprint: crossfade done 1.2 m past the crossing, capture delay included (%.2f)" % rig.fade)
	S.flicker_amount = 0.0
	S.probe_crossfade_time = 0.25
	cam.global_position = Vector3(5.6, 2.1, 7.7)
	await _frames(rig.SETTLE_FRAMES + 1)
	await create_timer(0.4).timeout

	# Flicker: braziers flicker in Splat, stepped at flicker_step_fps; the grid re-captures the faces
	# in view once per step (never the one behind, at most 3 a frame), not every frame.
	var light: Light3D = get_first_node_in_group(&"brazier")
	S.flicker_amount = 0.25
	S.flicker_hue = 0.02
	S.flicker_step_fps = 12
	S.emit_changed()
	await _frames(rig.SETTLE_FRAMES + 3)
	var energies := {}
	var frames_n := 0
	var cap_frames := 0
	var live_ok := true
	var seen := [false, false, false, false, false, false]
	var t_end := Time.get_ticks_msec() + 600
	while Time.get_ticks_msec() < t_end:
		await _frames(1)
		frames_n += 1
		energies[light.light_energy] = true
		var caps: Array = range(6).map(func(k): return rig.faces[k].color.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
		if caps.has(true):
			cap_frames += 1
			live_ok = live_ok and not caps[4] and caps.count(true) <= rig.LIVE_FACES_PER_FRAME
			for k in 6:
				seen[k] = seen[k] or caps[k]
	check(energies.size() > 1, "braziers flicker in Splat mode")
	check(live_ok and seen == [true, true, true, true, false, true] and cap_frames <= 2 * energies.size() + 2 and cap_frames < frames_n,
			"flicker: grid re-captures the faces in view once per flicker step, never the one behind (%d of %d frames, %d steps)" % [cap_frames, frames_n, energies.size()])
	# Live, two cells on: the old probe's back face wasn't re-captured at its last cell. Turning
	# around mid-fade, it captures live from where its cameras are and must splat from there too
	# (it splatted from its older capture spot: walls showed up metres away).
	cam.global_position = Vector3(7.6, 2.1, 7.7)
	await _frames(rig.FADE_DELAY_FRAMES + 1)
	await create_timer(0.4).timeout
	cam.global_position = Vector3(9.6, 2.1, 7.7)
	await _frames(1)
	cam.rotation.y = PI
	var spot_ok := true
	var back_caps := 0
	for i in 6:
		await _frames(1)
		for p in [rig.faces, rig.prev_faces]:
			for f in p:
				if f.color.render_target_update_mode == SubViewport.UPDATE_ALWAYS and f.get("captured_at") != f.cam_c.position:
					spot_ok = false
				if f.mmi.visible and f.mat.get_shader_parameter("probe_origin") != f.get("captured_at"):
					spot_ok = false
		back_caps += int(rig.fade < 1.0 and rig.prev_faces[4].color.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	check(spot_ok and back_caps > 0, "flicker: the old probe's live captures splat from where they were taken (%d)" % back_caps)
	cam.rotation.y = 0.0
	cam.global_position = Vector3(5.6, 2.1, 7.7)
	await _frames(rig.FADE_DELAY_FRAMES + 1)
	await create_timer(0.4).timeout
	S.flicker_amount = 0.0
	S.flicker_hue = 0.0
	S.emit_changed()
	await _frames(rig.SETTLE_FRAMES + 2)
	check(_mode(rig.faces) == SubViewport.UPDATE_DISABLED and rig.faces.all(func(f): return f.get("captured_at") == rig.origin), "flicker off: all 6 faces re-captured at this cell, then idle")
	check(rig.faces.all(func(f): return f.depth.size == f.color.size and f.mat.get_shader_parameter("depth_ss") == rig._ss) \
			and rig._quads[0].material_override == rig._depth_mats[1] and rig.find_children("*", "SubViewport", false, false).size() == 2 * 6 * 7,
			"band light: the depth viewports carry the unlit luminance at the colour's size, no extra viewports")

	# Moving light (a torch in hand: a light under a mover). It lights the world captures; each frame
	# it moves, every face in view re-captures (all of them, not a budget: a starved face kept the
	# old light), never the one behind; standing still, nothing.
	var holder := Node3D.new()
	holder.add_to_group(&"texel_dynamic")
	main.add_child(holder)
	var torch := OmniLight3D.new()
	torch.omni_range = 6.0
	holder.add_child(torch)
	holder.global_position = cam.global_position + Vector3(0.3, -0.3, -0.7)
	await _frames(rig.SETTLE_FRAMES + 2)
	var idle := func(): return rig.faces.all(func(f): return f.color.render_target_update_mode == SubViewport.UPDATE_DISABLED)
	check(torch.layers & TexelLayers.CAPTURE_POST and rig._moving_lights.has(torch) and idle.call(), "moving light: seen by the probe colour cameras; standing still, no captures")
	var moving_ok := true
	for i in 4:
		holder.global_position += Vector3(0.05, 0.0, 0.0)   # within the cell
		await _frames(1)
		var caps: Array = range(6).map(func(k): return rig.faces[k].color.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
		moving_ok = moving_ok and caps == [true, true, true, true, false, true]
	check(moving_ok, "moving light: every face in view re-captures each frame it moves, never the one behind")
	holder.queue_free()
	await _frames(rig.SETTLE_FRAMES + 2)
	check(rig._moving_lights.is_empty() and idle.call() and rig.faces.all(func(f): return f.get("captured_at") == rig.origin), "moving light freed: forgotten, all 6 faces re-captured, then idle")

	# Far probe: stays put across grid cells within far_probe_reach, then moves to the grid probe.
	S.far_probe_start = 12.0
	S.far_probe_reach = 8.0
	await _frames(3)
	var far0: Vector3 = rig.far_origin
	cam.global_position = Vector3(far0.x + 3.2, 2.1, 7.7)   # two grid cells on
	await _frames(3)
	check(far0 != Vector3.INF and rig.origin != far0 and rig.far_origin == far0
			and rig.far_faces.all(func(f): return f.mat.get_shader_parameter("layer_center") == rig.origin and f.mat.get_shader_parameter("far_start") == 12.0),
			"far probe stays put across grid cells within reach (%s, grid %s)" % [rig.far_origin, rig.origin])
	cam.global_position = Vector3(far0.x + 9.2, 2.1, 7.7)
	await _frames(3)
	check(rig.far_origin == rig.origin and rig.far_fade < 1.0 and rig.far_prev_faces[0].cam_c.position == far0,
			"far probe moves to the grid probe past far_probe_reach, the old one fades out")
	S.far_probe_start = 0.0
	await _frames(2)
	check(rig.far_faces.all(func(f): return not f.mmi.visible and f.color.render_target_update_mode == SubViewport.UPDATE_DISABLED)
			and rig.faces.all(func(f): return f.mat.get_shader_parameter("far_start") == 0.0), "far probe off: hidden, no captures, grid draws everything")
	S.far_probe_start = 12.0
	cam.global_position = Vector3(5.6, 2.1, 7.7)
	await _frames(rig.FADE_DELAY_FRAMES + 1)
	await create_timer(0.4).timeout

	var saved_res := S.eye_probe_res
	S.eye_probe_res = 64
	S.eye_probe_enabled = false
	await _frames(2)
	check(rig.eye_faces[0].color.size == Vector2i(64, 64) * S.probe_supersample and rig.eye_faces[0].mmi.multimesh.instance_count == 64 * 64, "eye res change applied live")
	check(rig.eye_faces.all(func(f): return not f.mmi.visible) and _mode(rig.eye_faces) == SubViewport.UPDATE_DISABLED, "eye probe off: hidden, no captures")
	S.eye_probe_enabled = true
	S.eye_probe_res = saved_res

	# An eye face captured somewhere else, then out of view (not re-captured), must not be drawn when
	# the camera turns so its old spot is in view: +Z captured 20 m ahead, then seen looking back at it.
	cam.global_position = Vector3(0.9, 2.1, -12.3)
	cam.rotation = Vector3(0, PI, 0)   # looking +Z
	await _frames(2)
	cam.global_position = Vector3(0.9, 2.1, 7.7)
	cam.rotation = Vector3.ZERO        # looking -Z, back at the old spot
	await _frames(1)
	check(rig.eye_faces.all(func(f): return not f.mmi.visible or f.color.render_target_update_mode == SubViewport.UPDATE_ALWAYS), "eye faces drawn only when captured this frame")

	var labels: Array = main.get_node("TexelRenderer/DebugPanel").find_children("*", "Label", true, false).map(func(l): return l.text.to_lower())
	for n in ["crossfade", "eye probe enabled", "eye probe res"]:
		check(labels.any(func(t): return n in t), "panel has a control for " + n)

	S.render_mode = RenderSettings.RenderMode.PIXEL_V1
	await _frames(2)
	check(rig.eye_faces.all(func(f): return not f.mmi.visible) and _mode(rig.eye_faces) == SubViewport.UPDATE_DISABLED, "PixelV1: eye probe off too")

	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL " + str(fails))
	quit(0 if fails.is_empty() else 1)
