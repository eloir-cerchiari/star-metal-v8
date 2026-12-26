class_name WeaponsSystem
extends Node3D

# =============================================================================
# STAR METAL V8 — POOLED WEAPONS & DESTRUCTIBLES SYSTEM (4 MULTIMESH DRAW CALLS)
# Swept raycast hit detection against Jolt Physics layers (zero tunneling)
# =============================================================================

signal pickup_spawn_requested(pos: Vector3, p_type: String)

const MAX_LASERS: int = 128
const MAX_MISSILES: int = 48
const MAX_MORTARS: int = 32
const MAX_MINES: int = 24
const MORTAR_GRAVITY: float = 34.0
const MAX_CHAIN_DEPTH: int = 3

var _lasers: Array[Dictionary] = []
var _missiles: Array[Dictionary] = []
var _mortars: Array[Dictionary] = []
var _mines: Array[Dictionary] = []

var _mm_lasers: MultiMeshInstance3D = null
var _mm_missiles: MultiMeshInstance3D = null
var _mm_mortars: MultiMeshInstance3D = null
var _mm_mines: MultiMeshInstance3D = null

var _ray_query: PhysicsRayQueryParameters3D = null
var _exclude_rids: Array[RID] = []
var _chain_depth: int = 0
var _pulse_time: float = 0.0
var _missile_rot_fix: Basis = Basis(Vector3.RIGHT, -PI * 0.5)
var _all_mask: int = 0
var _ghost_mask: int = 0


func _ready() -> void:
	_all_mask = GameState.LAYER_WORLD | GameState.LAYER_PLAYER | GameState.LAYER_ENEMY | GameState.LAYER_DESTRUCTIBLE
	_ghost_mask = GameState.LAYER_PLAYER | GameState.LAYER_ENEMY | GameState.LAYER_DESTRUCTIBLE

	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.collide_with_areas = false
	_ray_query.collide_with_bodies = true
	_ray_query.collision_mask = _all_mask

	_init_pools()
	_init_multimeshes()


func _init_pools() -> void:
	_lasers.clear()
	for i in range(MAX_LASERS):
		_lasers.append({
			"active": false, "pos": Vector3.ZERO, "vel": Vector3.ZERO,
			"life": 0.0, "dmg": 14.0, "color": Color.CYAN,
			"owner": null, "owner_rid": RID(), "owner_is_player": false, "scale_z": 1.0
		})

	_missiles.clear()
	for i in range(MAX_MISSILES):
		_missiles.append({
			"active": false, "pos": Vector3.ZERO, "vel": Vector3.ZERO,
			"life": 0.0, "dmg": 34.0, "radius": 11.0, "speed": 140.0,
			"turn_rate": 3.8, "ghost": false, "color": Color.ORANGE_RED,
			"owner": null, "owner_rid": RID(), "owner_is_player": false,
			"target": null, "smoke_t": 0.0
		})

	_mortars.clear()
	for i in range(MAX_MORTARS):
		_mortars.append({
			"active": false, "pos": Vector3.ZERO, "vel": Vector3.ZERO,
			"life": 0.0, "dmg": 52.0, "radius": 16.0,
			"bounces": 0, "max_bounces": 2, "color": Color(1.0, 0.65, 0.16),
			"owner": null, "owner_rid": RID(), "owner_is_player": false, "smoke_t": 0.0
		})

	_mines.clear()
	for i in range(MAX_MINES):
		_mines.append({
			"active": false, "pos": Vector3.ZERO, "base_y": 0.0,
			"life": 0.0, "arm_t": 0.0, "dmg": 58.0, "radius": 18.0,
			"color": Color(0.37, 0.90, 1.0),
			"owner": null, "owner_rid": RID(), "owner_is_player": false, "phase": 0.0
		})


func _init_multimeshes() -> void:
	var shared_aabb: AABB = AABB(Vector3(-420.0, -60.0, -420.0), Vector3(840.0, 260.0, 840.0))

	# 1. Lasers batch
	var laser_mesh: BoxMesh = BoxMesh.new()
	laser_mesh.size = Vector3(0.30, 0.30, 4.8)
	var laser_mat: StandardMaterial3D = _make_proj_material(true)
	laser_mesh.material = laser_mat
	_mm_lasers = _create_mm_node("LasersBatch", laser_mesh, MAX_LASERS, shared_aabb)

	# 2. Missiles batch (cone pointing +Y, rotated via _missile_rot_fix to -Z forward)
	var missile_mesh: CylinderMesh = CylinderMesh.new()
	missile_mesh.top_radius = 0.08
	missile_mesh.bottom_radius = 0.36
	missile_mesh.height = 2.8
	missile_mesh.radial_segments = 8
	missile_mesh.rings = 1
	missile_mesh.material = _make_proj_material(false)
	_mm_missiles = _create_mm_node("MissilesBatch", missile_mesh, MAX_MISSILES, shared_aabb)

	# 3. Mortars batch
	var mortar_mesh: SphereMesh = SphereMesh.new()
	mortar_mesh.radius = 0.85
	mortar_mesh.height = 1.7
	mortar_mesh.radial_segments = 10
	mortar_mesh.rings = 6
	mortar_mesh.material = _make_proj_material(false)
	_mm_mortars = _create_mm_node("MortarsBatch", mortar_mesh, MAX_MORTARS, shared_aabb)

	# 4. Mines batch
	var mine_mesh: CylinderMesh = CylinderMesh.new()
	mine_mesh.top_radius = 1.25
	mine_mesh.bottom_radius = 1.25
	mine_mesh.height = 0.55
	mine_mesh.radial_segments = 8
	mine_mesh.rings = 1
	mine_mesh.material = _make_proj_material(true)
	_mm_mines = _create_mm_node("MinesBatch", mine_mesh, MAX_MINES, shared_aabb)


func _make_proj_material(additive: bool) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	if additive:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	return mat


