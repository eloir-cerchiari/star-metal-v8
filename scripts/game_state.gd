extends Node

# =============================================================================
# STAR METAL V8 — SHARED CONTRACT & EVENT BUS (AUTOLOAD: GameState — LOCKED)
# Coordinate convention: Native Godot 3D right-handed (-Z forward, +X right, +Y up)
# =============================================================================

const ARENA_HALF: float = 320.0

# Physics collision layers (bitmasks)
const LAYER_WORLD: int = 1
const LAYER_PLAYER: int = 2
const LAYER_ENEMY: int = 4
const LAYER_PROJECTILE: int = 8
const LAYER_DESTRUCTIBLE: int = 16
const LAYER_TRIGGER: int = 32
const LAYER_DEBRIS: int = 64

# 4 playable vehicles (Star Fox x Vigilante 8 x Twisted Metal)
const ROSTER: Array[Dictionary] = [
	{
		"id": "fox78",
		"name": "FOX-78 ARWING",
		"tag": "EQUILIBRADO",
		"desc": "Interceptor muscle-car com asas G-Diffuser dobraveis. Agil no chao e letal nos ceus.",
		"special_name": "SALVA NOVA x4",
		"special_desc": "Dispara 4 misseis de plasma teleguiados simultaneos.",
		"pilot": "FOX-78",
		"body_color": Color(0.933, 0.953, 0.976),
		"accent_color": Color(0.114, 0.471, 0.902),
		"trim_color": Color(1.0, 0.651, 0.149),
		"mass": 1200.0,
		"max_hp": 125.0,
		"car_speed": 62.0,
		"air_speed": 78.0,
		"turn_rate": 2.6,
		"laser_dmg": 14.0,
		"shape": "arwing",
		"stats": {"speed": 84, "armor": 74, "power": 82}
	},
	{
		"id": "sweetwing",
		"name": "SWEET WING",
		"tag": "CAOS / PESADO",
		"desc": "Van de sorvete blindada com cabeca flamejante e propulsores retrateis. Pura destruicao.",
		"special_name": "BOMBAS PALHACO",
		"special_desc": "Lanca 3 bombas incendiarias quicantes de alto impacto.",
		"pilot": "SWEET-V8",
		"body_color": Color(0.957, 0.933, 0.886),
		"accent_color": Color(0.878, 0.196, 0.275),
		"trim_color": Color(1.0, 0.776, 0.2),
		"mass": 2100.0,
		"max_hp": 165.0,
		"car_speed": 54.0,
		"air_speed": 68.0,
		"turn_rate": 2.15,
		"laser_dmg": 16.0,
		"shape": "van",
		"stats": {"speed": 68, "armor": 96, "power": 94}
	},
	{
		"id": "coyotev8",
		"name": "COYOTE V8",
		"tag": "MUSCLE / RAM",
		"desc": "Classico 70s com supercharger exposto, blindagem de aco e impacto devastador no turbo.",
		"special_name": "CHUVA DE MORTEIRO",
		"special_desc": "Onda de choque eletrica + saraivada de morteiros explosivos.",
		"pilot": "COYOTE",
		"body_color": Color(0.918, 0.427, 0.122),
		"accent_color": Color(0.149, 0.161, 0.188),
		"trim_color": Color(1.0, 0.835, 0.29),
		"mass": 1700.0,
		"max_hp": 145.0,
		"car_speed": 60.0,
		"air_speed": 73.0,
		"turn_rate": 2.45,
		"laser_dmg": 15.0,
		"shape": "muscle",
		"stats": {"speed": 80, "armor": 88, "power": 88}
	},
	{
		"id": "wolfzero",
		"name": "WOLF-ZERO",
		"tag": "VELOZ / LETAL",
		"desc": "Caca furtivo carmesim com asas invertidas. Velocidade absurda e canhoes de precisao.",
		"special_name": "MISSIL FANTASMA",
		"special_desc": "Projetil espectral veloz que atravessa obstaculos direto no alvo.",
		"pilot": "WOLF-0",
		"body_color": Color(0.231, 0.251, 0.298),
		"accent_color": Color(0.851, 0.137, 0.212),
		"trim_color": Color(0.306, 0.894, 1.0),
		"mass": 1050.0,
		"max_hp": 112.0,
		"car_speed": 68.0,
		"air_speed": 86.0,
		"turn_rate": 2.85,
		"laser_dmg": 15.0,
		"shape": "wolf",
		"stats": {"speed": 96, "armor": 66, "power": 90}
	}
]

const BOSS_SPEC: Dictionary = {
	"id": "darkminion",
	"name": "DARK MINION CARRIER",
	"tag": "CHEFE FINAL",
	"desc": "Couracado voador colossal com reatores gemeos e canhoes duplos.",
	"special_name": "CHUVA INFERNAL",
	"special_desc": "Salva de misseis e morteiros incandescentes.",
	"pilot": "CALYPSO-ZERO",
	"body_color": Color(0.20, 0.16, 0.18),
	"accent_color": Color(0.75, 0.12, 0.18),
	"trim_color": Color(1.0, 0.72, 0.18),
	"mass": 6500.0,
	"max_hp": 540.0,
	"car_speed": 34.0,
	"air_speed": 42.0,
	"turn_rate": 1.35,
	"laser_dmg": 11.0,
	"shape": "boss"
}

