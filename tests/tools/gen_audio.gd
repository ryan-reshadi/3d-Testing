extends SceneTree
## Generates every sound in the game as a 16-bit mono WAV, from scratch.
## Run:  godot --headless --path . --script res://tests/tools/gen_audio.gd
##
## Nothing is sampled or licenced: each sound is a small synthesis recipe
## (noise burst + envelope + pitch sweep) written next to the game.

const RATE := 22050
const DIR := "res://assets/audio/"

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.seed = 20261202
	DirAccess.make_dir_recursive_absolute(DIR)
	_generate()
	print("Audio generated: %d files in %s" % [DirAccess.get_files_at(DIR).size(), DIR])
	quit(0)


func _generate() -> void:
	_write("shot_ar", _gunshot(0.24, 0.045, 2600.0, 95.0, 0.85))
	_write("shot_smg", _gunshot(0.16, 0.030, 3600.0, 120.0, 0.7))
	_write("shot_shotgun", _gunshot(0.38, 0.090, 1800.0, 62.0, 1.0))
	_write("shot_dmr", _gunshot(0.30, 0.060, 3000.0, 88.0, 0.9))
	_write("shot_sniper", _gunshot(0.55, 0.120, 2400.0, 55.0, 1.0))
	_write("shot_lmg", _gunshot(0.26, 0.050, 2000.0, 75.0, 0.9))
	_write("shot_pistol", _gunshot(0.15, 0.028, 3200.0, 140.0, 0.65))
	_write("shot_energy", _energy_shot(0.22))
	_write("impact", _click(0.10, 1400.0, 0.5))
	_write("hitmark", _tone(0.05, 1850.0, 0.02, 0.35))
	_write("footstep", _thud(0.09, 900.0, 0.35))
	_write("land", _thud(0.18, 420.0, 0.6))
	_write("slide", _whoosh(0.42, 0.55))
	_write("knife_throw", _whoosh(0.22, 0.4))
	_write("knife_hit", _tone(0.14, 900.0, 0.06, 0.4, 620.0))
	_write("ability_barrier", _sweep(0.55, 220.0, 660.0, 0.5))
	_write("ability_slam", _boom(0.45, 0.55))
	_write("ability_buff", _sweep(0.35, 330.0, 990.0, 0.4))
	_write("ability_dash", _whoosh(0.26, 0.5))
	_write("ability_pulse", _sonar(0.7))
	_write("ability_pod", _thud(0.3, 260.0, 0.6))
	_write("ult_ready", _chime(0.7, [523.25, 783.99]))
	_write("ult_bastion", _sweep(0.75, 180.0, 520.0, 0.6))
	_write("ult_quake", _boom(0.7, 0.7))
	_write("ult_rush", _whoosh(0.4, 0.65))
	_write("ult_deadeye", _chime(0.6, [659.25, 987.77]))
	_write("ult_resupply", _thud(0.5, 180.0, 0.7))
	_write("ult_swarm", _sonar(1.0))
	_write("ult_oracle", _sonar(1.1))
	_write("ult_rail", _energy_shot(0.5))
	_write("round_start", _chime(0.9, [392.0, 523.25]))
	_write("round_end", _chime(0.9, [523.25, 392.0]))
	_write("ui_click", _tone(0.045, 2200.0, 0.015, 0.28))
	_write("ambient_loop", _ambient(30.0))


# --- synthesis --------------------------------------------------------------