func _create_mm_node(node_name: String, mesh: Mesh, count: int, bounds: AABB) -> MultiMeshInstance3D:
	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = bounds
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = count
	mm.visible_instance_count = 0
	mm.mesh = mesh
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


func prewarm(pos: Vector3) -> void:
	var tiny := Transform3D(Basis.from_scale(Vector3(0.01, 0.01, 0.01)), pos)
	for mmi: MultiMeshInstance3D in [_mm_lasers, _mm_missiles, _mm_mortars, _mm_mines]:
		if mmi != null and mmi.multimesh != null:
			mmi.multimesh.set_instance_transform(0, tiny)
			mmi.multimesh.set_instance_color(0, Color(1.0, 0.8, 0.4, 0.05))
			mmi.multimesh.visible_instance_count = 1


func reset() -> void:
	for i in range(MAX_LASERS):
		_lasers[i]["active"] = false
		_lasers[i]["owner"] = null
	for i in range(MAX_MISSILES):
		_missiles[i]["active"] = false
		_missiles[i]["owner"] = null
		_missiles[i]["target"] = null
	for i in range(MAX_MORTARS):
		_mortars[i]["active"] = false
		_mortars[i]["owner"] = null
	for i in range(MAX_MINES):
		_mines[i]["active"] = false
		_mines[i]["owner"] = null

	if _mm_lasers != null:
		_mm_lasers.multimesh.visible_instance_count = 0
	if _mm_missiles != null:
		_mm_missiles.multimesh.visible_instance_count = 0
	if _mm_mortars != null:
		_mm_mortars.multimesh.visible_instance_count = 0
	if _mm_mines != null:
		_mm_mines.multimesh.visible_instance_count = 0
	_chain_depth = 0


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	var step: float = minf(delta, 0.05)
	_pulse_time += step
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	_tick_lasers(space, step)
	_tick_missiles(space, step)
	_tick_mortars(space, step)
	_tick_mines(step)


func fire_primary(v: CombatVehicle) -> void:
	if v == null or not is_instance_valid(v) or not v.alive or v.fire_cd > 0.0:
		return

	var base_cd: float = 0.25 if v.is_boss else 0.13
	if v.overdrive_timer > 0.0:
		base_cd *= 0.65
	v.fire_cd = base_cd

	var dmg: float = float(v.spec.get("laser_dmg", 14.0))
	if v.overdrive_timer > 0.0:
		dmg *= 1.45

	var xf: Transform3D = v.global_transform
	var fwd: Vector3 = (-xf.basis.z).normalized()
	var spd: float = 240.0 if v.is_player else (125.0 if v.is_boss else 148.0)

	# Soft auto-assist toward locked enemy (player) or player (AI)
	var aim_dir: Vector3 = fwd
	if v.is_player and GameState.locked_enemy != null and is_instance_valid(GameState.locked_enemy):
		var target_pos: Vector3 = GameState.locked_enemy.global_transform.origin + Vector3(0.0, 2.2, 0.0)
		var to_t: Vector3 = target_pos - (xf.origin + Vector3(0.0, 1.4, 0.0))
		var d: float = to_t.length()
		if d > 1.0 and d < 240.0:
			var t_dir: Vector3 = to_t / d
			if fwd.dot(t_dir) > 0.85:
				aim_dir = fwd.lerp(t_dir, 0.42).normalized()
	elif not v.is_player and GameState.player != null and is_instance_valid(GameState.player):
		var p_pos: Vector3 = GameState.player.global_transform.origin + Vector3(0.0, 1.4, 0.0)
		var to_p: Vector3 = p_pos - (xf.origin + Vector3(0.0, 2.0 if v.is_boss else 1.4, 0.0))
		var d_p: float = to_p.length()
		if d_p > 1.0 and d_p < 250.0:
			var p_dir: Vector3 = to_p / d_p
			if fwd.dot(p_dir) > 0.78:
				aim_dir = fwd.lerp(p_dir, 0.78 if v.is_boss else 0.55).normalized()

	var col: Color = Color(0.25, 0.96, 1.0)
	if v.overdrive_timer > 0.0:
		col = Color(1.0, 0.88, 0.24)
	elif not v.is_player:
		col = Color(1.0, 0.22, 0.14)

	var left_off: Vector3 = Vector3(-7.5, 3.0, -10.5) if v.is_boss else Vector3(-1.65, 1.35, -3.7)
	var right_off: Vector3 = Vector3(7.5, 3.0, -10.5) if v.is_boss else Vector3(1.65, 1.35, -3.7)
	var muzzle_l: Vector3 = xf.origin + xf.basis * left_off
	var muzzle_r: Vector3 = xf.origin + xf.basis * right_off
	var sz: float = 2.0 if v.is_boss else (1.35 if v.overdrive_timer > 0.0 else 1.0)

	_spawn_laser(muzzle_l, aim_dir * spd, dmg, col, v, sz)
	_spawn_laser(muzzle_r, aim_dir * spd, dmg, col, v, sz)

	GameState.sparks_requested.emit(muzzle_l, col, 2)
	GameState.sparks_requested.emit(muzzle_r, col, 2)
	if v.is_player:
		GameState.sfx_requested.emit(&"laser", 1.25 if v.overdrive_timer > 0.0 else 1.0)
	else:
		GameState.sfx_requested.emit(&"laser_enemy", 0.7 if v.is_boss else 0.9)