const SECONDARY_TYPES: Dictionary = {
	"homing": {"name": "Missil Guiado", "color": Color(1.0, 0.322, 0.259), "speed": 140.0, "dmg": 34.0},
	"mortar": {"name": "Morteiro V8", "color": Color(1.0, 0.651, 0.169), "speed": 88.0, "dmg": 52.0},
	"mine": {"name": "Mina Aerea", "color": Color(0.369, 0.902, 1.0), "speed": 0.0, "dmg": 58.0}
}

const QUALITY_PRESETS: Dictionary = {
	"high": {
		"shadow_size": 2048,
		"shadow_distance": 165.0,
		"shadow_splits": 2,
		"glow_enabled": true,
		"msaa": 1,
		"scale_3d": 1.0,
		"particle_budget": 320,
		"debris_budget": 24,
		"radar_hz": 30.0
	},
	"medium": {
		"shadow_size": 1024,
		"shadow_distance": 115.0,
		"shadow_splits": 1,
		"glow_enabled": true,
		"msaa": 0,
		"scale_3d": 0.88,
		"particle_budget": 180,
		"debris_budget": 14,
		"radar_hz": 20.0
	},
	"low": {
		"shadow_size": 512,
		"shadow_distance": 75.0,
		"shadow_splits": 0,
		"glow_enabled": false,
		"msaa": 0,
		"scale_3d": 0.72,
		"particle_budget": 96,
		"debris_budget": 6,
		"radar_hz": 12.0
	}
}

# =============================================================================
# SHARED EVENT BUS SIGNALS
# =============================================================================
signal game_started
signal wave_started(wave_num: int, is_boss: bool)
signal game_ended(victory: bool)
signal vehicle_transformed(vehicle: Node3D, in_flight: bool)
signal explosion_requested(pos: Vector3, radius: float, col1: Color, col2: Color, big: bool)
signal sparks_requested(pos: Vector3, color: Color, count: int)
signal exhaust_requested(pos: Vector3, vel: Vector3, size: float, color: Color, life: float)
signal ring_pulse_requested(pos: Vector3, radius: float, color: Color)
signal debris_requested(pos: Vector3, vel: Vector3, color: Color, count: int)
signal crater_requested(pos: Vector3, radius: float)
signal tank_destroyed(index: int, pos: Vector3)
signal tower_destroyed(index: int, pos: Vector3)
signal sfx_requested(kind: StringName, param: float)
signal callout_requested(text: String)
signal comms_requested(speaker: String, text: String, is_enemy: bool, avatar: String)
signal damage_flash_requested(color: Color, alpha: float)
signal camera_shake_requested(amount: float)
signal quality_changed(preset: String)
signal mobile_controls_toggled(visible: bool)
signal hud_dirty

# =============================================================================
# LIVE MATCH & UI STATE
# =============================================================================
var screen: String = "menu" # "menu" | "playing" | "paused" | "gameover" | "victory"
var mode: String = "tournament" # "tournament" | "endless"
var selected_roster_idx: int = 0
var preview_flight: bool = false
var quality: String = "auto" # "auto" | "high" | "medium" | "low"
var active_quality: String = "high"

var score: int = 0
var kills: int = 0
var wave: int = 1
var wave_elapsed: float = 0.0
var combo: int = 0
var combo_timer: float = 0.0
var fps: float = 60.0
var draw_calls: int = 0
var boss_phase2_announced: bool = false
var muted: bool = false

# Live entity/world references populated by ArenaBuilder / AIDirector / Main
var player: Node3D = null
var enemies: Array = []
var tanks: Array[Dictionary] = []
var towers: Array[Dictionary] = []
var pickups: Array[Dictionary] = []
var rings: Array[Dictionary] = []
var mesas: Array[Dictionary] = []
var arches: Array[Dictionary] = []
var ramps: Array[Dictionary] = []
var locked_enemy: Node3D = null
var prev_locked_enemy: Node3D = null

# Active camera reference for HUD 3D->2D projection
var active_camera: Camera3D = null

# Mobile multi-touch input state written by HudController
var touch_input: Dictionary = {
	"throttle": 0.0,
	"turn": 0.0,
	"climb": 0.0,
	"boost": false,
	"fire": false,
	"alt_fire": false
}

func reset_match_state() -> void:
	score = 0
	kills = 0
	wave = 1
	wave_elapsed = 0.0
	combo = 0
	combo_timer = 0.0
	boss_phase2_announced = false
	locked_enemy = null
	prev_locked_enemy = null
	enemies.clear()
	hud_dirty.emit()
