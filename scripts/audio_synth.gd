class_name AudioSynth
extends Node

# =============================================================================
# STAR METAL V8 — PURE PROCEDURAL AUDIO SYNTHESIZER (ZERO EXTERNAL ASSETS)
# - Continuous morphing V8 cammed muscle-car <-> twin-turbine jet generator
# - Pre-baked 16-bit PCM AudioStreamWAV SFX bank played via zero-GC pool
# - 128 BPM 70s Funk-Metal synth/slap-bass/drum step sequencer
# =============================================================================

const MIX_RATE: float = 22050.0
const ENGINE_BUFFER_LEN: float = 0.12
const SFX_POOL_SIZE: int = 8
const MUSIC_POOL_SIZE: int = 6
const BPM: float = 128.0
const STEP_DURATION: float = 60.0 / BPM / 4.0 # 16th note (~0.1171875 s)

# 32-step (2-bar) 128 BPM 70s Funk-Metal groove in E Dorian / E minor
# 0 = rest, positive = MIDI note number
const BASS_PATTERN: Array[int] = [
	40, 0,  40, 43,  0,  45, 47, 0,   40, 0,  50, 47,  45, 0,  43, 0,
	40, 0,  40, 43,  0,  46, 47, 0,   52, 0,  50, 47,  45, 43, 45, 47
]
const RIFF_PATTERN: Array[int] = [
	0,  0,  52, 0,   0,  0,  55, 0,   0,  0,  57, 0,   0,  55, 0,  0,
	0,  0,  52, 0,   0,  0,  58, 0,   0,  0,  59, 0,   0,  0,  57, 55
]
const KICK_PATTERN: Array[int] = [
	1, 0, 0, 0,  0, 0, 1, 0,  1, 0, 0, 0,  0, 0, 1, 0,
	1, 0, 0, 0,  0, 0, 1, 0,  1, 0, 1, 0,  0, 1, 0, 0
]
const SNARE_PATTERN: Array[int] = [
	0, 0, 0, 0,  1, 0, 0, 0,  0, 0, 0, 0,  1, 0, 0, 1,
	0, 0, 0, 0,  1, 0, 0, 0,  0, 0, 0, 0,  1, 0, 1, 0
]
const HAT_PATTERN: Array[int] = [
	1, 1, 2, 1,  1, 0, 1, 1,  1, 1, 2, 1,  1, 0, 1, 2,
	1, 1, 2, 1,  1, 0, 1, 1,  1, 1, 2, 1,  1, 1, 2, 1
]

# Debounce windows (ms) to keep rapid-fire impacts crisp without clipping
const SFX_COOLDOWNS_MS: Dictionary = {
	&"laser": 42,
	&"deflect": 55,
	&"crash": 90,
	&"lock_on": 160,
	&"radio_ally": 180,
	&"radio_enemy": 180
}

var _paused: bool = false
var _muted: bool = false

# Continuous morphing engine state
var _engine_player: AudioStreamPlayer = null
var _engine_stream: AudioStreamGenerator = null
var _engine_playback: AudioStreamGeneratorPlayback = null
var _engine_active: bool = false

var _phase_v8: float = 0.0
var _phase_sub: float = 0.0
var _phase_cam: float = 0.0
var _phase_jet1: float = 0.0
var _phase_jet2: float = 0.0
var _phase_lfo: float = 0.0
var _lp_state: float = 0.0
var _hp_state: float = 0.0
var _noise_prev: float = 0.0
var _rng_state: int = 0x51A7F00D

var _cur_speed_ratio: float = 0.0
var _cur_morph: float = 0.0
var _cur_boost: float = 0.0
var _cur_gain: float = 0.0

var _tgt_speed_ratio: float = 0.0
var _tgt_morph: float = 0.0
var _tgt_boost: float = 0.0
var _tgt_gain: float = 0.0

# SFX WAV bank & zero-allocation playback pool
var _sfx_bank: Dictionary = {}
var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_cursor: int = 0
var _sfx_last_ms: Dictionary = {}

# Music sequencer bank & dedicated playback pool
var _music_pool: Array[AudioStreamPlayer] = []
var _music_cursor: int = 0
var _music_step: int = 0
var _music_accum: float = 0.0
var _music_playing: bool = false
var _bass_bank: Dictionary = {}
var _riff_bank: Dictionary = {}
var _kick_wav: AudioStreamWAV = null
var _snare_wav: AudioStreamWAV = null
var _hat_wav: AudioStreamWAV = null
var _hat_open_wav: AudioStreamWAV = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_muted = GameState.muted

	_build_engine_generator()
	_build_sfx_pool()
	_build_music_pool()
	_pregenerate_sfx_bank()
	_pregenerate_music_bank()

	if not GameState.sfx_requested.is_connected(_on_sfx_requested):
		GameState.sfx_requested.connect(_on_sfx_requested)

	_apply_output_volumes()


