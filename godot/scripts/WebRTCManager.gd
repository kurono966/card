extends Node

# --- Configuration ---
const SIGNALING_URL = "wss://celebrated-flexibility-production-246b.up.railway.app"
# For local testing, we can omit STUN or use it. Let's keep it but ensure polling.
const STUN_SERVER = "stun:stun.l.google.com:19302"

# --- Signals ---
signal matchmaking_started
signal match_found(is_host)
signal connection_established
signal matchmaking_failed(reason: String)

# --- State ---
var ws: WebSocketPeer = WebSocketPeer.new()
var rtc_peer: WebRTCMultiplayerPeer = WebRTCMultiplayerPeer.new()
var target_socket_id = ""
var is_host = false
var peer_connection: WebRTCPeerConnection
var matchmaking_elapsed = 0.0
var connection_elapsed = 0.0
var rtc_connected = false

const MATCHMAKING_TIMEOUT = 60.0
const CONNECTION_TIMEOUT = 30.0

func _ready():
	set_process(false)
	multiplayer.peer_connected.connect(_on_peer_connected)

func start_matchmaking():
	stop_connection()
	GameManager.is_solo = false
	if ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		ws.close() # Reset

	var err = ws.connect_to_url(SIGNALING_URL)
	if err != OK:
		_fail("シグナリングサーバーに接続できません (%s)" % error_string(err))
		return
	matchmaking_elapsed = 0.0
	set_process(true)
	matchmaking_started.emit()
	print("[WebRTC] Connecting to signaling server...")

