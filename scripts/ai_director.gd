class_name AIDirector
extends Node3D

# =============================================================================
# STAR METAL V8 — AI DIRECTOR, WAVE SPAWNER, LOCK-ON, RINGS & PICKUPS
# Coordinates CombatVehicle instances and WeaponsSystem without circular refs
# =============================================================================

signal pickup_spawned(index: int, pos: Vector3, p_type: String)

const PICKUP_TYPES: Array[String] = ["repair", "ammo", "boost", "bomb", "overdrive"]
const WAVE_FIRE_GRACE: float = 1.3
const BOSS_WAVE_INTERVAL: int = 3

var weapons: WeaponsSystem = null
var vehicles_parent: Node3D = null
var rig_builder: Callable = Callable()

var _ai_states: Dictionary = {} # instance_id -> Dictionary
var _ray_query: PhysicsRayQueryParameters3D = null
var _exclude_rids: Array[RID] = []
var _next_wave_timer: float = 0.0
var _missile_alert_cd: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.collision_mask = GameState.LAYER_WORLD | GameState.LAYER_DESTRUCTIBLE
	_ray_query.collide_with_areas = false
	_ray_query.collide_with_bodies = true


func setup(p_weapons: WeaponsSystem, p_vehicles_parent: Node3D, p_rig_builder: Callable) -> void:
	weapons = p_weapons
	vehicles_parent = p_vehicles_parent
	rig_builder = p_rig_builder
	if weapons != null and is_instance_valid(weapons):
		if not weapons.pickup_spawn_requested.is_connected(spawn_pickup):
			weapons.pickup_spawn_requested.connect(spawn_pickup)


func start_new_match() -> void:
	clear_vehicles()
	if weapons != null and is_instance_valid(weapons):
		weapons.reset()
	GameState.reset_match_state()
	GameState.screen = "playing"
	_next_wave_timer = 0.0
	_missile_alert_cd = 0.0

	_reset_or_seed_pickups()

	# Spawn player at (0, 1.8, 145) facing -Z
	var idx: int = clampi(GameState.selected_roster_idx, 0, GameState.ROSTER.size() - 1)
	var p_spec: Dictionary = GameState.ROSTER[idx]
	var pv: CombatVehicle = _spawn_vehicle(p_spec, true, false, Vector3(0.0, 1.8, 145.0), 0.0)
	pv.invuln_timer = 1.2
	GameState.player = pv

	start_wave(1)
	GameState.game_started.emit()
	GameState.hud_dirty.emit()