func fire_secondary(v: CombatVehicle, force_type: String = "") -> void:
	if v == null or not is_instance_valid(v) or not v.alive or v.sec_cd > 0.0:
		return

	var wtype: String = force_type if not force_type.is_empty() else v.secondary_type
	if v.is_player and force_type.is_empty():
		var count: int = int(v.ammo.get(wtype, 0))
		if count <= 0:
			GameState.callout_requested.emit("SEM MUNICAO!")
			GameState.sfx_requested.emit(&"empty", 1.0)
			v.sec_cd = 0.25
			return
		v.ammo[wtype] = count - 1
		GameState.hud_dirty.emit()

	var xf: Transform3D = v.global_transform
	var fwd: Vector3 = (-xf.basis.z).normalized()
	var w_info: Dictionary = GameState.SECONDARY_TYPES.get(wtype, GameState.SECONDARY_TYPES["homing"]) as Dictionary
	var w_col: Color = w_info.get("color", Color(1.0, 0.35, 0.25)) as Color

	if wtype == "homing":
		v.sec_cd = 0.45
		var pos: Vector3 = xf.origin + xf.basis * Vector3(0.0, 3.6 if v.is_boss else 2.2, -9.0 if v.is_boss else -3.4)
		var spd: float = float(w_info.get("speed", 140.0)) if v.is_player else 92.0
		var dmg: float = float(w_info.get("dmg", 34.0)) if v.is_player else 22.0
		var target: Node3D = _acquire_homing_target(v)
		_spawn_missile(pos, fwd * spd, spd, 3.8 if v.is_player else 2.35, dmg, 11.5, w_col, v, target, false)
		GameState.sfx_requested.emit(&"missile", 1.0 if v.is_player else 0.78)
	elif wtype == "mortar":
		v.sec_cd = 0.65
		var pos_m: Vector3 = xf.origin + xf.basis * Vector3(0.0, 4.2 if v.is_boss else 2.4, -7.0 if v.is_boss else -2.6)
		var spd_m: float = float(w_info.get("speed", 88.0)) if v.is_player else 66.0
		var dmg_m: float = float(w_info.get("dmg", 52.0)) if v.is_player else 28.0
		var vel_m: Vector3 = fwd * spd_m + Vector3(0.0, 26.0, 0.0)
		_spawn_mortar(pos_m, vel_m, dmg_m, 16.0, 2, w_col, v)
		GameState.sfx_requested.emit(&"mortar", 1.0 if v.is_player else 0.8)
	elif wtype == "mine":
		v.sec_cd = 0.55
		var pos_mn: Vector3 = xf.origin + xf.basis * Vector3(0.0, 1.4, 4.8)
		var dmg_mn: float = float(w_info.get("dmg", 58.0)) if v.is_player else 30.0
		_spawn_mine(pos_mn, dmg_mn, 18.0, w_col, v)
		GameState.sfx_requested.emit(&"mine", 1.0)


func fire_special(v: CombatVehicle) -> void:
	if v == null or not is_instance_valid(v) or not v.alive:
		return

	if v.is_player:
		if v.special_charge < 100.0:
			GameState.callout_requested.emit("ESPECIAL CARREGANDO!")
			GameState.sfx_requested.emit(&"empty", 1.0)
			return
		v.special_charge = 0.0
		GameState.hud_dirty.emit()

	var id: String = str(v.spec.get("id", "fox78"))
	var xf: Transform3D = v.global_transform
	var fwd: Vector3 = (-xf.basis.z).normalized()
	var right: Vector3 = xf.basis.x.normalized()
	var target: Node3D = _acquire_homing_target(v)

	match id:
		"fox78":
			# SALVA NOVA x4 — 4 plasma homing missiles
			for i in range(4):
				var spread: float = (float(i) - 1.5) * 0.22
				var dir: Vector3 = (fwd + right * spread + Vector3(0.0, 0.14, 0.0)).normalized()
				var spawn_p: Vector3 = xf.origin + xf.basis * Vector3((float(i) - 1.5) * 1.4, 2.5, -3.2)
				_spawn_missile(spawn_p, dir * 150.0, 155.0, 4.8, 38.0, 12.5, Color(0.28, 0.92, 1.0), v, target, false)
			if v.is_player:
				GameState.callout_requested.emit("SALVA NOVA x4!")

		"sweetwing":
			# BOMBAS PALHACO — 3 bouncing incendiary bombs
			for i in range(3):
				var spread_m: float = (float(i) - 1.0) * 0.28
				var vel_s: Vector3 = (fwd + right * spread_m).normalized() * 82.0 + Vector3(0.0, 30.0, 0.0)
				var spawn_s: Vector3 = xf.origin + xf.basis * Vector3((float(i) - 1.0) * 1.8, 2.8, -2.5)
				_spawn_mortar(spawn_s, vel_s, 64.0, 20.0, 3, Color(1.0, 0.22, 0.45), v)
			if v.is_player:
				GameState.callout_requested.emit("BOMBAS PALHACO!")

		"coyotev8":
			# CHUVA DE MORTEIRO — shockwave + 5 mortars
			GameState.ring_pulse_requested.emit(xf.origin + Vector3(0.0, 1.2, 0.0), 28.0, Color(1.0, 0.78, 0.2))
			deal_area_damage(xf.origin, 26.0, 44.0, v)
			for i in range(5):
				var spread_c: float = (float(i) - 2.0) * 0.24
				var vel_c: Vector3 = (fwd + right * spread_c).normalized() * (74.0 + float(i % 2) * 18.0) + Vector3(0.0, 34.0, 0.0)
				var spawn_c: Vector3 = xf.origin + Vector3(0.0, 3.0, 0.0) + right * ((float(i) - 2.0) * 1.2)
				_spawn_mortar(spawn_c, vel_c, 50.0, 16.5, 2, Color(1.0, 0.62, 0.14), v)
			if v.is_player:
				GameState.callout_requested.emit("ONDA DE CHOQUE + MORTEIROS!")

		"wolfzero":
			# MISSIL FANTASMA — 2 fast mesa-piercing spectral missiles
			for i in range(2):
				var side: float = -1.0 if i == 0 else 1.0
				var dir_w: Vector3 = (fwd + right * side * 0.18 + Vector3(0.0, 0.12, 0.0)).normalized()
				var spawn_w: Vector3 = xf.origin + xf.basis * Vector3(side * 2.2, 2.4, -3.5)
				_spawn_missile(spawn_w, dir_w * 185.0, 190.0, 5.6, 62.0, 14.0, Color(0.75, 0.25, 1.0), v, target, true)
			if v.is_player:
				GameState.callout_requested.emit("MISSEIS FANTASMA!")

		_:
			# Boss / fallback barrage
			for i in range(4):
				var spread_b: float = (float(i) - 1.5) * 0.26
				var dir_b: Vector3 = (fwd + right * spread_b).normalized()
				var spawn_b: Vector3 = xf.origin + xf.basis * Vector3((float(i) - 1.5) * 3.5, 3.6, -9.0)
				_spawn_missile(spawn_b, dir_b * 96.0, 98.0, 2.6, 22.0, 12.0, Color(1.0, 0.25, 0.16), v, target, false)
			for j in range(2):
				var side_b: float = -1.0 if j == 0 else 1.0
				_spawn_mortar(xf.origin + right * side_b * 5.0 + Vector3(0.0, 4.0, 0.0), fwd * 64.0 + right * side_b * 12.0 + Vector3(0.0, 28.0, 0.0), 28.0, 15.0, 2, Color(1.0, 0.55, 0.14), v)

	GameState.sfx_requested.emit(&"special", 1.0)
	if v.is_player:
		GameState.camera_shake_requested.emit(0.45)