func _process(_delta):
	ws.poll()
	var state = ws.get_ready_state()

	if state == WebSocketPeer.STATE_OPEN:
		if target_socket_id == "" and not is_host:
			var msg = {"type": "join_matchmaking"}
			ws.send_text(JSON.stringify(msg))
			target_socket_id = "waiting"
			matchmaking_elapsed = 0.0

		while ws.get_available_packet_count() > 0:
			var packet = ws.get_packet()
			_handle_signaling_message(packet.get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED and target_socket_id != "" and not rtc_connected:
		_fail("シグナリングサーバーとの接続が切れました")
		return
	elif state == WebSocketPeer.STATE_CONNECTING or (state == WebSocketPeer.STATE_CLOSED and not rtc_connected):
		matchmaking_elapsed += _delta
		if matchmaking_elapsed >= MATCHMAKING_TIMEOUT:
			_fail("シグナリングサーバーへの接続がタイムアウトしました")
			return

	if target_socket_id == "waiting" and state != WebSocketPeer.STATE_CLOSED:
		matchmaking_elapsed += _delta
		if matchmaking_elapsed >= MATCHMAKING_TIMEOUT:
			_fail("対戦相手が見つかりませんでした。もう一度お試しください")
			return
	elif not target_socket_id.is_empty() and not rtc_connected:
		connection_elapsed += _delta
		if connection_elapsed >= CONNECTION_TIMEOUT:
			_fail("P2P 接続がタイムアウトしました。ネットワークを確認して再度お試しください")
			return

	# CRITICAL: Only poll the peer connection on non-web platforms.
	# Browser handles this internally.
	if not OS.has_feature("web"):
		if peer_connection:
			peer_connection.poll()

	if rtc_peer:
		rtc_peer.poll()

func _handle_signaling_message(message_str):
	var json = JSON.parse_string(message_str)
	if not json is Dictionary: return

	match json.get("type", ""):
		"match_found":
			if target_socket_id != "waiting" or not json.has_all(["targetId", "isHost"]): return
			if not json["targetId"] is String or not json["isHost"] is bool: return
			target_socket_id = json["targetId"]
			is_host = json["isHost"]
			connection_elapsed = 0.0
			print("[WebRTC] Match found! Target: ", target_socket_id, " Host: ", is_host)
			if _setup_rtc(): match_found.emit(is_host)

		"signal":
			print("[WebRTC] Received signal from: ", json.get("fromId", "unknown"))
			if json.get("fromId", "") == target_socket_id:
				_handle_rtc_signal(json.get("signal", {}))
		"peer_disconnected":
			_fail("対戦相手との接続が切れました")
		"error":
			_fail("接続サーバーエラー: %s" % json.get("message", "不明なエラー"))

func _setup_rtc() -> bool:
	rtc_peer = WebRTCMultiplayerPeer.new()
	# Standard STUN servers for internet connectivity
	var config = {
		"iceServers": [
			{ "urls": ["stun:stun.l.google.com:19302"] },
			{ "urls": ["stun:stun1.l.google.com:19302"] }
		]
	}

	peer_connection = WebRTCPeerConnection.new()
	# Connect signals BEFORE initialize
	peer_connection.session_description_created.connect(_on_session_description_created)
	peer_connection.ice_candidate_created.connect(_on_ice_candidate_created)

	var err = peer_connection.initialize(config)
	if err != OK:
		_fail("P2P 接続を初期化できません (%s)" % error_string(err))
		return false

	if is_host:
		err = rtc_peer.create_server()
		if err == OK: err = rtc_peer.add_peer(peer_connection, 2)
		print("[WebRTC] RTC Setup as Host. Creating offer...")
		if err == OK: err = peer_connection.create_offer()
	else:
		err = rtc_peer.create_client(2)
		if err == OK: err = rtc_peer.add_peer(peer_connection, 1)
		print("[WebRTC] RTC Setup as Client. Waiting for offer...")
	if err != OK:
		_fail("P2P 接続を開始できません (%s)" % error_string(err))
		return false

	multiplayer.multiplayer_peer = rtc_peer
	return true

func _on_session_description_created(type, sdp):
	print("[WebRTC] Session description created: ", type)
	var err = peer_connection.set_local_description(type, sdp)
	if err != OK:
		_fail("P2P 接続情報を設定できません (%s)" % error_string(err))
		return

	var msg = {
		"type": "signal",
		"targetId": target_socket_id,
		"signal": {
			"type": "sdp",
			"sdp_type": type,
			"sdp": sdp
		}
	}
	_send_signal(msg)

func _on_ice_candidate_created(mid, index, sdp):
	var msg = {
		"type": "signal",
		"targetId": target_socket_id,
		"signal": {
			"type": "ice",
			"mid": mid,
			"index": index,
			"sdp": sdp
		}
	}
	_send_signal(msg)

func _send_signal(message: Dictionary):
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		_fail("接続情報を送信できません。シグナリングサーバーとの接続が切れました")
		return
	var err = ws.send_text(JSON.stringify(message))
	if err != OK:
		_fail("接続情報を送信できません (%s)" % error_string(err))

func _handle_rtc_signal(signal_data):
	if not peer_connection or not signal_data is Dictionary: return

	if signal_data.get("type") == "sdp":
		var type = signal_data.get("sdp_type", "")
		var sdp = signal_data.get("sdp", "")
		if not type in ["offer", "answer"] or sdp.is_empty(): return
		print("[WebRTC] Applying remote SDP: ", type)
		var err = peer_connection.set_remote_description(type, sdp)
		if err != OK:
			_fail("対戦相手の接続情報を適用できません (%s)" % error_string(err))
			return
		# set_remote_description("offer", ...) emits session_description_created
		# with the generated answer. Godot 4 has no create_answer() method.
	elif signal_data.get("type") == "ice":
		if signal_data.has_all(["mid", "index", "sdp"]):
			peer_connection.add_ice_candidate(signal_data["mid"], signal_data["index"], signal_data["sdp"])

func _on_peer_connected(_peer_id: int):
	if rtc_connected: return
	rtc_connected = true
	connection_established.emit()

func _fail(reason: String):
	print("[WebRTC] ", reason)
	stop_connection()
	matchmaking_failed.emit(reason)

func stop_connection():
	set_process(false)
	if ws.get_ready_state() != WebSocketPeer.STATE_CLOSED: ws.close()
	ws = WebSocketPeer.new()
	if peer_connection:
		peer_connection.close()
		peer_connection = null
	rtc_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	target_socket_id = ""
	is_host = false
	rtc_connected = false
	matchmaking_elapsed = 0.0
	connection_elapsed = 0.0
