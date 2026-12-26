class_name VFXPool
extends Node3D

# High-performance pooled VFX manager listening to GameState signals:
# - 2 MultiMeshInstance3D particle pools (240 additive + 80 alpha smoke = 2 draw calls)
# - 16 expanding additive 3D shockwave rings
# - 4 always-active OmniLight3D explosion flashes (intensity decays to 0)
# - 20 charred scorch crater decals on ground
# - 24 real Jolt RigidBody3D physical debris chunks

const MAX_ADD: int = 240
const MAX_SMOKE: int = 80
const MAX_RINGS: int = 16
const MAX_FLASHES: int = 4
const MAX_CRATERS: int = 20
const MAX_DEBRIS: int = 24

var _initialized: bool = false
var _add_budget: int = MAX_ADD
var _smoke_budget: int = MAX_SMOKE
var _debris_budget: int = MAX_DEBRIS

# Additive particle pool (packed flat arrays for zero per-frame allocations).
var _add_mmi: MultiMeshInstance3D = null
var _add_count: int = 0
var _add_pos: PackedVector3Array = PackedVector3Array()
var _add_vel: PackedVector3Array = PackedVector3Array()
var _add_age: PackedFloat32Array = PackedFloat32Array()
var _add_life: PackedFloat32Array = PackedFloat32Array()
var _add_sz0: PackedFloat32Array = PackedFloat32Array()
var _add_sz1: PackedFloat32Array = PackedFloat32Array()
var _add_grav: PackedFloat32Array = PackedFloat32Array()
var _add_drag: PackedFloat32Array = PackedFloat32Array()
var _add_c0: PackedColorArray = PackedColorArray()
var _add_c1: PackedColorArray = PackedColorArray()

# Smoke particle pool.
var _smoke_mmi: MultiMeshInstance3D = null
var _smoke_count: int = 0
var _smoke_pos: PackedVector3Array = PackedVector3Array()
var _smoke_vel: PackedVector3Array = PackedVector3Array()
var _smoke_age: PackedFloat32Array = PackedFloat32Array()
var _smoke_life: PackedFloat32Array = PackedFloat32Array()
var _smoke_sz0: PackedFloat32Array = PackedFloat32Array()
var _smoke_sz1: PackedFloat32Array = PackedFloat32Array()
var _smoke_grav: PackedFloat32Array = PackedFloat32Array()
var _smoke_drag: PackedFloat32Array = PackedFloat32Array()
var _smoke_c0: PackedColorArray = PackedColorArray()
var _smoke_c1: PackedColorArray = PackedColorArray()

# Shockwave ring pool.
var _ring_meshes: Array[MeshInstance3D] = []
var _ring_mats: Array[StandardMaterial3D] = []
var _ring_age: PackedFloat32Array = PackedFloat32Array()
var _ring_life: PackedFloat32Array = PackedFloat32Array()
var _ring_rad: PackedFloat32Array = PackedFloat32Array()
var _ring_col: PackedColorArray = PackedColorArray()
var _ring_active: PackedByteArray = PackedByteArray()
var _ring_cursor: int = 0

# Pooled OmniLight3D flashes (always active in scene so zero shader recompiles).
var _flash_lights: Array[OmniLight3D] = []
var _flash_energy: PackedFloat32Array = PackedFloat32Array()
var _flash_decay: PackedFloat32Array = PackedFloat32Array()
var _flash_cursor: int = 0

# Pooled scorch craters on ground.
var _crater_meshes: Array[MeshInstance3D] = []
var _crater_cursor: int = 0

# Pooled Jolt RigidBody3D physical debris chunks.
var _debris_bodies: Array[RigidBody3D] = []
var _debris_mats: Array[StandardMaterial3D] = []
var _debris_age: PackedFloat32Array = PackedFloat32Array()
var _debris_life: PackedFloat32Array = PackedFloat32Array()
var _debris_active: PackedByteArray = PackedByteArray()
var _debris_cursor: int = 0

