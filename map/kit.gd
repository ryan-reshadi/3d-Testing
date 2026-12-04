class_name Kit
extends RefCounted
## Shared procedural asset kit: palette, materials, mesh helpers.
## Every surface in the game comes from here, so the art stays on-model.

const WORLD_LAYER := 1
const PAWN_LAYER := 2
const BARRIER_LAYER := 4
const INTERACT_LAYER := 8
const KILLZONE_LAYER := 16
## Carried shot shields (Mobile Shield, Precise Deflection). They stop bullets but nothing
## walks into them: a shield that follows its owner must never push its own body around.
const SHIELD_LAYER := 32

const AIM_MASK := WORLD_LAYER | PAWN_LAYER | BARRIER_LAYER | SHIELD_LAYER
const MOVE_MASK := WORLD_LAYER | PAWN_LAYER | BARRIER_LAYER

const PALETTE := {
	"floor": Color(0.16, 0.18, 0.22),
	"wall": Color(0.24, 0.26, 0.3),
	"panel": Color(0.13, 0.15, 0.19),
	"crate": Color(0.55, 0.36, 0.16),
	"catwalk": Color(0.3, 0.33, 0.38),
	"trim": Color(0.1, 0.85, 1.0),
	"trim_warm": Color(1.0, 0.45, 0.1),
	# Painted light for floor wayfinding: reads as a lit line at a glance and, unlike
	# "trim", does not bloom into a floodlight when seen edge-on from eye height.
	"guide": Color(0.16, 0.6, 0.7),
	"barrier": Color(0.25, 0.8, 1.0),
	"glass": Color(0.45, 0.65, 0.75),
	"sight_glass": Color(0.4, 0.72, 0.86),
	"visor_glass": Color(0.35, 0.8, 1.0),
	"frost": Color(0.5, 0.62, 0.7),
}