func fire_nova_bomb(v: CombatVehicle) -> void:
	if v == null or not is_instance_valid(v) or not v.alive:
		return
	if v.is_player:
		if v.bombs <= 0:
			GameState.callout_requested.emit("SEM BOMBAS NOVA!")
			GameState.sfx_requested.emit(&"empty", 1.0)
			return
		v.bombs -= 1
		GameState.hud_dirty.emit()

	var pos: Vector3 = v.global_transform.origin
	GameState.ring_pulse_requested.emit(pos + Vector3(0.0, 1.5, 0.0), 60.0, Color(0.24, 0.94, 1.0))
	GameState.explosion_requested.emit(pos + Vector3(0.0, 2.0, 0.0), 36.0, Color(0.25, 0.95, 1.0), Color(0.95, 0.98, 1.0), true)
	GameState.sfx_requested.emit(&"nova_bomb", 1.0)
	GameState.camera_shake_requested.emit(0.95)
	GameState.damage_flash_requested.emit(Color(0.2, 0.92, 1.0), 0.34)
	GameState.callout_requested.emit("BOMBA NOVA!")

	clear_enemy_projectiles_in_radius(pos, 78.0)
	deal_area_damage(pos, 64.0, 95.0, v)


func clear_enemy_projectiles_in_radius(pos: Vector3, radius: float) -> int:
	var r_sq: float = radius * radius
	var cleared: int = 0
	for slot in _lasers:
		if bool(slot["active"]) and not bool(slot["owner_is_player"]):
			var sp: Vector3 = slot["pos"] as Vector3
			if sp.distance_squared_to(pos) <= r_sq:
				slot["active"] = false
				GameState.sparks_requested.emit(sp, Color(0.3, 0.95, 1.0), 2)
				cleared += 1
	for slot in _missiles:
		if bool(slot["active"]) and not bool(slot["owner_is_player"]):
			var sp_m: Vector3 = slot["pos"] as Vector3
			if sp_m.distance_squared_to(pos) <= r_sq:
				slot["active"] = false
				GameState.sparks_requested.emit(sp_m, Color(0.3, 0.95, 1.0), 4)
				cleared += 1
	for slot in _mortars:
		if bool(slot["active"]) and not bool(slot["owner_is_player"]):
			var sp_mt: Vector3 = slot["pos"] as Vector3
			if sp_mt.distance_squared_to(pos) <= r_sq:
				slot["active"] = false
				GameState.sparks_requested.emit(sp_mt, Color(0.3, 0.95, 1.0), 4)
				cleared += 1
	for slot in _mines:
		if bool(slot["active"]) and not bool(slot["owner_is_player"]):
			var sp_mn: Vector3 = slot["pos"] as Vector3
			if sp_mn.distance_squared_to(pos) <= r_sq:
				slot["active"] = false
				GameState.sparks_requested.emit(sp_mn, Color(0.3, 0.95, 1.0), 4)
				cleared += 1
	return cleared


func deal_area_damage(pos: Vector3, radius: float, max_dmg: float, p_owner: CombatVehicle) -> void:
	if radius <= 0.1 or max_dmg <= 0.0:
		return
	var owner_valid: bool = p_owner != null and is_instance_valid(p_owner)
	var owner_is_player: bool = owner_valid and p_owner.is_player

	# Damage player if hit by enemy or neutral silo chain explosion
	if GameState.player != null and is_instance_valid(GameState.player) and GameState.player is CombatVehicle:
		var pv: CombatVehicle = GameState.player as CombatVehicle
		if pv.alive and pv != p_owner and not owner_is_player:
			var dist_p: float = pv.global_transform.origin.distance_to(pos)
			if dist_p < radius:
				var falloff_p: float = clampf(1.0 - (dist_p / radius) * 0.72, 0.28, 1.0)
				var dmg_p: float = max_dmg * falloff_p * (0.45 if not owner_valid else 1.0)
				var dir_p: Vector3 = (pv.global_transform.origin - pos)
				dir_p = dir_p.normalized() if dir_p.length_squared() > 0.01 else Vector3.UP
				pv.take_damage(dmg_p, p_owner, (dir_p + Vector3(0.0, 0.55, 0.0)).normalized() * falloff_p * 30.0 * pv.mass)

	# Damage enemies if hit by player or neutral silo chain explosion
	if owner_is_player or not owner_valid:
		for e in GameState.enemies:
			if not is_instance_valid(e) or not (e is CombatVehicle):
				continue
			var ev: CombatVehicle = e as CombatVehicle
			if not ev.alive or ev == p_owner:
				continue
			var dist_e: float = ev.global_transform.origin.distance_to(pos)
			var eff_rad: float = radius + (9.0 if ev.is_boss else 0.0)
			if dist_e < eff_rad:
				var falloff_e: float = clampf(1.0 - (dist_e / eff_rad) * 0.72, 0.28, 1.0)
				var dir_e: Vector3 = (ev.global_transform.origin - pos)
				dir_e = dir_e.normalized() if dir_e.length_squared() > 0.01 else Vector3.UP
				ev.take_damage(max_dmg * falloff_e, p_owner, (dir_e + Vector3(0.0, 0.55, 0.0)).normalized() * falloff_e * 34.0 * ev.mass)

	# Chain-detonate Fuel Silos (LAYER_DESTRUCTIBLE) & Radar Watchtowers
	if _chain_depth < MAX_CHAIN_DEPTH:
		_chain_depth += 1
		_damage_destructibles_in_radius(GameState.tanks, "tank", pos, radius, max_dmg, p_owner)
		_damage_destructibles_in_radius(GameState.towers, "tower", pos, radius, max_dmg, p_owner)
		_chain_depth -= 1


