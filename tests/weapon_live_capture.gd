extends Node
## Captures all eight weapons in the live first-person viewmodel, hip and aimed,
## through the shipping HUD, so each one can be inspected instead of assumed.
##
##   godot --path . res://tests/weapon_live_capture.tscn --resolution 1280x720
##   godot --path . res://tests/weapon_live_capture.tscn -- --only=sniper   (re-shoot one)
##   godot --path . res://tests/weapon_live_capture.tscn -- --part=reload  (reload beats)
##
## Needs a display; do not pass --headless. Each weapon deploys with a class that can
## carry it, with attachments cleared, so the model comes from its own stats.
## Also asserts, per weapon, that the ADS sight line lands on the reticle's centre.
## Writes artifacts/render/w_<weapon>_hip.png and w_<weapon>_ads.png.

const OUT_DIR := "res://artifacts/render"
const MAIN_SCENE := "res://scenes/main.tscn"
const SIGHT_TOLERANCE := 0.012

## A class that may carry each weapon; sanitize() would otherwise swap it out.
const CARRIER := {
	"ar": "ranger",
	"smg": "ranger",
	"dmr": "ranger",
	"shotgun": "vanguard",
	"lmg": "vanguard",
	"sniper": "sentinel",
	"pistol": "sentinel",
	"arc": "warden",
}

var main: Node
var shots: int = 0
var checks: int = 0
var failures: Array[String] = []
var hip_only: bool = false
var reload_only: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Input.use_accumulated_input = false
	Settings.allow_capture = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	await get_tree().process_frame
	print("=== NULL SECTOR weapon capture ===")

	main = load(MAIN_SCENE).instantiate()
	add_child(main)
	await _frames(20)

	var only := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg == "--part=hip":
			hip_only = true
		elif arg == "--part=reload":
			reload_only = true

	for id in Db.weapon_order:
		var wid := str(id)
		if only != "" and wid != only:
			continue
		await _capture(wid)

	print("--- %d checks, %d failures, %d shots ---" % [checks, failures.size(), shots])
	for f in failures:
		print("FAILED: ", f)
	if failures.is_empty():
		print("WEAPON_CAPTURE_OK")
	get_tree().quit(1 if not failures.is_empty() else 0)


