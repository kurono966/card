extends SceneTree

const Factory = preload("res://scripts/CardFactory.gd")
const Catalog = preload("res://scripts/CardData.gd")
var failures = 0

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error(message)

func _initialize():
	call_deferred("run")

func run():
	var Manager = load("res://scripts/GameManager.gd")
	var host_root = Node.new()
	host_root.name = "Host"
	root.add_child(host_root)
	var client_root = Node.new()
	client_root.name = "Client"
	root.add_child(client_root)
	var host_api = SceneMultiplayer.new()
	var client_api = SceneMultiplayer.new()
	set_multiplayer(host_api, host_root.get_path())
	set_multiplayer(client_api, client_root.get_path())
	var server_peer = ENetMultiplayerPeer.new()
	var error = server_peer.create_server(0, 1)
	if error != OK:
		push_error("Could not bind local test server: %s" % error)
		quit(1)
		return
	host_api.multiplayer_peer = server_peer
	var client_peer = ENetMultiplayerPeer.new()
	client_peer.create_client("127.0.0.1", server_peer.get_host().get_local_port())
	client_api.multiplayer_peer = client_peer
	var host = Manager.new()
	host.name = "Match"
	host_root.add_child(host)
	var client = Manager.new()
	client.name = "Match"
	client_root.add_child(client)
	for i in range(100):
		if client_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and not host_api.get_peers().is_empty(): break
		await create_timer(0.01).timeout
	if host_api.get_peers().is_empty():
		push_error("Local peers failed to connect")
		quit(1)
		return
	var client_id = client_api.get_unique_id()
	host.players = {1: host.create_player_state(1), client_id: host.create_player_state(client_id)}
	host.turn_player_id = 1
	var secret = Factory.create(Catalog.ALL_CARDS[0], 1, 0)
	host.players[1].hand = [secret]
	host.players[1].deck = [Factory.create(Catalog.ALL_CARDS[1], 1, 1)]
	host.players[client_id].hand = [Factory.create(Catalog.ALL_CARDS[2], client_id, 0)]
	host.broadcast_state()
	await create_timer(0.1).timeout
	check(client.players.size() == 2, "Client must receive state")
	if client.players.size() == 2:
		check(client.players[1].hand == [null], "Network packets must hide opponent hand")
		check(client.players[1].deck == [null], "Network packets must hide deck order")
		check(client.players[client_id].hand[0].has("id"), "Client must receive its own hand")
	# Knowing an ID must not grant permission to play its card.
	client.play_card.rpc_id(1, secret.instance_id, true)
	client.next_phase.rpc_id(1)
	await create_timer(0.1).timeout
	check(host.players[1].hand.size() == 1 and host.players[1].mana_cards.is_empty(), "Spoofed enemy card play must be rejected over RPC")
	check(host.current_phase == host.Phase.MAIN_PHASE_1, "Inactive peer cannot advance phase")
	var received_damage = []
	var received_combat = []
	var received_buffs = []
	client.damage_dealt.connect(func(target, amount, healing): received_damage.append([target, amount, healing]))
	client.combat_struck.connect(func(source, target, amount): received_combat.append([source, target, amount]))
	client.buff_applied.connect(func(player, kind): received_buffs.append([player, kind]))
	host.notify_combat_struck.rpc("public_attacker", "player_" + str(client_id), 4)
	host.damage_dealt.emit("player_" + str(client_id), 4, false)
	host.buff_applied.emit(1, "atk_boost")
	await create_timer(0.1).timeout
	check(received_damage.size() == 1 and received_damage[0][1] == 4, "Remote peers must receive damage presentation exactly once")
	check(received_combat.size() == 1, "Remote peers must receive attack trails")
	check(received_buffs.size() == 1, "Remote peers must receive buff effects")
	# Presentation RPCs must not mutate authoritative life totals.
	check(host.players[client_id].life == 20 and client.players[client_id].life == 20, "Effects must not apply damage a second time")

	host.players[client_id].life = 0
	host.broadcast_state()
	await create_timer(0.1).timeout
	check(client.game_over and client.winner_id == 1, "Result must synchronize to remote peer")
	host.game_over = true
	client.game_over = true
	server_peer.close()
	client_peer.close()
	host_root.queue_free()
	client_root.queue_free()
	await process_frame
	print("Network checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
