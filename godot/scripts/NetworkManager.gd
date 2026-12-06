extends Node

const DEFAULT_PORT = 12345
const MAX_CLIENTS = 2

signal server_created
signal connection_failed
signal connection_succeeded
signal player_connected(peer_id)
signal player_disconnected(peer_id)

func host_game():
	var peer = ENetMultiplayerPeer.new()
	var error = peer.create_server(DEFAULT_PORT, MAX_CLIENTS)
	if error != OK:
		print("Failed to host: ", error)
		return error
	
	multiplayer.multiplayer_peer = peer
	server_created.emit()
	print("Hosting on port ", DEFAULT_PORT)
	return OK

func join_game(address):
	if address == "":
		address = "127.0.0.1"
	
	var peer = ENetMultiplayerPeer.new()
	var error = peer.create_client(address, DEFAULT_PORT)
	if error != OK:
		print("Failed to join: ", error)
		return error
	
	multiplayer.multiplayer_peer = peer
	print("Connecting to ", address)
	return OK

func _ready():
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.connected_to_server.connect(_on_connection_succeeded)
	multiplayer.peer_connected.connect(_on_player_connected)
	multiplayer.peer_disconnected.connect(_on_player_disconnected)

func _on_connection_failed():
	connection_failed.emit()

func _on_connection_succeeded():
	connection_succeeded.emit()

func _on_player_connected(peer_id):
	player_connected.emit(peer_id)

func _on_player_disconnected(peer_id):
	player_disconnected.emit(peer_id)
