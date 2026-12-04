extends Node
## Captures all eight weapons in the live first-person viewmodel, hip and aimed,
## through the shipping HUD, so each one can be inspected instead of assumed.
##
##   godot --path . res://tests/weapon_live_capture.tscn --resolution 1280x720
##   godot --path . res://tests/weapon_live_capture.tscn -- --only=sniper   (re-shoot one)
##   godot --path . res://tests/weapon_live_capture.tscn -- --part=reload  (reload beats)
##   godot --path . res://tests/weapon_live_capture.tscn -- --part=optics  (optic options)
##
## Needs a display; do not pass --headless. Each weapon deploys with a class that can
## carry it, with attachments cleared, so the model comes from its own stats.
## Also asserts, per weapon, that the ADS sight line lands on the reticle's centre.
## Writes artifacts/render/w_<weapon>_hip.png and w_<weapon>_ads.png.

const OUT_DIR := "res://artifacts/render"
const MAIN_SCENE := "res://scenes/main.tscn"
const SIGHT_TOLERANCE := 0.012
## How much of the view under the reticle the weapon itself may block, read from real
## frames (the aimed weapon against the same frame with it hidden). Measured in a band
## 40% of the frame tall and 30% wide centred under the aim point: the region a shooter
## needs to see the target they just aimed at. Both numbers are shares of the frame, so
## they do not depend on the window size.
## The widest bound is set by the sight itself, not the body: a 4x ocular plus the bloom
## around it is the broadest thing that legitimately sits under the reticle, and the mask
## also catches the ambient occlusion the weapon throws on the map behind it. Every long
## gun measures 6-11% and 17-29% today. The shotgun at arm's length measured 13.6% and
## 37% - the receiver that covered the lower half of the screen, as a number - so both
## bounds fail there and pass at the 0.55 m hold it now ships with.
const MAX_BODY_SHARE := 0.125
const MAX_BAND_BLOCKED := 0.34
## The muzzle flash is fitted to this share of the frame height, and the capture asserts
## it lands there. The band is deliberately tight: the flash used to be a fixed world
## size, so the roster spread from 6% to 18%, and a loose ceiling would let that return.
const FLASH_CAP := 0.06
## Eight tenths of a point: measured 6.3-6.4% across the roster (the projectile's own
## corners are a touch nearer the eye than its centre), so a 15% size regression or any
## return of the spin/size jitter lands outside this band.
const FLASH_TOLERANCE := 0.008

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
var optics_only: bool = false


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
		elif arg == "--part=optics":
			optics_only = true

	for id in Db.weapon_order:
		if optics_only:
			continue
		var wid := str(id)
		if only != "" and wid != only:
			continue
		# This file covers the eight primary weapons. Support tools added to the weapon
		# order later (the healing line) have no carrier or optic here; they need their
		# own capture rather than being shot as a rifle fallback.
		if only == "" and not CARRIER.has(wid):
			continue
		await _capture(wid)

	# Every optic option, on one rifle: the aimed sight line has to agree with the
	# reticle at the zoom the option claims to have.
	if optics_only or (only == "" and not hip_only and not reload_only):
		await _capture_optics()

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

	_assert_weapon_identity(wid, pawn)

	if reload_only:
		await _capture_reload(wid, pawn)
		return

	check(pawn.viewmodel != null and pawn.viewmodel.visible, "%s: viewmodel is live" % wid)
	check(main.hud != null and main.hud.crosshair_visible(), "%s: reticle shows at hip" % wid)
	var rect := _gun_screen_rect(pawn)
	check(rect.size.x > 4.0 and rect.size.y > 4.0, "%s: weapon projects to a real screen area (%s)" % [wid, str(rect)])
	var centre := get_viewport().get_visible_rect().size * 0.5
	check(not rect.has_point(centre), "%s: reticle centre stays clear of the weapon" % wid)
	await _shot("w_%s_hip" % wid)
	await _check_lit(wid, pawn, rect)
	await _capture_fire(wid, pawn)
	if hip_only:
		return

	# A round restart can drop a deploy freeze between weapons, and aiming is refused while
	# it lasts: pressing into that window measures the freeze, not the optic.
	for i in 600:
		if pawn.can_aim():
			break
		await get_tree().process_frame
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
		# The rule the camera uses, including the ADS boost: the optic's zoom times 1.3,
		# floored at 14 deg and capped at 55. The standard 1.5x sight lands at ~36 deg and
		# a 4x sniper reaches the floor.
		var expected_fov := PawnCamera.ads_fov(pawn.stats.zoom, Settings.fov_base)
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
	# Reticle size at this optic's zoom, in screen pixels rather than model units: small
	# enough to leave the window clear, thick enough to aim with. This is what "small and
	# readable at every zoom" has to mean, so it is measured per weapon.
	var marks := _reticle_marks(pawn)
	var bars: Array = []
	var dots: Array = []
	for m in marks:
		if (m as Node).name.begins_with("Reticle"):
			bars.append(m)
		else:
			dots.append(m)
	var cross := _rect_of(pawn, bars)
	var dot_rect := _rect_of(pawn, dots)
	var bar_px := 0.0
	if not bars.is_empty():
		bar_px = _rect_of(pawn, [bars[0]]).size.y
	print("RETICLE %s cross=%.1fpx bar=%.2fpx dot=%.1fpx window=%.1fpx zoom=%.1fx" % [
		wid, cross.size.x, bar_px, dot_rect.size.x, glass_rect.size.x, pawn.stats.zoom
	])
	check(cross.size.x <= glass_rect.size.x * 0.85, "%s: reticle stays inside the window (%.0f of %.0f px)" % [wid, cross.size.x, glass_rect.size.x])
	check(cross.size.x >= 5.0, "%s: reticle is wide enough to aim with (%.1f px)" % [wid, cross.size.x])
	check(bar_px >= 0.8, "%s: reticle bars are at least a pixel (%.2f px)" % [wid, bar_px])
	check(dot_rect.size.x >= 1.0 and dot_rect.size.x <= cross.size.x * 0.5, "%s: centre dot is visible but small (%.1f of %.1f px)" % [wid, dot_rect.size.x, cross.size.x])
	await _prove_see_through(pawn, wid, glass_rect)
	# A shot taken down the sight must not paint a flash over the aim point: at ADS the
	# muzzle is ~0.3 m from the eye and sits inside the sight picture. Fired on the
	# viewmodel alone, so neither the pose nor the frame changes, then measured on the node
	# rather than assumed from the code.
	var vm: Viewmodel = pawn.viewmodel
	if vm != null:
		vm.set_process(false)
		vm.trigger_fire()
		await _frames(2)
		var flash := vm.find_child("Flash", true, false) as MeshInstance3D
		check(flash != null and not flash.is_visible_in_tree(), "%s: no muzzle flash down the sight" % wid)
		vm.set_process(true)
		await _frames(2)
	await _shot("w_%s_ads" % wid)
	_mouse_button(MOUSE_BUTTON_RIGHT, false)
	await _frames(6)