const MAX_DEBRIS_PER_FRAME: int = 4

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _debris_spawned_frame: int = 0


func _ready() -> void:
	_rng.randomize()
	_init_pools()
	_connect_signals()


func _exit_tree() -> void:
	_disconnect_signals()


func set_budgets(particle_max: int, debris_max: int) -> void:
	var p_clamped: int = clampi(particle_max, 24, MAX_ADD + MAX_SMOKE)
	_smoke_budget = clampi(int(float(p_clamped) * 0.25), 8, MAX_SMOKE)
	_add_budget = clampi(p_clamped - _smoke_budget, 16, MAX_ADD)
	_debris_budget = clampi(debris_max, 0, MAX_DEBRIS)
	if _add_count > _add_budget:
		_add_count = _add_budget
	if _smoke_count > _smoke_budget:
		_smoke_count = _smoke_budget
	for i: int in range(_debris_budget, _debris_bodies.size()):
		if _debris_active[i] != 0:
			_park_debris(i)


func prewarm(pos: Vector3) -> void:
	if not _initialized:
		return
	var tiny := Transform3D(Basis.from_scale(Vector3(0.01, 0.01, 0.01)), pos)
	if _add_mmi != null and _add_mmi.multimesh != null:
		_add_mmi.multimesh.set_instance_transform(0, tiny)
		_add_mmi.multimesh.set_instance_color(0, Color(1.0, 0.8, 0.3, 0.05))
		_add_mmi.multimesh.visible_instance_count = 1
	if _smoke_mmi != null and _smoke_mmi.multimesh != null:
		_smoke_mmi.multimesh.set_instance_transform(0, tiny)
		_smoke_mmi.multimesh.set_instance_color(0, Color(0.2, 0.2, 0.2, 0.05))
		_smoke_mmi.multimesh.visible_instance_count = 1
	if not _ring_meshes.is_empty():
		_ring_meshes[0].position = pos
		_ring_meshes[0].scale = Vector3(0.01, 0.01, 0.01)
		_ring_meshes[0].visible = true
	if not _crater_meshes.is_empty():
		_crater_meshes[0].position = pos
		_crater_meshes[0].scale = Vector3(0.01, 0.01, 0.01)
		_crater_meshes[0].visible = true
	if not _debris_bodies.is_empty():
		_debris_bodies[0].freeze = true
		_debris_bodies[0].position = pos
		_debris_bodies[0].visible = true


func reset() -> void:
	_add_count = 0
	_smoke_count = 0
	_debris_spawned_frame = 0
	if _add_mmi != null and _add_mmi.multimesh != null:
		_add_mmi.multimesh.visible_instance_count = 0
	if _smoke_mmi != null and _smoke_mmi.multimesh != null:
		_smoke_mmi.multimesh.visible_instance_count = 0
	for i: int in range(_ring_meshes.size()):
		_ring_active[i] = 0
		_ring_meshes[i].visible = false
	for i: int in range(_flash_lights.size()):
		_flash_energy[i] = 0.0
		_flash_lights[i].light_energy = 0.0
		_flash_lights[i].omni_range = 1.0
		_flash_lights[i].position = Vector3(0.0, -500.0, 0.0)
	for i: int in range(_crater_meshes.size()):
		_crater_meshes[i].visible = false
	_crater_cursor = 0
	for i: int in range(_debris_bodies.size()):
		_park_debris(i)


func _connect_signals() -> void:
	if not GameState.explosion_requested.is_connected(_on_explosion):
		GameState.explosion_requested.connect(_on_explosion)
	if not GameState.sparks_requested.is_connected(_on_sparks):
		GameState.sparks_requested.connect(_on_sparks)
	if not GameState.exhaust_requested.is_connected(_on_exhaust):
		GameState.exhaust_requested.connect(_on_exhaust)
	if not GameState.ring_pulse_requested.is_connected(_on_ring_pulse):
		GameState.ring_pulse_requested.connect(_on_ring_pulse)
	if not GameState.debris_requested.is_connected(_on_debris):
		GameState.debris_requested.connect(_on_debris)
	if not GameState.crater_requested.is_connected(_on_crater):
		GameState.crater_requested.connect(_on_crater)