func start_wave(wave_num: int) -> void:
	_clear_enemies()
	GameState.wave = wave_num
	GameState.wave_elapsed = 0.0
	GameState.boss_phase2_announced = false
	_next_wave_timer = 0.0

	var is_boss_wave: bool = (wave_num % BOSS_WAVE_INTERVAL == 0)
	var player_idx: int = clampi(GameState.selected_roster_idx, 0, GameState.ROSTER.size() - 1)
	var rival_specs: Array[Dictionary] = []
	for i in range(GameState.ROSTER.size()):
		if i != player_idx:
			rival_specs.append(GameState.ROSTER[i])

	var endless_scale: float = 1.0 + maxf(0.0, float(wave_num - BOSS_WAVE_INTERVAL) * 0.12)

	if wave_num == 1:
		# Wave 1: 3 ground V8 combat cars
		var spawns_w1: Array[Vector3] = [
			Vector3(-48.0, 2.0, -92.0),
			Vector3(0.0, 2.0, -122.0),
			Vector3(48.0, 2.0, -92.0)
		]
		for i in range(3):
			var spec: Dictionary = rival_specs[i % rival_specs.size()].duplicate(true)
			spec["max_hp"] = float(spec.get("max_hp", 120.0)) * 0.72
			var ev: CombatVehicle = _spawn_vehicle(spec, false, false, spawns_w1[i], PI)
			_register_ai_state(ev, false, 7.5)

	elif is_boss_wave:
		# Wave 3 (and every 3rd wave in Endless): Dark Minion Carrier Boss + 2 escorts
		var boss_spec: Dictionary = GameState.BOSS_SPEC.duplicate(true)
		var boss_hp: float = 540.0 * (1.0 if wave_num == 3 else endless_scale)
		boss_spec["max_hp"] = boss_hp
		var boss: CombatVehicle = _spawn_vehicle(boss_spec, false, true, Vector3(0.0, 32.0, -142.0), PI)
		boss.in_flight = true
		boss.morph_t = 1.0
		boss.gravity_scale = 0.0
		_register_ai_state(boss, true, 999.0)

		var escort_positions: Array[Vector3] = [
			Vector3(-48.0, 26.0, -112.0),
			Vector3(48.0, 2.0, -112.0)
		]
		for i in range(2):
			var espec: Dictionary = rival_specs[i % rival_specs.size()].duplicate(true)
			espec["max_hp"] = float(espec.get("max_hp", 120.0)) * 0.85 * endless_scale
			var e_air: bool = (i == 0)
			var escort: CombatVehicle = _spawn_vehicle(espec, false, false, escort_positions[i], PI)
			if e_air:
				escort.in_flight = true
				escort.morph_t = 1.0
				escort.gravity_scale = 0.0
			_register_ai_state(escort, e_air, _rng.randf_range(6.0, 11.0))

		GameState.comms_requested.emit(
			"CALYPSO-ZERO",
			"A arena sera seu tumulo, piloto! Reatores prontos!",
			true,
			"boss"
		)

	else:
		# Wave 2 (and endless non-boss waves): mixed morphing cars/Arwings
		var count: int = 4 if wave_num == 2 else clampi(3 + int(floor(float(wave_num) * 0.5)), 4, 6)
		for i in range(count):
			var angle: float = lerpf(-0.95, 0.95, float(i) / maxf(float(count - 1), 1.0))
			var dist: float = 115.0 + float(i % 2) * 28.0
			var start_air: bool = (i % 2 == 1)
			var spawn_pos: Vector3 = Vector3(sin(angle) * dist, 28.0 if start_air else 2.0, -cos(angle) * dist)
			var mspec: Dictionary = rival_specs[i % rival_specs.size()].duplicate(true)
			mspec["max_hp"] = float(mspec.get("max_hp", 120.0)) * 0.84 * endless_scale
			var mev: CombatVehicle = _spawn_vehicle(mspec, false, false, spawn_pos, PI)
			if start_air:
				mev.in_flight = true
				mev.morph_t = 1.0
				mev.gravity_scale = 0.0
			_register_ai_state(mev, start_air, _rng.randf_range(5.5, 11.5))

	GameState.wave_started.emit(wave_num, is_boss_wave)
	if is_boss_wave:
		GameState.callout_requested.emit("ONDA %d — CHEFE!" % wave_num)
	else:
		GameState.callout_requested.emit("ONDA %d" % wave_num)
	GameState.hud_dirty.emit()


func tick_ai(dt: float) -> void:
	if dt <= 0.0 or GameState.screen != "playing":
		return
	var step: float = minf(dt, 0.05)

	GameState.wave_elapsed += step
	_missile_alert_cd = maxf(0.0, _missile_alert_cd - step)

	# Combo decay
	if GameState.combo > 0:
		GameState.combo_timer -= step
		if GameState.combo_timer <= 0.0:
			GameState.combo = 0
			GameState.combo_timer = 0.0
			GameState.hud_dirty.emit()

	_cleanup_dead_enemies()
	_update_lock_on()

	var can_fire: bool = (GameState.wave_elapsed >= WAVE_FIRE_GRACE)
	var player: CombatVehicle = null
	if GameState.player != null and is_instance_valid(GameState.player) and GameState.player is CombatVehicle:
		player = GameState.player as CombatVehicle

	for e in GameState.enemies:
		if not is_instance_valid(e) or not (e is CombatVehicle):
			continue
		var ev: CombatVehicle = e as CombatVehicle
		if not ev.alive:
			continue
		_tick_enemy(ev, player, can_fire, step)

	_tick_rings(player, step)
	_tick_pickups(player, step)

	# Wave progression
	if GameState.enemies.is_empty() and GameState.wave_elapsed > 1.5 and player != null and player.alive:
		if _next_wave_timer <= 0.0:
			if GameState.mode == "tournament" and GameState.wave >= BOSS_WAVE_INTERVAL:
				GameState.screen = "victory"
				GameState.callout_requested.emit("TORNEIO VENCIDO!")
				GameState.game_ended.emit(true)
				GameState.hud_dirty.emit()
				return
			_next_wave_timer = 2.0
			GameState.callout_requested.emit("ONDA CONCLUIDA!")
		else:
			_next_wave_timer -= step
			if _next_wave_timer <= 0.0:
				start_wave(GameState.wave + 1)


