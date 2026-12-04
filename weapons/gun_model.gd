class_name GunModel
extends Node3D
## Hard-surface weapon built from primitives, shared by the first-person viewmodel
## and the third-person pawn model so both show the same silhouette.
##
## Build rules taken from hard-surface practice:
##  - primary forms first (receiver, handguard, stock), then secondary (rail, optic,
##    magwell), then tertiary (vents, screws, accent strips);
##  - every joint overlaps 5-15 mm so no seam line is visible;
##  - cylinder segments by on-screen size: 8 bolts, 12-16 barrels, 20-24 scopes;
##  - worn volumes are rounded (Kit.rounded_box) and small radii on the parts a hand
##    touches: a machined rifle is not an extrusion;
##  - sights are glass, not boxes. The optic carries a translucent lens and a
##    holographic dot on the bore sight line, because the HUD reticle is hidden while
##    aiming and the optic then *is* the aiming point;
##  - an attachment is a look, not a stat: its data names the shape the model mounts
##    (GunModel.LOOKS), so every option visibly changes the weapon;
##  - the bore line sits at BORE_Y and the origin is the grip, so poses rotate the
##    weapon around the hand rather than around its centre of mass.

const BORE_Y := 0.035
## Gap kept between the back of the magazine and the front of the pistol grip. Every
## magazine offset used to be a fraction of the receiver length, and a short receiver has
## no room for that: the pistol's magazine ended 38 mm inside its own grip, the SMG's and
## the Arc's ran into theirs, and the AR's just touched. The magazine and the magwell it
## sits in are pulled forward until this gap exists.
const MAG_GRIP_CLEARANCE := 0.022
## Weapon meshes render on the default layer plus bit 5, so a viewmodel-only light rig
## can be aimed at them (light_cull_mask) without spilling onto the map.
const RENDER_LAYER := 1 | (1 << 4)
## The model variant a mounted attachment can show, per slot. The attachment carries
## the look as data and Db rejects a look this table does not know, so a typo cannot
## silently fall back to the weapon's base shape.
const LOOKS := {
	"optic": ["irons", "reflex", "scope3", "scope4"],
	"muzzle": ["compensator", "suppressor", "brake"],
	"grip": ["angled", "vertical", "laser"],
	"mag": ["extended", "quick", "drum"],
	"barrel": ["long", "short", "heavy"],
}

var muzzle: Node3D
var optic: Node3D
var lower: Node3D
var rear: Node3D
## The optic's sight line in weapon-local space. The ADS pose is built from this, so
## the reticle and the sight cannot drift apart when the model changes.
var sight_local := Vector3(0, 0.075, 0)
var sight_height: float = 0.075
var overall_length: float = 0.9
var has_scope: bool = false

## Parts the reload choreography moves. Each node sits at its authored home and owns
## the meshes that travel with it, so a reload animates a part instead of the whole gun.
var magazine: Node3D
var mag_home := Vector3.ZERO
## Direction the magazine is pulled when it is ejected, in weapon-local space.
var mag_pull := Vector3.ZERO
## The magazine's accent strip. Its own material instance, so an energy reload can
## pulse that strip without lighting every accent on the weapon.
var mag_glow: StandardMaterial3D
## The parts a hand wraps: the pistol grip and, on the heavy guns, the vertical foregrip.
## Kept as references so the magazine can be measured against them rather than guessed at.
var grip: Node3D
var foregrip: Node3D
var charging: Node3D
var charging_home := Vector3.ZERO
var bolt: Node3D
var bolt_home := Vector3.ZERO
var pump: Node3D
var pump_home := Vector3.ZERO
var shell: Node3D
var shell_port := Vector3.ZERO

static var _materials: Dictionary = {}


static func material(kind: String) -> StandardMaterial3D:
	if _materials.has(kind):
		return _materials[kind]
	var m := StandardMaterial3D.new()
	match kind:
		"metal":
			# Anodised aluminium, not raw metal: the Foundry has no reflection probe, so a
			# fully metallic surface renders black and the weapon disappears at gameplay range.
			# Brightness sits a step above a flat-faced build because rounded edges spread the
			# key light over a gradient instead of one bright face, which measurably dims the
			# silhouette at gameplay range (see the luminance check in weapon_live_capture).
			m.albedo_color = Color(0.435, 0.45, 0.485)
			m.metallic = 0.0
			m.roughness = 0.42
			m.albedo_texture = Kit.noise_texture(13, 0.6, 0.22)
			m.uv1_scale = Vector3(2.5, 2.5, 1.0)
		"polymer":
			m.albedo_color = Color(0.19, 0.2, 0.22)
			m.metallic = 0.0
			m.roughness = 0.78
			m.albedo_texture = Kit.noise_texture(21, 0.9, 0.18)
			m.uv1_scale = Vector3(3.0, 3.0, 1.0)
		"steel":
			m.albedo_color = Color(0.5, 0.52, 0.56)
			m.metallic = 0.0
			m.roughness = 0.5
		"edge":
			# Bare machined edge: the bright line that holds the silhouette at gameplay range.
			m.albedo_color = Color(0.58, 0.6, 0.65)
			m.metallic = 0.0
			m.roughness = 0.5
		"rubber":
			m.albedo_color = Color(0.035, 0.035, 0.04)
			m.metallic = 0.0
			m.roughness = 0.95
		"hull":
			# Shotgun shell hull: the one saturated red on the weapon, so the fed
			# shell reads against the receiver at viewmodel distance.
			m.albedo_color = Color(0.30, 0.06, 0.05)
			m.metallic = 0.0
			m.roughness = 0.7
		_:
			m.albedo_color = Color(0.2, 0.2, 0.2)
	_materials[kind] = m
	return m


