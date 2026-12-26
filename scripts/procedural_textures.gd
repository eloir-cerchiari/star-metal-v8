class_name ProceduralTextures
extends RefCounted

# Fast pure-GDScript procedural PBR texture generator for STAR METAL V8.
# Precomputes small periodic noise tables & row/col trig tables so all 9 textures
# build in <150ms at boot with zero external image dependencies.

static var _cache: Dictionary = {}


static func get_all() -> Dictionary:
	if not _cache.is_empty():
		return _cache
	_cache = {
		"sand_albedo": _make_sand_albedo(128),
		"sand_rough": _make_sand_rough(128),
		"sandstone": _make_sandstone(128),
		"asphalt": _make_asphalt(128),
		"hazard": _make_hazard(128),
		"ramp": _make_ramp(128),
		"hull": _make_hull(64),
		"flare": _make_flare(64),
		"crater": _make_crater(64),
	}
	return _cache


static func _make_grid(period: int, seed_val: int) -> PackedFloat32Array:
	var g: PackedFloat32Array = PackedFloat32Array()
	g.resize(period * period)
	var idx: int = 0
	for y: int in range(period):
		for x: int in range(period):
			var n: int = x * 374761393 + y * 668265263 + seed_val * 1442695041
			n = (n ^ (n >> 13)) * 1274126177
			n = n ^ (n >> 16)
			g[idx] = float(n & 0x7fffffff) * (1.0 / 2147483647.0)
			idx += 1
	return g


static func _sample_grid_bilinear(size: int, period: int, seed_val: int) -> PackedFloat32Array:
	var g: PackedFloat32Array = _make_grid(period, seed_val)
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(size * size)
	var step: float = float(period) / float(size)
	var idx: int = 0
	for y: int in range(size):
		var fy: float = float(y) * step
		var y0: int = int(fy) % period
		var y1: int = (y0 + 1) % period
		var ty: float = fy - floorf(fy)
		var sy: float = ty * ty * (3.0 - 2.0 * ty)
		var row0: int = y0 * period
		var row1: int = y1 * period
		for x: int in range(size):
			var fx: float = float(x) * step
			var x0: int = int(fx) % period
			var x1: int = (x0 + 1) % period
			var tx: float = fx - floorf(fx)
			var sx: float = tx * tx * (3.0 - 2.0 * tx)
			var a: float = g[row0 + x0]
			var b: float = g[row0 + x1]
			var c: float = g[row1 + x0]
			var d: float = g[row1 + x1]
			var ab: float = a + (b - a) * sx
			var cd: float = c + (d - c) * sx
			out[idx] = ab + (cd - ab) * sy
			idx += 1
	return out