func _capture(wid: String) -> void:
	var def: WeaponDef = Db.weapons.get(wid, null)
	if def == null:
		return
	Game.leave_to_menu("")
	await _frames(4)

	var cls := str(CARRIER.get(wid, "ranger"))
	var lo := Db.default_loadout(cls)
	lo.weapon_id = wid
	lo.attachments.clear()
	lo.sanitize()
	if lo.weapon_id != wid:
		failures.append("%s: class %s cannot carry it (sanitized to %s)" % [wid, cls, lo.weapon_id])
		return
	Game.local_loadout = lo
	Game.start_offline("Capture")
	Game.request_deploy(lo)

	if not await _wait_phase(Game.Phase.LIVE, 12.0):
		failures.append("%s: round never reached LIVE" % wid)
		return

	var pawn := Game.local_pawn
	if pawn == null:
		failures.append("%s: no local pawn" % wid)
		return

	# Keep the capture stable: enemies stop simulating and the player cannot be shot.
	for e in Game.enemies_of(pawn.team):
		e.set_physics_process(false)
		e.visible = false
	pawn.health.bonus_cap = 100000.0
	pawn.health.bonus = 100000.0
	pawn.intent.move_dir = Vector2.ZERO

	# Same viewpoint as the shipping live capture, so this reads at gameplay range.
	pawn.yaw = deg_to_rad(-38.0)
	pawn.pitch = -0.04
	pawn.rotation.y = pawn.yaw
	await _frames(30)

	if reload_only:
		await _capture_reload(wid, pawn)
		return

	check(pawn.viewmodel != null and pawn.viewmodel.visible, "%s: viewmodel is live" % wid)
	check(main.hud != null and main.hud.crosshair_visible(), "%s: reticle shows at hip" % wid)
	var rect := _gun_screen_rect(pawn)
	check(rect.size.x > 4.0 and rect.size.y > 4.0, "%s: weapon projects to a real screen area (%s)" % [wid, str(rect)])
	var centre := get_viewport().get_visible_rect().size * 0.5
	check(not rect.has_point(centre), "%s: reticle centre stays clear of the weapon" % wid)
	var hip_img := await _shot("w_%s_hip" % wid)
	_check_lit(wid, hip_img, rect)
	if hip_only:
		return

	_mouse_button(MOUSE_BUTTON_RIGHT, true)
	# Wait for the aim blend instead of assuming a frame count: a weapon swap lock or a
	# slow frame under load can delay it past any fixed number, and a flaky capture is
	# not evidence about the model.
	for i in 180:
		if pawn.ads_frac() > 0.85:
			break
		await get_tree().process_frame
	check(pawn.ads_frac() > 0.85, "%s: ADS completes (%.2f)" % [wid, pawn.ads_frac()])
	# Engagement is not the pose: the viewmodel keeps lerping for a few frames after
	# the blend finishes, and every check below measures where the optic actually sits.
	await _frames(45)
	if pawn.ads_frac() <= 0.85:
		# Every check below describes the aimed weapon; running them at the hip would only
		# bury the one real failure under five meaningless ones.
		_mouse_button(MOUSE_BUTTON_RIGHT, false)
		return
	if pawn.viewmodel != null:
		var err := pawn.viewmodel.ads_sight_error()
		check(err.length() < SIGHT_TOLERANCE, "%s: sight line sits on the reticle centre (off by %.4f)" % [wid, err.length()])
		# 70 down to 55, then past it by the optic's zoom: a 4x sniper must reach ~17.5.
		var expected_fov := clampf(Settings.fov_base / maxf(1.0, pawn.stats.zoom), 14.0, 55.0)
		check(pawn.camera.fov <= 55.5, "%s: ADS narrows past the 55 deg floor (%.1f deg)" % [wid, pawn.camera.fov])
		check(absf(pawn.camera.fov - expected_fov) < 3.0, "%s: ADS view matches its %.1fx optic (%.1f deg, expected ~%.1f)" % [wid, pawn.stats.zoom, pawn.camera.fov, expected_fov])
	check(main.hud == null or not main.hud.crosshair_visible(), "%s: reticle hidden behind the optic" % wid)
	# With the HUD reticle gone, the optic's translucent window is the sight picture, so
	# measure it: glass, on the aim point, and small enough to see past.
	var optic_glass := _optic_glass(pawn)
	check(optic_glass.size() >= 2, "%s: optic is glass plus a reticle (%d translucent meshes)" % [wid, optic_glass.size()])
	var lowest_alpha := 1.0
	for mi in optic_glass:
		var mat := mi.material_override as BaseMaterial3D
		lowest_alpha = minf(lowest_alpha, mat.albedo_color.a)
	check(lowest_alpha <= 0.35, "%s: sight glass is see-through (lowest alpha %.2f)" % [wid, lowest_alpha])
	var glass_rect := _rect_of(pawn, optic_glass)
	var screen := get_viewport().get_visible_rect().size
	check(glass_rect.has_point(screen * 0.5), "%s: sight glass covers the aim point (%s)" % [wid, str(glass_rect)])
	check(glass_rect.size.y < screen.y * 0.30, "%s: sight glass leaves the view open (%.0f%% of frame height)" % [wid, glass_rect.size.y / screen.y * 100.0])
	await _prove_see_through(pawn, wid, glass_rect)
	await _shot("w_%s_ads" % wid)
	_mouse_button(MOUSE_BUTTON_RIGHT, false)
	await _frames(6)


