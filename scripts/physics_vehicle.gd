class_name CombatVehicle
extends RigidBody3D

# =============================================================================
# STAR METAL V8 — JOLT PHYSICS COMBAT VEHICLE (CAR V8 <-> ARWING JET)
# Native Godot 3D right-handed coordinates (-Z forward, +X right, +Y up)
# =============================================================================

const WHEEL_OFFSETS_LOCAL: Array[Vector3] = [
	Vector3(-1.75, 0.9, -2.1), # FL
	Vector3(1.75, 0.9, -2.1),  # FR
	Vector3(-1.85, 0.9, 2.1),  # RL
	Vector3(1.85, 0.9, 2.1),   # RR
]
const WHEEL_REST_LENGTH: float = 1.15
const CAR_GRAVITY_SCALE: float = 1.6
const CAR_BOX_SIZE: Vector3 = Vector3(4.4, 2.0, 7.6)
const CAR_BOX_OFFSET: Vector3 = Vector3(0.0, 1.25, 0.0)
const BOSS_BOX_SIZE: Vector3 = Vector3(22.0, 9.0, 24.0)
const BOSS_BOX_OFFSET: Vector3 = Vector3(0.0, 4.5, 0.0)

const FLIGHT_MIN_ALT: float = 6.5
const FLIGHT_MAX_ALT: float = 92.0
const FLIGHT_CRUISE_ALT: float = 28.0
const ARENA_MARGIN: float = 12.0

# Public combat & visual state (read by VehicleMeshes, AudioSynth, HUD, Weapons, AI)
var spec: Dictionary = {}
var is_player: bool = false
var is_boss: bool = false
var alive: bool = true

var hp: float = 125.0
var max_hp: float = 125.0
var boost: float = 100.0
var special_charge: float = 100.0
var overdrive_timer: float = 0.0

var secondary_type: String = "homing"
var ammo: Dictionary = {"homing": 8, "mortar": 4, "mine": 4}
var bombs: int = 2

var in_flight: bool = false
var morph_t: float = 0.0
var boosting: bool = false
var hit_flash: float = 0.0
var invuln_timer: float = 0.0

var barrel_roll_timer: float = 0.0
var barrel_roll_dur: float = 0.48
var barrel_roll_dir: float = 1.0
var barrel_roll_cd: float = 0.0

var somersault_timer: float = 0.0
var somersault_dur: float = 0.65
var somersault_cd: float = 0.0
var somersault_start_yaw: float = 0.0

var fire_cd: float = 0.0
var sec_cd: float = 0.0
var steer_input: float = 0.0
var throttle_input: float = 0.0
var visual_bank: float = 0.0
var visual_pitch: float = 0.0
var turret_yaw: float = 0.0

var wheel_compressions: Array[float] = [0.0, 0.0, 0.0, 0.0]
var wheel_spin: float = 0.0
var grounded_wheels: int = 0
var speed_fwd: float = 0.0
var air_time: float = 0.0

var visual_rig: Node3D = null

# Internal pre-allocated physics helpers (zero per-frame allocations)
var _col_shape: CollisionShape3D = null
var _box_shape: BoxShape3D = null
var _ray_query: PhysicsRayQueryParameters3D = null
var _exclude_rids: Array[RID] = []
var _gravity: float = 9.8
var _morph_cd: float = 0.0
var _ram_cd: float = 0.0
var _whammy_cd: float = 0.0
var _exhaust_accum: float = 0.0
var _smoke_accum: float = 0.0
var _wall_sfx_cd: float = 0.0
var _last_vel: Vector3 = Vector3.ZERO
var _configured: bool = false


func _ready() -> void:
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	continuous_cd = true
	can_sleep = false
	contact_monitor = true
	max_contacts_reported = 6

	var phys_mat: PhysicsMaterial = PhysicsMaterial.new()
	phys_mat.friction = 0.08
	phys_mat.bounce = 0.18
	physics_material_override = phys_mat

	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.collision_mask = GameState.LAYER_WORLD | GameState.LAYER_DESTRUCTIBLE
	_ray_query.collide_with_areas = false
	_ray_query.collide_with_bodies = true
	_exclude_rids.clear()
	_exclude_rids.append(get_rid())
	_ray_query.exclude = _exclude_rids

	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)

	_ensure_collision_shape()
	if not _configured and not spec.is_empty():
		setup(spec, is_player, is_boss)


func _ensure_collision_shape() -> void:
	if _col_shape != null and is_instance_valid(_col_shape):
		return
	_col_shape = CollisionShape3D.new()
	_col_shape.name = "BodyCollision"
	_box_shape = BoxShape3D.new()
	_box_shape.size = BOSS_BOX_SIZE if is_boss else CAR_BOX_SIZE
	_col_shape.shape = _box_shape
	_col_shape.position = BOSS_BOX_OFFSET if is_boss else CAR_BOX_OFFSET
	add_child(_col_shape)