func _clear_enemies() -> void:
	for e in GameState.enemies:
		if is_instance_valid(e):
			e.queue_free()
	GameState.enemies.clear()
	_ai_states.clear()
	GameState.locked_enemy = null
	GameState.prev_locked_enemy = null


func clear_vehicles() -> void:
	_clear_enemies()

	if GameState.player != null and is_instance_valid(GameState.player):
		GameState.player.queue_free()
	GameState.player = null

	# Remove dynamic pickups spawned during prior match
	for i in range(GameState.pickups.size() - 1, -1, -1):
		if bool(GameState.pickups[i].get("dynamic", false)):
			var raw_node: Variant = GameState.pickups[i].get("node", null)
			if raw_node is Node and is_instance_valid(raw_node):
				(raw_node as Node).queue_free()
			GameState.pickups.remove_at(i)


func spawn_pickup(pos: Vector3, p_type: String = "") -> void:
	var chosen: String = p_type
	if chosen.is_empty():
		chosen = PICKUP_TYPES[_rng.randi_range(0, PICKUP_TYPES.size() - 1)]
	var entry: Dictionary = {
		"pos": pos,
		"type": chosen,
		"active": true,
		"respawn": 0.0,
		"dynamic": true,
		"phase": _rng.randf() * TAU
	}
	var idx: int = GameState.pickups.size()
	GameState.pickups.append(entry)
	pickup_spawned.emit(idx, pos, chosen)


func _spawn_vehicle(spec: Dictionary, is_player: bool, is_boss: bool, pos: Vector3, yaw: float) -> CombatVehicle:
	var v: CombatVehicle = CombatVehicle.new()
	v.name = "PlayerVehicle" if is_player else ("BossCarrier" if is_boss else ("Enemy_%s" % str(spec.get("id", "car"))))
	var parent_node: Node = vehicles_parent if (vehicles_parent != null and is_instance_valid(vehicles_parent)) else self
	parent_node.add_child(v)
	v.global_position = pos
	v.rotation = Vector3(0.0, yaw, 0.0)
	v.setup(spec, is_player, is_boss)

	if rig_builder.is_valid():
		var rig_result: Variant = rig_builder.call(spec, is_boss)
		if rig_result is Node3D:
			v.attach_visual_rig(rig_result as Node3D)

	if not is_player:
		GameState.enemies.append(v)
	return v


func _register_ai_state(v: CombatVehicle, start_air: bool, morph_delay: float) -> void:
	_ai_states[v.get_instance_id()] = {
		"strafe_sign": -1.0 if _rng.randf() < 0.5 else 1.0,
		"strafe_cd": _rng.randf_range(2.5, 5.5),
		"morph_cd": morph_delay,
		"missile_cd": _rng.randf_range(3.2, 5.8) if v.is_boss else _rng.randf_range(5.5, 9.5),
		"mortar_cd": _rng.randf_range(4.2, 6.4),
		"roll_cd": _rng.randf_range(3.0, 6.5),
		"pref_alt": 32.0 if v.is_boss else (24.0 + _rng.randf_range(0.0, 14.0)),
		"pref_range": 78.0 if v.is_boss else (42.0 if not start_air else 62.0)
	}