func _damage_destructibles_in_radius(
	arr: Array[Dictionary],
	kind: String,
	pos: Vector3,
	radius: float,
	max_dmg: float,
	p_owner: CombatVehicle
) -> void:
	for i in range(arr.size()):
		var d: Dictionary = arr[i]
		if not bool(d.get("alive", true)):
			continue
		var body_raw: Variant = d.get("body", null)
		var d_pos: Vector3 = Vector3.ZERO
		if body_raw is Node3D and is_instance_valid(body_raw):
			d_pos = (body_raw as Node3D).global_transform.origin
		else:
			var pos_raw: Variant = d.get("pos", Vector3.ZERO)
			if pos_raw is Vector3:
				d_pos = pos_raw as Vector3
		var dist: float = d_pos.distance_to(pos)
		if dist < radius + 4.0:
			var falloff: float = clampf(1.0 - (dist / (radius + 4.0)) * 0.65, 0.35, 1.0)
			_apply_destructible_damage(kind, i, body_raw if body_raw is Node else null, max_dmg * falloff, p_owner)


func damage_destructible(body: Node, dmg: float, attacker: CombatVehicle) -> void:
	if body == null or not is_instance_valid(body) or dmg <= 0.0:
		return
	var kind: String = str(body.get_meta("destruct_kind", ""))
	var idx: int = int(body.get_meta("destruct_idx", -1))
	if kind.is_empty() or idx < 0:
		return
	_apply_destructible_damage(kind, idx, body, dmg, attacker)


func _apply_destructible_damage(kind: String, idx: int, body: Node, dmg: float, attacker: CombatVehicle) -> void:
	if kind == "tank":
		if idx < 0 or idx >= GameState.tanks.size():
			return
		var d: Dictionary = GameState.tanks[idx]
		if not bool(d.get("alive", true)):
			return
		var hp_val: float = float(d.get("hp", 45.0)) - dmg
		d["hp"] = hp_val
		var p: Vector3 = _extract_destruct_pos(d, body)
		GameState.sparks_requested.emit(p + Vector3(0.0, 2.5, 0.0), Color(1.0, 0.72, 0.2), 6)
		if hp_val <= 0.0:
			d["alive"] = false
			d["hp"] = 0.0
			_disable_destruct_collider(body)
			GameState.tank_destroyed.emit(idx, p)
			GameState.explosion_requested.emit(p + Vector3(0.0, 3.0, 0.0), 22.0, Color(1.0, 0.68, 0.14), Color(1.0, 0.18, 0.06), true)
			GameState.debris_requested.emit(p + Vector3(0.0, 3.5, 0.0), Vector3(0.0, 15.0, 0.0), Color(0.86, 0.34, 0.12), 10)
			GameState.crater_requested.emit(Vector3(p.x, 0.05, p.z), 9.0)
			GameState.sfx_requested.emit(&"explosion", 1.35)
			GameState.camera_shake_requested.emit(0.55)
			if attacker != null and is_instance_valid(attacker) and attacker.is_player:
				GameState.score += 250
				GameState.callout_requested.emit("SILO DETONADO! +250")
				GameState.hud_dirty.emit()
			if _chain_depth < MAX_CHAIN_DEPTH:
				_chain_depth += 1
				deal_area_damage(p + Vector3(0.0, 2.2, 0.0), 28.0, 74.0, attacker)
				_chain_depth -= 1

	elif kind == "tower":
		if idx < 0 or idx >= GameState.towers.size():
			return
		var tw: Dictionary = GameState.towers[idx]
		if not bool(tw.get("alive", true)):
			return
		var tw_hp: float = float(tw.get("hp", 65.0)) - dmg
		tw["hp"] = tw_hp
		var tp: Vector3 = _extract_destruct_pos(tw, body)
		GameState.sparks_requested.emit(tp + Vector3(0.0, 6.0, 0.0), Color(0.45, 0.9, 1.0), 8)
		if tw_hp <= 0.0:
			tw["alive"] = false
			tw["hp"] = 0.0
			_disable_destruct_collider(body)
			GameState.tower_destroyed.emit(idx, tp)
			GameState.explosion_requested.emit(tp + Vector3(0.0, 7.0, 0.0), 20.0, Color(0.45, 0.9, 1.0), Color(1.0, 0.45, 0.14), true)
			GameState.debris_requested.emit(tp + Vector3(0.0, 8.0, 0.0), Vector3(0.0, 12.0, 0.0), Color(0.55, 0.58, 0.62), 12)
			GameState.crater_requested.emit(Vector3(tp.x, 0.05, tp.z), 8.0)
			GameState.sfx_requested.emit(&"explosion", 1.25)
			GameState.camera_shake_requested.emit(0.45)
			if attacker != null and is_instance_valid(attacker) and attacker.is_player:
				GameState.score += 350
				GameState.callout_requested.emit("TORRE DESTRUIDA! +350")
				GameState.hud_dirty.emit()
			pickup_spawn_requested.emit(Vector3(tp.x, 2.2, tp.z), "")