func setup(spec_dict: Dictionary, p_is_player: bool, p_is_boss: bool = false) -> void:
	spec = spec_dict.duplicate(true)
	is_player = p_is_player
	is_boss = p_is_boss
	alive = true

	max_hp = float(spec.get("max_hp", 540.0 if is_boss else 125.0))
	hp = max_hp
	mass = maxf(float(spec.get("mass", 6500.0 if is_boss else 1200.0)), 100.0)
	boost = 100.0
	special_charge = 100.0 if is_player else 0.0
	overdrive_timer = 0.0

	secondary_type = "homing"
	ammo = {"homing": 8, "mortar": 4, "mine": 4}
	bombs = 2

	in_flight = is_boss
	morph_t = 1.0 if in_flight else 0.0
	boosting = false
	hit_flash = 0.0
	invuln_timer = 1.0 if is_player else 0.25

	barrel_roll_timer = 0.0
	barrel_roll_cd = 0.0
	somersault_timer = 0.0
	somersault_cd = 0.0
	fire_cd = 0.0
	sec_cd = 0.0
	steer_input = 0.0
	throttle_input = 0.0
	visual_bank = 0.0
	visual_pitch = 0.0
	turret_yaw = 0.0
	wheel_spin = 0.0
	grounded_wheels = 0
	speed_fwd = 0.0
	air_time = 0.0
	for i in range(4):
		wheel_compressions[i] = 0.0

	_morph_cd = 0.0
	_ram_cd = 0.0
	_whammy_cd = 0.0
	_exhaust_accum = 0.0
	_smoke_accum = 0.0
	_wall_sfx_cd = 0.0

	continuous_cd = true
	can_sleep = false
	contact_monitor = true
	max_contacts_reported = 6
	linear_damp = 0.14
	angular_damp = 2.8 if is_boss else 2.2
	gravity_scale = 0.0 if in_flight else CAR_GRAVITY_SCALE

	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, 4.0, 0.0) if is_boss else Vector3(0.0, 0.35, 0.0)

	collision_layer = GameState.LAYER_PLAYER if is_player else GameState.LAYER_ENEMY
	collision_mask = GameState.LAYER_WORLD | GameState.LAYER_PLAYER | GameState.LAYER_ENEMY | GameState.LAYER_DESTRUCTIBLE

	_ensure_collision_shape()
	if _box_shape != null:
		_box_shape.size = BOSS_BOX_SIZE if is_boss else CAR_BOX_SIZE
	if _col_shape != null:
		_col_shape.position = BOSS_BOX_OFFSET if is_boss else CAR_BOX_OFFSET

	_exclude_rids.clear()
	_exclude_rids.append(get_rid())
	if _ray_query != null:
		_ray_query.exclude = _exclude_rids

	_configured = true


func attach_visual_rig(rig: Node3D) -> void:
	if visual_rig != null and is_instance_valid(visual_rig) and visual_rig != rig:
		visual_rig.queue_free()
	visual_rig = rig
	if rig == null:
		return
	if rig.get_parent() != self:
		add_child(rig)
	rig.position = Vector3.ZERO
	rig.rotation = Vector3.ZERO
	rig.visible = alive


func apply_control_input(inp: Dictionary, dt: float) -> void:
	if not alive or dt <= 0.0:
		return
	var step: float = minf(dt, 0.05)

	# Tick timers
	fire_cd = maxf(0.0, fire_cd - step)
	sec_cd = maxf(0.0, sec_cd - step)
	hit_flash = maxf(0.0, hit_flash - step * 5.0)
	invuln_timer = maxf(0.0, invuln_timer - step)
	overdrive_timer = maxf(0.0, overdrive_timer - step)
	barrel_roll_cd = maxf(0.0, barrel_roll_cd - step)
	somersault_cd = maxf(0.0, somersault_cd - step)
	_morph_cd = maxf(0.0, _morph_cd - step)
	_ram_cd = maxf(0.0, _ram_cd - step)
	_whammy_cd = maxf(0.0, _whammy_cd - step)
	_wall_sfx_cd = maxf(0.0, _wall_sfx_cd - step)

	if is_player:
		special_charge = minf(100.0, special_charge + step * 2.2)

	var throttle: float = clampf(float(inp.get("throttle", 0.0)), -1.0, 1.0)
	var turn: float = clampf(float(inp.get("turn", 0.0)), -1.0, 1.0)
	var climb: float = clampf(float(inp.get("climb", 0.0)), -1.0, 1.0)
	var want_boost: bool = bool(inp.get("boost", false))

	throttle_input = throttle
	steer_input = turn

	# Boost resource management
	if want_boost and (boost > 0.5 or overdrive_timer > 0.0):
		boosting = true
		if overdrive_timer <= 0.0:
			boost = maxf(0.0, boost - step * 26.0)
	else:
		boosting = false
		boost = minf(100.0, boost + step * 11.5)

	# Smooth visual morph transition (0 car -> 1 jet)
	var target_morph: float = 1.0 if in_flight else 0.0
	morph_t = move_toward(morph_t, target_morph, step * 3.8)

	# Current basis axes (Godot native: -Z forward, +X right, +Y up)
	var g_basis: Basis = global_transform.basis
	var fwd: Vector3 = (-g_basis.z).normalized()
	var right: Vector3 = g_basis.x.normalized()
	var up: Vector3 = g_basis.y.normalized()
	speed_fwd = linear_velocity.dot(fwd)

	# Update stunt timers
	if barrel_roll_timer > 0.0:
		barrel_roll_timer = maxf(0.0, barrel_roll_timer - step)
		var roll_push: float = (18.0 if in_flight else 10.0) * barrel_roll_dir * (barrel_roll_timer / barrel_roll_dur)
		_safe_apply_central_force(right * roll_push * mass)

	if somersault_timer > 0.0:
		somersault_timer = maxf(0.0, somersault_timer - step)

	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if in_flight:
		_step_flight_mode(space, fwd, right, up, throttle, turn, climb, step)
	else:
		_step_car_mode(space, fwd, right, up, throttle, turn, step)

	_apply_arena_bounds(fwd, step)
	_emit_exhaust_and_smoke(fwd, up, step)
	_last_vel = linear_velocity