## One AR, each optic mounted in turn. The aimed sight line has to land on the reticle
## centre and the view has to match the optic's zoom. Iron sights also have to be the
## aiming point themselves: a bead on the sight line and no glass in front of it, because
## the HUD reticle is hidden while aiming.
func _capture_optics() -> void:
	print("[optics]")
	var wid := "ar"
	Game.leave_to_menu("")
	await _frames(4)
	for aid in Db.attachment_order:
		var att: AttachmentDef = Db.attachments[aid] as AttachmentDef
		if att.slot != "optic":
			continue
		var lo: Loadout = Db.default_loadout("ranger")
		lo.weapon_id = wid
		lo.attachments = { "optic": att.id }
		lo.sanitize()
		Game.local_loadout = lo
		Game.start_offline("Optics")
		Game.request_deploy(lo)
		if not await _wait_phase(Game.Phase.LIVE, 12.0):
			failures.append("optics %s: round never reached LIVE" % att.id)
			return
		var pawn: Pawn = Game.local_pawn
		if pawn == null:
			failures.append("optics %s: no local pawn" % att.id)
			return
		# Enemies stop simulating and the player cannot be shot: a death would drop the
		# aim while the sight line is being measured.
		for e in Game.enemies_of(pawn.team):
			e.set_physics_process(false)
			e.visible = false
		pawn.health.bonus_cap = 100000.0
		pawn.health.bonus = 100000.0
		pawn.intent.move_dir = Vector2.ZERO
		pawn.yaw = deg_to_rad(-38.0)
		pawn.pitch = -0.04
		pawn.rotation.y = pawn.yaw
		# A back-to-back round can leave the loadout panel's block behind; the aimed
		# frame is the capture, so hand gameplay the mouse the way a player's deploy does.
		Game.set_ui_open(false)
		await _frames(30)

		# A round restart can drop a deploy freeze, and aiming is refused while it lasts.
		for i in 600:
			if pawn.can_aim():
				break
			await get_tree().process_frame
		_mouse_button(MOUSE_BUTTON_RIGHT, true)
		for i in 180:
			if pawn.ads_frac() > 0.85:
				break
			await get_tree().process_frame
		# Engagement is not the pose: the viewmodel keeps lerping for a few frames after
		# the blend finishes.
		await _frames(45)
		if pawn.ads_frac() <= 0.85 or pawn.viewmodel == null:
			_mouse_button(MOUSE_BUTTON_RIGHT, false)
			failures.append("optics %s: ADS never completed (%.2f)" % [att.id, pawn.ads_frac()])
			continue
		var err := pawn.viewmodel.ads_sight_error()
		check(err.length() < SIGHT_TOLERANCE, "optics %s: sight line sits on the reticle centre (off by %.4f)" % [att.id, err.length()])
		var expected := PawnCamera.ads_fov(pawn.stats.zoom, Settings.fov_base)
		check(absf(pawn.camera.fov - expected) < 3.0,
			"optics %s: view matches its %.1fx optic (%.1f deg, expected ~%.1f)" % [att.id, pawn.stats.zoom, pawn.camera.fov, expected])
		var glass := _optic_glass(pawn)
		if att.look == "irons":
			# The bead is the aiming point, so it has to be visible and on the centre.
			check(glass.is_empty(), "optics %s: iron sights carry no glass (%d translucent meshes)" % [att.id, glass.size()])
			var bead := pawn.viewmodel.get_node_or_null("Gun/Optic/Bead") as MeshInstance3D
			check(bead != null, "optics %s: the front bead exists" % att.id)
			if bead != null:
				var screen := get_viewport().get_visible_rect().size
				var off := _rect_of(pawn, [bead]).get_center().distance_to(screen * 0.5)
				check(off < 4.0, "optics %s: the bead sits on the reticle centre (%.1f px off)" % [att.id, off])
		else:
			check(glass.size() >= 2, "optics %s: the sight is glass plus a reticle (%d translucent meshes)" % [att.id, glass.size()])
		await _shot("w_%s_ads" % att.id)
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