func _extract_destruct_pos(d: Dictionary, body: Node) -> Vector3:
	if body != null and is_instance_valid(body) and body is Node3D:
		return (body as Node3D).global_transform.origin
	var raw_pos: Variant = d.get("pos", Vector3.ZERO)
	return raw_pos as Vector3 if raw_pos is Vector3 else Vector3.ZERO


func _disable_destruct_collider(body: Node) -> void:
	if body != null and is_instance_valid(body) and body is CollisionObject3D:
		var co: CollisionObject3D = body as CollisionObject3D
		co.set_deferred(&"collision_layer", 0)
		co.set_deferred(&"collision_mask", 0)


func _spawn_laser(pos: Vector3, vel: Vector3, dmg: float, col: Color, p_owner: CombatVehicle, scale_z: float) -> void:
	for i in range(MAX_LASERS):
		var s: Dictionary = _lasers[i]
		if not bool(s["active"]):
			s["active"] = true
			s["pos"] = pos
			s["vel"] = vel
			s["life"] = 1.65
			s["dmg"] = dmg
			s["color"] = col
			s["owner"] = p_owner
			s["owner_rid"] = p_owner.get_rid()
			s["owner_is_player"] = p_owner.is_player
			s["scale_z"] = scale_z
			return


func _spawn_missile(
	pos: Vector3, vel: Vector3, spd: float, turn_rate: float,
	dmg: float, radius: float, col: Color, p_owner: CombatVehicle,
	target: Node3D, ghost: bool
) -> void:
	for i in range(MAX_MISSILES):
		var s: Dictionary = _missiles[i]
		if not bool(s["active"]):
			s["active"] = true
			s["pos"] = pos
			s["vel"] = vel
			s["life"] = 4.6
			s["dmg"] = dmg
			s["radius"] = radius
			s["speed"] = spd
			s["turn_rate"] = turn_rate
			s["ghost"] = ghost
			s["color"] = col
			s["owner"] = p_owner
			s["owner_rid"] = p_owner.get_rid()
			s["owner_is_player"] = p_owner.is_player
			s["target"] = target
			s["smoke_t"] = 0.0
			return


func _spawn_mortar(pos: Vector3, vel: Vector3, dmg: float, radius: float, max_bounces: int, col: Color, p_owner: CombatVehicle) -> void:
	for i in range(MAX_MORTARS):
		var s: Dictionary = _mortars[i]
		if not bool(s["active"]):
			s["active"] = true
			s["pos"] = pos
			s["vel"] = vel
			s["life"] = 4.2
			s["dmg"] = dmg
			s["radius"] = radius
			s["bounces"] = 0
			s["max_bounces"] = max_bounces
			s["color"] = col
			s["owner"] = p_owner
			s["owner_rid"] = p_owner.get_rid()
			s["owner_is_player"] = p_owner.is_player
			s["smoke_t"] = 0.0
			return


func _spawn_mine(pos: Vector3, dmg: float, radius: float, col: Color, p_owner: CombatVehicle) -> void:
	for i in range(MAX_MINES):
		var s: Dictionary = _mines[i]
		if not bool(s["active"]):
			s["active"] = true
			s["pos"] = pos
			s["base_y"] = maxf(pos.y, 1.35)
			s["life"] = 18.0
			s["arm_t"] = 0.65
			s["dmg"] = dmg
			s["radius"] = radius
			s["color"] = col
			s["owner"] = p_owner
			s["owner_rid"] = p_owner.get_rid()
			s["owner_is_player"] = p_owner.is_player
			s["phase"] = _pulse_time * 3.0
			return


func _acquire_homing_target(v: CombatVehicle) -> Node3D:
	if v.is_player:
		if GameState.locked_enemy != null and is_instance_valid(GameState.locked_enemy):
			if GameState.locked_enemy is CombatVehicle and (GameState.locked_enemy as CombatVehicle).alive:
				return GameState.locked_enemy
		var best: Node3D = null
		var best_d: float = 290.0
		var vp: Vector3 = v.global_transform.origin
		for e in GameState.enemies:
			if not is_instance_valid(e) or not (e is CombatVehicle):
				continue
			var ev: CombatVehicle = e as CombatVehicle
			if not ev.alive:
				continue
			var d: float = vp.distance_to(ev.global_transform.origin)
			if d < best_d:
				best_d = d
				best = ev
		return best
	if GameState.player != null and is_instance_valid(GameState.player):
		return GameState.player
	return null