func _step_car_mode(
	space: PhysicsDirectSpaceState3D,
	fwd: Vector3,
	right: Vector3,
	up: Vector3,
	throttle: float,
	turn: float,
	step: float
) -> void:
	gravity_scale = CAR_GRAVITY_SCALE
	grounded_wheels = 0

	var max_car_speed: float = float(spec.get("car_speed", 60.0))
	if boosting:
		max_car_speed *= 1.45
	if overdrive_timer > 0.0:
		max_car_speed *= 1.15

	var turn_rate: float = float(spec.get("turn_rate", 2.45))

	# Spring-damper tuned to mass (~0.28m static sag under 1.6g gravity)
	var spring_k: float = (mass * _gravity * CAR_GRAVITY_SCALE * 0.25) / 0.28
	var spring_c: float = 3.2 * mass
	var max_wheel_force: float = mass * 42.0
	var g_origin: Vector3 = global_transform.origin
	var g_basis: Basis = global_transform.basis

	_ray_query.collision_mask = GameState.LAYER_WORLD | GameState.LAYER_DESTRUCTIBLE
	_ray_query.exclude = _exclude_rids

	for i in range(4):
		var local_mount: Vector3 = WHEEL_OFFSETS_LOCAL[i]
		var world_offset: Vector3 = g_basis * local_mount
		var ray_from: Vector3 = g_origin + world_offset
		var ray_to: Vector3 = ray_from - up * WHEEL_REST_LENGTH

		_ray_query.from = ray_from
		_ray_query.to = ray_to
		var hit: Dictionary = space.intersect_ray(_ray_query)

		if hit.is_empty():
			wheel_compressions[i] = move_toward(wheel_compressions[i], 0.0, step * 6.0)
			continue

		grounded_wheels += 1
		var hit_pos: Vector3 = hit["position"] as Vector3
		var hit_normal: Vector3 = (hit["normal"] as Vector3).normalized()
		var dist: float = ray_from.distance_to(hit_pos)
		var comp_m: float = clampf(WHEEL_REST_LENGTH - dist, 0.0, WHEEL_REST_LENGTH)
		wheel_compressions[i] = comp_m / WHEEL_REST_LENGTH

		var point_vel: Vector3 = linear_velocity + angular_velocity.cross(world_offset)
		var v_up: float = clampf(point_vel.dot(up), -35.0, 35.0)
		var spring_f: float = clampf(comp_m * spring_k - v_up * spring_c, 0.0, max_wheel_force)
		var force_dir: Vector3 = hit_normal.lerp(up, 0.35).normalized()
		_safe_apply_force(force_dir * spring_f, world_offset)

	if grounded_wheels > 0:
		air_time = 0.0
		var grip_scale: float = clampf(float(grounded_wheels) / 3.0, 0.45, 1.0)

		# Forward / reverse drive traction
		var flat_fwd: Vector3 = Vector3(fwd.x, 0.0, fwd.z)
		if flat_fwd.length_squared() > 0.001:
			flat_fwd = flat_fwd.normalized()
		else:
			flat_fwd = fwd
		var fwd_vel: float = linear_velocity.dot(flat_fwd)
		var target_speed: float = 0.0
		if boosting and throttle >= -0.05:
			target_speed = max_car_speed
		elif throttle > 0.05:
			target_speed = max_car_speed * throttle
		elif throttle < -0.05:
			target_speed = max_car_speed * 0.48 * throttle

		var accel_gain: float = 4.6 if boosting else (3.4 if absf(throttle) > 0.05 else 1.8)
		var fwd_force_mag: float = clampf((target_speed - fwd_vel) * accel_gain * mass * grip_scale, -mass * 68.0, mass * 86.0)
		_safe_apply_central_force(flat_fwd * fwd_force_mag)

		# Arcade drift lateral grip (crisp Vigilante 8 power-slides!)
		var lat_vel: float = linear_velocity.dot(right)
		var lat_grip: float = 4.2 if (boosting or absf(turn) > 0.65) else 6.8
		var lat_force_mag: float = clampf(-lat_vel * lat_grip * mass * grip_scale, -mass * 72.0, mass * 72.0)
		_safe_apply_central_force(right * lat_force_mag)
	else:
		air_time += step
		# Subtle mid-air forward momentum control so jumps feel heroic
		if boosting:
			_safe_apply_central_force(fwd * mass * 22.0)

	# Responsive yaw steering (small pivot authority even when stopped)
	var target_yaw_rate: float = 0.0
	if somersault_timer > 0.0:
		target_yaw_rate = _compute_somersault_yaw_rate(fwd, step)
	else:
		var speed_factor: float = clampf(absf(speed_fwd) / 14.0, 0.58, 1.0)
		var rev_sign: float = -1.0 if speed_fwd < -4.0 else 1.0
		var air_steer: float = 0.55 if grounded_wheels == 0 else 1.0
		target_yaw_rate = -turn * turn_rate * speed_factor * rev_sign * air_steer

	var yaw_err: float = target_yaw_rate - angular_velocity.y
	_safe_apply_torque(Vector3(0.0, clampf(yaw_err * 9.5, -24.0, 24.0) * mass, 0.0))

	# Automatic upright self-righting torque (rock-solid Jolt stability)
	_apply_upright_torque(up, 28.0, 7.5, up.y < 0.4)

	# Visual state updates
	wheel_spin += (speed_fwd * step) / 0.65
	var target_bank: float = -turn * (0.14 if boosting else 0.10) * clampf(absf(speed_fwd) / 25.0, 0.25, 1.0)
	var target_pitch: float = clampf(-throttle * 0.055 + (0.04 if boosting else 0.0), -0.14, 0.14)
	if grounded_wheels == 0:
		target_pitch = clampf(linear_velocity.y * 0.015, -0.28, 0.28)
	visual_bank = lerpf(visual_bank, target_bank, minf(step * 8.0, 1.0))
	visual_pitch = lerpf(visual_pitch, target_pitch, minf(step * 7.0, 1.0))