func _cleanup_dead_enemies() -> void:
	for i in range(GameState.enemies.size() - 1, -1, -1):
		var e: Variant = GameState.enemies[i]
		if not is_instance_valid(e):
			GameState.enemies.remove_at(i)
		elif e is CombatVehicle and not (e as CombatVehicle).alive:
			var ev: CombatVehicle = e as CombatVehicle
			_ai_states.erase(ev.get_instance_id())
			ev.queue_free()
			GameState.enemies.remove_at(i)


func _update_lock_on() -> void:
	GameState.prev_locked_enemy = GameState.locked_enemy
	var player: CombatVehicle = null
	if GameState.player != null and is_instance_valid(GameState.player) and GameState.player is CombatVehicle:
		player = GameState.player as CombatVehicle

	if player == null or not player.alive or GameState.enemies.is_empty():
		GameState.locked_enemy = null
		return

	var p_pos: Vector3 = player.global_transform.origin
	var p_fwd: Vector3 = (-player.global_transform.basis.z).normalized()
	var best: Node3D = null
	var best_score: float = -INF

	for e in GameState.enemies:
		if not is_instance_valid(e) or not (e is CombatVehicle):
			continue
		var ev: CombatVehicle = e as CombatVehicle
		if not ev.alive:
			continue
		var to_e: Vector3 = ev.global_transform.origin - p_pos
		var dist: float = to_e.length()
		if dist > 320.0 or dist < 1.0:
			continue
		var dot_f: float = p_fwd.dot(to_e / dist)
		if dot_f < 0.25:
			continue
		var score: float = dot_f * 140.0 - dist * 0.28
		if ev == GameState.prev_locked_enemy:
			score += 22.0 # hysteresis prevents reticle flicker
		if ev.is_boss:
			score += 10.0
		if score > best_score:
			best_score = score
			best = ev

	GameState.locked_enemy = best
	if best != null and best != GameState.prev_locked_enemy:
		GameState.sfx_requested.emit(&"lock_on", 0.0)
		GameState.hud_dirty.emit()


