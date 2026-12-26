class_name PerformanceManager
extends Node

# =============================================================================
# STAR METAL V8 — ADAPTIVE PERFORMANCE MANAGER (Godot 4.8 + Jolt Physics)
# Rolling FPS & telemetry monitor, dynamic 3D resolution scaling (0.65..1.0),
# and automatic quality preset management for 60 FPS on Desktop + Mobile.
# =============================================================================

const SAMPLE_WINDOW: int = 30
const UPDATE_INTERVAL: float = 0.5
const MIN_SCALE_3D: float = 0.65
const MAX_SCALE_3D: float = 1.00
const STEP_DOWN_COOLDOWN: float = 4.0
const STEP_UP_COOLDOWN: float = 8.0
const PLAY_GRACE_TIME: float = 1.2

const TIER_ORDER: Array[String] = ["low", "medium", "high"]

var _vp: Viewport = null
var _arena: ArenaBuilder = null
var _vfx: VFXPool = null
var _hud: HudController = null

var _quality_mode: String = "auto" # "auto" | "high" | "medium" | "low"
var _active_preset: String = "high"
var _current_scale_3d: float = 1.0
var _preset_max_scale: float = 1.0

# Fixed-size rolling frame-time ring buffer (zero per-frame allocations)
var _frame_times: PackedFloat32Array = PackedFloat32Array()
var _sample_idx: int = 0
var _sample_count: int = 0
var _sample_sum: float = 0.0

var _telemetry_accum: float = 0.0
var _tier_cooldown: float = 0.0
var _high_fps_streak: float = 0.0
var _play_elapsed: float = 0.0
var _was_playing: bool = false