func _step_flight_mode(
	space: PhysicsDirectSpaceState3D,
	fwd: Vector3,
	right: Vector3,
	up: Vector3,
	throttle: float,
	turn: float,
	climb: float,
	step: float
) -> void:
	gravity_scale = 0.0
	grounded_wheels = 0
	air_time += step
	for i in range(4):
		wheel_compressions[i] = move_toward(wheel_compressions[i], 0.0, step * 5.0)

	var base_air: float = float(spec.get("air_speed", 76.0))
	var turn_rate: float = float(spec.get("turn_rate", 2.45)) * 1.08

	var target_speed: float = base_air * 0.78
	if boosting:
		target_speed = base_air * 1.45
	elif throttle < -0.1:
		target_speed = base_air * 0.42
	elif throttle > 0.1:
		target_speed = base_air * lerpf(0.78, 1.06, throttle)

	if overdrive_timer > 0.0:
		target_speed *= 1.15

	# Climb / dive with gentle auto-level cruise toward 28m when neutral
	var g_origin: Vector3 = global_transform.origin
	var target_vy: float = 0.0
	if absf(climb) > 0.05:
		target_vy = climb * 34.0
	elif air_time > 0.55:
		target_vy = clampf((FLIGHT_CRUISE_ALT - g_origin.y) * 0.9, -14.0, 14.0)

	# Smooth upward slide boost if skimming ground or scraping a canyon cliff
	_ray_query.collision_mask = GameState.LAYER_WORLD
	_ray_query.exclude = _exclude_rids
	_ray_query.from = g_origin + Vector3(0.0, 1.0, 0.0)
	_ray_query.to = g_origin + fwd * (24.0 if is_boss else 14.0) + Vector3(0.0, -4.0, 0.0)
	var cliff_hit: Dictionary = space.intersect_ray(_ray_query)
	if not cliff_hit.is_empty():
		var n: Vector3 = (cliff_hit["normal"] as Vector3).normalized()
		if n.y < 0.75:
			target_vy = maxf(target_vy, 20.0)
		else:
			target_vy = maxf(target_vy, 12.0)

	# Altitude envelope clamps
	if g_origin.y < FLIGHT_MIN_ALT:
		target_vy = maxf(target_vy, (FLIGHT_MIN_ALT - g_origin.y) * 6.0 + 4.0)
	elif g_origin.y > FLIGHT_MAX_ALT:
		target_vy = minf(target_vy, (FLIGHT_MAX_ALT - g_origin.y) * 4.5 - 2.0)

	# Star Fox 64 responsive velocity steering along -basis.z
	var flat_fwd: Vector3 = Vector3(fwd.x, 0.0, fwd.z)
	if flat_fwd.length_squared() > 0.001:
		flat_fwd = flat_fwd.normalized()
	else:
		flat_fwd = Vector3.FORWARD

	var desired_vel: Vector3 = flat_fwd * target_speed + Vector3(0.0, target_vy, 0.0)
	if barrel_roll_timer > 0.0:
		desired_vel += right * barrel_roll_dir * 26.0 * (barrel_roll_timer / barrel_roll_dur)

	var vel_err: Vector3 = desired_vel - linear_velocity
	var steer_force: Vector3 = vel_err * (5.2 if boosting else 4.2) * mass
	var max_f: float = mass * 120.0
	if steer_force.length() > max_f:
		steer_force = steer_force.normalized() * max_f
	_safe_apply_central_force(steer_force)

	# Hard safety altitude clamp (only triggers if physics pushed past bounds)
	if g_origin.y < FLIGHT_MIN_ALT - 1.8:
		var t: Transform3D = global_transform
		t.origin.y = FLIGHT_MIN_ALT - 1.8
		global_transform = t
		if linear_velocity.y < 0.0:
			linear_velocity.y = 6.0
	elif g_origin.y > FLIGHT_MAX_ALT + 4.0:
		var t2: Transform3D = global_transform
		t2.origin.y = FLIGHT_MAX_ALT + 4.0
		global_transform = t2
		if linear_velocity.y > 0.0:
			linear_velocity.y = -4.0

	# Yaw steering / somersault flip
	if somersault_timer > 0.0:
		angular_velocity.y = _compute_somersault_yaw_rate(fwd, step)
	else:
		var target_yaw_rate: float = -turn * turn_rate
		var yaw_err: float = target_yaw_rate - angular_velocity.y
		_safe_apply_torque(Vector3(0.0, clampf(yaw_err * 11.0, -26.0, 26.0) * mass, 0.0))

	# Keep physics body pitch/roll level while visual_rig renders lush bank/roll
	_apply_upright_torque(up, 34.0, 8.5, false)

	var target_bank: float = -turn * (0.62 if not is_boss else 0.24)
	var target_pitch: float = clampf(target_vy * 0.012, -0.34, 0.34)
	visual_bank = lerpf(visual_bank, target_bank, minf(step * 8.5, 1.0))
	visual_pitch = lerpf(visual_pitch, target_pitch, minf(step * 7.5, 1.0))