func _disconnect_signals() -> void:
	if GameState.explosion_requested.is_connected(_on_explosion):
		GameState.explosion_requested.disconnect(_on_explosion)
	if GameState.sparks_requested.is_connected(_on_sparks):
		GameState.sparks_requested.disconnect(_on_sparks)
	if GameState.exhaust_requested.is_connected(_on_exhaust):
		GameState.exhaust_requested.disconnect(_on_exhaust)
	if GameState.ring_pulse_requested.is_connected(_on_ring_pulse):
		GameState.ring_pulse_requested.disconnect(_on_ring_pulse)
	if GameState.debris_requested.is_connected(_on_debris):
		GameState.debris_requested.disconnect(_on_debris)
	if GameState.crater_requested.is_connected(_on_crater):
		GameState.crater_requested.disconnect(_on_crater)


func _init_pools() -> void:
	if _initialized:
		return
	_initialized = true
	var tex_all: Dictionary = ProceduralTextures.get_all()
	var flare_tex: ImageTexture = tex_all["flare"]
	var crater_tex: ImageTexture = tex_all["crater"]
	var hull_tex: ImageTexture = tex_all["hull"]

	# Resize packed particle buffers.
	_add_pos.resize(MAX_ADD)
	_add_vel.resize(MAX_ADD)
	_add_age.resize(MAX_ADD)
	_add_life.resize(MAX_ADD)
	_add_sz0.resize(MAX_ADD)
	_add_sz1.resize(MAX_ADD)
	_add_grav.resize(MAX_ADD)
	_add_drag.resize(MAX_ADD)
	_add_c0.resize(MAX_ADD)
	_add_c1.resize(MAX_ADD)

	_smoke_pos.resize(MAX_SMOKE)
	_smoke_vel.resize(MAX_SMOKE)
	_smoke_age.resize(MAX_SMOKE)
	_smoke_life.resize(MAX_SMOKE)
	_smoke_sz0.resize(MAX_SMOKE)
	_smoke_sz1.resize(MAX_SMOKE)
	_smoke_grav.resize(MAX_SMOKE)
	_smoke_drag.resize(MAX_SMOKE)
	_smoke_c0.resize(MAX_SMOKE)
	_smoke_c1.resize(MAX_SMOKE)

	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)

	# Draw call 1: 240 additive fire/spark/exhaust particles.
	var add_mat: StandardMaterial3D = StandardMaterial3D.new()
	add_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	add_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	add_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	add_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	add_mat.billboard_keep_scale = true
	add_mat.vertex_color_use_as_albedo = true
	add_mat.albedo_texture = flare_tex
	add_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	add_mat.no_depth_test = false

	var add_mm: MultiMesh = MultiMesh.new()
	add_mm.transform_format = MultiMesh.TRANSFORM_3D
	add_mm.use_colors = true
	add_mm.mesh = quad
	add_mm.instance_count = MAX_ADD
	add_mm.visible_instance_count = 0

	_add_mmi = MultiMeshInstance3D.new()
	_add_mmi.name = "AdditiveParticlePool"
	_add_mmi.multimesh = add_mm
	_add_mmi.material_override = add_mat
	_add_mmi.custom_aabb = AABB(Vector3(-420.0, -30.0, -420.0), Vector3(840.0, 280.0, 840.0))
	_add_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_add_mmi)

	# Draw call 2: 80 alpha smoke particles.
	var smoke_mat: StandardMaterial3D = StandardMaterial3D.new()
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	smoke_mat.billboard_keep_scale = true
	smoke_mat.vertex_color_use_as_albedo = true
	smoke_mat.albedo_texture = flare_tex
	smoke_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED

	var smoke_mm: MultiMesh = MultiMesh.new()
	smoke_mm.transform_format = MultiMesh.TRANSFORM_3D
	smoke_mm.use_colors = true
	smoke_mm.mesh = quad
	smoke_mm.instance_count = MAX_SMOKE
	smoke_mm.visible_instance_count = 0

	_smoke_mmi = MultiMeshInstance3D.new()
	_smoke_mmi.name = "SmokeParticlePool"
	_smoke_mmi.multimesh = smoke_mm
	_smoke_mmi.material_override = smoke_mat
	_smoke_mmi.custom_aabb = AABB(Vector3(-420.0, -30.0, -420.0), Vector3(840.0, 280.0, 840.0))
	_smoke_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_smoke_mmi)

	# 16 expanding additive shockwave rings.
	_ring_age.resize(MAX_RINGS)
	_ring_life.resize(MAX_RINGS)
	_ring_rad.resize(MAX_RINGS)
	_ring_col.resize(MAX_RINGS)
	_ring_active.resize(MAX_RINGS)
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 0.86
	torus.outer_radius = 1.0
	torus.rings = 24
	torus.ring_segments = 6
	for i: int in range(MAX_RINGS):
		var rm: StandardMaterial3D = StandardMaterial3D.new()
		rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		rm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		rm.cull_mode = BaseMaterial3D.CULL_DISABLED
		rm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		rm.albedo_color = Color(1.0, 0.72, 0.25, 0.0)
		var rmi: MeshInstance3D = MeshInstance3D.new()
		rmi.name = "ShockRing_" + str(i)
		rmi.mesh = torus
		rmi.material_override = rm
		rmi.visible = false
		rmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(rmi)
		_ring_meshes.append(rmi)
		_ring_mats.append(rm)
		_ring_active[i] = 0

	# 4 always-active OmniLight3D explosion flashes.
	_flash_energy.resize(MAX_FLASHES)
	_flash_decay.resize(MAX_FLASHES)
	for i: int in range(MAX_FLASHES):
		var ol: OmniLight3D = OmniLight3D.new()
		ol.name = "ExplosionFlash_" + str(i)
		ol.visible = true
		ol.shadow_enabled = false
		ol.light_energy = 0.0
		ol.omni_range = 1.0
		ol.omni_attenuation = 1.45
		ol.position = Vector3(0.0, -500.0, 0.0)
		add_child(ol)
		_flash_lights.append(ol)
		_flash_energy[i] = 0.0
		_flash_decay[i] = 16.0

	# 20 charred scorch crater decals on ground (y = 0.08 + tiny offset).
	var crater_quad: QuadMesh = QuadMesh.new()
	crater_quad.size = Vector2(1.0, 1.0)
	var crater_mat: StandardMaterial3D = StandardMaterial3D.new()
	crater_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	crater_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	crater_mat.albedo_texture = crater_tex
	crater_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	for i: int in range(MAX_CRATERS):
		var cmi: MeshInstance3D = MeshInstance3D.new()
		cmi.name = "ScorchCrater_" + str(i)
		cmi.mesh = crater_quad
		cmi.material_override = crater_mat
		cmi.rotation_degrees.x = -90.0
		cmi.visible = false
		cmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(cmi)
		_crater_meshes.append(cmi)

	# 24 real Jolt RigidBody3D physical debris chunks.
	_debris_age.resize(MAX_DEBRIS)
	_debris_life.resize(MAX_DEBRIS)
	_debris_active.resize(MAX_DEBRIS)
	var shard_sizes: Array[Vector3] = [
		Vector3(0.85, 0.28, 1.15),
		Vector3(0.62, 0.52, 0.74),
		Vector3(1.10, 0.22, 0.55),
		Vector3(0.58, 0.34, 0.92),
	]
	for i: int in range(MAX_DEBRIS):
		var sz: Vector3 = shard_sizes[i % shard_sizes.size()]
		var rb: RigidBody3D = RigidBody3D.new()
		rb.name = "DebrisChunk_" + str(i)
		rb.collision_layer = GameState.LAYER_DEBRIS
		rb.collision_mask = GameState.LAYER_WORLD
		rb.mass = 8.0
		rb.gravity_scale = 1.25
		rb.linear_damp = 0.35
		rb.angular_damp = 0.45
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		rb.freeze = true
		rb.visible = false
		rb.position = Vector3(0.0, -200.0, 0.0)

		var bm: BoxMesh = BoxMesh.new()
		bm.size = sz
		var dm: StandardMaterial3D = StandardMaterial3D.new()
		dm.albedo_texture = hull_tex
		dm.albedo_color = Color(0.32, 0.30, 0.30)
		dm.metallic = 0.58
		dm.roughness = 0.48
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = bm
		mi.material_override = dm
		rb.add_child(mi)

		var bs: BoxShape3D = BoxShape3D.new()
		bs.size = sz
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = bs
		rb.add_child(col)

		add_child(rb)
		_debris_bodies.append(rb)
		_debris_mats.append(dm)
		_debris_active[i] = 0


