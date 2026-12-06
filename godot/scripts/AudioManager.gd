extends Node

# 音声ファイルのパス
const SOUNDS = {
	"hover": "res://assets/sounds/movecursor.mp3",
	"play": "res://assets/sounds/shoot.mp3",
	"damage": "res://assets/sounds/damage.mp3",
	"cancel": "res://assets/sounds/cancel.mp3",
	"game_over": "res://assets/sounds/gameover.mp3",
	"victory": "res://assets/sounds/enemydeath.mp3"
}

var players = []
var mana_charge_stream: AudioStreamWAV
const MAX_PLAYERS = 8

func _ready():
	for i in range(MAX_PLAYERS):
		var p = AudioStreamPlayer.new()
		add_child(p)
		players.append(p)
	mana_charge_stream = _build_mana_charge_stream()

# 自分だけ鳴らす
func play(sound_name: String):
	_play_local(sound_name)

# 全員（通信相手も）鳴らす
@rpc("any_peer", "call_local")
func play_rpc(sound_name: String):
	_play_local(sound_name)

func _play_local(sound_name: String):
	if sound_name == "mana":
		_play_stream(mana_charge_stream)
		return
	if not SOUNDS.has(sound_name): return
	_play_stream(load(SOUNDS[sound_name]))

func _play_stream(stream: AudioStream):
	if not stream: return
	for p in players:
		if not p.playing:
			p.stream = stream
			p.play()
			return

func _build_mana_charge_stream() -> AudioStreamWAV:
	# A short rising chime for charging mana, generated without external assets.
	const SAMPLE_RATE = 22050
	const DURATION = 0.72
	var starts = [0.0, 0.09, 0.2, 0.32]
	var frequencies = [440.0, 659.25, 880.0, 1174.66]
	var frame_count = int(SAMPLE_RATE * DURATION)
	var data = PackedByteArray()
	data.resize(frame_count * 2)
	for frame in range(frame_count):
		var time = float(frame) / SAMPLE_RATE
		var sample = 0.0
		for note in range(starts.size()):
			var age = time - starts[note]
			if age < 0.0: continue
			var envelope = minf(1.0, age / 0.012) * exp(-4.2 * age)
			var frequency = frequencies[note]
			sample += envelope * (sin(TAU * frequency * age) + 0.24 * sin(TAU * frequency * 2.01 * age))
		var fade = minf(1.0, (DURATION - time) / 0.08)
		var value = int(round(clampf(sample * fade * 0.2, -1.0, 1.0) * 32767.0))
		data[frame * 2] = value & 0xff
		data[frame * 2 + 1] = (value >> 8) & 0xff
	var stream = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = data
	return stream

func _exit_tree():
	# Release active playback when closing the game during a result sound.
	for player in players:
		player.stop()
		player.stream = null