func _tick_lasers(space: PhysicsDirectSpaceState3D, step: float) -> void:
	var mm: MultiMesh = _mm_lasers.multimesh
	var vis_idx: int = 0
	for i in range(MAX_LASERS):
		var s: Dictionary = _lasers[i]
		if not bool(s["active"]):
			continue
		var life: float = float(s["life"]) - step
		if life <= 0.0:
			s["active"] = false
			continue
		s["life"] = life

		var p0: Vector3 = s["pos"] as Vector3
		var vel: Vector3 = s["vel"] as Vector3
		var p1: Vector3 = p0 + vel * step

		_exclude_rids.clear()
		var orid: RID = s["owner_rid"] as RID
		if orid.is_valid():
			_exclude_rids.append(orid)
		_ray_query.exclude = _exclude_rids
		_ray_query.collision_mask = _all_mask
		_ray_query.from = p0
		_ray_query.to = p1
		var hit: Dictionary = space.intersect_ray(_ray_query)

		if not hit.is_empty():
			var collider: Object = hit["collider"]
			var hp_pos: Vector3 = hit["position"] as Vector3
			var owner_is_p: bool = bool(s["owner_is_player"])
			var skip_ff: bool = false
			if collider is CombatVehicle:
				var cv: CombatVehicle = collider as CombatVehicle
				if cv.is_player == owner_is_p:
					skip_ff = true
			if not skip_ff:
				var attacker_node: CombatVehicle = _valid_vehicle(s["owner"])
				var col_l: Color = s["color"] as Color
				if collider is CombatVehicle:
					(collider as CombatVehicle).take_damage(float(s["dmg"]), attacker_node, vel.normalized() * 6.0 * (collider as CombatVehicle).mass)
				elif collider is Node and (collider as Node).has_meta("destruct_kind"):
					damage_destructible(collider as Node, float(s["dmg"]), attacker_node)
				GameState.sparks_requested.emit(hp_pos, col_l, 5)
				s["active"] = false
				continue

		s["pos"] = p1
		if absf(p1.x) > GameState.ARENA_HALF + 20.0 or absf(p1.z) > GameState.ARENA_HALF + 20.0:
			s["active"] = false
			continue

		var b: Basis = _safe_looking_at(vel)
		var sz: float = float(s["scale_z"])
		if sz != 1.0:
			b = b.scaled_local(Vector3(sz * 0.85, sz * 0.85, sz))
		mm.set_instance_transform(vis_idx, Transform3D(b, p1))
		mm.set_instance_color(vis_idx, s["color"] as Color)
		vis_idx += 1

	mm.visible_instance_count = vis_idx


func _tick_missiles(space: PhysicsDirectSpaceState3D, step: float) -> void:
	var mm: MultiMesh = _mm_missiles.multimesh
	var vis_idx: int = 0
	for i in range(MAX_MISSILES):
		var s: Dictionary = _missiles[i]
		if not bool(s["active"]):
			continue
		var life: float = float(s["life"]) - step
		if life <= 0.0:
			s["active"] = false
			continue
		s["life"] = life

		var p0: Vector3 = s["pos"] as Vector3
		var vel: Vector3 = s["vel"] as Vector3
		var spd: float = float(s["speed"])

		# Homing steering
		var target_node: CombatVehicle = _valid_vehicle(s["target"])
		if target_node != null and target_node.alive:
			var t_pos: Vector3 = target_node.global_transform.origin + Vector3(0.0, 1.8, 0.0)
			var to_t: Vector3 = t_pos - p0
			var dist: float = to_t.length()
			# Barrel roll breaks missile lock at close range!
			if target_node.barrel_roll_timer > 0.04 and dist < 42.0:
				s["target"] = null
			elif dist > 1.0:
				var cur_dir: Vector3 = vel.normalized() if vel.length_squared() > 0.01 else Vector3.FORWARD
				var desired_dir: Vector3 = to_t / dist
				var turn_rate: float = float(s["turn_rate"])
				var new_dir: Vector3 = cur_dir.lerp(desired_dir, minf(step * turn_rate, 1.0)).normalized()
				vel = new_dir * spd

		var p1: Vector3 = p0 + vel * step
		var ghost: bool = bool(s["ghost"])

		_exclude_rids.clear()
		var orid: RID = s["owner_rid"] as RID
		if orid.is_valid():
			_exclude_rids.append(orid)
		_ray_query.exclude = _exclude_rids
		_ray_query.collision_mask = _ghost_mask if ghost else _all_mask
		_ray_query.from = p0
		_ray_query.to = p1
		var hit: Dictionary = space.intersect_ray(_ray_query)

		if not hit.is_empty():
			var collider: Object = hit["collider"]
			var hp_pos: Vector3 = hit["position"] as Vector3
			var owner_is_p: bool = bool(s["owner_is_player"])
			var skip_ff: bool = (collider is CombatVehicle) and ((collider as CombatVehicle).is_player == owner_is_p)
			if not skip_ff:
				var attacker_node: CombatVehicle = _valid_vehicle(s["owner"])
				var m_col: Color = s["color"] as Color
				var rad: float = float(s["radius"])
				GameState.explosion_requested.emit(hp_pos, rad, m_col, Color(1.0, 0.72, 0.2), false)
				if hp_pos.y < 3.5:
					GameState.crater_requested.emit(Vector3(hp_pos.x, 0.05, hp_pos.z), rad * 0.42)
				GameState.sfx_requested.emit(&"explosion", 0.75)
				deal_area_damage(hp_pos, rad, float(s["dmg"]), attacker_node)
				s["active"] = false
				continue

		s["pos"] = p1
		s["vel"] = vel
		var smoke_t: float = float(s["smoke_t"]) - step
		if smoke_t <= 0.0:
			s["smoke_t"] = 0.045
			var sc: Color = Color(0.68, 0.35, 1.0, 0.75) if ghost else Color(0.95, 0.75, 0.55, 0.75)
			GameState.exhaust_requested.emit(p1 - vel.normalized() * 1.4, Vector3.ZERO, 0.72, sc, 0.32)

		var b: Basis = _safe_looking_at(vel) * _missile_rot_fix
		mm.set_instance_transform(vis_idx, Transform3D(b, p1))
		mm.set_instance_color(vis_idx, s["color"] as Color)
		vis_idx += 1

	mm.visible_instance_count = vis_idx