## Photographs the reload at three points and measures the one thing a still frame can
## prove: the magazine (or the shotgun's shell) actually moves, instead of the gun just
## dipping. Writes w_<weapon>_reload_1..3.png.
func _capture_reload(wid: String, pawn: Pawn) -> void:
	var vm: Viewmodel = pawn.viewmodel
	if vm == null:
		failures.append("%s: no viewmodel for the reload capture" % wid)
		return
	var gun := vm.get_node_or_null("Gun") as GunModel
	if gun == null:
		failures.append("%s: no gun model for the reload capture" % wid)
		return
	var mag := gun.magazine
	var home := mag.global_position if mag != null else Vector3.ZERO

	# Empty a few rounds so start_reload() has something to do, then let the animation
	# run on its real clock; the marks are fractions of the shipping reload time.
	pawn.weapon.ammo = maxi(0, pawn.stats.mag_size - 3)
	pawn.weapon.start_reload()
	check(pawn.weapon.reloading, "%s: reload started for the capture" % wid)
	if not pawn.weapon.reloading:
		return

	var duration: float = pawn.stats.reload_time
	# 0.56 is the middle of the shell feed window, so a shotgun still has a shell in the
	# port there whatever its magazine size.
	var marks := [0.22, 0.56, 0.80]
	var moved := 0.0
	var shell_seen := false
	for i in marks.size():
		var want: float = float(marks[i]) * duration
		# Wait on the weapon's own clock, not a free timer: capturing a frame costs real
		# time, so a timer started before the previous shot would drift past the beat the
		# next shot was aimed at.
		var guard := 0
		while pawn.weapon.reloading and duration - pawn.weapon.reload_left < want and guard < 2000:
			await get_tree().process_frame
			guard += 1
		if mag != null:
			moved = maxf(moved, mag.global_position.distance_to(home))
		if gun.shell != null and gun.shell.visible:
			shell_seen = true
		await _shot("w_%s_reload_%d" % [wid, i + 1])

	if mag != null:
		# In weapon space the magazine travels ~0.5 m; scaled into the viewmodel that is
		# tens of centimetres, so 2 cm cannot be an idle wobble.
		check(moved > 0.02, "%s: the magazine leaves the well (%.3f m)" % [wid, moved])
	else:
		check(shell_seen, "%s: a shell is fed during the reload" % wid)


func _shot(name: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		failures.append("%s: empty frame" % name)
		print("WEAPON_FAIL %s (empty)" % name)
		return null
	var path := ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, name])
	var err := img.save_png(path)
	if err != OK:
		failures.append("%s: save failed %s" % [name, error_string(err)])
		print("WEAPON_FAIL %s %s" % [name, error_string(err)])
		return null
	shots += 1
	print("WEAPON_SHOT %s %dx%d" % [path, img.get_width(), img.get_height()])
	return img


## Projected screen rectangle of the weapon's meshes, so "the reticle is clear" and
## "the weapon is lit" can be measured instead of eyeballed.
func _gun_screen_rect(pawn: Pawn) -> Rect2:
	var cam := pawn.camera as Camera3D
	var gun := pawn.viewmodel.get_node_or_null("Gun") if pawn.viewmodel != null else null
	if cam == null or gun == null:
		return Rect2()
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	var stack: Array[Node] = [gun]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or not mi.is_visible_in_tree() or mi.mesh == null:
			continue
		var box := mi.get_aabb()
		for i in 8:
			var p: Vector3 = mi.global_transform * box.get_endpoint(i)
			if cam.is_position_behind(p):
				continue
			var s := cam.unproject_position(p)
			lo = lo.min(s)
			hi = hi.max(s)
	if hi.x < lo.x:
		return Rect2()
	return Rect2(lo, hi - lo)