func _exit_tree() -> void:
	if GameState.sfx_requested.is_connected(_on_sfx_requested):
		GameState.sfx_requested.disconnect(_on_sfx_requested)
	_engine_playback = null
	if _engine_player != null:
		_engine_player.stop()
		_engine_player.stream = null
	_engine_stream = null
	for p: AudioStreamPlayer in _sfx_pool:
		if p != null:
			p.stop()
			p.stream = null
	for p: AudioStreamPlayer in _music_pool:
		if p != null:
			p.stop()
			p.stream = null
	_sfx_bank.clear()
	_bass_bank.clear()
	_riff_bank.clear()
	_kick_wav = null
	_snare_wav = null
	_hat_wav = null
	_hat_open_wav = null


# =============================================================================
# PUBLIC API
# =============================================================================

func set_paused(paused: bool) -> void:
	_paused = paused
	if _paused:
		_tgt_gain = 0.0
		_engine_active = false
	_apply_output_volumes()


func set_muted(muted: bool) -> void:
	_muted = muted
	GameState.muted = _muted
	if _muted:
		_tgt_gain = 0.0
		_stop_pool(_sfx_pool)
		_stop_pool(_music_pool)
	_apply_output_volumes()


func toggle_mute() -> bool:
	set_muted(not _muted)
	return _muted


func update_engine(player: Node3D, active: bool, dt: float) -> void:
	var safe_dt: float = clampf(dt, 0.0, 0.1)
	_engine_active = active and not _muted and not _paused and player != null and is_instance_valid(player)

	if _engine_active:
		var morph: float = _read_morph(player)
		var speed: float = _read_speed(player)
		var max_spd: float = _read_max_speed(player, morph)
		var boosting: bool = _read_boosting(player)

		_tgt_morph = clampf(morph, 0.0, 1.0)
		_tgt_speed_ratio = clampf(speed / maxf(max_spd, 1.0), 0.0, 1.35)
		_tgt_boost = 1.0 if boosting else 0.0
		_tgt_gain = 1.0
	else:
		_tgt_boost = 0.0
		_tgt_gain = 0.0

	# Smooth control-rate tracking (prevents harsh jumps on morph/boost toggle)
	var k_ctrl: float = 1.0 - exp(-10.0 * safe_dt)
	_cur_speed_ratio = lerpf(_cur_speed_ratio, _tgt_speed_ratio, k_ctrl)
	_cur_morph = lerpf(_cur_morph, _tgt_morph, k_ctrl)
	_cur_boost = lerpf(_cur_boost, _tgt_boost, k_ctrl)
	_cur_gain = lerpf(_cur_gain, _tgt_gain, 1.0 - exp((-7.0 if _engine_active else -16.0) * safe_dt))

	_ensure_engine_playback()
	if _engine_playback == null:
		return

	var frames: int = _engine_playback.get_frames_available()
	if frames <= 0:
		return
	if frames > 1024:
		frames = 1024

	_fill_engine_buffer(frames)


func update_music(playing: bool, dt: float) -> void:
	var should_play: bool = playing and not _muted and not _paused
	if not should_play:
		if _music_playing:
			_music_playing = false
			_stop_pool(_music_pool)
		return

	if not _music_playing:
		_music_playing = true
		_music_step = 0
		_music_accum = STEP_DURATION # Kick immediately on bar 1

	var safe_dt: float = clampf(dt, 0.0, 0.08)
	# Subtle tempo adrenaline kick during combo streaks or boss encounters
	var tempo_scale: float = 1.0 + clampf(float(GameState.combo) * 0.012, 0.0, 0.075)
	_music_accum += safe_dt * tempo_scale

	while _music_accum >= STEP_DURATION:
		_music_accum -= STEP_DURATION
		_trigger_music_step(_music_step)
		_music_step = (_music_step + 1) % 32