func _tick_enemy(ev: CombatVehicle, player: CombatVehicle, can_fire: bool, step: float) -> void:
	var id: int = ev.get_instance_id()
	if not _ai_states.has(id):
		_register_ai_state(ev, ev.in_flight, 8.0)
	var st: Dictionary = _ai_states[id] as Dictionary

	# Boss Phase 2 transition under 50% HP
	var phase2: bool = false
	if ev.is_boss:
		phase2 = (ev.hp <= ev.max_hp * 0.5)
		if phase2 and not GameState.boss_phase2_announced:
			GameState.boss_phase2_announced = true
			GameState.comms_requested.emit(
				"CALYPSO-ZERO",
				"Fase 2! Reatores no maximo! Chuva infernal!",
				true,
				"boss"
			)
			GameState.callout_requested.emit("BOSS FASE 2 — FURIA!")
			GameState.sfx_requested.emit(&"alarm", 1.0)
			GameState.ring_pulse_requested.emit(ev.global_transform.origin, 44.0, Color(1.0, 0.22, 0.14))

	if player == null or not player.alive:
		ev.apply_control_input({"throttle": 0.4, "turn": 0.35, "climb": 0.0, "boost": false, "fire": false, "alt_fire": false}, step)
		return

	var e_pos: Vector3 = ev.global_transform.origin
	var p_pos: Vector3 = player.global_transform.origin
	var to_p: Vector3 = p_pos - e_pos
	var flat_dist: float = Vector2(to_p.x, to_p.z).length()

	st["strafe_cd"] = float(st["strafe_cd"]) - step
	if float(st["strafe_cd"]) <= 0.0:
		st["strafe_cd"] = _rng.randf_range(2.6, 5.8)
		st["strafe_sign"] = -float(st["strafe_sign"])

	# Dynamic Wave 2+ Car <-> Jet morphing
	if GameState.wave >= 2 and not ev.is_boss:
		st["morph_cd"] = float(st["morph_cd"]) - step
		if float(st["morph_cd"]) <= 0.0:
			var want_air: bool = player.in_flight or (ev.hp < ev.max_hp * 0.45 and _rng.randf() < 0.7) or _rng.randf() < 0.45
			if want_air != ev.in_flight:
				ev.toggle_flight()
			st["morph_cd"] = _rng.randf_range(7.0, 14.0)

	# Local steering angle to player (-Z fwd, +X right)
	var local_to_p: Vector3 = ev.global_transform.basis.inverse() * to_p
	var angle: float = atan2(local_to_p.x, -local_to_p.z)
	var pref_range: float = float(st["pref_range"])
	var strafe_sign: float = float(st["strafe_sign"])

	var desired_turn: float = clampf(angle * 1.45, -1.0, 1.0)
	if flat_dist < pref_range:
		# Orbit/strafe instead of piling directly onto the player
		desired_turn = clampf(desired_turn * 0.55 + strafe_sign * 0.72, -1.0, 1.0)

	# Raycast whisker obstacle avoidance
	var avoid_turn: float = 0.0
	var need_climb: bool = false
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var fwd: Vector3 = (-ev.global_transform.basis.z).normalized()
	var right: Vector3 = ev.global_transform.basis.x.normalized()
	var origin_w: Vector3 = e_pos + Vector3(0.0, 2.5 if ev.is_boss else 1.5, 0.0)

	_exclude_rids.clear()
	_exclude_rids.append(ev.get_rid())
	_ray_query.exclude = _exclude_rids

	_ray_query.from = origin_w
	_ray_query.to = origin_w + fwd * (36.0 if ev.is_boss else 24.0)
	var hit_c: Dictionary = space.intersect_ray(_ray_query)

	_ray_query.to = origin_w + (fwd * 0.84 - right * 0.54).normalized() * 19.0
	var hit_l: Dictionary = space.intersect_ray(_ray_query)

	_ray_query.to = origin_w + (fwd * 0.84 + right * 0.54).normalized() * 19.0
	var hit_r: Dictionary = space.intersect_ray(_ray_query)

	if not hit_c.is_empty():
		avoid_turn += strafe_sign * 1.25
		if ev.in_flight:
			need_climb = true
	if not hit_l.is_empty():
		avoid_turn += 1.05
	if not hit_r.is_empty():
		avoid_turn -= 1.05

	var final_turn: float = clampf(desired_turn + avoid_turn, -1.0, 1.0)
	var throttle: float = 0.88 if flat_dist > pref_range else 0.68
	var climb: float = 0.0
	if ev.in_flight:
		var target_alt: float = float(st["pref_alt"]) if ev.is_boss else clampf(p_pos.y + (8.0 if player.in_flight else 18.0), 16.0, 56.0)
		climb = clampf((target_alt - e_pos.y) * 0.08, -1.0, 1.0)
		if need_climb:
			climb = 1.0

	var want_boost: bool = (flat_dist > 145.0 and absf(angle) < 0.45 and ev.boost > 35.0)
	if phase2 and flat_dist > 90.0 and ev.boost > 25.0:
		want_boost = true

	ev.apply_control_input({
		"throttle": throttle,
		"turn": final_turn,
		"climb": climb,
		"boost": want_boost,
		"fire": false,
		"alt_fire": false
	}, step)

	# Evade barrel roll on Wave 2+ when targeted closely
	if GameState.wave >= 2 and not ev.is_boss and GameState.locked_enemy == ev:
		st["roll_cd"] = float(st["roll_cd"]) - step
		if float(st["roll_cd"]) <= 0.0 and flat_dist < 110.0:
			st["roll_cd"] = _rng.randf_range(4.5, 8.5)
			if _rng.randf() < 0.55:
				ev.trigger_barrel_roll(strafe_sign)

	# Fair firing with wave grace window
	if not can_fire or weapons == null or not is_instance_valid(weapons):
		return

	var max_laser_dist: float = 235.0 if ev.is_boss else 175.0
	if absf(angle) < (0.45 if ev.is_boss else 0.34) and flat_dist < max_laser_dist:
		if phase2:
			ev.fire_cd = minf(ev.fire_cd, 0.16)
		weapons.fire_primary(ev)

	# Missiles & Mortars
	st["missile_cd"] = float(st["missile_cd"]) - step
	if float(st["missile_cd"]) <= 0.0 and flat_dist > 36.0 and flat_dist < 225.0:
		if ev.is_boss:
			st["missile_cd"] = 2.05 if phase2 else 3.85
			ev.sec_cd = 0.0
			weapons.fire_secondary(ev, "homing")
			_emit_missile_alert()
			if phase2:
				ev.sec_cd = 0.0
				weapons.fire_secondary(ev, "mortar")
		else:
			st["missile_cd"] = _rng.randf_range(6.2, 10.2)
			if absf(angle) < 0.55:
				ev.sec_cd = 0.0
				weapons.fire_secondary(ev, "homing")
				_emit_missile_alert()

	if ev.is_boss:
		st["mortar_cd"] = float(st["mortar_cd"]) - step
		if float(st["mortar_cd"]) <= 0.0 and flat_dist < 195.0:
			st["mortar_cd"] = 2.65 if phase2 else 4.8
			ev.sec_cd = 0.0
			weapons.fire_secondary(ev, "mortar")