# Cached latest telemetry snapshot (returned by get_metrics)
var _metrics: Dictionary = {
	"fps": 60.0,
	"frame_time_ms": 16.67,
	"process_ms": 0.0,
	"physics_ms": 0.0,
	"draw_calls": 0,
	"primitives": 0,
	"active_3d_objects": 0,
	"physics_active_objects": 0,
	"orphan_nodes": 0,
	"scaling_3d_scale": 1.0,
	"quality_mode": "auto",
	"active_preset": "high"
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_frame_times.resize(SAMPLE_WINDOW)
	for i: int in range(SAMPLE_WINDOW):
		_frame_times[i] = 1.0 / 60.0


func setup(vp: Viewport, p_arena: ArenaBuilder, p_vfx: VFXPool, p_hud: HudController) -> void:
	_vp = vp
	_arena = p_arena
	_vfx = p_vfx
	_hud = p_hud
	set_quality_mode(GameState.quality)


func set_quality_mode(preset: String) -> void:
	var mode_clean: String = preset.to_lower()
	if mode_clean != "auto" and not GameState.QUALITY_PRESETS.has(mode_clean):
		mode_clean = "auto"
	_quality_mode = mode_clean
	GameState.quality = _quality_mode
	_tier_cooldown = STEP_DOWN_COOLDOWN * 0.5
	_high_fps_streak = 0.0

	if _quality_mode == "auto":
		# Start high on desktop, medium on mobile OS
		var start_tier: String = "medium" if _is_mobile_platform() else "high"
		apply_preset(start_tier)
	else:
		apply_preset(_quality_mode)


func apply_preset(preset_name: String) -> void:
	var resolved: String = preset_name if GameState.QUALITY_PRESETS.has(preset_name) else "high"
	var cfg: Dictionary = GameState.QUALITY_PRESETS[resolved] as Dictionary
	var changed: bool = (_active_preset != resolved)
	_active_preset = resolved
	GameState.active_quality = resolved

	var shadow_size: int = int(cfg.get("shadow_size", 2048))
	var shadow_dist: float = float(cfg.get("shadow_distance", 165.0))
	var shadow_splits: int = int(cfg.get("shadow_splits", 2))
	var glow_on: bool = bool(cfg.get("glow_enabled", true))
	var msaa_lvl: int = int(cfg.get("msaa", 1))
	var target_scale: float = clampf(float(cfg.get("scale_3d", 1.0)), MIN_SCALE_3D, MAX_SCALE_3D)
	var particle_budget: int = int(cfg.get("particle_budget", 320))
	var debris_budget: int = int(cfg.get("debris_budget", 24))
	var radar_hz: float = float(cfg.get("radar_hz", 30.0))

	_preset_max_scale = target_scale
	_current_scale_3d = target_scale

	# Viewport MSAA & 3D resolution scaling
	if _vp != null and is_instance_valid(_vp):
		_vp.scaling_3d_scale = _current_scale_3d
		if msaa_lvl >= 2:
			_vp.msaa_3d = Viewport.MSAA_4X
		elif msaa_lvl == 1:
			_vp.msaa_3d = Viewport.MSAA_2X
		else:
			_vp.msaa_3d = Viewport.MSAA_DISABLED

	# Directional shadow atlas size (safe across Mobile & GL3)
	if shadow_size >= 256:
		RenderingServer.directional_shadow_atlas_set_size(shadow_size, true)

	# Arena DirectionalLight3D shadows & WorldEnvironment glow
	if _arena != null and is_instance_valid(_arena):
		var sun: DirectionalLight3D = _arena.get_sun_light()
		if sun != null and is_instance_valid(sun):
			sun.shadow_enabled = (shadow_dist > 1.0 and shadow_size >= 256)
			sun.directional_shadow_max_distance = shadow_dist
			if shadow_splits >= 2:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
				sun.directional_shadow_blend_splits = true
				sun.shadow_bias = 0.04
				sun.shadow_normal_bias = 1.25
			elif shadow_splits == 1:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
				sun.directional_shadow_blend_splits = false
				sun.shadow_bias = 0.05
				sun.shadow_normal_bias = 1.40
			else:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
				sun.directional_shadow_blend_splits = false
				sun.shadow_bias = 0.06
				sun.shadow_normal_bias = 1.65

		var env_node: WorldEnvironment = _arena.get_world_env()
		if env_node != null and is_instance_valid(env_node) and env_node.environment != null:
			env_node.environment.glow_enabled = glow_on

	# VFX budgets
	if _vfx != null and is_instance_valid(_vfx):
		_vfx.set_budgets(particle_budget, debris_budget)

	# HUD radar cadence
	if _hud != null and is_instance_valid(_hud):
		_hud.set_radar_hz(radar_hz)

	_metrics["quality_mode"] = _quality_mode
	_metrics["active_preset"] = _active_preset
	_metrics["scaling_3d_scale"] = _current_scale_3d

	if changed:
		GameState.quality_changed.emit(_active_preset)


func get_metrics() -> Dictionary:
	return _metrics


func _process(delta: float) -> void:
	# Record clamped real frame delta into rolling ring buffer
	var dt_sample: float = clampf(delta, 0.001, 0.25)
	if _sample_count < SAMPLE_WINDOW:
		_frame_times[_sample_idx] = dt_sample
		_sample_sum += dt_sample
		_sample_count += 1
	else:
		_sample_sum -= _frame_times[_sample_idx]
		_frame_times[_sample_idx] = dt_sample
		_sample_sum += dt_sample
	_sample_idx = (_sample_idx + 1) % SAMPLE_WINDOW

	var is_playing: bool = (GameState.screen == "playing")
	if is_playing:
		if not _was_playing:
			_play_elapsed = 0.0
			_high_fps_streak = 0.0
			_tier_cooldown = maxf(_tier_cooldown, PLAY_GRACE_TIME)
		_play_elapsed += minf(delta, 0.1)
	else:
		_play_elapsed = 0.0
		_high_fps_streak = 0.0
	_was_playing = is_playing

	if _tier_cooldown > 0.0:
		_tier_cooldown = maxf(0.0, _tier_cooldown - minf(delta, 0.1))

	_telemetry_accum += minf(delta, 0.1)
	if _telemetry_accum < UPDATE_INTERVAL:
		return
	var window_dt: float = _telemetry_accum
	_telemetry_accum = 0.0

	var avg_dt: float = _sample_sum / float(maxi(_sample_count, 1))
	var rolling_fps: float = clampf(1.0 / maxf(avg_dt, 0.0005), 1.0, 240.0)
	var draw_calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var primitives: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var obj_3d: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var phys_active: int = int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))
	var orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var proc_ms: float = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var phys_ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0

	GameState.fps = rolling_fps
	GameState.draw_calls = draw_calls

	_metrics["fps"] = rolling_fps
	_metrics["frame_time_ms"] = avg_dt * 1000.0
	_metrics["process_ms"] = proc_ms
	_metrics["physics_ms"] = phys_ms
	_metrics["draw_calls"] = draw_calls
	_metrics["primitives"] = primitives
	_metrics["active_3d_objects"] = obj_3d
	_metrics["physics_active_objects"] = phys_active
	_metrics["orphan_nodes"] = orphans
	_metrics["scaling_3d_scale"] = _current_scale_3d
	_metrics["quality_mode"] = _quality_mode
	_metrics["active_preset"] = _active_preset

	# Auto mode dynamic resolution scaling & quality tier adaptation during active combat
	if _quality_mode == "auto" and is_playing and _play_elapsed >= PLAY_GRACE_TIME and _sample_count >= 10:
		_adapt_auto_quality(rolling_fps, window_dt)


func _adapt_auto_quality(rolling_fps: float, window_dt: float) -> void:
	var target_scale: float = _current_scale_3d
	var max_allowed_scale: float = minf(MAX_SCALE_3D, maxf(_preset_max_scale, 0.85))

	if rolling_fps < 44.0:
		target_scale = maxf(MIN_SCALE_3D, _current_scale_3d - 0.08)
		_high_fps_streak = 0.0
	elif rolling_fps < 52.0:
		target_scale = maxf(MIN_SCALE_3D, _current_scale_3d - 0.04)
		_high_fps_streak = 0.0
	elif rolling_fps >= 58.0:
		target_scale = minf(max_allowed_scale, _current_scale_3d + 0.03)
		if _current_scale_3d >= max_allowed_scale - 0.02:
			_high_fps_streak += window_dt
		else:
			_high_fps_streak = 0.0
	else:
		_high_fps_streak = maxf(0.0, _high_fps_streak - window_dt * 0.5)

	if absf(target_scale - _current_scale_3d) >= 0.005:
		_current_scale_3d = target_scale
		if _vp != null and is_instance_valid(_vp):
			_vp.scaling_3d_scale = _current_scale_3d
		_metrics["scaling_3d_scale"] = _current_scale_3d

	# Automatic quality tier step-down with 4s cooldown
	var tier_idx: int = TIER_ORDER.find(_active_preset)
	if tier_idx < 0:
		tier_idx = 2

	if _tier_cooldown <= 0.0:
		if tier_idx > 0 and (rolling_fps < 40.0 or (rolling_fps < 48.0 and _current_scale_3d <= MIN_SCALE_3D + 0.03)):
			var next_down: String = TIER_ORDER[tier_idx - 1]
			apply_preset(next_down)
			_tier_cooldown = STEP_DOWN_COOLDOWN
			_high_fps_streak = 0.0
		elif tier_idx < TIER_ORDER.size() - 1 and _high_fps_streak >= STEP_UP_COOLDOWN and rolling_fps >= 58.5:
			var next_up: String = TIER_ORDER[tier_idx + 1]
			apply_preset(next_up)
			_tier_cooldown = STEP_UP_COOLDOWN
			_high_fps_streak = 0.0


func _is_mobile_platform() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")