func _process(dt: float) -> void:
	if not _initialized:
		return
	_debris_spawned_frame = 0
	var step: float = minf(dt, 0.05)

	# 1. Update additive particle pool with swap-back compaction (zero allocations).
	if _add_count > 0:
		var mm: MultiMesh = _add_mmi.multimesh
		var i: int = 0
		while i < _add_count:
			var age: float = _add_age[i] + step
			var life: float = _add_life[i]
			if age >= life:
				_add_count -= 1
				if i < _add_count:
					_add_pos[i] = _add_pos[_add_count]
					_add_vel[i] = _add_vel[_add_count]
					_add_age[i] = _add_age[_add_count]
					_add_life[i] = _add_life[_add_count]
					_add_sz0[i] = _add_sz0[_add_count]
					_add_sz1[i] = _add_sz1[_add_count]
					_add_grav[i] = _add_grav[_add_count]
					_add_drag[i] = _add_drag[_add_count]
					_add_c0[i] = _add_c0[_add_count]
					_add_c1[i] = _add_c1[_add_count]
				continue
			_add_age[i] = age
			var v: Vector3 = _add_vel[i]
			v.y -= _add_grav[i] * step
			var damp: float = maxf(0.0, 1.0 - _add_drag[i] * step)
			v *= damp
			_add_vel[i] = v
			var p: Vector3 = _add_pos[i] + v * step
			_add_pos[i] = p
			var t: float = age / life
			var s: float = lerpf(_add_sz0[i], _add_sz1[i], t)
			var c: Color = _add_c0[i].lerp(_add_c1[i], t)
			c.a *= (1.0 - t)
			mm.set_instance_transform(i, Transform3D(Basis(Vector3(s, 0.0, 0.0), Vector3(0.0, s, 0.0), Vector3(0.0, 0.0, s)), p))
			mm.set_instance_color(i, c)
			i += 1
		mm.visible_instance_count = _add_count

	# 2. Update alpha smoke particle pool.
	if _smoke_count > 0:
		var smm: MultiMesh = _smoke_mmi.multimesh
		var j: int = 0
		while j < _smoke_count:
			var sage: float = _smoke_age[j] + step
			var slife: float = _smoke_life[j]
			if sage >= slife:
				_smoke_count -= 1
				if j < _smoke_count:
					_smoke_pos[j] = _smoke_pos[_smoke_count]
					_smoke_vel[j] = _smoke_vel[_smoke_count]
					_smoke_age[j] = _smoke_age[_smoke_count]
					_smoke_life[j] = _smoke_life[_smoke_count]
					_smoke_sz0[j] = _smoke_sz0[_smoke_count]
					_smoke_sz1[j] = _smoke_sz1[_smoke_count]
					_smoke_grav[j] = _smoke_grav[_smoke_count]
					_smoke_drag[j] = _smoke_drag[_smoke_count]
					_smoke_c0[j] = _smoke_c0[_smoke_count]
					_smoke_c1[j] = _smoke_c1[_smoke_count]
				continue
			_smoke_age[j] = sage
			var sv: Vector3 = _smoke_vel[j]
			sv.y -= _smoke_grav[j] * step
			sv *= maxf(0.0, 1.0 - _smoke_drag[j] * step)
			_smoke_vel[j] = sv
			var sp: Vector3 = _smoke_pos[j] + sv * step
			_smoke_pos[j] = sp
			var st: float = sage / slife
			var ss: float = lerpf(_smoke_sz0[j], _smoke_sz1[j], st)
			var sc: Color = _smoke_c0[j].lerp(_smoke_c1[j], st)
			sc.a *= (1.0 - st * st)
			smm.set_instance_transform(j, Transform3D(Basis(Vector3(ss, 0.0, 0.0), Vector3(0.0, ss, 0.0), Vector3(0.0, 0.0, ss)), sp))
			smm.set_instance_color(j, sc)
			j += 1
		smm.visible_instance_count = _smoke_count

	# 3. Update expanding shockwave rings.
	for i: int in range(MAX_RINGS):
		if _ring_active[i] == 0:
			continue
		var rage: float = _ring_age[i] + step
		var rlife: float = _ring_life[i]
		if rage >= rlife:
			_ring_active[i] = 0
			_ring_meshes[i].visible = false
			continue
		_ring_age[i] = rage
		var rt: float = rage / rlife
		var ease_t: float = 1.0 - (1.0 - rt) * (1.0 - rt)
		var rad: float = lerpf(0.8, _ring_rad[i], ease_t)
		_ring_meshes[i].scale = Vector3(rad, lerpf(1.2, 0.25, rt), rad)
		var rc: Color = _ring_col[i]
		rc.a = (1.0 - rt) * 0.85
		_ring_mats[i].albedo_color = rc

	# 4. Decay OmniLight3D flashes smoothly.
	for i: int in range(MAX_FLASHES):
		var en: float = _flash_energy[i]
		if en > 0.0:
			en = maxf(0.0, en - _flash_decay[i] * step)
			_flash_energy[i] = en
			var ol: OmniLight3D = _flash_lights[i]
			ol.light_energy = en
			if en <= 0.001:
				ol.omni_range = 1.0
				ol.position = Vector3(0.0, -500.0, 0.0)

	# 5. Age & recycle physical debris chunks.
	for i: int in range(MAX_DEBRIS):
		if _debris_active[i] == 0:
			continue
		var dage: float = _debris_age[i] + step
		_debris_age[i] = dage
		if dage >= _debris_life[i] or _debris_bodies[i].global_position.y < -15.0:
			_park_debris(i)


