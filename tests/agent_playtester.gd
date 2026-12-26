extends Node

# =============================================================================
# STAR METAL V8 — AUTONOMOUS AGENT PLAYTESTER HARNESS (Godot 4.8 + Jolt)
# Boots the real game (scenes/main.tscn), drives real gameplay across every
# phase (Hangar -> Car V8 -> Ramp/Drift -> Arwing Flight -> Barrel Roll ->
# Somersault -> Specials/Nova Bomb -> Wave 1..3 Boss -> Pause -> Mobile Layout),
# detects gameplay/physics/UI anomalies automatically, captures real PNG
# screenshots, and writes a structured JSON report for AI agents to analyze.
# =============================================================================

const SCREENSHOT_DIR := "res://tests/screenshots"
const REPORT_PATH := "res://tests/playtest_report.json"

var _main: Node = null
var _anomalies: Array[Dictionary] = []
var _screenshots: Array[String] = []
var _phases: Array[Dictionary] = []
var _metrics_samples: Array[Dictionary] = []
var _max_frame_ms: float = 0.0
var _frame_count: int = 0

func _ready() -> void:
	# Ensure screenshot folder exists
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SCREENSHOT_DIR))
	call_deferred("_run_playtest")

func _log_anomaly(severity: String, area: String, message: String, extra: Dictionary = {}) -> void:
	var item := {
		"severity": severity,
		"area": area,
		"message": message,
		"time": snappedf(Time.get_ticks_msec() / 1000.0, 0.01),
		"extra": extra
	}
	_anomalies.append(item)
	print("[PLAYTEST %s] (%s) %s" % [severity, area, message])

func _record_phase(name_str: String, passed: bool, details: Dictionary) -> void:
	_phases.append({
		"phase": name_str,
		"passed": passed,
		"details": details
	})
	print("[PHASE %s] %s -> %s" % ["PASS" if passed else "FAIL", name_str, JSON.stringify(details)])

func _wait_frames(n: int) -> void:
	for _i in range(n):
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		var dt_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_frame_count += 1
		if dt_ms > _max_frame_ms:
			_max_frame_ms = dt_ms

func _wait_physics(n: int) -> void:
	for _i in range(n):
		await get_tree().physics_frame

func _capture_screenshot(filename: String) -> String:
	await RenderingServer.frame_post_draw
	var vp := get_viewport()
	if vp == null:
		return ""
	var tex := vp.get_texture()
	if tex == null:
		return ""
	var img := tex.get_image()
	if img == null or img.is_empty():
		_log_anomaly("P1", "rendering", "Captured empty screenshot image for " + filename)
		return ""
	var abs_path := ProjectSettings.globalize_path(SCREENSHOT_DIR + "/" + filename)
	var err := img.save_png(abs_path)
	if err != OK:
		_log_anomaly("P1", "rendering", "Failed to save screenshot " + filename, {"err": err})
		return ""
	_screenshots.append(abs_path)
	print("[SCREENSHOT] Saved ", abs_path, " (", img.get_width(), "x", img.get_height(), ")")
	return abs_path

func _sample_metrics(label: String) -> Dictionary:
	var sample := {
		"label": label,
		"fps": snappedf(Performance.get_monitor(Performance.TIME_FPS), 0.1),
		"frame_ms": snappedf(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.01),
		"physics_ms": snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.01),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"physics_active_3d": int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		"orphan_nodes": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"active_quality": GameState.active_quality
	}
	_metrics_samples.append(sample)
	return sample

func _check_vehicle_sanity(v: Node3D, label: String) -> bool:
	if v == null or not is_instance_valid(v):
		_log_anomaly("P0", "physics", "Vehicle missing/invalid during " + label)
		return false
	var pos: Vector3 = v.global_position
	if not pos.is_finite():
		_log_anomaly("P0", "physics", "NaN/Inf vehicle position during " + label)
		return false
	if pos.y < -5.0 or pos.y > 140.0:
		_log_anomaly("P1", "physics", "Vehicle fell through floor or escaped ceiling during " + label, {"y": snappedf(pos.y, 0.01)})
		return false
	if absf(pos.x) > GameState.ARENA_HALF + 8.0 or absf(pos.z) > GameState.ARENA_HALF + 8.0:
		_log_anomaly("P1", "physics", "Vehicle escaped arena bounds during " + label, {"x": snappedf(pos.x, 0.1), "z": snappedf(pos.z, 0.1)})
		return false
	if v is RigidBody3D:
		var vel: Vector3 = (v as RigidBody3D).linear_velocity
		if not vel.is_finite():
			_log_anomaly("P0", "physics", "NaN/Inf velocity during " + label)
			return false
	return true

