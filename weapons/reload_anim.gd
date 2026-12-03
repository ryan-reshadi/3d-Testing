class_name ReloadAnim
extends RefCounted
## Per-weapon reload choreography as pure maths: keyframes in normalised reload time
## produce offsets that the viewmodel adds on top of its hip/ADS pose.
##
## Nothing here touches a node, so every shape is checked headlessly
## (tests/run_tests.gd) and photographed live (tests/weapon_live_capture.gd --part=reload).
##
## Conventions, all in weapon-local space: -Z is the muzzle, +Y up, +X the shooter's
## right. A negative roll (gun_rot.z) cants the receiver's top to the left, which swings
## the magwell towards screen centre where the off-screen hand would work.
##
## Every track starts at t=0 and ends at t=1 with a key, so the pose is exactly at rest
## when the reload timer expires and the ammo is granted: no pop, no drift.

## Shell feed window for the shotgun, as fractions of the reload.
const SHELL_START := 0.30
const SHELL_SPAN := 0.52
const MAX_SHELLS := 12

const FLAT_VEC := [[0.0, Vector3.ZERO], [1.0, Vector3.ZERO]]
const ONE_TRACK := [[0.0, 1.0], [1.0, 1.0]]
const ALWAYS_VISIBLE := [[0.0, true], [1.0, true]]

static var _styles: Dictionary = {}
static var _rest: Dictionary = {}


## A pose dictionary at rest: every channel zero, magazine seated and visible.
static func rest_pose() -> Dictionary:
	return {
		"gun_pos": Vector3.ZERO,
		"gun_rot": Vector3.ZERO,
		"mag_pos": Vector3.ZERO,
		"mag_rot": Vector3.ZERO,
		"mag_scale": 1.0,
		"mag_visible": true,
		"part_pos": Vector3.ZERO,
		"part_rot": Vector3.ZERO,
		"glow": 1.0,
		"shell_visible": false,
		"shell_pos": Vector3.ZERO,
		"shell_rot": Vector3.ZERO,
		"shell_beat": -1,
	}


## Fills `out` with the rest pose without allocating, for the frames between reloads.
static func rest(out: Dictionary) -> void:
	if _rest.is_empty():
		_rest = rest_pose()
	for key in _rest:
		out[key] = _rest[key]


## Samples the weapon's reload at `t` (0..1 clamps). `rounds` is how many rounds actually
## go in, which only the shotgun uses: one shell beat per round.
static func sample(archetype: String, t: float, rounds: int, out: Dictionary) -> void:
	var tt := clampf(t, 0.0, 1.0)
	var d: Dictionary = _style(archetype)
	out["gun_pos"] = _vec(tt, d.get("gun_pos", FLAT_VEC))
	out["gun_rot"] = _vec(tt, d.get("gun_rot", FLAT_VEC))
	out["mag_pos"] = _vec(tt, d.get("mag_pos", FLAT_VEC))
	out["mag_rot"] = _vec(tt, d.get("mag_rot", FLAT_VEC))
	out["mag_scale"] = _scalar(tt, d.get("mag_scale", ONE_TRACK))
	out["mag_visible"] = _flag(tt, d.get("mag_visible", ALWAYS_VISIBLE))
	out["part_pos"] = _vec(tt, d.get("part_pos", FLAT_VEC))
	out["part_rot"] = _vec(tt, d.get("part_rot", FLAT_VEC))
	out["glow"] = _scalar(tt, d.get("glow", ONE_TRACK))
	out["shell_visible"] = false
	out["shell_pos"] = Vector3.ZERO
	out["shell_rot"] = Vector3.ZERO
	out["shell_beat"] = -1
	if archetype == "shotgun":
		_shell(tt, rounds, out)


## One shell per beat: it rises into the port from below the frame, then is gone as the
## beat ends. The beat index is exposed so the feed count can be asserted headlessly.
static func _shell(t: float, rounds: int, out: Dictionary) -> void:
	var n := clampi(rounds, 1, MAX_SHELLS)
	var local := (t - SHELL_START) / (SHELL_SPAN / float(n))
	if local < 0.0 or local >= float(n):
		return
	var i := int(floor(local))
	var f := local - float(i)
	out["shell_beat"] = i
	if f >= 0.62:
		return
	var rise := _smooth(f / 0.62)
	var side := 0.012 if i % 2 == 0 else -0.012
	out["shell_visible"] = true
	out["shell_pos"] = Vector3(side, lerpf(-0.17, -0.01, rise), lerpf(0.035, 0.0, rise))
	out["shell_rot"] = Vector3(lerpf(-0.55, 0.0, rise), 0.0, 0.0)