## Per-map colour themes. Shape language, metallic/roughness and every emission rule stay in
## `material()`; a theme only re-tints a family, so ten arenas read as ten places without
## ten art pipelines. Empty or unknown ids fall back to the base palette.
const MAP_THEMES := {
	"relay": {
		"floor": Color(0.14, 0.16, 0.2), "wall": Color(0.22, 0.25, 0.3),
		"panel": Color(0.11, 0.14, 0.18), "crate": Color(0.32, 0.36, 0.44),
		"catwalk": Color(0.26, 0.3, 0.36), "trim": Color(0.2, 0.85, 1.0),
		"trim_warm": Color(0.45, 0.65, 1.0), "guide": Color(0.14, 0.55, 0.66),
		"sky_top": Color(0.02, 0.05, 0.1), "sky_horizon": Color(0.08, 0.12, 0.18),
		"fog": Color(0.07, 0.1, 0.16), "sun": Color(0.7, 0.82, 1.0),
	},
	"dune": {
		"floor": Color(0.42, 0.34, 0.22), "wall": Color(0.5, 0.42, 0.3),
		"panel": Color(0.3, 0.26, 0.2), "crate": Color(0.45, 0.36, 0.2),
		"catwalk": Color(0.36, 0.3, 0.22), "trim": Color(1.0, 0.7, 0.25),
		"trim_warm": Color(1.0, 0.45, 0.15), "guide": Color(0.75, 0.55, 0.22),
		"sky_top": Color(0.25, 0.4, 0.62), "sky_horizon": Color(0.75, 0.62, 0.42),
		"fog": Color(0.6, 0.52, 0.4), "sun": Color(1.0, 0.86, 0.66),
	},
	"cold": {
		"floor": Color(0.34, 0.42, 0.42), "wall": Color(0.5, 0.6, 0.62),
		"panel": Color(0.24, 0.32, 0.36), "crate": Color(0.36, 0.44, 0.5),
		"catwalk": Color(0.42, 0.5, 0.54), "trim": Color(0.55, 0.95, 1.0),
		"trim_warm": Color(0.7, 0.85, 1.0), "guide": Color(0.3, 0.6, 0.7),
		"sky_top": Color(0.06, 0.1, 0.14), "sky_horizon": Color(0.2, 0.26, 0.3),
		"fog": Color(0.16, 0.2, 0.24), "sun": Color(0.72, 0.86, 1.0),
	},
	"transit": {
		"floor": Color(0.2, 0.2, 0.22), "wall": Color(0.3, 0.3, 0.32),
		"panel": Color(0.16, 0.17, 0.2), "crate": Color(0.4, 0.3, 0.18),
		"catwalk": Color(0.34, 0.34, 0.36), "trim": Color(1.0, 0.72, 0.2),
		"trim_warm": Color(1.0, 0.45, 0.2), "guide": Color(0.7, 0.52, 0.18),
		"sky_top": Color(0.04, 0.05, 0.07), "sky_horizon": Color(0.14, 0.14, 0.16),
		"fog": Color(0.1, 0.1, 0.12), "sun": Color(1.0, 0.88, 0.7),
	},
	"vertigo": {
		"floor": Color(0.18, 0.15, 0.24), "wall": Color(0.26, 0.22, 0.34),
		"panel": Color(0.13, 0.11, 0.2), "crate": Color(0.36, 0.26, 0.44),
		"catwalk": Color(0.28, 0.24, 0.36), "trim": Color(0.85, 0.4, 1.0),
		"trim_warm": Color(1.0, 0.35, 0.75), "guide": Color(0.55, 0.3, 0.7),
		"sky_top": Color(0.03, 0.02, 0.07), "sky_horizon": Color(0.12, 0.08, 0.2),
		"fog": Color(0.1, 0.07, 0.16), "sun": Color(0.7, 0.66, 1.0),
	},
	"solar": {
		"floor": Color(0.18, 0.2, 0.22), "wall": Color(0.26, 0.3, 0.32),
		"panel": Color(0.12, 0.18, 0.22), "crate": Color(0.3, 0.34, 0.2),
		"catwalk": Color(0.3, 0.34, 0.36), "trim": Color(0.25, 0.95, 0.75),
		"trim_warm": Color(0.95, 0.85, 0.3), "guide": Color(0.2, 0.6, 0.55),
		"sky_top": Color(0.16, 0.32, 0.5), "sky_horizon": Color(0.6, 0.66, 0.6),
		"fog": Color(0.5, 0.58, 0.55), "sun": Color(1.0, 0.95, 0.8),
	},
	"reactor": {
		"floor": Color(0.22, 0.18, 0.16), "wall": Color(0.34, 0.26, 0.22),
		"panel": Color(0.18, 0.14, 0.13), "crate": Color(0.4, 0.3, 0.18),
		"catwalk": Color(0.3, 0.26, 0.24), "trim": Color(1.0, 0.5, 0.2),
		"trim_warm": Color(1.0, 0.3, 0.15), "guide": Color(0.8, 0.4, 0.2),
		"sky_top": Color(0.05, 0.03, 0.03), "sky_horizon": Color(0.16, 0.1, 0.08),
		"fog": Color(0.12, 0.08, 0.06), "sun": Color(1.0, 0.78, 0.6),
	},
	"skyline": {
		"floor": Color(0.28, 0.3, 0.32), "wall": Color(0.4, 0.42, 0.44),
		"panel": Color(0.22, 0.25, 0.28), "crate": Color(0.36, 0.3, 0.24),
		"catwalk": Color(0.34, 0.37, 0.4), "trim": Color(0.35, 0.8, 1.0),
		"trim_warm": Color(1.0, 0.75, 0.35), "guide": Color(0.25, 0.55, 0.7),
		"sky_top": Color(0.12, 0.22, 0.4), "sky_horizon": Color(0.55, 0.62, 0.7),
		"fog": Color(0.45, 0.52, 0.6), "sun": Color(1.0, 0.92, 0.82),
	},
	"ice": {
		"floor": Color(0.26, 0.32, 0.4), "wall": Color(0.4, 0.48, 0.56),
		"panel": Color(0.2, 0.26, 0.34), "crate": Color(0.44, 0.34, 0.22),
		"catwalk": Color(0.34, 0.4, 0.48), "trim": Color(0.7, 0.9, 1.0),
		"trim_warm": Color(1.0, 0.7, 0.35), "guide": Color(0.3, 0.6, 0.8),
		"sky_top": Color(0.08, 0.14, 0.24), "sky_horizon": Color(0.45, 0.55, 0.66),
		"fog": Color(0.4, 0.48, 0.56), "sun": Color(0.85, 0.92, 1.0),
	},
	"trench": {
		"floor": Color(0.44, 0.38, 0.28), "wall": Color(0.52, 0.45, 0.34),
		"panel": Color(0.3, 0.28, 0.24), "crate": Color(0.44, 0.36, 0.24),
		"catwalk": Color(0.4, 0.35, 0.28), "trim": Color(1.0, 0.78, 0.35),
		"trim_warm": Color(1.0, 0.5, 0.2), "guide": Color(0.8, 0.62, 0.3),
		"sky_top": Color(0.3, 0.45, 0.66), "sky_horizon": Color(0.82, 0.7, 0.5),
		"fog": Color(0.66, 0.58, 0.46), "sun": Color(1.0, 0.9, 0.72),
	},
}

