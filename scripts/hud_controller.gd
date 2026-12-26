class_name HudController
extends CanvasLayer

# =============================================================================
# STAR METAL V8 — RETRO-TACTICAL DESKTOP + MOBILE MULTI-TOUCH HUD
# Warm obsidian (#140e0b) · Forged amber (#ffcf6e / #ff9924) · Tactical cyan (#4ee4ff)
# Zero external fonts/textures · Zero per-frame allocations inside _draw()
# =============================================================================

signal launch_requested
signal retry_requested
signal return_hangar_requested
signal vehicle_selected(index: int)
signal preview_morph_toggled
signal mode_changed(mode_name: String)
signal quality_changed(preset: String)
signal mute_toggled
signal fullscreen_toggled
signal pause_changed(paused: bool)
signal action_triggered(action_name: StringName)

# Palette
const COL_OBSIDIAN: Color = Color(0.078, 0.055, 0.043, 0.84) # #140e0b
const COL_OBSIDIAN_DEEP: Color = Color(0.055, 0.039, 0.031, 0.94)
const COL_OBSIDIAN_SOFT: Color = Color(0.118, 0.082, 0.062, 0.72)
const COL_AMBER_LIGHT: Color = Color(1.0, 0.812, 0.431, 1.0) # #ffcf6e
const COL_AMBER: Color = Color(1.0, 0.600, 0.141, 1.0) # #ff9924
const COL_AMBER_DARK: Color = Color(0.56, 0.31, 0.08, 0.90)
const COL_CYAN: Color = Color(0.306, 0.894, 1.0, 1.0) # #4ee4ff
const COL_GREEN: Color = Color(0.322, 0.941, 0.533, 1.0) # #52f088
const COL_RED: Color = Color(1.0, 0.243, 0.188, 1.0) # #ff3e30
const COL_TEXT: Color = Color(0.976, 0.941, 0.878, 1.0)
const COL_TEXT_DIM: Color = Color(0.76, 0.68, 0.58, 0.90)
const COL_BORDER_DIM: Color = Color(0.62, 0.42, 0.20, 0.55)

const QUALITY_IDS: Array[String] = ["auto", "high", "medium", "low"]
const QUALITY_LABELS: Array[String] = ["Auto", "Alto", "Médio", "Baixo"]
const KEY_STRIP_TEXT: String = "WASD Mover  ·  TAB/T Carro/Nave  ·  ESPAÇO Lasers  ·  E/X Míssil  ·  F Especial  ·  Q/C Roll  ·  V 180°  ·  B/G Bomba  ·  SHIFT Turbo  ·  P/ESC Pausa"


# =============================================================================
# INNER CLASS 0: DEFENSIVE ENTITY PROPERTY HELPERS (NO OUTER CLASS_NAME CYCLE)
# =============================================================================
class EntityRead:
	static func _read_float_any(obj: Object, keys: Array[StringName], fallback: float) -> float:
		if obj == null or not is_instance_valid(obj):
			return fallback
		for k: StringName in keys:
			if k in obj:
				var v: Variant = obj.get(k)
				if v is float or v is int:
					return float(v)
		return fallback

	static func _read_bool_any(obj: Object, keys: Array[StringName], fallback: bool) -> bool:
		if obj == null or not is_instance_valid(obj):
			return fallback
		for k: StringName in keys:
			if k in obj:
				var v: Variant = obj.get(k)
				if v is bool:
					return bool(v)
		return fallback

	static func _read_str_any(obj: Object, keys: Array[StringName], fallback: String) -> String:
		if obj == null or not is_instance_valid(obj):
			return fallback
		for k: StringName in keys:
			if k in obj:
				var v: Variant = obj.get(k)
				if v is String or v is StringName:
					return str(v)
		return fallback

	static func _read_speed(player: Node3D) -> float:
		if player == null or not is_instance_valid(player):
			return 0.0
		if "speed_fwd" in player:
			return absf(float(player.get(&"speed_fwd")))
		if "speed" in player:
			return absf(float(player.get(&"speed")))
		if player is RigidBody3D:
			return (player as RigidBody3D).linear_velocity.length()
		if player is CharacterBody3D:
			return (player as CharacterBody3D).velocity.length()
		if "linear_velocity" in player:
			var lv: Variant = player.get(&"linear_velocity")
			if lv is Vector3:
				return (lv as Vector3).length()
		if "velocity" in player:
			var v: Variant = player.get(&"velocity")
			if v is Vector3:
				return (v as Vector3).length()
		return 0.0

	static func _read_max_speed(player: Node3D, in_flight: bool) -> float:
		if player != null and is_instance_valid(player) and "spec" in player:
			var sv: Variant = player.get(&"spec")
			if sv is Dictionary:
				var sd: Dictionary = sv as Dictionary
				return float(sd.get("air_speed", 78.0)) if in_flight else float(sd.get("car_speed", 62.0))
		return 78.0 if in_flight else 62.0

	static func _is_boss_node(enemy: Node3D) -> bool:
		if _read_bool_any(enemy, [&"is_boss"], false):
			return true
		if "spec" in enemy:
			var sv: Variant = enemy.get(&"spec")
			if sv is Dictionary:
				var sd: Dictionary = sv as Dictionary
				if str(sd.get("shape", "")) == "boss" or str(sd.get("id", "")) == "darkminion":
					return true
		return false

	static func _read_enemy_name(enemy: Node3D) -> String:
		if "spec" in enemy:
			var sv: Variant = enemy.get(&"spec")
			if sv is Dictionary:
				var nm: String = str((sv as Dictionary).get("name", ""))
				if not nm.is_empty():
					return nm
		return _read_str_any(enemy, [&"display_name", &"vehicle_name"], "RIVAL")


# =============================================================================
# INNER CLASS 1: FULL-RECT 3D->2D COMBAT OVERLAY (ZERO ALLOC IN _draw)
# =============================================================================
class CombatOverlay extends Control:
	const MAX_ENEMIES: int = 32
	const SPEED_LINE_COUNT: int = 24

	var _font: Font = null
	var _active: bool = false
	var _time: float = 0.0
	var _in_flight: bool = false
	var _boost_ratio: float = 0.0
	var _hp_ratio: float = 1.0
	var _roll_ratio: float = 0.0 # > 0 when barrel roll active or cooling

	var _flash_color: Color = Color(1.0, 0.2, 0.15, 1.0)
	var _flash_alpha: float = 0.0

	var _reticle_near: Vector2 = Vector2(640.0, 360.0)
	var _reticle_far: Vector2 = Vector2(640.0, 340.0)
	var _reticle_initialized: bool = false

	# Pre-allocated speed-line angle seeds
	var _sl_cos: PackedFloat32Array = PackedFloat32Array()
	var _sl_sin: PackedFloat32Array = PackedFloat32Array()
	var _sl_phase: PackedFloat32Array = PackedFloat32Array()

	# Pre-allocated enemy marker snapshot arrays
	var _e_count: int = 0
	var _e_pos: PackedVector2Array = PackedVector2Array()
	var _e_hp: PackedFloat32Array = PackedFloat32Array()
	var _e_boss: PackedByteArray = PackedByteArray()
	var _e_locked: PackedByteArray = PackedByteArray()
	var _e_offscreen: PackedByteArray = PackedByteArray()
	var _e_angle: PackedFloat32Array = PackedFloat32Array()
	var _e_dist_m: PackedInt32Array = PackedInt32Array()
	var _e_label: Array[String] = []

	# Pre-allocated polygon scratch buffers
	var _diamond_pts: PackedVector2Array = PackedVector2Array()
	var _chev_pts: PackedVector2Array = PackedVector2Array()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_font = ThemeDB.fallback_font

		_sl_cos.resize(SPEED_LINE_COUNT)
		_sl_sin.resize(SPEED_LINE_COUNT)
		_sl_phase.resize(SPEED_LINE_COUNT)
		for i: int in range(SPEED_LINE_COUNT):
			var ang: float = (TAU / float(SPEED_LINE_COUNT)) * float(i) + sin(float(i) * 3.7) * 0.08
			_sl_cos[i] = cos(ang)
			_sl_sin[i] = sin(ang)
			_sl_phase[i] = fmod(float(i) * 0.3719, 1.0)

		_e_pos.resize(MAX_ENEMIES)
		_e_hp.resize(MAX_ENEMIES)
		_e_boss.resize(MAX_ENEMIES)
		_e_locked.resize(MAX_ENEMIES)
		_e_offscreen.resize(MAX_ENEMIES)
		_e_angle.resize(MAX_ENEMIES)
		_e_dist_m.resize(MAX_ENEMIES)
		_e_label.resize(MAX_ENEMIES)
		for i: int in range(MAX_ENEMIES):
			_e_label[i] = ""

		_diamond_pts.resize(4)
		_chev_pts.resize(3)

	func trigger_flash(color: Color, alpha: float) -> void:
		_flash_color = color
		_flash_alpha = maxf(_flash_alpha, clampf(alpha, 0.0, 0.85))

	func step_overlay(dt: float, active: bool, player: Node3D) -> void:
		_active = active
		_time += dt
		if _flash_alpha > 0.0:
			_flash_alpha = maxf(0.0, _flash_alpha - dt * 2.4)

		if not _active:
			_e_count = 0
			queue_redraw()
			return

		var vp: Vector2 = size
		var center: Vector2 = vp * 0.5
		if not _reticle_initialized:
			_reticle_near = center
			_reticle_far = center + Vector2(0.0, -18.0)
			_reticle_initialized = true

		var cam: Camera3D = GameState.active_camera
		if player != null and is_instance_valid(player):
			_in_flight = EntityRead._read_bool_any(player, [&"in_flight", &"is_flight"], false)
			var spd: float = EntityRead._read_speed(player)
			var max_spd: float = EntityRead._read_max_speed(player, _in_flight)
			var boosting: bool = EntityRead._read_bool_any(player, [&"boosting", &"is_boosting"], false)
			var spd_ratio: float = clampf(spd / maxf(max_spd, 1.0), 0.0, 1.5)
			var target_boost: float = 1.0 if boosting else clampf((spd_ratio - 0.78) * 2.4, 0.0, 0.65)
			_boost_ratio = lerpf(_boost_ratio, target_boost, 1.0 - exp(-9.0 * dt))

			var hp: float = EntityRead._read_float_any(player, [&"hp", &"shield", &"health"], 100.0)
			var max_hp: float = maxf(EntityRead._read_float_any(player, [&"max_hp", &"max_shield"], 100.0), 1.0)
			_hp_ratio = clampf(hp / max_hp, 0.0, 1.0)

			# Barrel roll energy ring (active duration or cooldown ratio)
			var roll_t: float = EntityRead._read_float_any(player, [&"barrel_roll_timer", &"roll_timer"], 0.0)
			var roll_dur: float = maxf(EntityRead._read_float_any(player, [&"barrel_roll_dur"], 0.48), 0.1)
			var roll_cd: float = EntityRead._read_float_any(player, [&"barrel_roll_cd", &"roll_cooldown"], 0.0)
			if roll_t > 0.001:
				_roll_ratio = clampf(roll_t / roll_dur, 0.05, 1.0)
			elif roll_cd > 0.001:
				_roll_ratio = clampf(1.0 - roll_cd / 1.8, 0.0, 1.0)
			else:
				_roll_ratio = 0.0

			if cam != null and is_instance_valid(cam):
				var fwd: Vector3 = -player.global_transform.basis.z.normalized()
				var origin: Vector3 = player.global_position + Vector3(0.0, 1.3, 0.0)
				var p_near: Vector3 = origin + fwd * 48.0
				var p_far: Vector3 = origin + fwd * 105.0
				var tgt_near: Vector2 = center
				var tgt_far: Vector2 = center
				if not cam.is_position_behind(p_near):
					tgt_near = cam.unproject_position(p_near)
				if not cam.is_position_behind(p_far):
					tgt_far = cam.unproject_position(p_far)
				var margin: float = 56.0
				tgt_near.x = clampf(tgt_near.x, margin, vp.x - margin)
				tgt_near.y = clampf(tgt_near.y, margin, vp.y - margin)
				tgt_far.x = clampf(tgt_far.x, margin, vp.x - margin)
				tgt_far.y = clampf(tgt_far.y, margin, vp.y - margin)
				var k_ret: float = 1.0 - exp(-16.0 * dt)
				_reticle_near = _reticle_near.lerp(tgt_near, k_ret)
				_reticle_far = _reticle_far.lerp(tgt_far, k_ret)

		# Project enemies (3D -> 2D)
		_e_count = 0
		if cam != null and is_instance_valid(cam):
			var cam_pos: Vector3 = cam.global_position
			var edge_pad: float = 42.0
			var rx: float = maxf(vp.x * 0.5 - edge_pad, 40.0)
			var ry: float = maxf(vp.y * 0.5 - edge_pad, 40.0)
			var cam_right: Vector3 = cam.global_transform.basis.x
			var cam_up: Vector3 = cam.global_transform.basis.y

			for ev: Variant in GameState.enemies:
				if _e_count >= MAX_ENEMIES:
					break
				if not (ev is Node3D):
					continue
				var enemy: Node3D = ev as Node3D
				if not is_instance_valid(enemy):
					continue
				var ehp: float = EntityRead._read_float_any(enemy, [&"hp", &"health"], 1.0)
				if ehp <= 0.0:
					continue
				var emax: float = maxf(EntityRead._read_float_any(enemy, [&"max_hp", &"max_health"], ehp), 1.0)
				var is_boss: bool = EntityRead._is_boss_node(enemy)
				var is_locked: bool = (enemy == GameState.locked_enemy)

				var world_pt: Vector3 = enemy.global_position + Vector3(0.0, 3.6 if is_boss else 2.2, 0.0)
				var dist_m: int = int(round(cam_pos.distance_to(enemy.global_position)))
				var behind: bool = cam.is_position_behind(world_pt)
				var screen_pt: Vector2 = Vector2.ZERO
				var offscreen: bool = behind

				if not behind:
					screen_pt = cam.unproject_position(world_pt)
					if screen_pt.x < edge_pad or screen_pt.x > vp.x - edge_pad or screen_pt.y < edge_pad or screen_pt.y > vp.y - edge_pad:
						offscreen = true

				var idx: int = _e_count
				_e_hp[idx] = clampf(ehp / emax, 0.0, 1.0)
				_e_boss[idx] = 1 if is_boss else 0
				_e_locked[idx] = 1 if is_locked else 0
				_e_offscreen[idx] = 1 if offscreen else 0

				if offscreen:
					var rel: Vector3 = world_pt - cam_pos
					var sx: float = rel.dot(cam_right)
					var sy: float = -rel.dot(cam_up)
					if absf(sx) < 0.001 and absf(sy) < 0.001:
						sy = 1.0
					var dir: Vector2 = Vector2(sx, sy).normalized()
					_e_angle[idx] = dir.angle()
					_e_pos[idx] = center + Vector2(dir.x * rx, dir.y * ry)
				else:
					_e_pos[idx] = screen_pt
					_e_angle[idx] = 0.0

				if is_locked and (_e_dist_m[idx] != dist_m or _e_label[idx].is_empty()):
					_e_dist_m[idx] = dist_m
					var ename: String = EntityRead._read_enemy_name(enemy)
					_e_label[idx] = "%s  %dm" % [ename, dist_m]
				else:
					_e_dist_m[idx] = dist_m

				_e_count += 1

		queue_redraw()

	func _draw() -> void:
		if not _active:
			return
		var vp: Vector2 = size
		var center: Vector2 = vp * 0.5

		# 1. Boost speed lines radiating from screen center
		if _boost_ratio > 0.08:
			var line_col: Color = Color(1.0, 0.85, 0.48, _boost_ratio * 0.34)
			var base_r: float = minf(vp.x, vp.y) * 0.30
			var outer_r: float = maxf(vp.x, vp.y) * 0.72
			for i: int in range(SPEED_LINE_COUNT):
				var p: float = fmod(_time * (2.6 + _boost_ratio * 2.2) + _sl_phase[i], 1.0)
				var r0: float = lerpf(base_r, outer_r * 0.88, p)
				var r1: float = minf(r0 + lerpf(32.0, 128.0, p) * _boost_ratio, outer_r)
				var cx: float = _sl_cos[i]
				var sy: float = _sl_sin[i]
				draw_line(
					Vector2(center.x + cx * r0, center.y + sy * r0),
					Vector2(center.x + cx * r1, center.y + sy * r1),
					line_col,
					1.6 + p * 1.4,
					false
				)

		# 2. Dual Star Fox reticles
		var ret_col: Color = COL_CYAN if _in_flight else COL_AMBER_LIGHT
		var ret_alpha: float = 0.88 if _in_flight else 0.72
		var c_near: Color = Color(ret_col.r, ret_col.g, ret_col.b, ret_alpha)
		var c_far: Color = Color(ret_col.r, ret_col.g, ret_col.b, ret_alpha * 0.55)
		var sz_n: float = 20.0 if _in_flight else 15.0
		var sz_f: float = 11.0 if _in_flight else 8.0

		# Outer reticle corner brackets
		_draw_bracket_box(_reticle_near, sz_n, 7.0, c_near, 2.0)
		# Inner lead reticle diamond
		_diamond_pts[0] = _reticle_far + Vector2(0.0, -sz_f)
		_diamond_pts[1] = _reticle_far + Vector2(sz_f, 0.0)
		_diamond_pts[2] = _reticle_far + Vector2(0.0, sz_f)
		_diamond_pts[3] = _reticle_far + Vector2(-sz_f, 0.0)
		draw_polyline(_diamond_pts, c_far, 1.5, false)
		draw_line(_diamond_pts[3], _diamond_pts[0], c_far, 1.5, false)
		draw_circle(_reticle_far, 2.2, c_near)

		# Subtle dotted aim spine linking near & far reticles
		draw_line(_reticle_near, _reticle_far, Color(ret_col.r, ret_col.g, ret_col.b, 0.22), 1.0, false)

		# 3. Barrel Roll energy ring around near reticle
		if _roll_ratio > 0.02:
			var ring_col: Color = Color(COL_CYAN.r, COL_CYAN.g, COL_CYAN.b, 0.85)
			var r_rad: float = sz_n + 11.0
			draw_arc(_reticle_near, r_rad, 0.0, TAU, 28, Color(0.1, 0.14, 0.16, 0.45), 2.5, false)
			draw_arc(_reticle_near, r_rad, -PI * 0.5, -PI * 0.5 + TAU * _roll_ratio, 28, ring_col, 3.0, false)

		# 4. Enemy brackets, HP bars, Lock-On diamond, Off-screen chevrons
		for i: int in range(_e_count):
			var pos: Vector2 = _e_pos[i]
			var is_boss: bool = _e_boss[i] == 1
			var is_locked: bool = _e_locked[i] == 1
			var offscreen: bool = _e_offscreen[i] == 1

			if offscreen:
				var ang: float = _e_angle[i]
				var ca: float = cos(ang)
				var sa: float = sin(ang)
				var sz_c: float = 15.0 if is_boss else 11.0
				_chev_pts[0] = pos + Vector2(ca * sz_c, sa * sz_c)
				_chev_pts[1] = pos + Vector2(-ca * sz_c * 0.7 - sa * sz_c * 0.75, -sa * sz_c * 0.7 + ca * sz_c * 0.75)
				_chev_pts[2] = pos + Vector2(-ca * sz_c * 0.7 + sa * sz_c * 0.75, -sa * sz_c * 0.7 - ca * sz_c * 0.75)
				var c_col: Color = COL_AMBER if is_boss else COL_RED
				draw_colored_polygon(_chev_pts, Color(c_col.r, c_col.g, c_col.b, 0.86 if is_locked else 0.70))
				draw_polyline(_chev_pts, COL_AMBER_LIGHT if is_boss else Color(1.0, 0.75, 0.65, 0.9), 1.4, false)
				continue

			# On-screen floating HP bar
			var bar_w: float = 72.0 if is_boss else 42.0
			var bar_h: float = 6.0 if is_boss else 4.0
			var hp_r: float = _e_hp[i]
			var bx: float = pos.x - bar_w * 0.5
			var by: float = pos.y - (32.0 if is_boss else 22.0)
			draw_rect(Rect2(bx - 1.0, by - 1.0, bar_w + 2.0, bar_h + 2.0), Color(0.06, 0.04, 0.03, 0.82), true)
			var fill_col: Color = COL_AMBER if is_boss else (COL_RED if hp_r < 0.4 else Color(1.0, 0.42, 0.22, 1.0))
			draw_rect(Rect2(bx, by, bar_w * hp_r, bar_h), fill_col, true)

			# Pulsing crimson diamond Lock-On bracket
			if is_locked:
				var pulse: float = 0.5 + 0.5 * sin(_time * 12.0)
				var dr: float = (34.0 if is_boss else 24.0) + pulse * 5.0
				var rot: float = _time * 1.4
				var c0: float = cos(rot)
				var s0: float = sin(rot)
				_diamond_pts[0] = pos + Vector2(-s0 * dr, -c0 * dr)
				_diamond_pts[1] = pos + Vector2(c0 * dr, -s0 * dr)
				_diamond_pts[2] = pos + Vector2(s0 * dr, c0 * dr)
				_diamond_pts[3] = pos + Vector2(-c0 * dr, s0 * dr)
				var lcol: Color = Color(1.0, 0.22, 0.16, 0.80 + pulse * 0.20)
				draw_polyline(_diamond_pts, lcol, 2.6, false)
				draw_line(_diamond_pts[3], _diamond_pts[0], lcol, 2.6, false)
				_draw_bracket_box(pos, dr * 0.62, 6.0, Color(1.0, 0.84, 0.45, 0.90), 1.6)
				if _font != null and not _e_label[i].is_empty():
					draw_string(_font, Vector2(pos.x - 42.0, pos.y + dr + 16.0), _e_label[i], HORIZONTAL_ALIGNMENT_CENTER, 84.0, 12, COL_AMBER_LIGHT)

		# 5. Low shield breathing red vignette
		if _hp_ratio < 0.30:
			var low_p: float = (1.0 - _hp_ratio / 0.30) * (0.28 + 0.18 * sin(_time * 8.0))
			_draw_vignette(vp, Color(0.95, 0.12, 0.08, low_p))

		# 6. Damage / pickup / nova flash vignette
		if _flash_alpha > 0.01:
			_draw_vignette(vp, Color(_flash_color.r, _flash_color.g, _flash_color.b, _flash_alpha))

	func _draw_bracket_box(c: Vector2, r: float, arm: float, col: Color, w: float) -> void:
		draw_line(c + Vector2(-r, -r), c + Vector2(-r + arm, -r), col, w)
		draw_line(c + Vector2(-r, -r), c + Vector2(-r, -r + arm), col, w)
		draw_line(c + Vector2(r, -r), c + Vector2(r - arm, -r), col, w)
		draw_line(c + Vector2(r, -r), c + Vector2(r, -r + arm), col, w)
		draw_line(c + Vector2(-r, r), c + Vector2(-r + arm, r), col, w)
		draw_line(c + Vector2(-r, r), c + Vector2(-r, r - arm), col, w)
		draw_line(c + Vector2(r, r), c + Vector2(r - arm, r), col, w)
		draw_line(c + Vector2(r, r), c + Vector2(r, r - arm), col, w)

	func _draw_vignette(vp: Vector2, col: Color) -> void:
		var band: float = minf(vp.x, vp.y) * 0.065
		var soft: Color = Color(col.r, col.g, col.b, col.a * 0.42)
		draw_rect(Rect2(0.0, 0.0, vp.x, band), col, true)
		draw_rect(Rect2(0.0, vp.y - band, vp.x, band), col, true)
		draw_rect(Rect2(0.0, band, band, vp.y - band * 2.0), col, true)
		draw_rect(Rect2(vp.x - band, band, band, vp.y - band * 2.0), col, true)
		draw_rect(Rect2(band, band, vp.x - band * 2.0, band * 0.7), soft, true)
		draw_rect(Rect2(band, vp.y - band * 1.7, vp.x - band * 2.0, band * 0.7), soft, true)


