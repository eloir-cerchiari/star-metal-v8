class_name VehicleMeshes
extends RefCounted

# Procedural low-poly-modern PBR vehicle rig builder & zero-allocation state sync.
# Convention: -Z forward, +X right, +Y up. Wheels rest precisely at y = 0 in Car Mode.

const PROP_MORPH: StringName = &"morph_t"
const PROP_ROLL_TIMER: StringName = &"barrel_roll_timer"
const PROP_HIT_FLASH: StringName = &"hit_flash"
const PROP_BOOSTING: StringName = &"boosting"
const PROP_IS_BOOSTING: StringName = &"is_boosting"
const PROP_BOOST_TIMER: StringName = &"boost_timer"
const PROP_LINEAR_VELOCITY: StringName = &"linear_velocity"
const PROP_VELOCITY: StringName = &"velocity"
const PROP_SPEED_FWD: StringName = &"speed_fwd"
const PROP_SPEED: StringName = &"speed"
const PROP_HP: StringName = &"hp"
const PROP_MAX_HP: StringName = &"max_hp"

static var _shared_mats: Dictionary = {}
static var _glb_cache: Dictionary = {}

const GLB_BY_ID: Dictionary = {
	"fox78": "res://assets/models/fox78.glb",
	"sweetwing": "res://assets/models/sweetwing.glb",
	"coyotev8": "res://assets/models/coyotev8.glb",
	"wolfzero": "res://assets/models/wolfzero.glb",
	"darkminion": "res://assets/models/darkminion.glb",
}

const GLB_BY_SHAPE: Dictionary = {
	"arwing": "res://assets/models/fox78.glb",
	"van": "res://assets/models/sweetwing.glb",
	"muscle": "res://assets/models/coyotev8.glb",
	"wolf": "res://assets/models/wolfzero.glb",
	"boss": "res://assets/models/darkminion.glb",
}


static func precache_all() -> void:
	for k: String in GLB_BY_ID.keys():
		var path: String = GLB_BY_ID[k]
		if not _glb_cache.has(path) and ResourceLoader.exists(path):
			var res: Resource = ResourceLoader.load(path)
			if res is PackedScene:
				_glb_cache[path] = res


static func _get_glb_scene(spec_id: String, shape: String, is_boss: bool) -> PackedScene:
	var path: String = ""
	if is_boss or shape == "boss":
		path = GLB_BY_ID["darkminion"]
	elif GLB_BY_ID.has(spec_id):
		path = GLB_BY_ID[spec_id]
	elif GLB_BY_SHAPE.has(shape):
		path = GLB_BY_SHAPE[shape]
	if path.is_empty():
		return null
	if _glb_cache.has(path):
		return _glb_cache[path] as PackedScene
	if ResourceLoader.exists(path):
		var res: Resource = ResourceLoader.load(path)
		if res is PackedScene:
			_glb_cache[path] = res
			return res as PackedScene
	return null


static func _get_shared_mat(key: StringName, factory: Callable) -> StandardMaterial3D:
	if _shared_mats.has(key):
		var cached: Variant = _shared_mats[key]
		if cached is StandardMaterial3D:
			return cached as StandardMaterial3D
	var created: StandardMaterial3D = factory.call() as StandardMaterial3D
	_shared_mats[key] = created
	return created


static func _get_shared_flame_mat(col: Color, alpha: float) -> StandardMaterial3D:
	var key: StringName = StringName("flame_%d_%d_%d_%d" % [int(round(col.r * 255.0)), int(round(col.g * 255.0)), int(round(col.b * 255.0)), int(round(alpha * 100.0))])
	if _shared_mats.has(key):
		return _shared_mats[key] as StandardMaterial3D
	var m: StandardMaterial3D = _make_flame_mat(col, alpha)
	_shared_mats[key] = m
	return m


static func _get_shared_emissive_mat(col: Color, energy: float) -> StandardMaterial3D:
	var key: StringName = StringName("em_%d_%d_%d_%d" % [int(round(col.r * 255.0)), int(round(col.g * 255.0)), int(round(col.b * 255.0)), int(round(energy * 10.0))])
	if _shared_mats.has(key):
		return _shared_mats[key] as StandardMaterial3D
	var m: StandardMaterial3D = _make_emissive_mat(col, energy)
	_shared_mats[key] = m
	return m


static func _collect_nodes_recursive(node: Node, out: Array[Node]) -> void:
	out.append(node)
	for ch: Node in node.get_children():
		_collect_nodes_recursive(ch, out)


static func _attach_glb_flame_cone(
	parent: Node3D,
	pos: Vector3,
	nozzle_r: float,
	flame_len: float,
	outer_col: Color,
	inner_col: Color,
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3]
) -> void:
	var flame_root: Node3D = Node3D.new()
	flame_root.position = pos
	parent.add_child(flame_root)
	var outer_mat: StandardMaterial3D = _get_shared_flame_mat(outer_col, 0.76)
	var inner_mat: StandardMaterial3D = _get_shared_flame_mat(inner_col, 0.94)
	_add_cyl(flame_root, 0.0, nozzle_r * 0.85, flame_len, 8, Vector3(0.0, 0.0, flame_len * 0.5), outer_mat, Vector3(90.0, 0.0, 0.0), true)
	_add_cyl(flame_root, 0.0, nozzle_r * 0.46, flame_len * 0.65, 6, Vector3(0.0, 0.0, flame_len * 0.32), inner_mat, Vector3(90.0, 0.0, 0.0), true)
	thruster_nodes.append(flame_root)
	thruster_base_scale.append(Vector3.ONE)


static func build_rig(spec: Dictionary, is_boss: bool = false) -> Node3D:
	var spec_id: String = String(spec.get("id", "craft"))
	var shape: String = "boss" if is_boss else String(spec.get("shape", "arwing"))

	var rig: Node3D = Node3D.new()
	rig.name = "VehicleRig_" + spec_id

	var body_root: Node3D = null
	var wheel_pivots: Array[Node3D] = []
	var wheel_base_pos: Array[Vector3] = []
	var wheel_sides: Array[float] = []
	var wheel_spinners: Array[Node3D] = []
	var wheel_radii: Array[float] = []
	var wing_pivots: Array[Node3D] = []
	var wing_sides: Array[float] = []
	var thruster_nodes: Array[Node3D] = []
	var thruster_base_scale: Array[Vector3] = []
	var clown_flames: Array[Node3D] = []

	var siren_red_mat: StandardMaterial3D = null
	var siren_cyan_mat: StandardMaterial3D = null
	var boss_cores_mat: StandardMaterial3D = null
	var boss_turret: Node3D = null

	var hit_mats: Array[StandardMaterial3D] = []
	var hit_base_emissive: Array[Color] = []
	var hit_base_energy: Array[float] = []

	var glb_scene: PackedScene = _get_glb_scene(spec_id, shape, is_boss)
	if glb_scene != null:
		var inst: Node3D = glb_scene.instantiate() as Node3D
		inst.name = "GLBScene"
		rig.add_child(inst)
		var found_body: Node3D = inst.find_child("BodyRoot", true, false) as Node3D
		body_root = found_body if found_body != null else inst

		var all_nodes: Array[Node] = []
		_collect_nodes_recursive(body_root, all_nodes)

		# Isolate per-rig animated materials (hit-flash paint, boss cores, sirens)
		var dup_map: Dictionary = {}
		for n: Node in all_nodes:
			if n is MeshInstance3D:
				var mi: MeshInstance3D = n as MeshInstance3D
				var mesh_res: Mesh = mi.mesh
				if mesh_res == null:
					continue
				for s: int in range(mesh_res.get_surface_count()):
					var src_mat: Material = mi.get_active_material(s)
					if not (src_mat is BaseMaterial3D):
						continue
					var bm: BaseMaterial3D = src_mat as BaseMaterial3D
					var mname: String = bm.resource_name
					var needs_dup: bool = mname.begins_with("Mat_Paint") or mname == "Mat_BossCore" or mname == "Mat_SirenRed" or mname == "Mat_SirenCyan"
					if needs_dup:
						var key_id: int = bm.get_instance_id()
						var dmat: StandardMaterial3D = null
						if dup_map.has(key_id):
							dmat = dup_map[key_id] as StandardMaterial3D
						else:
							dmat = bm.duplicate() as StandardMaterial3D
							dup_map[key_id] = dmat
							if mname.begins_with("Mat_Paint"):
								hit_mats.append(dmat)
								hit_base_emissive.append(dmat.emission)
								hit_base_energy.append(dmat.emission_energy_multiplier if dmat.emission_enabled else 0.0)
							elif mname == "Mat_BossCore":
								boss_cores_mat = dmat
							elif mname == "Mat_SirenRed":
								siren_red_mat = dmat
							elif mname == "Mat_SirenCyan":
								siren_cyan_mat = dmat
						mi.set_surface_override_material(s, dmat)

		# Bind named animated pivots (Wheels, Wings, Turret, Flames, Thrusters)
		var thruster_markers: Array[Node3D] = []
		for n: Node in all_nodes:
			if not (n is Node3D):
				continue
			var n3: Node3D = n as Node3D
			var nm: String = n3.name
			if nm.begins_with("Wheel_") and not nm.ends_with("_Spin") and not nm.ends_with("_Geo") and not nm.contains("_Tire") and not nm.contains("_Rim") and not nm.contains("_Hub") and not nm.contains("_Spokes") and not nm.contains("_Treads") and not nm.contains("_Hover"):
				var side: float = -1.0 if nm.ends_with("L") else 1.0
				var spinner: Node3D = n3
				for ch: Node in n3.get_children():
					if ch is Node3D and ch.name.contains("Spin"):
						spinner = ch as Node3D
						break
				wheel_pivots.append(n3)
				wheel_base_pos.append(n3.position)
				wheel_sides.append(side)
				wheel_spinners.append(spinner)
				wheel_radii.append(maxf(n3.position.y, 0.35))
			elif nm == "Wing_L" or nm == "Wing_R":
				wing_pivots.append(n3)
				wing_sides.append(-1.0 if nm == "Wing_L" else 1.0)
			elif nm == "Turret":
				if is_boss or shape == "boss":
					boss_turret = n3
			elif nm.begins_with("Flame_") and not nm.ends_with("_Geo") and not nm.ends_with("_Out") and not nm.ends_with("_In"):
				clown_flames.append(n3)
			elif nm.begins_with("Thruster_"):
				thruster_markers.append(n3)

		# Attach flickering additive plasma exhaust cones at each Blender Thruster_* marker
		var outer_col: Color = Color(0.22, 0.88, 1.0)
		var inner_col: Color = Color(0.95, 1.0, 1.0)
		var nozzle_r: float = 0.32
		var flame_len: float = 2.65
		if shape == "van":
			outer_col = Color(1.0, 0.48, 0.08)
			inner_col = Color(1.0, 0.94, 0.65)
			nozzle_r = 0.42
			flame_len = 2.95
		elif shape == "muscle":
			outer_col = Color(1.0, 0.56, 0.10)
			inner_col = Color(1.0, 0.95, 0.72)
			nozzle_r = 0.34
			flame_len = 2.75
		elif shape == "wolf":
			outer_col = Color(0.28, 0.88, 1.0)
			inner_col = Color(1.0, 0.92, 0.98)
			nozzle_r = 0.24
			flame_len = 2.35
		elif is_boss or shape == "boss":
			outer_col = Color(1.0, 0.18, 0.14)
			inner_col = Color(1.0, 0.88, 0.45)
			nozzle_r = 1.30
			flame_len = 7.40

		for idx: int in range(thruster_markers.size()):
			var tm: Node3D = thruster_markers[idx]
			var oc: Color = outer_col
			if shape == "wolf" and (idx % 2 == 0):
				oc = Color(1.0, 0.16, 0.34)
			_attach_glb_flame_cone(body_root, tm.position, nozzle_r, flame_len, oc, inner_col, thruster_nodes, thruster_base_scale)
	else:
		# Procedural fallback if GLB is unavailable
		var tex_all: Dictionary = ProceduralTextures.get_all()
		var hull_tex: ImageTexture = tex_all["hull"]
		var body_color: Color = spec.get("body_color", Color(0.92, 0.94, 0.97))
		var accent_color: Color = spec.get("accent_color", Color(0.12, 0.48, 0.92))
		var trim_color: Color = spec.get("trim_color", Color(1.0, 0.65, 0.16))

		var mat_body: StandardMaterial3D = _make_paint_mat(body_color, hull_tex, 0.28, 0.30, 0.72)
		var mat_accent: StandardMaterial3D = _make_paint_mat(accent_color, hull_tex, 0.34, 0.28, 0.65)
		var mat_trim: StandardMaterial3D = _make_paint_mat(trim_color, hull_tex, 0.42, 0.26, 0.55)
		var mat_dark: StandardMaterial3D = _get_shared_mat(&"dark", func() -> StandardMaterial3D: return _make_metal_mat(Color(0.13, 0.14, 0.17), 0.72, 0.46))
		var mat_chrome: StandardMaterial3D = _get_shared_mat(&"chrome", func() -> StandardMaterial3D: return _make_metal_mat(Color(0.86, 0.89, 0.94), 0.95, 0.16))
		var mat_tire: StandardMaterial3D = _get_shared_mat(&"tire", func() -> StandardMaterial3D: return _make_metal_mat(Color(0.10, 0.10, 0.12), 0.05, 0.88))
		var mat_glass: StandardMaterial3D = _get_shared_mat(&"glass_wolf", func() -> StandardMaterial3D: return _make_glass_mat(Color(0.75, 0.14, 0.22), Color(0.95, 0.22, 0.30))) if shape == "wolf" else _get_shared_mat(&"glass_std", func() -> StandardMaterial3D: return _make_glass_mat(Color(0.08, 0.56, 0.90), Color(0.12, 0.72, 1.0)))
		var mat_em_cyan: StandardMaterial3D = _get_shared_emissive_mat(Color(0.28, 0.92, 1.0), 2.8)
		var mat_em_amber: StandardMaterial3D = _get_shared_emissive_mat(Color(1.0, 0.70, 0.18), 2.4)
		var mat_em_red: StandardMaterial3D = _get_shared_emissive_mat(Color(1.0, 0.18, 0.22), 2.8)
		var mat_headlight: StandardMaterial3D = _get_shared_emissive_mat(Color(1.0, 0.94, 0.76), 3.0)

		body_root = Node3D.new()
		body_root.name = "BodyRoot"
		rig.add_child(body_root)

		hit_mats = [mat_body, mat_accent, mat_trim]
		hit_base_emissive = [mat_body.emission, mat_accent.emission, mat_trim.emission]
		hit_base_energy = [mat_body.emission_energy_multiplier, mat_accent.emission_energy_multiplier, mat_trim.emission_energy_multiplier]

		match shape:
			"van":
				siren_red_mat = _make_emissive_mat(Color(1.0, 0.16, 0.20), 3.4)
				siren_cyan_mat = _make_emissive_mat(Color(0.20, 0.90, 1.0), 3.4)
				_build_van(body_root, mat_body, mat_accent, mat_trim, mat_dark, mat_chrome, mat_glass, mat_headlight, mat_em_red, mat_em_amber, siren_red_mat, siren_cyan_mat, mat_tire, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii, wing_pivots, wing_sides, thruster_nodes, thruster_base_scale, clown_flames)
			"muscle":
				_build_muscle(body_root, mat_body, mat_accent, mat_trim, mat_dark, mat_chrome, mat_glass, mat_headlight, mat_em_red, mat_em_amber, mat_tire, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii, wing_pivots, wing_sides, thruster_nodes, thruster_base_scale)
			"wolf":
				_build_wolf(body_root, mat_body, mat_accent, mat_trim, mat_dark, mat_chrome, mat_glass, mat_headlight, mat_em_cyan, mat_em_red, mat_tire, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii, wing_pivots, wing_sides, thruster_nodes, thruster_base_scale)
			"boss":
				boss_cores_mat = _make_emissive_mat(Color(1.0, 0.18, 0.22), 3.6)
				boss_turret = _build_boss(body_root, mat_body, mat_accent, mat_trim, mat_dark, mat_chrome, mat_em_amber, boss_cores_mat, mat_tire, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii, wing_pivots, wing_sides, thruster_nodes, thruster_base_scale)
			_:
				_build_arwing(body_root, mat_body, mat_accent, mat_trim, mat_dark, mat_chrome, mat_glass, mat_headlight, mat_em_cyan, mat_em_amber, mat_em_red, mat_tire, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii, wing_pivots, wing_sides, thruster_nodes, thruster_base_scale)

		_merge_child_meshes(body_root)
		for wp: Node3D in wing_pivots:
			_merge_child_meshes(wp)
		for sp: Node3D in wheel_spinners:
			_merge_child_meshes(sp)
		for wp_w: Node3D in wheel_pivots:
			_merge_child_meshes(wp_w)
		if boss_turret != null:
			_merge_child_meshes(boss_turret)
		var clown_t: Node3D = body_root.get_node_or_null("ClownTurret") as Node3D
		if clown_t != null:
			_merge_child_meshes(clown_t)

	# Translucent cyan Barrel Roll Shield (disabled by default for zero idle cost).
	var shield_radius: float = 14.5 if is_boss or shape == "boss" else 4.25
	var shield_y: float = 4.6 if is_boss or shape == "boss" else 1.2
	var shield_root: Node3D = Node3D.new()
	shield_root.name = "BarrelRollShield"
	shield_root.position = Vector3(0.0, shield_y, 0.0)
	shield_root.visible = false
	rig.add_child(shield_root)

	var shield_mat: StandardMaterial3D = StandardMaterial3D.new()
	shield_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shield_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shield_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	shield_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	shield_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	shield_mat.albedo_color = Color(0.24, 0.88, 1.0, 0.24)

	var shield_sphere: SphereMesh = SphereMesh.new()
	shield_sphere.radius = shield_radius
	shield_sphere.height = shield_radius * 2.0
	shield_sphere.radial_segments = 14
	shield_sphere.rings = 7
	var shield_mi: MeshInstance3D = MeshInstance3D.new()
	shield_mi.mesh = shield_sphere
	shield_mi.material_override = shield_mat
	shield_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shield_root.add_child(shield_mi)

	var shield_ring_mat: StandardMaterial3D = _get_shared_mat(&"shield_ring", func() -> StandardMaterial3D:
		var sm: StandardMaterial3D = StandardMaterial3D.new()
		sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		sm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		sm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		sm.albedo_color = Color(0.45, 0.96, 1.0, 0.72)
		return sm
	)

	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = shield_radius * 0.95
	torus.outer_radius = shield_radius * 1.02
	torus.rings = 20
	torus.ring_segments = 6

	var ring_a: MeshInstance3D = MeshInstance3D.new()
	ring_a.mesh = torus
	ring_a.material_override = shield_ring_mat
	ring_a.rotation_degrees = Vector3(28.0, 0.0, 18.0)
	ring_a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shield_root.add_child(ring_a)

	var ring_b: MeshInstance3D = MeshInstance3D.new()
	ring_b.mesh = torus
	ring_b.material_override = shield_ring_mat
	ring_b.rotation_degrees = Vector3(-34.0, 62.0, -24.0)
	ring_b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shield_root.add_child(ring_b)
	_merge_child_meshes(shield_root)

	var parts: Dictionary = {
		"body": body_root,
		"shape": shape,
		"is_glb": glb_scene != null,
		"wheels": wheel_pivots,
		"wheel_base_pos": wheel_base_pos,
		"wheel_sides": wheel_sides,
		"wheel_spinners": wheel_spinners,
		"wheel_radii": wheel_radii,
		"wings": wing_pivots,
		"wing_sides": wing_sides,
		"thrusters": thruster_nodes,
		"thruster_base_scale": thruster_base_scale,
		"shield": shield_root,
		"shield_mat": shield_mat,
		"hit_mats": hit_mats,
		"hit_base_emissive": hit_base_emissive,
		"hit_base_energy": hit_base_energy,
		"siren_red": siren_red_mat,
		"siren_cyan": siren_cyan_mat,
		"clown_flames": clown_flames,
		"boss_cores_mat": boss_cores_mat,
		"boss_turret": boss_turret,
		"wheel_spin_angle": 0.0,
		"is_boss": is_boss or shape == "boss",
		"last_hit_flash": -1.0,
	}
	rig.set_meta("parts", parts)
	rig.set_meta("preview_morph", 0.0)
	_apply_rig_state(parts, 0.0, 0.0, 0.0, 0.0, false, false, 0.0, 0.0)
	return rig


static func sync_rig(rig: Node3D, v: Node3D, dt: float, time: float) -> void:
	if rig == null or not rig.has_meta("parts"):
		return
	var parts: Dictionary = rig.get_meta("parts")
	if v == null:
		var pm: float = float(rig.get_meta("preview_morph", 0.0))
		_apply_rig_state(parts, pm, 0.0, 0.0, 14.0, false, false, dt, time)
		return
	var morph_t: float = clampf(_get_num(v, PROP_MORPH, float(rig.get_meta("preview_morph", 0.0))), 0.0, 1.0)
	var roll_timer: float = _get_num(v, PROP_ROLL_TIMER, 0.0)
	var hit_flash: float = clampf(_get_num(v, PROP_HIT_FLASH, 0.0), 0.0, 1.5)
	var spd: float = 0.0
	var lv_v: Variant = v.get(PROP_LINEAR_VELOCITY)
	if lv_v is Vector3:
		spd = (lv_v as Vector3).length()
	else:
		var vel_v: Variant = v.get(PROP_VELOCITY)
		if vel_v is Vector3:
			spd = (vel_v as Vector3).length()
		else:
			spd = absf(_get_num(v, PROP_SPEED_FWD, _get_num(v, PROP_SPEED, 0.0)))
	var boosting: bool = _get_bool(v, PROP_BOOSTING) or _get_bool(v, PROP_IS_BOOSTING) or _get_num(v, PROP_BOOST_TIMER, 0.0) > 0.01
	var hp_val: float = _get_num(v, PROP_HP, 100.0)
	var max_hp_val: float = maxf(_get_num(v, PROP_MAX_HP, 100.0), 1.0)
	var phase2: bool = bool(parts["is_boss"]) and (hp_val / max_hp_val) < 0.5
	_apply_rig_state(parts, morph_t, roll_timer, hit_flash, spd, boosting, phase2, dt, time)


static func sync_preview(rig: Node3D, morph_t: float, time: float) -> void:
	if rig == null or not rig.has_meta("parts"):
		return
	rig.set_meta("preview_morph", morph_t)
	var parts: Dictionary = rig.get_meta("parts")
	var clamped: float = clampf(morph_t, 0.0, 1.0)
	_apply_rig_state(parts, clamped, 0.0, 0.0, 18.0 * clamped + 8.0, false, false, 0.016, time)


static func _apply_rig_state(
	parts: Dictionary,
	morph_t: float,
	roll_timer: float,
	hit_flash: float,
	speed: float,
	boosting: bool,
	phase2: bool,
	dt: float,
	time: float
) -> void:
	var is_boss: bool = parts["is_boss"]
	var shape: String = String(parts.get("shape", "arwing"))
	var is_glb: bool = bool(parts.get("is_glb", false))
	var body_root: Node3D = parts["body"]
	if is_boss:
		body_root.position.y = sin(time * 1.4) * 0.16 * morph_t
	else:
		body_root.position.y = morph_t * 0.18 + sin(time * 3.1) * 0.05 * morph_t

	# Fold/retract wings sleekly in Car Mode (morph_t = 0) and unfold wide in Arwing Flight Mode (morph_t = 1).
	var wings: Array = parts["wings"]
	var wing_sides: Array = parts["wing_sides"]
	var wing_count: int = wings.size()
	for i: int in range(wing_count):
		var wp: Node3D = wings[i]
		var side: float = wing_sides[i]
		if is_boss:
			# Boss side turbo-nacelles tilt into hover/flight thrust vector
			wp.rotation = Vector3(lerpf(0.0, 0.14, morph_t), 0.0, side * lerpf(0.0, -0.06, morph_t))
		elif is_glb and shape == "van":
			# Sweet Wing: side rocket pods stay visible; stubby wings slide out cleanly on morph
			var sx: float = lerpf(0.28, 1.0, smoothstep(0.05, 0.92, morph_t))
			wp.scale = Vector3(sx, 1.0, 1.0)
			wp.rotation = Vector3(0.0, lerpf(side * -0.18, 0.0, morph_t), 0.0)
		elif is_glb and shape == "wolf":
			# Wolf-Zero: compact rear-swept aero fins in Car Mode -> full forward-swept stealth blades in Flight
			var ry: float = lerpf(side * -0.85, 0.0, morph_t)
			var sc: float = lerpf(0.42, 1.0, smoothstep(0.08, 0.90, morph_t))
			wp.rotation = Vector3(0.0, ry, lerpf(side * 0.10, 0.0, morph_t))
			wp.scale = Vector3(sc, 1.0, sc)
		elif is_glb:
			# FOX-78 & Coyote V8: wings tuck cleanly inside side mounts in Car Mode, deploy wide in Arwing Mode
			wp.visible = morph_t > 0.02
			var ry: float = lerpf(side * -1.10, 0.0, morph_t)
			var sx: float = lerpf(0.08, 1.0, smoothstep(0.04, 0.92, morph_t))
			wp.rotation = Vector3(0.0, ry, lerpf(side * 0.12, side * -0.03, morph_t))
			wp.scale = Vector3(sx, 1.0, lerpf(0.45, 1.0, morph_t))
		else:
			var ry: float = lerpf(side * -0.98, 0.0, morph_t)
			var rz: float = lerpf(side * 0.16, side * -0.04, morph_t)
			wp.rotation = Vector3(0.0, ry, rz)

	# Spin wheels in Car Mode and smoothly retract (or tilt into hover thrusters on Sweet Wing) as morph_t -> 1.
	var spin_angle: float = float(parts["wheel_spin_angle"])
	var wheels: Array = parts["wheels"]
	var wheel_base: Array = parts["wheel_base_pos"]
	var wheel_sides: Array = parts["wheel_sides"]
	var wheel_spinners: Array = parts["wheel_spinners"]
	var wheel_radii: Array = parts["wheel_radii"]
	var w_count: int = wheels.size()
	var retract: float = smoothstep(0.08, 0.92, morph_t)
	if w_count > 0:
		var avg_r: float = maxf(float(wheel_radii[0]), 0.25)
		spin_angle -= (speed / avg_r) * dt * (1.0 - retract * 0.75)
		if spin_angle < -TAU * 64.0:
			spin_angle += TAU * 64.0
		parts["wheel_spin_angle"] = spin_angle
	for i: int in range(w_count):
		var wp: Node3D = wheels[i]
		var base_p: Vector3 = wheel_base[i]
		var side: float = wheel_sides[i]
		if is_boss:
			wp.position = Vector3(base_p.x - side * retract * 1.15, base_p.y + retract * 0.9, base_p.z)
			wp.scale = Vector3(1.0, lerpf(1.0, 0.72, retract), 1.0)
		elif is_glb and shape == "van":
			# Sweet Wing Hover Jet Mode: monster wheels tilt horizontally outward to fire underside hover thrusters!
			wp.position = Vector3(base_p.x + side * retract * 0.12, base_p.y + retract * 0.18, base_p.z)
			wp.scale = Vector3.ONE
			wp.rotation.z = -side * retract * 1.24
		else:
			wp.position = Vector3(base_p.x - side * retract * 0.42, base_p.y + retract * 0.46, base_p.z)
			var ws: float = lerpf(1.0, 0.26, retract)
			wp.scale = Vector3(ws, ws, ws)
			wp.rotation.z = side * retract * 0.85
		var sp: Node3D = wheel_spinners[i]
		sp.rotation.x = spin_angle

	# Flickering additive plasma exhaust cones.
	var thrusters: Array = parts["thrusters"]
	var thr_scales: Array = parts["thruster_base_scale"]
	var t_count: int = thrusters.size()
	var throttle_fac: float = clampf(speed / 52.0, 0.28, 1.35)
	if boosting:
		throttle_fac += 0.95
	var mode_fac: float = lerpf(0.62, 1.32, morph_t)
	for i: int in range(t_count):
		var tn: Node3D = thrusters[i]
		var bs: Vector3 = thr_scales[i]
		var flicker: float = 0.88 + sin(time * 43.0 + float(i) * 2.3) * 0.14 + sin(time * 67.0 + float(i) * 1.7) * 0.08
		var len_mul: float = mode_fac * throttle_fac * flicker
		var rad_mul: float = lerpf(0.84, 1.12, morph_t) * (1.18 if boosting else 1.0)
		tn.scale = Vector3(bs.x * rad_mul, bs.y * rad_mul, bs.z * len_mul)

	# Sweet Wing roof sirens & clown mask multi-cone flame animation.
	var siren_red: StandardMaterial3D = parts["siren_red"]
	if siren_red != null:
		var siren_cyan: StandardMaterial3D = parts["siren_cyan"]
		var strobe: float = sin(time * 13.0)
		siren_red.emission_energy_multiplier = 4.8 if strobe > 0.0 else 0.7
		if siren_cyan != null:
			siren_cyan.emission_energy_multiplier = 4.8 if strobe <= 0.0 else 0.7

	var flames: Array = parts["clown_flames"]
	for i: int in range(flames.size()):
		var fl: Node3D = flames[i]
		var f_mul: float = 0.85 + sin(time * 21.0 + float(i) * 1.9) * 0.24 + cos(time * 14.0 + float(i)) * 0.12
		fl.scale = Vector3(0.92 + f_mul * 0.12, f_mul, 0.92 + f_mul * 0.12)
		fl.rotation.z = sin(time * 11.0 + float(i) * 2.4) * 0.14

	# Boss crimson reactor cores pulse faster in Phase 2 (<50% HP) + turret sweep.
	var boss_mat: StandardMaterial3D = parts["boss_cores_mat"]
	if boss_mat != null:
		var pulse_hz: float = 11.0 if phase2 else 3.2
		var p_val: float = sin(time * pulse_hz) * 0.5 + 0.5
		boss_mat.emission_energy_multiplier = lerpf(2.2, 6.2 if phase2 else 4.2, p_val)
	var bt: Node3D = parts["boss_turret"]
	if bt != null:
		bt.rotation.y = sin(time * (1.25 if phase2 else 0.65)) * 0.95

	# Barrel Roll Shield visibility & spin.
	var shield: Node3D = parts["shield"]
	var shield_on: bool = roll_timer > 0.04
	if shield.visible != shield_on:
		shield.visible = shield_on
	if shield_on:
		shield.rotation.y += dt * 4.6
		shield.rotation.z = sin(time * 14.0) * 0.16
		var sh_mat: StandardMaterial3D = parts["shield_mat"]
		sh_mat.albedo_color.a = clampf(0.18 + roll_timer * 0.22, 0.16, 0.34)

	# Hit-flash emissive pulse (cached to avoid redundant writes when unchanged).
	var last_flash: float = float(parts["last_hit_flash"])
	if absf(hit_flash - last_flash) > 0.004:
		parts["last_hit_flash"] = hit_flash
		var hmats: Array = parts["hit_mats"]
		var hbase_c: Array = parts["hit_base_emissive"]
		var hbase_e: Array = parts["hit_base_energy"]
		var f: float = clampf(hit_flash, 0.0, 1.0)
		for i: int in range(hmats.size()):
			var m: StandardMaterial3D = hmats[i]
			if f > 0.01:
				m.emission_enabled = true
				m.emission = (hbase_c[i] as Color).lerp(Color(1.0, 0.92, 0.78), f)
				m.emission_energy_multiplier = lerpf(float(hbase_e[i]), 3.8, f)
			else:
				var base_e: float = float(hbase_e[i])
				m.emission = hbase_c[i]
				m.emission_energy_multiplier = base_e
				m.emission_enabled = base_e > 0.01


static func _get_num(obj: Object, prop: StringName, fallback: float) -> float:
	var val: Variant = obj.get(prop)
	if val is float:
		return val
	if val is int:
		return float(val)
	return fallback


static func _get_bool(obj: Object, prop: StringName) -> bool:
	var val: Variant = obj.get(prop)
	if val is bool:
		return val
	return false


# =============================================================================
# MATERIAL FACTORIES
# =============================================================================

static func _make_paint_mat(col: Color, hull_tex: Texture2D, metallic: float, roughness: float, clearcoat: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.albedo_texture = hull_tex
	m.metallic = metallic
	m.roughness = roughness
	m.metallic_specular = 0.58
	m.clearcoat_enabled = clearcoat > 0.01
	m.clearcoat = clearcoat
	m.clearcoat_roughness = 0.22
	m.emission_enabled = false
	m.emission = Color.BLACK
	m.emission_energy_multiplier = 0.0
	return m


static func _make_metal_mat(col: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = metallic
	m.roughness = roughness
	return m


static func _make_glass_mat(col: Color, em_col: Color) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = 0.35
	m.roughness = 0.08
	m.metallic_specular = 0.9
	m.emission_enabled = true
	m.emission = em_col
	m.emission_energy_multiplier = 0.38
	return m


static func _make_emissive_mat(col: Color, energy: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	m.roughness = 0.22
	return m


static func _make_flame_mat(col: Color, alpha: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.albedo_color = Color(col.r, col.g, col.b, alpha)
	return m


# =============================================================================
# PRIMITIVE HELPERS
# =============================================================================

static func _is_non_shadow_mat(mat: Material) -> bool:
	if mat is StandardMaterial3D:
		var sm: StandardMaterial3D = mat as StandardMaterial3D
		if sm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
			return true
		if sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return true
		if sm.emission_enabled and sm.emission_energy_multiplier >= 0.35:
			return true
	return false


static func _merge_child_meshes(parent: Node3D) -> void:
	var groups: Dictionary = {}
	var children: Array[Node] = parent.get_children()
	for ch: Node in children:
		if not (ch is MeshInstance3D):
			continue
		var mi: MeshInstance3D = ch as MeshInstance3D
		if mi.mesh == null or mi.mesh.get_surface_count() != 1:
			continue
		var mat: Material = mi.material_override
		var key: String = "%d_%d" % [mat.get_instance_id() if mat != null else 0, int(mi.cast_shadow)]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(mi)

	for key: String in groups.keys():
		var list: Array = groups[key] as Array
		if list.size() < 2:
			continue
		var first_mi: MeshInstance3D = list[0] as MeshInstance3D
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var any_verts: bool = false
		for item: Variant in list:
			var mi: MeshInstance3D = item as MeshInstance3D
			var arrays: Array = mi.mesh.surface_get_arrays(0)
			if arrays.is_empty():
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if verts.is_empty():
				continue
			var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var has_norms: bool = norms.size() == verts.size()
			var has_uvs: bool = uvs.size() == verts.size()
			var xf: Transform3D = mi.transform
			var n_basis: Basis = xf.basis.inverse().transposed()
			if indices.size() > 0:
				for idx: int in indices:
					if has_norms:
						st.set_normal((n_basis * norms[idx]).normalized())
					if has_uvs:
						st.set_uv(uvs[idx])
					st.add_vertex(xf * verts[idx])
			else:
				for vi: int in range(verts.size()):
					if has_norms:
						st.set_normal((n_basis * norms[vi]).normalized())
					if has_uvs:
						st.set_uv(uvs[vi])
					st.add_vertex(xf * verts[vi])
			any_verts = true

		if not any_verts:
			continue
		var combined: MeshInstance3D = MeshInstance3D.new()
		combined.name = "Merged_" + key
		combined.mesh = st.commit()
		combined.material_override = first_mi.material_override
		combined.cast_shadow = first_mi.cast_shadow
		parent.add_child(combined)
		for item: Variant in list:
			var old_mi: MeshInstance3D = item as MeshInstance3D
			parent.remove_child(old_mi)
			old_mi.free()


static func _add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, no_shadow: bool = false) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	var max_dim: float = maxf(size.x, maxf(size.y, size.z))
	if no_shadow or max_dim < 0.72 or _is_non_shadow_mat(mat):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _add_cyl(parent: Node3D, r_top: float, r_bot: float, h: float, segs: int, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, glow_only: bool = false) -> MeshInstance3D:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = r_top
	mesh.bottom_radius = r_bot
	mesh.height = h
	mesh.radial_segments = segs
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	if glow_only or (maxf(r_top, r_bot) < 0.20 and h < 2.2) or _is_non_shadow_mat(mat):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _add_sphere(parent: Node3D, r: float, pos: Vector3, scale_v: Vector3, mat: Material, glow_only: bool = false) -> MeshInstance3D:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = r
	mesh.height = r * 2.0
	mesh.radial_segments = 12
	mesh.rings = 6
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.scale = scale_v
	if glow_only or r < 0.45 or _is_non_shadow_mat(mat):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _add_wing_panel(
	parent: Node3D,
	side: float,
	root_z_front: float,
	root_z_back: float,
	tip_z_front: float,
	tip_z_back: float,
	span: float,
	root_h: float,
	tip_h: float,
	tip_y: float,
	mat: Material
) -> MeshInstance3D:
	var x0: float = 0.0
	var x1: float = side * span
	var rht: float = root_h * 0.5
	var tht: float = tip_h * 0.5
	# 8 corners of a swept tapered airfoil slab.
	var p0: Vector3 = Vector3(x0, rht, root_z_front)
	var p1: Vector3 = Vector3(x0, rht, root_z_back)
	var p2: Vector3 = Vector3(x1, tip_y + tht, tip_z_front)
	var p3: Vector3 = Vector3(x1, tip_y + tht, tip_z_back)
	var p4: Vector3 = Vector3(x0, -rht, root_z_front)
	var p5: Vector3 = Vector3(x0, -rht, root_z_back)
	var p6: Vector3 = Vector3(x1, tip_y - tht, tip_z_front)
	var p7: Vector3 = Vector3(x1, tip_y - tht, tip_z_back)

	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var flip: bool = side < 0.0
	_emit_quad(st, p0, p2, p3, p1, flip) # Top
	_emit_quad(st, p5, p7, p6, p4, flip) # Bottom
	_emit_quad(st, p0, p4, p6, p2, flip) # Leading edge
	_emit_quad(st, p3, p7, p5, p1, flip) # Trailing edge
	_emit_quad(st, p2, p6, p7, p3, flip) # Tip
	_emit_quad(st, p1, p5, p4, p0, flip) # Root
	st.generate_normals()
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _emit_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, flip: bool) -> void:
	if flip:
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(a)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(d)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(c)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(a)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(c)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(b)
	else:
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(a)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(b)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(c)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(a)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(c)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(d)


static func _add_wheel(
	parent: Node3D,
	pos: Vector3,
	side: float,
	radius: float,
	width: float,
	mat_tire: Material,
	mat_rim: Material,
	mat_accent: Material,
	wheel_pivots: Array[Node3D],
	wheel_base_pos: Array[Vector3],
	wheel_sides: Array[float],
	wheel_spinners: Array[Node3D],
	wheel_radii: Array[float]
) -> void:
	var pivot: Node3D = Node3D.new()
	pivot.position = pos
	parent.add_child(pivot)

	var spinner: Node3D = Node3D.new()
	pivot.add_child(spinner)

	_add_cyl(spinner, radius, radius, width, 12, Vector3.ZERO, mat_tire, Vector3(0.0, 0.0, 90.0))
	_add_cyl(spinner, radius * 0.62, radius * 0.62, width + 0.05, 8, Vector3.ZERO, mat_rim, Vector3(0.0, 0.0, 90.0), true)
	_add_box(spinner, Vector3(width + 0.08, radius * 0.16, radius * 1.12), Vector3.ZERO, mat_accent, Vector3.ZERO, true)
	_add_box(spinner, Vector3(width + 0.08, radius * 1.12, radius * 0.16), Vector3.ZERO, mat_accent, Vector3.ZERO, true)

	wheel_pivots.append(pivot)
	wheel_base_pos.append(pos)
	wheel_sides.append(side)
	wheel_spinners.append(spinner)
	wheel_radii.append(radius)


static func _add_thruster(
	parent: Node3D,
	pos: Vector3,
	nozzle_r: float,
	flame_len: float,
	mat_nozzle: Material,
	outer_col: Color,
	inner_col: Color,
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3]
) -> void:
	_add_cyl(parent, nozzle_r * 1.05, nozzle_r * 0.88, nozzle_r * 1.15, 10, pos, mat_nozzle, Vector3(90.0, 0.0, 0.0), true)
	var glow_ring: Material = _get_shared_emissive_mat(outer_col, 3.2)
	_add_cyl(parent, nozzle_r * 0.80, nozzle_r * 0.80, 0.10, 10, pos + Vector3(0.0, 0.0, nozzle_r * 0.56), glow_ring, Vector3(90.0, 0.0, 0.0), true)

	var flame_root: Node3D = Node3D.new()
	flame_root.position = pos + Vector3(0.0, 0.0, nozzle_r * 0.54)
	parent.add_child(flame_root)

	# Cylinder top_radius=0 rotated +90 deg X points sharp cone tip straight aft (+Z).
	var outer_mat: StandardMaterial3D = _get_shared_flame_mat(outer_col, 0.72)
	var inner_mat: StandardMaterial3D = _get_shared_flame_mat(inner_col, 0.92)
	_add_cyl(flame_root, 0.0, nozzle_r * 0.80, flame_len, 8, Vector3(0.0, 0.0, flame_len * 0.5), outer_mat, Vector3(90.0, 0.0, 0.0), true)
	_add_cyl(flame_root, 0.0, nozzle_r * 0.44, flame_len * 0.64, 6, Vector3(0.0, 0.0, flame_len * 0.32), inner_mat, Vector3(90.0, 0.0, 0.0), true)

	thruster_nodes.append(flame_root)
	thruster_base_scale.append(Vector3.ONE)


# =============================================================================
# VEHICLE 1: FOX-78 ARWING
# =============================================================================

static func _build_arwing(
	root: Node3D,
	mat_body: Material,
	mat_accent: Material,
	mat_trim: Material,
	mat_dark: Material,
	mat_chrome: Material,
	mat_glass: Material,
	mat_headlight: Material,
	mat_em_cyan: Material,
	mat_em_amber: Material,
	mat_em_red: Material,
	mat_tire: Material,
	wheel_pivots: Array[Node3D],
	wheel_base_pos: Array[Vector3],
	wheel_sides: Array[float],
	wheel_spinners: Array[Node3D],
	wheel_radii: Array[float],
	wing_pivots: Array[Node3D],
	wing_sides: Array[float],
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3]
) -> void:
	# Grounded wheels at y = 0 (radius = 0.50, center y = 0.50).
	_add_wheel(root, Vector3(-1.38, 0.50, -1.62), -1.0, 0.50, 0.52, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.38, 0.50, -1.62), 1.0, 0.50, 0.52, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(-1.44, 0.50, 1.48), -1.0, 0.50, 0.62, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.44, 0.50, 1.48), 1.0, 0.50, 0.62, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)

	# Sleek armored belly & core fuselage.
	_add_box(root, Vector3(1.92, 0.56, 3.85), Vector3(0.0, 0.72, 0.25), mat_dark)
	_add_box(root, Vector3(2.08, 0.52, 3.45), Vector3(0.0, 0.94, 0.30), mat_body)
	# Sharp pointed Arwing nose cone pointing forward (-Z).
	_add_cyl(root, 0.08, 0.76, 3.10, 4, Vector3(0.0, 0.88, -2.35), mat_body, Vector3(-90.0, 45.0, 0.0))
	_add_box(root, Vector3(0.54, 0.14, 1.85), Vector3(0.0, 1.08, -2.20), mat_accent, Vector3(10.0, 0.0, 0.0))
	_add_box(root, Vector3(1.18, 0.20, 1.15), Vector3(0.0, 0.64, -2.05), mat_accent)
	# Nose tip amber trim spike.
	_add_cyl(root, 0.0, 0.14, 0.52, 4, Vector3(0.0, 0.88, -3.98), mat_trim, Vector3(-90.0, 45.0, 0.0))

	# Sleek cyan-tinted glass canopy.
	_add_sphere(root, 0.74, Vector3(0.0, 1.24, -0.35), Vector3(0.86, 0.52, 1.85), mat_glass)
	_add_box(root, Vector3(0.10, 0.22, 1.25), Vector3(0.0, 1.48, -0.58), mat_accent, Vector3(-16.0, 0.0, 0.0))
	# Dorsal spine & twin side intake shoulders.
	_add_box(root, Vector3(0.88, 0.42, 2.05), Vector3(0.0, 1.28, 1.25), mat_body)
	_add_box(root, Vector3(0.52, 0.24, 1.75), Vector3(0.0, 1.50, 1.38), mat_accent)

	for side: float in [-1.0, 1.0]:
		# Shoulder intake scoop + amber glowing vent.
		_add_box(root, Vector3(0.56, 0.46, 1.85), Vector3(side * 1.12, 0.96, 0.35), mat_accent)
		_add_box(root, Vector3(0.36, 0.24, 0.12), Vector3(side * 1.12, 0.96, -0.60), mat_em_amber)
		# Headlights & tail strip.
		_add_box(root, Vector3(0.30, 0.13, 0.14), Vector3(side * 0.78, 0.78, -2.18), mat_headlight, Vector3(0.0, side * 14.0, 0.0))
		_add_box(root, Vector3(0.46, 0.12, 0.12), Vector3(side * 0.72, 1.16, 2.08), mat_em_red)

		# Twin folding Star Fox G-Diffuser wings (pivot folds sleekly backward along rear flanks).
		var wp: Node3D = Node3D.new()
		wp.name = "WingPivot_" + ("R" if side > 0.0 else "L")
		wp.position = Vector3(side * 1.02, 0.98, 0.42)
		root.add_child(wp)

		_add_wing_panel(wp, side, -0.95, 1.25, 0.15, 1.45, 3.35, 0.24, 0.09, -0.06, mat_body)
		_add_wing_panel(wp, side, -0.35, 0.72, 0.32, 1.12, 2.55, 0.28, 0.12, 0.02, mat_accent)
		# Angled iconic blue G-Diffuser vertical fin.
		var fin: MeshInstance3D = _add_box(wp, Vector3(0.14, 1.08, 1.65), Vector3(side * 1.08, 0.46, 0.58), mat_accent, Vector3(14.0, side * 6.0, side * -22.0))
		fin.name = "GDiffuserFin"
		_add_box(wp, Vector3(0.16, 0.18, 0.95), Vector3(side * 1.16, 0.85, 0.78), mat_trim, Vector3(14.0, side * 6.0, side * -22.0))
		# Wingtip laser cannon + glowing cyan muzzle ring.
		_add_cyl(wp, 0.13, 0.15, 2.25, 8, Vector3(side * 3.18, -0.04, 0.25), mat_dark, Vector3(90.0, 0.0, 0.0))
		_add_cyl(wp, 0.16, 0.16, 0.18, 8, Vector3(side * 3.18, -0.04, -0.82), mat_em_cyan, Vector3(90.0, 0.0, 0.0), true)

		wing_pivots.append(wp)
		wing_sides.append(side)

		# Twin rear glowing jet nozzles.
		_add_thruster(root, Vector3(side * 0.66, 0.92, 2.22), 0.34, 2.65, mat_dark, Color(0.22, 0.85, 1.0), Color(0.95, 1.0, 1.0), thruster_nodes, thruster_base_scale)


# =============================================================================
# VEHICLE 2: SWEET WING (ARMORED ICE CREAM VAN)
# =============================================================================

static func _build_van(
	root: Node3D,
	mat_body: Material,
	mat_accent: Material,
	mat_trim: Material,
	mat_dark: Material,
	mat_chrome: Material,
	mat_glass: Material,
	mat_headlight: Material,
	mat_em_red: Material,
	mat_em_amber: Material,
	siren_red_mat: Material,
	siren_cyan_mat: Material,
	mat_tire: Material,
	wheel_pivots: Array[Node3D],
	wheel_base_pos: Array[Vector3],
	wheel_sides: Array[float],
	wheel_spinners: Array[Node3D],
	wheel_radii: Array[float],
	wing_pivots: Array[Node3D],
	wing_sides: Array[float],
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3],
	clown_flames: Array[Node3D]
) -> void:
	# Grounded heavy van wheels at y = 0 (radius = 0.56).
	_add_wheel(root, Vector3(-1.38, 0.56, -1.72), -1.0, 0.56, 0.58, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.38, 0.56, -1.72), 1.0, 0.56, 0.58, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(-1.44, 0.56, 1.66), -1.0, 0.56, 0.66, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.44, 0.56, 1.66), 1.0, 0.56, 0.66, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)

	# Armored striped box van body.
	_add_box(root, Vector3(2.44, 0.54, 5.10), Vector3(0.0, 0.72, 0.02), mat_dark)
	_add_box(root, Vector3(2.48, 1.56, 4.92), Vector3(0.0, 1.72, 0.14), mat_body)
	# Bold red racing & awning stripes.
	_add_box(root, Vector3(2.54, 0.34, 4.98), Vector3(0.0, 1.48, 0.14), mat_accent)
	_add_box(root, Vector3(2.54, 0.14, 4.98), Vector3(0.0, 1.72, 0.14), mat_trim)
	_add_box(root, Vector3(2.54, 0.24, 3.60), Vector3(0.0, 2.38, 0.68), mat_accent)
	# Sloped front nose & armored visor windshield.
	_add_box(root, Vector3(2.40, 0.76, 1.05), Vector3(0.0, 1.24, -2.35), mat_body, Vector3(12.0, 0.0, 0.0))
	_add_box(root, Vector3(2.14, 0.68, 0.18), Vector3(0.0, 2.02, -2.18), mat_glass, Vector3(-22.0, 0.0, 0.0))
	_add_box(root, Vector3(2.22, 0.10, 0.24), Vector3(0.0, 2.08, -2.28), mat_dark, Vector3(-22.0, 0.0, 0.0))

	# Heavy steel wedge plow bumper.
	_add_box(root, Vector3(2.72, 0.66, 0.75), Vector3(0.0, 0.56, -2.85), mat_dark, Vector3(24.0, 0.0, 0.0))
	_add_box(root, Vector3(2.78, 0.16, 0.26), Vector3(0.0, 0.30, -3.22), mat_trim)
	for s_i: int in range(-2, 3):
		_add_box(root, Vector3(0.16, 0.34, 0.32), Vector3(float(s_i) * 0.54, 0.50, -3.20), mat_chrome, Vector3(32.0, 0.0, 0.0))

	# Roof siren lightbar (red/cyan alternating strobe).
	_add_box(root, Vector3(1.52, 0.12, 0.32), Vector3(0.0, 2.58, -1.15), mat_dark)
	_add_box(root, Vector3(0.54, 0.22, 0.28), Vector3(-0.46, 2.70, -1.15), siren_red_mat)
	_add_box(root, Vector3(0.54, 0.22, 0.28), Vector3(0.46, 2.70, -1.15), siren_cyan_mat)

	# Iconic stylized FLAMING CLOWN-MASK rooftop turret!
	var turret: Node3D = Node3D.new()
	turret.name = "ClownTurret"
	turret.position = Vector3(0.0, 2.70, 0.45)
	root.add_child(turret)

	var mat_clown_white: StandardMaterial3D = _get_shared_mat(&"clown_white", func() -> StandardMaterial3D: return _make_paint_mat(Color(0.97, 0.94, 0.90), null, 0.08, 0.35, 0.4))
	var mat_clown_eye: StandardMaterial3D = _get_shared_emissive_mat(Color(1.0, 0.92, 0.15), 4.2)
	var mat_clown_nose: StandardMaterial3D = _get_shared_emissive_mat(Color(1.0, 0.12, 0.18), 3.8)
	var mat_hair_red: StandardMaterial3D = _get_shared_mat(&"clown_hair", func() -> StandardMaterial3D: return _make_paint_mat(Color(0.86, 0.12, 0.18), null, 0.05, 0.65, 0.0))

	_add_cyl(turret, 0.72, 0.85, 0.34, 10, Vector3(0.0, 0.0, 0.0), mat_dark, Vector3.ZERO, true)
	# Mask head.
	_add_sphere(turret, 0.78, Vector3(0.0, 0.78, 0.0), Vector3(0.95, 1.05, 0.92), mat_clown_white)
	# Glowing yellow eyes + dark grin + bright red nose.
	_add_sphere(turret, 0.16, Vector3(-0.28, 0.92, -0.66), Vector3(1.1, 0.85, 0.5), mat_clown_eye, true)
	_add_sphere(turret, 0.16, Vector3(0.28, 0.92, -0.66), Vector3(1.1, 0.85, 0.5), mat_clown_eye, true)
	_add_sphere(turret, 0.20, Vector3(0.0, 0.68, -0.78), Vector3.ONE, mat_clown_nose, true)
	_add_box(turret, Vector3(0.68, 0.14, 0.16), Vector3(0.0, 0.38, -0.66), mat_dark, Vector3.ZERO, true)
	# Curly red clown hair tufts.
	_add_sphere(turret, 0.36, Vector3(-0.78, 0.86, 0.10), Vector3(0.85, 1.0, 0.9), mat_hair_red, true)
	_add_sphere(turret, 0.36, Vector3(0.78, 0.86, 0.10), Vector3(0.85, 1.0, 0.9), mat_hair_red, true)
	# Twin turret mini-cannons.
	_add_cyl(turret, 0.10, 0.11, 1.25, 8, Vector3(-0.92, 0.28, -0.45), mat_dark, Vector3(90.0, 0.0, 0.0), true)
	_add_cyl(turret, 0.10, 0.11, 1.25, 8, Vector3(0.92, 0.28, -0.45), mat_dark, Vector3(90.0, 0.0, 0.0), true)

	# Multi-cone animated flames atop the clown mask!
	var f_outer: StandardMaterial3D = _get_shared_flame_mat(Color(1.0, 0.36, 0.06), 0.78)
	var f_mid: StandardMaterial3D = _get_shared_flame_mat(Color(1.0, 0.74, 0.10), 0.88)
	var f_core: StandardMaterial3D = _get_shared_flame_mat(Color(1.0, 0.96, 0.78), 0.95)
	var flame_offsets: Array[Vector3] = [
		Vector3(0.0, 1.48, 0.0),
		Vector3(-0.34, 1.38, 0.12),
		Vector3(0.34, 1.38, 0.12),
		Vector3(0.0, 1.36, -0.24),
	]
	for i: int in range(flame_offsets.size()):
		var fn: Node3D = Node3D.new()
		fn.position = flame_offsets[i]
		turret.add_child(fn)
		var h_f: float = 1.45 if i == 0 else 1.05
		var r_f: float = 0.48 if i == 0 else 0.30
		_add_cyl(fn, 0.0, r_f, h_f, 8, Vector3(0.0, h_f * 0.5, 0.0), f_outer, Vector3.ZERO, true)
		_add_cyl(fn, 0.0, r_f * 0.65, h_f * 0.74, 8, Vector3(0.0, h_f * 0.37, 0.0), f_mid, Vector3.ZERO, true)
		if i == 0:
			_add_cyl(fn, 0.0, r_f * 0.34, h_f * 0.48, 6, Vector3(0.0, h_f * 0.24, 0.0), f_core, Vector3.ZERO, true)
		clown_flames.append(fn)

	for side: float in [-1.0, 1.0]:
		_add_box(root, Vector3(0.36, 0.22, 0.12), Vector3(side * 0.88, 1.08, -2.86), mat_headlight)
		_add_box(root, Vector3(0.34, 0.44, 0.10), Vector3(side * 0.94, 1.18, 2.60), mat_em_red)
		_add_box(root, Vector3(0.16, 0.14, 0.42), Vector3(side * 1.28, 1.35, -1.65), mat_em_amber)

		# Deployable stubby armored side wings folded sleekly backward in Car Mode.
		var wp: Node3D = Node3D.new()
		wp.position = Vector3(side * 1.24, 1.34, 0.45)
		root.add_child(wp)
		_add_wing_panel(wp, side, -0.82, 1.10, -0.15, 1.30, 2.25, 0.30, 0.14, 0.04, mat_accent)
		_add_box(wp, Vector3(0.38, 0.34, 1.55), Vector3(side * 2.15, 0.08, 0.55), mat_dark)
		_add_box(wp, Vector3(0.42, 0.14, 1.25), Vector3(side * 2.15, 0.28, 0.52), mat_trim)
		wing_pivots.append(wp)
		wing_sides.append(side)

		_add_thruster(root, Vector3(side * 0.78, 0.98, 2.62), 0.44, 3.0, mat_dark, Color(1.0, 0.48, 0.08), Color(1.0, 0.94, 0.65), thruster_nodes, thruster_base_scale)


# =============================================================================
# VEHICLE 3: COYOTE V8 (70S MUSCLE CAR)
# =============================================================================

static func _build_muscle(
	root: Node3D,
	mat_body: Material,
	mat_accent: Material,
	mat_trim: Material,
	mat_dark: Material,
	mat_chrome: Material,
	mat_glass: Material,
	mat_headlight: Material,
	mat_em_red: Material,
	mat_em_amber: Material,
	mat_tire: Material,
	wheel_pivots: Array[Node3D],
	wheel_base_pos: Array[Vector3],
	wheel_sides: Array[float],
	wheel_spinners: Array[Node3D],
	wheel_radii: Array[float],
	wing_pivots: Array[Node3D],
	wing_sides: Array[float],
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3]
) -> void:
	# Authentic 70s muscle rake: front r=0.48 (y=0.48), beefier rear r=0.58 (y=0.58).
	_add_wheel(root, Vector3(-1.34, 0.48, -1.68), -1.0, 0.48, 0.48, mat_tire, mat_chrome, mat_trim, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.34, 0.48, -1.68), 1.0, 0.48, 0.48, mat_tire, mat_chrome, mat_trim, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(-1.42, 0.58, 1.56), -1.0, 0.58, 0.68, mat_tire, mat_chrome, mat_trim, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.42, 0.58, 1.56), 1.0, 0.58, 0.68, mat_tire, mat_chrome, mat_trim, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)

	# Wide orange lower body + sculpted long muscle hood.
	_add_box(root, Vector3(2.36, 0.36, 5.20), Vector3(0.0, 0.54, 0.0), mat_dark)
	_add_box(root, Vector3(2.44, 0.58, 5.15), Vector3(0.0, 0.88, -0.02), mat_body)
	# Matte-black dual racing stripes across hood & roof.
	_add_box(root, Vector3(0.38, 0.06, 2.28), Vector3(-0.34, 1.20, -1.42), mat_accent, Vector3.ZERO, true)
	_add_box(root, Vector3(0.38, 0.06, 2.28), Vector3(0.34, 1.20, -1.42), mat_accent, Vector3.ZERO, true)
	# Sculpted fastback cabin.
	_add_box(root, Vector3(1.96, 0.58, 1.88), Vector3(0.0, 1.42, 0.32), mat_body)
	_add_box(root, Vector3(1.88, 0.44, 0.14), Vector3(0.0, 1.42, -0.62), mat_glass, Vector3(-34.0, 0.0, 0.0), true)
	_add_box(root, Vector3(1.82, 0.08, 1.55), Vector3(0.0, 1.72, 0.38), mat_accent, Vector3.ZERO, true)
	_add_box(root, Vector3(1.86, 0.38, 1.15), Vector3(0.0, 1.38, 1.52), mat_glass, Vector3(24.0, 0.0, 0.0), true)
	# Chrome bumpers front & rear.
	_add_box(root, Vector3(2.50, 0.24, 0.28), Vector3(0.0, 0.58, -2.66), mat_chrome, Vector3.ZERO, true)
	_add_box(root, Vector3(2.52, 0.24, 0.28), Vector3(0.0, 0.64, 2.64), mat_chrome, Vector3.ZERO, true)

	# Prominent chrome SUPERCHARGER BLOWER punching through the hood!
	var blower: Node3D = Node3D.new()
	blower.position = Vector3(0.0, 1.32, -1.48)
	root.add_child(blower)
	_add_box(blower, Vector3(0.68, 0.36, 0.88), Vector3(0.0, 0.0, 0.0), mat_chrome, Vector3.ZERO, true)
	_add_box(blower, Vector3(0.76, 0.10, 0.72), Vector3(0.0, 0.02, 0.0), mat_dark, Vector3.ZERO, true)
	_add_box(blower, Vector3(0.78, 0.26, 0.58), Vector3(0.0, 0.28, -0.06), mat_chrome, Vector3.ZERO, true)
	_add_box(blower, Vector3(0.64, 0.18, 0.10), Vector3(0.0, 0.28, -0.36), mat_em_amber, Vector3.ZERO, true)
	# Twin chrome belt pulley drum.
	_add_cyl(blower, 0.14, 0.14, 0.14, 8, Vector3(0.0, -0.06, -0.50), mat_chrome, Vector3(90.0, 0.0, 0.0), true)
	_merge_child_meshes(blower)

	# Roof dual autocannon turret.
	_add_cyl(root, 0.42, 0.52, 0.22, 10, Vector3(0.0, 1.84, 0.36), mat_dark)
	_add_cyl(root, 0.09, 0.10, 1.75, 8, Vector3(-0.22, 1.98, -0.38), mat_dark, Vector3(90.0, 0.0, 0.0))
	_add_cyl(root, 0.09, 0.10, 1.75, 8, Vector3(0.22, 1.98, -0.38), mat_dark, Vector3(90.0, 0.0, 0.0))
	_add_box(root, Vector3(0.42, 0.12, 0.14), Vector3(0.0, 1.98, -1.24), mat_trim)

	# Rear elevated muscle wing spoiler.
	_add_box(root, Vector3(2.58, 0.12, 0.52), Vector3(0.0, 1.54, 2.38), mat_accent, Vector3(12.0, 0.0, 0.0))
	_add_box(root, Vector3(2.58, 0.06, 0.14), Vector3(0.0, 1.60, 2.58), mat_trim)

	for side: float in [-1.0, 1.0]:
		_add_box(root, Vector3(0.14, 0.38, 0.42), Vector3(side * 0.96, 1.32, 2.38), mat_dark)
		# Classic quad round headlights & wide red muscle taillights.
		_add_cyl(root, 0.14, 0.14, 0.12, 10, Vector3(side * 0.88, 0.88, -2.62), mat_headlight, Vector3(90.0, 0.0, 0.0), true)
		_add_cyl(root, 0.11, 0.11, 0.12, 10, Vector3(side * 0.56, 0.88, -2.62), mat_headlight, Vector3(90.0, 0.0, 0.0), true)
		_add_box(root, Vector3(0.68, 0.18, 0.12), Vector3(side * 0.72, 0.92, 2.58), mat_em_red)
		# Side exhaust pipes along rocker panels.
		_add_cyl(root, 0.10, 0.10, 2.45, 8, Vector3(side * 1.28, 0.42, 0.12), mat_chrome, Vector3(90.0, 0.0, 0.0))

		# Deployable swept delta wings folded sleekly backward in Car Mode.
		var wp: Node3D = Node3D.new()
		wp.position = Vector3(side * 1.18, 0.92, 0.42)
		root.add_child(wp)
		_add_wing_panel(wp, side, -0.92, 1.15, 0.48, 1.48, 2.75, 0.22, 0.09, -0.02, mat_accent)
		_add_wing_panel(wp, side, -0.58, 0.05, 0.42, 0.88, 2.65, 0.25, 0.11, 0.0, mat_body)
		_add_cyl(wp, 0.12, 0.15, 1.68, 8, Vector3(side * 2.62, 0.02, 0.88), mat_dark, Vector3(90.0, 0.0, 0.0))
		wing_pivots.append(wp)
		wing_sides.append(side)

		_add_thruster(root, Vector3(side * 0.72, 0.78, 2.68), 0.36, 2.75, mat_dark, Color(1.0, 0.56, 0.10), Color(1.0, 0.95, 0.72), thruster_nodes, thruster_base_scale)


# =============================================================================
# VEHICLE 4: WOLF-ZERO (STEALTH FORWARD-SWEPT INTERCEPTOR)
# =============================================================================

static func _build_wolf(
	root: Node3D,
	mat_body: Material,
	mat_accent: Material,
	mat_trim: Material,
	mat_dark: Material,
	mat_chrome: Material,
	mat_glass: Material,
	mat_headlight: Material,
	mat_em_cyan: Material,
	mat_em_red: Material,
	mat_tire: Material,
	wheel_pivots: Array[Node3D],
	wheel_base_pos: Array[Vector3],
	wheel_sides: Array[float],
	wheel_spinners: Array[Node3D],
	wheel_radii: Array[float],
	wing_pivots: Array[Node3D],
	wing_sides: Array[float],
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3]
) -> void:
	# Grounded sleek low-profile wheels at y = 0 (radius = 0.48).
	_add_wheel(root, Vector3(-1.34, 0.48, -1.62), -1.0, 0.48, 0.48, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.34, 0.48, -1.62), 1.0, 0.48, 0.48, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(-1.40, 0.48, 1.50), -1.0, 0.48, 0.58, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)
	_add_wheel(root, Vector3(1.40, 0.48, 1.50), 1.0, 0.48, 0.58, mat_tire, mat_chrome, mat_accent, wheel_pivots, wheel_base_pos, wheel_sides, wheel_spinners, wheel_radii)

	# Razor-sharp gunmetal stealth fuselage.
	_add_box(root, Vector3(1.88, 0.48, 4.10), Vector3(0.0, 0.68, 0.15), mat_dark)
	_add_box(root, Vector3(2.04, 0.44, 3.65), Vector3(0.0, 0.90, 0.25), mat_body)
	_add_cyl(root, 0.06, 0.80, 3.25, 4, Vector3(0.0, 0.86, -2.42), mat_body, Vector3(-90.0, 45.0, 0.0))
	_add_box(root, Vector3(0.72, 0.16, 2.05), Vector3(0.0, 1.02, -2.12), mat_accent, Vector3(8.0, 0.0, 0.0))
	_add_cyl(root, 0.0, 0.14, 0.48, 4, Vector3(0.0, 0.86, -4.05), mat_em_cyan, Vector3(-90.0, 45.0, 0.0), true)

	# Angular crimson-framed canopy.
	_add_sphere(root, 0.68, Vector3(0.0, 1.20, -0.32), Vector3(0.82, 0.48, 1.92), mat_glass)
	_add_box(root, Vector3(0.82, 0.24, 1.75), Vector3(0.0, 1.28, 1.28), mat_accent)

	for side: float in [-1.0, 1.0]:
		# Cyan stealth chine trim strips along fuselage flanks.
		_add_box(root, Vector3(0.10, 0.10, 3.55), Vector3(side * 1.06, 0.96, 0.15), mat_em_cyan)
		_add_box(root, Vector3(0.32, 0.10, 0.16), Vector3(side * 0.72, 0.82, -2.28), mat_headlight)
		# V-tail angled vertical stabilizers.
		_add_box(root, Vector3(0.12, 1.18, 1.48), Vector3(side * 0.78, 1.56, 1.88), mat_accent, Vector3(22.0, 0.0, side * -32.0))
		_add_box(root, Vector3(0.14, 0.12, 1.15), Vector3(side * 1.02, 2.05, 2.05), mat_em_cyan, Vector3(22.0, 0.0, side * -32.0))

		# Forward-swept Star Wolf wings (swept sleekly backward in Car Mode via pivot!).
		var wp: Node3D = Node3D.new()
		wp.position = Vector3(side * 1.00, 0.90, 0.68)
		root.add_child(wp)
		_add_wing_panel(wp, side, -0.82, 0.98, -1.55, -0.38, 3.12, 0.22, 0.08, 0.06, mat_body)
		_add_wing_panel(wp, side, -0.32, 0.56, -1.12, -0.35, 2.75, 0.24, 0.10, 0.08, mat_accent)
		# Forward laser claw + glowing cyan edge strip.
		_add_cyl(wp, 0.11, 0.14, 2.05, 8, Vector3(side * 2.98, 0.08, -1.08), mat_dark, Vector3(90.0, 0.0, 0.0))
		_add_cyl(wp, 0.14, 0.14, 0.20, 8, Vector3(side * 2.98, 0.08, -2.06), mat_em_red, Vector3(90.0, 0.0, 0.0), true)
		_add_box(wp, Vector3(2.45, 0.08, 0.10), Vector3(side * 1.35, 0.18, -0.78), mat_em_cyan, Vector3(0.0, side * -14.0, 0.0))
		wing_pivots.append(wp)
		wing_sides.append(side)

		# QUAD rear engines (inner pair + outer pair)!
		_add_thruster(root, Vector3(side * 0.44, 0.90, 2.24), 0.26, 2.45, mat_dark, Color(1.0, 0.16, 0.34), Color(1.0, 0.92, 0.96), thruster_nodes, thruster_base_scale)
		_add_thruster(root, Vector3(side * 0.96, 0.84, 2.06), 0.22, 2.15, mat_dark, Color(0.24, 0.90, 1.0), Color(0.95, 1.0, 1.0), thruster_nodes, thruster_base_scale)


# =============================================================================
# BOSS: DARK MINION CARRIER (~22w x 9t x 24l)
# =============================================================================

static func _build_boss(
	root: Node3D,
	mat_body: Material,
	mat_accent: Material,
	mat_trim: Material,
	mat_dark: Material,
	mat_chrome: Material,
	mat_em_amber: Material,
	boss_cores_mat: Material,
	mat_tire: Material,
	wheel_pivots: Array[Node3D],
	wheel_base_pos: Array[Vector3],
	wheel_sides: Array[float],
	wheel_spinners: Array[Node3D],
	wheel_radii: Array[float],
	wing_pivots: Array[Node3D],
	wing_sides: Array[float],
	thruster_nodes: Array[Node3D],
	thruster_base_scale: Array[Vector3]
) -> Node3D:
	# 4 heavy monster tread pods grounded precisely at y = 0.0 (radius = 1.35, center y = 1.35).
	var tread_zs: Array[float] = [-6.6, 6.4]
	for tz: float in tread_zs:
		for side: float in [-1.0, 1.0]:
			var pivot: Node3D = Node3D.new()
			pivot.position = Vector3(side * 7.8, 1.35, tz)
			root.add_child(pivot)
			var spinner: Node3D = Node3D.new()
			pivot.add_child(spinner)
			# Outer armored track housing + heavy roller wheel.
			_add_box(pivot, Vector3(3.15, 2.40, 6.60), Vector3(0.0, 0.20, 0.0), mat_dark)
			_add_box(pivot, Vector3(3.35, 0.44, 6.20), Vector3(0.0, 1.15, 0.0), mat_accent)
			_add_cyl(spinner, 1.35, 1.35, 2.75, 14, Vector3(0.0, 0.0, -2.0), mat_tire, Vector3(0.0, 0.0, 90.0))
			_add_cyl(spinner, 1.35, 1.35, 2.75, 14, Vector3(0.0, 0.0, 2.0), mat_tire, Vector3(0.0, 0.0, 90.0))
			_add_box(spinner, Vector3(2.90, 0.36, 2.2), Vector3(0.0, 0.0, -2.0), mat_trim)
			_add_box(spinner, Vector3(2.90, 0.36, 2.2), Vector3(0.0, 0.0, 2.0), mat_trim)
			wheel_pivots.append(pivot)
			wheel_base_pos.append(pivot.position)
			wheel_sides.append(side)
			wheel_spinners.append(spinner)
			wheel_radii.append(1.35)

	# Massive armored dreadnought hull (width ~11.8, length ~23.5, rising to ~9.0 with command turret).
	_add_box(root, Vector3(11.8, 3.8, 19.6), Vector3(0.0, 4.1, 0.5), mat_body)
	_add_box(root, Vector3(9.8, 1.6, 17.2), Vector3(0.0, 6.1, 1.2), mat_dark)
	_add_box(root, Vector3(12.2, 0.72, 18.8), Vector3(0.0, 3.9, 0.5), mat_accent)
	# Sloped prow & menacing crimson bridge visor.
	_add_box(root, Vector3(8.8, 2.6, 5.2), Vector3(0.0, 3.6, -9.8), mat_body, Vector3(18.0, 0.0, 0.0))
	_add_box(root, Vector3(7.6, 0.72, 0.45), Vector3(0.0, 4.75, -10.8), boss_cores_mat)
	# Ram teeth across front jaw.
	for i: int in range(-3, 4):
		_add_box(root, Vector3(0.55, 1.15, 2.25), Vector3(float(i) * 1.35, 2.55, -11.4), mat_chrome, Vector3(26.0, 0.0, 0.0))
	# Central dorsal glowing crimson energy reactor core.
	_add_sphere(root, 2.15, Vector3(0.0, 6.65, 5.2), Vector3(1.05, 0.85, 1.15), boss_cores_mat, true)
	_add_box(root, Vector3(6.2, 0.42, 4.2), Vector3(0.0, 6.95, 5.2), mat_dark)

	# Rotating twin-barrel roof turret reaching y ~ 9.0.
	var turret: Node3D = Node3D.new()
	turret.name = "BossTurret"
	turret.position = Vector3(0.0, 6.9, -1.6)
	root.add_child(turret)
	_add_cyl(turret, 2.2, 2.8, 1.5, 10, Vector3(0.0, 0.55, 0.0), mat_accent)
	_add_box(turret, Vector3(3.4, 1.4, 4.2), Vector3(0.0, 1.25, 0.2), mat_dark)
	_add_box(turret, Vector3(1.8, 0.52, 0.35), Vector3(0.0, 1.35, -1.95), mat_em_amber)
	_add_cyl(turret, 0.38, 0.46, 6.8, 10, Vector3(-1.15, 1.15, -3.8), mat_chrome, Vector3(90.0, 0.0, 0.0))
	_add_cyl(turret, 0.38, 0.46, 6.8, 10, Vector3(1.15, 1.15, -3.8), mat_chrome, Vector3(90.0, 0.0, 0.0))
	_add_cyl(turret, 0.48, 0.48, 0.65, 10, Vector3(-1.15, 1.15, -7.15), boss_cores_mat, Vector3(90.0, 0.0, 0.0), true)
	_add_cyl(turret, 0.48, 0.48, 0.65, 10, Vector3(1.15, 1.15, -7.15), boss_cores_mat, Vector3(90.0, 0.0, 0.0), true)

	# Twin armored side wing-pods with giant glowing crimson energy cores (~22m total wingspan).
	for side: float in [-1.0, 1.0]:
		var wp: Node3D = Node3D.new()
		wp.position = Vector3(side * 5.8, 4.8, 1.2)
		root.add_child(wp)
		_add_box(wp, Vector3(5.6, 2.2, 8.8), Vector3(side * 2.8, 0.0, 0.0), mat_accent)
		_add_box(wp, Vector3(4.8, 2.8, 11.4), Vector3(side * 4.4, -0.1, 0.2), mat_body)
		_add_box(wp, Vector3(5.0, 0.45, 10.6), Vector3(side * 4.4, 1.35, 0.2), mat_trim)
		_add_sphere(wp, 1.65, Vector3(side * 4.4, 0.25, -4.4), Vector3(1.0, 1.0, 1.25), boss_cores_mat, true)
		_add_sphere(wp, 1.45, Vector3(side * 4.4, 0.25, 4.8), Vector3(1.0, 1.0, 1.15), boss_cores_mat, true)
		wing_pivots.append(wp)
		wing_sides.append(side)

		# Quad massive rear thrusters.
		_add_thruster(root, Vector3(side * 2.8, 4.2, 10.9), 1.35, 7.8, mat_dark, Color(1.0, 0.16, 0.18), Color(1.0, 0.88, 0.45), thruster_nodes, thruster_base_scale)
		_add_thruster(root, Vector3(side * 6.0, 4.4, 10.4), 1.10, 6.4, mat_dark, Color(1.0, 0.34, 0.10), Color(1.0, 0.92, 0.65), thruster_nodes, thruster_base_scale)

	return turret
