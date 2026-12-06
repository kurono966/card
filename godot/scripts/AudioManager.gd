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
const MAX_PLAYERS = 8

func _ready():
	for i in range(MAX_PLAYERS):
		var p = AudioStreamPlayer.new()
		add_child(p)
		players.append(p)

# 自分だけ鳴らす
func play(sound_name: String):
	_play_local(sound_name)

# 全員（通信相手も）鳴らす
@rpc("any_peer", "call_local")
func play_rpc(sound_name: String):
	_play_local(sound_name)

func _play_local(sound_name: String):
	if not SOUNDS.has(sound_name): return
	for p in players:
		if not p.playing:
			p.stream = load(SOUNDS[sound_name])
			p.play()
			return

func _exit_tree():
	# Release active playback when closing the game during a result sound.
	for player in players:
		player.stop()
		player.stream = null