func _tick_mortars(space: PhysicsDirectSpaceState3D, step: float) -> void:
	var mm: MultiMesh = _mm_mortars.multimesh
	var vis_idx: int = 0
	for i in range(MAX_MORTARS):
		var s: Dictionary = _mortars[i]
		if not bool(s["active"]):
			continue
		var life: float = float(s["life"]) - step
		var p0: Vector3 = s["pos"] as Vector3
		var vel: Vector3 = s["vel"] as Vector3
		vel.y -= MORTAR_GRAVITY * step

		if life <= 0.0:
			_detonate_mortar(s, p0)
			continue
		s["life"] = life

		var p1: Vector3 = p0 + vel * step
		_exclude_rids.clear()
		var orid: RID = s["owner_rid"] as RID
		if orid.is_valid():
			_exclude_rids.append(orid)
		_ray_query.exclude = _exclude_rids
		_ray_query.collision_mask = _all_mask
		_ray_query.from = p0
		_ray_query.to = p1
		var hit: Dictionary = space.intersect_ray(_ray_query)

		if not hit.is_empty():
			var collider: Object = hit["collider"]
			var hp_pos: Vector3 = hit["position"] as Vector3
			var normal: Vector3 = (hit["normal"] as Vector3).normalized()
			var owner_is_p: bool = bool(s["owner_is_player"])
			if collider is CombatVehicle:
				if (collider as CombatVehicle).is_player != owner_is_p:
					_detonate_mortar(s, hp_pos)
					continue
			elif collider is Node and (collider as Node).has_meta("destruct_kind"):
				_detonate_mortar(s, hp_pos)
				continue
			else:
				var bounces: int = int(s["bounces"])
				if bounces < int(s["max_bounces"]):
					s["bounces"] = bounces + 1
					vel = vel.bounce(normal) * 0.62
					p1 = hp_pos + normal * 0.9
					GameState.sparks_requested.emit(hp_pos, s["color"] as Color, 6)
					GameState.sfx_requested.emit(&"bounce", 1.0)
				else:
					_detonate_mortar(s, hp_pos)
					continue

		s["pos"] = p1
		s["vel"] = vel
		var smoke_t: float = float(s["smoke_t"]) - step
		if smoke_t <= 0.0:
			s["smoke_t"] = 0.06
			GameState.exhaust_requested.emit(p1, Vector3(0.0, 2.0, 0.0), 0.9, Color(0.28, 0.24, 0.24, 0.72), 0.36)

		var b: Basis = Basis.IDENTITY.rotated(Vector3(1.0, 0.4, 0.2).normalized(), _pulse_time * 7.0 + float(i))
		mm.set_instance_transform(vis_idx, Transform3D(b, p1))
		mm.set_instance_color(vis_idx, s["color"] as Color)
		vis_idx += 1

	mm.visible_instance_count = vis_idx


func _detonate_mortar(s: Dictionary, pos: Vector3) -> void:
	s["active"] = false
	var rad: float = float(s["radius"])
	var col: Color = s["color"] as Color
	var attacker_node: CombatVehicle = _valid_vehicle(s["owner"])
	GameState.explosion_requested.emit(pos + Vector3(0.0, 0.8, 0.0), rad, col, Color(1.0, 0.25, 0.08), true)
	if pos.y < 4.0:
		GameState.crater_requested.emit(Vector3(pos.x, 0.05, pos.z), rad * 0.46)
	GameState.sfx_requested.emit(&"explosion", 0.95)
	deal_area_damage(pos, rad, float(s["dmg"]), attacker_node)


func _tick_mines(step: float) -> void:
	var mm: MultiMesh = _mm_mines.multimesh
	var vis_idx: int = 0
	for i in range(MAX_MINES):
		var s: Dictionary = _mines[i]
		if not bool(s["active"]):
			continue
		var life: float = float(s["life"]) - step
		if life <= 0.0:
			s["active"] = false
			continue
		s["life"] = life

		var arm_t: float = maxf(0.0, float(s["arm_t"]) - step)
		s["arm_t"] = arm_t
		var pos: Vector3 = s["pos"] as Vector3
		var phase: float = float(s["phase"])
		pos.y = float(s["base_y"]) + sin(_pulse_time * 3.5 + phase) * 0.45
		s["pos"] = pos

		var triggered: bool = false
		if arm_t <= 0.0:
			var owner_is_p: bool = bool(s["owner_is_player"])
			if owner_is_p:
				for e in GameState.enemies:
					if not is_instance_valid(e) or not (e is CombatVehicle):
						continue
					var ev: CombatVehicle = e as CombatVehicle
					if ev.alive and ev.global_transform.origin.distance_to(pos) < (14.5 if ev.is_boss else 9.8):
						triggered = true
						break
			elif GameState.player != null and is_instance_valid(GameState.player) and GameState.player is CombatVehicle:
				var pv: CombatVehicle = GameState.player as CombatVehicle
				if pv.alive and pv.global_transform.origin.distance_to(pos) < 9.5:
					triggered = true

		if triggered:
			s["active"] = false
			var rad: float = float(s["radius"])
			var attacker_node: CombatVehicle = _valid_vehicle(s["owner"])
			GameState.explosion_requested.emit(pos, rad, s["color"] as Color, Color(1.0, 0.85, 0.25), true)
			GameState.ring_pulse_requested.emit(pos, rad * 1.15, s["color"] as Color)
			GameState.sfx_requested.emit(&"explosion", 1.1)
			deal_area_damage(pos, rad, float(s["dmg"]), attacker_node)
			continue

		var pulse: float = 1.0 + sin(_pulse_time * (10.0 if arm_t <= 0.0 else 4.0) + phase) * 0.22
		var b: Basis = Basis.IDENTITY.scaled(Vector3(pulse, 1.0, pulse))
		mm.set_instance_transform(vis_idx, Transform3D(b, pos))
		mm.set_instance_color(vis_idx, s["color"] as Color)
		vis_idx += 1

	mm.visible_instance_count = vis_idx


func _safe_looking_at(vel: Vector3) -> Basis:
	if vel.length_squared() < 0.0001:
		return Basis.IDENTITY
	var dir: Vector3 = vel.normalized()
	var up_ref: Vector3 = Vector3.RIGHT if absf(dir.y) > 0.96 else Vector3.UP
	return Basis.looking_at(dir, up_ref)


func _valid_vehicle(ref: Variant) -> CombatVehicle:
	if ref != null and is_instance_valid(ref) and ref is CombatVehicle:
		return ref as CombatVehicle
	return null