## Photographs the muzzle flash and measures what it covers. The flash is a 3D quad at
## the muzzle, so its screen size grows with every step the weapon takes toward the eye:
## a flash that washes out the frame is a defect, not style. The tree is frozen for the
## shot because the flash lives 50 ms, and a slow frame between trigger and capture would
## otherwise photograph a weapon that has stopped firing.
func _capture_fire(wid: String, pawn: Pawn) -> void:
	var vm: Viewmodel = pawn.viewmodel
	if vm == null:
		failures.append("%s: no viewmodel to flash" % wid)
		return
	# The flash lives 50 ms of game time and the frames around it (two full-frame image
	# grabs in the lit check) can take longer than that, which hid the flash before the
	# captured frame was drawn. Stopping the viewmodel's own tick holds the timer at full
	# strength for the two frames the capture needs, then resumes it.
	vm.set_process(false)
	vm.trigger_fire()
	await _frames(2)
	# The flash is re-parented onto the gun's muzzle node, so it sits under Gun/Muzzle.
	var flash := vm.find_child("Flash", true, false) as MeshInstance3D
	check(flash != null and flash.visible, "%s: the muzzle flash shows on the firing frame" % wid)
	var img := await _shot("w_%s_fire" % wid)
	if flash != null and flash.visible:
		var rect := _rect_of(pawn, [flash])
		var screen := get_viewport().get_visible_rect().size
		var share := rect.size.y / screen.y
		print("FLASH %s %.0fx%.0f px (%.1f%% of frame height, target %.0f%%)" % [
			wid, rect.size.x, rect.size.y, share * 100.0, FLASH_CAP * 100.0
		])
		# The flash is *fitted* to the frame, so the measured size belongs inside a tight band:
		# every weapon within a point of the design value. A loose ceiling would have passed
		# the old fixed-world-size quad, which measured 18% on the sidearm and over 25% on a
		# rifle, and would pass a regression that doubles the flash again.
		check(absf(share - FLASH_CAP) < FLASH_TOLERANCE,
			"%s: the flash is fitted to %.0f%% of the frame (%.1f%%, allowed %.1f-%.1f%%)" % [
				wid, FLASH_CAP * 100.0, share * 100.0,
				(FLASH_CAP - FLASH_TOLERANCE) * 100.0, (FLASH_CAP + FLASH_TOLERANCE) * 100.0
			])
		check(not rect.has_point(screen * 0.5), "%s: the flash leaves the aim point clear" % wid)
		# Geometry alone cannot tell a bright burst from a faded one: read the pixels.
		if img != null:
			var peak := _rect_peak_luminance(img, rect, screen)
			print("FLASH_PEAK %s %.2f" % [wid, peak])
			check(peak > 0.85, "%s: the flash still reads as a bright burst (peak luminance %.2f)" % [wid, peak])
	vm.set_process(true)
	await _frames(2)