# =============================================================================
# SPAWNERS & SIGNAL HANDLERS
# =============================================================================

func _spawn_add(pos: Vector3, vel: Vector3, sz0: float, sz1: float, c0: Color, c1: Color, life: float, grav: float, drag: float) -> void:
	if _add_budget <= 0:
		return
	var idx: int = _add_count
	if idx >= _add_budget:
		idx = _rng.randi_range(0, _add_budget - 1)
	else:
		_add_count += 1
	_add_pos[idx] = pos
	_add_vel[idx] = vel
	_add_age[idx] = 0.0
	_add_life[idx] = maxf(life, 0.05)
	_add_sz0[idx] = sz0
	_add_sz1[idx] = sz1
	_add_grav[idx] = grav
	_add_drag[idx] = drag
	_add_c0[idx] = c0
	_add_c1[idx] = c1


func _spawn_smoke(pos: Vector3, vel: Vector3, sz0: float, sz1: float, c0: Color, c1: Color, life: float, grav: float, drag: float) -> void:
	if _smoke_budget <= 0:
		return
	var idx: int = _smoke_count
	if idx >= _smoke_budget:
		idx = _rng.randi_range(0, _smoke_budget - 1)
	else:
		_smoke_count += 1
	_smoke_pos[idx] = pos
	_smoke_vel[idx] = vel
	_smoke_age[idx] = 0.0
	_smoke_life[idx] = maxf(life, 0.1)
	_smoke_sz0[idx] = sz0
	_smoke_sz1[idx] = sz1
	_smoke_grav[idx] = grav
	_smoke_drag[idx] = drag
	_smoke_c0[idx] = c0
	_smoke_c1[idx] = c1


