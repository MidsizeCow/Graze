extends SceneTree
# A character freed mid-game (enemy killed, level cleared): AnimStepper drops its skeleton without a
# script error, and a living character keeps stepping. Was: a SCRIPT ERROR every frame after the free
# (typed loop variable given a freed skeleton), and the entry was never erased.
# Run: <godot_console.exe> --headless --path . --script res://tests/anim_stepper_free_check.gd   (prints CHECK PASS/FAIL)

var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _character(main: Node, x: float) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	var skel := Skeleton3D.new()
	skel.add_bone("root")
	body.add_child(skel)
	body.position = Vector3(x, 0, 0)
	main.add_child(body)
	return body

func _initialize() -> void:
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame
	var stepper = root.find_child("AnimStepper", true, false)
	for i in 10: await process_frame
	var before: int = stepper._rigs.size()   # the demo's own characters
	var alive := _character(main, 2.0)
	var doomed := _character(main, -2.0)
	for i in 10: await process_frame
	check(stepper._rigs.size() == before + 2, "both skeletons registered (%d, demo has %d)" % [stepper._rigs.size(), before])

	doomed.free()
	for i in 10: await process_frame
	check(stepper._rigs.size() == before + 1, "freed skeleton dropped (%d, expected %d)" % [stepper._rigs.size(), before + 1])

	var skel: Skeleton3D = alive.get_child(0)
	var disp: Skeleton3D = stepper._rigs[skel]
	skel.set_bone_pose_rotation(0, Quaternion(Vector3.UP, 1.0))
	for i in 30: await process_frame   # more than one step at any anim_step_fps >= 2
	check(disp.get_bone_pose_rotation(0).is_equal_approx(Quaternion(Vector3.UP, 1.0)), "living character still steps")

	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL")
	quit()
