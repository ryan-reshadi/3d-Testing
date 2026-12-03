class_name Kit
extends RefCounted
## Shared procedural asset kit: palette, materials, mesh helpers.
## Every surface in the game comes from here, so the art stays on-model.

const WORLD_LAYER := 1
const PAWN_LAYER := 2
const BARRIER_LAYER := 4
const INTERACT_LAYER := 8
const KILLZONE_LAYER := 16

const AIM_MASK := WORLD_LAYER | PAWN_LAYER | BARRIER_LAYER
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

static var _material_cache: Dictionary = {}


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
static func build_brushes(parent: Node3D, brushes: Array, uv_scale: float = 1.0) -> StaticBody3D:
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
		mi.material_override = material(key)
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