func _spawn_ring(pos: Vector3, radius: float, color: Color, life: float = 0.55) -> void:
	var idx: int = _ring_cursor
	_ring_cursor = (_ring_cursor + 1) % MAX_RINGS
	_ring_active[idx] = 1
	_ring_age[idx] = 0.0
	_ring_life[idx] = life
	_ring_rad[idx] = maxf(radius, 1.5)
	_ring_col[idx] = color
	var rm: MeshInstance3D = _ring_meshes[idx]
	rm.position = pos
	rm.scale = Vector3(0.8, 1.0, 0.8)
	rm.visible = true
	_ring_mats[idx].albedo_color = Color(color.r, color.g, color.b, 0.88)


func _spawn_flash(pos: Vector3, color: Color, energy: float, light_range: float, decay: float) -> void:
	var idx: int = _flash_cursor
	_flash_cursor = (_flash_cursor + 1) % MAX_FLASHES
	var ol: OmniLight3D = _flash_lights[idx]
	ol.position = pos + Vector3(0.0, 0.8, 0.0)
	ol.light_color = color
	ol.light_energy = energy
	ol.omni_range = light_range
	_flash_energy[idx] = energy
	_flash_decay[idx] = decay


func _park_debris(idx: int) -> void:
	_debris_active[idx] = 0
	var rb: RigidBody3D = _debris_bodies[idx]
	rb.freeze = true
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO
	rb.visible = false
	rb.position = Vector3(0.0, -200.0, 0.0)


