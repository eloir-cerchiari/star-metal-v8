extends Node3D

# =============================================================================
# STAR METAL V8 — MAIN GAME ORCHESTRATOR (Godot 4.8 + Jolt Physics)
# Manages Hangar 3D turntable, Live Arena world, Chase Camera3D, Input/Gamepad,
# SFX aliasing, and lifecycle between ArenaBuilder, WeaponsSystem, AIDirector,
# VFXPool, AudioSynth, HudController, and optional PerformanceManager.
# =============================================================================

var arena: ArenaBuilder = null
var vfx: VFXPool = null
var weapons: WeaponsSystem = null
var ai_director: AIDirector = null
var audio: AudioSynth = null
var hud: HudController = null
var perf_mgr: Node = null

var vehicles_root: Node3D = null
var hangar_root: Node3D = null
var hangar_turntable: Node3D = null
var hangar_rigs: Array[Node3D] = []
var hangar_cam: Camera3D = null
var arena_cam: Camera3D = null
var hangar_env: WorldEnvironment = null

var _time: float = 0.0
var _preview_morph: float = 0.0
var _cam_yaw: float = 0.0
var _cam_shake: float = 0.0
var _cam_fov: float = 64.0
var _hangar_angle: float = 0.65

var _sfx_alias_guard: bool = false
var _prewarm_frames: int = 0

func _ready() -> void:
	name = "Main"
	process_mode = Node.PROCESS_MODE_ALWAYS
	VehicleMeshes.precache_all()

	# Build subsystems
	arena = ArenaBuilder.new()
	arena.name = "ArenaBuilder"
	add_child(arena)
	arena.build_arena()

	vehicles_root = Node3D.new()
	vehicles_root.name = "Vehicles"
	add_child(vehicles_root)

	vfx = VFXPool.new()
	vfx.name = "VFXPool"
	add_child(vfx)

	weapons = WeaponsSystem.new()
	weapons.name = "WeaponsSystem"
	add_child(weapons)

	ai_director = AIDirector.new()
	ai_director.name = "AIDirector"
	add_child(ai_director)
	ai_director.setup(weapons, vehicles_root, Callable(self, "_build_vehicle_rig"))

	arena_cam = Camera3D.new()
	arena_cam.name = "ArenaCamera"
	arena_cam.near = 0.5
	arena_cam.far = 1400.0
	arena_cam.fov = 64.0
	add_child(arena_cam)

	_build_hangar_scene()

	audio = AudioSynth.new()
	audio.name = "AudioSynth"
	add_child(audio)

	hud = HudController.new()
	hud.name = "HudController"
	add_child(hud)
	_connect_hud_signals()

	# Optional PerformanceManager hook (attached cleanly by godot-performance-engineer)
	if ResourceLoader.exists("res://scripts/performance_manager.gd"):
		var pm_script: Script = load("res://scripts/performance_manager.gd")
		if pm_script != null:
			perf_mgr = pm_script.new()
			perf_mgr.name = "PerformanceManager"
			add_child(perf_mgr)
			if perf_mgr.has_method("setup"):
				perf_mgr.call("setup", get_viewport(), arena, vfx, hud)

	# Connect global GameState signals
	GameState.camera_shake_requested.connect(_on_camera_shake)
	GameState.sfx_requested.connect(_on_sfx_alias)
	GameState.game_ended.connect(_on_game_ended)

	# Apply initial quality & show Hangar
	_apply_quality_fallback(GameState.active_quality)
	_set_hangar_active(true)
	_begin_shader_prewarm()
	hud.show_menu()
	hud.update_mute_label(GameState.muted)
	hud.update_preview_morph_label(GameState.preview_flight)

