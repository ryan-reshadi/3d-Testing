extends Node
## Cost of the rounded model language in a real 4v4 match: drawn triangles, and frame
## time with every rounded mesh swapped for a plain box of the same size.
##
##   godot --path . res://tests/model_cost.tscn --resolution 1280x720
##
## Needs a display (it renders frames), so do not pass --headless. Vsync is off and the
## two configurations alternate, so drift shows up as noise between the repeats of the
## same configuration instead of being mistaken for a difference. This is a measurement,
## not a budget assertion: frame time on a shared machine is too noisy to gate CI on.

const MAIN_SCENE := "res://scenes/main.tscn"
const FRAMES := 240
const ROUNDS := 3

var _swapped: Array = []


func _ready() -> void:
	Settings.allow_capture = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	Input.use_accumulated_input = false
	await get_tree().process_frame

	var main: Node = load(MAIN_SCENE).instantiate()
	add_child(main)
	await _frames(20)

	var lo: Loadout = Db.default_loadout("ranger")
	Game.local_loadout = lo
	Game.start_offline("Cost")
	Game.request_deploy(lo)
	if not await _wait_phase(Game.Phase.LIVE, 15.0):
		print("COST_FAIL round never reached LIVE")
		get_tree().quit(1)
		return
	# Let the bots settle into their beats so the measured frame has a normal load.
	await _frames(60)

	var tris := _triangle_report()
	var count: int = tris["count"]
	var box_equiv: int = count * 12
	var added: int = int(tris["rounded"]) - box_equiv
	print("COST_TRIS drawn_total=%d rounded=%d rounded_meshes=%d box_equivalent=%d added=%d pct_of_total=%.2f" % [
		tris["total"], tris["rounded"], count, box_equiv, added,
		100.0 * float(added) / maxf(1.0, float(tris["total"]))
	])

	var rounded_runs: Array = []
	var boxed_runs: Array = []
	for r in ROUNDS:
		var a := await _measure(false)
		var b := await _measure(true)
		rounded_runs.append(a)
		boxed_runs.append(b)
		print("COST_ROUND %d rounded_mean=%.2fms p95=%.2f boxed_mean=%.2fms p95=%.2f delta=%+.2fms" % [
			r + 1, a["mean"], a["p95"], b["mean"], b["p95"], float(b["mean"]) - float(a["mean"])
		])

	var mean_r := _mean_of(rounded_runs, "mean")
	var mean_b := _mean_of(boxed_runs, "mean")
	var p95_r := _mean_of(rounded_runs, "p95")
	var p95_b := _mean_of(boxed_runs, "p95")
	# Spread between repeats of the *same* configuration: anything smaller than this is
	# not a difference the machine can resolve.
	var noise := maxf(
		absf(float(rounded_runs[ROUNDS - 1]["mean"]) - float(rounded_runs[0]["mean"])),
		absf(float(boxed_runs[ROUNDS - 1]["mean"]) - float(boxed_runs[0]["mean"]))
	)
	print("COST_SUMMARY rounded_mean=%.2fms boxed_mean=%.2fms delta=%+.2fms (%.1f%%) p95_delta=%+.2fms noise=%.2fms fps=%.0f" % [
		mean_r, mean_b, mean_b - mean_r, 100.0 * (mean_b - mean_r) / maxf(0.001, mean_r),
		p95_b - p95_r, noise, Engine.get_frames_per_second()
	])
	print("COST_DONE")
	get_tree().quit(0)


## Drawn triangles in the whole live scene, and how many of them come from
## Kit.rounded_box (tagged with that resource name) against the 12-triangle box each
## rounded part replaced.
func _triangle_report() -> Dictionary:
	var total := 0
	var rounded := 0
	var count := 0
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var t := _tris(mi.mesh)
		total += t
		if mi.mesh.resource_name == "rounded_box":
			rounded += t
			count += 1
	return {"total": total, "rounded": rounded, "count": count}


func _tris(m: Mesh) -> int:
	var total := 0
	for s in m.get_surface_count():
		var arr := m.surface_get_arrays(s)
		var idx = arr[Mesh.ARRAY_INDEX]
		if idx == null or (idx as PackedInt32Array).is_empty():
			total += int((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		else:
			total += int((idx as PackedInt32Array).size()) / 3
	return total


## Swaps every rounded mesh for a box of the same size, or puts them back. The box
## covers the same volume, so the comparison is "round geometry vs square geometry",
## not "everything vs nothing".
func _apply_boxed(on: bool) -> void:
	if not on:
		for entry in _swapped:
			var mi: MeshInstance3D = entry[0]
			if is_instance_valid(mi):
				mi.mesh = entry[1]
		_swapped.clear()
		return
	_swapped.clear()
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or mi.mesh.resource_name != "rounded_box":
			continue
		var box := BoxMesh.new()
		box.size = mi.mesh.get_aabb().size
		_swapped.append([mi, mi.mesh])
		mi.mesh = box


func _measure(boxed: bool) -> Dictionary:
	_apply_boxed(boxed)
	await _frames(8)
	var samples: Array[float] = []
	for i in FRAMES:
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		samples.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	_apply_boxed(false)
	samples.sort()
	var n := samples.size()
	var sum := 0.0
	for s in samples:
		sum += s
	return {
		"mean": sum / maxf(1.0, float(n)),
		"median": samples[n / 2],
		"p95": samples[mini(n - 1, int(float(n) * 0.95))],
	}


func _mean_of(runs: Array, key: String) -> float:
	var sum := 0.0
	for r in runs:
		sum += float(r[key])
	return sum / maxf(1.0, float(runs.size()))


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_phase(target: int, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
	return false