static var _material_cache: Dictionary = {}
static var _theme_cache: Dictionary = {}


## A theme colour for one family, or the map-independent palette colour when the map ships
## no theme (Foundry) or asks for a family the theme does not name.
static func theme_color(theme_id: String, family: String, fallback: Color = Color(0.5, 0.5, 0.5)) -> Color:
	var t: Dictionary = MAP_THEMES.get(theme_id, {})
	if t.has(family):
		return t[family]
	return PALETTE.get(family, fallback)


## The base material re-tinted for a theme. Texture, metallic, roughness, transparency and
## render priority come from `material()`, so a themed surface behaves exactly like the
## family it belongs to and only its colour changes.
static func theme_material(family: String, theme_id: String = "") -> StandardMaterial3D:
	if theme_id == "" or not MAP_THEMES.has(theme_id):
		return material(family)
	var key := "%s:%s" % [theme_id, family]
	if _theme_cache.has(key):
		return _theme_cache[key]
	var m: StandardMaterial3D = material(family).duplicate()
	var tint := theme_color(theme_id, family)
	m.albedo_color = Color(tint.r, tint.g, tint.b, m.albedo_color.a)
	if m.emission_enabled:
		m.emission = tint
	_theme_cache[key] = m
	return m


static func material(name: String) -> StandardMaterial3D:
	if _material_cache.has(name):
		return _material_cache[name]
	var m := StandardMaterial3D.new()
	m.albedo_color = PALETTE.get(name, Color(0.5, 0.5, 0.5))
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	match name:
		"floor", "catwalk":
			m.metallic = 0.55
			m.roughness = 0.6
			m.albedo_texture = noise_texture(7, 0.55, 0.35)
			m.uv1_scale = Vector3(0.5, 0.5, 1)
		"wall":
			m.metallic = 0.12
			m.roughness = 0.85
			m.albedo_texture = noise_texture(11, 0.7, 0.3)
			m.uv1_scale = Vector3(0.25, 0.25, 1)
		"panel":
			m.metallic = 0.7
			m.roughness = 0.4
			m.albedo_texture = noise_texture(3, 0.4, 0.5)
		"crate":
			m.metallic = 0.3
			m.roughness = 0.7
			m.albedo_texture = noise_texture(5, 0.35, 0.4)
		"trim":
			m.albedo_color = PALETTE.trim
			m.emission_enabled = true
			m.emission = PALETTE.trim
			m.emission_energy_multiplier = 2.4
			m.roughness = 0.3
		"trim_warm":
			m.albedo_color = PALETTE.trim_warm
			m.emission_enabled = true
			m.emission = PALETTE.trim_warm
			m.emission_energy_multiplier = 2.0
		"guide":
			m.albedo_color = PALETTE.guide
			m.emission_enabled = true
			m.emission = PALETTE.guide
			m.emission_energy_multiplier = 0.75
			m.roughness = 0.55
		"barrier":
			m.albedo_color = Color(0.25, 0.8, 1.0, 0.35)
			m.emission_enabled = true
			m.emission = Color(0.25, 0.8, 1.0)
			m.emission_energy_multiplier = 1.6
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"glass":
			m.albedo_color = Color(0.45, 0.65, 0.75, 0.22)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.4
			m.roughness = 0.1
	_material_cache[name] = m
	return m