func _compute_somersault_yaw_rate(fwd: Vector3, step: float) -> float:
	var progress: float = clampf(1.0 - (somersault_timer / somersault_dur), 0.0, 1.0)
	var eased: float = progress * progress * (3.0 - 2.0 * progress)
	var target_yaw: float = somersault_start_yaw + PI * eased
	var cur_yaw: float = atan2(-fwd.x, -fwd.z)
	var diff: float = wrapf(target_yaw - cur_yaw, -PI, PI)
	return clampf(diff / maxf(step, 0.016), -12.0, 12.0)


func _apply_upright_torque(up: Vector3, kp: float, kd: float, flipped_boost: bool) -> void:
	var axis: Vector3 = up.cross(Vector3.UP)
	var tilt_mag: float = clampf(axis.length(), 0.0, 1.0)
	var corr_torque: Vector3 = Vector3.ZERO
	if tilt_mag > 0.001:
		var mult: float = kp * (1.8 if flipped_boost else 1.0)
		corr_torque = axis * mult
	# Only damp roll/pitch (X and Z axes) so yaw stays crisp
	corr_torque.x -= angular_velocity.x * kd
	corr_torque.z -= angular_velocity.z * kd
	# When completely inverted (cross ~ 0, dot < -0.9), nudge on X to flip back cleanly
	if flipped_boost and tilt_mag < 0.15:
		corr_torque.x += kp * 0.85
	_safe_apply_torque(corr_torque * mass)
	if flipped_boost and grounded_wheels == 0 and global_transform.origin.y < 3.5:
		_safe_apply_central_force(Vector3.UP * mass * _gravity * 1.45)