func _emit_missile_alert() -> void:
	if _missile_alert_cd <= 0.0:
		_missile_alert_cd = 2.8
		GameState.callout_requested.emit("ALERTA: MISSIL!")
		GameState.sfx_requested.emit(&"warning", 1.0)


func _tick_rings(player: CombatVehicle, step: float) -> void:
	for i in range(GameState.rings.size()):
		var r: Dictionary = GameState.rings[i]
		var cd: float = float(r.get("cd", 0.0))
		if cd > 0.0:
			r["cd"] = maxf(0.0, cd - step)
			continue
		if player == null or not player.alive:
			continue
		var raw_pos: Variant = r.get("pos", Vector3.ZERO)
		if not (raw_pos is Vector3):
			continue
		var r_pos: Vector3 = raw_pos as Vector3
		var radius: float = float(r.get("radius", 9.5))
		if player.global_transform.origin.distance_to(r_pos) <= radius:
			r["cd"] = 3.5
			player.hp = minf(player.max_hp, player.hp + 18.0)
			player.boost = minf(100.0, player.boost + 45.0)
			player.special_charge = minf(100.0, player.special_charge + 15.0)
			var fwd: Vector3 = (-player.global_transform.basis.z).normalized()
			player.linear_velocity += fwd * 22.0
			GameState.score += 150
			GameState.ring_pulse_requested.emit(r_pos, radius * 1.45, Color(0.2, 1.0, 0.72))
			GameState.sfx_requested.emit(&"ring_boost", 1.0)
			GameState.callout_requested.emit("ANEL BOOST! +HP")
			GameState.hud_dirty.emit()


func _tick_pickups(player: CombatVehicle, step: float) -> void:
	for i in range(GameState.pickups.size() - 1, -1, -1):
		var pk: Dictionary = GameState.pickups[i]
		var is_active: bool = bool(pk.get("active", true))
		var node_raw: Variant = pk.get("node", null)
		var pk_node: Node3D = node_raw as Node3D if (node_raw is Node3D and is_instance_valid(node_raw)) else null

		if not is_active:
			var resp: float = float(pk.get("respawn", 0.0)) - step
			pk["respawn"] = resp
			if resp <= 0.0:
				pk["active"] = true
				if pk_node != null:
					pk_node.visible = true
			continue

		if player == null or not player.alive:
			continue

		var raw_pos: Variant = pk.get("pos", Vector3.ZERO)
		if not (raw_pos is Vector3):
			continue
		var pk_pos: Vector3 = raw_pos as Vector3
		var diff: Vector3 = player.global_transform.origin - pk_pos
		if Vector2(diff.x, diff.z).length() <= 7.8 and absf(diff.y) <= 8.5:
			var ptype: String = str(pk.get("type", "repair"))
			_apply_pickup_effect(player, ptype, pk_pos)
			if bool(pk.get("dynamic", false)):
				if pk_node != null:
					pk_node.queue_free()
				GameState.pickups.remove_at(i)
			else:
				pk["active"] = false
				pk["respawn"] = 18.0
				if pk_node != null:
					pk_node.visible = false