## Brightest pixel of the captured frame inside the flash's projected rect, in image
## space. A fitted flash that has faded out still measures 6% by geometry, so the burst
## itself is checked on the pixels rather than on the node.
func _rect_peak_luminance(img: Image, rect: Rect2, screen: Vector2) -> float:
	var k := Vector2(img.get_width(), img.get_height()) / screen
	var r := Rect2(rect.position * k, rect.size * k)
	var peak := 0.0
	var x0 := int(clampf(r.position.x, 0.0, img.get_width() - 1.0))
	var x1 := int(clampf(r.position.x + r.size.x, 0.0, img.get_width() - 1.0))
	var y0 := int(clampf(r.position.y, 0.0, img.get_height() - 1.0))
	var y1 := int(clampf(r.position.y + r.size.y, 0.0, img.get_height() - 1.0))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			peak = maxf(peak, img.get_pixel(x, y).get_luminance())
	return peak


## The frame must show the weapon it claims. The HUD can name the right gun while the
## visible viewmodel is the other slot, or a model built from a previous loadout, so
## check the stats behind the mesh, the mesh length those stats produce, and that only
## the active slot is on screen. Every shot in this file is of `pawn.viewmodel`.
func _assert_weapon_identity(wid: String, pawn: Pawn) -> void:
	var def: WeaponDef = Db.weapons.get(wid, null)
	var vm: Viewmodel = pawn.viewmodel
	var vm_id: String = vm.stats.weapon_id if vm != null and vm.stats != null else "none"
	var gun: GunModel = vm.get_node_or_null("Gun") as GunModel if vm != null else null
	# Mirrors the builder's intent, not its code: a pistol keeps its barrel inside the
	# slide, so its length is the slide plus a crown, not slide + authored barrel.
	var want := -1.0
	if def != null:
		want = maxf(0.24, def.body_scale.z) + (0.045 if def.archetype == "pistol" else maxf(0.12, def.barrel_len))
	var got := gun.overall_length if gun != null else -1.0
	var visible_slot := -1
	for i in pawn.viewmodels.size():
		if (pawn.viewmodels[i] as Node3D).visible:
			visible_slot = i if visible_slot < 0 else 99
	print("WEAPON_IDENTITY %s vm=%s len=%.2f/%.2f slot=%d active=%d" % [
		wid, vm_id, got, want, visible_slot, pawn.active_weapon_index
	])
	check(vm_id == wid, "%s: visible viewmodel is the requested weapon (got %s)" % [wid, vm_id])
	check(gun != null and absf(got - want) < 0.02,
		"%s: the model is built from its own stats (%.2f m, expected %.2f)" % [wid, got, want])
	check(visible_slot == pawn.active_weapon_index,
		"%s: only the active slot's viewmodel is on screen (visible %d, active %d)" % [wid, visible_slot, pawn.active_weapon_index])
	if def != null and def.archetype == "pistol":
		check(got <= 0.35, "%s: the sidearm is pistol-length, not a carbine (%.2f m)" % [wid, got])
		check(gun != null and gun.rear.get_child_count() == 0, "%s: the sidearm has no stock" % wid)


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
	# Stay well inside the glass: the hood rim is only a couple of pixels wide on a
	# 20 px reflex window, and an annulus that reaches it measures metal, not glass.
	# Sample the middle of the glass, not its rim: on a long scope the outer ring reaches
	# past the ocular onto the tube wall, which is metal and would read as tint.
	var r_in := maxf(1.0, lens_half * 0.10)
	var r_out := maxf(r_in + 1.5, lens_half * 0.42)
	# The holographic reticle is meant to be bright, and its bloom halo sits exactly in
	# the ring being sampled. Take it out of the frames: the question here is whether the
	# *window* passes the scene, not whether the dot glows.
	var body := _largest_opaque_rect(pawn, centre)
	var marks := _reticle_marks(pawn)
	var patch := Rect2(body.position + body.size * 0.25, body.size * 0.5)

	# A controlled backdrop on the sight line, two metres out and unshaded. Run it behind
	# the glass and behind the receiver, then subtract: the tint, the emission and the
	# lighting cancel, and what is left is the fraction of the scene those pixels pass.
	# An encoded-space difference would not do: 8% of a mid tint reads as a 0.2 jump in
	# sRGB, which says nothing about whether the map is visible through the window.
	var marker := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(1.4, 1.1)
	marker.mesh = quad
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.albedo_color = Color(0.35, 0.35, 0.35)
	marker.material_override = mm
	marker.layers = 1
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pawn.camera.add_child(marker)
	marker.position = Vector3(0, 0, -2.0)

	# Freeze hard: a paused tree still advances nodes marked PROCESS_MODE_ALWAYS, and
	# any drift would be read as transparency (it scales with optic zoom, which is
	# exactly how a moving sight picture looks). The idle pair measures what is left.
	# The art tonemap is a film curve, so a ratio of two scene radiances read through it
	# is not a transmission. Measure on a linear curve and restore the look afterwards.
	var env: Environment = get_viewport().world_3d.environment if get_viewport().world_3d != null else null
	if env == null:
		var we := get_tree().current_scene.find_child("WorldEnvironment", true, false) as WorldEnvironment
		if we != null:
			env = we.environment
	var was_tonemap := Environment.TONE_MAPPER_LINEAR
	if env != null:
		was_tonemap = env.tonemap_mode
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR

	var was_paused := get_tree().paused
	var was_scale := Engine.time_scale
	get_tree().paused = true
	Engine.time_scale = 0.0
	await _frames(2)
	var lit := await _grab()
	for d in marks:
		d.visible = false
	await _frames(2)
	var a := await _grab()
	var b := await _grab()
	marker.visible = true
	pawn.viewmodel.set_visible_weapon(false)
	await _frames(2)
	var backdrop := await _grab()
	pawn.viewmodel.set_visible_weapon(true)
	await _frames(2)
	var glass := await _grab()
	marker.visible = false
	await _frames(2)
	var glass_open := await _grab()
	pawn.viewmodel.set_visible_weapon(false)
	await _frames(2)
	var world := await _grab()
	pawn.viewmodel.set_visible_weapon(true)
	for d in marks:
		if is_instance_valid(d):
			d.visible = true
	Engine.time_scale = was_scale
	get_tree().paused = was_paused
	if env != null:
		env.tonemap_mode = was_tonemap
	marker.queue_free()
	if a == null or b == null or backdrop == null or glass == null or glass_open == null or world == null:
		failures.append("%s: could not grab the transparency frame set" % wid)
		return

	var k := Vector2(a.get_width(), a.get_height()) / screen
	var c := centre * k
	# How much of the view under the reticle the gun itself takes: the aimed frame minus
	# the same frame with the weapon hidden leaves only the weapon, so the map and the
	# backdrop marker cancel out. Measured below the aim point, which is where a receiver
	# or a stock walls off the target.
	# The weapon shown against the same frame with it hidden: every pixel that differs is
	# the gun, so the map, the door light and the backdrop marker all cancel out.
	var footprint := _weapon_below_reticle(glass_open, world, c, k)
	print("OPEN_VIEW %s widest=%.1f%% band=%.1f%%" % [wid, footprint.x * 100.0, footprint.y * 100.0])
	check(footprint.x <= MAX_BODY_SHARE, "%s: the weapon stays out of the view under the reticle (widest %.1f%% of the frame)" % [wid, footprint.x * 100.0])
	check(footprint.y <= MAX_BAND_BLOCKED, "%s: the sight picture under the reticle stays open (%.0f%% blocked)" % [wid, footprint.y * 100.0])
	var ri := r_in * k.x
	var ro := r_out * k.x
	var swing := maxf(0.02, _disc_mean(backdrop, c, ri, ro) - _disc_mean(world, c, ri, ro))
	var sight_trans := (_disc_mean(glass, c, ri, ro) - _disc_mean(glass_open, c, ri, ro)) / swing
	# The reticle has to be readable on the aim point: subtract the frames with it drawn
	# and hidden, so "small" cannot quietly become "invisible".
	var mark_ink := 0.0
	var mark_lit := 0.0
	var mark_hid := 0.0
	if lit != null:
		mark_lit = _disc_mean(lit, c, 0.0, lens_half * 0.5 * k.x)
		mark_hid = _disc_mean(a, c, 0.0, lens_half * 0.5 * k.x)
		mark_ink = mark_lit - mark_hid
	# A mesh rect is only a guess at where the receiver is: a weapon whose visible parts
	# all straddle the aim point (the arc's barrel and coil do) leaves none clear of it,
	# and a geometry-only patch can land on sky, which would read as transparent metal.
	# When that happens, read the metal out of the frames instead: the marker-lit frame
	# with the weapon and the same frame without it differ by the weapon alone, so the
	# drop in luminance is exactly the solid body standing in front of the backdrop.
	if patch.size.x <= 2.0 or patch.size.y <= 2.0:
		patch = _gun_patch(backdrop, glass_open, k, c, ro * 2.0)
	var body_trans := -1.0
	if patch.size.x > 2.0 and patch.size.y > 2.0:
		var r := Rect2(patch.position * k, patch.size * k)
		body_trans = (_rect_mean(glass, r) - _rect_mean(glass_open, r)) / swing
	var sight_idle := _disc_mad(a, b, c, ri, ro)
	var wide := maxf(0.02, _disc_mean(backdrop, c, lens_half * 0.45 * k.x, lens_half * 0.85 * k.x) - _disc_mean(world, c, lens_half * 0.45 * k.x, lens_half * 0.85 * k.x))
	var wide_trans := (_disc_mean(glass, c, lens_half * 0.45 * k.x, lens_half * 0.85 * k.x) - _disc_mean(glass_open, c, lens_half * 0.45 * k.x, lens_half * 0.85 * k.x)) / wide
	print("SEE_THROUGH %s transmit=%.3f wide=%.3f body=%.3f idle=%.4f mark=%.4f lens_r=%.0fpx" % [
		wid, sight_trans, wide_trans, body_trans, sight_idle, mark_ink, lens_half * k.x
	])
	check(mark_ink > 0.0015, "%s: the reticle draws on the aim point (ink %.4f)" % [wid, mark_ink])

	check(sight_idle < 0.01, "%s: the comparison frames are frozen (idle %.4f)" % [wid, sight_idle])
	check(sight_trans > 0.70, "%s: the window passes the scene behind it (%.0f%% of the light)" % [wid, sight_trans * 100.0])
	# -1.0 is the "no patch found" sentinel. A measured patch sits near zero, and the sign
	# of the remaining 0.1% is frame noise: test that metal was found, then that it is
	# opaque, instead of reading the noise as a missing patch.
	check(body_trans > -1.0, "%s: an opaque control patch exists beside the sight" % wid)
	if body_trans > -1.0:
		check(body_trans < 0.20, "%s: the receiver blocks the same backdrop (%.0f%% transmitted)" % [wid, body_trans * 100.0])
		check(sight_trans > body_trans + 0.4, "%s: glass transmits far more than solid metal (%.2f vs %.2f)" % [wid, sight_trans, body_trans])


## The reticle marks inside the optic (dot and ticks), which must not be part of the
## glass measurement: they are meant to be bright and sit on the sampled pixels.
func _reticle_marks(pawn: Pawn) -> Array:
	var out: Array = []
	var optic := pawn.viewmodel.get_node_or_null("Gun/Optic") if pawn.viewmodel != null else null
	if optic == null:
		return out
	for child in optic.get_children():
		if child is MeshInstance3D and (child.name.begins_with("Dot") or child.name.begins_with("Reticle")):
			out.append(child)
	return out


## The biggest opaque mesh that does not sit on the aim point: the receiver, slide or
## handguard. Its pixels are the control that proves the frame comparison can see a
## change, so "the window barely changed" means glass rather than a broken measurement.
func _largest_opaque_rect(pawn: Pawn, avoid: Vector2) -> Rect2:
	var gun := pawn.viewmodel.get_node_or_null("Gun") if pawn.viewmodel != null else null
	if gun == null:
		return Rect2()
	var best := Rect2()
	var stack: Array[Node] = [gun]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var mat := mi.material_override as BaseMaterial3D
		if mat != null and mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		var r := _rect_of(pawn, [mi])
		if r.size.x <= 4.0 or r.size.y <= 4.0 or r.has_point(avoid):
			continue
		if r.size.x * r.size.y > best.size.x * best.size.y:
			best = r
	return best


## The block of screen where the weapon blocks the most backdrop light, found by
## comparing the marker-lit frame with and without the weapon: only the weapon differs
## between them, so a drop in luminance is solid body in front of the backdrop. Used when
## no mesh rect sits clear of the sight, and it cannot be fooled by a patch that happens
## to be sky. Returns screen-space coordinates, like _largest_opaque_rect.
func _gun_patch(lit_with: Image, lit_without: Image, k: Vector2, centre: Vector2, clear_r: float) -> Rect2:
	var blk := 32
	var best := 0.0
	var best_at := Vector2i(-1, -1)
	for by in range(0, lit_with.get_height() - blk, blk / 2):
		for bx in range(0, lit_with.get_width() - blk, blk / 2):
			# The whole block has to sit clear of the sight window: a block that clips the
			# glass would measure its rim as metal and pass for the wrong reason.
			var near := Vector2(clampf(centre.x, bx, bx + blk), clampf(centre.y, by, by + blk))
			if near.distance_to(centre) < clear_r:
				continue
			var total := 0.0
			var n := 0
			for y in range(by, by + blk, 4):
				for x in range(bx, bx + blk, 4):
					total += maxf(0.0, lit_without.get_pixel(x, y).get_luminance() - lit_with.get_pixel(x, y).get_luminance())
					n += 1
			var score := total / maxf(1.0, float(n))
			if score > best:
				best = score
				best_at = Vector2i(bx, by)
	if best_at.x < 0 or best < 0.02:
		return Rect2()
	return Rect2(Vector2(best_at) / k, Vector2(blk, blk) / k)


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()