func _apply_arena_bounds(fwd: Vector3, step: float) -> void:
	var limit: float = GameState.ARENA_HALF - (ARENA_MARGIN + (10.0 if is_boss else 0.0))
	var pos: Vector3 = global_transform.origin
	var bounced: bool = false
	var push: Vector3 = Vector3.ZERO

	if pos.x > limit:
		pos.x = limit
		if linear_velocity.x > 0.0:
			linear_velocity.x = -maxf(linear_velocity.x * 0.55, 16.0)
		push.x = -1.0
		bounced = true
	elif pos.x < -limit:
		pos.x = -limit
		if linear_velocity.x < 0.0:
			linear_velocity.x = maxf(absf(linear_velocity.x) * 0.55, 16.0)
		push.x = 1.0
		bounced = true

	if pos.z > limit:
		pos.z = limit
		if linear_velocity.z > 0.0:
			linear_velocity.z = -maxf(linear_velocity.z * 0.55, 16.0)
		push.z = -1.0
		bounced = true
	elif pos.z < -limit:
		pos.z = -limit
		if linear_velocity.z < 0.0:
			linear_velocity.z = maxf(absf(linear_velocity.z) * 0.55, 16.0)
		push.z = 1.0
		bounced = true

	if bounced:
		var t: Transform3D = global_transform
		t.origin = pos
		global_transform = t
		var inward: Vector3 = push.normalized()
		_safe_apply_central_force(inward * mass * 22.0)
		var turn_sign: float = fwd.cross(inward).y
		_safe_apply_torque(Vector3(0.0, clampf(turn_sign * 10.0, -8.0, 8.0) * mass * step * 60.0, 0.0))
		if is_player and _wall_sfx_cd <= 0.0:
			_wall_sfx_cd = 0.45
			GameState.sparks_requested.emit(pos + Vector3(0.0, 1.4, 0.0), Color(0.4, 0.9, 1.0), 6)
			GameState.sfx_requested.emit(&"crash", 0.35)
			GameState.camera_shake_requested.emit(0.18)


func _emit_exhaust_and_smoke(fwd: Vector3, up: Vector3, step: float) -> void:
	if boosting or in_flight:
		_exhaust_accum += step
		var interval: float = 0.035 if boosting else 0.085
		if _exhaust_accum >= interval:
			_exhaust_accum = 0.0
			var tail_dist: float = 11.5 if is_boss else 3.8
			var p: Vector3 = global_transform.origin - fwd * tail_dist + up * (2.6 if is_boss else 1.0)
			var col: Color = Color(0.28, 0.92, 1.0, 0.9) if (boosting or in_flight) else Color(1.0, 0.62, 0.16, 0.85)
			if overdrive_timer > 0.0:
				col = Color(1.0, 0.85, 0.25, 0.95)
			var sz: float = (2.8 if is_boss else 0.95) if boosting else (1.8 if is_boss else 0.55)
			GameState.exhaust_requested.emit(p, -fwd * 14.0 + linear_velocity * 0.2, sz, col, 0.26)

	var hp_ratio: float = hp / maxf(max_hp, 1.0)
	if hp_ratio < 0.35:
		_smoke_accum += step
		if _smoke_accum >= 0.09:
			_smoke_accum = 0.0
			var hood_p: Vector3 = global_transform.origin + fwd * (6.0 if is_boss else 2.2) + up * (4.5 if is_boss else 1.7)
			var col_s: Color = Color(0.18, 0.16, 0.16, 0.78) if hp_ratio > 0.18 else Color(1.0, 0.35, 0.08, 0.85)
			GameState.exhaust_requested.emit(hood_p, Vector3(0.0, 5.5, 0.0), 2.4 if is_boss else 1.1, col_s, 0.65)


func toggle_flight() -> bool:
	if not alive or _morph_cd > 0.0:
		return false
	_morph_cd = 0.25
	in_flight = not in_flight
	var pos: Vector3 = global_transform.origin

	if in_flight:
		gravity_scale = 0.0
		if linear_velocity.y < 0.0:
			linear_velocity.y = 0.0
		_safe_apply_central_impulse(Vector3(0.0, 18.0 * mass, 0.0))
		if is_player:
			GameState.callout_requested.emit("MODO ARWING!")
	else:
		gravity_scale = CAR_GRAVITY_SCALE
		if is_player:
			GameState.callout_requested.emit("MODO V8!")

	GameState.vehicle_transformed.emit(self, in_flight)
	GameState.sfx_requested.emit(&"transform", 1.0 if in_flight else 0.0)
	var pulse_col: Color = Color(0.25, 0.85, 1.0) if in_flight else Color(1.0, 0.65, 0.15)
	GameState.ring_pulse_requested.emit(pos + Vector3(0.0, 1.0, 0.0), 8.5, pulse_col)
	if is_player:
		GameState.hud_dirty.emit()
	return true