func play_sfx(kind: StringName, param: float = 1.0) -> void:
	if _muted or _paused:
		return
	var stream_variant: Variant = _sfx_bank.get(kind)
	if stream_variant == null:
		return
	var stream: AudioStreamWAV = stream_variant as AudioStreamWAV
	if stream == null:
		return

	if SFX_COOLDOWNS_MS.has(kind):
		var now_ms: int = Time.get_ticks_msec()
		var last_ms: int = int(_sfx_last_ms.get(kind, -9999))
		var cooldown: int = int(SFX_COOLDOWNS_MS[kind])
		if now_ms - last_ms < cooldown:
			return
		_sfx_last_ms[kind] = now_ms

	var p: AudioStreamPlayer = _sfx_pool[_sfx_cursor]
	_sfx_cursor = (_sfx_cursor + 1) % SFX_POOL_SIZE

	var vol_db: float = -7.0
	var pitch: float = 1.0

	match kind:
		&"laser":
			vol_db = -10.5
			pitch = clampf(0.94 + param * 0.14 + _rand_bipolar() * 0.05, 0.8, 1.35)
		&"missile":
			vol_db = -6.5
			pitch = clampf(0.92 + param * 0.1, 0.78, 1.25)
		&"explosion":
			vol_db = -4.0 + clampf((param - 1.0) * 3.0, -4.0, 2.5)
			pitch = clampf(1.06 - param * 0.12 + _rand_bipolar() * 0.06, 0.72, 1.22)
		&"explosion_big":
			vol_db = -2.0
			pitch = clampf(0.96 - (param - 1.0) * 0.08, 0.72, 1.15)
		&"barrel_roll":
			vol_db = -7.5
			pitch = clampf(0.95 + param * 0.08, 0.85, 1.2)
		&"somersault":
			vol_db = -6.0
			pitch = clampf(0.96 + param * 0.06, 0.85, 1.2)
		&"transform":
			vol_db = -6.0
			# Lower clunk when morphing back to Car (param < 0.5), higher turbine lock for Flight
			pitch = 1.08 if param >= 0.5 else 0.80
		&"pickup":
			vol_db = -6.5
			pitch = clampf(0.95 + param * 0.12, 0.85, 1.35)
		&"deflect":
			vol_db = -8.5
			pitch = clampf(0.95 + param * 0.18 + _rand_bipolar() * 0.08, 0.8, 1.45)
		&"crash":
			vol_db = -5.5
			pitch = clampf(0.88 + param * 0.16, 0.7, 1.2)
		&"lock_on":
			vol_db = -11.0
			pitch = clampf(0.96 + param * 0.08, 0.85, 1.25)
		&"radio_ally":
			vol_db = -9.0
			pitch = 1.0 + _rand_bipolar() * 0.06
		&"radio_enemy":
			vol_db = -8.5
			pitch = 0.94 + _rand_bipolar() * 0.05

	p.stop()
	p.stream = stream
	p.volume_db = vol_db
	p.pitch_scale = pitch
	p.play()


# =============================================================================
# INTERNAL SETUP & SIGNAL HOOKS
# =============================================================================

func _on_sfx_requested(kind: StringName, param: float) -> void:
	play_sfx(kind, param)


func _build_engine_generator() -> void:
	_engine_stream = AudioStreamGenerator.new()
	_engine_stream.mix_rate = MIX_RATE
	_engine_stream.buffer_length = ENGINE_BUFFER_LEN

	_engine_player = AudioStreamPlayer.new()
	_engine_player.name = "EngineGenerator"
	_engine_player.stream = _engine_stream
	_engine_player.volume_db = -11.0
	add_child(_engine_player)
	_engine_player.play()
	_ensure_engine_playback()


func _ensure_engine_playback() -> void:
	if _engine_player == null:
		return
	if not _engine_player.playing:
		_engine_player.play()
	var pb: AudioStreamPlayback = _engine_player.get_stream_playback()
	if pb is AudioStreamGeneratorPlayback:
		_engine_playback = pb as AudioStreamGeneratorPlayback
	else:
		_engine_playback = null


func _build_sfx_pool() -> void:
	_sfx_pool.clear()
	for i: int in range(SFX_POOL_SIZE):
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.name = "SfxPlayer_%d" % i
		p.volume_db = -8.0
		add_child(p)
		_sfx_pool.append(p)


func _build_music_pool() -> void:
	_music_pool.clear()
	for i: int in range(MUSIC_POOL_SIZE):
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.name = "MusicPlayer_%d" % i
		p.volume_db = -14.0
		add_child(p)
		_music_pool.append(p)


func _apply_output_volumes() -> void:
	if _engine_player != null:
		_engine_player.volume_db = -80.0 if (_muted or _paused) else -10.5