## The weapon's own footprint under the aim point, read from two frames that differ only by
## the viewmodel: every pixel whose luminance changed is the gun. Returns the widest row of
## weapon pixels below the reticle and the share of the band under the reticle it blocks,
## both as shares of the frame.
func _weapon_below_reticle(shown: Image, hidden: Image, centre: Vector2, k: Vector2) -> Vector2:
	var size := Vector2(shown.get_width(), shown.get_height()) / k
	var half_w: float = 0.15 * size.x
	var band_h: float = 0.40 * size.y
	var x0 := int(maxf(0.0, centre.x - half_w * k.x))
	var x1 := int(minf(shown.get_width() - 1.0, centre.x + half_w * k.x))
	var y0 := int(clampf(centre.y - 2.0, 0.0, shown.get_height() - 1.0))
	var y1 := int(minf(shown.get_height() - 1.0, centre.y + band_h * k.y))
	var widest := 0.0
	var blocked := 0
	var total := 0
	# Every second pixel: the gun is tens of pixels wide, so a half-rate sample cannot
	# mistake its edge for its middle, and a full sweep costs more than the capture does.
	for y in range(y0, y1 + 1, 2):
		var row := 0
		for x in range(x0, x1 + 1, 2):
			total += 2
			if absf(shown.get_pixel(x, y).get_luminance() - hidden.get_pixel(x, y).get_luminance()) > 0.015:
				blocked += 2
				row += 1
		widest = maxf(widest, float(row) * 2.0 / (size.x * k.x))
	return Vector2(widest, float(blocked) / maxf(1.0, float(total)))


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