static func _style(archetype: String) -> Dictionary:
	if _styles.is_empty():
		_build_styles()
	return _styles.get(archetype, _styles["ar"])


static func _build_styles() -> void:
	# --- AR: rock and lock, then a charging-handle tug -----------------------
	_styles["ar"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3(-0.02, -0.075, 0.015)],
			[0.32, Vector3(-0.03, -0.09, 0.025)],
			[0.50, Vector3(-0.03, -0.085, 0.02)],
			[0.66, Vector3(-0.02, -0.06, 0.01)],
			[0.75, Vector3(-0.015, -0.07, 0.012)],
			[0.92, Vector3(-0.005, -0.02, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3(0.10, 0.12, -0.42)],
			[0.32, Vector3(0.16, 0.16, -0.50)],
			[0.50, Vector3(0.12, 0.14, -0.47)],
			[0.66, Vector3(0.05, 0.07, -0.28)],
			[0.75, Vector3(0.02, 0.03, -0.18)],
			[0.92, Vector3(0.0, 0.0, -0.03)],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0, -0.01, 0)],
			[0.18, Vector3(0.01, -0.10, -0.02)],
			[0.32, Vector3(0.02, -0.42, -0.05)],
			[0.33, Vector3(0.02, -0.56, -0.06)],
			[0.46, Vector3(0.02, -0.56, -0.06)],
			[0.47, Vector3(0.0, -0.60, -0.06)],
			[0.70, Vector3(0.0, -0.005, 0.0)],
			[0.75, Vector3(0.0, 0.012, 0.0)],
			[0.82, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3.ZERO],
			[0.24, Vector3(0.34, 0.0, 0.12)],
			[0.46, Vector3(0.52, 0.0, 0.18)],
			[0.64, Vector3(-0.12, 0.0, -0.05)],
			[0.72, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.325, true], [0.33, false], [0.46, false], [0.47, true], [1.0, true]],
		"part_pos": [
			[0.0, Vector3.ZERO],
			[0.80, Vector3.ZERO],
			[0.88, Vector3(0, 0, 0.055)],
			[0.92, Vector3(0, 0, 0.055)],
			[0.96, Vector3(0, 0, 0.008)],
			[1.0, Vector3.ZERO],
		],
	}

	# --- SMG: shallow and fast, no charging handle ---------------------------
	_styles["smg"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(-0.015, -0.055, 0.015)],
			[0.32, Vector3(-0.02, -0.07, 0.025)],
			[0.55, Vector3(-0.015, -0.05, 0.015)],
			[0.66, Vector3(-0.02, -0.06, 0.02)],
			[0.88, Vector3(-0.005, -0.015, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(0.06, 0.10, -0.28)],
			[0.32, Vector3(0.10, 0.14, -0.36)],
			[0.55, Vector3(0.04, 0.06, -0.22)],
			[0.66, Vector3(0.0, 0.0, -0.12)],
			[0.88, Vector3(0.0, 0.0, -0.02)],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.08, Vector3(0, -0.02, 0)],
			[0.16, Vector3(0.01, -0.12, -0.06)],
			[0.28, Vector3(0.03, -0.50, -0.16)],
			[0.29, Vector3(0.03, -0.62, -0.18)],
			[0.41, Vector3(0.03, -0.62, -0.18)],
			[0.42, Vector3(0.0, -0.62, -0.05)],
			[0.58, Vector3(0.0, -0.004, 0.0)],
			[0.61, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3.ZERO],
			[0.22, Vector3(0.25, 0.0, 0.30)],
			[0.41, Vector3(0.30, 0.0, 0.35)],
			[0.55, Vector3(-0.05, 0.0, -0.10)],
			[0.66, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.285, true], [0.29, false], [0.415, false], [0.42, true], [1.0, true]],
	}

	# --- Shotgun: no box magazine, pump rack and one shell per round ----------
	_styles["shotgun"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0, -0.06, 0.03)],
			[0.22, Vector3(0, -0.075, 0.05)],
			[0.78, Vector3(0, -0.075, 0.05)],
			[0.92, Vector3(0, -0.02, 0.01)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0.12, 0.24, -0.34)],
			[0.22, Vector3(0.16, 0.28, -0.41)],
			[0.78, Vector3(0.16, 0.28, -0.41)],
			[0.92, Vector3(0.04, 0.06, -0.12)],
			[1.0, Vector3.ZERO],
		],
		"part_pos": [
			[0.0, Vector3.ZERO],
			[0.06, Vector3.ZERO],
			[0.16, Vector3(0, 0, 0.11)],
			[0.22, Vector3(0, 0, 0.11)],
			[0.30, Vector3.ZERO],
			[0.80, Vector3.ZERO],
			[0.90, Vector3(0, 0, 0.11)],
			[0.96, Vector3(0, 0, 0.02)],
			[1.0, Vector3.ZERO],
		],
		"part_rot": [
			[0.0, Vector3.ZERO],
			[0.16, Vector3(0.12, 0.0, 0.0)],
			[0.22, Vector3(0.12, 0.0, 0.0)],
			[0.30, Vector3.ZERO],
			[0.80, Vector3.ZERO],
			[0.90, Vector3(0.12, 0.0, 0.0)],
			[0.96, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
	}

	# --- DMR: deliberate swap, long slow charging-handle pull ----------------
	_styles["dmr"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(-0.015, -0.055, 0.01)],
			[0.34, Vector3(-0.02, -0.07, 0.02)],
			[0.58, Vector3(-0.02, -0.065, 0.015)],
			[0.74, Vector3(-0.01, -0.035, 0.005)],
			[0.88, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(0.08, 0.14, -0.38)],
			[0.34, Vector3(0.12, 0.18, -0.46)],
			[0.58, Vector3(0.08, 0.12, -0.38)],
			[0.74, Vector3(0.02, 0.04, -0.14)],
			[0.88, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3.ZERO],
			[0.16, Vector3(0, -0.04, 0)],
			[0.28, Vector3(0, -0.30, -0.02)],
			[0.30, Vector3(0, -0.58, -0.03)],
			[0.46, Vector3(0, -0.58, -0.03)],
			[0.47, Vector3(0, -0.62, 0.01)],
			[0.68, Vector3(0, -0.006, 0.0)],
			[0.73, Vector3(0, 0.014, 0.0)],
			[0.80, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3.ZERO],
			[0.30, Vector3(0.32, 0.0, 0.10)],
			[0.46, Vector3(0.50, 0.0, 0.16)],
			[0.62, Vector3(-0.14, 0.0, -0.05)],
			[0.72, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.29, true], [0.30, false], [0.46, false], [0.47, true], [1.0, true]],
		"part_pos": [
			[0.0, Vector3.ZERO],
			[0.76, Vector3.ZERO],
			[0.88, Vector3(0, 0, 0.065)],
			[0.93, Vector3(0, 0, 0.065)],
			[0.97, Vector3(0, 0, 0.01)],
			[1.0, Vector3.ZERO],
		],
	}

	# --- Sniper: deep cant, slow seat, bolt cycled --------------------------
	_styles["sniper"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(-0.01, -0.06, 0.02)],
			[0.28, Vector3(-0.025, -0.095, 0.03)],
			[0.62, Vector3(-0.025, -0.10, 0.03)],
			[0.74, Vector3(-0.02, -0.08, 0.02)],
			[0.82, Vector3(-0.02, -0.115, 0.03)],
			[0.92, Vector3(-0.005, -0.03, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0.14, 0.24, -0.48)],
			[0.28, Vector3(0.20, 0.30, -0.58)],
			[0.58, Vector3(0.18, 0.26, -0.55)],
			[0.74, Vector3(0.08, 0.12, -0.34)],
			[0.82, Vector3(0.02, 0.04, -0.20)],
			[0.92, Vector3(0.0, 0.0, -0.04)],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(0, -0.02, 0)],
			[0.24, Vector3(0.02, -0.12, -0.03)],
			[0.40, Vector3(0.04, -0.55, -0.08)],
			[0.42, Vector3(0.04, -0.66, -0.09)],
			[0.57, Vector3(0.04, -0.66, -0.09)],
			[0.58, Vector3(0.0, -0.64, 0.02)],
			[0.74, Vector3(0.0, -0.008, 0.0)],
			[0.79, Vector3(0.0, 0.018, 0.0)],
			[0.87, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3.ZERO],
			[0.26, Vector3(0.40, 0.0, 0.15)],
			[0.42, Vector3(0.60, 0.0, 0.25)],
			[0.57, Vector3(0.60, 0.0, 0.25)],
			[0.68, Vector3(-0.16, 0.0, -0.06)],
			[0.76, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.405, true], [0.41, false], [0.575, false], [0.58, true], [1.0, true]],
		"part_pos": [
			[0.0, Vector3.ZERO],
			[0.85, Vector3(0, 0, 0.02)],
			[0.90, Vector3(0, 0, 0.075)],
			[0.955, Vector3(0, 0, 0.075)],
			[0.99, Vector3(0, 0, 0.005)],
			[1.0, Vector3.ZERO],
		],
		"part_rot": [
			[0.0, Vector3.ZERO],
			[0.80, Vector3.ZERO],
			[0.855, Vector3(0, 0, 1.05)],
			[0.955, Vector3(0, 0, 1.05)],
			[0.995, Vector3(0, 0, 0.06)],
			[1.0, Vector3.ZERO],
		],
	}

	# --- LMG: gun laid over, box magazine hinged out, long settle ------------
	_styles["lmg"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(-0.02, -0.075, 0.02)],
			[0.32, Vector3(-0.035, -0.12, 0.04)],
			[0.62, Vector3(-0.035, -0.12, 0.04)],
			[0.78, Vector3(-0.02, -0.09, 0.02)],
			[0.85, Vector3(-0.015, -0.105, 0.025)],
			[0.95, Vector3(-0.005, -0.02, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(-0.10, 0.18, -0.55)],
			[0.32, Vector3(-0.16, 0.26, -0.72)],
			[0.62, Vector3(-0.16, 0.26, -0.72)],
			[0.78, Vector3(-0.08, 0.14, -0.44)],
			[0.85, Vector3(-0.02, 0.04, -0.28)],
			[0.95, Vector3(0.0, 0.0, -0.04)],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3.ZERO],
			[0.28, Vector3(0.03, -0.10, -0.06)],
			[0.46, Vector3(0.06, -0.30, -0.16)],
			[0.48, Vector3(0.06, -0.42, -0.20)],
			[0.63, Vector3(0.06, -0.42, -0.20)],
			[0.64, Vector3(0.0, -0.46, 0.05)],
			[0.82, Vector3(0.0, -0.004, 0.0)],
			[0.86, Vector3(0.0, 0.014, 0.0)],
			[0.92, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.16, Vector3.ZERO],
			[0.30, Vector3(0.50, 0.0, 0.10)],
			[0.48, Vector3(0.85, 0.0, 0.20)],
			[0.64, Vector3(0.50, 0.0, 0.10)],
			[0.74, Vector3(-0.10, 0.0, -0.04)],
			[0.82, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.475, true], [0.48, false], [0.635, false], [0.64, true], [1.0, true]],
		"part_pos": [
			[0.0, Vector3.ZERO],
			[0.86, Vector3.ZERO],
			[0.93, Vector3(0, 0, 0.06)],
			[0.965, Vector3(0, 0, 0.06)],
			[0.995, Vector3(0, 0, 0.005)],
			[1.0, Vector3.ZERO],
		],
	}

	# --- Pistol: muzzle up, mag out of the grip, slide release snap ---------
	_styles["pistol"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0, -0.02, 0.015)],
			[0.30, Vector3(0, -0.035, 0.025)],
			[0.52, Vector3(0, -0.02, 0.01)],
			[0.64, Vector3(0, -0.04, 0.02)],
			[0.80, Vector3(0, -0.01, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0.26, 0.10, -0.20)],
			[0.30, Vector3(0.30, 0.12, -0.26)],
			[0.54, Vector3(0.22, 0.08, -0.20)],
			[0.64, Vector3(0.16, 0.04, -0.14)],
			[0.72, Vector3(-0.06, 0.0, -0.03)],
			[0.84, Vector3(0.02, 0.0, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.08, Vector3.ZERO],
			[0.14, Vector3(0, -0.05, 0.04)],
			[0.26, Vector3(0, -0.34, 0.10)],
			[0.27, Vector3(0, -0.50, 0.12)],
			[0.41, Vector3(0, -0.50, 0.10)],
			[0.42, Vector3(0, -0.50, 0.04)],
			[0.60, Vector3(0, -0.004, 0.0)],
			[0.65, Vector3(0, 0.010, 0.0)],
			[0.74, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3.ZERO],
			[0.22, Vector3(-0.30, 0.0, 0.15)],
			[0.41, Vector3(-0.40, 0.0, 0.20)],
			[0.56, Vector3(0.06, 0.0, -0.05)],
			[0.66, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.275, true], [0.28, false], [0.415, false], [0.42, true], [1.0, true]],
	}

	# --- Arc: the magazine phases out and a fresh one phases in -------------
	_styles["arc"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0, -0.03, 0.01)],
			[0.32, Vector3(0, -0.05, 0.02)],
			[0.56, Vector3(0, -0.04, 0.015)],
			[0.78, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0.08, 0.12, -0.26)],
			[0.32, Vector3(0.12, 0.16, -0.31)],
			[0.56, Vector3(0.06, 0.08, -0.22)],
			[0.78, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.08, Vector3.ZERO],
			[0.20, Vector3(0, -0.16, -0.02)],
			[0.31, Vector3(0, -0.34, -0.04)],
			[0.32, Vector3(0, -0.50, -0.05)],
			[0.45, Vector3(0, -0.52, -0.05)],
			[0.46, Vector3(0, -0.52, -0.05)],
			[0.70, Vector3(0, -0.004, 0.0)],
			[0.75, Vector3(0, 0.008, 0.0)],
			[0.84, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3.ZERO],
			[0.32, Vector3(0.0, 0.0, 0.25)],
			[0.45, Vector3(0.0, 0.0, 0.30)],
			[0.62, Vector3(0.0, 0.0, -0.06)],
			[0.72, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_scale": [
			[0.0, 1.0],
			[0.24, 0.92],
			[0.31, 0.35],
			[0.45, 0.35],
			[0.46, 0.60],
			[0.62, 1.03],
			[0.70, 0.98],
			[0.78, 1.0],
			[1.0, 1.0],
		],
		"mag_visible": [[0.0, true], [0.325, true], [0.33, false], [0.45, false], [0.46, true], [1.0, true]],
		"glow": [
			[0.0, 1.0],
			[0.18, 1.7],
			[0.31, 3.2],
			[0.44, 0.3],
			[0.46, 0.3],
			[0.62, 2.3],
			[0.76, 1.0],
			[1.0, 1.0],
		],
	}

	# --- Beam: the power cell drops out of the seat and a fresh one rises -------
	_styles["beam"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3(-0.015, -0.06, 0.01)],
			[0.34, Vector3(-0.02, -0.075, 0.02)],
			[0.66, Vector3(-0.015, -0.055, 0.012)],
			[0.90, Vector3(-0.004, -0.015, 0.0)],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.14, Vector3(0.08, 0.14, -0.22)],
			[0.34, Vector3(0.12, 0.20, -0.285)],
			[0.66, Vector3(0.06, 0.10, -0.18)],
			[0.90, Vector3(0.01, 0.02, -0.03)],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3.ZERO],
			[0.20, Vector3(0, -0.12, 0.02)],
			[0.32, Vector3(0.01, -0.46, 0.04)],
			[0.34, Vector3(0.01, -0.52, 0.04)],
			[0.50, Vector3(0.01, -0.52, 0.04)],
			[0.66, Vector3(0, -0.005, 0)],
			[0.70, Vector3(0, 0.012, 0)],
			[0.80, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.20, Vector3.ZERO],
			[0.34, Vector3(0.20, 0.0, 0.10)],
			[0.50, Vector3(0.25, 0.0, 0.12)],
			[0.70, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.335, true], [0.34, false], [0.50, false], [0.505, true], [1.0, true]],
	}

	# --- Burst: a short rip and slap, the fastest reload on the roster ----------
	_styles["burst"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(-0.02, -0.07, 0.02)],
			[0.26, Vector3(-0.025, -0.09, 0.03)],
			[0.44, Vector3(-0.02, -0.08, 0.025)],
			[0.62, Vector3(-0.01, -0.04, 0.01)],
			[0.85, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.10, Vector3(0.10, 0.18, -0.34)],
			[0.26, Vector3(0.16, 0.24, -0.435)],
			[0.44, Vector3(0.10, 0.16, -0.32)],
			[0.62, Vector3(0.04, 0.06, -0.14)],
			[0.85, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.08, Vector3.ZERO],
			[0.16, Vector3(0, -0.06, -0.02)],
			[0.28, Vector3(0.01, -0.38, -0.06)],
			[0.30, Vector3(0.01, -0.56, -0.08)],
			[0.44, Vector3(0.01, -0.56, -0.08)],
			[0.46, Vector3(0, -0.58, -0.02)],
			[0.66, Vector3(0, -0.006, 0)],
			[0.70, Vector3(0, 0.012, 0)],
			[0.78, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3.ZERO],
			[0.28, Vector3(0.28, 0.0, 0.06)],
			[0.44, Vector3(0.36, 0.0, 0.09)],
			[0.60, Vector3(-0.06, 0.0, -0.03)],
			[0.70, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.295, true], [0.30, false], [0.455, false], [0.46, true], [1.0, true]],
	}

	# --- Dart: deep cant, a slow seat, then the bolt handle is worked -------------
	_styles["dart"] = {
		"gun_pos": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(-0.015, -0.05, 0.015)],
			[0.30, Vector3(-0.02, -0.07, 0.025)],
			[0.60, Vector3(-0.02, -0.065, 0.02)],
			[0.78, Vector3(-0.01, -0.03, 0)],
			[0.92, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"gun_rot": [
			[0.0, Vector3.ZERO],
			[0.12, Vector3(0.12, 0.20, -0.45)],
			[0.30, Vector3(0.18, 0.26, -0.65)],
			[0.60, Vector3(0.16, 0.22, -0.60)],
			[0.78, Vector3(0.06, 0.10, -0.30)],
			[0.92, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_pos": [
			[0.0, Vector3.ZERO],
			[0.08, Vector3.ZERO],
			[0.16, Vector3(0, -0.03, 0)],
			[0.30, Vector3(0.02, -0.20, -0.03)],
			[0.34, Vector3(0.02, -0.62, -0.05)],
			[0.50, Vector3(0.02, -0.62, -0.05)],
			[0.52, Vector3(0, -0.60, 0.02)],
			[0.72, Vector3(0, -0.006, 0)],
			[0.78, Vector3(0, 0.016, 0)],
			[0.86, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_rot": [
			[0.0, Vector3.ZERO],
			[0.16, Vector3.ZERO],
			[0.32, Vector3(0.36, 0.0, 0.12)],
			[0.50, Vector3(0.44, 0.0, 0.16)],
			[0.66, Vector3(-0.08, 0.0, -0.04)],
			[0.74, Vector3.ZERO],
			[1.0, Vector3.ZERO],
		],
		"mag_visible": [[0.0, true], [0.335, true], [0.34, false], [0.505, false], [0.51, true], [1.0, true]],
		"part_pos": [
			[0.0, Vector3.ZERO],
			[0.84, Vector3.ZERO],
			[0.92, Vector3(0, 0, 0.07)],
			[0.96, Vector3(0, 0, 0.07)],
			[0.99, Vector3(0, 0, 0.01)],
			[1.0, Vector3.ZERO],
		],
	}


static func _vec(t: float, keys: Array) -> Vector3:
	if keys.is_empty():
		return Vector3.ZERO
	var prev: Array = keys[0]
	if t <= float(prev[0]):
		return prev[1] as Vector3
	for i in range(1, keys.size()):
		var next: Array = keys[i]
		var nt := float(next[0])
		if t <= nt:
			var u := (t - float(prev[0])) / maxf(0.0001, nt - float(prev[0]))
			return (prev[1] as Vector3).lerp(next[1] as Vector3, _smooth(u))
		prev = next
	return prev[1] as Vector3


static func _scalar(t: float, keys: Array) -> float:
	if keys.is_empty():
		return 1.0
	var prev: Array = keys[0]
	if t <= float(prev[0]):
		return float(prev[1])
	for i in range(1, keys.size()):
		var next: Array = keys[i]
		var nt := float(next[0])
		if t <= nt:
			var u := (t - float(prev[0])) / maxf(0.0001, nt - float(prev[0]))
			return lerpf(float(prev[1]), float(next[1]), _smooth(u))
		prev = next
	return float(prev[1])


static func _flag(t: float, keys: Array) -> bool:
	var value := true
	for key in keys:
		if t >= float(key[0]):
			value = bool(key[1])
	return value


static func _smooth(u: float) -> float:
	var x := clampf(u, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)