func _buffer(duration: float) -> PackedFloat32Array:
	var n := int(duration * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	return buf


func _gunshot(duration: float, tau: float, cutoff: float, thump_hz: float, gain: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var n := buf.size()
	var lp := 0.0
	var alpha := clampf(cutoff / float(RATE) * 6.283, 0.02, 1.0)
	for i in n:
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * alpha
		var env := exp(-t / tau)
		var thump := sin(TAU * thump_hz * t * (1.0 - t * 0.6)) * exp(-t / (tau * 2.0))
		buf[i] = (lp * 0.85 + thump * 0.55) * env * gain
	_soft_clip(buf, 0.9)
	return buf


func _energy_shot(duration: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		var f := lerpf(1500.0, 260.0, clampf(t / duration, 0.0, 1.0))
		phase += TAU * f / RATE
		var env := exp(-t / 0.07)
		var noise := _rng.randf_range(-1.0, 1.0) * 0.15
		buf[i] = (sin(phase) * 0.6 + sin(phase * 2.01) * 0.25 + noise) * env * 0.7
	_soft_clip(buf, 0.9)
	return buf


func _tone(duration: float, freq: float, tau: float, gain: float, sweep_to: float = 0.0) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		var f := freq
		if sweep_to > 0.0:
			f = lerpf(freq, sweep_to, clampf(t / maxf(0.001, duration), 0.0, 1.0))
		phase += TAU * f / RATE
		buf[i] = sin(phase) * exp(-t / maxf(0.005, tau)) * gain
	return buf


func _click(duration: float, freq: float, gain: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		phase += TAU * freq / RATE
		var noise := _rng.randf_range(-1.0, 1.0) * exp(-t / 0.012)
		buf[i] = (sin(phase) * 0.4 + noise * 0.6) * exp(-t / 0.03) * gain
	return buf


func _thud(duration: float, freq: float, gain: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	var lp := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		phase += TAU * freq * (1.0 - t / duration * 0.5) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * 0.08
		buf[i] = (sin(phase) * 0.7 + lp * 0.5) * exp(-t / (duration * 0.35)) * gain
	return buf


func _whoosh(duration: float, gain: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var lp := 0.0
	var hp := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		var k := t / duration
		var alpha := lerpf(0.02, 0.35, sin(k * PI))
		var noise := _rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * alpha
		hp = lp - hp * 0.2
		var env := sin(k * PI)
		buf[i] = hp * env * gain
	return buf


func _sonar(duration: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		phase += TAU * 880.0 / RATE
		var pulse := exp(-fmod(t, 0.24) / 0.05)
		buf[i] = sin(phase) * pulse * exp(-t / 0.4) * 0.4
	return buf


func _sweep(duration: float, from_hz: float, to_hz: float, gain: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		var f := lerpf(from_hz, to_hz, clampf(t / duration, 0.0, 1.0))
		phase += TAU * f / RATE
		var env := sin(clampf(t / duration, 0.0, 1.0) * PI)
		buf[i] = (sin(phase) * 0.6 + sin(phase * 2.0) * 0.2) * env * gain
	return buf


func _boom(duration: float, gain: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var phase := 0.0
	var lp := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		phase += TAU * lerpf(120.0, 40.0, t / duration) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * 0.03
		buf[i] = (sin(phase) * 0.8 + lp) * exp(-t / 0.16) * gain
	_soft_clip(buf, 0.95)
	return buf


func _chime(duration: float, notes: Array) -> PackedFloat32Array:
	var buf := _buffer(duration)
	for n in notes.size():
		var start := int(n * 0.16 * RATE)
		var freq := float(notes[n])
		var phase := 0.0
		for i in range(start, buf.size()):
			var t := float(i - start) / RATE
			phase += TAU * freq / RATE
			buf[i] += sin(phase) * exp(-t / 0.28) * 0.3
	_soft_clip(buf, 0.9)
	return buf


func _ambient(duration: float) -> PackedFloat32Array:
	var buf := _buffer(duration)
	var lp := 0.0
	var p1 := 0.0
	var p2 := 0.0
	for i in buf.size():
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * 0.0035
		p1 += TAU * 55.0 / RATE
		p2 += TAU * 82.5 / RATE
		var lfo := 0.5 + 0.5 * sin(TAU * t / 18.0)
		buf[i] = lp * 2.2 + sin(p1) * 0.05 * lfo + sin(p2) * 0.03 * (1.0 - lfo)
	# Crossfade the loop seam so it loops without a click.
	var fade := int(0.5 * RATE)
	for i in fade:
		var a := float(i) / float(fade)
		buf[i] = buf[i] * a + buf[buf.size() - fade + i] * (1.0 - a)
	_soft_clip(buf, 0.8)
	return buf


func _soft_clip(buf: PackedFloat32Array, ceiling: float) -> void:
	for i in buf.size():
		buf[i] = tanh(buf[i] * 1.2) * ceiling


func _write(sound_name: String, samples: PackedFloat32Array) -> void:
	var path := DIR + sound_name + ".wav"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write %s" % path)
		return
	var data := _wav_bytes(samples)
	file.store_buffer(data)
	file.close()


func _wav_bytes(samples: PackedFloat32Array) -> PackedByteArray:
	var n := samples.size()
	var out := PackedByteArray()
	out.resize(44 + n * 2)
	out.encode_u32(0, 0x46464952)          # RIFF
	out.encode_u32(4, 36 + n * 2)
	out.encode_u32(8, 0x45564157)          # WAVE
	out.encode_u32(12, 0x20746d66)         # fmt
	out.encode_u32(16, 16)
	out.encode_u16(20, 1)                  # PCM
	out.encode_u16(22, 1)                  # mono
	out.encode_u32(24, RATE)
	out.encode_u32(28, RATE * 2)
	out.encode_u16(32, 2)
	out.encode_u16(34, 16)
	out.encode_u32(36, 0x61746164)         # data
	out.encode_u32(40, n * 2)
	for i in n:
		var s := int(clampf(samples[i], -1.0, 1.0) * 32767.0)
		out.encode_s16(44 + i * 2, s)
	return out