func trigger_barrel_roll(dir: float = 1.0) -> bool:
	if not alive or barrel_roll_cd > 0.0 or barrel_roll_timer > 0.0:
		return false
	barrel_roll_dir = 1.0 if dir >= 0.0 else -1.0
	barrel_roll_timer = barrel_roll_dur
	barrel_roll_cd = 1.15
	var right: Vector3 = global_transform.basis.x.normalized()
	var kick: float = 34.0 if in_flight else 20.0
	linear_velocity += right * barrel_roll_dir * kick
	GameState.sfx_requested.emit(&"barrel_roll", barrel_roll_dir)
	GameState.ring_pulse_requested.emit(global_transform.origin + Vector3(0.0, 1.2, 0.0), 6.0, Color(0.32, 0.94, 1.0))
	return true


func trigger_somersault() -> bool:
	if not alive or somersault_cd > 0.0 or somersault_timer > 0.0:
		return false
	if is_player:
		if boost < 10.0 and overdrive_timer <= 0.0:
			return false
		if overdrive_timer <= 0.0:
			boost = maxf(0.0, boost - 12.0)
	somersault_timer = somersault_dur
	somersault_cd = 2.2
	var fwd: Vector3 = (-global_transform.basis.z).normalized()
	somersault_start_yaw = atan2(-fwd.x, -fwd.z)
	linear_velocity.y = maxf(linear_velocity.y, 22.0 if in_flight else 15.0)
	GameState.sfx_requested.emit(&"somersault", 1.0)
	GameState.ring_pulse_requested.emit(global_transform.origin + Vector3(0.0, 1.2, 0.0), 7.5, Color(1.0, 0.78, 0.22))
	if is_player:
		GameState.callout_requested.emit("SOMERSAULT!")
		GameState.hud_dirty.emit()
	return true


func take_damage(dmg: float, attacker: Node3D = null, knockback: Vector3 = Vector3.ZERO) -> void:
	if not alive or dmg <= 0.0 or not is_finite(dmg):
		return

	# Barrel roll laser/projectile deflection!
	if barrel_roll_timer > 0.04:
		GameState.sfx_requested.emit(&"deflect", 1.0)
		GameState.sparks_requested.emit(global_transform.origin + Vector3(0.0, 1.5, 0.0), Color(0.35, 0.95, 1.0), 10)
		if is_player and dmg >= 6.0:
			GameState.callout_requested.emit("DEFLECT!")
		return

	# Brief grace window after player damage
	if is_player and invuln_timer > 0.0:
		return

	hp = maxf(0.0, hp - dmg)
	hit_flash = 1.0

	if knockback.is_finite() and knockback.length_squared() > 0.001:
		var clamped_kb: Vector3 = knockback
		var max_kb: float = mass * 65.0
		if clamped_kb.length() > max_kb:
			clamped_kb = clamped_kb.normalized() * max_kb
		_safe_apply_central_impulse(clamped_kb)

	var atk_is_player: bool = (attacker is CombatVehicle) and (attacker as CombatVehicle).is_player
	if atk_is_player and not is_player:
		var atk_veh: CombatVehicle = attacker as CombatVehicle
		atk_veh.special_charge = minf(100.0, atk_veh.special_charge + clampf(dmg * 0.28, 1.5, 14.0))
		# WHAMMY AEREO +100 when striking an airborne ground-mode rival!
		if not in_flight and air_time > 0.25 and _whammy_cd <= 0.0:
			_whammy_cd = 1.0
			GameState.score += 100
			GameState.callout_requested.emit("WHAMMY AEREO +100!")

	if is_player:
		invuln_timer = 0.22
		GameState.damage_flash_requested.emit(Color(1.0, 0.16, 0.1), clampf(dmg / 45.0, 0.16, 0.55))
		GameState.camera_shake_requested.emit(clampf(dmg / 55.0, 0.18, 0.65))
		GameState.sfx_requested.emit(&"hit", clampf(dmg / 35.0, 0.3, 1.2))
	elif atk_is_player:
		GameState.sfx_requested.emit(&"hit_enemy", clampf(dmg / 35.0, 0.3, 1.2))

	GameState.hud_dirty.emit()

	if hp <= 0.0:
		_handle_death(attacker)