func _clear_touch_inputs() -> void:
	GameState.touch_input["throttle"] = 0.0
	GameState.touch_input["turn"] = 0.0
	GameState.touch_input["climb"] = 0.0
	GameState.touch_input["boost"] = false
	GameState.touch_input["fire"] = false
	GameState.touch_input["alt_fire"] = false

func _run_playtest() -> void:
	print("=== STAR METAL V8 AUTONOMOUS AGENT PLAYTEST START ===")

	var main_scene: PackedScene = load("res://scenes/main.tscn")
	if main_scene == null:
		_log_anomaly("P0", "boot", "Could not load res://scenes/main.tscn")
		_finish_and_quit(1)
		return

	_main = main_scene.instantiate()
	get_tree().root.add_child(_main)
	await _wait_frames(12)

	# -------------------------------------------------------------------------
	# PHASE 1: HANGAR 3D TURNTABLE & 4-VEHICLE ROSTER + MORPH PREVIEW
	# -------------------------------------------------------------------------
	var hangar_ok := (GameState.screen == "menu")
	if not hangar_ok:
		_log_anomaly("P0", "hangar", "Expected screen='menu' on boot, got " + GameState.screen)

	# Cycle through all 4 vehicles and morph preview
	var roster_shots: Array[String] = ["", "01b_hangar_sweetwing.png", "01c_hangar_coyotev8.png", "01d_hangar_wolfzero.png"]
	for idx in range(GameState.ROSTER.size()):
		_main.call("_on_vehicle_selected", idx)
		await _wait_frames(6)
		if idx > 0 and idx < roster_shots.size():
			await _capture_screenshot(roster_shots[idx])
	_main.call("_on_vehicle_selected", 0)
	await _wait_frames(8)
	await _capture_screenshot("01_hangar_car.png")

	_main.call("_on_preview_morph_toggled")
	await _wait_frames(20)
	await _capture_screenshot("02_hangar_arwing.png")
	_main.call("_on_preview_morph_toggled")
	await _wait_frames(6)

	var m_hangar := _sample_metrics("hangar")
	_record_phase("hangar_roster_and_morph", hangar_ok and GameState.ROSTER.size() == 4, {
		"screen": GameState.screen,
		"vehicles_tested": GameState.ROSTER.size(),
		"draw_calls": m_hangar["draw_calls"]
	})

	# -------------------------------------------------------------------------
	# PHASE 2: CARRO V8 COMBAT — SUSPENSION, DRIFT, RAMP JUMP & LASERS
	# -------------------------------------------------------------------------
	_main.call("_start_match")
	await _wait_physics(15)
	await _wait_frames(6)

	var p: CombatVehicle = GameState.player as CombatVehicle
	var spawn_ok := (p != null and p.alive and GameState.screen == "playing" and GameState.enemies.size() >= 3)
	if not spawn_ok:
		_log_anomaly("P0", "match_start", "Match did not initialize player + enemies cleanly", {
			"screen": GameState.screen,
			"enemies": GameState.enemies.size()
		})

	var start_pos: Vector3 = p.global_position if p != null else Vector3.ZERO
	var max_car_speed: float = 0.0
	var max_car_y: float = 0.0
	var min_grounded: int = 99
	var max_grounded: int = 0
	var shot_lasers := false

	# Drive straight forward with boost toward south jump ramp + fire lasers!
	GameState.touch_input["throttle"] = 1.0
	GameState.touch_input["boost"] = true
	GameState.touch_input["fire"] = true
	for f in range(95):
		await _wait_physics(1)
		if p != null and p.alive:
			var spd := p.linear_velocity.length()
			if spd > max_car_speed:
				max_car_speed = spd
			if p.global_position.y > max_car_y:
				max_car_y = p.global_position.y
			if p.grounded_wheels < min_grounded:
				min_grounded = p.grounded_wheels
			if p.grounded_wheels > max_grounded:
				max_grounded = p.grounded_wheels
			if p.fire_cd > 0.0:
				shot_lasers = true
		if f == 45:
			await _capture_screenshot("03_car_v8_combat.png")

	# Test drifting right turn + secondary missile
	GameState.touch_input["turn"] = 0.85
	GameState.touch_input["boost"] = false
	GameState.touch_input["alt_fire"] = true
	await _wait_physics(30)
	_clear_touch_inputs()

	var moved_dist := start_pos.distance_to(p.global_position) if p != null else 0.0
	if moved_dist < 15.0:
		_log_anomaly("P0", "physics_car", "Player car appears stuck — moved too little", {"dist": snappedf(moved_dist, 0.2)})
	if max_grounded == 0:
		_log_anomaly("P1", "physics_car", "4-raycast suspension never reported grounded wheels")
	if not shot_lasers:
		_log_anomaly("P1", "weapons", "Primary laser fire did not trigger during Car V8 combat")

	var car_sane := _check_vehicle_sanity(p, "car_v8_combat")
	var m_car := _sample_metrics("car_v8_combat")
	_record_phase("car_v8_suspension_and_combat", spawn_ok and car_sane and moved_dist >= 15.0 and max_grounded > 0, {
		"moved_m": snappedf(moved_dist, 0.1),
		"max_speed_ms": snappedf(max_car_speed, 0.1),
		"max_y_m": snappedf(max_car_y, 0.2),
		"max_grounded_wheels": max_grounded,
		"shot_lasers": shot_lasers,
		"draw_calls": m_car["draw_calls"],
		"physics_ms": m_car["physics_ms"]
	})

	# -------------------------------------------------------------------------
	# PHASE 3: NAVE ARWING TRANSFORMATION, BARREL ROLL, SOMERSAULT & SPECIAL
	# -------------------------------------------------------------------------
	var flight_ok := false
	var roll_ok := false
	var somersault_ok := false
	var special_ok := false
	var max_air_y: float = 0.0

	if p != null and p.alive:
		_main.call("_on_action_triggered", &"transform")
		GameState.touch_input["throttle"] = 1.0
		GameState.touch_input["climb"] = 0.85
		GameState.touch_input["boost"] = true
		GameState.touch_input["fire"] = true
		for f in range(55):
			await _wait_physics(1)
			if p.global_position.y > max_air_y:
				max_air_y = p.global_position.y
			if f == 20:
				_main.call("_on_action_triggered", &"roll_right")
				roll_ok = p.barrel_roll_timer > 0.0
			if f == 38:
				p.special_charge = 100.0
				_main.call("_on_action_triggered", &"special")
				special_ok = (p.special_charge < 5.0)
				await _capture_screenshot("04_arwing_flight.png")

		flight_ok = p.in_flight and p.morph_t > 0.65 and max_air_y > 10.0
		if not flight_ok:
			_log_anomaly("P0", "flight", "Arwing transformation or climb failed", {
				"in_flight": p.in_flight, "morph_t": snappedf(p.morph_t, 0.02), "max_y": snappedf(max_air_y, 0.1)
			})
		if not roll_ok:
			_log_anomaly("P1", "flight", "Barrel Roll did not activate")
		if not special_ok:
			_log_anomaly("P1", "weapons", "Vehicle Special did not consume charge / fire")

		# Somersault 180 test
		p.barrel_roll_timer = 0.0
		p.somersault_cd = 0.0
		var yaw_before: float = p.rotation.y
		_main.call("_on_action_triggered", &"somersault")
		somersault_ok = p.somersault_timer > 0.0
		await _wait_physics(45)
		var yaw_delta: float = absf(wrapf(p.rotation.y - yaw_before, -PI, PI))
		if not somersault_ok or yaw_delta < 1.2:
			_log_anomaly("P1", "flight", "Somersault 180 maneuver under-rotated", {"yaw_delta_rad": snappedf(yaw_delta, 0.05)})

		# Nova Bomb test
		_main.call("_on_action_triggered", &"nova_bomb")
		await _wait_physics(12)
		_clear_touch_inputs()

	var air_sane := _check_vehicle_sanity(p, "arwing_flight")
	var m_air := _sample_metrics("arwing_flight")
	_record_phase("arwing_flight_and_maneuvers", flight_ok and roll_ok and somersault_ok and special_ok and air_sane, {
		"max_air_y": snappedf(max_air_y, 0.1),
		"morph_t": snappedf(p.morph_t if p != null else 0.0, 0.02),
		"roll_ok": roll_ok,
		"somersault_ok": somersault_ok,
		"special_ok": special_ok,
		"draw_calls": m_air["draw_calls"],
		"physics_ms": m_air["physics_ms"]
	})

	# -------------------------------------------------------------------------
	# PHASE 4: BOSS WAVE 3 (DARK MINION CARRIER) + PHASE 2 + DESTRUCTIBLES
	# -------------------------------------------------------------------------
	var boss_ok := false
	var boss_p2_ok := false
	var tank_chain_ok := false
	var ai_dir: AIDirector = _main.get("ai_director") as AIDirector
	var weap: WeaponsSystem = _main.get("weapons") as WeaponsSystem

	if ai_dir != null and p != null:
		p.hp = p.max_hp
		ai_dir.start_wave(3)
		await _wait_physics(18)

		var boss: CombatVehicle = null
		for e_var in GameState.enemies:
			var ev: CombatVehicle = e_var as CombatVehicle
			if ev != null and ev.is_boss:
				boss = ev
				break

		boss_ok = (boss != null and boss.alive)
		if not boss_ok:
			_log_anomaly("P0", "boss", "Wave 3 did not spawn Dark Minion Carrier boss")
		else:
			# Position player looking right at Boss for a crisp action screenshot
			var bpos: Vector3 = boss.global_position
			p.global_position = bpos + Vector3(0.0, 14.0, 48.0)
			p.linear_velocity = Vector3(0.0, 0.0, -30.0)
			p.look_at(bpos, Vector3.UP)
			GameState.locked_enemy = boss
			# Push boss into Phase 2 (<50% HP) and fire a laser burst
			boss.take_damage(boss.max_hp * 0.56, p, Vector3(0.0, 2000.0, -4000.0))
			await _wait_physics(10)
			boss_p2_ok = GameState.boss_phase2_announced
			if weap != null:
				weap.fire_primary(p)
			await _wait_frames(6)
			await _capture_screenshot("05_boss_wave3.png")

		# Detonate a fuel silo via area damage and confirm tank_destroyed updates state
		if weap != null and GameState.tanks.size() > 0:
			var t0_pos: Vector3 = GameState.tanks[0]["pos"]
			weap.deal_area_damage(t0_pos, 18.0, 90.0, p)
			await _wait_physics(4)
			tank_chain_ok = not bool(GameState.tanks[0].get("alive", true))
			if not tank_chain_ok:
				_log_anomaly("P1", "arena", "Explosive fuel tank did not detonate under blast damage")

	var m_boss := _sample_metrics("boss_wave3")
	_record_phase("boss_wave3_and_destructibles", boss_ok and boss_p2_ok and tank_chain_ok, {
		"boss_spawned": boss_ok,
		"boss_phase2_triggered": boss_p2_ok,
		"tank_detonated": tank_chain_ok,
		"score": GameState.score,
		"draw_calls": m_boss["draw_calls"],
		"physics_active_3d": m_boss["physics_active_3d"]
	})

	# -------------------------------------------------------------------------
	# PHASE 5: MOBILE TOUCH HUD & PAUSE MODAL CHECK
	# -------------------------------------------------------------------------
	var hud_ctrl: HudController = _main.get("hud") as HudController
	var pause_ok := false
	if hud_ctrl != null:
		# Enable touch overlay for visual mobile layout verification
		hud_ctrl.set_touch_visible(true)
		await _wait_frames(5)
		await _capture_screenshot("06_mobile_touch_hud.png")

		hud_ctrl.toggle_pause_modal(true, true)
		await _wait_frames(4)
		var paused_state := (GameState.screen == "paused" and get_tree().paused)
		hud_ctrl.toggle_pause_modal(false, true)
		await _wait_frames(4)
		var resumed_state := (GameState.screen == "playing" and not get_tree().paused)
		pause_ok = paused_state and resumed_state
		if not pause_ok:
			_log_anomaly("P1", "ui_pause", "Pause/resume transition failed", {
				"paused_state": paused_state, "resumed_state": resumed_state
			})

	_record_phase("mobile_hud_and_pause", pause_ok, {"pause_resume_ok": pause_ok})

	# Compute overall summary
	var p0_count := 0
	var p1_count := 0
	for a in _anomalies:
		if a["severity"] == "P0":
			p0_count += 1
		elif a["severity"] == "P1":
			p1_count += 1

	var all_phases_passed := true
	for ph in _phases:
		if not bool(ph["passed"]):
			all_phases_passed = false
			break

	var report := {
		"engine": "Godot " + Engine.get_version_info().get("string", "4.8"),
		"physics_engine": ProjectSettings.get_setting("physics/3d/physics_engine", "unknown"),
		"verdict": "PASS" if (p0_count == 0 and p1_count == 0 and all_phases_passed) else "FAIL",
		"p0_count": p0_count,
		"p1_count": p1_count,
		"total_frames": _frame_count,
		"max_frame_ms": snappedf(_max_frame_ms, 0.1),
		"phases": _phases,
		"metrics": _metrics_samples,
		"anomalies": _anomalies,
		"screenshots": _screenshots
	}

	var abs_report := ProjectSettings.globalize_path(REPORT_PATH)
	var f := FileAccess.open(abs_report, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
		print("[REPORT] Saved ", abs_report)

	print("=== PLAYTEST VERDICT: ", report["verdict"], " (P0=", p0_count, ", P1=", p1_count, ") ===")
	_finish_and_quit(0 if report["verdict"] == "PASS" else 2)

func _finish_and_quit(code: int) -> void:
	_clear_touch_inputs()
	get_tree().paused = false
	get_tree().quit(code)