## Pixel proof that the sight is see-through, instead of trusting a projected box.
##
## The same ADS frame is grabbed twice: once with the viewmodel shown, once hidden,
## with the whole tree paused so nothing in the world can move in between. Through
## the sight window the two frames nearly agree (the lens only tints the map); on the
## solid receiver below the sight they differ sharply. That second patch is the
## control: it proves the measurement can see opaque geometry, so "the window barely
## changed" means glass and not a broken comparison.
func _prove_see_through(pawn: Pawn, wid: String, glass_rect: Rect2) -> void:
	if pawn.viewmodel == null or pawn.camera == null:
		failures.append("%s: no viewmodel to test for transparency" % wid)
		return
	var screen := get_viewport().get_visible_rect().size
	var centre := screen * 0.5
	var lens_half := maxf(6.0, minf(glass_rect.size.x, glass_rect.size.y) * 0.5)
	var r_in := maxf(3.0, lens_half * 0.45)
	var r_out := maxf(r_in + 2.0, lens_half * 0.85)
	# The holographic reticle is meant to be bright, and its bloom halo sits exactly in
	# the ring being sampled. Take it out of the frames: the question here is whether the
	# *window* passes the scene, not whether the dot glows.
	var dots := _reticle_dots(pawn)
	var lens := _lens_materials(pawn)
	var alphas: Array[float] = []
	for m in lens:
		alphas.append((m as StandardMaterial3D).albedo_color.a)

	var was_paused := get_tree().paused
	get_tree().paused = true
	for d in dots:
		d.visible = false
	await _frames(2)
	var shown := await _grab()
	pawn.viewmodel.set_visible_weapon(false)
	await _frames(2)
	var hidden := await _grab()
	pawn.viewmodel.set_visible_weapon(true)
	# Control at the *same pixels*: force the lens opaque. If the measurement can see
	# this, it can see an opaque sight, so a small window change really is glass.
	for m in lens:
		var g := m as StandardMaterial3D
		g.albedo_color = Color(g.albedo_color.r, g.albedo_color.g, g.albedo_color.b, 1.0)
	await _frames(2)
	var opaque := await _grab()
	for i in lens.size():
		var g := lens[i] as StandardMaterial3D
		g.albedo_color = Color(g.albedo_color.r, g.albedo_color.g, g.albedo_color.b, alphas[i])
	for d in dots:
		if is_instance_valid(d):
			d.visible = true
	get_tree().paused = was_paused
	if shown == null or hidden == null or opaque == null:
		failures.append("%s: could not grab the transparency frame set" % wid)
		return

	var k := Vector2(shown.get_width(), shown.get_height()) / screen
	var sight_mad := _disc_mad(shown, hidden, centre * k, r_in * k.x, r_out * k.x)
	var opaque_mad := _disc_mad(shown, opaque, centre * k, r_in * k.x, r_out * k.x)
	var lum_shown := _disc_lum(shown, centre * k, r_in * k.x, r_out * k.x)
	var lum_hidden := _disc_lum(hidden, centre * k, r_in * k.x, r_out * k.x)
	var lum_opaque := _disc_lum(opaque, centre * k, r_in * k.x, r_out * k.x)
	print("SEE_THROUGH %s sight=%.4f opaque_control=%.4f lens_r=%.0fpx lens=%d dots=%d lum=%.3f/%.3f/%.3f rect=%s" % [
		wid, sight_mad, opaque_mad, lens_half * k.x, lens.size(), dots.size(),
		lum_shown, lum_hidden, lum_opaque, str(glass_rect)
	])

	check(sight_mad < 0.12, "%s: sight window is see-through (pixel change %.3f)" % [wid, sight_mad])
	check(opaque_mad > 0.15, "%s: the same window reads as solid when the lens is opaque (%.3f)" % [wid, opaque_mad])
	check(opaque_mad > sight_mad * 2.5, "%s: glass and opaque differ by a wide margin (%.3f vs %.3f)" % [wid, opaque_mad, sight_mad])


## The holographic dot meshes inside the optic, which must not be part of the glass
## measurement.
func _reticle_dots(pawn: Pawn) -> Array:
	var out: Array = []
	var optic := pawn.viewmodel.get_node_or_null("Gun/Optic") if pawn.viewmodel != null else null
	if optic == null:
		return out
	for child in optic.get_children():
		if child is MeshInstance3D and child.name.begins_with("Dot"):
			out.append(child)
	return out