func _begin_shader_prewarm() -> void:
	# Render 1 tiny (0.01) instance of every VFX, projectile, and shield pipeline during boot
	# so Metal/Vulkan compiles shaders in the Hangar instead of stalling on first combat impact.
	_prewarm_frames = 2
	if vfx != null:
		vfx.visible = true
		vfx.prewarm(Vector3(0.0, 0.25, 0.0))
	if weapons != null:
		weapons.visible = true
		weapons.prewarm(Vector3(0.0, 0.25, 0.0))
	if not hangar_rigs.is_empty():
		var sh: Node3D = hangar_rigs[0].get_node_or_null("BarrelRollShield") as Node3D
		if sh != null:
			sh.scale = Vector3(0.01, 0.01, 0.01)
			sh.visible = true

func _finish_shader_prewarm() -> void:
	_prewarm_frames = 0
	if not hangar_rigs.is_empty():
		var sh: Node3D = hangar_rigs[0].get_node_or_null("BarrelRollShield") as Node3D
		if sh != null:
			sh.scale = Vector3.ONE
			sh.visible = false
	if GameState.screen == "menu":
		if vfx != null:
			vfx.reset()
			vfx.visible = false
		if weapons != null:
			weapons.reset()

func _build_vehicle_rig(spec: Dictionary, is_boss: bool = false) -> Node3D:
	return VehicleMeshes.build_rig(spec, is_boss)

func _build_hangar_scene() -> void:
	hangar_root = Node3D.new()
	hangar_root.name = "HangarRoot"
	add_child(hangar_root)

	# Balanced studio turntable lighting (crisp bevels & deep contrast without overexposing white/cream paint)
	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-40.0, 36.0, 0.0)
	key_light.light_color = Color(1.0, 0.94, 0.86)
	key_light.light_energy = 1.25
	key_light.shadow_enabled = true
	hangar_root.add_child(key_light)

	var rim_light := DirectionalLight3D.new()
	rim_light.rotation_degrees = Vector3(-22.0, -142.0, 0.0)
	rim_light.light_color = Color(0.32, 0.88, 1.0)
	rim_light.light_energy = 0.85
	rim_light.shadow_enabled = false
	hangar_root.add_child(rim_light)

	var fill_light := OmniLight3D.new()
	fill_light.position = Vector3(-6.0, 4.5, 7.0)
	fill_light.light_color = Color(1.0, 0.72, 0.45)
	fill_light.light_energy = 0.65
	fill_light.omni_range = 28.0
	hangar_root.add_child(fill_light)

	# Metallic turntable pedestal
	var ped_mesh := CylinderMesh.new()
	ped_mesh.top_radius = 6.2
	ped_mesh.bottom_radius = 7.4
	ped_mesh.height = 1.0
	ped_mesh.radial_segments = 32
	var ped_mat := StandardMaterial3D.new()
	ped_mat.albedo_color = Color(0.15, 0.13, 0.12)
	ped_mat.metallic = 0.68
	ped_mat.roughness = 0.38
	var ped := MeshInstance3D.new()
	ped.mesh = ped_mesh
	ped.material_override = ped_mat
	ped.position = Vector3(0.0, -0.52, 0.0)
	hangar_root.add_child(ped)

	# Glowing amber outer ring + cyan inner ring
	var outer_torus := TorusMesh.new()
	outer_torus.inner_radius = 5.95
	outer_torus.outer_radius = 6.22
	var outer_mat := StandardMaterial3D.new()
	outer_mat.albedo_color = Color(1.0, 0.65, 0.15)
	outer_mat.emission_enabled = true
	outer_mat.emission = Color(1.0, 0.60, 0.12)
	outer_mat.emission_energy_multiplier = 1.8
	outer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var outer_ring := MeshInstance3D.new()
	outer_ring.mesh = outer_torus
	outer_ring.material_override = outer_mat
	outer_ring.position = Vector3(0.0, 0.02, 0.0)
	outer_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hangar_root.add_child(outer_ring)

	var inner_torus := TorusMesh.new()
	inner_torus.inner_radius = 4.65
	inner_torus.outer_radius = 4.82
	var inner_mat := StandardMaterial3D.new()
	inner_mat.albedo_color = Color(0.30, 0.90, 1.0)
	inner_mat.emission_enabled = true
	inner_mat.emission = Color(0.25, 0.85, 1.0)
	inner_mat.emission_energy_multiplier = 1.6
	inner_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var inner_ring := MeshInstance3D.new()
	inner_ring.mesh = inner_torus
	inner_ring.material_override = inner_mat
	inner_ring.position = Vector3(0.0, 0.03, 0.0)
	inner_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hangar_root.add_child(inner_ring)

	# Ground apron under turntable
	var floor_mesh := CylinderMesh.new()
	floor_mesh.top_radius = 52.0
	floor_mesh.bottom_radius = 52.0
	floor_mesh.height = 0.2
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.28, 0.15, 0.10)
	floor_mat.roughness = 0.92
	var floor_node := MeshInstance3D.new()
	floor_node.mesh = floor_mesh
	floor_node.material_override = floor_mat
	floor_node.position = Vector3(0.0, -1.12, 0.0)
	hangar_root.add_child(floor_node)

	hangar_turntable = Node3D.new()
	hangar_turntable.name = "Turntable"
	hangar_root.add_child(hangar_turntable)

	for i in range(GameState.ROSTER.size()):
		var rig: Node3D = VehicleMeshes.build_rig(GameState.ROSTER[i], false)
		rig.visible = (i == GameState.selected_roster_idx)
		hangar_turntable.add_child(rig)
		hangar_rigs.append(rig)

	hangar_cam = Camera3D.new()
	hangar_cam.name = "HangarCamera"
	hangar_cam.fov = 44.0
	hangar_cam.near = 0.4
	hangar_cam.far = 200.0
	hangar_root.add_child(hangar_cam)

func _set_hangar_active(active: bool) -> void:
	hangar_root.visible = active
	arena.visible = not active
	vehicles_root.visible = not active
	vfx.visible = not active
	if active:
		hangar_cam.make_current()
		GameState.active_camera = hangar_cam
		# Keep Arena's beautiful sunset WorldEnvironment visible by leaving only lights/props toggled
		var env_node: WorldEnvironment = arena.get_world_env()
		if env_node != null and env_node.get_parent() == arena:
			# Hangar uses arena's Sky shader only when arena is visible; provide warm background directly
			pass
		arena.process_mode = Node.PROCESS_MODE_DISABLED
		weapons.process_mode = Node.PROCESS_MODE_DISABLED
		ai_director.process_mode = Node.PROCESS_MODE_DISABLED
		vfx.process_mode = Node.PROCESS_MODE_DISABLED
		audio.set_paused(true)
	else:
		arena_cam.make_current()
		GameState.active_camera = arena_cam
		arena.process_mode = Node.PROCESS_MODE_INHERIT
		weapons.process_mode = Node.PROCESS_MODE_INHERIT
		ai_director.process_mode = Node.PROCESS_MODE_INHERIT
		vfx.process_mode = Node.PROCESS_MODE_INHERIT
		audio.set_paused(false)

func _connect_hud_signals() -> void:
	hud.launch_requested.connect(_start_match)
	hud.retry_requested.connect(_start_match)
	hud.return_hangar_requested.connect(_return_to_hangar)
	hud.vehicle_selected.connect(_on_vehicle_selected)
	hud.preview_morph_toggled.connect(_on_preview_morph_toggled)
	hud.mode_changed.connect(_on_mode_changed)
	hud.quality_changed.connect(_on_quality_changed)
	hud.mute_toggled.connect(_on_mute_toggled)
	hud.fullscreen_toggled.connect(_on_fullscreen_toggled)
	hud.pause_changed.connect(_on_pause_changed)
	hud.action_triggered.connect(_on_action_triggered)

func _start_match() -> void:
	if _prewarm_frames > 0:
		_finish_shader_prewarm()
	get_tree().paused = false
	arena.reset_dynamic_props()
	vfx.reset()
	weapons.reset()
	_set_hangar_active(false)
	ai_director.start_new_match()
	if GameState.player != null:
		_cam_yaw = GameState.player.rotation.y
		var fwd: Vector3 = -GameState.player.global_transform.basis.z
		arena_cam.global_position = GameState.player.global_position - fwd * 18.0 + Vector3(0.0, 7.5, 0.0)
		arena_cam.look_at(GameState.player.global_position + fwd * 26.0 + Vector3(0.0, 2.2, 0.0), Vector3.UP)
	_cam_shake = 0.0
	_cam_fov = 64.0
	hud.show_hud()
	audio.set_paused(false)
	GameState.hud_dirty.emit()

func _return_to_hangar() -> void:
	get_tree().paused = false
	GameState.screen = "menu"
	GameState.preview_flight = false
	ai_director.clear_vehicles()
	weapons.reset()
	vfx.reset()
	_set_hangar_active(true)
	hud.update_preview_morph_label(false)
	hud.refresh_roster_selection()
	hud.show_menu()

func _on_vehicle_selected(index: int) -> void:
	GameState.selected_roster_idx = clampi(index, 0, GameState.ROSTER.size() - 1)
	for i in range(hangar_rigs.size()):
		hangar_rigs[i].visible = (i == GameState.selected_roster_idx)
	hud.refresh_roster_selection()
	audio.play_sfx(&"radio_ally", 1.0)

func _on_preview_morph_toggled() -> void:
	GameState.preview_flight = not GameState.preview_flight
	hud.update_preview_morph_label(GameState.preview_flight)
	audio.play_sfx(&"transform", 1.0 if GameState.preview_flight else 0.0)

func _on_mode_changed(mode_name: String) -> void:
	GameState.mode = "endless" if mode_name == "endless" else "tournament"

func _on_quality_changed(preset: String) -> void:
	GameState.quality = preset
	if perf_mgr != null and perf_mgr.has_method("set_quality_mode"):
		perf_mgr.call("set_quality_mode", preset)
	else:
		var resolved: String = "high" if preset == "auto" else preset
		_apply_quality_fallback(resolved)

func _apply_quality_fallback(preset_name: String) -> void:
	var cfg: Dictionary = GameState.QUALITY_PRESETS.get(preset_name, GameState.QUALITY_PRESETS["high"])
	GameState.active_quality = preset_name
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.scaling_3d_scale = float(cfg.get("scale_3d", 1.0))
		vp.msaa_3d = Viewport.MSAA_2X if int(cfg.get("msaa", 0)) > 0 else Viewport.MSAA_DISABLED
	if vfx != null:
		vfx.set_budgets(int(cfg.get("particle_budget", 240)), int(cfg.get("debris_budget", 16)))
	if hud != null:
		hud.set_radar_hz(float(cfg.get("radar_hz", 20.0)))
	var sun: DirectionalLight3D = arena.get_sun_light()
	if sun != null:
		sun.directional_shadow_max_distance = float(cfg.get("shadow_distance", 120.0))
	var env_node: WorldEnvironment = arena.get_world_env()
	if env_node != null and env_node.environment != null:
		env_node.environment.glow_enabled = bool(cfg.get("glow_enabled", true))

func _on_mute_toggled() -> void:
	var muted: bool = audio.toggle_mute()
	GameState.muted = muted
	hud.update_mute_label(muted)

func _on_fullscreen_toggled() -> void:
	var mode: DisplayServer.WindowMode = DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)

func _on_pause_changed(paused: bool) -> void:
	if paused and GameState.screen == "playing":
		GameState.screen = "paused"
		get_tree().paused = true
		audio.set_paused(true)
	elif not paused and GameState.screen == "paused":
		GameState.screen = "playing"
		get_tree().paused = false
		audio.set_paused(false)

func _on_game_ended(_victory: bool) -> void:
	get_tree().paused = false
	audio.set_paused(true)

func _on_action_triggered(action_name: StringName) -> void:
	var p: CombatVehicle = GameState.player as CombatVehicle
	if GameState.screen != "playing" or p == null or not p.alive:
		return
	match action_name:
		&"transform":
			p.toggle_flight()
		&"roll_left":
			p.trigger_barrel_roll(-1.0)
		&"roll_right":
			p.trigger_barrel_roll(1.0)
		&"somersault":
			p.trigger_somersault()
		&"special":
			weapons.fire_special(p)
		&"nova_bomb":
			weapons.fire_nova_bomb(p)

func _on_camera_shake(amount: float) -> void:
	_cam_shake = minf(2.4, _cam_shake + amount)

# Map extra SFX event names from physics_vehicle/weapons_system onto AudioSynth's 13 baked voices
func _on_sfx_alias(kind: StringName, param: float) -> void:
	if _sfx_alias_guard:
		return
	_sfx_alias_guard = true
	match kind:
		&"laser_enemy":
			audio.play_sfx(&"laser", 0.72)
		&"mortar", &"special":
			audio.play_sfx(&"missile", 0.85)
		&"mine":
			audio.play_sfx(&"pickup", 0.78)
		&"nova_bomb":
			audio.play_sfx(&"explosion_big", 1.1)
		&"hit", &"hit_enemy", &"bounce":
			audio.play_sfx(&"crash", clampf(param * 0.75, 0.35, 0.9))
		&"warning", &"alarm", &"empty":
			audio.play_sfx(&"radio_enemy", 1.0)
		&"ring_boost":
			audio.play_sfx(&"pickup", 1.25)
	_sfx_alias_guard = false

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"mute"):
		_on_mute_toggled()
		return
	if event.is_action_pressed(&"pause"):
		if GameState.screen == "playing":
			hud.toggle_pause_modal(true, true)
		elif GameState.screen == "paused":
			hud.toggle_pause_modal(false, true)
		return
	if GameState.screen != "playing":
		return
	if event.is_action_pressed(&"toggle_flight"):
		_on_action_triggered(&"transform")
	elif event.is_action_pressed(&"roll_left"):
		_on_action_triggered(&"roll_left")
	elif event.is_action_pressed(&"roll_right"):
		_on_action_triggered(&"roll_right")
	elif event.is_action_pressed(&"somersault"):
		_on_action_triggered(&"somersault")
	elif event.is_action_pressed(&"special"):
		_on_action_triggered(&"special")
	elif event.is_action_pressed(&"nova_bomb"):
		_on_action_triggered(&"nova_bomb")

func _gather_input() -> Dictionary:
	var ti: Dictionary = GameState.touch_input
	var throttle: float = Input.get_action_strength(&"move_forward") - Input.get_action_strength(&"move_back")
	throttle = clampf(throttle + float(ti.get("throttle", 0.0)), -1.0, 1.0)

	var turn: float = Input.get_action_strength(&"turn_right") - Input.get_action_strength(&"turn_left")
	turn = clampf(turn + float(ti.get("turn", 0.0)), -1.0, 1.0)

	var climb: float = Input.get_action_strength(&"climb_up") - Input.get_action_strength(&"climb_down")
	climb = clampf(climb + float(ti.get("climb", 0.0)), -1.0, 1.0)

	var boost: bool = Input.is_action_pressed(&"boost") or bool(ti.get("boost", false))
	var fire: bool = Input.is_action_pressed(&"fire_primary") or bool(ti.get("fire", false))
	var alt_fire: bool = Input.is_action_pressed(&"fire_secondary") or bool(ti.get("alt_fire", false))

	return {
		"throttle": throttle,
		"turn": turn,
		"climb": climb,
		"boost": boost,
		"fire": fire,
		"alt_fire": alt_fire
	}

func _physics_process(delta: float) -> void:
	if GameState.screen != "playing":
		return
	var p: CombatVehicle = GameState.player as CombatVehicle
	var inp: Dictionary = _gather_input()
	if p != null and p.alive:
		p.apply_control_input(inp, delta)
		if bool(inp["fire"]):
			weapons.fire_primary(p)
		if bool(inp["alt_fire"]):
			weapons.fire_secondary(p)
	ai_director.tick_ai(delta)

func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_time += dt
	if _prewarm_frames > 0:
		_prewarm_frames -= 1
		if _prewarm_frames == 0:
			_finish_shader_prewarm()

	# Telemetry readout
	GameState.fps = float(Engine.get_frames_per_second())
	GameState.draw_calls = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))

	if GameState.screen == "menu":
		_hangar_angle += dt * 0.45
		_preview_morph = lerpf(_preview_morph, 1.0 if GameState.preview_flight else 0.0, minf(1.0, dt * 5.0))
		var active_rig: Node3D = hangar_rigs[clampi(GameState.selected_roster_idx, 0, hangar_rigs.size() - 1)]
		for i in range(hangar_rigs.size()):
			hangar_rigs[i].visible = (i == GameState.selected_roster_idx)
		active_rig.position.y = lerpf(0.0, 1.55, _preview_morph) + sin(_time * 2.4) * 0.16 * _preview_morph
		VehicleMeshes.sync_preview(active_rig, _preview_morph, _time)

		var vp_size: Vector2 = get_viewport().get_visible_rect().size
		var narrow: bool = vp_size.x < 700.0
		var dist: float = 15.8 if narrow else 12.6
		var cam_y: float = 4.9 if narrow else 4.1
		hangar_cam.position = Vector3(sin(_hangar_angle) * dist, cam_y, cos(_hangar_angle) * dist)
		hangar_cam.look_at(Vector3(0.0, active_rig.position.y + 0.9, 0.0), Vector3.UP)
		audio.update_engine(null, false, dt)
		audio.update_music(false, dt)
		return

	if GameState.screen == "paused":
		audio.update_engine(null, false, dt)
		audio.update_music(false, dt)
		return

	# Sync arena animations & visual vehicle rigs
	arena.update_arena_visuals(dt, _time)
	var p: CombatVehicle = GameState.player as CombatVehicle
	if p != null and p.visual_rig != null:
		VehicleMeshes.sync_rig(p.visual_rig, p, dt, _time)
	for e_var in GameState.enemies:
		var e: CombatVehicle = e_var as CombatVehicle
		if e != null and e.alive and e.visual_rig != null:
			VehicleMeshes.sync_rig(e.visual_rig, e, dt, _time)

	_update_chase_camera(p, dt)

	var playing: bool = (GameState.screen == "playing")
	audio.update_engine(p, playing, dt)
	audio.update_music(playing, dt)

func _update_chase_camera(p: CombatVehicle, dt: float) -> void:
	if p == null:
		return
	var target_yaw: float = p.rotation.y
	var diff: float = wrapf(target_yaw - _cam_yaw, -PI, PI)
	_cam_yaw = wrapf(_cam_yaw + diff * minf(1.0, dt * (5.0 if p.somersault_timer > 0.0 else 7.2)), -PI, PI)

	var fwd := Vector3(-sin(_cam_yaw), 0.0, -cos(_cam_yaw))
	var cam_dist: float = (20.5 if p.boosting else 17.5) if p.in_flight else (17.5 if p.boosting else 14.8)
	var cam_height: float = 6.2 if p.in_flight else 6.6
	var desired_pos: Vector3 = p.global_position - fwd * cam_dist + Vector3(0.0, cam_height, 0.0)
	desired_pos.y = maxf(2.8, desired_pos.y)

	arena_cam.global_position = arena_cam.global_position.lerp(desired_pos, minf(1.0, dt * 9.0))

	if _cam_shake > 0.0:
		_cam_shake = maxf(0.0, _cam_shake - dt * 3.4)
		var mag: float = _cam_shake * 0.55
		arena_cam.global_position += Vector3(randf_range(-mag, mag), randf_range(-mag, mag), 0.0)

	var look_pt: Vector3 = p.global_position + fwd * 28.0 + Vector3(0.0, 2.0 if p.in_flight else 2.4, 0.0)
	arena_cam.look_at(look_pt, Vector3.UP)
	arena_cam.rotate_object_local(Vector3.FORWARD, p.visual_bank * -0.18)

	var target_fov: float = (76.0 if p.in_flight else 72.0) if p.boosting else (66.0 if p.in_flight else 62.0)
	_cam_fov = lerpf(_cam_fov, target_fov, minf(1.0, dt * 6.0))
	if absf(arena_cam.fov - _cam_fov) > 0.1:
		arena_cam.fov = _cam_fov