func _disc_mean(a: Image, centre: Vector2, r_in: float, r_out: float) -> float:
	var total := 0.0
	var count := 0
	for y in range(maxi(0, int(centre.y - r_out)), mini(a.get_height() - 1, int(centre.y + r_out)) + 1):
		for x in range(maxi(0, int(centre.x - r_out)), mini(a.get_width() - 1, int(centre.x + r_out)) + 1):
			var d := Vector2(x + 0.5, y + 0.5).distance_to(centre)
			if d < r_in or d > r_out:
				continue
			# Linear light: a ratio of encoded pixels is not a transmission, the display
			# curve compresses a uniform dimming into a much smaller encoded ratio.
			total += a.get_pixel(x, y).srgb_to_linear().get_luminance()
			count += 1
	return total / maxf(1.0, float(count))


func _rect_mean(a: Image, rect: Rect2) -> float:
	var total := 0.0
	var count := 0
	for y in range(maxi(0, int(rect.position.y)), mini(a.get_height() - 1, int(rect.end.y)) + 1):
		for x in range(maxi(0, int(rect.position.x)), mini(a.get_width() - 1, int(rect.end.x)) + 1):
			total += a.get_pixel(x, y).srgb_to_linear().get_luminance()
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


## Is the weapon lit, or a black silhouette? Measure its own pixels: hide the viewmodel
## for one pair of frames and keep the pixels the weapon changed as a mask. A bounding
## box around a long diagonal weapon is mostly floor, so a percentile over the box
## measures how much background the framing includes rather than the lighting.
func _check_lit(wid: String, pawn: Pawn, rect: Rect2) -> void:
	if pawn == null or pawn.viewmodel == null or rect.size.x < 8.0:
		return
	pawn.viewmodel.set_visible_weapon(false)
	await _frames(2)
	var bare := await _grab()
	pawn.viewmodel.set_visible_weapon(true)
	await _frames(2)
	var lit := await _grab()
	if bare == null or lit == null:
		failures.append("%s: could not grab the lit/unlit pair" % wid)
		return
	# The projection is in viewport pixels while the grabbed frames are the window size, so
	# scale the rectangle into image space before sampling it.
	var k := Vector2(lit.get_width(), lit.get_height()) / get_viewport().get_visible_rect().size
	var box := Rect2(rect.position * k, rect.size * k)
	var x0 := int(clampf(box.position.x, 0.0, lit.get_width() - 1.0))
	var x1 := int(clampf(box.position.x + box.size.x, 0.0, lit.get_width() - 1.0))
	var y0 := int(clampf(box.position.y, 0.0, lit.get_height() - 1.0))
	var y1 := int(clampf(box.position.y + box.size.y, 0.0, lit.get_height() - 1.0))
	var lums: Array[float] = []
	var blown := 0
	var hot := 0
	for y in range(y0, y1, 2):
		for x in range(x0, x1, 2):
			var before := bare.get_pixel(x, y).get_luminance()
			var after := lit.get_pixel(x, y).get_luminance()
			# Pixels the weapon brightened. Its cast shadow changes too, and counting
			# that would let the hole it makes on the floor stand in for the weapon.
			if after - before <= 0.02:
				continue
			lums.append(after)
			if after > 0.95:
				blown += 1
			if after > 0.3:
				hot += 1
	var sampled := lums.size()
	if sampled < 24:
		failures.append("%s: the weapon barely covers the frame (%d lit pixels)" % [wid, sampled])
		return
	lums.sort()
	# Of the weapon's own surface: how much of it reads as lit, and how bright its brightest
	# band is. No background share can drag either number down.
	var surface := lums[mini(lums.size() - 1, int(float(lums.size()) * 0.92))]
	var coverage := float(hot) / float(sampled)
	print("LIT %s surface_px=%d lit=%.3f brightest=%.3f blown=%d" % [wid, sampled, coverage, surface, blown])
	# Thresholds are shares of the weapon's own surface: it must read as a lit object
	# (a black silhouette scores zero on both) without a large face burnt to white.
	check(coverage > 0.15, "%s: the weapon's surface reads as lit (%.0f%% of its pixels above 0.30)" % [wid, coverage * 100.0])
	check(surface > 0.35, "%s: weapon surface is lit, not a dark shape (92nd pct luminance %.2f)" % [wid, surface])
	check(blown <= maxi(4, sampled / 20), "%s: no blown-out face (%.1f%% of its surface over 0.95)" % [wid, float(blown) / float(sampled) * 100.0])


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
