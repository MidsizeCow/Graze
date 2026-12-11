extends SceneTree
# Fixed-view Splat screenshots + frame times, compared against committed baseline PNGs (needs a real window).
# Runs the project's main scene, so it works in a game too:
#   <godot.exe> --path . --script res://tests/view_compare.gd -- <out_dir> testbed [bless]
#   In a game: --path <game> --script <abs path>/tests/view_compare.gd, with views for its folder name.
# Saves <view>.png to out_dir, prints avg/worst ms and the share of pixels that differ from
# tests/baseline/<level>/ per view; any view over MAX_CHANGED prints CHECK FAIL. `bless` saves this run
# as the new baseline (after a look change you meant to make; commit the PNGs).
# Repeatable frames: flicker off, Engine.time_scale 0 from the start (the mannequin holds its first pose).

const VIEWS := {   # level: {name: [camera position, look-at target]}
	testbed = {
		hub = [Vector3(0, 3, 16), Vector3(0, 1.5, 0)],
		dark_door = [Vector3(-20, 1.8, 4), Vector3(-20, 1.5, -6)],
		dark_room = [Vector3(-17, 1.8, -1), Vector3(-21, 1.6, -7)],
		light_room = [Vector3(5, 2.5, -1), Vector3(-2, 1.5, -8)],
		light_up = [Vector3(-4, 1.6, -2), Vector3(1, 4.5, -8)],
		corridor = [Vector3(17, 1.9, 2), Vector3(17, 2.2, -10)],
		corridor_mid = [Vector3(17, 2.6, -5), Vector3(17, 3.2, -12)],
		stairs = [Vector3(17, 2.5, -10.5), Vector3(17, 2.5, -20)],
		landing = [Vector3(17, 3.8, -19.5), Vector3(17, 1.0, -12)],
	},
}
const DIFF := 12            # per-channel step (0-255) that counts as a changed pixel (as .captures/audit.gd)
const MAX_CHANGED := 0.02   # share of changed pixels per view before it fails

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var flags := ["bless", "testbed"]
	var rest := Array(args).filter(func(a): return not flags.has(a))
	var out: String = rest[0] if rest.size() > 0 else "user://view_compare"
	var main_path: String = ProjectSettings.get_setting("application/run/main_scene")
	# Level name: the demo's testbed, else the game's project folder (texel-test-<name> -> <name>).
	var level: String = ProjectSettings.globalize_path("res://").trim_suffix("/").get_file().trim_prefix("texel-test-")
	if main_path == "res://demo/main.tscn":
		level = "testbed" if "testbed" in args else "courtyard"
	if not VIEWS.has(level):
		print("CHECK FAIL no views for level ", level)
		quit(1)
		return
	var base := (get_script() as Script).resource_path.get_base_dir().path_join("baseline/" + level)
	var bless := "bless" in args
	DirAccess.make_dir_recursive_absolute(out)
	DirAccess.make_dir_recursive_absolute(base)
	root.size = Vector2i(1280, 720)
	Engine.time_scale = 0.0
	var main = load(main_path).instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame
	var S: RenderSettings = RenderSettings.active()   # after TexelRenderer picked the file
	S.flicker_amount = 0.0
	S.flicker_hue = 0.0
	S.render_mode = RenderSettings.RenderMode.SPLAT
	S.emit_changed()
	var cam := Camera3D.new()
	main.add_child(cam)
	cam.make_current()
	var fails := []
	for v: String in VIEWS[level]:
		cam.look_at_from_position(VIEWS[level][v][0], VIEWS[level][v][1])
		await create_timer(1.5, true, false, true).timeout   # probes capture + crossfade settle
		var worst := 0.0
		var total := 0.0
		var frames := 0
		var t0 := Time.get_ticks_usec()
		while Time.get_ticks_usec() - t0 < 2000000:
			var a := Time.get_ticks_usec()
			await process_frame
			var ms := (Time.get_ticks_usec() - a) / 1000.0
			worst = maxf(worst, ms)
			total += ms
			frames += 1
		var name := v + ".png"
		var img := root.get_texture().get_image()
		img.save_png(out.path_join(name))
		var line := "%-18s avg %5.2f ms   worst %5.2f ms" % [name, total / frames, worst]
		var ref := Image.load_from_file(base.path_join(name)) if FileAccess.file_exists(base.path_join(name)) else null
		if bless:
			img.save_png(base.path_join(name))
			line += "   blessed"
		elif ref == null:
			line += "   no baseline (run with bless)"
			fails.append(name)
		else:
			var changed := _changed(img, ref)
			line += "   changed %5.2f%%" % (changed * 100.0)
			if changed > MAX_CHANGED:
				fails.append(name)
		print(line)
	Engine.time_scale = 1.0
	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL " + str(fails))
	quit(0 if fails.is_empty() else 1)

# Share of pixels where any channel differs by more than DIFF (1.0 if the sizes differ).
func _changed(a: Image, b: Image) -> float:
	if a.get_size() != b.get_size():
		return 1.0
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var da := a.get_data()
	var db := b.get_data()
	var n := 0
	for i in range(0, da.size(), 3):
		if absi(da[i] - db[i]) > DIFF or absi(da[i + 1] - db[i + 1]) > DIFF or absi(da[i + 2] - db[i + 2]) > DIFF:
			n += 1
	return float(n) / (da.size() / 3)