func _on_explosion(pos: Vector3, radius: float, col1: Color, col2: Color, big: bool) -> void:
	var r_eff: float = clampf(radius, 2.5, 22.0)
	var fire_n: int = 24 if big else 12
	var smoke_n: int = 10 if big else 5
	var spd_mul: float = clampf(r_eff * 1.65, 10.0, 34.0)

	# Core fiery flash sprite (clamped so chain detonations stay punchy without whiteout).
	var core_s0: float = clampf(r_eff * 0.78, 2.4, 14.0)
	var core_s1: float = clampf(r_eff * 1.45, 5.0, 26.0)
	_spawn_add(pos, Vector3.ZERO, core_s0, core_s1, Color(1.0, 0.96, 0.82, 0.95), Color(col1.r, col1.g, col1.b, 0.0), 0.34 if big else 0.24, 0.0, 2.0)

	for i: int in range(fire_n):
		var dir: Vector3 = Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-0.2, 1.1), _rng.randf_range(-1.0, 1.0)).normalized()
		var spd: float = _rng.randf_range(0.35, 1.05) * spd_mul
		var sz0: float = _rng.randf_range(0.9, 2.2) * (1.55 if big else 1.0)
		var c_start: Color = col1 if (i % 2 == 0) else col2
		_spawn_add(pos + dir * 0.6, dir * spd, sz0, sz0 * 2.1, c_start, Color(col2.r * 0.6, col2.g * 0.3, 0.05, 0.0), _rng.randf_range(0.32, 0.72), 14.0 if (i % 3 == 0) else 2.5, 2.2)

	for i: int in range(smoke_n):
		var sdir: Vector3 = Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.3, 1.2), _rng.randf_range(-1.0, 1.0)).normalized()
		var sspd: float = _rng.randf_range(2.5, 9.5) * (1.35 if big else 1.0)
		var s0: float = _rng.randf_range(2.0, 3.8) * (1.4 if big else 1.0)
		_spawn_smoke(pos + sdir * 0.8, sdir * sspd, s0, s0 * 2.4, Color(0.24, 0.18, 0.16, 0.68), Color(0.10, 0.09, 0.10, 0.0), _rng.randf_range(0.95, 1.75), -3.2, 1.3)

	_spawn_ring(pos, clampf(r_eff * (1.65 if big else 1.35), 4.0, 34.0), col1, 0.62 if big else 0.42)
	_spawn_flash(pos, col1, 9.0 if big else 5.2, clampf(r_eff * 2.2 + 10.0, 14.0, 56.0), 22.0 if big else 28.0)

	if big:
		_on_debris(pos, Vector3(0.0, 11.0, 0.0), col2, 6)
		if pos.y < 18.0:
			_on_crater(pos, clampf(r_eff * 0.78, 3.5, 11.0))


