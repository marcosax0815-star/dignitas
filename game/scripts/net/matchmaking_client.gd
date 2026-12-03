extends Node

## Gehoert zu MainMenu (kein Autoload - die ganze Suche findet nur innerhalb des Menues
## statt). Kapselt die WebSocket/JSON-Verbindung zum Matchmaking-Server (gleiches Protokoll
## wie matchmaking_server.gd's client-seitiger WS-Listener). WebSocket statt rohem TCP, weil
## das im Browser-Export (HTML5/WASM) die einzige ansprechbare Transportart ist.

signal search_status(text: String)
signal match_found(host: String, port: int, slot: int, team: String, token: String)
signal search_failed(reason: String)
signal search_cancelled
## Server hat niemanden gefunden (nach der Wartezeit) -> offline gegen die KI.
signal no_match

var _ws: WebSocketPeer = WebSocketPeer.new()
var _connecting: bool = false
var _searching: bool = false
var _pending_mode: String = "1v1"
## Verhindert, dass find_match mehrfach gesendet wird, waehrend der Socket offen bleibt.
var _handshake_done: bool = false

func _process(_delta: float) -> void:
	if not _connecting and not _searching:
		return
	_ws.poll()
	var state: int = _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _handshake_done:
			_handshake_done = true
			_connecting = false
			_send({"type": "find_match", "mode": _pending_mode, "player_uid": str(Time.get_ticks_usec()), "version": NetVersion.VALUE})
		while _ws.get_available_packet_count() > 0:
			var parsed: Variant = JSON.parse_string(_ws.get_packet().get_string_from_utf8())
			if parsed is Dictionary:
				_handle_message(parsed)
	elif state == WebSocketPeer.STATE_CLOSED:
		if _connecting or _searching:
			_connecting = false
			_searching = false
			search_failed.emit("connection_lost")

func start_search(mode: String) -> void:
	_pending_mode = mode
	_ws = WebSocketPeer.new()
	_handshake_done = false
	var err: Error = _ws.connect_to_url(NetConfig.matchmaking_url())
	if err != OK:
		search_failed.emit("connect_error_%d" % err)
		return
	_connecting = true
	_searching = true
	search_status.emit("Connecting...")

func cancel_search() -> void:
	if _searching:
		_send({"type": "cancel_search"})
	_connecting = false
	_searching = false
	_ws.close()

func _send(data: Dictionary) -> void:
	_ws.send_text(JSON.stringify(data))

func _handle_message(msg: Dictionary) -> void:
	var type: String = msg.get("type", "")
	if type == "searching":
		search_status.emit("Searching for opponent...")
	elif type == "match_found":
		_searching = false
		MatchConfig.online_ai_slots = []
		for s in msg.get("ai_slots", []):
			MatchConfig.online_ai_slots.append(int(s))
		match_found.emit(msg.get("server_host", ""), int(msg.get("server_port", 0)), int(msg.get("slot", 0)), msg.get("team", ""), msg.get("token", ""))
	elif type == "no_match":
		_searching = false
		no_match.emit()
	elif type == "search_cancelled":
		_searching = false
		search_cancelled.emit()
	elif type == "error":
		_searching = false
		search_failed.emit(msg.get("reason", "unknown"))