func _handle_death(attacker: Node3D) -> void:
	alive = false
	hp = 0.0
	var pos: Vector3 = global_transform.origin
	var body_col: Color = spec.get("body_color", Color(0.9, 0.35, 0.15)) as Color

	GameState.explosion_requested.emit(
		pos + Vector3(0.0, 2.2 if is_boss else 1.4, 0.0),
		30.0 if is_boss else 14.0,
		Color(1.0, 0.72, 0.18),
		Color(1.0, 0.2, 0.08),
		true
	)
	GameState.debris_requested.emit(
		pos + Vector3(0.0, 2.5 if is_boss else 1.6, 0.0),
		linear_velocity * 0.35 + Vector3(0.0, 14.0, 0.0),
		body_col,
		18 if is_boss else 8
	)
	if pos.y < 14.0:
		GameState.crater_requested.emit(Vector3(pos.x, 0.05, pos.z), 12.0 if is_boss else 5.5)

	GameState.sfx_requested.emit(&"explosion", 1.6 if is_boss else 1.0)
	GameState.camera_shake_requested.emit(1.2 if is_boss else (0.95 if is_player else 0.45))

	if visual_rig != null and is_instance_valid(visual_rig):
		visual_rig.visible = false

	set_deferred(&"collision_layer", 0)
	set_deferred(&"collision_mask", 0)
	set_deferred(&"freeze", true)

	if is_player:
		GameState.screen = "gameover"
		GameState.damage_flash_requested.emit(Color(1.0, 0.1, 0.08), 0.78)
		GameState.game_ended.emit(false)
	else:
		GameState.kills += 1
		GameState.combo += 1
		GameState.combo_timer = 4.5
		var base_pts: int = 2500 if is_boss else 400
		var pts: int = base_pts * mini(GameState.combo, 5)
		GameState.score += pts

		if attacker is CombatVehicle and (attacker as CombatVehicle).is_player:
			var pv: CombatVehicle = attacker as CombatVehicle
			pv.special_charge = minf(100.0, pv.special_charge + (40.0 if is_boss else 25.0))
			pv.boost = minf(100.0, pv.boost + 25.0)

		if is_boss:
			GameState.callout_requested.emit("BOSS DESTRUIDO! +%d" % pts)
		elif GameState.combo > 1:
			GameState.callout_requested.emit("KO x%d! +%d" % [GameState.combo, pts])
		else:
			GameState.callout_requested.emit("INIMIGO DESTRUIDO! +%d" % pts)

	GameState.hud_dirty.emit()


func _on_body_entered(body: Node) -> void:
	if not alive or _ram_cd > 0.0:
		return
	if not (body is CombatVehicle):
		return
	var other: CombatVehicle = body as CombatVehicle
	if not other.alive or other == self:
		return
	# Resolve mutual vehicle ramming once per colliding pair
	if get_instance_id() > other.get_instance_id():
		return

	var delta_p: Vector3 = other.global_transform.origin - global_transform.origin
	var dist_sq: float = delta_p.length_squared()
	if dist_sq < 0.001:
		return
	var dir: Vector3 = delta_p / sqrt(dist_sq)
	var rel_vel: Vector3 = linear_velocity - other.linear_velocity
	var pre_rel_vel: Vector3 = _last_vel - other._last_vel
	var impact_speed: float = maxf(rel_vel.length(), pre_rel_vel.length())
	if impact_speed < 14.0:
		return

	_ram_cd = 0.35
	other._ram_cd = 0.35

	var mass_ratio_self: float = clampf(mass / maxf(other.mass, 100.0), 0.45, 2.8)
	var mass_ratio_other: float = clampf(other.mass / maxf(mass, 100.0), 0.45, 2.8)
	var mult_self: float = 1.9 if boosting else 1.0
	var mult_other: float = 1.9 if other.boosting else 1.0

	var dmg_to_other: float = clampf((impact_speed - 8.0) * 0.58 * mass_ratio_self * mult_self, 6.0, 52.0)
	var dmg_to_self: float = clampf((impact_speed - 8.0) * 0.58 * mass_ratio_other * mult_other, 6.0, 52.0)
	if boosting and not other.boosting:
		dmg_to_self *= 0.35
	elif other.boosting and not boosting:
		dmg_to_other *= 0.35

	var kb_speed: float = clampf(impact_speed * 0.48, 8.0, 32.0)
	var mid_pos: Vector3 = (global_transform.origin + other.global_transform.origin) * 0.5 + Vector3(0.0, 1.4, 0.0)
	GameState.sparks_requested.emit(mid_pos, Color(1.0, 0.82, 0.32), 14)
	GameState.sfx_requested.emit(&"crash", clampf(impact_speed / 55.0, 0.35, 1.5))

	if is_player or other.is_player:
		GameState.camera_shake_requested.emit(clampf(impact_speed / 60.0, 0.25, 0.72))
		if (is_player and boosting) or (other.is_player and other.boosting):
			GameState.callout_requested.emit("TURBO RAM!")

	other.take_damage(dmg_to_other, self, (dir + Vector3(0.0, 0.28, 0.0)).normalized() * kb_speed * other.mass)
	take_damage(dmg_to_self, other, (-dir + Vector3(0.0, 0.28, 0.0)).normalized() * kb_speed * mass)


func _safe_apply_force(force: Vector3, offset: Vector3 = Vector3.ZERO) -> void:
	if force.is_finite() and offset.is_finite():
		apply_force(force, offset)


func _safe_apply_central_force(force: Vector3) -> void:
	if force.is_finite():
		apply_central_force(force)


func _safe_apply_central_impulse(impulse: Vector3) -> void:
	if impulse.is_finite():
		apply_central_impulse(impulse)


func _safe_apply_torque(torque: Vector3) -> void:
	if torque.is_finite():
		apply_torque(torque)
