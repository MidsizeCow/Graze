#!/usr/bin/env bash
# Every check in one go, on the demo: headless plugin checks (hosted by the courtyard), the probe sweep +
# look baseline on the testbed rooms, then a smoke run of the demo
# (real window, 300 frames, any ERROR fails). Exits 1 if anything failed.
# Run from anywhere: bash tests/run_all.sh   (GODOT=<Godot 4.7 console exe>, default `godot` on PATH)
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
command -v "$GODOT" >/dev/null || { echo "FAIL  Godot not found: set GODOT=<path to the Godot 4.7 console exe>"; exit 1; }
# Harmless at --quit-after: no audio device, and Godot's leak notice at a forced quit.
NOISE="WASAPI|resources still in use at exit"
fails=()

# A fresh clone has no import cache, and --script runs don't import: the tests would hang on missing assets.
[ -d .godot/imported ] || "$GODOT" --headless --path . --import >/dev/null 2>&1

# name | godot args
checks=(
	"phase4|--headless --path . --script res://tests/phase4_check.gd"
	"phase6|--headless --path . --script res://tests/phase6_check.gd"
	"phase8|--headless --path . --script res://tests/phase8_check.gd"
	"flame_glow|--headless --path . --script res://tests/flame_glow_check.gd"
	"world_change|--headless --path . --script res://tests/world_change_check.gd"
	"interpolation|--headless --path . --script res://tests/interpolation_check.gd"
	"anim_stepper_free|--headless --path . --script res://tests/anim_stepper_free_check.gd"
	"probe_sweep testbed|--headless --path . --script res://tests/probe_sweep_check.gd -- testbed"
	"look testbed|--path . --script res://tests/view_compare.gd -- .captures/view_compare/testbed testbed"
)
for c in "${checks[@]}"; do
	name=${c%%|*}
	out=$("$GODOT" ${c#*|} 2>&1)
	if grep -q "CHECK PASS" <<<"$out" && ! grep -q "SCRIPT ERROR" <<<"$out"; then
		echo "pass  $name"
	else
		echo "FAIL  $name"; grep -E "CHECK FAIL|SCRIPT ERROR|ERROR:|changed" <<<"$out" | head -12 | sed 's/^/      /'
		fails+=("$name")
	fi
done

out=$("$GODOT" --path . --quit-after 300 2>&1 | grep -vE "$NOISE")
if grep -q "ERROR" <<<"$out"; then
	echo "FAIL  smoke demo"; grep "ERROR" <<<"$out" | head -5 | sed 's/^/      /'
	fails+=("smoke demo")
else
	echo "pass  smoke demo"
fi

[ ${#fails[@]} -eq 0 ] && echo "ALL PASS" && exit 0
echo "FAILED: ${fails[*]}"; exit 1