# =============================================================================
# INNER CLASS 2: THROTTLED 360° TACTICAL RADAR (ZERO ALLOC IN _draw)
# =============================================================================
class RadarView extends Control:
	const RANGE_M: float = 280.0
	const MAX_ENEMIES: int = 32
	const MAX_WORLD: int = 64

	var _hz: float = 20.0
	var _accum: float = 0.0
	var _arena_pts: PackedVector2Array = PackedVector2Array()
	var _fov_pts: PackedVector2Array = PackedVector2Array()
	var _player_pts: PackedVector2Array = PackedVector2Array()

	var _enemy_count: int = 0
	var _enemy_pts: PackedVector2Array = PackedVector2Array()
	var _enemy_flags: PackedByteArray = PackedByteArray() # bit 0 = boss, bit 1 = locked

	var _tank_count: int = 0
	var _tank_pts: PackedVector2Array = PackedVector2Array()
	var _tower_count: int = 0
	var _tower_pts: PackedVector2Array = PackedVector2Array()
	var _ring_count: int = 0
	var _ring_pts: PackedVector2Array = PackedVector2Array()
	var _pickup_count: int = 0
	var _pickup_pts: PackedVector2Array = PackedVector2Array()
	var _pickup_cols: PackedColorArray = PackedColorArray()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_arena_pts.resize(5)
		_fov_pts.resize(3)
		_player_pts.resize(3)
		_enemy_pts.resize(MAX_ENEMIES)
		_enemy_flags.resize(MAX_ENEMIES)
		_tank_pts.resize(MAX_WORLD)
		_tower_pts.resize(MAX_WORLD)
		_ring_pts.resize(MAX_WORLD)
		_pickup_pts.resize(MAX_WORLD)
		_pickup_cols.resize(MAX_WORLD)

	func set_hz(hz: float) -> void:
		_hz = clampf(hz, 4.0, 60.0)

	func step_radar(dt: float, player: Node3D) -> void:
		_accum += dt
		var interval: float = 1.0 / maxf(_hz, 1.0)
		if _accum < interval:
			return
		_accum = fmod(_accum, interval)

		var rad: float = minf(size.x, size.y) * 0.5 - 6.0
		var center: Vector2 = size * 0.5
		if rad <= 8.0 or player == null or not is_instance_valid(player):
			_enemy_count = 0
			_tank_count = 0
			_tower_count = 0
			_ring_count = 0
			_pickup_count = 0
			queue_redraw()
			return

		var ppos: Vector3 = player.global_position
		var fwd: Vector3 = -player.global_transform.basis.z
		fwd.y = 0.0
		if fwd.length_squared() < 0.0001:
			fwd = Vector3(0.0, 0.0, -1.0)
		else:
			fwd = fwd.normalized()
		var right: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)
		var scale_f: float = rad / RANGE_M

		# Rotated arena boundary square
		var ah: float = GameState.ARENA_HALF
		_arena_pts[0] = _to_radar(Vector3(-ah, 0.0, -ah), ppos, right, fwd, scale_f, center, rad * 1.15)
		_arena_pts[1] = _to_radar(Vector3(ah, 0.0, -ah), ppos, right, fwd, scale_f, center, rad * 1.15)
		_arena_pts[2] = _to_radar(Vector3(ah, 0.0, ah), ppos, right, fwd, scale_f, center, rad * 1.15)
		_arena_pts[3] = _to_radar(Vector3(-ah, 0.0, ah), ppos, right, fwd, scale_f, center, rad * 1.15)
		_arena_pts[4] = _arena_pts[0]

		# Enemies
		_enemy_count = 0
		for ev: Variant in GameState.enemies:
			if _enemy_count >= MAX_ENEMIES:
				break
			if not (ev is Node3D):
				continue
			var enemy: Node3D = ev as Node3D
			if not is_instance_valid(enemy):
				continue
			if EntityRead._read_float_any(enemy, [&"hp", &"health"], 1.0) <= 0.0:
				continue
			var fl: int = 0
			if EntityRead._is_boss_node(enemy):
				fl |= 1
			if enemy == GameState.locked_enemy:
				fl |= 2
			_enemy_pts[_enemy_count] = _to_radar(enemy.global_position, ppos, right, fwd, scale_f, center, rad - 4.0)
			_enemy_flags[_enemy_count] = fl
			_enemy_count += 1

		# Tanks
		_tank_count = 0
		for d: Dictionary in GameState.tanks:
			if _tank_count >= MAX_WORLD:
				break
			if bool(d.get("destroyed", false)) or not bool(d.get("alive", true)):
				continue
			_tank_pts[_tank_count] = _to_radar(_extract_pos(d), ppos, right, fwd, scale_f, center, rad - 3.0)
			_tank_count += 1

		# Towers
		_tower_count = 0
		for d: Dictionary in GameState.towers:
			if _tower_count >= MAX_WORLD:
				break
			if bool(d.get("destroyed", false)) or not bool(d.get("alive", true)):
				continue
			_tower_pts[_tower_count] = _to_radar(_extract_pos(d), ppos, right, fwd, scale_f, center, rad - 3.0)
			_tower_count += 1

		# Star rings
		_ring_count = 0
		for d: Dictionary in GameState.rings:
			if _ring_count >= MAX_WORLD:
				break
			if bool(d.get("collected", false)):
				continue
			_ring_pts[_ring_count] = _to_radar(_extract_pos(d), ppos, right, fwd, scale_f, center, rad - 3.0)
			_ring_count += 1

		# Pickups
		_pickup_count = 0
		for d: Dictionary in GameState.pickups:
			if _pickup_count >= MAX_WORLD:
				break
			if not bool(d.get("active", true)):
				continue
			_pickup_pts[_pickup_count] = _to_radar(_extract_pos(d), ppos, right, fwd, scale_f, center, rad - 3.0)
			var ptype: String = str(d.get("type", "repair")).to_lower()
			_pickup_cols[_pickup_count] = COL_GREEN if (ptype == "repair" or ptype == "hp" or ptype == "shield") else COL_CYAN
			_pickup_count += 1

		# Forward FOV cone & center player chevron
		_fov_pts[0] = center
		_fov_pts[1] = center + Vector2(-rad * 0.56, -rad * 0.80)
		_fov_pts[2] = center + Vector2(rad * 0.56, -rad * 0.80)
		_player_pts[0] = center + Vector2(0.0, -7.0)
		_player_pts[1] = center + Vector2(-5.0, 5.0)
		_player_pts[2] = center + Vector2(5.0, 5.0)

		queue_redraw()

	func _to_radar(wpos: Vector3, ppos: Vector3, right: Vector3, fwd: Vector3, scale_f: float, center: Vector2, max_r: float) -> Vector2:
		var dx: float = wpos.x - ppos.x
		var dz: float = wpos.z - ppos.z
		var lx: float = (dx * right.x + dz * right.z) * scale_f
		var ly: float = -(dx * fwd.x + dz * fwd.z) * scale_f
		var v: Vector2 = Vector2(lx, ly)
		var len_v: float = v.length()
		if len_v > max_r and len_v > 0.001:
			v = v * (max_r / len_v)
		return center + v

	func _extract_pos(d: Dictionary) -> Vector3:
		var pv: Variant = d.get("pos")
		if pv is Vector3:
			return pv as Vector3
		var nv: Variant = d.get("node")
		if nv is Node3D and is_instance_valid(nv as Node3D):
			return (nv as Node3D).global_position
		return Vector3.ZERO

	func _draw() -> void:
		var center: Vector2 = size * 0.5
		var rad: float = minf(size.x, size.y) * 0.5 - 6.0
		if rad <= 8.0:
			return

		# Radar obsidian disc + concentric amber rings
		draw_circle(center, rad, Color(0.065, 0.048, 0.036, 0.90))
		draw_arc(center, rad, 0.0, TAU, 40, Color(1.0, 0.65, 0.22, 0.78), 1.8, false)
		draw_arc(center, rad * 0.66, 0.0, TAU, 32, Color(0.85, 0.55, 0.20, 0.26), 1.0, false)
		draw_arc(center, rad * 0.33, 0.0, TAU, 24, Color(0.85, 0.55, 0.20, 0.26), 1.0, false)
		draw_line(center + Vector2(-rad, 0.0), center + Vector2(rad, 0.0), Color(0.85, 0.55, 0.20, 0.18), 1.0)
		draw_line(center + Vector2(0.0, -rad), center + Vector2(0.0, rad), Color(0.85, 0.55, 0.20, 0.18), 1.0)

		# Subtle forward FOV wedge
		draw_colored_polygon(_fov_pts, Color(0.30, 0.89, 1.0, 0.09))

		# Clipped arena edge hint (only points visually close enough)
		draw_polyline(_arena_pts, Color(1.0, 0.78, 0.36, 0.22), 1.0, false)

		# World props
		for i: int in range(_tank_count):
			draw_circle(_tank_pts[i], 2.1, Color(1.0, 0.52, 0.16, 0.82))
		for i: int in range(_tower_count):
			var tp: Vector2 = _tower_pts[i]
			draw_rect(Rect2(tp.x - 2.3, tp.y - 2.3, 4.6, 4.6), Color(1.0, 0.82, 0.34, 0.90), true)
		for i: int in range(_ring_count):
			draw_arc(_ring_pts[i], 3.0, 0.0, TAU, 10, Color(1.0, 0.88, 0.42, 0.85), 1.2, false)
		for i: int in range(_pickup_count):
			draw_circle(_pickup_pts[i], 2.3, _pickup_cols[i])

		# Enemies (boss & locked highlighted)
		for i: int in range(_enemy_count):
			var ep: Vector2 = _enemy_pts[i]
			var fl: int = _enemy_flags[i]
			var is_boss: bool = (fl & 1) != 0
			var is_locked: bool = (fl & 2) != 0
			if is_locked:
				draw_arc(ep, 6.4 if is_boss else 5.0, 0.0, TAU, 12, COL_AMBER_LIGHT, 1.4, false)
			if is_boss:
				draw_circle(ep, 4.8, COL_AMBER)
				draw_circle(ep, 2.8, COL_RED)
			else:
				draw_circle(ep, 3.0, COL_RED)

		# Center player heading chevron
		draw_colored_polygon(_player_pts, COL_CYAN)


# =============================================================================
# INNER CLASS 3: PROCEDURAL ANIMATED STAR FOX PILOT PORTRAIT
# =============================================================================
class PilotPortrait extends Control:
	# 16x16 palette indices (0 = bg transparent)
	# 1 = dark outline/shadow, 2 = skin/feathers/metal, 3 = secondary/armor,
	# 4 = highlight/beak/visor, 5 = eye/glow, 6 = mouth interior
	const GRID: int = 16

	const PORTRAIT_PATHS: Dictionary = {
		"falco": "res://assets/portraits/falco.png",
		"slippy": "res://assets/portraits/slippy.png",
		"wolf": "res://assets/portraits/wolf.png",
		"boss": "res://assets/portraits/boss.png",
	}

	var _avatar: String = "falco"
	var _is_enemy: bool = false
	var _talking: bool = false
	var _time: float = 0.0
	var _tex_cache: Dictionary = {}
	var _grid_falco: PackedInt32Array = PackedInt32Array()
	var _grid_slippy: PackedInt32Array = PackedInt32Array()
	var _grid_boss: PackedInt32Array = PackedInt32Array()
	var _pal_falco: PackedColorArray = PackedColorArray()
	var _pal_slippy: PackedColorArray = PackedColorArray()
	var _pal_boss: PackedColorArray = PackedColorArray()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(64.0, 64.0)
		_load_portraits()
		_build_sprites()

	func _load_portraits() -> void:
		for key: String in PORTRAIT_PATHS.keys():
			var path: String = PORTRAIT_PATHS[key]
			if ResourceLoader.exists(path):
				var tex: Resource = ResourceLoader.load(path)
				if tex is Texture2D:
					_tex_cache[key] = tex

	func _build_sprites() -> void:
		_pal_falco = PackedColorArray([
			Color(0.05, 0.09, 0.14, 1.0), # 0 bg
			Color(0.09, 0.13, 0.24, 1.0), # 1 dark navy
			Color(0.16, 0.44, 0.86, 1.0), # 2 cobalt feathers
			Color(0.92, 0.94, 0.97, 1.0), # 3 flight suit/crest
			Color(1.0, 0.72, 0.22, 1.0),  # 4 amber beak/trim
			Color(0.32, 0.95, 1.0, 1.0),  # 5 visor cyan
			Color(0.45, 0.12, 0.12, 1.0)  # 6 mouth open
		])
		_pal_slippy = PackedColorArray([
			Color(0.04, 0.10, 0.07, 1.0),
			Color(0.09, 0.22, 0.12, 1.0),
			Color(0.28, 0.76, 0.34, 1.0),
			Color(0.95, 0.78, 0.24, 1.0),
			Color(0.35, 0.90, 1.0, 1.0),
			Color(0.95, 0.98, 0.95, 1.0),
			Color(0.55, 0.16, 0.14, 1.0)
		])
		_pal_boss = PackedColorArray([
			Color(0.12, 0.03, 0.03, 1.0),
			Color(0.18, 0.14, 0.16, 1.0),
			Color(0.36, 0.32, 0.34, 1.0),
			Color(0.76, 0.14, 0.18, 1.0),
			Color(1.0, 0.74, 0.20, 1.0),
			Color(1.0, 0.18, 0.12, 1.0),
			Color(0.06, 0.04, 0.04, 1.0)
		])

		_grid_falco = PackedInt32Array([
			0,0,0,0,0,3,3,2,2,2,0,0,0,0,0,0,
			0,0,0,0,3,2,2,2,2,2,2,0,0,0,0,0,
			0,0,0,2,2,2,2,2,2,2,2,2,0,0,0,0,
			0,0,1,3,3,3,3,3,3,3,3,1,1,0,0,0,
			0,0,1,2,2,2,2,2,2,2,2,1,4,0,0,0,
			0,0,1,2,1,5,5,2,5,5,1,1,4,0,0,0,
			0,0,1,2,2,5,5,2,5,5,2,1,4,0,0,0,
			0,0,1,2,2,2,4,4,4,2,2,1,0,0,0,0,
			0,0,0,1,2,4,4,4,4,4,1,0,0,0,0,0,
			0,0,0,0,1,4,4,4,4,1,1,0,0,0,0,0,
			0,0,0,0,0,1,4,4,1,0,0,0,0,0,0,0,
			0,0,0,3,3,2,2,2,2,3,3,0,0,0,0,0,
			0,0,3,3,4,3,3,3,3,4,3,3,0,0,0,0,
			0,3,3,3,3,4,3,3,4,3,3,3,3,0,0,0,
			0,3,3,3,3,3,3,3,3,3,3,3,3,0,0,0,
			0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
		])
		_grid_slippy = PackedInt32Array([
			0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
			0,0,0,3,3,3,0,0,0,0,3,3,3,0,0,0,
			0,0,3,4,4,4,3,2,2,3,4,4,4,3,0,0,
			0,0,3,4,5,4,3,2,2,3,4,5,4,3,0,0,
			0,0,1,3,3,3,2,2,2,2,3,3,3,1,0,0,
			0,0,1,2,2,2,2,2,2,2,2,2,2,1,0,0,
			0,0,1,2,2,2,2,2,2,2,2,2,2,1,0,0,
			0,0,1,2,2,1,1,1,1,1,1,2,2,1,0,0,
			0,0,0,1,2,2,2,2,2,2,2,2,1,0,0,0,
			0,0,0,0,1,2,2,2,2,2,2,1,0,0,0,0,
			0,0,0,3,3,3,1,1,1,1,3,3,3,0,0,0,
			0,0,3,3,2,3,3,3,3,3,3,2,3,3,0,0,
			0,3,3,3,3,3,1,3,3,1,3,3,3,3,3,0,
			0,3,3,3,3,3,3,3,3,3,3,3,3,3,3,0,
			0,3,3,3,3,3,3,3,3,3,3,3,3,3,3,0,
			0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
		])
		_grid_boss = PackedInt32Array([
			0,0,0,1,1,0,0,0,0,0,0,1,1,0,0,0,
			0,0,1,3,2,1,1,1,1,1,1,2,3,1,0,0,
			0,0,1,2,2,2,2,3,3,2,2,2,2,1,0,0,
			0,1,2,2,1,1,1,1,1,1,1,1,2,2,1,0,
			0,1,2,1,5,5,4,1,1,4,5,5,1,2,1,0,
			0,1,2,1,5,5,5,1,1,5,5,5,1,2,1,0,
			0,1,2,1,1,1,1,2,2,1,1,1,1,2,1,0,
			0,0,1,2,2,2,2,2,2,2,2,2,2,1,0,0,
			0,0,1,1,2,6,6,6,6,6,6,2,1,1,0,0,
			0,0,0,1,2,2,6,6,6,6,2,2,1,0,0,0,
			0,0,0,1,3,2,2,2,2,2,2,3,1,0,0,0,
			0,1,3,3,1,2,3,3,3,3,2,1,3,3,1,0,
			1,3,2,2,2,1,1,4,4,1,1,2,2,2,3,1,
			1,2,2,2,2,2,1,1,1,1,2,2,2,2,2,1,
			1,2,2,2,2,2,2,2,2,2,2,2,2,2,2,1,
			0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
		])

	func configure(avatar: String, is_enemy: bool) -> void:
		_avatar = avatar.to_lower()
		_is_enemy = is_enemy
		queue_redraw()

	func step_portrait(dt: float, talking: bool) -> void:
		_time += dt
		_talking = talking
		queue_redraw()

	func _resolve_portrait_key() -> String:
		if _avatar == "boss" or _avatar == "calypso" or _avatar == "darkminion" or _avatar == "sweetwing":
			return "boss"
		if _avatar == "wolf" or _avatar == "wolfzero" or _is_enemy:
			return "wolf"
		if _avatar == "slippy" or _avatar == "coyote" or _avatar == "coyotev8":
			return "slippy"
		return "falco"

	func _draw() -> void:
		var pkey: String = _resolve_portrait_key()
		var tex: Texture2D = _tex_cache.get(pkey, null) as Texture2D
		var frame_col: Color = COL_RED if _is_enemy else COL_CYAN

		if tex != null:
			# Subtle live radio bounce when pilot is speaking
			var jitter_y: float = (sin(_time * 26.0) * 1.1) if _talking else 0.0
			draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.04, 0.04, 1.0), true)
			draw_texture_rect(tex, Rect2(Vector2(0.0, jitter_y), size), false)
			# Animated audio voice-wave bars at bottom when talking
			if _talking:
				var bar_count: int = 8
				var bw: float = (size.x - 10.0) / float(bar_count)
				for i: int in range(bar_count):
					var amp: float = 0.25 + 0.75 * absf(sin(_time * 18.0 + float(i) * 1.35))
					var bh: float = amp * 9.0
					draw_rect(Rect2(5.0 + float(i) * bw, size.y - bh - 2.0, bw - 2.0, bh), Color(frame_col.r, frame_col.g, frame_col.b, 0.85), true)
		else:
			var grid: PackedInt32Array = _grid_falco
			var pal: PackedColorArray = _pal_falco
			if _is_enemy or _avatar == "boss" or _avatar == "wolf" or _avatar == "calypso":
				grid = _grid_boss
				pal = _pal_boss
			elif _avatar == "slippy" or _avatar == "coyote":
				grid = _grid_slippy
				pal = _pal_slippy

			var pw: float = size.x / float(GRID)
			var ph: float = size.y / float(GRID)
			var talk_open: bool = _talking and fmod(_time * 11.0, 1.0) > 0.42
			var blink: bool = fmod(_time, 3.6) > 3.46

			draw_rect(Rect2(Vector2.ZERO, size), pal[0], true)
			for y: int in range(GRID):
				for x: int in range(GRID):
					var idx: int = grid[y * GRID + x]
					if idx == 0:
						continue
					if blink and (y == 5 or y == 6) and idx == 5 and not _is_enemy:
						idx = 1
					if talk_open and (y == 9 or y == 10) and x >= 6 and x <= 9:
						idx = 6
					draw_rect(Rect2(float(x) * pw, float(y) * ph, pw + 0.5, ph + 0.5), pal[idx], true)

		# Subtle CRT scanlines
		var sy: float = 0.0
		while sy < size.y:
			draw_line(Vector2(0.0, sy), Vector2(size.x, sy), Color(0.0, 0.0, 0.0, 0.16), 1.0)
			sy += 3.0

		# Enemy radio static bar
		if _is_enemy and fmod(_time * 7.0, 1.0) > 0.72:
			var bar_y: float = fmod(_time * 93.0, size.y - 4.0)
			draw_rect(Rect2(0.0, bar_y, size.x, 3.0), Color(1.0, 0.3, 0.25, 0.35), true)

		# Crisp talking border highlight
		var border_a: float = (0.72 + 0.28 * sin(_time * 14.0)) if _talking else 0.45
		draw_rect(Rect2(Vector2(1.0, 1.0), size - Vector2(2.0, 2.0)), Color(frame_col.r, frame_col.g, frame_col.b, border_a), false, 2.0)


# =============================================================================
# INNER CLASS 4: FLOATING MULTI-TOUCH ANALOG JOYSTICK
# =============================================================================
class FloatingAnalogStick extends Control:
	var _active_pointer: int = -1 # >= 0 real touch index, -99 desktop mouse
	var _base_pos: Vector2 = Vector2.ZERO
	var _knob_pos: Vector2 = Vector2.ZERO
	var _home_pos: Vector2 = Vector2.ZERO
	var _max_radius: float = 54.0
	var _base_radius: float = 64.0
	var _knob_radius: float = 26.0
	var _deadzone: float = 0.10

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			_home_pos = Vector2(maxf(size.x * 0.42, _base_radius + 12.0), maxf(size.y * 0.56, _base_radius + 12.0))
			if _active_pointer == -1:
				_base_pos = _home_pos
				_knob_pos = _home_pos
			queue_redraw()

	func reset_state() -> void:
		_active_pointer = -1
		_base_pos = _home_pos
		_knob_pos = _home_pos
		GameState.touch_input["throttle"] = 0.0
		GameState.touch_input["turn"] = 0.0
		queue_redraw()

	func _input(event: InputEvent) -> void:
		if not is_visible_in_tree():
			if _active_pointer != -1:
				reset_state()
			return

		if event is InputEventScreenTouch:
			var st: InputEventScreenTouch = event as InputEventScreenTouch
			if st.pressed:
				if _active_pointer == -1 and get_global_rect().has_point(st.position):
					_active_pointer = st.index
					var lp: Vector2 = st.position - global_position
					_begin_drag(lp)
			else:
				if st.index == _active_pointer:
					reset_state()
		elif event is InputEventScreenDrag:
			var sd: InputEventScreenDrag = event as InputEventScreenDrag
			if sd.index == _active_pointer:
				_update_drag(sd.position - global_position)
		elif event is InputEventMouseButton:
			var mb: InputEventMouseButton = event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					if _active_pointer == -1 and get_global_rect().has_point(mb.position):
						_active_pointer = -99
						_begin_drag(mb.position - global_position)
				elif _active_pointer == -99:
					reset_state()
		elif event is InputEventMouseMotion:
			var mm: InputEventMouseMotion = event as InputEventMouseMotion
			if _active_pointer == -99:
				_update_drag(mm.position - global_position)

	func _begin_drag(local_pos: Vector2) -> void:
		var pad: float = _base_radius * 0.8
		_base_pos = Vector2(
			clampf(local_pos.x, pad, maxf(size.x - pad, pad)),
			clampf(local_pos.y, pad, maxf(size.y - pad, pad))
		)
		_knob_pos = _base_pos
		GameState.touch_input["throttle"] = 0.0
		GameState.touch_input["turn"] = 0.0
		queue_redraw()

	func _update_drag(local_pos: Vector2) -> void:
		var delta: Vector2 = local_pos - _base_pos
		var dist: float = delta.length()
		if dist > _max_radius and dist > 0.001:
			delta = delta * (_max_radius / dist)
		_knob_pos = _base_pos + delta
		var norm: Vector2 = delta / _max_radius
		var tx: float = norm.x if absf(norm.x) > _deadzone else 0.0
		var ty: float = -norm.y if absf(norm.y) > _deadzone else 0.0
		GameState.touch_input["turn"] = clampf(tx, -1.0, 1.0)
		GameState.touch_input["throttle"] = clampf(ty, -1.0, 1.0)
		queue_redraw()

	func _draw() -> void:
		var bp: Vector2 = _base_pos if _active_pointer != -1 else _home_pos
		var kp: Vector2 = _knob_pos if _active_pointer != -1 else _home_pos
		var active: bool = _active_pointer != -1

		draw_circle(bp, _base_radius, Color(0.08, 0.055, 0.04, 0.50 if active else 0.30))
		draw_arc(bp, _base_radius, 0.0, TAU, 36, Color(1.0, 0.65, 0.22, 0.82 if active else 0.42), 2.2, false)
		draw_arc(bp, _base_radius * 0.48, 0.0, TAU, 24, Color(1.0, 0.82, 0.43, 0.22), 1.0, false)

		# Cross ticks
		draw_line(bp + Vector2(-_base_radius + 8.0, 0.0), bp + Vector2(-_base_radius + 18.0, 0.0), Color(1.0, 0.8, 0.45, 0.42), 1.6)
		draw_line(bp + Vector2(_base_radius - 18.0, 0.0), bp + Vector2(_base_radius - 8.0, 0.0), Color(1.0, 0.8, 0.45, 0.42), 1.6)
		draw_line(bp + Vector2(0.0, -_base_radius + 8.0), bp + Vector2(0.0, -_base_radius + 18.0), Color(1.0, 0.8, 0.45, 0.42), 1.6)
		draw_line(bp + Vector2(0.0, _base_radius - 18.0), bp + Vector2(0.0, _base_radius - 8.0), Color(1.0, 0.8, 0.45, 0.42), 1.6)

		# Analog knob
		var knob_col: Color = Color(1.0, 0.62, 0.16, 0.82) if active else Color(0.95, 0.72, 0.36, 0.46)
		draw_circle(kp, _knob_radius, knob_col)
		draw_arc(kp, _knob_radius, 0.0, TAU, 24, COL_AMBER_LIGHT if active else Color(1.0, 0.82, 0.45, 0.65), 2.0, false)


# =============================================================================
# INNER CLASS 5: MULTI-TOUCH INDEX-TRACKED ACTION BUTTON
# =============================================================================
class TouchActionButton extends Control:
	signal tapped(action_id: StringName)
	signal hold_changed(key: String, pressed: bool)

	var label_text: String = ""
	var action_id: StringName = &""
	var hold_key: String = ""
	var accent_color: Color = COL_AMBER
	var font_size: int = 12

	var _font: Font = null
	var _active_pointer: int = -1
	var _pressed: bool = false

	func _init(p_label: String = "", p_accent: Color = COL_AMBER, p_action: StringName = &"", p_hold: String = "") -> void:
		label_text = p_label
		accent_color = p_accent
		action_id = p_action
		hold_key = p_hold
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_font = ThemeDB.fallback_font

	func reset_state() -> void:
		if _pressed and not hold_key.is_empty():
			hold_changed.emit(hold_key, false)
		_pressed = false
		_active_pointer = -1
		queue_redraw()

	func _input(event: InputEvent) -> void:
		if not is_visible_in_tree():
			if _pressed:
				reset_state()
			return

		if event is InputEventScreenTouch:
			var st: InputEventScreenTouch = event as InputEventScreenTouch
			if st.pressed:
				if _active_pointer == -1 and get_global_rect().has_point(st.position):
					_active_pointer = st.index
					_set_pressed(true)
			elif st.index == _active_pointer:
				_active_pointer = -1
				_set_pressed(false)
		elif event is InputEventMouseButton:
			var mb: InputEventMouseButton = event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					if _active_pointer == -1 and get_global_rect().has_point(mb.position):
						_active_pointer = -99
						_set_pressed(true)
				elif _active_pointer == -99:
					_active_pointer = -1
					_set_pressed(false)

	func _set_pressed(val: bool) -> void:
		if _pressed == val:
			return
		_pressed = val
		if not hold_key.is_empty():
			hold_changed.emit(hold_key, _pressed)
		if _pressed and action_id != &"":
			tapped.emit(action_id)
		queue_redraw()

	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var rad: float = minf(size.x, size.y) * 0.48
		var bg: Color = Color(accent_color.r * 0.52, accent_color.g * 0.42, accent_color.b * 0.28, 0.88) if _pressed else Color(0.08, 0.055, 0.04, 0.68)
		var border: Color = COL_AMBER_LIGHT if _pressed else Color(accent_color.r, accent_color.g, accent_color.b, 0.85)
		draw_circle(c, rad, bg)
		draw_arc(c, rad, 0.0, TAU, 28, border, 2.6 if _pressed else 1.8, false)
		if _font != null and not label_text.is_empty():
			var t_y: float = c.y + float(font_size) * 0.36
			draw_string(_font, Vector2(0.0, t_y), label_text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, COL_TEXT if _pressed else accent_color)


# =============================================================================
# HUD STATE & NODE REFERENCES
# =============================================================================

var _touch_visible: bool = false
var _is_compact: bool = false
var _pause_from_gameplay: bool = true
var _hud_active: bool = false
var _radar_hz: float = 20.0

# Callout state
var _callout_timer: float = 0.0
var _callout_total: float = 2.6

# Radio comms typewriter state
var _comms_full_text: String = ""
var _comms_revealed: float = 0.0
var _comms_hold_timer: float = 0.0
var _comms_active: bool = false
var _comms_is_enemy: bool = false

# Shared refs
var _root: Control = null
var _combat_overlay: CombatOverlay = null

# Hangar Overlay refs
var _menu_root: MarginContainer = null
var _menu_mute_btn: Button = null
var _menu_fs_btn: Button = null
var _menu_ctrl_btn: Button = null
var _menu_morph_btn: Button = null
var _menu_card_grid: BoxContainer = null
var _menu_card_btns: Array[Button] = []
var _menu_card_panels: Array[PanelContainer] = []
var _mode_tourn_btn: Button = null
var _mode_endless_btn: Button = null
var _quality_opt: OptionButton = null
var _key_strip_lbl: Label = null
var _launch_btn: Button = null
var _menu_cards_hbox_mode: bool = true

# Combat HUD refs
var _hud_root: MarginContainer = null
var _vitals_panel: PanelContainer = null
var _mode_badge_btn: Button = null
var _shield_bar: ProgressBar = null
var _turbo_bar: ProgressBar = null
var _special_bar: ProgressBar = null
var _telem_lbl: Label = null
var _fps_lbl: Label = null

var _wave_lbl: Label = null
var _rivals_lbl: Label = null
var _score_lbl: Label = null
var _combo_lbl: Label = null
var _boss_panel: PanelContainer = null
var _boss_name_lbl: Label = null
var _boss_bar: ProgressBar = null
var _callout_panel: PanelContainer = null
var _callout_lbl: Label = null

var _hud_mute_btn: Button = null
var _hud_touch_btn: Button = null
var _hud_fs_btn: Button = null
var _hud_pause_btn: Button = null
var _radar_frame: PanelContainer = null
var _radar_view: RadarView = null

var _weapon_dock: HBoxContainer = null
var _wpn_laser_lbl: Label = null
var _wpn_sec_panel: PanelContainer = null
var _wpn_sec_lbl: Label = null
var _wpn_sec_sub: Label = null
var _wpn_spec_panel: PanelContainer = null
var _wpn_spec_lbl: Label = null
var _wpn_spec_sub: Label = null
var _wpn_nova_lbl: Label = null
var _wpn_nova_sub: Label = null

var _comms_panel: PanelContainer = null
var _comms_portrait: PilotPortrait = null
var _comms_speaker_lbl: Label = null
var _comms_text_lbl: Label = null
var _comms_top_host: VBoxContainer = null
var _comms_bot_host: HBoxContainer = null

# Cached UI style tiers to prevent per-frame StyleBox allocations
var _last_shield_tier: int = -1
var _last_spec_ready: int = -1
var _last_mode_flight: int = -1
var _last_sec_id: String = ""

# Mobile Multi-Touch layer refs
var _touch_root: Control = null
var _joystick: FloatingAnalogStick = null
var _touch_buttons: Array[TouchActionButton] = []
var _touch_climb_up: TouchActionButton = null
var _touch_climb_dn: TouchActionButton = null
var _touch_right_cluster: Control = null
var _touch_climb_up_held: bool = false
var _touch_climb_dn_held: bool = false

# Pause / Controls modal refs
var _pause_backdrop: ColorRect = null
var _pause_title_lbl: Label = null
var _pause_resume_btn: Button = null
var _pause_hangar_btn: Button = null

# End screen refs
var _end_backdrop: ColorRect = null
var _end_title_lbl: Label = null
var _end_sub_lbl: Label = null
var _end_score_val: Label = null
var _end_kills_val: Label = null
var _end_wave_val: Label = null
var _end_retry_btn: Button = null
var _end_hangar_btn: Button = null


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	_touch_visible = OS.has_feature("mobile")

	_build_root()
	_build_combat_overlay()
	_build_hangar_menu()
	_build_combat_hud()
	_build_touch_controls()
	_build_pause_modal()
	_build_end_screen()

	# Connect GameState event bus
	if not GameState.callout_requested.is_connected(_on_callout_requested):
		GameState.callout_requested.connect(_on_callout_requested)
	if not GameState.comms_requested.is_connected(_on_comms_requested):
		GameState.comms_requested.connect(_on_comms_requested)
	if not GameState.damage_flash_requested.is_connected(_on_damage_flash_requested):
		GameState.damage_flash_requested.connect(_on_damage_flash_requested)
	if not GameState.game_ended.is_connected(_on_game_ended):
		GameState.game_ended.connect(_on_game_ended)
	if not GameState.hud_dirty.is_connected(_on_hud_dirty):
		GameState.hud_dirty.connect(_on_hud_dirty)

	var vp: Viewport = get_viewport()
	if vp != null and not vp.size_changed.is_connected(_apply_responsive_layout):
		vp.size_changed.connect(_apply_responsive_layout)

	update_mute_label(GameState.muted)
	update_preview_morph_label(GameState.preview_flight)
	refresh_roster_selection()
	_sync_mode_buttons()
	_sync_quality_dropdown()
	_apply_responsive_layout()

	show_menu()


func _exit_tree() -> void:
	if GameState.callout_requested.is_connected(_on_callout_requested):
		GameState.callout_requested.disconnect(_on_callout_requested)
	if GameState.comms_requested.is_connected(_on_comms_requested):
		GameState.comms_requested.disconnect(_on_comms_requested)
	if GameState.damage_flash_requested.is_connected(_on_damage_flash_requested):
		GameState.damage_flash_requested.disconnect(_on_damage_flash_requested)
	if GameState.game_ended.is_connected(_on_game_ended):
		GameState.game_ended.disconnect(_on_game_ended)
	if GameState.hud_dirty.is_connected(_on_hud_dirty):
		GameState.hud_dirty.disconnect(_on_hud_dirty)


func _process(delta: float) -> void:
	var dt: float = clampf(delta, 0.0, 0.1)
	var player: Node3D = GameState.player
	var in_play: bool = _hud_active and GameState.screen == "playing"

	if _combat_overlay != null:
		_combat_overlay.step_overlay(dt, in_play, player)

	if in_play:
		_update_combat_readouts(player)
		if _radar_view != null:
			_radar_view.step_radar(dt, player)

		# Update flight-only climb buttons
		var in_flight: bool = player != null and is_instance_valid(player) and _read_bool_any(player, [&"in_flight", &"is_flight"], false)
		if _touch_climb_up != null:
			_touch_climb_up.visible = _touch_visible and in_flight
		if _touch_climb_dn != null:
			_touch_climb_dn.visible = _touch_visible and in_flight
		if not in_flight and (_touch_climb_up_held or _touch_climb_dn_held):
			_touch_climb_up_held = false
			_touch_climb_dn_held = false
			GameState.touch_input["climb"] = 0.0

	# Callout banner decay
	if _callout_timer > 0.0:
		_callout_timer = maxf(0.0, _callout_timer - dt)
		if _callout_panel != null:
			var t_in: float = clampf((_callout_total - _callout_timer) / 0.18, 0.0, 1.0)
			var t_out: float = clampf(_callout_timer / 0.45, 0.0, 1.0)
			_callout_panel.modulate.a = minf(t_in, t_out)
			_callout_panel.visible = _callout_timer > 0.01

	# Comms typewriter + portrait animation
	if _comms_active and _comms_panel != null:
		var total_len: float = float(_comms_full_text.length())
		var talking: bool = _comms_revealed < total_len
		if talking:
			_comms_revealed = minf(total_len, _comms_revealed + dt * 46.0)
			_comms_text_lbl.text = _comms_full_text.substr(0, int(ceil(_comms_revealed)))
		else:
			_comms_hold_timer -= dt
			if _comms_hold_timer <= 0.0:
				_comms_active = false
				_comms_panel.visible = false
		if _comms_panel.visible and _comms_portrait != null:
			_comms_portrait.step_portrait(dt, talking)
			if not talking and _comms_hold_timer < 0.45:
				_comms_panel.modulate.a = clampf(_comms_hold_timer / 0.45, 0.0, 1.0)
			else:
				_comms_panel.modulate.a = 1.0


# =============================================================================
# PUBLIC API
# =============================================================================

func show_menu() -> void:
	_hud_active = false
	_reset_all_touch()
	_menu_root.visible = true
	_hud_root.visible = false
	_touch_root.visible = false
	_combat_overlay.visible = false
	_pause_backdrop.visible = false
	_end_backdrop.visible = false
	_comms_active = false
	if _comms_panel != null:
		_comms_panel.visible = false
	refresh_roster_selection()
	_sync_mode_buttons()
	_sync_quality_dropdown()
	update_preview_morph_label(GameState.preview_flight)
	_apply_responsive_layout()


func show_hud() -> void:
	_hud_active = true
	_menu_root.visible = false
	_hud_root.visible = true
	_combat_overlay.visible = true
	_pause_backdrop.visible = false
	_end_backdrop.visible = false
	_touch_root.visible = _touch_visible
	_update_touch_button_label()
	_sync_weapon_dock_static()
	_update_header_counters()
	_apply_responsive_layout()


func show_end(victory: bool) -> void:
	_hud_active = false
	_reset_all_touch()
	_menu_root.visible = false
	_hud_root.visible = false
	_touch_root.visible = false
	_combat_overlay.visible = false
	_pause_backdrop.visible = false
	_end_backdrop.visible = true

	if victory:
		_end_title_lbl.text = "CAMPEÃO STAR METAL V8!"
		_end_title_lbl.add_theme_color_override("font_color", COL_AMBER_LIGHT)
		_end_sub_lbl.text = "A arena caiu aos seus pés — motor V8 e asas G-Diffuser lendários!"
	else:
		_end_title_lbl.text = "TOTALLED!"
		_end_title_lbl.add_theme_color_override("font_color", COL_RED)
		_end_sub_lbl.text = "Seu veículo virou sucata em chamas. Hora de voltar para a pista."

	_end_score_val.text = str(GameState.score)
	_end_kills_val.text = str(GameState.kills)
	_end_wave_val.text = str(GameState.wave)


func toggle_pause_modal(open_modal: bool, from_gameplay: bool = true) -> void:
	_pause_from_gameplay = from_gameplay
	_pause_backdrop.visible = open_modal
	if open_modal:
		_reset_all_touch()
		_pause_title_lbl.text = "PAUSA & CONTROLES" if from_gameplay else "CONTROLES & DICAS"
		_pause_resume_btn.text = "CONTINUAR" if from_gameplay else "FECHAR"
		_pause_hangar_btn.visible = from_gameplay
		if from_gameplay:
			_touch_root.visible = false
	else:
		if from_gameplay and _hud_active:
			_touch_root.visible = _touch_visible
	if from_gameplay:
		pause_changed.emit(open_modal)


func set_radar_hz(hz: float) -> void:
	_radar_hz = clampf(hz, 4.0, 60.0)
	if _radar_view != null:
		_radar_view.set_hz(_radar_hz)


func update_mute_label(muted: bool) -> void:
	var txt: String = "SOM: OFF" if muted else "SOM: ON"
	if _menu_mute_btn != null:
		_menu_mute_btn.text = txt
		_style_button(_menu_mute_btn, COL_RED if muted else COL_AMBER, false)
	if _hud_mute_btn != null:
		_hud_mute_btn.text = "MUDO" if muted else "SOM"
		_style_button(_hud_mute_btn, COL_RED if muted else COL_AMBER, false)


func update_preview_morph_label(in_flight: bool) -> void:
	if _menu_morph_btn != null:
		_menu_morph_btn.text = "VER EM CARRO" if in_flight else "VER EM NAVE"
		_style_button(_menu_morph_btn, COL_CYAN if in_flight else COL_AMBER, false)


func refresh_roster_selection() -> void:
	var sel: int = clampi(GameState.selected_roster_idx, 0, GameState.ROSTER.size() - 1)
	for i: int in range(_menu_card_panels.size()):
		var is_sel: bool = (i == sel)
		var spec: Dictionary = GameState.ROSTER[i]
		var accent: Color = spec.get("accent_color", COL_AMBER) as Color
		var border_col: Color = COL_AMBER_LIGHT if is_sel else Color(0.55, 0.36, 0.18, 0.50)
		var bg_col: Color = Color(0.16, 0.105, 0.062, 0.94) if is_sel else Color(0.082, 0.058, 0.043, 0.86)
		var sb: StyleBoxFlat = _make_box(bg_col, border_col, 3 if is_sel else 1, 6)
		sb.content_margin_left = 10.0
		sb.content_margin_right = 10.0
		sb.content_margin_top = 8.0
		sb.content_margin_bottom = 8.0
		if is_sel:
			sb.shadow_color = Color(accent.r * 0.4 + 0.6, 0.55, 0.12, 0.38)
			sb.shadow_size = 6
		_menu_card_panels[i].add_theme_stylebox_override("panel", sb)
	_sync_weapon_dock_static()


# =============================================================================
# GAMESTATE SIGNAL HANDLERS
# =============================================================================

func _on_callout_requested(text: String) -> void:
	if _callout_lbl == null or _callout_panel == null:
		return
	_callout_lbl.text = text.to_upper()
	_callout_total = 2.6
	_callout_timer = _callout_total
	_callout_panel.visible = true
	_callout_panel.modulate.a = 1.0


func _on_comms_requested(speaker: String, text: String, is_enemy: bool, avatar: String) -> void:
	if _comms_panel == null or not _hud_active:
		return
	_comms_is_enemy = is_enemy
	_comms_full_text = text
	_comms_revealed = 0.0
	_comms_hold_timer = 3.6
	_comms_active = true
	_comms_speaker_lbl.text = speaker.to_upper()
	_comms_speaker_lbl.add_theme_color_override("font_color", COL_RED if is_enemy else COL_CYAN)
	_comms_text_lbl.text = ""
	var border_col: Color = COL_RED if is_enemy else COL_CYAN
	_comms_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN_DEEP, border_col, 2, 6))
	_comms_portrait.configure(avatar, is_enemy)
	_comms_panel.visible = true
	_comms_panel.modulate.a = 1.0


func _on_damage_flash_requested(color: Color, alpha: float) -> void:
	if _combat_overlay != null:
		_combat_overlay.trigger_flash(color, alpha)


func _on_game_ended(victory: bool) -> void:
	show_end(victory)


func _on_hud_dirty() -> void:
	_update_header_counters()
	refresh_roster_selection()


# =============================================================================
# UI CONSTRUCTION
# =============================================================================

func _build_root() -> void:
	_root = Control.new()
	_root.name = "HudRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)


func _build_combat_overlay() -> void:
	_combat_overlay = CombatOverlay.new()
	_combat_overlay.name = "CombatOverlay"
	_combat_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_combat_overlay)


func _build_hangar_menu() -> void:
	_menu_root = MarginContainer.new()
	_menu_root.name = "HangarOverlay"
	_menu_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_menu_root)

	var outer_v: VBoxContainer = VBoxContainer.new()
	outer_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_v.add_theme_constant_override("separation", 8)
	_menu_root.add_child(outer_v)

	# --- TOP BAR ---
	var top_bar: HBoxContainer = HBoxContainer.new()
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_bar.add_theme_constant_override("separation", 10)
	outer_v.add_child(top_bar)

	var title_panel: PanelContainer = PanelContainer.new()
	title_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var title_sb: StyleBoxFlat = _make_box(COL_OBSIDIAN, COL_AMBER_DARK, 2, 6)
	title_sb.content_margin_left = 14
	title_sb.content_margin_right = 14
	title_sb.content_margin_top = 6
	title_sb.content_margin_bottom = 6
	title_panel.add_theme_stylebox_override("panel", title_sb)
	top_bar.add_child(title_panel)

	var title_box: VBoxContainer = VBoxContainer.new()
	title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_theme_constant_override("separation", 0)
	title_panel.add_child(title_box)

	var title_lbl: Label = _make_label("STAR METAL V8", 28, COL_AMBER_LIGHT)
	title_box.add_child(title_lbl)
	var sub_lbl: Label = _make_label("COMBATE VEICULAR 3D  ·  CARRO MUSCLE × NAVE G-DIFFUSER", 11, COL_TEXT_DIM)
	title_box.add_child(sub_lbl)

	var top_spacer: Control = Control.new()
	top_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_bar.add_child(top_spacer)

	var top_btns: HBoxContainer = HBoxContainer.new()
	top_btns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_btns.alignment = BoxContainer.ALIGNMENT_END
	top_btns.add_theme_constant_override("separation", 6)
	top_bar.add_child(top_btns)

	_menu_mute_btn = _make_action_btn("SOM: ON", COL_AMBER)
	_menu_mute_btn.pressed.connect(func() -> void: mute_toggled.emit())
	top_btns.add_child(_menu_mute_btn)

	_menu_fs_btn = _make_action_btn("TELA CHEIA", COL_AMBER)
	_menu_fs_btn.pressed.connect(func() -> void: fullscreen_toggled.emit())
	top_btns.add_child(_menu_fs_btn)

	_menu_ctrl_btn = _make_action_btn("CONTROLES", COL_CYAN)
	_menu_ctrl_btn.pressed.connect(func() -> void: toggle_pause_modal(true, false))
	top_btns.add_child(_menu_ctrl_btn)

	# --- WIDE-OPEN CENTER SPACER WITH MIDDLE-RIGHT MORPH TOGGLE ---
	var mid_area: Control = Control.new()
	mid_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer_v.add_child(mid_area)

	_menu_morph_btn = _make_action_btn("VER EM NAVE", COL_CYAN)
	_menu_morph_btn.anchor_left = 1.0
	_menu_morph_btn.anchor_right = 1.0
	_menu_morph_btn.anchor_top = 0.5
	_menu_morph_btn.anchor_bottom = 0.5
	_menu_morph_btn.offset_left = -156.0
	_menu_morph_btn.offset_right = -4.0
	_menu_morph_btn.offset_top = -21.0
	_menu_morph_btn.offset_bottom = 21.0
	_menu_morph_btn.pressed.connect(func() -> void: preview_morph_toggled.emit())
	mid_area.add_child(_menu_morph_btn)

	# --- BOTTOM DOCK (4 Vehicle Cards + Mode/Quality/Launch + Quick-Keys) ---
	var dock_v: VBoxContainer = VBoxContainer.new()
	dock_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dock_v.add_theme_constant_override("separation", 6)
	outer_v.add_child(dock_v)

	_menu_card_grid = HBoxContainer.new()
	_menu_card_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menu_card_grid.add_theme_constant_override("separation", 8)
	dock_v.add_child(_menu_card_grid)

	_build_roster_cards()

	# Bottom control strip: Mode | Quality | Quick keys | LAUNCH
	var bar_panel: PanelContainer = PanelContainer.new()
	var bp_sb: StyleBoxFlat = _make_box(COL_OBSIDIAN_DEEP, COL_BORDER_DIM, 1, 6)
	bp_sb.content_margin_left = 12.0
	bp_sb.content_margin_right = 12.0
	bp_sb.content_margin_top = 7.0
	bp_sb.content_margin_bottom = 7.0
	bar_panel.add_theme_stylebox_override("panel", bp_sb)
	dock_v.add_child(bar_panel)

	var bar_v: VBoxContainer = VBoxContainer.new()
	bar_v.add_theme_constant_override("separation", 4)
	bar_panel.add_child(bar_v)

	var ctrl_row: HFlowContainer = HFlowContainer.new()
	ctrl_row.add_theme_constant_override("h_separation", 10)
	ctrl_row.add_theme_constant_override("v_separation", 6)
	bar_v.add_child(ctrl_row)

	var mode_wrap: HBoxContainer = HBoxContainer.new()
	mode_wrap.add_theme_constant_override("separation", 4)
	ctrl_row.add_child(mode_wrap)

	_mode_tourn_btn = _make_action_btn("TORNEIO", COL_AMBER)
	_mode_tourn_btn.pressed.connect(func() -> void: _on_select_mode("tournament"))
	mode_wrap.add_child(_mode_tourn_btn)

	_mode_endless_btn = _make_action_btn("CAOS INFINITO", COL_AMBER)
	_mode_endless_btn.pressed.connect(func() -> void: _on_select_mode("endless"))
	mode_wrap.add_child(_mode_endless_btn)

	var qual_wrap: HBoxContainer = HBoxContainer.new()
	qual_wrap.add_theme_constant_override("separation", 6)
	ctrl_row.add_child(qual_wrap)

	var q_lbl: Label = _make_label("GRÁFICOS:", 11, COL_TEXT_DIM)
	qual_wrap.add_child(q_lbl)

	_quality_opt = OptionButton.new()
	_quality_opt.custom_minimum_size = Vector2(96.0, 32.0)
	for q_label: String in QUALITY_LABELS:
		_quality_opt.add_item(q_label)
	_style_button(_quality_opt, COL_AMBER, false)
	var q_popup: PopupMenu = _quality_opt.get_popup()
	if q_popup != null:
		q_popup.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN_DEEP, COL_AMBER, 1, 4))
		q_popup.add_theme_stylebox_override("hover", _make_box(Color(0.28, 0.17, 0.06, 0.96), COL_AMBER_LIGHT, 1, 3))
		q_popup.add_theme_color_override("font_color", COL_TEXT)
		q_popup.add_theme_color_override("font_hover_color", COL_AMBER_LIGHT)
	_quality_opt.item_selected.connect(_on_quality_selected)
	qual_wrap.add_child(_quality_opt)

	var flex_spacer: Control = Control.new()
	flex_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flex_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl_row.add_child(flex_spacer)

	_launch_btn = _make_action_btn("INICIAR COMBATE", COL_AMBER_LIGHT)
	_launch_btn.custom_minimum_size = Vector2(210.0, 40.0)
	_launch_btn.add_theme_font_size_override("font_size", 15)
	_style_button(_launch_btn, COL_AMBER_LIGHT, true)
	_launch_btn.pressed.connect(func() -> void: launch_requested.emit())
	ctrl_row.add_child(_launch_btn)

	_key_strip_lbl = _make_label(KEY_STRIP_TEXT, 10, COL_TEXT_DIM)
	_key_strip_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_key_strip_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bar_v.add_child(_key_strip_lbl)


func _build_roster_cards() -> void:
	_menu_card_panels.clear()
	_menu_card_btns.clear()

	for i: int in range(GameState.ROSTER.size()):
		var spec: Dictionary = GameState.ROSTER[i]
		var card_panel: PanelContainer = PanelContainer.new()
		card_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card_panel.mouse_filter = Control.MOUSE_FILTER_STOP
		card_panel.custom_minimum_size = Vector2(180.0, 118.0)

		var vb: VBoxContainer = VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 3)
		card_panel.add_child(vb)

		var hdr: HBoxContainer = HBoxContainer.new()
		hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hdr.add_theme_constant_override("separation", 6)
		vb.add_child(hdr)

		var nm_lbl: Label = _make_label(str(spec.get("name", "V8")), 13, COL_TEXT)
		nm_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hdr.add_child(nm_lbl)

		var accent_c: Color = spec.get("accent_color", COL_AMBER) as Color
		var tag_pill: PanelContainer = PanelContainer.new()
		tag_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag_pill.add_theme_stylebox_override("panel", _make_box(Color(accent_c.r * 0.3, accent_c.g * 0.3, accent_c.b * 0.3, 0.85), accent_c, 1, 3))
		var tag_lbl: Label = _make_label(str(spec.get("tag", "")), 9, COL_TEXT)
		tag_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag_pill.add_child(tag_lbl)
		hdr.add_child(tag_pill)

		var desc_lbl: Label = _make_label(str(spec.get("desc", "")), 10, COL_TEXT_DIM)
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_lbl.clip_text = false
		desc_lbl.custom_minimum_size = Vector2(0.0, 28.0)
		vb.add_child(desc_lbl)

		var spec_lbl: Label = _make_label("ESP: %s" % str(spec.get("special_name", "")), 10, COL_AMBER_LIGHT)
		vb.add_child(spec_lbl)

		var stats: Dictionary = spec.get("stats", {}) as Dictionary
		var bars_h: HBoxContainer = HBoxContainer.new()
		bars_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bars_h.add_theme_constant_override("separation", 6)
		vb.add_child(bars_h)
		bars_h.add_child(_make_stat_mini("VEL", float(stats.get("speed", 75)), COL_CYAN))
		bars_h.add_child(_make_stat_mini("BLIN", float(stats.get("armor", 75)), COL_GREEN))
		bars_h.add_child(_make_stat_mini("POD", float(stats.get("power", 75)), COL_AMBER))

		# Overlay click-capture button so whole card is effortlessly clickable/tappable
		var click_btn: Button = Button.new()
		click_btn.flat = true
		click_btn.focus_mode = Control.FOCUS_NONE
		click_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var empty_sb: StyleBoxEmpty = StyleBoxEmpty.new()
		click_btn.add_theme_stylebox_override("normal", empty_sb)
		click_btn.add_theme_stylebox_override("hover", _make_box(Color(1.0, 0.8, 0.4, 0.06), Color.TRANSPARENT, 0, 5))
		click_btn.add_theme_stylebox_override("pressed", _make_box(Color(1.0, 0.8, 0.4, 0.14), Color.TRANSPARENT, 0, 5))
		click_btn.add_theme_stylebox_override("focus", empty_sb)
		var card_idx: int = i
		click_btn.pressed.connect(func() -> void: _on_select_vehicle(card_idx))
		card_panel.add_child(click_btn)

		_menu_card_panels.append(card_panel)
		_menu_card_btns.append(click_btn)
		_menu_card_grid.add_child(card_panel)


func _build_combat_hud() -> void:
	_hud_root = MarginContainer.new()
	_hud_root.name = "CombatHud"
	_hud_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hud_root)

	var main_v: VBoxContainer = VBoxContainer.new()
	main_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_v.add_theme_constant_override("separation", 6)
	_hud_root.add_child(main_v)

	# === TOP ROW: Vitals (L) | Match Telemetry + Boss + Callout (C) | Buttons + Radar (R) ===
	var top_row: HBoxContainer = HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.add_theme_constant_override("separation", 8)
	main_v.add_child(top_row)

	# Top-Left: Vitals
	_vitals_panel = PanelContainer.new()
	_vitals_panel.custom_minimum_size = Vector2(214.0, 0.0)
	_vitals_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_vitals_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN, COL_BORDER_DIM, 1, 6))
	top_row.add_child(_vitals_panel)

	var vit_v: VBoxContainer = VBoxContainer.new()
	vit_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vit_v.add_theme_constant_override("separation", 4)
	_vitals_panel.add_child(vit_v)

	_mode_badge_btn = _make_action_btn("CARRO V8", COL_AMBER)
	_mode_badge_btn.custom_minimum_size = Vector2(0.0, 26.0)
	_mode_badge_btn.add_theme_font_size_override("font_size", 11)
	_mode_badge_btn.pressed.connect(func() -> void: action_triggered.emit(&"transform"))
	vit_v.add_child(_mode_badge_btn)

	_shield_bar = _make_bar_row(vit_v, "ESCUDO", COL_GREEN)
	_turbo_bar = _make_bar_row(vit_v, "TURBO", COL_AMBER)
	_special_bar = _make_bar_row(vit_v, "ESPECIAL", COL_CYAN)

	var telem_h: HBoxContainer = HBoxContainer.new()
	telem_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vit_v.add_child(telem_h)
	_telem_lbl = _make_label("0 km/h", 11, COL_AMBER_LIGHT)
	_telem_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	telem_h.add_child(_telem_lbl)
	_fps_lbl = _make_label("60 FPS", 10, COL_TEXT_DIM)
	telem_h.add_child(_fps_lbl)

	# Top-Center: Stats, Boss HP, Callout
	var center_v: VBoxContainer = VBoxContainer.new()
	center_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center_v.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	center_v.add_theme_constant_override("separation", 5)
	_comms_top_host = center_v
	top_row.add_child(center_v)

	var stats_panel: PanelContainer = PanelContainer.new()
	stats_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	stats_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN, COL_BORDER_DIM, 1, 6))
	center_v.add_child(stats_panel)

	var stats_h: HBoxContainer = HBoxContainer.new()
	stats_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats_h.add_theme_constant_override("separation", 14)
	stats_panel.add_child(stats_h)

	_wave_lbl = _make_label("ONDA 1", 12, COL_AMBER_LIGHT)
	_rivals_lbl = _make_label("RIVAIS 0", 12, COL_RED)
	_score_lbl = _make_label("PONTOS 0", 12, COL_TEXT)
	_combo_lbl = _make_label("COMBO x1", 12, COL_TEXT_DIM)
	stats_h.add_child(_wave_lbl)
	stats_h.add_child(_rivals_lbl)
	stats_h.add_child(_score_lbl)
	stats_h.add_child(_combo_lbl)

	_boss_panel = PanelContainer.new()
	_boss_panel.visible = false
	_boss_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_boss_panel.custom_minimum_size = Vector2(300.0, 0.0)
	_boss_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN_DEEP, COL_RED, 2, 5))
	center_v.add_child(_boss_panel)

	var boss_v: VBoxContainer = VBoxContainer.new()
	boss_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	boss_v.add_theme_constant_override("separation", 2)
	_boss_panel.add_child(boss_v)
	_boss_name_lbl = _make_label("DARK MINION CARRIER", 11, COL_AMBER_LIGHT)
	_boss_name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	boss_v.add_child(_boss_name_lbl)
	_boss_bar = ProgressBar.new()
	_boss_bar.show_percentage = false
	_boss_bar.custom_minimum_size = Vector2(0.0, 10.0)
	_style_progress_bar(_boss_bar, COL_RED)
	boss_v.add_child(_boss_bar)

	_callout_panel = PanelContainer.new()
	_callout_panel.visible = false
	_callout_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_callout_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_callout_panel.add_theme_stylebox_override("panel", _make_box(Color(0.16, 0.08, 0.03, 0.86), COL_AMBER_LIGHT, 2, 5))
	center_v.add_child(_callout_panel)
	_callout_lbl = _make_label("", 15, COL_AMBER_LIGHT)
	_callout_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_callout_panel.add_child(_callout_lbl)

	# Top-Right: Quick action buttons + Radar
	var right_v: VBoxContainer = VBoxContainer.new()
	right_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_v.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	right_v.add_theme_constant_override("separation", 6)
	top_row.add_child(right_v)

	var tr_btns: HBoxContainer = HBoxContainer.new()
	tr_btns.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr_btns.alignment = BoxContainer.ALIGNMENT_END
	tr_btns.add_theme_constant_override("separation", 4)
	right_v.add_child(tr_btns)

	_hud_mute_btn = _make_compact_btn("SOM", COL_AMBER)
	_hud_mute_btn.pressed.connect(func() -> void: mute_toggled.emit())
	tr_btns.add_child(_hud_mute_btn)

	_hud_touch_btn = _make_compact_btn("TOUCH", COL_CYAN)
	_hud_touch_btn.pressed.connect(_on_toggle_touch_pressed)
	tr_btns.add_child(_hud_touch_btn)

	_hud_fs_btn = _make_compact_btn("TELA", COL_AMBER)
	_hud_fs_btn.pressed.connect(func() -> void: fullscreen_toggled.emit())
	tr_btns.add_child(_hud_fs_btn)

	_hud_pause_btn = _make_compact_btn("PAUSA", COL_AMBER_LIGHT)
	_hud_pause_btn.pressed.connect(func() -> void: pause_changed.emit(true))
	tr_btns.add_child(_hud_pause_btn)

	_radar_frame = PanelContainer.new()
	_radar_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_radar_frame.size_flags_horizontal = Control.SIZE_SHRINK_END
	var rf_sb: StyleBoxFlat = _make_box(Color(0.055, 0.04, 0.03, 0.65), COL_BORDER_DIM, 1, 70)
	rf_sb.content_margin_left = 4.0
	rf_sb.content_margin_right = 4.0
	rf_sb.content_margin_top = 4.0
	rf_sb.content_margin_bottom = 4.0
	_radar_frame.add_theme_stylebox_override("panel", rf_sb)
	right_v.add_child(_radar_frame)

	_radar_view = RadarView.new()
	_radar_view.custom_minimum_size = Vector2(128.0, 128.0)
	_radar_view.set_hz(_radar_hz)
	_radar_frame.add_child(_radar_view)

	# === MIDDLE SPACER ===
	var mid_sp: Control = Control.new()
	mid_sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_v.add_child(mid_sp)

	# === BOTTOM ROW: Weapon Dock (L) | Radio Comms (R) ===
	var bot_row: HBoxContainer = HBoxContainer.new()
	bot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bot_row.add_theme_constant_override("separation", 10)
	_comms_bot_host = bot_row
	main_v.add_child(bot_row)

	# Bottom-Left: Weapon Dock
	_weapon_dock = HBoxContainer.new()
	_weapon_dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapon_dock.size_flags_vertical = Control.SIZE_SHRINK_END
	_weapon_dock.add_theme_constant_override("separation", 6)
	bot_row.add_child(_weapon_dock)

	var l_slot: Dictionary = _make_weapon_slot("ESPAÇO", "Lasers", COL_CYAN)
	_wpn_laser_lbl = l_slot["sub"] as Label
	_weapon_dock.add_child(l_slot["panel"] as PanelContainer)

	var sec_slot: Dictionary = _make_weapon_slot("E / X", "Míssil", COL_RED)
	_wpn_sec_panel = sec_slot["panel"] as PanelContainer
	_wpn_sec_lbl = sec_slot["title"] as Label
	_wpn_sec_sub = sec_slot["sub"] as Label
	_weapon_dock.add_child(_wpn_sec_panel)

	var sp_slot: Dictionary = _make_weapon_slot("F", "Especial", COL_AMBER_LIGHT)
	_wpn_spec_panel = sp_slot["panel"] as PanelContainer
	_wpn_spec_lbl = sp_slot["title"] as Label
	_wpn_spec_sub = sp_slot["sub"] as Label
	_weapon_dock.add_child(_wpn_spec_panel)

	var nv_slot: Dictionary = _make_weapon_slot("B / G", "Bomba Nova", COL_AMBER)
	_wpn_nova_lbl = nv_slot["title"] as Label
	_wpn_nova_sub = nv_slot["sub"] as Label
	_weapon_dock.add_child(nv_slot["panel"] as PanelContainer)

	var bot_sp: Control = Control.new()
	bot_sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bot_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot_row.add_child(bot_sp)

	# Bottom-Right: Star Fox Radio Comms Box
	_comms_panel = PanelContainer.new()
	_comms_panel.visible = false
	_comms_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_comms_panel.custom_minimum_size = Vector2(310.0, 74.0)
	_comms_panel.size_flags_vertical = Control.SIZE_SHRINK_END
	_comms_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN_DEEP, COL_CYAN, 2, 6))
	bot_row.add_child(_comms_panel)

	var c_h: HBoxContainer = HBoxContainer.new()
	c_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c_h.add_theme_constant_override("separation", 10)
	_comms_panel.add_child(c_h)

	var port_frame: PanelContainer = PanelContainer.new()
	port_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pf_sb: StyleBoxFlat = _make_box(Color(0.03, 0.03, 0.03, 1.0), COL_BORDER_DIM, 1, 3)
	pf_sb.content_margin_left = 2.0
	pf_sb.content_margin_right = 2.0
	pf_sb.content_margin_top = 2.0
	pf_sb.content_margin_bottom = 2.0
	port_frame.add_theme_stylebox_override("panel", pf_sb)
	c_h.add_child(port_frame)

	_comms_portrait = PilotPortrait.new()
	port_frame.add_child(_comms_portrait)

	var c_v: VBoxContainer = VBoxContainer.new()
	c_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c_v.add_theme_constant_override("separation", 2)
	c_h.add_child(c_v)

	_comms_speaker_lbl = _make_label("FOX-78", 11, COL_CYAN)
	c_v.add_child(_comms_speaker_lbl)
	_comms_text_lbl = _make_label("", 12, COL_TEXT)
	_comms_text_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_comms_text_lbl.custom_minimum_size = Vector2(210.0, 38.0)
	c_v.add_child(_comms_text_lbl)


func _build_touch_controls() -> void:
	_touch_root = Control.new()
	_touch_root.name = "MobileTouchLayer"
	_touch_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_touch_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_touch_root.visible = false
	_root.add_child(_touch_root)

	# Left floating multi-touch analog joystick zone
	_joystick = FloatingAnalogStick.new()
	_joystick.name = "FloatingJoystick"
	_touch_root.add_child(_joystick)

	# Right ergonomic thumb action cluster
	_touch_right_cluster = Control.new()
	_touch_right_cluster.name = "TouchActionPad"
	_touch_right_cluster.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_touch_root.add_child(_touch_right_cluster)

	_touch_buttons.clear()
	_add_touch_btn("TIRO", COL_CYAN, &"", "fire", Vector2(180.0, 126.0), Vector2(78.0, 78.0), 14)
	_add_touch_btn("MÍSSIL", COL_RED, &"", "alt_fire", Vector2(104.0, 152.0), Vector2(62.0, 62.0), 11)
	_add_touch_btn("TURBO", COL_AMBER, &"", "boost", Vector2(104.0, 80.0), Vector2(60.0, 60.0), 11)
	_add_touch_btn("V8/JET", COL_CYAN, &"transform", "", Vector2(190.0, 48.0), Vector2(60.0, 60.0), 10)
	_add_touch_btn("ROLL", COL_AMBER_LIGHT, &"roll_smart", "", Vector2(36.0, 118.0), Vector2(54.0, 54.0), 11)
	_add_touch_btn("180°", COL_AMBER_LIGHT, &"somersault", "", Vector2(36.0, 180.0), Vector2(52.0, 52.0), 11)
	_add_touch_btn("ESP.", COL_AMBER_LIGHT, &"special", "", Vector2(114.0, 12.0), Vector2(54.0, 54.0), 11)
	_add_touch_btn("BOMBA", COL_RED, &"nova_bomb", "", Vector2(44.0, 52.0), Vector2(54.0, 54.0), 10)

	_touch_climb_up = _add_touch_btn("SUBIR", COL_CYAN, &"", "climb_up", Vector2(-36.0, 58.0), Vector2(56.0, 56.0), 10)
	_touch_climb_dn = _add_touch_btn("DESCER", COL_CYAN, &"", "climb_down", Vector2(-36.0, 126.0), Vector2(56.0, 56.0), 9)
	_touch_climb_up.visible = false
	_touch_climb_dn.visible = false


func _add_touch_btn(lbl: String, col: Color, action: StringName, hold_key: String, pos: Vector2, sz: Vector2, fsize: int) -> TouchActionButton:
	var btn: TouchActionButton = TouchActionButton.new(lbl, col, action, hold_key)
	btn.position = pos
	btn.size = sz
	btn.font_size = fsize
	btn.tapped.connect(_on_touch_action_tapped)
	btn.hold_changed.connect(_on_touch_hold_changed)
	_touch_right_cluster.add_child(btn)
	_touch_buttons.append(btn)
	return btn


func _build_pause_modal() -> void:
	_pause_backdrop = ColorRect.new()
	_pause_backdrop.name = "PauseControlsModal"
	_pause_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_backdrop.color = Color(0.03, 0.02, 0.015, 0.78)
	_pause_backdrop.visible = false
	_root.add_child(_pause_backdrop)

	var center_c: CenterContainer = CenterContainer.new()
	center_c.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_backdrop.add_child(center_c)

	var card: PanelContainer = PanelContainer.new()
	card.custom_minimum_size = Vector2(560.0, 0.0)
	var sb: StyleBoxFlat = _make_box(COL_OBSIDIAN_DEEP, COL_AMBER, 2, 8)
	sb.content_margin_left = 20.0
	sb.content_margin_right = 20.0
	sb.content_margin_top = 18.0
	sb.content_margin_bottom = 18.0
	card.add_theme_stylebox_override("panel", sb)
	center_c.add_child(card)

	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	card.add_child(v)

	_pause_title_lbl = _make_label("PAUSA & CONTROLES", 20, COL_AMBER_LIGHT)
	_pause_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_pause_title_lbl)

	var cols: HBoxContainer = HBoxContainer.new()
	cols.add_theme_constant_override("separation", 20)
	v.add_child(cols)

	# Left column: exact project.godot InputMap bindings
	var keys_v: VBoxContainer = VBoxContainer.new()
	keys_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	keys_v.add_theme_constant_override("separation", 4)
	cols.add_child(keys_v)
	keys_v.add_child(_make_label("COMANDOS", 12, COL_CYAN))
	var key_lines: Array[String] = [
		"WASD / Setas — Mover e virar",
		"TAB / T — Alternar Carro ↔ Nave",
		"ESPAÇO / J / Click — Lasers",
		"E / X / K / Dir. — Míssil / Morteiro / Mina",
		"F — Especial do veículo",
		"Q / Z · C — Barrel Roll Esq. / Dir.",
		"V — Giro 180° (Somersault)",
		"B / G — Bomba Nova",
		"SHIFT — Turbo Boost",
		"R / PgUp / PgDn — Subir / Descer (Nave)",
		"P / ESC — Pausa   ·   M — Som"
	]
	for line: String in key_lines:
		keys_v.add_child(_make_label(line, 11, COL_TEXT))

	# Right column: arena tactical tips
	var tips_v: VBoxContainer = VBoxContainer.new()
	tips_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tips_v.add_theme_constant_override("separation", 5)
	cols.add_child(tips_v)
	tips_v.add_child(_make_label("DICAS DA ARENA", 12, COL_AMBER_LIGHT))
	var tips: Array[String] = [
		"• Tanques explosivos: detone perto dos rivais para explosão em cadeia.",
		"• Torres de radar: derrube para liberar recarga e pontos extras.",
		"• Anéis estelares: atravesse no ar para recuperar escudo e turbo.",
		"• Rampas: salte em turbo para emboscar alvos aéreos.",
		"• Barrel Roll (Q/C) rebate lasers inimigos!"
	]
	for tip: String in tips:
		var t_lbl: Label = _make_label(tip, 11, COL_TEXT_DIM)
		t_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tips_v.add_child(t_lbl)

	var btn_h: HBoxContainer = HBoxContainer.new()
	btn_h.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_h.add_theme_constant_override("separation", 12)
	v.add_child(btn_h)

	_pause_resume_btn = _make_action_btn("CONTINUAR", COL_AMBER_LIGHT)
	_pause_resume_btn.custom_minimum_size = Vector2(160.0, 38.0)
	_style_button(_pause_resume_btn, COL_AMBER_LIGHT, true)
	_pause_resume_btn.pressed.connect(_on_pause_resume_pressed)
	btn_h.add_child(_pause_resume_btn)

	_pause_hangar_btn = _make_action_btn("VOLTAR AO HANGAR", COL_RED)
	_pause_hangar_btn.custom_minimum_size = Vector2(180.0, 38.0)
	_pause_hangar_btn.pressed.connect(func() -> void: return_hangar_requested.emit())
	btn_h.add_child(_pause_hangar_btn)


func _build_end_screen() -> void:
	_end_backdrop = ColorRect.new()
	_end_backdrop.name = "EndScreen"
	_end_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_backdrop.color = Color(0.04, 0.024, 0.016, 0.84)
	_end_backdrop.visible = false
	_root.add_child(_end_backdrop)

	var center_c: CenterContainer = CenterContainer.new()
	center_c.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_backdrop.add_child(center_c)

	var card: PanelContainer = PanelContainer.new()
	card.custom_minimum_size = Vector2(460.0, 0.0)
	var sb: StyleBoxFlat = _make_box(COL_OBSIDIAN_DEEP, COL_AMBER_LIGHT, 2, 8)
	sb.content_margin_left = 24.0
	sb.content_margin_right = 24.0
	sb.content_margin_top = 22.0
	sb.content_margin_bottom = 22.0
	card.add_theme_stylebox_override("panel", sb)
	center_c.add_child(card)

	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	card.add_child(v)

	_end_title_lbl = _make_label("TOTALLED!", 26, COL_RED)
	_end_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_end_title_lbl)

	_end_sub_lbl = _make_label("", 12, COL_TEXT_DIM)
	_end_sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_end_sub_lbl)

	var cards_h: HBoxContainer = HBoxContainer.new()
	cards_h.add_theme_constant_override("separation", 10)
	v.add_child(cards_h)

	_end_score_val = _make_end_stat_card(cards_h, "PONTOS", COL_AMBER_LIGHT)
	_end_kills_val = _make_end_stat_card(cards_h, "ABATES", COL_RED)
	_end_wave_val = _make_end_stat_card(cards_h, "ONDA", COL_CYAN)

	var btns_h: HBoxContainer = HBoxContainer.new()
	btns_h.alignment = BoxContainer.ALIGNMENT_CENTER
	btns_h.add_theme_constant_override("separation", 12)
	v.add_child(btns_h)

	_end_retry_btn = _make_action_btn("JOGAR NOVAMENTE", COL_AMBER_LIGHT)
	_end_retry_btn.custom_minimum_size = Vector2(180.0, 42.0)
	_style_button(_end_retry_btn, COL_AMBER_LIGHT, true)
	_end_retry_btn.pressed.connect(func() -> void: retry_requested.emit())
	btns_h.add_child(_end_retry_btn)

	_end_hangar_btn = _make_action_btn("TROCAR VEÍCULO", COL_CYAN)
	_end_hangar_btn.custom_minimum_size = Vector2(170.0, 42.0)
	_end_hangar_btn.pressed.connect(func() -> void: return_hangar_requested.emit())
	btns_h.add_child(_end_hangar_btn)


# =============================================================================
# RESPONSIVE & SAFE-AREA LAYOUT
# =============================================================================

func _get_safe_margins() -> Dictionary:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var win_sz: Vector2i = DisplayServer.window_get_size()
	var safe: Rect2i = DisplayServer.get_display_safe_area()
	var pad_l: float = 14.0
	var pad_t: float = 12.0
	var pad_r: float = 14.0
	var pad_b: float = 12.0

	if win_sz.x > 0 and win_sz.y > 0 and safe.size.x > 0 and safe.size.y > 0:
		var sx: float = vp.x / float(win_sz.x)
		var sy: float = vp.y / float(win_sz.y)
		pad_l = maxf(pad_l, clampf(float(safe.position.x) * sx, 0.0, 64.0) + 8.0)
		pad_t = maxf(pad_t, clampf(float(safe.position.y) * sy, 0.0, 64.0) + 8.0)
		pad_r = maxf(pad_r, clampf(float(win_sz.x - safe.end.x) * sx, 0.0, 64.0) + 8.0)
		pad_b = maxf(pad_b, clampf(float(win_sz.y - safe.end.y) * sy, 0.0, 64.0) + 8.0)

	return {"l": pad_l, "t": pad_t, "r": pad_r, "b": pad_b}


func _apply_responsive_layout() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var m: Dictionary = _get_safe_margins()
	var ml: int = int(m["l"])
	var mt: int = int(m["t"])
	var mr: int = int(m["r"])
	var mb: int = int(m["b"])
	_is_compact = (vp.x < 920.0 or vp.y > vp.x)

	if _menu_root != null:
		_menu_root.add_theme_constant_override("margin_left", ml)
		_menu_root.add_theme_constant_override("margin_top", mt)
		_menu_root.add_theme_constant_override("margin_right", mr)
		_menu_root.add_theme_constant_override("margin_bottom", mb)

	if _hud_root != null:
		_hud_root.add_theme_constant_override("margin_left", ml)
		_hud_root.add_theme_constant_override("margin_top", mt)
		_hud_root.add_theme_constant_override("margin_right", mr)
		_hud_root.add_theme_constant_override("margin_bottom", mb)

	# Switch hangar cards from 4-wide HBox (desktop) to 2x2 Grid (compact/portrait)
	var want_hbox: bool = not _is_compact
	if _menu_card_grid != null and want_hbox != _menu_cards_hbox_mode:
		_menu_cards_hbox_mode = want_hbox
		var parent_box: Node = _menu_card_grid.get_parent()
		var idx_in_parent: int = _menu_card_grid.get_index()
		for p: PanelContainer in _menu_card_panels:
			_menu_card_grid.remove_child(p)
		parent_box.remove_child(_menu_card_grid)
		_menu_card_grid.queue_free()

		if want_hbox:
			var hb: HBoxContainer = HBoxContainer.new()
			hb.add_theme_constant_override("separation", 8)
			_menu_card_grid = hb
			parent_box.add_child(hb)
		else:
			var vb_grid: VBoxContainer = VBoxContainer.new()
			vb_grid.add_theme_constant_override("separation", 6)
			_menu_card_grid = vb_grid
			parent_box.add_child(vb_grid)
		parent_box.move_child(_menu_card_grid, idx_in_parent)

		if want_hbox:
			for p: PanelContainer in _menu_card_panels:
				p.custom_minimum_size = Vector2(180.0, 118.0)
				_menu_card_grid.add_child(p)
		else:
			var row1: HBoxContainer = HBoxContainer.new()
			row1.add_theme_constant_override("separation", 6)
			var row2: HBoxContainer = HBoxContainer.new()
			row2.add_theme_constant_override("separation", 6)
			_menu_card_grid.add_child(row1)
			_menu_card_grid.add_child(row2)
			for i: int in range(_menu_card_panels.size()):
				var p: PanelContainer = _menu_card_panels[i]
				p.custom_minimum_size = Vector2(140.0, 102.0)
				if i < 2:
					row1.add_child(p)
				else:
					row2.add_child(p)

	if _key_strip_lbl != null:
		_key_strip_lbl.visible = not _is_compact

	if _radar_view != null:
		var r_sz: float = 92.0 if _is_compact else 128.0
		_radar_view.custom_minimum_size = Vector2(r_sz, r_sz)
		if _radar_frame != null:
			var r_sb: StyleBoxFlat = _radar_frame.get_theme_stylebox("panel") as StyleBoxFlat
			if r_sb != null:
				r_sb.corner_radius_top_left = int(r_sz * 0.55)
				r_sb.corner_radius_top_right = int(r_sz * 0.55)
				r_sb.corner_radius_bottom_left = int(r_sz * 0.55)
				r_sb.corner_radius_bottom_right = int(r_sz * 0.55)

	if _vitals_panel != null:
		_vitals_panel.custom_minimum_size = Vector2(158.0 if _is_compact else 214.0, 0.0)

	if _weapon_dock != null:
		_weapon_dock.visible = not _touch_visible

	_sync_comms_anchor()

	# Position floating joystick & right multi-touch pad safely
	if _joystick != null:
		var joy_w: float = clampf(vp.x * 0.36, 170.0, 320.0)
		var joy_h: float = clampf(vp.y * 0.42, 180.0, 270.0)
		_joystick.position = Vector2(float(ml), vp.y - float(mb) - joy_h)
		_joystick.size = Vector2(joy_w, joy_h)

	if _touch_right_cluster != null:
		var pad_w: float = 268.0
		var pad_h: float = 242.0
		_touch_right_cluster.size = Vector2(pad_w, pad_h)
		_touch_right_cluster.position = Vector2(vp.x - float(mr) - pad_w, vp.y - float(mb) - pad_h)


# =============================================================================
# LIVE HUD READOUT UPDATES
# =============================================================================

func _update_header_counters() -> void:
	if _wave_lbl == null:
		return
	_wave_lbl.text = "ONDA %d" % GameState.wave
	var alive_count: int = 0
	for ev: Variant in GameState.enemies:
		if ev is Node3D and is_instance_valid(ev as Node3D):
			if _read_float_any(ev as Node3D, [&"hp", &"health"], 1.0) > 0.0:
				alive_count += 1
	_rivals_lbl.text = "RIVAIS %d" % alive_count
	_score_lbl.text = "PONTOS %d" % GameState.score
	_combo_lbl.text = "COMBO x%d" % maxi(GameState.combo, 1)
	_combo_lbl.add_theme_color_override("font_color", COL_AMBER_LIGHT if GameState.combo > 1 else COL_TEXT_DIM)


func _update_combat_readouts(player: Node3D) -> void:
	_update_header_counters()

	# Boss bar detection
	var boss_node: Node3D = null
	for ev: Variant in GameState.enemies:
		if ev is Node3D and is_instance_valid(ev as Node3D) and _is_boss_node(ev as Node3D):
			if _read_float_any(ev as Node3D, [&"hp", &"health"], 0.0) > 0.0:
				boss_node = ev as Node3D
				break
	if _boss_panel != null:
		_boss_panel.visible = (boss_node != null)
		if boss_node != null:
			var bhp: float = _read_float_any(boss_node, [&"hp", &"health"], 0.0)
			var bmax: float = maxf(_read_float_any(boss_node, [&"max_hp", &"max_health"], 540.0), 1.0)
			_boss_bar.value = clampf(bhp / bmax * 100.0, 0.0, 100.0)
			var phase_txt: String = "  ·  FASE II" if (bhp / bmax < 0.5) else ""
			_boss_name_lbl.text = "%s%s" % [str(GameState.BOSS_SPEC.get("name", "DARK MINION CARRIER")), phase_txt]

	if player == null or not is_instance_valid(player):
		return

	var hp: float = _read_float_any(player, [&"hp", &"shield", &"health"], 100.0)
	var max_hp: float = maxf(_read_float_any(player, [&"max_hp", &"max_shield"], 100.0), 1.0)
	var hp_pct: float = clampf(hp / max_hp * 100.0, 0.0, 100.0)
	_shield_bar.value = hp_pct
	var hp_tier: int = 0 if hp_pct < 30.0 else (1 if hp_pct < 55.0 else 2)
	if hp_tier != _last_shield_tier:
		_last_shield_tier = hp_tier
		_style_progress_bar(_shield_bar, COL_RED if hp_tier == 0 else (COL_AMBER if hp_tier == 1 else COL_GREEN))

	var boost: float = _read_float_any(player, [&"boost", &"turbo", &"boost_energy"], 100.0)
	var max_boost: float = maxf(_read_float_any(player, [&"max_boost", &"max_turbo"], 100.0), 1.0)
	_turbo_bar.value = clampf(boost / max_boost * 100.0, 0.0, 100.0)

	var spec_val: float = _read_float_any(player, [&"special_charge", &"special", &"special_energy"], 0.0)
	var spec_max: float = maxf(_read_float_any(player, [&"max_special_charge", &"max_special"], 100.0), 1.0)
	var spec_pct: float = clampf(spec_val / spec_max * 100.0, 0.0, 100.0)
	_special_bar.value = spec_pct
	var spec_ready_i: int = 1 if spec_pct >= 99.5 else 0
	if spec_ready_i != _last_spec_ready:
		_last_spec_ready = spec_ready_i
		_style_progress_bar(_special_bar, COL_AMBER_LIGHT if spec_ready_i == 1 else COL_CYAN)
		_wpn_spec_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN, COL_AMBER_LIGHT if spec_ready_i == 1 else COL_BORDER_DIM, 2 if spec_ready_i == 1 else 1, 5))

	var in_flight: bool = _read_bool_any(player, [&"in_flight", &"is_flight"], false)
	var mode_i: int = 1 if in_flight else 0
	if mode_i != _last_mode_flight:
		_last_mode_flight = mode_i
		_mode_badge_btn.text = "NAVE ARWING" if in_flight else "CARRO V8"
		_style_button(_mode_badge_btn, COL_CYAN if in_flight else COL_AMBER, false)

	var spd_kmh: int = int(round(_read_speed(player) * 3.2))
	if in_flight:
		_telem_lbl.text = "%d km/h · ALT %dm" % [spd_kmh, int(maxf(0.0, player.global_position.y))]
	else:
		_telem_lbl.text = "%d km/h" % spd_kmh

	var q_idx: int = maxi(QUALITY_IDS.find(GameState.active_quality), 0)
	_fps_lbl.text = "%d FPS · %s" % [int(round(GameState.fps)), QUALITY_LABELS[q_idx].to_upper()]

	# Dynamic secondary / special / nova dock states
	var sec_id: String = _read_str_any(player, [&"secondary_type", &"secondary"], "homing")
	if GameState.SECONDARY_TYPES.has(sec_id):
		var sd: Dictionary = GameState.SECONDARY_TYPES[sec_id] as Dictionary
		if sec_id != _last_sec_id:
			_last_sec_id = sec_id
			_wpn_sec_lbl.text = str(sd.get("name", "Míssil"))
			_wpn_sec_panel.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN, sd.get("color", COL_RED) as Color, 1, 5))
		var ammo: int = -1
		if "ammo" in player:
			var am_v: Variant = player.get(&"ammo")
			if am_v is Dictionary:
				var am_d: Dictionary = am_v as Dictionary
				if am_d.has(sec_id):
					ammo = int(am_d[sec_id])
		if ammo < 0:
			ammo = int(_read_float_any(player, [&"secondary_ammo", &"ammo_secondary"], -1.0))
		_wpn_sec_sub.text = "E/X · x%d" % ammo if ammo >= 0 else "E/X"

	_wpn_spec_sub.text = "F · PRONTO!" if spec_ready_i == 1 else "F · %d%%" % int(spec_pct)

	var bombs: int = int(_read_float_any(player, [&"nova_bombs", &"bombs"], -1.0))
	_wpn_nova_sub.text = "B/G · x%d" % bombs if bombs >= 0 else "B/G"


func _sync_weapon_dock_static() -> void:
	if _wpn_spec_lbl == null:
		return
	var sel: int = clampi(GameState.selected_roster_idx, 0, GameState.ROSTER.size() - 1)
	var spec: Dictionary = GameState.ROSTER[sel]
	_wpn_spec_lbl.text = str(spec.get("special_name", "Especial"))
	_wpn_laser_lbl.text = "ESPAÇO"
	_wpn_nova_lbl.text = "Bomba Nova"


func _sync_mode_buttons() -> void:
	if _mode_tourn_btn == null or _mode_endless_btn == null:
		return
	var is_t: bool = GameState.mode != "endless"
	_style_button(_mode_tourn_btn, COL_AMBER_LIGHT if is_t else COL_BORDER_DIM, is_t)
	_style_button(_mode_endless_btn, COL_AMBER_LIGHT if not is_t else COL_BORDER_DIM, not is_t)


func _sync_quality_dropdown() -> void:
	if _quality_opt == null:
		return
	var idx: int = maxi(QUALITY_IDS.find(GameState.quality), 0)
	_quality_opt.select(idx)


func _update_touch_button_label() -> void:
	if _hud_touch_btn != null:
		_style_button(_hud_touch_btn, COL_CYAN if _touch_visible else COL_BORDER_DIM, _touch_visible)


func _reset_all_touch() -> void:
	if _joystick != null:
		_joystick.reset_state()
	for b: TouchActionButton in _touch_buttons:
		b.reset_state()
	_touch_climb_up_held = false
	_touch_climb_dn_held = false
	GameState.touch_input["throttle"] = 0.0
	GameState.touch_input["turn"] = 0.0
	GameState.touch_input["climb"] = 0.0
	GameState.touch_input["boost"] = false
	GameState.touch_input["fire"] = false
	GameState.touch_input["alt_fire"] = false


# =============================================================================
# CALLBACKS
# =============================================================================

func _on_select_vehicle(idx: int) -> void:
	GameState.selected_roster_idx = idx
	refresh_roster_selection()
	vehicle_selected.emit(idx)


func _on_select_mode(mode_name: String) -> void:
	GameState.mode = mode_name
	_sync_mode_buttons()
	mode_changed.emit(mode_name)


func _on_quality_selected(index: int) -> void:
	var preset: String = QUALITY_IDS[clampi(index, 0, QUALITY_IDS.size() - 1)]
	GameState.quality = preset
	quality_changed.emit(preset)


func _sync_comms_anchor() -> void:
	if _comms_panel == null or _comms_top_host == null or _comms_bot_host == null:
		return
	var target_host: Node = _comms_top_host if _touch_visible else _comms_bot_host
	if _comms_panel.get_parent() != target_host:
		_comms_panel.get_parent().remove_child(_comms_panel)
		target_host.add_child(_comms_panel)
		if _touch_visible:
			_comms_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			_comms_panel.custom_minimum_size = Vector2(280.0, 68.0)
		else:
			_comms_panel.size_flags_horizontal = Control.SIZE_SHRINK_END
			_comms_panel.custom_minimum_size = Vector2(310.0, 74.0)


func set_touch_visible(vis: bool) -> void:
	_touch_visible = vis
	_touch_root.visible = _hud_active and _touch_visible
	if not _touch_visible:
		_reset_all_touch()
	_update_touch_button_label()
	if _weapon_dock != null:
		_weapon_dock.visible = not _touch_visible
	_sync_comms_anchor()


func _on_toggle_touch_pressed() -> void:
	set_touch_visible(not _touch_visible)
	GameState.mobile_controls_toggled.emit(_touch_visible)


func _on_pause_resume_pressed() -> void:
	var was_gameplay: bool = _pause_from_gameplay
	toggle_pause_modal(false, was_gameplay)


func _on_touch_action_tapped(act: StringName) -> void:
	if act == &"roll_smart":
		var turn_val: float = float(GameState.touch_input.get("turn", 0.0))
		action_triggered.emit(&"roll_left" if turn_val < -0.15 else &"roll_right")
	else:
		action_triggered.emit(act)


func _on_touch_hold_changed(key: String, pressed: bool) -> void:
	if key == "climb_up":
		_touch_climb_up_held = pressed
		GameState.touch_input["climb"] = (1.0 if _touch_climb_up_held else 0.0) - (1.0 if _touch_climb_dn_held else 0.0)
	elif key == "climb_down":
		_touch_climb_dn_held = pressed
		GameState.touch_input["climb"] = (1.0 if _touch_climb_up_held else 0.0) - (1.0 if _touch_climb_dn_held else 0.0)
	else:
		GameState.touch_input[key] = pressed


# =============================================================================
# STYLE & WIDGET FACTORY HELPERS
# =============================================================================

func _make_box(bg: Color, border: Color, border_w: int, radius: int) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 5.0
	sb.content_margin_bottom = 5.0
	return sb


func _style_button(btn: Button, accent: Color, solid: bool) -> void:
	var bg_n: Color = Color(accent.r * 0.92, accent.g * 0.62, accent.b * 0.16, 0.96) if solid else COL_OBSIDIAN
	var bg_h: Color = Color(accent.r, minf(accent.g * 0.78 + 0.15, 1.0), accent.b * 0.28 + 0.08, 1.0) if solid else Color(0.18, 0.12, 0.075, 0.94)
	var bg_p: Color = Color(accent.r * 0.76, accent.g * 0.48, accent.b * 0.12, 1.0) if solid else Color(0.24, 0.15, 0.08, 0.96)
	var fg: Color = Color(0.08, 0.05, 0.03, 1.0) if solid else accent
	btn.add_theme_stylebox_override("normal", _make_box(bg_n, accent, 1, 5))
	btn.add_theme_stylebox_override("hover", _make_box(bg_h, COL_AMBER_LIGHT if solid else accent, 2, 5))
	btn.add_theme_stylebox_override("pressed", _make_box(bg_p, COL_AMBER_LIGHT, 2, 5))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_hover_color", fg)
	btn.add_theme_color_override("font_pressed_color", fg)


func _style_progress_bar(bar: ProgressBar, fill_col: Color) -> void:
	var bg: StyleBoxFlat = _make_box(Color(0.05, 0.035, 0.025, 0.90), Color(0.42, 0.30, 0.18, 0.55), 1, 3)
	bg.content_margin_left = 0.0
	bg.content_margin_right = 0.0
	bg.content_margin_top = 0.0
	bg.content_margin_bottom = 0.0
	var fg: StyleBoxFlat = _make_box(fill_col, fill_col.lightened(0.22), 0, 2)
	fg.content_margin_left = 0.0
	fg.content_margin_right = 0.0
	fg.content_margin_top = 0.0
	fg.content_margin_bottom = 0.0
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)


func _make_label(txt: String, fsize: int, col: Color) -> Label:
	var l: Label = Label.new()
	l.text = txt
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", fsize)
	l.add_theme_color_override("font_color", col)
	return l


func _make_action_btn(txt: String, accent: Color) -> Button:
	var b: Button = Button.new()
	b.text = txt
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0.0, 32.0)
	b.add_theme_font_size_override("font_size", 11)
	_style_button(b, accent, false)
	return b


func _make_compact_btn(txt: String, accent: Color) -> Button:
	var b: Button = _make_action_btn(txt, accent)
	b.custom_minimum_size = Vector2(46.0, 28.0)
	b.add_theme_font_size_override("font_size", 10)
	return b


func _make_bar_row(parent: VBoxContainer, label_txt: String, col: Color) -> ProgressBar:
	var row: HBoxContainer = HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var lbl: Label = _make_label(label_txt, 10, COL_TEXT_DIM)
	lbl.custom_minimum_size = Vector2(54.0, 0.0)
	row.add_child(lbl)
	var bar: ProgressBar = ProgressBar.new()
	bar.show_percentage = false
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.custom_minimum_size = Vector2(0.0, 9.0)
	bar.value = 100.0
	_style_progress_bar(bar, col)
	row.add_child(bar)
	return bar


func _make_stat_mini(lbl_txt: String, val: float, col: Color) -> VBoxContainer:
	var v: VBoxContainer = VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 1)
	v.add_child(_make_label(lbl_txt, 9, COL_TEXT_DIM))
	var bar: ProgressBar = ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0.0, 5.0)
	bar.value = clampf(val, 0.0, 100.0)
	_style_progress_bar(bar, col)
	v.add_child(bar)
	return v


func _make_weapon_slot(key_txt: String, title_txt: String, col: Color) -> Dictionary:
	var p: PanelContainer = PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.custom_minimum_size = Vector2(96.0, 44.0)
	p.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN, Color(col.r, col.g, col.b, 0.65), 1, 5))
	var v: VBoxContainer = VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 1)
	p.add_child(v)
	var sub: Label = _make_label(key_txt, 9, col)
	v.add_child(sub)
	var title: Label = _make_label(title_txt, 11, COL_TEXT)
	v.add_child(title)
	return {"panel": p, "title": title, "sub": sub}


func _make_end_stat_card(parent: HBoxContainer, label_txt: String, col: Color) -> Label:
	var p: PanelContainer = PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("panel", _make_box(COL_OBSIDIAN, COL_BORDER_DIM, 1, 6))
	parent.add_child(p)
	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	p.add_child(v)
	var l: Label = _make_label(label_txt, 10, COL_TEXT_DIM)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	var val_lbl: Label = _make_label("0", 22, col)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(val_lbl)
	return val_lbl


# =============================================================================
# DEFENSIVE ENTITY PROPERTY HELPERS (DELEGATED TO EntityRead)
# =============================================================================

static func _read_float_any(obj: Object, keys: Array[StringName], fallback: float) -> float:
	return EntityRead._read_float_any(obj, keys, fallback)


static func _read_bool_any(obj: Object, keys: Array[StringName], fallback: bool) -> bool:
	return EntityRead._read_bool_any(obj, keys, fallback)


static func _read_str_any(obj: Object, keys: Array[StringName], fallback: String) -> String:
	return EntityRead._read_str_any(obj, keys, fallback)


static func _read_speed(player: Node3D) -> float:
	return EntityRead._read_speed(player)


static func _read_max_speed(player: Node3D, in_flight: bool) -> float:
	return EntityRead._read_max_speed(player, in_flight)


static func _is_boss_node(enemy: Node3D) -> bool:
	return EntityRead._is_boss_node(enemy)


static func _read_enemy_name(enemy: Node3D) -> String:
	return EntityRead._read_enemy_name(enemy)