func _stop_pool(pool: Array[AudioStreamPlayer]) -> void:
	for p: AudioStreamPlayer in pool:
		if p != null and p.playing:
			p.stop()


# =============================================================================
# ENGINE SYNTHESIS (CAR V8 <-> TWIN-TURBINE JET)
# =============================================================================

func _fill_engine_buffer(frames: int) -> void:
	var inv_sr: float = 1.0 / MIX_RATE
	var m: float = _cur_morph
	var spd: float = _cur_speed_ratio
	var bst: float = _cur_boost
	var gain: float = _cur_gain

	# Car V8 firing pitch: throaty 36 Hz idle -> 122 Hz redline + turbo surge
	var v8_freq: float = lerpf(35.0, 118.0, clampf(spd, 0.0, 1.2)) + bst * 26.0
	var cam_freq: float = lerpf(5.4, 14.5, clampf(spd, 0.0, 1.0))
	var cam_depth: float = lerpf(0.32, 0.04, clampf(spd, 0.0, 1.0))

	# Warm lowpass coefficient opens with throttle & boost
	var lp_alpha: float = clampf(lerpf(0.11, 0.42, clampf(spd * 0.8 + bst * 0.45, 0.0, 1.0)), 0.05, 0.55)

	# Twin detuned turbine whine + afterburner airflow hiss
	var jet_freq1: float = lerpf(280.0, 820.0, clampf(spd, 0.0, 1.25)) + bst * 185.0
	var jet_freq2: float = jet_freq1 * 1.019 + 14.0
	var jet_noise_amt: float = lerpf(0.14, 0.42, clampf(spd * 0.75 + bst * 0.5, 0.0, 1.0))

	# Slight turbine swell while mid-morphing
	var morph_swell: float = sin(m * PI) * 0.08
	var master_amp: float = gain * (0.28 + 0.09 * bst + morph_swell)

	if master_amp < 0.0008:
		for _i: int in range(frames):
			_engine_playback.push_frame(Vector2.ZERO)
		return

	var hp_alpha: float = 0.76
	for _i: int in range(frames):
		_phase_lfo = fmod(_phase_lfo + 3.2 * inv_sr, 1.0)
		_phase_cam = fmod(_phase_cam + cam_freq * inv_sr, 1.0)
		_phase_v8 = fmod(_phase_v8 + v8_freq * inv_sr, 1.0)
		_phase_sub = fmod(_phase_sub + v8_freq * 0.5 * inv_sr, 1.0)
		_phase_jet1 = fmod(_phase_jet1 + jet_freq1 * inv_sr, 1.0)
		_phase_jet2 = fmod(_phase_jet2 + jet_freq2 * inv_sr, 1.0)

		var n: float = _rand_bipolar()

		# --- CAR MODE: Cammed V8 sawtooth + sub-triangle + exhaust crackle ---
		var lope: float = 1.0 - cam_depth * (0.5 + 0.5 * sin(_phase_cam * TAU))
		var v8_saw: float = (_phase_v8 * 2.0 - 1.0) * 0.62
		var v8_h2: float = sin(_phase_v8 * TAU * 2.0 + 0.4) * 0.24
		var v8_sub: float = (1.0 - absf(_phase_sub * 4.0 - 2.0)) * 0.52
		var v8_raw: float = (v8_saw + v8_h2 + v8_sub + n * (0.08 + 0.14 * bst)) * lope
		# Gentle soft-clipping overdrive for classic muscle bite
		v8_raw = tanh(v8_raw * (1.45 + 0.65 * bst))
		_lp_state += (v8_raw - _lp_state) * lp_alpha
		var car_sig: float = _lp_state * 0.92 + v8_sub * 0.16

		# --- FLIGHT MODE: Twin-turbine harmonic whine + filtered jet hiss ---
		var turb_l: float = sin(_phase_jet1 * TAU) * 0.28 + sin(_phase_jet1 * TAU * 2.0) * 0.11
		var turb_r: float = sin(_phase_jet2 * TAU) * 0.28 + sin(_phase_jet2 * TAU * 2.0) * 0.11
		# Highpass airflow noise
		_hp_state = hp_alpha * (_hp_state + n - _noise_prev)
		_noise_prev = n
		var jet_roar: float = _hp_state * jet_noise_amt + n * (0.08 + 0.18 * bst) * 0.55
		var jet_l: float = (turb_l + jet_roar) * (0.85 + 0.25 * bst)
		var jet_r: float = (turb_r + jet_roar) * (0.85 + 0.25 * bst)

		# Smooth crossfade with subtle stereo spread for the jet turbines
		var out_l: float = clampf(lerpf(car_sig, jet_l, m) * master_amp, -0.95, 0.95)
		var out_r: float = clampf(lerpf(car_sig, jet_r, m) * master_amp, -0.95, 0.95)
		_engine_playback.push_frame(Vector2(out_l, out_r))


# =============================================================================
# 128 BPM 70s FUNK-METAL SEQUENCER
# =============================================================================

func _trigger_music_step(step: int) -> void:
	var bass_midi: int = BASS_PATTERN[step]
	if bass_midi > 0 and _bass_bank.has(bass_midi):
		_play_music_wav(_bass_bank[bass_midi] as AudioStreamWAV, -14.0, 1.0)

	var riff_midi: int = RIFF_PATTERN[step]
	if riff_midi > 0 and _riff_bank.has(riff_midi):
		var riff_vol: float = -18.5 if GameState.combo < 3 else -16.2
		_play_music_wav(_riff_bank[riff_midi] as AudioStreamWAV, riff_vol, 1.0)

	if KICK_PATTERN[step] == 1 and _kick_wav != null:
		_play_music_wav(_kick_wav, -12.5, 1.0)

	if SNARE_PATTERN[step] == 1 and _snare_wav != null:
		_play_music_wav(_snare_wav, -15.5, 1.0 + _rand_bipolar() * 0.03)

	var hat_flag: int = HAT_PATTERN[step]
	if hat_flag == 1 and _hat_wav != null:
		_play_music_wav(_hat_wav, -20.5, 1.0 + _rand_bipolar() * 0.04)
	elif hat_flag == 2 and _hat_open_wav != null:
		_play_music_wav(_hat_open_wav, -19.0, 1.0)


func _play_music_wav(wav: AudioStreamWAV, vol_db: float, pitch: float) -> void:
	if wav == null:
		return
	var p: AudioStreamPlayer = _music_pool[_music_cursor]
	_music_cursor = (_music_cursor + 1) % MUSIC_POOL_SIZE
	p.stop()
	p.stream = wav
	p.volume_db = vol_db
	p.pitch_scale = pitch
	p.play()


# =============================================================================
# PRE-BAKED 16-BIT PCM WAV GENERATORS
# =============================================================================

func _make_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var n: int = samples.size()
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(n * 2)
	for i: int in range(n):
		var s: float = clampf(samples[i], -1.0, 1.0)
		bytes.encode_s16(i * 2, clampi(int(s * 32767.0), -32768, 32767))

	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = int(MIX_RATE)
	wav.stereo = false
	wav.data = bytes
	return wav


func _pregenerate_sfx_bank() -> void:
	_sfx_bank.clear()
	_sfx_bank[&"laser"] = _gen_laser()
	_sfx_bank[&"missile"] = _gen_missile()
	_sfx_bank[&"explosion"] = _gen_explosion(0.48, 1.0)
	_sfx_bank[&"explosion_big"] = _gen_explosion(0.95, 1.35)
	_sfx_bank[&"barrel_roll"] = _gen_barrel_roll()
	_sfx_bank[&"somersault"] = _gen_somersault()
	_sfx_bank[&"transform"] = _gen_transform()
	_sfx_bank[&"pickup"] = _gen_pickup()
	_sfx_bank[&"deflect"] = _gen_deflect()
	_sfx_bank[&"crash"] = _gen_crash()
	_sfx_bank[&"lock_on"] = _gen_lock_on()
	_sfx_bank[&"radio_ally"] = _gen_radio(true)
	_sfx_bank[&"radio_enemy"] = _gen_radio(false)


func _gen_laser() -> AudioStreamWAV:
	var dur: float = 0.12
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		var f: float = lerpf(1550.0, 210.0, pow(u, 0.45))
		ph += f / MIX_RATE
		var env: float = exp(-t * 28.0) * (1.0 - smoothstep(0.82, 1.0, u))
		var sq: float = 1.0 if fmod(ph, 1.0) < 0.5 else -1.0
		var saw: float = fmod(ph, 1.0) * 2.0 - 1.0
		buf[i] = (sq * 0.45 + saw * 0.35 + sin(ph * TAU * 0.5) * 0.28) * env * 0.65
	return _make_wav(buf)


func _gen_missile() -> AudioStreamWAV:
	var dur: float = 0.34
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	var lp: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		var thump_f: float = lerpf(185.0, 52.0, pow(u, 0.4))
		ph += thump_f / MIX_RATE
		var thump: float = sin(ph * TAU) * exp(-t * 16.0) * 0.65
		var raw_n: float = _rand_bipolar()
		var alpha: float = lerpf(0.08, 0.34, smoothstep(0.0, 0.25, u))
		lp += (raw_n - lp) * alpha
		var hiss_env: float = smoothstep(0.0, 0.05, u) * exp(-t * 5.2)
		buf[i] = tanh((thump + lp * hiss_env * 1.15) * 1.2) * 0.72
	return _make_wav(buf)


func _gen_explosion(dur: float, power: float) -> AudioStreamWAV:
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	var lp1: float = 0.0
	var lp2: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		var sub_f: float = lerpf(120.0 / sqrt(power), 26.0, pow(u, 0.35))
		ph += sub_f / MIX_RATE
		var sub: float = sin(ph * TAU) * exp(-t * (6.2 / power)) * 0.85
		var n_raw: float = _rand_bipolar()
		var cut1: float = lerpf(0.45, 0.06, pow(u, 0.55))
		lp1 += (n_raw - lp1) * cut1
		lp2 += (lp1 - lp2) * (cut1 * 0.7)
		var crackle: float = (n_raw * 0.45 if absf(n_raw) > 0.72 else 0.0) * exp(-t * 11.0 / power)
		var roar_env: float = smoothstep(0.0, 0.006, u) * exp(-t * (4.4 / power))
		buf[i] = tanh((sub + lp2 * 1.65 * roar_env + crackle) * 1.35) * 0.86
	return _make_wav(buf)


func _gen_barrel_roll() -> AudioStreamWAV:
	var dur: float = 0.28
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph1: float = 0.0
	var ph2: float = 0.0
	var lp: float = 0.0
	for i: int in range(n):
		var u: float = float(i) / float(n)
		var env: float = sin(u * PI)
		var sweep: float = 280.0 + sin(u * PI) * 520.0
		ph1 += sweep / MIX_RATE
		ph2 += (sweep * 1.5) / MIX_RATE
		lp += (_rand_bipolar() - lp) * lerpf(0.06, 0.35, env)
		buf[i] = (sin(ph1 * TAU) * 0.32 + sin(ph2 * TAU) * 0.2 + lp * 0.85) * env * 0.65
	return _make_wav(buf)


func _gen_somersault() -> AudioStreamWAV:
	var dur: float = 0.46
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph1: float = 0.0
	var ph2: float = 0.0
	var lp: float = 0.0
	for i: int in range(n):
		var u: float = float(i) / float(n)
		var env: float = smoothstep(0.0, 0.1, u) * (1.0 - smoothstep(0.75, 1.0, u))
		var arc: float = sin(u * PI)
		var f: float = lerpf(210.0, 740.0, arc)
		ph1 += f / MIX_RATE
		ph2 += (f * 1.015) / MIX_RATE
		lp += (_rand_bipolar() - lp) * lerpf(0.09, 0.42, arc)
		buf[i] = (sin(ph1 * TAU) * 0.25 + sin(ph2 * TAU) * 0.22 + lp * 0.95) * env * 0.68
	return _make_wav(buf)


func _gen_transform() -> AudioStreamWAV:
	var dur: float = 0.38
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	var ph_clank: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		# Servo hydraulic whine + metallic lock clank near end
		var f: float = lerpf(160.0, 560.0, pow(u, 0.7))
		if u > 0.62:
			f = lerpf(620.0, 310.0, (u - 0.62) / 0.38)
		ph += f / MIX_RATE
		var servo: float = (fmod(ph, 1.0) * 2.0 - 1.0) * 0.32 + sin(ph * TAU) * 0.28
		var env: float = smoothstep(0.0, 0.05, u) * (1.0 - smoothstep(0.78, 1.0, u))
		var clank: float = 0.0
		if t > 0.24:
			var ct: float = t - 0.24
			ph_clank += lerpf(920.0, 260.0, minf(ct * 12.0, 1.0)) / MIX_RATE
			clank = (sin(ph_clank * TAU) * 0.55 + _rand_bipolar() * 0.35) * exp(-ct * 28.0)
		buf[i] = tanh((servo * env + clank) * 1.25) * 0.72
	return _make_wav(buf)


func _gen_pickup() -> AudioStreamWAV:
	var dur: float = 0.24
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var notes: Array[float] = [523.25, 659.25, 1046.5] # C5 -> E5 -> C6
	var ph: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var idx: int = mini(int(t / 0.07), notes.size() - 1)
		var local_t: float = t - float(idx) * 0.07
		ph += notes[idx] / MIX_RATE
		var env: float = exp(-local_t * 15.0) * (1.0 - smoothstep(0.85, 1.0, float(i) / float(n)))
		buf[i] = (sin(ph * TAU) * 0.65 + sin(ph * TAU * 2.0) * 0.22) * env * 0.62
	return _make_wav(buf)


func _gen_deflect() -> AudioStreamWAV:
	var dur: float = 0.19
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph1: float = 0.0
	var ph2: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		ph1 += lerpf(2100.0, 980.0, u) / MIX_RATE
		ph2 += lerpf(3150.0, 1420.0, u) / MIX_RATE
		var env: float = exp(-t * 20.0)
		buf[i] = (sin(ph1 * TAU) * 0.52 + sin(ph2 * TAU) * 0.34) * env * 0.62
	return _make_wav(buf)


func _gen_crash() -> AudioStreamWAV:
	var dur: float = 0.28
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	var lp: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		ph += lerpf(160.0, 38.0, pow(u, 0.35)) / MIX_RATE
		var thud: float = sin(ph * TAU) * exp(-t * 14.0) * 0.78
		lp += (_rand_bipolar() - lp) * 0.38
		var crunch: float = lp * exp(-t * 16.0) * 0.85
		buf[i] = tanh((thud + crunch) * 1.6) * 0.80
	return _make_wav(buf)


func _gen_lock_on() -> AudioStreamWAV:
	var dur: float = 0.14
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var beep: bool = (t < 0.05) or (t > 0.072 and t < 0.13)
		var f: float = 1180.0 if t < 0.06 else 1560.0
		ph += f / MIX_RATE
		var env: float = 1.0 if beep else 0.0
		if beep:
			var local_t: float = t if t < 0.06 else (t - 0.072)
			env *= exp(-local_t * 18.0)
		buf[i] = (sin(ph * TAU) * 0.65 + (1.0 if fmod(ph, 1.0) < 0.5 else -1.0) * 0.18) * env * 0.48
	return _make_wav(buf)


func _gen_radio(is_ally: bool) -> AudioStreamWAV:
	var dur: float = 0.16 if is_ally else 0.19
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var freqs: Array[float] = [680.0, 920.0, 1140.0]
	if not is_ally:
		freqs = [380.0, 310.0, 240.0]
	var ph: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var seg: int = mini(int(t / (dur / 3.0)), 2)
		var lt: float = t - float(seg) * (dur / 3.0)
		ph += freqs[seg] / MIX_RATE
		var env: float = smoothstep(0.0, 0.005, lt) * exp(-lt * 24.0)
		var tone: float = sin(ph * TAU) * 0.62 if is_ally else tanh((fmod(ph, 1.0) * 2.0 - 1.0) * 2.0) * 0.48
		buf[i] = (tone + _rand_bipolar() * 0.08) * env * 0.52
	return _make_wav(buf)


func _pregenerate_music_bank() -> void:
	_bass_bank.clear()
	_riff_bank.clear()

	# Pre-bake only notes referenced by BASS_PATTERN
	for midi: int in BASS_PATTERN:
		if midi > 0 and not _bass_bank.has(midi):
			_bass_bank[midi] = _gen_funk_bass(midi)

	for midi: int in RIFF_PATTERN:
		if midi > 0 and not _riff_bank.has(midi):
			_riff_bank[midi] = _gen_clav_power_stab(midi)

	_kick_wav = _gen_drum_kick()
	_snare_wav = _gen_drum_snare()
	_hat_wav = _gen_drum_hat(0.055)
	_hat_open_wav = _gen_drum_hat(0.16)


func _midi_to_hz(midi: int) -> float:
	return 440.0 * pow(2.0, float(midi - 69) / 12.0)


func _gen_funk_bass(midi: int) -> AudioStreamWAV:
	var f0: float = _midi_to_hz(midi)
	var dur: float = 0.21
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	var lp: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		ph += f0 / MIX_RATE
		var saw: float = fmod(ph, 1.0) * 2.0 - 1.0
		var sub: float = sin(ph * TAU) * 0.55
		# Funk envelope-filter snap on attack
		var cut: float = lerpf(0.68, 0.14, pow(u, 0.32))
		lp += ((saw * 0.72 + sub) - lp) * cut
		var env: float = smoothstep(0.0, 0.008, u) * exp(-t * 10.5)
		buf[i] = tanh(lp * 1.45) * env * 0.72
	return _make_wav(buf)


func _gen_clav_power_stab(midi: int) -> AudioStreamWAV:
	var f1: float = _midi_to_hz(midi)
	var f2: float = f1 * 1.4983 # Power-chord fifth
	var dur: float = 0.14
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var p1: float = 0.0
	var p2: float = 0.0
	var lp: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		p1 += f1 / MIX_RATE
		p2 += f2 / MIX_RATE
		var raw: float = (fmod(p1, 1.0) * 2.0 - 1.0) * 0.45 + (fmod(p2, 1.0) * 2.0 - 1.0) * 0.38
		var dist: float = tanh(raw * 2.2)
		lp += (dist - lp) * lerpf(0.55, 0.18, u)
		var env: float = smoothstep(0.0, 0.01, u) * exp(-t * 16.0)
		buf[i] = lp * env * 0.58
	return _make_wav(buf)


func _gen_drum_kick() -> AudioStreamWAV:
	var dur: float = 0.19
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		var f: float = lerpf(158.0, 44.0, pow(u, 0.28))
		ph += f / MIX_RATE
		var click: float = _rand_bipolar() * exp(-t * 95.0) * 0.28
		var body: float = sin(ph * TAU) * exp(-t * 13.5) * 0.92
		buf[i] = tanh((body + click) * 1.35) * 0.85
	return _make_wav(buf)


func _gen_drum_snare() -> AudioStreamWAV:
	var dur: float = 0.16
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var ph: float = 0.0
	var hp: float = 0.0
	var prev_n: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var u: float = float(i) / float(n)
		ph += lerpf(210.0, 128.0, u) / MIX_RATE
		var raw_n: float = _rand_bipolar()
		hp = 0.78 * (hp + raw_n - prev_n)
		prev_n = raw_n
		var tone: float = sin(ph * TAU) * exp(-t * 24.0) * 0.42
		var snap: float = hp * exp(-t * 19.0) * 0.72
		buf[i] = tanh((tone + snap) * 1.35) * 0.74
	return _make_wav(buf)


func _gen_drum_hat(dur: float) -> AudioStreamWAV:
	var n: int = int(dur * MIX_RATE)
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(n)
	var hp: float = 0.0
	var prev_n: float = 0.0
	var decay: float = 38.0 if dur < 0.09 else 14.0
	for i: int in range(n):
		var t: float = float(i) / MIX_RATE
		var raw_n: float = _rand_bipolar()
		hp = 0.86 * (hp + raw_n - prev_n)
		prev_n = raw_n
		buf[i] = hp * exp(-t * decay) * 0.46
	return _make_wav(buf)


# =============================================================================
# UTILITY HELPERS
# =============================================================================

func _rand_bipolar() -> float:
	_rng_state = (_rng_state ^ ((_rng_state << 13) & 0xFFFFFFFF)) & 0xFFFFFFFF
	_rng_state = (_rng_state ^ ((_rng_state >> 17) & 0xFFFFFFFF)) & 0xFFFFFFFF
	_rng_state = (_rng_state ^ ((_rng_state << 5) & 0xFFFFFFFF)) & 0xFFFFFFFF
	return float(_rng_state & 0xFFFF) / 32767.5 - 1.0


func _read_morph(player: Node3D) -> float:
	if "morph_t" in player:
		return float(player.get(&"morph_t"))
	if "in_flight" in player:
		return 1.0 if bool(player.get(&"in_flight")) else 0.0
	return 0.0


func _read_speed(player: Node3D) -> float:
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


func _read_max_speed(player: Node3D, morph: float) -> float:
	if "spec" in player:
		var spec_v: Variant = player.get(&"spec")
		if spec_v is Dictionary:
			var spec: Dictionary = spec_v as Dictionary
			var car_s: float = float(spec.get("car_speed", 62.0))
			var air_s: float = float(spec.get("air_speed", 78.0))
			return lerpf(car_s, air_s, clampf(morph, 0.0, 1.0))
	return lerpf(62.0, 78.0, clampf(morph, 0.0, 1.0))


func _read_boosting(player: Node3D) -> bool:
	if "boosting" in player:
		return bool(player.get(&"boosting"))
	if "is_boosting" in player:
		return bool(player.get(&"is_boosting"))
	return false