static func accent_material(color: Color, energy: float = 1.6) -> StandardMaterial3D:
	var key := "accent_%.3f_%.3f_%.3f_%.1f" % [color.r, color.g, color.b, energy]
	if _materials.has(key):
		return _materials[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	m.roughness = 0.35
	_materials[key] = m
	return m


## Builds a weapon from its resolved stats. `accent` is the class/weapon accent
## colour used for the small emissive details.
static func build(stats: ComputedStats, accent: Color = Color(0.2, 0.9, 1.0)) -> GunModel:
	var gun := GunModel.new()
	gun.name = "Gun"
	if stats == null:
		return gun

	var arch := stats.archetype
	var w: float = maxf(0.05, stats.body_scale.x)
	var h: float = maxf(0.08, stats.body_scale.y)
	var l: float = maxf(0.24, stats.body_scale.z)
	var barrel: float = maxf(0.12, stats.barrel_len)
	var pistol: bool = arch == "pistol"
	# A sidearm's barrel sits inside the slide. Exposing the authored 18 cm tube and a
	# muzzle brake behind it turned the pistol into a carbine silhouette.
	var exposed_barrel: float = 0.045 if pistol else barrel
	var shotgun: bool = arch == "shotgun"
	var lmg: bool = arch == "lmg"
	var sniper: bool = arch == "sniper"
	var energy: bool = arch == "energy"
	# What is mounted in each slot. The look is data from the attachment, so the model
	# is built from the same numbers every caller has; "" means nothing is mounted and
	# the weapon keeps the look it shipped with.
	var looks := stats.attachment_looks
	var optic_look := str(looks.get("optic", ""))
	var muzzle_look := str(looks.get("muzzle", ""))
	var grip_look := str(looks.get("grip", ""))
	var mag_look := str(looks.get("mag", ""))
	var barrel_look := str(looks.get("barrel", ""))
	# Barrel variant: a longer or shorter tube changes the silhouette and the reach of
	# the muzzle, and a heavy tube is thicker with a reinforcing sleeve. The length
	# feeds overall_length, so the viewmodel scale and the flash follow it too.
	var barrel_r: float = 0.014 if sniper else 0.011
	if barrel_look == "long":
		exposed_barrel += 0.09
		barrel_r *= 0.94
	elif barrel_look == "short":
		exposed_barrel = maxf(0.03, exposed_barrel - 0.07)
		barrel_r *= 1.22
	elif barrel_look == "heavy":
		barrel_r *= 1.35
	# Where the magazine hangs, in weapon space. Forward is -Z, so clearing the grip means
	# moving the magazine further negative. The rear of the magazine reaches a little past
	# its own depth because the segments are tilted and the witness panes stand proud.
	var mag_len: float = clampf(float(stats.mag_size) * 0.006, 0.07, 0.24)
	# A sidearm's magazine is slimmer front to back, which also keeps it inside the frame.
	var mag_depth: float = 0.13 if lmg else (w * 1.05 if pistol else w * 1.5)
	# A segmented magazine tilts and steps, so its rear reaches well past half its depth; a
	# box magazine is one rounded block.
	var mag_rear: float = mag_depth * 0.5 + (0.002 if lmg else 0.026)
	var grip_front: float = l * 0.12 - 0.046
	var mag_z: float = minf(-l * (0.1 if lmg else 0.16), grip_front - MAG_GRIP_CLEARANCE - mag_rear)

	gun.lower = Node3D.new()
	gun.lower.name = "Lower"
	gun.add_child(gun.lower)
	# Everything behind the shooter's eye line: furniture that would otherwise fill the
	# bottom of the screen while aiming, and that a shooter cannot see past the stock.
	gun.rear = Node3D.new()
	gun.rear.name = "Rear"
	gun.add_child(gun.rear)

	var metal := material("metal")
	var polymer := material("polymer")
	var steel := material("steel")
	# One resolved accent for everything that glows. The caller hands over black for
	# ballistic weapons (their emissive is opaque black and the callers treat any alpha
	# as "set"), so re-testing stats.emissive here drew the muzzle brake, the sight
	# bezel, the magazine strip and the coil sleeve in black: parts meant to glow, not
	# glowing at all. Keep a bright sight colour and only borrow the accent's hue.
	var accent_tint: Color = Color(0.8, 0.95, 1.0)
	if accent.r + accent.g + accent.b > 0.08:
		accent_tint = accent.lerp(Color(1, 1, 1), 0.45)
	# The glow parts keep the accent itself rather than the lifted reticle colour: a
	# near-white emissive ring at 1.1 blows out the frame at ADS.
	var glow_tint: Color = accent if accent.r + accent.g + accent.b > 0.08 else Color(0.2, 0.9, 1.0)
	var glow := accent_material(glow_tint, 1.1)
	# The scope's ocular ring is hardware, not a reticle: kept dim so the injected cross
	# stays the thing that marks the shot instead of a bright ring around it.
	var rim_glow := accent_material(glow_tint, 0.35)
	# One glass for the whole weapon (sight lenses, mag window, energy sleeve) and one
	# additive light for the reticle dot, both from the shared kit.
	# Sight glass stays neutral on purpose. Tinting it with the weapon's emissive colour
	# turned the Arc's lens into a bright disc the map could not be seen through; the
	# accent belongs on the reticle dot, not on the window.
	# Unshaded: the sight lens must stay a thin film under the weapon light rig, or the
	# key light turns it into a bright disc the map cannot be seen through.
	var glass := Kit.glass_material(Kit.PALETTE["sight_glass"], 0.14, 0.0, 0, true)
	# The lens itself is unshaded and thinner than the body glass: lit at the rig's
	# intensity an 18% pane composited into a blue disc the map could not be seen through.
	var lens_glass := Kit.glass_material(Kit.PALETTE["sight_glass"], 0.08, 0.04, 0, true)
	var holo := Kit.holo_material(accent_tint, 1.4)
	var ink := Kit.reticle_material(accent_tint, 1.0)

	# --- primary forms -----------------------------------------------------
	# Lower receiver: the grip frame. Slightly narrower than the upper so the
	# upper reads as the dominant mass.
	_rounded(gun, Vector3(w * 0.94, h * 0.62, l * 0.55), Vector3(0, -h * 0.12, l * 0.02), polymer, 0.014, 4)
	# Upper receiver, the load-bearing silhouette. Its corner radius is the difference
	# between "extruded slab" and "milled body" at gameplay range.
	_rounded(gun, Vector3(w, h * 0.78, l), Vector3(0, h * 0.18, 0), metal, 0.016, 4)
	# Magwell and the upper/lower parting line: two cheap details that stop the
	# receiver reading as one extruded slab.
	_rounded(gun, Vector3(w * 1.04, h * 0.52, l * 0.2), Vector3(0, -h * 0.34, mag_z), polymer, 0.012, 4)
	_box(gun, Vector3(w * 1.03, 0.004, l * 0.86), Vector3(0, -h * 0.02, -l * 0.02), material("rubber"))
	# Chamfered top: a narrower cap reads as a bevel without a bevel modifier, and the
	# brighter edge material draws the eye along the receiver.
	_rounded(gun, Vector3(w * 0.82, h * 0.1, l * 0.96), Vector3(0, h * 0.58, 0), material("edge"), 0.005, 4)
	if not pistol:
		# Vented handguard: a top spine, a bottom rail and four pillars, so the slots
		# are real negative space instead of dark decals on a solid block.
		var hg_len: float = l * (0.62 if shotgun else 0.72)
		var hg_z: float = -l * 0.55 - hg_len * 0.42
		_rounded(gun, Vector3(w * 0.9, h * 0.24, hg_len), Vector3(0, h * 0.42, hg_z), polymer, 0.012, 4)
		_rounded(gun, Vector3(w * 0.84, h * 0.2, hg_len), Vector3(0, -h * 0.2, hg_z), polymer, 0.01, 4)
		for i in 4:
			var pz: float = hg_z + hg_len * 0.4 - i * hg_len * 0.27
			for side in [-1.0, 1.0]:
				_box(gun, Vector3(w * 0.1, h * 0.52, hg_len * 0.1), Vector3(side * w * 0.4, h * 0.11, pz), polymer)
		# Accent inserts on the pillars: enough to read the class colour at a glance.
		for side in [-1.0, 1.0]:
			_box(gun, Vector3(0.003, h * 0.1, hg_len * 0.3), Vector3(side * w * 0.45, h * 0.1, hg_z), glow)

	# Grip: the heavy guns keep a foregrip with nothing mounted, and every grip
	# variant changes its shape. Pistols get a short under-barrel module so a grip
	# option still visibly changes a sidearm.
	if arch == "ar" or arch == "lmg" or grip_look != "":
		var fg := _box(gun.lower, Vector3(0.03, 0.09, 0.036), Vector3(0, -h * 0.34, -l * (0.75 if pistol else 0.95)), polymer)
		fg.name = "Foregrip"
		match grip_look:
			"angled":
				# Forward-raked: the angle is what reads as an angled grip.
				fg.rotation.x = -0.32
			"vertical", "laser":
				fg.rotation.x = 0.0
			_:
				fg.rotation.x = -0.14
		if grip_look == "laser":
			# The laser is the vertical grip plus a side module with a lit lens.
			var module := _box(fg, Vector3(0.014, 0.02, 0.03), Vector3(0.022, 0, 0), polymer)
			module.name = "LaserModule"
			var lens := _box(fg, Vector3(0.002, 0.008, 0.012), Vector3(0.0305, 0, -0.012), glow)
			lens.name = "LaserLens"
		gun.foregrip = fg

	# --- barrel and muzzle --------------------------------------------------
	# Stepped barrel root: a heavier chamber section before the thin tube, which is what
	# makes a barrel read as machined rather than as a rod stuck into a box.
	_box(gun, Vector3(w * 0.56, h * 0.5, 0.11), Vector3(0, BORE_Y, -l * 0.58), metal)
	var tube := _cyl(gun, barrel_r, exposed_barrel, Vector3(0, BORE_Y, -l * 0.62 - exposed_barrel * 0.5), steel, 14)
	tube.name = "BarrelTube"
	if barrel_look == "heavy":
		# A sleeve over the front of the heavier tube: the part that makes a bull barrel
		# read as reinforced stock rather than as a fat pipe.
		_cyl(gun, barrel_r * 1.18, exposed_barrel * 0.42, Vector3(0, BORE_Y, -l * 0.62 - exposed_barrel * 0.79), metal, 14)
	if shotgun:
		# Magazine tube under the barrel plus the pump around it.
		_cyl(gun, 0.014, barrel * 0.82, Vector3(0, BORE_Y - h * 0.42, -l * 0.62 - barrel * 0.45), metal, 12)
		var pump := Node3D.new()
		pump.name = "Pump"
		pump.position = Vector3(0, BORE_Y - h * 0.34, -l * 0.62 - barrel * 0.42)
		gun.add_child(pump)
		gun.pump = pump
		gun.pump_home = pump.position
		_box(pump, Vector3(w * 0.8, h * 0.5, 0.16), Vector3.ZERO, polymer)
		# A single shell for the tube feed: brass base, red hull, hidden until a reload
		# brings one up into the port. This weapon has no detachable box magazine.
		gun.shell_port = Vector3(0, -h * 0.42, -l * 0.24)
		gun.shell = Node3D.new()
		gun.shell.name = "Shell"
		gun.shell.position = gun.shell_port
		gun.shell.visible = false
		gun.add_child(gun.shell)
		_cyl(gun.shell, 0.0085, 0.018, Vector3(0, 0, 0.003), material("hull"), 12)
		_cyl(gun.shell, 0.0095, 0.008, Vector3(0, 0, -0.010), material("edge"), 12)

	# Muzzle device: a rounded brake — a ring at the face, a collar behind it and ports.
	# A sidearm ends at the slide crown; a brake there would add rifle length to a pistol.
	# The device sits on its own node so its reach can be measured and the flash can be
	# placed at whatever tip the mounted option has.
	var muzzle_z: float = -l * 0.62 - exposed_barrel
	var device := Node3D.new()
	device.name = "MuzzleDevice"
	device.position = Vector3(0, BORE_Y, muzzle_z)
	gun.add_child(device)
	var device_tip := -0.06
	if pistol and muzzle_look == "":
		# The slide crown, unchanged for a bare sidearm.
		_cyl(device, 0.0125, 0.016, Vector3(0, 0, -0.007), steel, 14)
		device_tip = -0.015
	elif muzzle_look == "suppressor":
		# A can half over the barrel, so it reaches 8 cm past the muzzle: the length is
		# added to the weapon, and the flash marks the shot in front of the can.
		_cyl(device, 0.026, 0.16, Vector3.ZERO, metal, 16)
		for side in [-1.0, 1.0]:
			_box(device, Vector3(0.004, 0.014, 0.06), Vector3(side * 0.026, 0, 0.02), material("rubber"))
		_bezel(device, 0.0265, 0.005, Vector3(0, 0, 0.078), steel, 18)
		_bezel(device, 0.0265, 0.004, Vector3(0, 0, -0.078), rim_glow, 18)
		device_tip = -0.08
	elif muzzle_look == "compensator":
		# Top ports, not side vents: the compensator reads by its slots on the spine.
		_cyl(device, 0.017, 0.044, Vector3(0, 0, -0.022), metal, 14)
		for i in 3:
			_box(device, Vector3(0.012, 0.006, 0.008), Vector3(0, 0.016, -0.012 - i * 0.012), material("rubber"))
		_bezel(device, 0.021, 0.004, Vector3(0, 0, -0.046), metal, 18)
		_cyl(device, 0.0185, 0.008, Vector3(0, 0, -0.052), glow, 14)
		device_tip = -0.056
	elif muzzle_look == "brake":
		# Explicit side ports on a longer body: the brake reads by its vents.
		_cyl(device, 0.018, 0.06, Vector3(0, 0, -0.03), metal, 14)
		_bezel(device, 0.024, 0.0045, Vector3(0, 0, -0.06), metal, 18)
		for side in [-1.0, 1.0]:
			_box(device, Vector3(0.01, 0.012, 0.024), Vector3(side * 0.017, 0, -0.036), material("rubber"))
		_cyl(device, 0.0205, 0.008, Vector3(0, 0, -0.066), glow, 14)
		device_tip = -0.07
	else:
		# The generic brake, also the base look of an armed weapon with nothing there.
		_cyl(device, 0.018, 0.05, Vector3(0, 0, -0.025), metal, 14)
		_bezel(device, 0.0225, 0.0045, Vector3(0, 0, -0.05), metal, 18)
		for side in [-1.0, 1.0]:
			_box(device, Vector3(0.008, 0.01, 0.02), Vector3(side * 0.016, 0, -0.03), material("rubber"))
		_cyl(device, 0.0195, 0.008, Vector3(0, 0, -0.056), glow, 14)

	# --- sights and optic ---------------------------------------------------
	var rail_y: float = h * 0.63
	# Rounded rail spine: a bevelled strip reads as machined stock, not a flat plate.
	_rounded(gun, Vector3(w * 0.5, 0.014, l * 0.9), Vector3(0, rail_y + 0.007, 0), material("edge"), 0.006, 4)
	for i in 5:
		_rounded(gun, Vector3(w * 0.54, 0.005, 0.009), Vector3(0, rail_y + 0.016, l * 0.34 - i * l * 0.17), material("rubber"), 0.002, 3)

	var o := Node3D.new()
	o.name = "Optic"
	# Seat the optic on the rail: its parts are laid out relative to this, and the ADS
	# pose below uses the same height.
	o.position = Vector3(0, rail_y, 0)
	gun.add_child(o)
	# Optic look: irons sit low with a bead on the sight line, the reflex hood keeps
	# today's window, and the tubes are the same open scope at 3x and 4x. A weapon with
	# no optic mounted keeps the zoom-driven fallback it always had.
	var optic_kind := optic_look
	if optic_kind == "":
		optic_kind = "scope" if stats.zoom > 1.7 else "reflex"
	if optic_kind == "irons":
		# Iron sights: a low rear notch and a front post whose bead sits exactly on the
		# sight line. The HUD reticle is hidden while aiming, so the bead is the aiming
		# point; at 26 mm above the rail it is low enough to read as irons.
		_box(o, Vector3(0.044, 0.008, 0.016), Vector3(0, 0.004, 0.06), metal)
		for side in [-1.0, 1.0]:
			_box(o, Vector3(0.012, 0.02, 0.014), Vector3(side * 0.014, 0.01, 0.06), metal)
		_box(o, Vector3(0.02, 0.008, 0.02), Vector3(0, 0.004, -l * 0.34), metal)
		_box(o, Vector3(0.006, 0.026, 0.01), Vector3(0, 0.013, -l * 0.34), metal)
		var bead := _dot(o, Vector3(0, 0.026, -l * 0.34), accent_material(glow_tint, 1.5), 0.0032)
		bead.name = "Bead"
		gun.sight_height = rail_y + 0.026
	elif optic_kind == "scope" or optic_kind == "scope3" or optic_kind == "scope4":
		gun.has_scope = true
		# The 4x gets the longer tube and the larger ocular; the 3x and the marksman's
		# 2.5x share the smaller one.
		var big: bool = optic_kind == "scope4"
		var tube_len: float = 0.1 + (stats.zoom - 1.5) * 0.04
		# A marksman's eye is ~50 px across at 2.5x, and the window used to spend most of
		# that on tube wall and on a glow ring drawn across the middle of the glass, which
		# left a thumb-sized hole to find a target through. The wall is now 3 mm on a 50 mm
		# ocular and the ring sits on the ocular's own rim, so the window is glass edge to
		# edge and the reticle is what marks the aim point inside it.
		var glass_r: float = 0.0255 if big else 0.0245
		var tube_r: float = glass_r + 0.003
		var axis: float = tube_r + 0.017
		# Open tube plus a dark liner. The old capped cylinder put a metal disc on the
		# sight line; looking down an open, double-sided tube shows the target through it.
		_cyl(o, tube_r, tube_len, Vector3(0, axis, 0), _shell(metal), 24, Vector3(PI * 0.5, 0, 0), false)
		_cyl(o, glass_r, tube_len * 0.96, Vector3(0, axis, 0), _shell(material("rubber")), 20, Vector3(PI * 0.5, 0, 0), false)
		# Rounded bezels at both ends and rings that clamp the tube to the rail.
		for z in [-tube_len * 0.5, tube_len * 0.5]:
			_bezel(o, tube_r + 0.0012, 0.0035, Vector3(0, axis, z), metal, 24)
		for z in [-tube_len * 0.3, tube_len * 0.3]:
			_rounded(o, Vector3(tube_r * 2.1, 0.02, 0.014), Vector3(0, axis - tube_r + 0.003, z), metal, 0.007, 4)
		# Glass front and rear, and a holographic reticle on the optical axis.
		_lens(o, glass_r - 0.001, Vector3(0, axis, -tube_len * 0.5 + 0.001), lens_glass, 28)
		_lens(o, glass_r - 0.001, Vector3(0, axis, tube_len * 0.5 - 0.001), lens_glass, 28)
		# The ocular's rim, outside the glass rather than over it, and the reticle scaled to
		# the glass it sits in: ticks and a dot stay a fixed share of the window at any zoom.
		_bezel(o, tube_r + 0.0011, 0.0012, Vector3(0, axis, tube_len * 0.5 + 0.0002), rim_glow, 24)
		_reticle(o, Vector3(0, axis, tube_len * 0.5 - 0.0005), ink, holo, (glass_r - 0.001) * 0.62)
		gun.sight_height = rail_y + axis
	else:
		# Reflex sight: rounded posts, a torus hood and a translucent lens with a
		# holographic dot. The window is the sight picture, so the receiver below it
		# never covers the aim point. A mounted holo sits on a small riser, so it reads
		# as a different sight from the low-profile hood the bare weapon ships with.
		var mounted_reflex: bool = optic_look == "reflex"
		var base_top: float = 0.020 if mounted_reflex else 0.018
		var hood_r: float = 0.022 if mounted_reflex else 0.018
		var axis: float = base_top + hood_r
		_rounded(o, Vector3(0.046, 0.012, 0.052), Vector3(0, base_top - 0.006, 0), metal, 0.005, 4)
		for side in [-1.0, 1.0]:
			_cyl(o, 0.0042, 0.02, Vector3(side * 0.0152, base_top + 0.008, 0), metal, 10, Vector3.ZERO)
		_bezel(o, hood_r, 0.0042, Vector3(0, axis, 0), metal, 24)
		_lens(o, hood_r * 0.76, Vector3(0, axis, 0.0015), lens_glass, 24)
		_reticle(o, Vector3(0, axis, 0.002), ink, holo, hood_r * 0.76 * 0.62)
		gun.sight_height = rail_y + axis
	gun.optic = o
	gun.sight_local = Vector3(0, gun.sight_height, 0)

	# --- magazine -----------------------------------------------------------
	# One node seated at the magwell mouth: a reload can pull it out, drop it and seat a
	# fresh one without touching the receiver's geometry. Its children keep the exact
	# offsets the loose boxes used, so the resting model is unchanged.
	if not shotgun:
		var mag := Node3D.new()
		mag.name = "Magazine"
		mag.position = Vector3(0, -h * 0.34, mag_z)
		gun.lower.add_child(mag)
		gun.magazine = mag
		gun.mag_home = mag.position
		gun.mag_pull = Vector3(0, -0.5, -0.06)
		# Magazine variant: every shape still hangs from the same mouth, is pulled out
		# and dropped by the reload, and clears the pistol grip.
		if mag_look == "drum" or (lmg and mag_look == ""):
			# Box magazine slung under the receiver, rounded like a stamped drum.
			mag.position = Vector3(0, -h * (0.55 if lmg else 0.42), mag_z)
			gun.mag_home = mag.position
			gun.mag_pull = Vector3(0, -0.42, 0.05)
			_rounded(mag, Vector3(w * 1.25, 0.11, 0.13), Vector3.ZERO, polymer, 0.02, 5)
			gun.mag_glow = _glow_strip(mag, Vector3(w * 1.28, 0.008, 0.132), Vector3(0, -0.058, 0), glow)
		elif mag_look == "quick":
			# One short block: the fastest reload should also look the shortest.
			_rounded(mag, Vector3(w * 0.66, mag_len, w * 1.5), Vector3(0, -mag_len * 0.5, 0), polymer, 0.008, 4)
			gun.mag_glow = _glow_strip(mag, Vector3(w * 0.68, 0.008, w * 1.55), Vector3(0, -mag_len - 0.005, 0), glow)
			for side in [-1.0, 1.0]:
				var pane := _box(mag, Vector3(0.002, mag_len * 0.5, w * 0.62),
					Vector3(side * w * 0.335, -mag_len * 0.5, 0.005), glass)
				pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				pane.name = "MagWindow"
		else:
			var seg := 4 if mag_look == "extended" else 3
			var seg_h: float = mag_len / float(seg)
			for i in seg:
				var t: float = float(i) / float(seg - 1)
				var seg_box := _rounded(mag, Vector3(w * 0.62, seg_h * 1.25, w * 1.5),
					Vector3(0, -seg_h * (0.5 + i), t * 0.012 + i * 0.004), polymer, 0.007, 4)
				seg_box.rotation.x = -0.16 * t
			gun.mag_glow = _glow_strip(mag, Vector3(w * 0.64, 0.008, w * 1.55), Vector3(0, -mag_len - 0.01, 0), glow)
			# Translucent witness window over a glowing follower: the magazine reads as
			# loaded without a texture, and the strip is too small to hole the silhouette.
			# They ride with the magazine so the window stays on the part it describes.
			for side in [-1.0, 1.0]:
				var pane := _box(mag, Vector3(0.002, mag_len * 0.55, w * 0.62),
					Vector3(side * w * 0.32, -mag_len * 0.5, 0.005), glass)
				pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				pane.name = "MagWindow"
				var follower := _box(mag, Vector3(0.001, 0.012, w * 0.5),
					Vector3(side * w * 0.315, -mag_len * 0.5, 0.005), glow)
				follower.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# --- grip, trigger guard, controls -------------------------------------
	var grip := _rounded(gun.lower, Vector3(0.044, 0.135, 0.062), Vector3(0, -h * 0.62, l * 0.12), polymer, 0.014, 5)
	grip.rotation.x = 0.24
	gun.grip = grip
	# Trigger guard: three thin bars in a U.
	_box(gun.lower, Vector3(0.008, 0.006, 0.07), Vector3(0, -h * 0.46, l * 0.02), metal)
	_box(gun.lower, Vector3(0.008, 0.03, 0.006), Vector3(0, -h * 0.47, -l * 0.02), metal)
	_box(gun.lower, Vector3(0.008, 0.026, 0.006), Vector3(0, -h * 0.46, l * 0.05), metal)
	var trigger := _box(gun.lower, Vector3(0.006, 0.022, 0.008), Vector3(0, -h * 0.44, l * 0.015), steel)
	trigger.rotation.x = 0.2
	# Charging handle (its own node where a reload cycles it) and ejection port.
	if arch == "ar" or arch == "dmr" or arch == "lmg":
		var handle := Node3D.new()
		handle.name = "Charging"
		handle.position = Vector3(0, h * 0.42, l * 0.38)
		gun.add_child(handle)
		gun.charging = handle
		gun.charging_home = handle.position
		_box(handle, Vector3(w * 0.5, 0.014, 0.03), Vector3.ZERO, steel)
	else:
		_box(gun, Vector3(w * 0.5, 0.014, 0.03), Vector3(0, h * 0.42, l * 0.38), steel)
	_box(gun, Vector3(0.004, h * 0.3, l * 0.22), Vector3(w * 0.5, h * 0.2, -l * 0.05), material("rubber"))
	# Screws: quarter of the geometry that sells "manufactured".
	for z in [l * 0.3, -l * 0.18]:
		for side in [-1.0, 1.0]:
			_cyl(gun, 0.005, 0.006, Vector3(side * (w * 0.5 - 0.002), -h * 0.1, z), steel, 8, Vector3(0, 0, PI * 0.5))

	# --- stock --------------------------------------------------------------
	if not pistol:
		var stock_len: float = l * (0.5 if shotgun else 0.44)
		var s0: float = l * 0.5
		_cyl(gun.rear, 0.018, stock_len * 0.55, Vector3(0, h * 0.1, s0 + stock_len * 0.2), metal, 12, Vector3(PI * 0.5, 0, 0))
		# Skeleton stock: upper strut, lower strut, butt plate. The gap is the read, so
		# the silhouette is not a solid rectangle behind the receiver.
		_rounded(gun.rear, Vector3(w * 0.6, h * 0.34, stock_len * 0.92), Vector3(0, h * 0.26, s0 + stock_len * 0.5), polymer, 0.018, 5)
		_rounded(gun.rear, Vector3(w * 0.5, h * 0.22, stock_len * 0.62), Vector3(0, -h * 0.3, s0 + stock_len * 0.34), polymer, 0.016, 4)
		_rounded(gun.rear, Vector3(w * 0.66, h * 1.05, 0.02), Vector3(0, 0, s0 + stock_len * 0.98), polymer, 0.009, 5)
		_rounded(gun.rear, Vector3(w * 0.68, h * 0.9, 0.014), Vector3(0, 0, s0 + stock_len * 1.02), material("rubber"), 0.006, 4)
		# Rounded cheek rest: the one part of a stock a shoulder actually feels.
		_rounded(gun.rear, Vector3(w * 0.62, 0.022, stock_len * 0.7), Vector3(0, h * 0.46, s0 + stock_len * 0.5), material("rubber"), 0.01, 5)
	else:
		# Pistol: slide serrations and a hammer.
		for i in 4:
			_box(gun, Vector3(w * 1.02, 0.004, 0.006), Vector3(0, h * 0.4, l * 0.34 - i * 0.016), material("rubber"))
		_box(gun, Vector3(0.014, 0.018, 0.02), Vector3(0, h * 0.3, l * 0.52), steel)

	# --- archetype extras ---------------------------------------------------
	if sniper:
		# Bolt handle on its own node: the reload lifts and cycles it.
		var bolt := Node3D.new()
		bolt.name = "Bolt"
		bolt.position = Vector3(w * 0.62, h * 0.25, l * 0.12)
		gun.add_child(bolt)
		gun.bolt = bolt
		gun.bolt_home = bolt.position
		_cyl(bolt, 0.007, 0.05, Vector3.ZERO, steel, 8, Vector3(0, 0, PI * 0.5))
		var ball := _cyl(bolt, 0.012, 0.012, Vector3(0.026, 0, 0), steel, 10, Vector3(0, 0, PI * 0.5))
		ball.rotation = Vector3(PI * 0.5, 0, 0)
	if lmg:
		# Bipod legs, folded back under the handguard.
		for side in [-1.0, 1.0]:
			var leg := _cyl(gun, 0.006, 0.2, Vector3(side * 0.03, -h * 0.35, -l * 0.62), steel, 8)
			leg.rotation = Vector3(0.35, 0, side * 0.32)
	if energy:
		# Exposed coils along the barrel: the weapon's read at distance.
		for i in 4:
			var coil := _cyl(gun, 0.019, 0.012, Vector3(0, BORE_Y, -l * 0.7 - barrel * (0.18 + i * 0.2)), glow, 16, Vector3(PI * 0.5, 0, 0))
			coil.name = "Coil%d" % i
		# Rounded upper shroud instead of a smooth handguard.
		_rounded(gun, Vector3(w * 1.1, h * 0.2, l * 0.5), Vector3(0, h * 0.62, -l * 0.35), metal, 0.026, 5)
		# Translucent sleeve over the coil stack: the energy weapon's read, seen through
		# glass rather than painted on.
		var sleeve := _cyl(gun, 0.028, barrel * 0.62, Vector3(0, BORE_Y, -l * 0.7 - barrel * 0.45), glass, 18, Vector3(PI * 0.5, 0, 0), false)
		sleeve.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sleeve.name = "CoilSleeve"

	# The suppressor reaches past the muzzle, so it lengthens the weapon (and with it the
	# viewmodel scale and the flash); the brake sits inside the barrel's own reach.
	gun.overall_length = l + exposed_barrel + (0.08 if muzzle_look == "suppressor" else 0.0)
	gun.muzzle = Node3D.new()
	gun.muzzle.name = "Muzzle"
	gun.muzzle.position = Vector3(0, BORE_Y, muzzle_z + device_tip - 0.01)
	gun.add_child(gun.muzzle)
	return gun


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := Kit.make_box(size, mat)
	mi.layers = RENDER_LAYER
	mi.position = pos
	parent.add_child(mi)
	return mi


## A box with rounded edges. Radius is in metres, so a grip (0.014) is soft to hold and
## a receiver chamfer (0.004) is a machined edge, from the same helper.
static func _rounded(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, radius: float, segments: int = 4) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = Kit.rounded_box(size, radius, segments)
	mi.material_override = mat
	mi.layers = RENDER_LAYER
	mi.position = pos
	parent.add_child(mi)
	return mi


## A ring, used for sight hoods, bead rings and muzzle brakes.
static func _bezel(parent: Node3D, radius: float, tube: float, pos: Vector3, mat: Material, segments: int = 20) -> MeshInstance3D:
	var mi := Kit.make_bezel(radius, tube, mat, segments)
	mi.layers = RENDER_LAYER
	mi.position = pos
	mi.rotation = Vector3(PI * 0.5, 0, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


## A thin glass disc facing the shooter. Named so the lens can be found and measured.
static func _lens(parent: Node3D, radius: float, pos: Vector3, mat: Material, segments: int = 24) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = 0.0016
	# One cap only: a transparent material does not write depth, so the far cap would
	# blend through the near one and two 8% layers read as a solid 16% pane.
	cm.cap_bottom = false
	cm.radial_segments = segments
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	mi.layers = RENDER_LAYER
	mi.position = pos
	mi.rotation = Vector3(PI * 0.5, 0, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.name = "Lens"
	parent.add_child(mi)
	return mi


## One hairline bar of a reticle, in the sight's plane.
static func _tick(parent: Node3D, size: Vector2, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = size
	mi.mesh = q
	mi.material_override = mat
	mi.layers = RENDER_LAYER
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.name = "Reticle"
	# Readable unique names (Reticle2, Reticle3...): the default uniquifier produces
	# @Reticle@2, which no name-prefix lookup can find.
	parent.add_child(mi, true)
	return mi


## A small reticle: four hairline ticks with a clear gap around the aim point, and a fine
## dot on it. Everything is a fraction of the window, so it marks where the shot goes at
## any zoom without covering the target the player is shooting at.
static func _reticle(parent: Node3D, pos: Vector3, ink: Material, dot_mat: Material, span: float) -> void:
	var t: float = maxf(0.0006, span * 0.20)
	var gap: float = span * 0.34
	var bar: float = span - gap
	var mid: float = gap + bar * 0.5
	_tick(parent, Vector2(bar, t), pos + Vector3(mid, 0, 0), ink)
	_tick(parent, Vector2(bar, t), pos + Vector3(-mid, 0, 0), ink)
	_tick(parent, Vector2(t, bar), pos + Vector3(0, mid, 0), ink)
	_tick(parent, Vector2(t, bar), pos + Vector3(0, -mid, 0), ink)
	# Roughly a sixth of the window: enough to place a shot, small enough that a distant
	# target still shows around it at 4x.
	_dot(parent, pos + Vector3(0, 0, 0.0002), dot_mat, t * 2.4)


## The holographic aiming dot: a billboard-free additive quad on the sight line.
static func _dot(parent: Node3D, pos: Vector3, mat: Material, size: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	mi.mesh = q
	mi.material_override = mat
	mi.layers = RENDER_LAYER
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.name = "Dot"
	parent.add_child(mi, true)
	return mi


static var _shell_mats: Dictionary = {}


## Open-ended, double-sided copy of a kit material. A scope body is a tube the player
## looks through; a single-sided one would vanish from the inside and a capped one
## would put a metal disc on the sight line.
static func _shell(mat: StandardMaterial3D) -> StandardMaterial3D:
	var key := str(mat.get_instance_id())
	if _shell_mats.has(key):
		return _shell_mats[key]
	var m: StandardMaterial3D = mat.duplicate()
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shell_mats[key] = m
	return m


## A magazine's accent strip with a private material instance, so one weapon can pulse
## its strip during a reload without touching the shared accent material everywhere else.
static func _glow_strip(parent: Node3D, size: Vector3, pos: Vector3, mat: StandardMaterial3D) -> StandardMaterial3D:
	var own := mat.duplicate() as StandardMaterial3D
	var mi := MeshInstance3D.new()
	mi.mesh = Kit.rounded_box(size, 0.004, 3)
	mi.material_override = own
	mi.layers = RENDER_LAYER
	mi.position = pos
	parent.add_child(mi)
	return own


static func _cyl(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material, segments: int = 12, rot: Vector3 = Vector3(PI * 0.5, 0, 0), caps: bool = true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = segments
	cm.rings = 1
	cm.cap_top = caps
	cm.cap_bottom = caps
	mi.mesh = cm
	mi.material_override = mat
	mi.layers = RENDER_LAYER
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi
