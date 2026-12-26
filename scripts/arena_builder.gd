class_name ArenaBuilder
extends Node3D

# Canyon 78 Arena Builder with Jolt Physics colliders, custom Sunset Sky Shader,
# MultiMeshInstance3D perimeter & scenery batching, destructible silos/towers,
# angled jump ramps, sky boost rings, and pooled pickup crate beacons.

const MAX_PICKUP_POOL: int = 16

const SKY_SHADER_CODE: String = """
shader_type sky;

uniform vec3 sun_dir = vec3(0.55, 0.26, -0.79);
uniform vec3 zenith_col : source_color = vec3(0.055, 0.05, 0.16);
uniform vec3 mid_col : source_color = vec3(0.68, 0.21, 0.18);
uniform vec3 horizon_col : source_color = vec3(1.0, 0.56, 0.19);
uniform vec3 ground_col : source_color = vec3(0.28, 0.13, 0.09);

float star_hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sdir = normalize(sun_dir);
	float y = dir.y;
	vec3 col;
	if (y >= 0.0) {
		float h_band = exp(-y * 5.2);
		float m_band = smoothstep(0.0, 0.24, y) * (1.0 - smoothstep(0.24, 0.72, y));
		float z_mix = smoothstep(0.18, 0.92, y);
		col = mix(mid_col, zenith_col, z_mix);
		col = mix(col, mid_col * 1.18, m_band * 0.45);
		col = mix(col, horizon_col, h_band);
	} else {
		col = mix(horizon_col * 0.65, ground_col, smoothstep(0.0, 0.35, -y));
	}

	// Subtle starlit indigo twinkle near zenith.
	if (y > 0.14) {
		vec2 suv = dir.xz / (y + 0.18) * 18.0;
		vec2 cell = floor(suv);
		vec2 local = fract(suv) - 0.5;
		float h = star_hash(cell);
		if (h > 0.968) {
			float d = length(local);
			float twinkle = 0.65 + 0.35 * sin(TIME * (1.8 + h * 4.0) + h * 90.0);
			float star = (1.0 - smoothstep(0.0, 0.13, d)) * smoothstep(0.14, 0.48, y) * twinkle;
			col += vec3(0.92, 0.95, 1.0) * star * 1.15;
		}
	}

	// Warm Mie scattering halo + crisp glowing sunset disc.
	float mu = max(dot(dir, sdir), 0.0001);
	float halo = pow(mu, 10.0) * 0.42 + pow(mu, 72.0) * 0.65;
	float disc = smoothstep(0.9968, 0.9986, mu);
	col += vec3(1.0, 0.66, 0.26) * halo;
	col = mix(col, vec3(2.4, 1.85, 1.15), disc);

	COLOR = col;
}
"""

var _sun_light: DirectionalLight3D = null
var _world_env: WorldEnvironment = null
var _built: bool = false
var _pickup_pool: Array[Node3D] = []
var _pickup_crate_mats: Array[StandardMaterial3D] = []
var _pickup_beam_mats: Array[StandardMaterial3D] = []
var _pickup_last_colors: Array[Color] = []
var _tower_dishes: Array[Node3D] = []
var _ring_spinners: Array[Node3D] = []
var _ring_mats: Array[StandardMaterial3D] = []
var _ring_ready_col: Color = Color(0.24, 0.92, 1.0)
var _ring_cool_col: Color = Color(0.98, 0.62, 0.16)
var _sun_pos_smooth: Vector3 = Vector3(45.0, 62.0, 55.0)
var _sun_offset: Vector3 = Vector3(45.0, 62.0, 55.0)


func _exit_tree() -> void:
	if GameState.tank_destroyed.is_connected(_on_tank_destroyed):
		GameState.tank_destroyed.disconnect(_on_tank_destroyed)
	if GameState.tower_destroyed.is_connected(_on_tower_destroyed):
		GameState.tower_destroyed.disconnect(_on_tower_destroyed)


func build_arena() -> void:
	if _built:
		for child: Node in get_children():
			child.queue_free()
		_pickup_pool.clear()
		_pickup_crate_mats.clear()
		_pickup_beam_mats.clear()
		_pickup_last_colors.clear()
		_tower_dishes.clear()
		_ring_spinners.clear()
		_ring_mats.clear()
	_built = true

	GameState.mesas.clear()
	GameState.arches.clear()
	GameState.ramps.clear()
	GameState.tanks.clear()
	GameState.towers.clear()
	GameState.rings.clear()

	if not GameState.tank_destroyed.is_connected(_on_tank_destroyed):
		GameState.tank_destroyed.connect(_on_tank_destroyed)
	if not GameState.tower_destroyed.is_connected(_on_tower_destroyed):
		GameState.tower_destroyed.connect(_on_tower_destroyed)

	var tex_all: Dictionary = ProceduralTextures.get_all()
	_build_environment_and_lights()
	_build_ground_and_highways(tex_all)
	_build_perimeter_and_mountains(tex_all)
	_build_mesas(tex_all)
	_build_arches(tex_all)
	_build_ramps(tex_all)
	_build_tanks(tex_all)
	_build_towers(tex_all)
	_build_sky_rings()
	_build_pickup_pool(tex_all)


func get_sun_light() -> DirectionalLight3D:
	return _sun_light


func get_world_env() -> WorldEnvironment:
	return _world_env


func reset_dynamic_props() -> void:
	for i: int in range(GameState.tanks.size()):
		var t: Dictionary = GameState.tanks[i]
		t["alive"] = true
		t["destroyed"] = false
		t["hp"] = float(t.get("max_hp", 45.0))
		var intact: Node3D = t.get("intact")
		var stump: Node3D = t.get("stump")
		var col: CollisionShape3D = t.get("col")
		if intact != null:
			intact.visible = true
		if stump != null:
			stump.visible = false
		if col != null:
			col.set_deferred("disabled", false)

	for i: int in range(GameState.towers.size()):
		var tw: Dictionary = GameState.towers[i]
		tw["alive"] = true
		tw["destroyed"] = false
		tw["hp"] = float(tw.get("max_hp", 65.0))
		var intact_tw: Node3D = tw.get("intact")
		var stump_tw: Node3D = tw.get("stump")
		var col_tw: CollisionShape3D = tw.get("col")
		if intact_tw != null:
			intact_tw.visible = true
		if stump_tw != null:
			stump_tw.visible = false
		if col_tw != null:
			col_tw.set_deferred("disabled", false)

	for i: int in range(GameState.rings.size()):
		var rg: Dictionary = GameState.rings[i]
		rg["cd"] = 0.0
		rg["cooldown"] = 0.0
		if i < _ring_mats.size():
			var rm: StandardMaterial3D = _ring_mats[i]
			rm.albedo_color = _ring_ready_col
			rm.emission = _ring_ready_col
			rm.emission_energy_multiplier = 3.2


func update_arena_visuals(dt: float, time: float) -> void:
	# Spin intact radar dishes.
	var tw_count: int = _tower_dishes.size()
	for i: int in range(tw_count):
		var dish: Node3D = _tower_dishes[i]
		if dish != null and dish.is_visible_in_tree():
			dish.rotation.y += dt * (1.55 + float(i) * 0.12)

	# Rotate sky rings and show cooldown feedback.
	var r_count: int = _ring_spinners.size()
	for i: int in range(r_count):
		var sp: Node3D = _ring_spinners[i]
		if sp != null:
			sp.rotation.z += dt * (1.25 + float(i % 2) * 0.35)
		if i < GameState.rings.size() and i < _ring_mats.size():
			var cd: float = maxf(float(GameState.rings[i].get("cd", 0.0)), float(GameState.rings[i].get("cooldown", 0.0)))
			var rm: StandardMaterial3D = _ring_mats[i]
			var pulse: float = 0.85 + sin(time * 3.6 + float(i)) * 0.2
			if cd > 0.02:
				rm.emission = _ring_cool_col
				rm.emission_energy_multiplier = 1.05
			else:
				rm.emission = _ring_ready_col
				rm.emission_energy_multiplier = 3.0 * pulse

	# Sync pooled rotating pickup crates + vertical light beam pillars.
	var pool_size: int = _pickup_pool.size()
	var pk_count: int = GameState.pickups.size()
	for i: int in range(pool_size):
		var node: Node3D = _pickup_pool[i]
		if i >= pk_count:
			if node.visible:
				node.visible = false
			continue
		var pk: Dictionary = GameState.pickups[i]
		var alive: bool = bool(pk.get("active", pk.get("alive", true)))
		if not alive:
			if node.visible:
				node.visible = false
			continue
		if not node.visible:
			node.visible = true
		var px: float = 0.0
		var py: float = 2.0
		var pz: float = 0.0
		var pv: Variant = pk.get("pos")
		if pv is Vector3:
			var p3: Vector3 = pv
			px = p3.x
			py = p3.y
			pz = p3.z
		else:
			px = float(pk.get("x", 0.0))
			py = float(pk.get("y", 2.0))
			pz = float(pk.get("z", 0.0))
		node.position = Vector3(px, maxf(py, 1.55) + sin(time * 2.8 + float(i) * 1.3) * 0.42, pz)
		node.rotation.y = time * 1.65 + float(i) * 0.9

		var pcol: Color = _pickup_color(pk)
		if _pickup_last_colors[i] != pcol:
			_pickup_last_colors[i] = pcol
			var cm: StandardMaterial3D = _pickup_crate_mats[i]
			cm.albedo_color = pcol
			cm.emission = pcol
			var bm: StandardMaterial3D = _pickup_beam_mats[i]
			bm.albedo_color = Color(pcol.r, pcol.g, pcol.b, 0.24)

	# Smoothly track directional sun anchor over player X/Z.
	if _sun_light != null and GameState.player != null and is_instance_valid(GameState.player):
		var pp: Vector3 = GameState.player.global_position
		var target: Vector3 = Vector3(pp.x, 0.0, pp.z) + _sun_offset
		_sun_pos_smooth = _sun_pos_smooth.lerp(target, clampf(dt * 4.0, 0.0, 1.0))
		_sun_light.position = _sun_pos_smooth


func destroy_tank_visual(idx: int) -> void:
	if idx < 0 or idx >= GameState.tanks.size():
		return
	var t: Dictionary = GameState.tanks[idx]
	t["alive"] = false
	t["destroyed"] = true
	var intact: Node3D = t.get("intact")
	var stump: Node3D = t.get("stump")
	var col: CollisionShape3D = t.get("col")
	if intact != null:
		intact.visible = false
	if stump != null:
		stump.visible = true
	if col != null:
		col.set_deferred("disabled", true)


func destroy_tower_visual(idx: int) -> void:
	if idx < 0 or idx >= GameState.towers.size():
		return
	var tw: Dictionary = GameState.towers[idx]
	tw["alive"] = false
	tw["destroyed"] = true
	var intact: Node3D = tw.get("intact")
	var stump: Node3D = tw.get("stump")
	var col: CollisionShape3D = tw.get("col")
	if intact != null:
		intact.visible = false
	if stump != null:
		stump.visible = true
	if col != null:
		col.set_deferred("disabled", true)


func _on_tank_destroyed(index: int, _pos: Vector3) -> void:
	destroy_tank_visual(index)


func _on_tower_destroyed(index: int, _pos: Vector3) -> void:
	destroy_tower_visual(index)


func _pickup_color(pk: Dictionary) -> Color:
	var explicit: Variant = pk.get("color")
	if explicit is Color:
		return explicit
	var kind: String = String(pk.get("kind", pk.get("type", "ammo"))).to_lower()
	if kind == "repair" or kind == "heal" or kind == "hp":
		return Color(0.24, 0.96, 0.44)
	if kind == "mortar":
		return Color(1.0, 0.65, 0.16)
	if kind == "boost" or kind == "mine" or kind == "shield":
		return Color(0.28, 0.90, 1.0)
	if kind == "special" or kind == "nova":
		return Color(1.0, 0.86, 0.22)
	return Color(1.0, 0.30, 0.26)


# =============================================================================
# ENVIRONMENT, SUNSET SKY SHADER & LIGHTING
# =============================================================================

func _build_environment_and_lights() -> void:
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "SunLight"
	sun.rotation_degrees = Vector3(-22.0, -36.0, 0.0)
	sun.position = _sun_offset
	sun.light_color = Color(1.0, 0.76, 0.48)
	sun.light_energy = 2.15
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 165.0
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.25
	add_child(sun)
	_sun_light = sun

	var rim: DirectionalLight3D = DirectionalLight3D.new()
	rim.name = "TwilightRimLight"
	rim.rotation_degrees = Vector3(-30.0, 144.0, 0.0)
	rim.light_color = Color(0.36, 0.54, 0.92)
	rim.light_energy = 0.54
	rim.shadow_enabled = false
	add_child(rim)

	var sky_shader: Shader = Shader.new()
	sky_shader.code = SKY_SHADER_CODE
	var sky_mat: ShaderMaterial = ShaderMaterial.new()
	sky_mat.shader = sky_shader
	# DirectionalLight3D shines along local -Z, so sun disc lives at local +Z.
	var sun_dir: Vector3 = sun.transform.basis.z.normalized()
	sky_mat.set_shader_parameter("sun_dir", sun_dir)

	var sky: Sky = Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.74
	env.ambient_light_color = Color(0.75, 0.48, 0.34)
	env.ambient_light_energy = 0.65
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.04
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.42
	env.glow_strength = 0.85
	env.glow_bloom = 0.12
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.84, 0.44, 0.24)
	env.fog_light_energy = 0.75
	env.fog_density = 0.0018
	env.fog_sky_affect = 0.22

	var we: WorldEnvironment = WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)
	_world_env = we


# =============================================================================
# TERRAIN & ROUTE 78 HIGHWAYS
# =============================================================================

func _build_ground_and_highways(tex_all: Dictionary) -> void:
	var sand_mat: StandardMaterial3D = StandardMaterial3D.new()
	sand_mat.albedo_texture = tex_all["sand_albedo"]
	sand_mat.roughness_texture = tex_all["sand_rough"]
	sand_mat.roughness = 1.0
	sand_mat.metallic = 0.0
	sand_mat.uv1_scale = Vector3(52.0, 52.0, 1.0)

	var ground_mesh: PlaneMesh = PlaneMesh.new()
	ground_mesh.size = Vector2(1600.0, 1600.0)
	var ground_mi: MeshInstance3D = MeshInstance3D.new()
	ground_mi.name = "DesertGround"
	ground_mi.mesh = ground_mesh
	ground_mi.material_override = sand_mat
	ground_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ground_mi)

	# Solid Jolt ground slab (top plane precisely at y = 0.0).
	var ground_body: StaticBody3D = StaticBody3D.new()
	ground_body.name = "GroundCollider"
	ground_body.collision_layer = GameState.LAYER_WORLD
	ground_body.collision_mask = 0
	var gshape: BoxShape3D = BoxShape3D.new()
	gshape.size = Vector3(1600.0, 4.0, 1600.0)
	var gcol: CollisionShape3D = CollisionShape3D.new()
	gcol.shape = gshape
	gcol.position = Vector3(0.0, -2.0, 0.0)
	ground_body.add_child(gcol)

	# Invisible arena perimeter boundary walls at +-ARENA_HALF.
	var half: float = GameState.ARENA_HALF
	var wall_len: float = half * 2.0 + 16.0
	var wall_specs: Array[Array] = [
		[Vector3(0.0, 70.0, -half - 4.0), Vector3(wall_len, 160.0, 8.0)],
		[Vector3(0.0, 70.0, half + 4.0), Vector3(wall_len, 160.0, 8.0)],
		[Vector3(-half - 4.0, 70.0, 0.0), Vector3(8.0, 160.0, wall_len)],
		[Vector3(half + 4.0, 70.0, 0.0), Vector3(8.0, 160.0, wall_len)],
	]
	for ws: Array in wall_specs:
		var wbox: BoxShape3D = BoxShape3D.new()
		wbox.size = ws[1]
		var wcol: CollisionShape3D = CollisionShape3D.new()
		wcol.shape = wbox
		wcol.position = ws[0]
		ground_body.add_child(wcol)
	add_child(ground_body)

	# Crossroad ROUTE 78 asphalt highways.
	var road_mat: StandardMaterial3D = StandardMaterial3D.new()
	road_mat.albedo_texture = tex_all["asphalt"]
	road_mat.roughness = 0.86
	road_mat.metallic = 0.05
	road_mat.uv1_scale = Vector3(1.0, 18.0, 1.0)

	var road_plane: PlaneMesh = PlaneMesh.new()
	road_plane.size = Vector2(26.0, half * 2.0)

	var road_ns: MeshInstance3D = MeshInstance3D.new()
	road_ns.name = "Route78_NS"
	road_ns.mesh = road_plane
	road_ns.material_override = road_mat
	road_ns.position = Vector3(0.0, 0.032, 0.0)
	road_ns.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(road_ns)

	var road_ew: MeshInstance3D = MeshInstance3D.new()
	road_ew.name = "Route78_EW"
	road_ew.mesh = road_plane
	road_ew.material_override = road_mat
	road_ew.position = Vector3(0.0, 0.036, 0.0)
	road_ew.rotation.y = PI * 0.5
	road_ew.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(road_ew)

	# Center concrete combat pad.
	var conc_mat: StandardMaterial3D = StandardMaterial3D.new()
	conc_mat.albedo_color = Color(0.36, 0.34, 0.31)
	conc_mat.albedo_texture = tex_all["hull"]
	conc_mat.roughness = 0.82
	var pad_mesh: CylinderMesh = CylinderMesh.new()
	pad_mesh.top_radius = 28.0
	pad_mesh.bottom_radius = 30.0
	pad_mesh.height = 0.10
	pad_mesh.radial_segments = 8
	var pad_mi: MeshInstance3D = MeshInstance3D.new()
	pad_mi.name = "CenterConcretePad"
	pad_mi.mesh = pad_mesh
	pad_mi.material_override = conc_mat
	pad_mi.position = Vector3(0.0, -0.005, 0.0)
	pad_mi.rotation_degrees.y = 22.5
	pad_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pad_mi)

	var pad_ring_mat: StandardMaterial3D = StandardMaterial3D.new()
	pad_ring_mat.albedo_color = Color(1.0, 0.68, 0.18)
	pad_ring_mat.emission_enabled = true
	pad_ring_mat.emission = Color(1.0, 0.64, 0.14)
	pad_ring_mat.emission_energy_multiplier = 1.65
	var pad_ring: TorusMesh = TorusMesh.new()
	pad_ring.inner_radius = 21.6
	pad_ring.outer_radius = 22.4
	pad_ring.rings = 32
	pad_ring.ring_segments = 6
	var pr_mi: MeshInstance3D = MeshInstance3D.new()
	pr_mi.mesh = pad_ring
	pr_mi.material_override = pad_ring_mat
	pr_mi.position = Vector3(0.0, 0.055, 0.0)
	pr_mi.scale = Vector3(1.0, 0.15, 1.0)
	pr_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pr_mi)


# =============================================================================
# PERIMETER PYLONS (MULTIMESH), LASER FENCE & DISTANT CANYON MOUNTAIN RING
# =============================================================================

func _build_perimeter_and_mountains(tex_all: Dictionary) -> void:
	var half: float = GameState.ARENA_HALF - 2.0
	var posts: Array[Vector3] = []
	var per_side: int = 8
	var step: float = (half * 2.0) / float(per_side)
	# 32 posts around square perimeter (8 per side without repeating corners).
	for i: int in range(per_side):
		posts.append(Vector3(-half + float(i) * step, 0.0, -half))
	for i: int in range(per_side):
		posts.append(Vector3(half, 0.0, -half + float(i) * step))
	for i: int in range(per_side):
		posts.append(Vector3(half - float(i) * step, 0.0, half))
	for i: int in range(per_side):
		posts.append(Vector3(-half, 0.0, half - float(i) * step))

	var post_count: int = posts.size()
	var pylon_mm: MultiMesh = MultiMesh.new()
	pylon_mm.transform_format = MultiMesh.TRANSFORM_3D
	var pylon_mesh: CylinderMesh = CylinderMesh.new()
	pylon_mesh.top_radius = 0.72
	pylon_mesh.bottom_radius = 1.45
	pylon_mesh.height = 18.0
	pylon_mesh.radial_segments = 6
	pylon_mm.mesh = pylon_mesh
	pylon_mm.instance_count = post_count

	var cap_mm: MultiMesh = MultiMesh.new()
	cap_mm.transform_format = MultiMesh.TRANSFORM_3D
	var cap_mesh: SphereMesh = SphereMesh.new()
	cap_mesh.radius = 1.05
	cap_mesh.height = 2.1
	cap_mesh.radial_segments = 10
	cap_mesh.rings = 6
	cap_mm.mesh = cap_mesh
	cap_mm.instance_count = post_count

	var beam_mm: MultiMesh = MultiMesh.new()
	beam_mm.transform_format = MultiMesh.TRANSFORM_3D
	var beam_mesh: BoxMesh = BoxMesh.new()
	beam_mesh.size = Vector3(1.0, 0.42, 0.42)
	beam_mm.mesh = beam_mesh
	beam_mm.instance_count = post_count * 2

	for i: int in range(post_count):
		var p: Vector3 = posts[i]
		pylon_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(p.x, 9.0, p.z)))
		cap_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(p.x, 18.6, p.z)))

		var next_p: Vector3 = posts[(i + 1) % post_count]
		var diff: Vector3 = next_p - p
		var dist: float = diff.length()
		var mid: Vector3 = (p + next_p) * 0.5
		var yaw: float = atan2(-diff.z, diff.x)
		var b_basis: Basis = Basis(Vector3.UP, yaw).scaled(Vector3(dist, 1.0, 1.0))
		beam_mm.set_instance_transform(i * 2, Transform3D(b_basis, Vector3(mid.x, 6.2, mid.z)))
		beam_mm.set_instance_transform(i * 2 + 1, Transform3D(b_basis, Vector3(mid.x, 13.4, mid.z)))

	var pylon_mat: StandardMaterial3D = StandardMaterial3D.new()
	pylon_mat.albedo_color = Color(0.24, 0.23, 0.26)
	pylon_mat.albedo_texture = tex_all["hull"]
	pylon_mat.metallic = 0.65
	pylon_mat.roughness = 0.45

	var pylon_mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	pylon_mmi.name = "PerimeterPylons"
	pylon_mmi.multimesh = pylon_mm
	pylon_mmi.material_override = pylon_mat
	pylon_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pylon_mmi)

	var cap_mat: StandardMaterial3D = StandardMaterial3D.new()
	cap_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cap_mat.albedo_color = Color(1.0, 0.68, 0.20)
	var cap_mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	cap_mmi.name = "PerimeterBeacons"
	cap_mmi.multimesh = cap_mm
	cap_mmi.material_override = cap_mat
	cap_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(cap_mmi)

	var beam_mat: StandardMaterial3D = StandardMaterial3D.new()
	beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	beam_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	beam_mat.albedo_color = Color(1.0, 0.34, 0.14, 0.56)
	var beam_mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	beam_mmi.name = "LaserFenceBeams"
	beam_mmi.multimesh = beam_mm
	beam_mmi.material_override = beam_mat
	beam_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beam_mmi)

	# Distant low-poly sunset canyon mountain ring (single MultiMeshInstance3D, cast_shadow OFF).
	var mtn_count: int = 38
	var mtn_mm: MultiMesh = MultiMesh.new()
	mtn_mm.transform_format = MultiMesh.TRANSFORM_3D
	var mtn_mesh: CylinderMesh = CylinderMesh.new()
	mtn_mesh.top_radius = 0.42
	mtn_mesh.bottom_radius = 1.0
	mtn_mesh.height = 1.0
	mtn_mesh.radial_segments = 7
	mtn_mm.mesh = mtn_mesh
	mtn_mm.instance_count = mtn_count
	for i: int in range(mtn_count):
		var ang: float = (float(i) / float(mtn_count)) * TAU + sin(float(i) * 2.1) * 0.05
		var rad: float = 475.0 + sin(float(i) * 3.7) * 58.0 + cos(float(i) * 1.9) * 34.0
		var h: float = 68.0 + absf(sin(float(i) * 2.6 + 0.4)) * 78.0
		var w: float = 54.0 + absf(cos(float(i) * 3.1)) * 42.0
		var px: float = cos(ang) * rad
		var pz: float = sin(ang) * rad
		var m_basis: Basis = Basis(Vector3.UP, ang + float(i) * 0.4).scaled(Vector3(w, h, w * 0.78))
		mtn_mm.set_instance_transform(i, Transform3D(m_basis, Vector3(px, h * 0.48 - 2.0, pz)))

	var mtn_mat: StandardMaterial3D = StandardMaterial3D.new()
	mtn_mat.albedo_texture = tex_all["sandstone"]
	mtn_mat.albedo_color = Color(0.92, 0.78, 0.70)
	mtn_mat.roughness = 0.96
	mtn_mat.uv1_scale = Vector3(2.2, 1.4, 1.0)
	var mtn_mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mtn_mmi.name = "DistantCanyonRing"
	mtn_mmi.multimesh = mtn_mm
	mtn_mmi.material_override = mtn_mat
	mtn_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mtn_mmi)


# =============================================================================
# 6 STRATIFIED SANDSTONE MESAS
# =============================================================================

func _build_mesas(tex_all: Dictionary) -> void:
	var rock_mat: StandardMaterial3D = StandardMaterial3D.new()
	rock_mat.albedo_texture = tex_all["sandstone"]
	rock_mat.roughness = 0.92
	rock_mat.metallic = 0.0
	rock_mat.uv1_scale = Vector3(3.0, 1.6, 1.0)

	var cap_mat: StandardMaterial3D = StandardMaterial3D.new()
	cap_mat.albedo_texture = tex_all["sand_albedo"]
	cap_mat.albedo_color = Color(0.86, 0.56, 0.36)
	cap_mat.roughness = 0.95
	cap_mat.uv1_scale = Vector3(2.5, 2.5, 1.0)

	var mesa_specs: Array[Dictionary] = [
		{"pos": Vector3(-125.0, 0.0, -120.0), "r": 32.0, "h": 48.0},
		{"pos": Vector3(135.0, 0.0, -110.0), "r": 28.0, "h": 42.0},
		{"pos": Vector3(-140.0, 0.0, 130.0), "r": 36.0, "h": 54.0},
		{"pos": Vector3(120.0, 0.0, 135.0), "r": 30.0, "h": 38.0},
		{"pos": Vector3(-228.0, 0.0, -72.0), "r": 38.0, "h": 62.0},
		{"pos": Vector3(224.0, 0.0, 72.0), "r": 34.0, "h": 58.0},
	]

	for i: int in range(mesa_specs.size()):
		var ms: Dictionary = mesa_specs[i]
		var pos: Vector3 = ms["pos"]
		var r: float = ms["r"]
		var h: float = ms["h"]

		var body: StaticBody3D = StaticBody3D.new()
		body.name = "Mesa_" + str(i)
		body.position = pos
		body.collision_layer = GameState.LAYER_WORLD
		body.collision_mask = 0
		add_child(body)

		# Combine 3-tier stratified beveled sandstone silhouette into 1 ArrayMesh (3x fewer draw calls).
		var tiers: Array[Array] = [
			[r * 1.0, r * 0.86, h * 0.40, h * 0.20],
			[r * 0.88, r * 0.72, h * 0.36, h * 0.56],
			[r * 0.74, r * 0.64, h * 0.28, h * 0.86],
		]
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for ti: int in range(tiers.size()):
			var td: Array = tiers[ti]
			var cm: CylinderMesh = CylinderMesh.new()
			cm.bottom_radius = td[0]
			cm.top_radius = td[1]
			cm.height = td[2]
			cm.radial_segments = 10
			var xf: Transform3D = Transform3D(Basis(Vector3.UP, float(i) * 0.55 + float(ti) * 0.14), Vector3(0.0, td[3], 0.0))
			_append_mesh_to_st(st, cm, xf)
		var mesa_mi: MeshInstance3D = MeshInstance3D.new()
		mesa_mi.mesh = st.commit()
		mesa_mi.material_override = rock_mat
		body.add_child(mesa_mi)

		# Flat sunlit sandstone plateau top (body below already casts full mesa shadow).
		var top_m: CylinderMesh = CylinderMesh.new()
		top_m.bottom_radius = r * 0.66
		top_m.top_radius = r * 0.62
		top_m.height = 1.6
		top_m.radial_segments = 10
		var top_mi: MeshInstance3D = MeshInstance3D.new()
		top_mi.mesh = top_m
		top_mi.material_override = cap_mat
		top_mi.position = Vector3(0.0, h + 0.6, 0.0)
		top_mi.rotation.y = float(i) * 0.55 + 0.28
		top_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.add_child(top_mi)

		var cshape: CylinderShape3D = CylinderShape3D.new()
		cshape.radius = r * 0.86
		cshape.height = h
		var cnode: CollisionShape3D = CollisionShape3D.new()
		cnode.shape = cshape
		cnode.position = Vector3(0.0, h * 0.5, 0.0)
		body.add_child(cnode)

		GameState.mesas.append({
			"pos": pos,
			"x": pos.x,
			"z": pos.z,
			"r": r,
			"h": h,
			"radius": r,
			"height": h,
		})


# =============================================================================
# 2 ROUTE 78 HIGHWAY OVERPASS ARCHES
# =============================================================================

func _build_arches(tex_all: Dictionary) -> void:
	var conc_mat: StandardMaterial3D = StandardMaterial3D.new()
	conc_mat.albedo_color = Color(0.56, 0.53, 0.49)
	conc_mat.albedo_texture = tex_all["hull"]
	conc_mat.roughness = 0.78

	var steel_mat: StandardMaterial3D = StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.22, 0.24, 0.28)
	steel_mat.metallic = 0.72
	steel_mat.roughness = 0.40

	var warn_mat: StandardMaterial3D = StandardMaterial3D.new()
	warn_mat.albedo_texture = tex_all["hazard"]
	warn_mat.roughness = 0.65

	var neon_amber: StandardMaterial3D = StandardMaterial3D.new()
	neon_amber.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	neon_amber.albedo_color = Color(1.0, 0.72, 0.16)

	var arch_specs: Array[Dictionary] = [
		{"pos": Vector3(0.0, 0.0, -118.0), "rot_y": 0.0, "axis": "ns"},
		{"pos": Vector3(118.0, 0.0, 0.0), "rot_y": PI * 0.5, "axis": "ew"},
	]

	# Combine all 3 amber neon bars per arch into 1 shared ArrayMesh.
	var neon_st: SurfaceTool = SurfaceTool.new()
	neon_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bar_m: BoxMesh = BoxMesh.new()
	bar_m.size = Vector3(36.0, 0.55, 0.35)
	_append_mesh_to_st(neon_st, bar_m, Transform3D(Basis.IDENTITY, Vector3(0.0, 16.2, -6.5)))
	_append_mesh_to_st(neon_st, bar_m, Transform3D(Basis.IDENTITY, Vector3(0.0, 16.2, 6.5)))
	var under_m: BoxMesh = BoxMesh.new()
	under_m.size = Vector3(26.0, 0.25, 1.4)
	_append_mesh_to_st(neon_st, under_m, Transform3D(Basis.IDENTITY, Vector3(0.0, 14.6, 0.0)))
	var combined_neon_mesh: ArrayMesh = neon_st.commit()

	for i: int in range(arch_specs.size()):
		var a_spec: Dictionary = arch_specs[i]
		var pos: Vector3 = a_spec["pos"]
		var rot_y: float = a_spec["rot_y"]

		var body: StaticBody3D = StaticBody3D.new()
		body.name = "Route78Arch_" + str(i)
		body.position = pos
		body.rotation.y = rot_y
		body.collision_layer = GameState.LAYER_WORLD
		body.collision_mask = 0
		add_child(body)

		for side: float in [-1.0, 1.0]:
			var px: float = side * 18.0
			_add_static_box(body, Vector3(5.5, 16.0, 11.5), Vector3(px, 8.0, 0.0), conc_mat, true, true)
			_add_static_box(body, Vector3(6.1, 3.6, 12.1), Vector3(px, 1.8, 0.0), warn_mat, false, false)

		# Overpass steel/concrete top deck (leaves wide 30m x 14m tunnel opening!).
		_add_static_box(body, Vector3(44.0, 4.2, 12.6), Vector3(0.0, 16.8, 0.0), conc_mat, true, true)
		_add_static_box(body, Vector3(45.2, 1.2, 13.4), Vector3(0.0, 19.2, 0.0), steel_mat, false, false)

		# Glowing amber neon light bars on both sides + under-deck beacons (1 draw call).
		var neon_mi: MeshInstance3D = MeshInstance3D.new()
		neon_mi.mesh = combined_neon_mesh
		neon_mi.material_override = neon_amber
		neon_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		neon_mi.visibility_range_end = 440.0
		body.add_child(neon_mi)

		GameState.arches.append({
			"pos": pos,
			"x": pos.x,
			"z": pos.z,
			"w": 36.0,
			"h": 19.0,
			"depth": 12.6,
			"rot_y": rot_y,
			"axis": a_spec["axis"],
		})


# =============================================================================
# 4 ANGLED STEEL JUMP RAMPS (TRUE JOLT CONVEX POLYGON WEDGES)
# =============================================================================

func _build_ramps(tex_all: Dictionary) -> void:
	var ramp_mat: StandardMaterial3D = StandardMaterial3D.new()
	ramp_mat.albedo_texture = tex_all["ramp"]
	ramp_mat.metallic = 0.58
	ramp_mat.roughness = 0.44

	var curb_mat: StandardMaterial3D = StandardMaterial3D.new()
	curb_mat.albedo_color = Color(0.20, 0.22, 0.26)
	curb_mat.metallic = 0.72
	curb_mat.roughness = 0.36

	var tip_mat: StandardMaterial3D = StandardMaterial3D.new()
	tip_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tip_mat.albedo_color = Color(1.0, 0.72, 0.14)

	var ramp_w: float = 11.5
	var ramp_l: float = 16.0
	var ramp_h: float = 4.6
	var hw: float = ramp_w * 0.5
	var hl: float = ramp_l * 0.5

	# Shared wedge ConvexPolygonShape3D (low edge at +Z, launch lip at -Z).
	var wedge_pts: PackedVector3Array = PackedVector3Array([
		Vector3(-hw, 0.0, hl),
		Vector3(hw, 0.0, hl),
		Vector3(-hw, 0.0, -hl),
		Vector3(hw, 0.0, -hl),
		Vector3(-hw, ramp_h, -hl),
		Vector3(hw, ramp_h, -hl),
	])
	var wedge_shape: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
	wedge_shape.points = wedge_pts

	# Build crisp visual wedge ArrayMesh with UV v=1 at low edge (+Z) and v=0 at lip (-Z)
	# so hazard chevrons point cleanly toward -Z!
	var wedge_mesh: ArrayMesh = _make_ramp_mesh(hw, hl, ramp_h)

	var ramp_specs: Array[Dictionary] = [
		{"pos": Vector3(0.0, 0.0, 62.0), "rot_y": 0.0, "dir": Vector3(0.0, 0.0, -1.0)},
		{"pos": Vector3(0.0, 0.0, -62.0), "rot_y": PI, "dir": Vector3(0.0, 0.0, 1.0)},
		{"pos": Vector3(62.0, 0.0, 0.0), "rot_y": PI * 0.5, "dir": Vector3(-1.0, 0.0, 0.0)},
		{"pos": Vector3(-62.0, 0.0, 0.0), "rot_y": -PI * 0.5, "dir": Vector3(1.0, 0.0, 0.0)},
	]

	var curb_box: BoxMesh = BoxMesh.new()
	curb_box.size = Vector3(0.45, 0.85, 0.65)
	var marker_sphere: SphereMesh = SphereMesh.new()
	marker_sphere.radius = 0.42
	marker_sphere.height = 0.84
	marker_sphere.radial_segments = 8
	marker_sphere.rings = 5

	var curb_st: SurfaceTool = SurfaceTool.new()
	curb_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var marker_st: SurfaceTool = SurfaceTool.new()
	marker_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		_append_mesh_to_st(curb_st, curb_box, Transform3D(Basis.IDENTITY, Vector3(side * (hw + 0.15), ramp_h - 0.18, -hl + 0.35)))
		_append_mesh_to_st(marker_st, marker_sphere, Transform3D(Basis.IDENTITY, Vector3(side * (hw + 0.15), ramp_h + 0.42, -hl + 0.35)))
	var paired_curb_mesh: ArrayMesh = curb_st.commit()
	var paired_marker_mesh: ArrayMesh = marker_st.commit()

	for i: int in range(ramp_specs.size()):
		var rs: Dictionary = ramp_specs[i]
		var pos: Vector3 = rs["pos"]
		var rot_y: float = rs["rot_y"]

		var body: StaticBody3D = StaticBody3D.new()
		body.name = "JumpRamp_" + str(i)
		body.position = pos
		body.rotation.y = rot_y
		body.collision_layer = GameState.LAYER_WORLD
		body.collision_mask = 0
		add_child(body)

		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = wedge_mesh
		mi.material_override = ramp_mat
		body.add_child(mi)

		# Glowing lip markers + curbs batched per ramp (cast_shadow OFF for tiny lip details).
		var curb: MeshInstance3D = MeshInstance3D.new()
		curb.mesh = paired_curb_mesh
		curb.material_override = curb_mat
		curb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		curb.visibility_range_end = 240.0
		body.add_child(curb)

		var marker: MeshInstance3D = MeshInstance3D.new()
		marker.mesh = paired_marker_mesh
		marker.material_override = tip_mat
		marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marker.visibility_range_end = 300.0
		body.add_child(marker)

		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = wedge_shape
		body.add_child(col)

		GameState.ramps.append({
			"pos": pos,
			"x": pos.x,
			"z": pos.z,
			"w": ramp_w,
			"l": ramp_l,
			"h": ramp_h,
			"rot_y": rot_y,
			"dir": rs["dir"],
		})


func _make_ramp_mesh(hw: float, hl: float, h: float) -> ArrayMesh:
	var fl: Vector3 = Vector3(-hw, h, -hl)
	var fr: Vector3 = Vector3(hw, h, -hl)
	var bl: Vector3 = Vector3(-hw, 0.0, hl)
	var br: Vector3 = Vector3(hw, 0.0, hl)
	var bfl: Vector3 = Vector3(-hw, 0.0, -hl)
	var bfr: Vector3 = Vector3(hw, 0.0, -hl)

	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Sloped top deck: v=0 at high lip (-Z), v=1 at low base (+Z) -> chevrons point to -Z.
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(fl)
	st.set_uv(Vector2(1.0, 0.0))
	st.add_vertex(fr)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(br)
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(fl)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(br)
	st.set_uv(Vector2(0.0, 1.0))
	st.add_vertex(bl)

	# Vertical rear/front launch wall (-Z face).
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(fr)
	st.set_uv(Vector2(1.0, 0.0))
	st.add_vertex(fl)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(bfl)
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(fr)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(bfl)
	st.set_uv(Vector2(0.0, 1.0))
	st.add_vertex(bfr)

	# Left side triangle.
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(fl)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(bl)
	st.set_uv(Vector2(0.0, 1.0))
	st.add_vertex(bfl)

	# Right side triangle.
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(fr)
	st.set_uv(Vector2(0.0, 1.0))
	st.add_vertex(bfr)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(br)

	st.generate_normals()
	return st.commit()


# =============================================================================
# 8 DESTRUCTIBLE INDUSTRIAL FUEL SILOS
# =============================================================================

func _build_tanks(tex_all: Dictionary) -> void:
	var silo_mat: StandardMaterial3D = StandardMaterial3D.new()
	silo_mat.albedo_texture = tex_all["hazard"]
	silo_mat.metallic = 0.28
	silo_mat.roughness = 0.48

	var dome_mat: StandardMaterial3D = StandardMaterial3D.new()
	dome_mat.albedo_color = Color(0.84, 0.80, 0.76)
	dome_mat.metallic = 0.55
	dome_mat.roughness = 0.35

	var stump_mat: StandardMaterial3D = StandardMaterial3D.new()
	stump_mat.albedo_color = Color(0.11, 0.10, 0.10)
	stump_mat.roughness = 0.94

	var ember_mat: StandardMaterial3D = StandardMaterial3D.new()
	ember_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ember_mat.albedo_color = Color(1.0, 0.34, 0.08)

	var beacon_mat: StandardMaterial3D = StandardMaterial3D.new()
	beacon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beacon_mat.albedo_color = Color(1.0, 0.24, 0.16)

	var positions: Array[Vector3] = [
		Vector3(-58.0, 0.0, -56.0),
		Vector3(-72.0, 0.0, -48.0),
		Vector3(60.0, 0.0, -58.0),
		Vector3(74.0, 0.0, -44.0),
		Vector3(-64.0, 0.0, 66.0),
		Vector3(-50.0, 0.0, 78.0),
		Vector3(66.0, 0.0, 64.0),
		Vector3(80.0, 0.0, 52.0),
	]

	var cyl_shape: CylinderShape3D = CylinderShape3D.new()
	cyl_shape.radius = 4.2
	cyl_shape.height = 11.8

	# Shared meshes across all 8 fuel silos (eliminates 32 redundant mesh allocations + high-poly beacons).
	var cm: CylinderMesh = CylinderMesh.new()
	cm.top_radius = 4.2
	cm.bottom_radius = 4.2
	cm.height = 10.6
	cm.radial_segments = 14

	var dm: SphereMesh = SphereMesh.new()
	dm.radius = 4.18
	dm.height = 3.2
	dm.radial_segments = 12
	dm.rings = 5

	var bm: SphereMesh = SphereMesh.new()
	bm.radius = 0.65
	bm.height = 1.3
	bm.radial_segments = 8
	bm.rings = 5

	var sm: CylinderMesh = CylinderMesh.new()
	sm.top_radius = 3.8
	sm.bottom_radius = 4.4
	sm.height = 1.7
	sm.radial_segments = 10

	var em: CylinderMesh = CylinderMesh.new()
	em.top_radius = 2.6
	em.bottom_radius = 2.6
	em.height = 0.25
	em.radial_segments = 10

	for i: int in range(positions.size()):
		var pos: Vector3 = positions[i]
		var body: StaticBody3D = StaticBody3D.new()
		body.name = "FuelSilo_" + str(i)
		body.position = pos
		body.collision_layer = GameState.LAYER_DESTRUCTIBLE
		body.collision_mask = 0
		body.set_meta("destruct_kind", "tank")
		body.set_meta("destruct_idx", i)
		add_child(body)

		var intact: Node3D = Node3D.new()
		body.add_child(intact)
		var cmi: MeshInstance3D = MeshInstance3D.new()
		cmi.mesh = cm
		cmi.material_override = silo_mat
		cmi.position = Vector3(0.0, 5.3, 0.0)
		intact.add_child(cmi)

		var dmi: MeshInstance3D = MeshInstance3D.new()
		dmi.mesh = dm
		dmi.material_override = dome_mat
		dmi.position = Vector3(0.0, 10.6, 0.0)
		dmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		intact.add_child(dmi)

		var bmi: MeshInstance3D = MeshInstance3D.new()
		bmi.mesh = bm
		bmi.material_override = beacon_mat
		bmi.position = Vector3(0.0, 12.6, 0.0)
		bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bmi.visibility_range_end = 280.0
		intact.add_child(bmi)

		# Destroyed blackened stump debris mesh (hidden initially).
		var stump: Node3D = Node3D.new()
		stump.visible = false
		body.add_child(stump)
		var smi: MeshInstance3D = MeshInstance3D.new()
		smi.mesh = sm
		smi.material_override = stump_mat
		smi.position = Vector3(0.0, 0.85, 0.0)
		smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		stump.add_child(smi)

		var emi: MeshInstance3D = MeshInstance3D.new()
		emi.mesh = em
		emi.material_override = ember_mat
		emi.position = Vector3(0.0, 1.72, 0.0)
		emi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		stump.add_child(emi)

		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = cyl_shape
		col.position = Vector3(0.0, 5.9, 0.0)
		body.add_child(col)

		GameState.tanks.append({
			"pos": pos,
			"x": pos.x,
			"z": pos.z,
			"r": 4.2,
			"h": 11.8,
			"hp": 45.0,
			"max_hp": 45.0,
			"alive": true,
			"destroyed": false,
			"body": body,
			"intact": intact,
			"stump": stump,
			"col": col,
		})


# =============================================================================
# 4 DESTRUCTIBLE SPINNING RADAR WATCHTOWERS
# =============================================================================

func _build_towers(tex_all: Dictionary) -> void:
	var steel_mat: StandardMaterial3D = StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.28, 0.30, 0.34)
	steel_mat.albedo_texture = tex_all["hull"]
	steel_mat.metallic = 0.68
	steel_mat.roughness = 0.42

	var hazard_mat: StandardMaterial3D = StandardMaterial3D.new()
	hazard_mat.albedo_texture = tex_all["hazard"]
	hazard_mat.roughness = 0.55

	var dish_mat: StandardMaterial3D = StandardMaterial3D.new()
	dish_mat.albedo_color = Color(0.92, 0.90, 0.86)
	dish_mat.metallic = 0.35
	dish_mat.roughness = 0.30

	var cyan_mat: StandardMaterial3D = StandardMaterial3D.new()
	cyan_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cyan_mat.albedo_color = Color(0.24, 0.92, 1.0)

	var stump_mat: StandardMaterial3D = StandardMaterial3D.new()
	stump_mat.albedo_color = Color(0.12, 0.11, 0.12)
	stump_mat.roughness = 0.94

	var positions: Array[Vector3] = [
		Vector3(-155.0, 0.0, -38.0),
		Vector3(155.0, 0.0, 38.0),
		Vector3(-42.0, 0.0, -165.0),
		Vector3(42.0, 0.0, 165.0),
	]

	var col_shape: CylinderShape3D = CylinderShape3D.new()
	col_shape.radius = 3.5
	col_shape.height = 21.0

	# Shared meshes across all 4 radar watchtowers (merge base + top hazard collar into 1 mesh).
	var base_m: CylinderMesh = CylinderMesh.new()
	base_m.top_radius = 2.6
	base_m.bottom_radius = 3.8
	base_m.height = 2.4
	base_m.radial_segments = 8
	var plat_m: CylinderMesh = CylinderMesh.new()
	plat_m.top_radius = 3.4
	plat_m.bottom_radius = 2.8
	plat_m.height = 1.4
	plat_m.radial_segments = 8
	var haz_st: SurfaceTool = SurfaceTool.new()
	haz_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_append_mesh_to_st(haz_st, base_m, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.2, 0.0)))
	_append_mesh_to_st(haz_st, plat_m, Transform3D(Basis.IDENTITY, Vector3(0.0, 17.5, 0.0)))
	var tower_hazard_mesh: ArrayMesh = haz_st.commit()

	var mast_m: CylinderMesh = CylinderMesh.new()
	mast_m.top_radius = 1.05
	mast_m.bottom_radius = 2.15
	mast_m.height = 15.0
	mast_m.radial_segments = 6

	var bar_m: BoxMesh = BoxMesh.new()
	bar_m.size = Vector3(7.4, 1.6, 0.65)

	var emitter_m: SphereMesh = SphereMesh.new()
	emitter_m.radius = 0.52
	emitter_m.height = 1.04
	emitter_m.radial_segments = 8
	emitter_m.rings = 5

	var st_m: CylinderMesh = CylinderMesh.new()
	st_m.top_radius = 2.4
	st_m.bottom_radius = 3.8
	st_m.height = 2.2
	st_m.radial_segments = 8

	for i: int in range(positions.size()):
		var pos: Vector3 = positions[i]
		var body: StaticBody3D = StaticBody3D.new()
		body.name = "RadarTower_" + str(i)
		body.position = pos
		body.collision_layer = GameState.LAYER_DESTRUCTIBLE
		body.collision_mask = 0
		body.set_meta("destruct_kind", "tower")
		body.set_meta("destruct_idx", i)
		add_child(body)

		var intact: Node3D = Node3D.new()
		body.add_child(intact)

		var haz_mi: MeshInstance3D = MeshInstance3D.new()
		haz_mi.mesh = tower_hazard_mesh
		haz_mi.material_override = hazard_mat
		haz_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		intact.add_child(haz_mi)

		var mast_mi: MeshInstance3D = MeshInstance3D.new()
		mast_mi.mesh = mast_m
		mast_mi.material_override = steel_mat
		mast_mi.position = Vector3(0.0, 9.5, 0.0)
		intact.add_child(mast_mi)

		# Rotating radar dish assembly.
		var dish: Node3D = Node3D.new()
		dish.position = Vector3(0.0, 19.6, 0.0)
		intact.add_child(dish)
		var bar_mi: MeshInstance3D = MeshInstance3D.new()
		bar_mi.mesh = bar_m
		bar_mi.material_override = dish_mat
		bar_mi.position = Vector3(0.0, 0.8, 0.45)
		dish.add_child(bar_mi)

		var em_mi: MeshInstance3D = MeshInstance3D.new()
		em_mi.mesh = emitter_m
		em_mi.material_override = cyan_mat
		em_mi.position = Vector3(0.0, 0.9, -1.65)
		em_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		em_mi.visibility_range_end = 280.0
		dish.add_child(em_mi)

		# Blackened stump mesh.
		var stump: Node3D = Node3D.new()
		stump.visible = false
		body.add_child(stump)
		var st_mi: MeshInstance3D = MeshInstance3D.new()
		st_mi.mesh = st_m
		st_mi.material_override = stump_mat
		st_mi.position = Vector3(0.0, 1.1, 0.0)
		st_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		stump.add_child(st_mi)

		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = col_shape
		col.position = Vector3(0.0, 10.5, 0.0)
		body.add_child(col)

		_tower_dishes.append(dish)
		GameState.towers.append({
			"pos": pos,
			"x": pos.x,
			"z": pos.z,
			"r": 3.5,
			"h": 21.0,
			"hp": 65.0,
			"max_hp": 65.0,
			"alive": true,
			"destroyed": false,
			"body": body,
			"intact": intact,
			"stump": stump,
			"col": col,
			"dish": dish,
		})


# =============================================================================
# 3 GLOWING ROTATING STAR FOX SKY RINGS
# =============================================================================

func _build_sky_rings() -> void:
	var ring_specs: Array[Dictionary] = [
		{"pos": Vector3(0.0, 26.0, -34.0), "rot_y": 0.0},
		{"pos": Vector3(88.0, 34.0, 62.0), "rot_y": -0.65},
		{"pos": Vector3(-92.0, 30.0, 58.0), "rot_y": 0.65},
	]
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 8.4
	torus.outer_radius = 9.45
	torus.rings = 28
	torus.ring_segments = 8

	var pip_mesh: BoxMesh = BoxMesh.new()
	pip_mesh.size = Vector3(1.15, 1.15, 1.15)
	var pip_st: SurfaceTool = SurfaceTool.new()
	pip_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pip_rot: Basis = Basis.from_euler(Vector3(deg_to_rad(45.0), deg_to_rad(45.0), 0.0))
	for p_i: int in range(6):
		var ang: float = (float(p_i) / 6.0) * TAU
		_append_mesh_to_st(pip_st, pip_mesh, Transform3D(pip_rot, Vector3(cos(ang) * 10.6, sin(ang) * 10.6, 0.0)))
	var combined_pips_mesh: ArrayMesh = pip_st.commit()

	var pip_mat: StandardMaterial3D = StandardMaterial3D.new()
	pip_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pip_mat.albedo_color = Color(1.0, 0.80, 0.24)

	var area_shape: CylinderShape3D = CylinderShape3D.new()
	area_shape.radius = 8.8
	area_shape.height = 3.2

	for i: int in range(ring_specs.size()):
		var rs: Dictionary = ring_specs[i]
		var pos: Vector3 = rs["pos"]
		var rot_y: float = rs["rot_y"]

		var root: Node3D = Node3D.new()
		root.name = "SkyRing_" + str(i)
		root.position = pos
		root.rotation.y = rot_y
		add_child(root)

		var rm: StandardMaterial3D = StandardMaterial3D.new()
		rm.albedo_color = _ring_ready_col
		rm.emission_enabled = true
		rm.emission = _ring_ready_col
		rm.emission_energy_multiplier = 3.2
		rm.roughness = 0.2

		var spinner: Node3D = Node3D.new()
		root.add_child(spinner)

		var ring_mi: MeshInstance3D = MeshInstance3D.new()
		ring_mi.mesh = torus
		ring_mi.material_override = rm
		ring_mi.rotation_degrees.x = 90.0
		ring_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		spinner.add_child(ring_mi)

		var pips_mi: MeshInstance3D = MeshInstance3D.new()
		pips_mi.mesh = combined_pips_mesh
		pips_mi.material_override = pip_mat
		pips_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pips_mi.visibility_range_end = 420.0
		spinner.add_child(pips_mi)

		var area: Area3D = Area3D.new()
		area.collision_layer = GameState.LAYER_TRIGGER
		area.collision_mask = GameState.LAYER_PLAYER | GameState.LAYER_ENEMY
		area.monitoring = true
		area.monitorable = true
		area.set_meta("ring_idx", i)
		var acol: CollisionShape3D = CollisionShape3D.new()
		acol.shape = area_shape
		acol.rotation_degrees.x = 90.0
		area.add_child(acol)
		root.add_child(area)

		_ring_spinners.append(spinner)
		_ring_mats.append(rm)
		GameState.rings.append({
			"pos": pos,
			"x": pos.x,
			"y": pos.y,
			"z": pos.z,
			"r": 9.0,
			"radius": 9.5,
			"cd": 0.0,
			"cooldown": 0.0,
			"collected": false,
			"area": area,
			"node": root,
			"spinner": spinner,
			"mat": rm,
		})


# =============================================================================
# POOLED ROTATING PICKUP CRATES + VERTICAL LIGHT BEAMS
# =============================================================================

func _build_pickup_pool(tex_all: Dictionary) -> void:
	var crate_mesh: BoxMesh = BoxMesh.new()
	crate_mesh.size = Vector3(2.2, 2.2, 2.2)

	var strap_mesh: BoxMesh = BoxMesh.new()
	strap_mesh.size = Vector3(2.34, 0.42, 2.34)
	var strap_mat: StandardMaterial3D = StandardMaterial3D.new()
	strap_mat.albedo_color = Color(0.14, 0.15, 0.18)
	strap_mat.metallic = 0.7
	strap_mat.roughness = 0.4

	var beam_mesh: CylinderMesh = CylinderMesh.new()
	beam_mesh.top_radius = 0.18
	beam_mesh.bottom_radius = 1.05
	beam_mesh.height = 24.0
	beam_mesh.radial_segments = 10

	var default_col: Color = Color(1.0, 0.65, 0.16)
	for i: int in range(MAX_PICKUP_POOL):
		var root: Node3D = Node3D.new()
		root.name = "PickupCrate_" + str(i)
		root.visible = false
		add_child(root)

		var cm: StandardMaterial3D = StandardMaterial3D.new()
		cm.albedo_color = default_col
		cm.albedo_texture = tex_all["hull"]
		cm.emission_enabled = true
		cm.emission = default_col
		cm.emission_energy_multiplier = 1.65
		cm.roughness = 0.25

		var bm: StandardMaterial3D = StandardMaterial3D.new()
		bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		bm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		bm.cull_mode = BaseMaterial3D.CULL_DISABLED
		bm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		bm.albedo_color = Color(default_col.r, default_col.g, default_col.b, 0.24)

		var c_mi: MeshInstance3D = MeshInstance3D.new()
		c_mi.mesh = crate_mesh
		c_mi.material_override = cm
		c_mi.rotation_degrees = Vector3(18.0, 0.0, 18.0)
		c_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(c_mi)

		var s_mi: MeshInstance3D = MeshInstance3D.new()
		s_mi.mesh = strap_mesh
		s_mi.material_override = strap_mat
		s_mi.rotation_degrees = Vector3(18.0, 0.0, 18.0)
		s_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s_mi.visibility_range_end = 180.0
		root.add_child(s_mi)

		var b_mi: MeshInstance3D = MeshInstance3D.new()
		b_mi.mesh = beam_mesh
		b_mi.material_override = bm
		b_mi.position = Vector3(0.0, 11.5, 0.0)
		b_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		b_mi.visibility_range_end = 400.0
		root.add_child(b_mi)

		_pickup_pool.append(root)
		_pickup_crate_mats.append(cm)
		_pickup_beam_mats.append(bm)
		_pickup_last_colors.append(default_col)


func _append_mesh_to_st(st: SurfaceTool, mesh: Mesh, xf: Transform3D) -> void:
	var arrays: Array = mesh.surface_get_arrays(0)
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var has_norms: bool = norms.size() == verts.size()
	var has_uvs: bool = uvs.size() == verts.size()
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


func _add_static_box(body: StaticBody3D, size: Vector3, pos: Vector3, mat: Material, with_collider: bool, casts_shadow: bool = true) -> void:
	var bm: BoxMesh = BoxMesh.new()
	bm.size = size
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	if not casts_shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	if with_collider:
		var bs: BoxShape3D = BoxShape3D.new()
		bs.size = size
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = bs
		col.position = pos
		body.add_child(col)