func _apply_pickup_effect(player: CombatVehicle, ptype: String, pos: Vector3) -> void:
	var col: Color = Color(0.25, 1.0, 0.55)
	match ptype:
		"repair":
			player.hp = minf(player.max_hp, player.hp + 45.0)
			GameState.callout_requested.emit("REPARO +45 HP")
			col = Color(0.25, 1.0, 0.45)
		"ammo":
			player.ammo["homing"] = int(player.ammo.get("homing", 0)) + 4
			player.ammo["mortar"] = int(player.ammo.get("mortar", 0)) + 2
			player.ammo["mine"] = int(player.ammo.get("mine", 0)) + 2
			GameState.callout_requested.emit("MUNICAO RECARREGADA!")
			col = Color(1.0, 0.72, 0.2)
		"boost":
			player.boost = 100.0
			player.special_charge = minf(100.0, player.special_charge + 35.0)
			GameState.callout_requested.emit("TURBO CHEIO!")
			col = Color(0.25, 0.9, 1.0)
		"bomb":
			player.bombs = mini(5, player.bombs + 1)
			GameState.callout_requested.emit("BOMBA NOVA +1!")
			col = Color(0.6, 0.95, 1.0)
		"overdrive":
			player.overdrive_timer = 7.0
			GameState.callout_requested.emit("OVERDRIVE 7s!")
			col = Color(1.0, 0.88, 0.22)
		_:
			player.hp = minf(player.max_hp, player.hp + 30.0)
			GameState.callout_requested.emit("ITEM COLETADO!")

	GameState.ring_pulse_requested.emit(pos, 7.5, col)
	GameState.sfx_requested.emit(&"pickup", 1.0)
	GameState.hud_dirty.emit()


func _reset_or_seed_pickups() -> void:
	if not GameState.pickups.is_empty():
		for i in range(GameState.pickups.size()):
			GameState.pickups[i]["active"] = true
			GameState.pickups[i]["respawn"] = 0.0
			var raw_n: Variant = GameState.pickups[i].get("node", null)
			if raw_n is Node3D and is_instance_valid(raw_n):
				(raw_n as Node3D).visible = true
		return

	var default_layout: Array[Dictionary] = [
		{"pos": Vector3(-85.0, 2.0, 0.0), "type": "repair"},
		{"pos": Vector3(85.0, 2.0, 0.0), "type": "ammo"},
		{"pos": Vector3(0.0, 2.0, 0.0), "type": "overdrive"},
		{"pos": Vector3(0.0, 2.0, -85.0), "type": "bomb"},
		{"pos": Vector3(0.0, 2.0, 85.0), "type": "boost"},
		{"pos": Vector3(-125.0, 2.0, 120.0), "type": "ammo"},
		{"pos": Vector3(125.0, 2.0, 120.0), "type": "repair"},
		{"pos": Vector3(-125.0, 2.0, -120.0), "type": "boost"},
		{"pos": Vector3(125.0, 2.0, -120.0), "type": "repair"}
	]
	for item in default_layout:
		var entry: Dictionary = {
			"pos": item["pos"],
			"type": item["type"],
			"active": true,
			"respawn": 0.0,
			"dynamic": false,
			"phase": _rng.randf() * TAU
		}
		GameState.pickups.append(entry)
