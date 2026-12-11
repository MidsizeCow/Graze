extends SceneTree
# Physics interpolation on + a camera moved only in physics ticks (like Kenney's 3D Platformer):
# every rendered frame the renderer's cameras must sit where Godot draws the game camera
# (its interpolated transform), not at the last physics tick.
# Run: <godot_console.exe> --headless --path . --script res://tests/interpolation_check.gd   (prints CHECK PASS/FAIL)

var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _initialize() -> void:
	physics_interpolation = true
	Engine.physics_ticks_per_second = 10   # big steps between ticks, so a lag would show
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame
	var v1 = main.get_node("TexelRenderer/PixelV1")
	var chars = main.get_node("TexelRenderer/CharacterLayer")
	var rig = main.get_node("TexelRenderer/ProbeRig")
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.position = Vector3(0, 1.75, 6)
	cam.make_current()
	physics_frame.connect(func(): cam.position.x += 0.5)   # moves only on physics ticks

	# Reads after the renderer's own _process (priority 1000) each frame.
	var probe := Node.new()
	var s := GDScript.new()
	s.source_code = "extends Node\nvar f: Callable\nfunc _process(_d): f.call()\n"
	s.reload()
	probe.set_script(s)
	probe.process_priority = 2000
	var worst := {v1 = 0.0, chars = 0.0, eye = 0.0}
	var frames := [0, 0]   # all, frames where interpolated != raw (the test means something)
	probe.f = func():
		var want: Vector3 = cam.get_global_transform_interpolated().origin
		frames[0] += 1
		if want.distance_to(cam.global_position) > 0.01:
			frames[1] += 1
		worst.v1 = maxf(worst.v1, v1.cam.global_position.distance_to(want))
		worst.chars = maxf(worst.chars, chars.cam_c.global_position.distance_to(want))
		worst.eye = maxf(worst.eye, rig.eye_faces[0].cam_c.global_position.distance_to(want))
	main.add_child(probe)
	for i in 120: await process_frame

	check(frames[1] > frames[0] / 4, "interpolated camera differs from raw on %d of %d frames" % [frames[1], frames[0]])
	check(worst.v1 < 0.001, "main view camera follows the interpolated camera (worst %.3f m)" % worst.v1)
	check(worst.chars < 0.001, "character camera follows it (worst %.3f m)" % worst.chars)
	check(worst.eye < 0.001, "eye probe follows it (worst %.3f m)" % worst.eye)
	check(not v1.cam.is_physics_interpolated() and not chars.cam_c.is_physics_interpolated(), "renderer cameras not interpolated again")
	print("CHECK ", "PASS" if fails.is_empty() else "FAIL %s" % [fails])
	quit()