static func noise_texture(seed_value: int, frequency: float, contrast: float) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.frequency = frequency
	n.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.noise = n
	tex.color_ramp = Gradient.new()
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1) * (1.0 - contrast))
	g.set_color(1, Color(1, 1, 1))
	tex.color_ramp = g
	return tex


static func solid_material(color: Color, emission: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.7
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = emission
	return m


## Appends a box's triangles (with normals and UVs) to a SurfaceTool batch.
static func append_box(st: SurfaceTool, center: Vector3, size: Vector3, uv_scale: float = 1.0) -> void:
	var bm := BoxMesh.new()
	bm.size = size
	var arrays := bm.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if indices.size() > 0:
		for i in indices:
			st.set_normal(norms[i])
			st.set_uv(uvs[i] * uv_scale)
			st.add_vertex(verts[i] + center)
	else:
		for i in verts.size():
			st.set_normal(norms[i])
			st.set_uv(uvs[i] * uv_scale)
			st.add_vertex(verts[i] + center)


## Builds one merged MeshInstance3D per material plus a single StaticBody3D for collision.
## brushes: [{ "pos": Vector3, "size": Vector3, "mat": String, "collide": bool }]
static func build_brushes(parent: Node3D, brushes: Array, uv_scale: float = 1.0, theme_id: String = "") -> StaticBody3D:
	var grouped: Dictionary = {}
	for b in brushes:
		var key := str(b.get("mat", "wall"))
		if not grouped.has(key):
			grouped[key] = []
		grouped[key].append(b)

	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = WORLD_LAYER
	body.collision_mask = 0
	parent.add_child(body)

	for key in grouped.keys():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for b in grouped[key]:
			append_box(st, b["pos"], b["size"], uv_scale)
			if bool(b.get("collide", true)):
				var cs := CollisionShape3D.new()
				var shape := BoxShape3D.new()
				shape.size = b["size"]
				cs.shape = shape
				cs.position = b["pos"]
				body.add_child(cs)
		var mesh := st.commit()
		if mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = theme_material(key, theme_id)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		parent.add_child(mi)
	return body


static func make_box(size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	if mat != null:
		mi.material_override = mat
	return mi


static func make_cylinder(radius: float, height: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 12
	mi.mesh = cm
	if mat != null:
		mi.material_override = mat
	return mi


## --- rounded and translucent shape language -----------------------------------
## The Foundry's worn surfaces read better when the silhouette is soft, so the kit
## offers rounded volumes and a glass family. Nothing here is a new rendering path:
## rounded_box is still one ArrayMesh, and every glass is a StandardMaterial3D.

## A box with rounded edges: the Minkowski sum of an inner box and a sphere, built as
## six inset faces, twelve quarter-cylinder edges and eight sphere octants. The seams
## are exact (each piece is evaluated from the same corner coordinates) and the corner
## radius is the only knob a model needs. Normals are analytic: the surface normal of
## a rounded box is the sphere direction, so it shades like a primitive instead of
## needing generate_normals().
static func rounded_box(size: Vector3, radius: float, segments: int = 4) -> ArrayMesh:
	var half: Vector3 = size * 0.5
	var r: float = clampf(radius, 0.0, minf(half.x, minf(half.y, half.z)))
	var a: Vector3 = half - Vector3(r, r, r)
	var seg: int = maxi(2, segments)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Faces: one inset rectangle per side.
	for ax in 3:
		var i := (ax + 1) % 3
		var j := (ax + 2) % 3
		if a[i] < 0.00001 or a[j] < 0.00001:
			continue
		for s in [-1.0, 1.0]:
			var c := Vector3.ZERO
			c[ax] = float(s) * half[ax]
			var n := Vector3.ZERO
			n[ax] = float(s)
			var u := Vector3.ZERO
			u[i] = a[i]
			var v := Vector3.ZERO
			v[j] = a[j]
			_emit(st, [c - u - v, c + u - v, c + u + v, c - u + v], [n, n, n, n])

	# Edges: quarter cylinders between two faces, running the length of one axis.
	for ax in 3:
		var i := (ax + 1) % 3
		var j := (ax + 2) % 3
		var e_i := Vector3.ZERO
		e_i[i] = 1.0
		var e_j := Vector3.ZERO
		e_j[j] = 1.0
		var e_f := Vector3.ZERO
		e_f[ax] = 1.0
		for s_i in [-1.0, 1.0]:
			for s_j in [-1.0, 1.0]:
				if r < 0.000001:
					continue
				var base := Vector3.ZERO
				base[i] = float(s_i) * a[i]
				base[j] = float(s_j) * a[j]
				var dirs: Array[Vector3] = []
				for k in seg + 1:
					var th: float = float(k) / float(seg) * PI * 0.5
					dirs.append(e_i * (float(s_i) * cos(th)) + e_j * (float(s_j) * sin(th)))
				for k in seg:
					var n0: Vector3 = dirs[k]
					var n1: Vector3 = dirs[k + 1]
					var p0: Vector3 = base + n0 * r - e_f * a[ax]
					var p1: Vector3 = base + n1 * r - e_f * a[ax]
					var p2: Vector3 = base + n1 * r + e_f * a[ax]
					var p3: Vector3 = base + n0 * r + e_f * a[ax]
					_emit(st, [p0, p1, p2, p3], [n0, n1, n1, n0])

	# Corners: a sphere octant at each of the eight corners.
	if r > 0.000001:
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					var c := Vector3(float(sx) * a.x, float(sy) * a.y, float(sz) * a.z)
					var dirs: Array[Vector3] = []
					for vi in seg + 1:
						var v: float = float(vi) / float(seg) * PI * 0.5
						for ui in seg + 1:
							var u: float = float(ui) / float(seg) * PI * 0.5
							dirs.append(Vector3(float(sx) * cos(v) * cos(u), float(sy) * sin(v), float(sz) * cos(v) * sin(u)))
					for vi in seg:
						for ui in seg:
							var i00: int = vi * (seg + 1) + ui
							var i10: int = i00 + 1
							var i01: int = i00 + (seg + 1)
							var i11: int = i01 + 1
							var p0: Vector3 = c + dirs[i00] * r
							var p1: Vector3 = c + dirs[i10] * r
							var p2: Vector3 = c + dirs[i11] * r
							var p3: Vector3 = c + dirs[i01] * r
							_emit(st, [p0, p1, p2, p3], [dirs[i00], dirs[i10], dirs[i11], dirs[i01]])
	var mesh := st.commit()
	if mesh != null:
		# Named so a cost measurement can total the rounded geometry without a lookup table.
		mesh.resource_name = "rounded_box"
	return mesh


## Emits one quad with per-vertex normals, flipping the winding when it disagrees with
## them. UVs come from the position so a rounded part tiles the same noise as the boxes
## it sits between.
static func _emit(st: SurfaceTool, points: Array, normals: Array) -> void:
	var p0: Vector3 = points[0]
	var p1: Vector3 = points[1]
	var p2: Vector3 = points[2]
	var p3: Vector3 = points[3]
	var n0: Vector3 = normals[0]
	var n1: Vector3 = normals[1]
	var n2: Vector3 = normals[2]
	var n3: Vector3 = normals[3]
	var facing: Vector3 = n0 + n1 + n2 + n3
	if (p1 - p0).cross(p2 - p0).dot(facing) < 0.0:
		var tp: Vector3 = p1
		p1 = p3
		p3 = tp
		var tn: Vector3 = n1
		n1 = n3
		n3 = tn
	for v in [[p0, n0], [p1, n1], [p2, n2], [p0, n0], [p2, n2], [p3, n3]]:
		var p: Vector3 = v[0]
		st.set_normal(v[1])
		st.set_uv(Vector2(p.x + p.z, p.y) * 2.0)
		st.add_vertex(p)


static func make_rounded_box(size: Vector3, mat: Material, radius: float = -1.0, segments: int = 4) -> MeshInstance3D:
	var r: float = radius if radius >= 0.0 else minf(size.x, minf(size.y, size.z)) * 0.22
	var mi := MeshInstance3D.new()
	mi.mesh = rounded_box(size, r, segments)
	if mat != null:
		mi.material_override = mat
	return mi


static func make_capsule(radius: float, height: float, mat: Material, segments: int = 10) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = minf(radius, height * 0.5)
	cm.height = maxf(height, cm.radius * 2.0)
	cm.radial_segments = segments
	cm.rings = 4
	mi.mesh = cm
	if mat != null:
		mi.material_override = mat
	return mi


static func make_bezel(radius: float, tube: float, mat: Material, segments: int = 20) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.outer_radius = radius
	tm.inner_radius = maxf(0.0005, radius - tube)
	tm.rings = maxi(8, segments)
	tm.ring_segments = 6
	mi.mesh = tm
	if mat != null:
		mi.material_override = mat
	return mi


static var _glass_cache: Dictionary = {}


## One glass family for sights and visors. The rules that keep alpha blending honest
## are baked in here so no call site can forget them: single-sided (each pixel blends
## once), rim term for the fresnel edge that reads as glass without a shader, and an
## explicit render priority so a lens draws after the housing around it.
static func glass_material(tint: Color, alpha: float = 0.18, energy: float = 0.0, priority: int = 0, unshaded: bool = false) -> StandardMaterial3D:
	var key := "glass_%.3f_%.3f_%.3f_%.2f_%.1f_%d_%s" % [tint.r, tint.g, tint.b, alpha, energy, priority, str(unshaded)]
	if _glass_cache.has(key):
		return _glass_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(tint.r, tint.g, tint.b, alpha)
	m.metallic = 0.0
	m.metallic_specular = 0.9
	m.roughness = 0.06
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_BACK
	# Unshaded glass cannot be blown out by a light rig: a sight lens has to stay a
	# thin film whatever is shining on the weapon, or it turns into a painted disc.
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.rim_enabled = not unshaded
	m.rim = 0.7
	m.rim_tint = 0.5
	m.render_priority = priority
	if energy > 0.0:
		m.emission_enabled = true
		m.emission = tint
		m.emission_energy_multiplier = energy
	_glass_cache[key] = m
	return m


## Additive, unshaded point light for a holographic reticle: a radial gradient carries
## the falloff, so no shader or texture file is needed.
static var _holo_cache: Dictionary = {}

static func holo_material(tint: Color, energy: float = 1.6, priority: int = 1) -> StandardMaterial3D:
	var key := "holo_%.3f_%.3f_%.3f_%.1f_%d" % [tint.r, tint.g, tint.b, energy, priority]
	if _holo_cache.has(key):
		return _holo_cache[key]
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = tex
	m.albedo_color = tint
	m.emission_enabled = true
	m.emission = tint
	m.emission_energy_multiplier = energy
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = priority
	_holo_cache[key] = m
	return m


## Flat additive ink for reticle ticks. No texture, so a hairline bar stays a bar instead
## of picking up the dot's radial falloff, and additive blending keeps whatever is being
## aimed at visible underneath the mark.
static var _reticle_cache: Dictionary = {}

static func reticle_material(tint: Color, energy: float = 1.0) -> StandardMaterial3D:
	var key := "reticle_%.3f_%.3f_%.3f_%.1f" % [tint.r, tint.g, tint.b, energy]
	if _reticle_cache.has(key):
		return _reticle_cache[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = Color(tint.r, tint.g, tint.b, 1.0)
	m.emission_enabled = true
	m.emission = tint
	m.emission_energy_multiplier = energy
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = 2
	_reticle_cache[key] = m
	return m


## Distance from a ray origin to a unit-direction ray/sphere intersection, or -1.
static func ray_sphere_t(from: Vector3, dir: Vector3, center: Vector3, radius: float) -> float:
	var to_center := center - from
	var proj := to_center.dot(dir)
	if proj < 0.0:
		return -1.0
	var dist_sq := to_center.length_squared() - proj * proj
	var r_sq := radius * radius
	if dist_sq > r_sq:
		return -1.0
	return proj - sqrt(r_sq - dist_sq)