## The lens materials themselves, so the control can force them opaque for one frame.
func _lens_materials(pawn: Pawn) -> Array:
	var out: Array = []
	var optic := pawn.viewmodel.get_node_or_null("Gun/Optic") if pawn.viewmodel != null else null
	if optic == null:
		return out
	for child in optic.get_children():
		var mi := child as MeshInstance3D
		if mi == null or not mi.name.begins_with("Lens") or mi.material_override == null:
			continue
		if (mi.material_override as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			out.append(mi.material_override)
	return out


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()


## Mean absolute luminance difference over an annulus: the sight window, minus the dot.
func _disc_mad(a: Image, b: Image, centre: Vector2, r_in: float, r_out: float) -> float:
	var total := 0.0
	var count := 0
	var x0 := maxi(0, int(centre.x - r_out))
	var x1 := mini(a.get_width() - 1, int(centre.x + r_out))
	var y0 := maxi(0, int(centre.y - r_out))
	var y1 := mini(a.get_height() - 1, int(centre.y + r_out))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var d := Vector2(x + 0.5, y + 0.5).distance_to(centre)
			if d < r_in or d > r_out:
				continue
			total += absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
			count += 1
	return total / maxf(1.0, float(count))


func _disc_lum(a: Image, centre: Vector2, r_in: float, r_out: float) -> float:
	var total := 0.0
	var count := 0
	for y in range(maxi(0, int(centre.y - r_out)), mini(a.get_height() - 1, int(centre.y + r_out)) + 1):
		for x in range(maxi(0, int(centre.x - r_out)), mini(a.get_width() - 1, int(centre.x + r_out)) + 1):
			var d := Vector2(x + 0.5, y + 0.5).distance_to(centre)
			if d < r_in or d > r_out:
				continue
			total += a.get_pixel(x, y).get_luminance()
			count += 1
	return total / maxf(1.0, float(count))


func _rect_mad(a: Image, b: Image, rect: Rect2) -> float:
	var total := 0.0
	var count := 0
	var x0 := maxi(0, int(rect.position.x))
	var x1 := mini(a.get_width() - 1, int(rect.position.x + rect.size.x))
	var y0 := maxi(0, int(rect.position.y))
	var y1 := mini(a.get_height() - 1, int(rect.position.y + rect.size.y))
	for y in range(y0, y1 + 1, 2):
		for x in range(x0, x1 + 1, 2):
			total += absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
			count += 1
	return total / maxf(1.0, float(count))


## Meshes under Gun/Optic whose material is alpha-blended: the lens and the reticle.
func _optic_glass(pawn: Pawn) -> Array:
	var out: Array = []
	var optic := pawn.viewmodel.get_node_or_null("Gun/Optic") if pawn.viewmodel != null else null
	if optic == null:
		return out
	var stack: Array[Node] = [optic]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var mat := mi.material_override as BaseMaterial3D
		if mat != null and mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			out.append(mi)
	return out


## Projected screen rectangle of a specific set of meshes (the optic's glass), so the
## sight window can be measured instead of assumed.
func _rect_of(pawn: Pawn, nodes: Array) -> Rect2:
	var cam := pawn.camera as Camera3D
	if cam == null or nodes.is_empty():
		return Rect2()
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for n in nodes:
		var mi := n as MeshInstance3D
		var box := mi.get_aabb()
		for i in 8:
			var p: Vector3 = mi.global_transform * box.get_endpoint(i)
			if cam.is_position_behind(p):
				continue
			var s := cam.unproject_position(p)
			lo = lo.min(s)
			hi = hi.max(s)
	if hi.x < lo.x:
		return Rect2()
	return Rect2(lo, hi - lo)


## Samples the captured frame inside the weapon rectangle: enough lit pixels to read as
## an object, and no blown-out face.
func _check_lit(wid: String, img: Image, rect: Rect2) -> void:
	if img == null or rect.size.x < 8.0:
		return
	# The projection is in viewport pixels (1600x900 here) while the captured PNG is the
	# window size, so scale the rectangle into image space before sampling it.
	var k := Vector2(img.get_width(), img.get_height()) / get_viewport().get_visible_rect().size
	rect = Rect2(rect.position * k, rect.size * k)
	var x0 := int(clampf(rect.position.x + rect.size.x * 0.1, 0.0, img.get_width() - 1.0))
	var x1 := int(clampf(rect.position.x + rect.size.x * 0.9, 0.0, img.get_width() - 1.0))
	var y0 := int(clampf(rect.position.y + rect.size.y * 0.1, 0.0, img.get_height() - 1.0))
	var y1 := int(clampf(rect.position.y + rect.size.y * 0.9, 0.0, img.get_height() - 1.0))
	var lums: Array[float] = []
	var blown := 0
	var hot := 0
	for y in range(y0, y1, 3):
		for x in range(x0, x1, 3):
			var l := img.get_pixel(x, y).get_luminance()
			lums.append(l)
			if l > 0.95:
				blown += 1
			if l > 0.3:
				hot += 1
	var sampled := lums.size()
	lums.sort()
	# The rectangle is mostly dark hall showing around the weapon, so the measure of "is the
	# weapon lit" is its brightest surface band (92nd percentile) plus the share of the box
	# that carries a lit surface, not a mean dragged down by background.
	var surface := 0.0
	if lums.size() > 8:
		surface = lums[mini(lums.size() - 1, int(float(lums.size()) * 0.92))]
	var coverage := float(hot) / maxf(1.0, float(sampled))
	check(coverage > 0.06, "%s: weapon covers a lit area (%.0f%% of frame box above 0.30)" % [wid, coverage * 100.0])
	check(surface > 0.35, "%s: weapon surface is lit, not a dark shape (92nd pct luminance %.2f)" % [wid, surface])
	check(blown <= maxi(2, sampled / 80), "%s: no blown-out face (%d of %d samples over 0.95)" % [wid, blown, sampled])


func check(cond: bool, msg: String) -> void:
	checks += 1
	if cond:
		print("  ok   %s" % msg)
	else:
		failures.append(msg)
		print("  FAIL %s" % msg)


func _mouse_button(button: MouseButton, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = Vector2(640, 360)
	Input.parse_input_event(ev)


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