func _on_sparks(pos: Vector3, color: Color, count: int) -> void:
	var n: int = clampi(count, 1, 24)
	for i: int in range(n):
		var dir: Vector3 = Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.05, 1.0), _rng.randf_range(-1.0, 1.0)).normalized()
		var spd: float = _rng.randf_range(10.0, 28.0)
		_spawn_add(pos, dir * spd, 0.55, 0.14, color, Color(1.0, 0.92, 0.6, 0.0), _rng.randf_range(0.16, 0.40), 26.0, 1.2)


func _on_exhaust(pos: Vector3, vel: Vector3, size: float, color: Color, life: float) -> void:
	_spawn_add(pos, vel, size, size * 1.85, color, Color(color.r, color.g * 0.5, color.b * 0.3, 0.0), life, -1.2, 2.5)


func _on_ring_pulse(pos: Vector3, radius: float, color: Color) -> void:
	_spawn_ring(pos, radius, color, 0.52)


func _on_debris(pos: Vector3, vel: Vector3, color: Color, count: int) -> void:
	if _debris_budget <= 0:
		return
	var remain: int = MAX_DEBRIS_PER_FRAME - _debris_spawned_frame
	if remain <= 0:
		return
	var n: int = mini(clampi(count, 1, _debris_budget), remain)
	_debris_spawned_frame += n
	for i: int in range(n):
		var idx: int = _debris_cursor
		_debris_cursor = (_debris_cursor + 1) % _debris_budget
		var rb: RigidBody3D = _debris_bodies[idx]
		var dm: StandardMaterial3D = _debris_mats[idx]
		dm.albedo_color = color.lerp(Color(0.20, 0.18, 0.18), 0.42)
		rb.freeze = false
		rb.visible = true
		rb.global_position = pos + Vector3(_rng.randf_range(-1.4, 1.4), _rng.randf_range(0.5, 2.2), _rng.randf_range(-1.4, 1.4))
		rb.rotation = Vector3(_rng.randf_range(0.0, TAU), _rng.randf_range(0.0, TAU), _rng.randf_range(0.0, TAU))
		rb.linear_velocity = vel + Vector3(_rng.randf_range(-18.0, 18.0), _rng.randf_range(8.0, 22.0), _rng.randf_range(-18.0, 18.0))
		rb.angular_velocity = Vector3(_rng.randf_range(-10.0, 10.0), _rng.randf_range(-10.0, 10.0), _rng.randf_range(-10.0, 10.0))
		rb.sleeping = false
		_debris_age[idx] = 0.0
		_debris_life[idx] = _rng.randf_range(2.2, 3.2)
		_debris_active[idx] = 1


func _on_crater(pos: Vector3, radius: float) -> void:
	var idx: int = _crater_cursor
	_crater_cursor = (_crater_cursor + 1) % MAX_CRATERS
	var cm: MeshInstance3D = _crater_meshes[idx]
	cm.position = Vector3(pos.x, 0.08 + float(idx) * 0.002, pos.z)
	var dia: float = maxf(radius * 2.2, 2.5)
	cm.scale = Vector3(dia, dia, 1.0)
	cm.rotation = Vector3(-PI * 0.5, _rng.randf_range(0.0, TAU), 0.0)
	cm.visible = true
