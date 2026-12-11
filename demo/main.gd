extends Node3D
# Demo root: arena + fly camera + one TexelRenderer node.

const TESTBED := "res://demo/arena/testbed.tscn"   # rendering test rooms, built by arena/build_testbed.gd

# Testbed instead of the courtyard: `-- testbed` on the command line, or the debug panel button
# (sets this and reloads). Swapped here, before any child's _ready caches the arena.
static var use_testbed := "testbed" in OS.get_cmdline_user_args()

func _ready() -> void:
	# Torch models sit right behind their own light. Their shadow (blocky in the small probe views,
	# different per probe) streaked walls and floor dark and popped between cells; off = ~2x torch light.
	# By name (piece() names them after the glb), not the light's parent: in the testbed that parent
	# is a whole room, and its walls stopped casting shadows (tests/baseline/testbed corridor views).
	for t in find_children("torch*", "Node3D", true, false):
		for mi: MeshInstance3D in t.find_children("*", "MeshInstance3D", true, false):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Props on visual layer 2 (demo_settings prop_layers): their own probe pair, so a rock next to the
	# probe doesn't hide the wall behind it from the world probes. By name, like the torches above.
	var props := find_children("rubble*", "Node3D", true, false) + find_children("torch*", "Node3D", true, false) \
			+ find_children("banner*", "Node3D", true, false) + [get_node_or_null("Arena/World/Ruins/pillar2"),
			get_node_or_null("Arena/World/NorthOutside/column"), get_node_or_null("Arena/Foliage")]
	for p: Node in props:
		if p == null:
			continue
		for vi: VisualInstance3D in p.find_children("*", "VisualInstance3D", true, false):
			vi.layers = 2

func _enter_tree() -> void:
	if use_testbed:
		var old := get_node("Arena")
		remove_child(old)
		old.free()
		var tb: Node = load(TESTBED).instantiate()
		tb.name = "Arena"
		add_child(tb)
		move_child(tb, 0)