static func _finalize(size: int, bytes: PackedByteArray, generate_mips: bool) -> ImageTexture:
	var img: Image = Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, bytes)
	if generate_mips:
		img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _make_sand_albedo(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n8: PackedFloat32Array = _sample_grid_bilinear(size, 8, 11)
	var n4: PackedFloat32Array = _sample_grid_bilinear(size, 4, 23)
	var n16: PackedFloat32Array = _sample_grid_bilinear(size, 16, 37)
	var inv: float = 1.0 / float(size)
	var sin_u2: PackedFloat32Array = PackedFloat32Array()
	sin_u2.resize(size)
	var tau_u2: PackedFloat32Array = PackedFloat32Array()
	tau_u2.resize(size)
	for x: int in range(size):
		var u: float = float(x) * inv * TAU * 2.0
		sin_u2[x] = sin(u) * 1.15
		tau_u2[x] = u
	var idx: int = 0
	var p_i: int = 0
	var rng: int = 1234567
	for y: int in range(size):
		var tv: float = float(y) * inv * TAU
		var tv10: float = tv * 10.0
		var tv20: float = tv * 20.0
		for x: int in range(size):
			var warp: float = (n8[p_i] - 0.5) * 3.45
			var rip: float = (sin(tv10 + sin_u2[x] + warp) + sin(tv20 - tau_u2[x] + warp * 0.65) * 0.35) * 0.5 + 0.5
			var mac: float = n4[p_i] * 0.65 + n16[p_i] * 0.35
			rng = (rng * 1664525 + 1013904223) & 0x7fffffff
			var grain: float = float(rng & 255) * (0.055 / 255.0) - 0.0275
			var h: float = rip * 0.52 + mac * 0.48
			var r: float = 0.72 + h * 0.21 + grain
			var g: float = 0.45 + h * 0.19 + grain * 0.85
			var b: float = 0.24 + h * 0.13 + grain * 0.65
			bytes[idx] = clampi(int(r * 255.0), 0, 255)
			bytes[idx + 1] = clampi(int(g * 255.0), 0, 255)
			bytes[idx + 2] = clampi(int(b * 255.0), 0, 255)
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_sand_rough(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n8: PackedFloat32Array = _sample_grid_bilinear(size, 8, 11)
	var inv: float = 1.0 / float(size)
	var sin_u2: PackedFloat32Array = PackedFloat32Array()
	sin_u2.resize(size)
	for x: int in range(size):
		sin_u2[x] = sin(float(x) * inv * TAU * 2.0) * 1.15
	var idx: int = 0
	var p_i: int = 0
	var rng: int = 7654321
	for y: int in range(size):
		var tv10: float = float(y) * inv * TAU * 10.0
		for x: int in range(size):
			var rip: float = sin(tv10 + sin_u2[x] + (n8[p_i] - 0.5) * 3.45) * 0.5 + 0.5
			rng = (rng * 1664525 + 1013904223) & 0x7fffffff
			var grain: float = float(rng & 255) * (0.03 / 255.0)
			var bv: int = clampi(int((0.94 - rip * 0.15 + grain) * 255.0), 0, 255)
			bytes[idx] = bv
			bytes[idx + 1] = bv
			bytes[idx + 2] = bv
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_sandstone(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n6: PackedFloat32Array = _sample_grid_bilinear(size, 6, 101)
	var n16: PackedFloat32Array = _sample_grid_bilinear(size, 16, 131)
	var inv: float = 1.0 / float(size)
	var wave_u: PackedFloat32Array = PackedFloat32Array()
	wave_u.resize(size)
	for x: int in range(size):
		wave_u[x] = sin(float(x) * inv * TAU * 3.0) * 0.018
	var idx: int = 0
	var p_i: int = 0
	var rng: int = 3344551
	for y: int in range(size):
		var v: float = float(y) * inv
		for x: int in range(size):
			var sv: float = (v + wave_u[x] + (n6[p_i] - 0.5) * 0.045) * TAU
			var sa: float = sin(sv * 7.0) * 0.5 + 0.5
			var sb: float = sin(sv * 19.0 + 1.2) * 0.5 + 0.5
			var sc: float = sin(sv * 3.0 - 0.7) * 0.5 + 0.5
			var ld: float = sin(sv * 11.0 + 0.4) * 0.5 + 0.5
			var ledge: float = clampf((ld - 0.72) * 5.0, 0.0, 1.0)
			var crack_d: float = absf(n16[p_i] - 0.5)
			var crack: float = 0.80 if crack_d < 0.025 else 1.0
			rng = (rng * 1664525 + 1013904223) & 0x7fffffff
			var grain: float = float(rng & 255) * (0.055 / 255.0) - 0.0275
			var bm: float = sa * 0.55 + sb * 0.25 + sc * 0.20
			var r: float = (0.48 + bm * 0.34 + ledge * 0.08 + grain) * crack
			var g: float = (0.20 + bm * 0.26 + ledge * 0.11 + grain * 0.8) * crack
			var b: float = (0.12 + bm * 0.14 + ledge * 0.09 + grain * 0.6) * crack
			bytes[idx] = clampi(int(r * 255.0), 0, 255)
			bytes[idx + 1] = clampi(int(g * 255.0), 0, 255)
			bytes[idx + 2] = clampi(int(b * 255.0), 0, 255)
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_asphalt(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n8: PackedFloat32Array = _sample_grid_bilinear(size, 8, 223)
	var n16: PackedFloat32Array = _sample_grid_bilinear(size, 16, 251)
	var inv: float = 1.0 / float(size)
	var track_dark: PackedFloat32Array = PackedFloat32Array()
	track_dark.resize(size)
	var dust_base: PackedFloat32Array = PackedFloat32Array()
	dust_base.resize(size)
	var stripe_kind: PackedByteArray = PackedByteArray()
	stripe_kind.resize(size)
	for x: int in range(size):
		var u: float = float(x) * inv
		var tl: float = exp(-((u - 0.26) * (u - 0.26)) / 0.0049)
		var tr: float = exp(-((u - 0.74) * (u - 0.74)) / 0.0049)
		track_dark[x] = 1.0 - (tl + tr) * 0.18
		var ed: float = minf(u, 1.0 - u)
		dust_base[x] = clampf((0.14 - ed) * 7.14, 0.0, 1.0)
		if (u >= 0.048 and u <= 0.076) or (u >= 0.924 and u <= 0.952):
			stripe_kind[x] = 1 # white shoulder
		elif (u >= 0.456 and u <= 0.482) or (u >= 0.518 and u <= 0.544):
			stripe_kind[x] = 2 # double-yellow centerline
		else:
			stripe_kind[x] = 0
	var idx: int = 0
	var p_i: int = 0
	var rng: int = 889911
	for y: int in range(size):
		for x: int in range(size):
			rng = (rng * 1664525 + 1013904223) & 0x7fffffff
			var agg: float = float(rng & 255) * (0.075 / 255.0) - 0.0375
			var wear: float = n8[p_i] * 0.045
			var dust: float = dust_base[x] * (0.35 + n16[p_i] * 0.45)
			var td: float = track_dark[x]
			var r: float = (0.15 + agg + wear + dust * 0.45) * td
			var g: float = (0.145 + agg + wear + dust * 0.28) * td
			var b: float = (0.155 + agg + wear + dust * 0.14) * td
			var sk: int = stripe_kind[x]
			if sk == 1:
				var wm: float = 0.88 - n16[p_i] * 0.18
				r += (0.92 - r) * wm
				g += (0.88 - g) * wm
				b += (0.80 - b) * wm
			elif sk == 2:
				var ym: float = 0.86 - n16[p_i] * 0.24
				r += (0.96 - r) * ym
				g += (0.69 - g) * ym
				b += (0.16 - b) * ym
			bytes[idx] = clampi(int(r * 255.0), 0, 255)
			bytes[idx + 1] = clampi(int(g * 255.0), 0, 255)
			bytes[idx + 2] = clampi(int(b * 255.0), 0, 255)
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_hazard(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n10: PackedFloat32Array = _sample_grid_bilinear(size, 10, 307)
	var inv: float = 1.0 / float(size)
	var idx: int = 0
	var p_i: int = 0
	var rng: int = 4455667
	for y: int in range(size):
		var v: float = float(y) * inv
		var band: int = 0
		if v < 0.24 or v > 0.78:
			band = 1 # red
		elif v >= 0.41 and v <= 0.56:
			band = 2 # diagonal amber/black
		elif (v >= 0.39 and v < 0.41) or (v > 0.56 and v <= 0.58):
			band = 3 # trim black
		for x: int in range(size):
			var u: float = float(x) * inv
			var r: float = 0.91
			var g: float = 0.88
			var b: float = 0.82
			if band == 1:
				r = 0.82
				g = 0.15
				b = 0.13
			elif band == 2:
				var stripe: float = u * 12.0 + v * 4.5
				if stripe - floorf(stripe) < 0.5:
					r = 0.98
					g = 0.68
					b = 0.10
				else:
					r = 0.11
					g = 0.11
					b = 0.12
			elif band == 3:
				r = 0.16
				g = 0.16
				b = 0.17
			var seam_u: float = u * 6.0
			var seam_f: float = seam_u - floorf(seam_u)
			if seam_f < 0.015 or seam_f > 0.985:
				r *= 0.82
				g *= 0.82
				b *= 0.82
			rng = (rng * 1664525 + 1013904223) & 0x7fffffff
			var scuff: float = (n10[p_i] - 0.5) * 0.08 + float(rng & 255) * (0.04 / 255.0) - 0.02
			bytes[idx] = clampi(int((r + scuff) * 255.0), 0, 255)
			bytes[idx + 1] = clampi(int((g + scuff) * 255.0), 0, 255)
			bytes[idx + 2] = clampi(int((b + scuff) * 255.0), 0, 255)
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_ramp(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n16: PackedFloat32Array = _sample_grid_bilinear(size, 16, 401)
	var inv: float = 1.0 / float(size)
	var idx: int = 0
	var p_i: int = 0
	for y: int in range(size):
		var v: float = float(y) * inv
		var tread: float = sin(v * TAU * 28.0) * 0.018
		var is_lip: bool = v < 0.068
		for x: int in range(size):
			var u: float = float(x) * inv
			var brush: float = (n16[p_i] - 0.5) * 0.055
			var r: float = 0.19 + brush + tread
			var g: float = 0.21 + brush + tread
			var b: float = 0.24 + brush + tread
			if is_lip:
				var ls: float = u * 14.0
				if ls - floorf(ls) < 0.65:
					r = 1.0
					g = 0.74
					b = 0.15
				else:
					r = 0.09
					g = 0.09
					b = 0.10
			elif u > 0.12 and u < 0.88:
				# Bright amber/black chevrons pointing cleanly toward v=0 (-Z launch lip).
				var cv: float = (v - absf(u - 0.5) * 0.92) * 5.0
				var cf: float = cv - floorf(cv)
				if cf < 0.44:
					r = 1.0
					g = 0.68
					b = 0.08
				elif cf < 0.54:
					r = 0.07
					g = 0.07
					b = 0.08
			elif u < 0.075 or u > 0.925:
				r = 0.31 + brush
				g = 0.33 + brush
				b = 0.36 + brush
			bytes[idx] = clampi(int(r * 255.0), 0, 255)
			bytes[idx + 1] = clampi(int(g * 255.0), 0, 255)
			bytes[idx + 2] = clampi(int(b * 255.0), 0, 255)
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_hull(size: int) -> ImageTexture:
	# Very subtle clean brushed-alloy micro-sheen (0.92..1.0) — NO dark checkerboard tiling.
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var n8: PackedFloat32Array = _sample_grid_bilinear(size, 8, 521)
	var idx: int = 0
	var p_i: int = 0
	var rng: int = 6677889
	for y: int in range(size):
		rng = (rng * 1664525 + 1013904223) & 0x7fffffff
		var row_brush: float = float(rng & 255) * (0.02 / 255.0) - 0.01
		var sh: float = 0.95 if (y == 0 or y == size - 1) else 1.0
		for x: int in range(size):
			var sv: float = 0.955 if (x == 0 or x == size - 1) else 1.0
			var val: float = (0.985 + row_brush + (n8[p_i] - 0.5) * 0.028) * sh * sv
			var bv: int = clampi(int(val * 255.0), 0, 255)
			bytes[idx] = bv
			bytes[idx + 1] = bv
			bytes[idx + 2] = clampi(int((val * 0.995 + 0.005) * 255.0), 0, 255)
			bytes[idx + 3] = 255
			idx += 4
			p_i += 1
	return _finalize(size, bytes, true)


static func _make_flare(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var inv: float = 2.0 / float(size - 1)
	var idx: int = 0
	for y: int in range(size):
		var dy: float = float(y) * inv - 1.0
		var dy2: float = dy * dy
		for x: int in range(size):
			var dx: float = float(x) * inv - 1.0
			var d2: float = dx * dx + dy2
			var a: int = 0
			if d2 < 0.96:
				var d: float = sqrt(d2)
				var t: float = 1.0 - d / 0.98
				a = clampi(int(t * t * exp(-d2 * 2.15) * 293.0), 0, 255)
			bytes[idx] = 255
			bytes[idx + 1] = 255
			bytes[idx + 2] = 255
			bytes[idx + 3] = a
			idx += 4
	return _finalize(size, bytes, false)


static func _make_crater(size: int) -> ImageTexture:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(size * size * 4)
	var inv: float = 2.0 / float(size - 1)
	var idx: int = 0
	for y: int in range(size):
		var dy: float = float(y) * inv - 1.0
		var dy2: float = dy * dy
		for x: int in range(size):
			var dx: float = float(x) * inv - 1.0
			var d: float = sqrt(dx * dx + dy2)
			var ang: float = atan2(dy, dx)
			var rays: float = sin(ang * 7.0) * 0.06 + sin(ang * 13.0 + 1.1) * 0.045
			var eff_d: float = d - rays * clampf((d - 0.15) * 1.75, 0.0, 1.0)
			var a: int = 0
			var r: int = 16
			var g: int = 13
			var b: int = 11
			if eff_d < 0.94:
				var edge_fade: float = clampf((0.94 - eff_d) / 0.39, 0.0, 1.0)
				var core: float = clampf((0.52 - eff_d) / 0.52, 0.0, 1.0)
				var ring: float = clampf((eff_d - 0.32) / 0.23, 0.0, 1.0) * clampf((0.85 - eff_d) / 0.30, 0.0, 1.0)
				r = clampi(int((0.06 + ring * 0.24) * 255.0), 0, 255)
				g = clampi(int((0.05 + ring * 0.14) * 255.0), 0, 255)
				b = clampi(int((0.045 + ring * 0.08) * 255.0), 0, 255)
				a = clampi(int((core * 0.88 + ring * 0.45) * edge_fade * 255.0), 0, 255)
			bytes[idx] = r
			bytes[idx + 1] = g
			bytes[idx + 2] = b
			bytes[idx + 3] = a
			idx += 4
	return _finalize(size, bytes, true)
