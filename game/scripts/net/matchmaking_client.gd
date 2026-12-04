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
## Privater Raum: Stand (Code, Modus, Spieler drin, Spieler noetig, bin ich der Host).
signal room_update(code: String, mode: String, players: int, needed: int, is_host: bool)
## Raum ist voll bzw. vom Host gestartet - Match-Server wird gerade hochgefahren.
signal room_starting

var _ws: WebSocketPeer = WebSocketPeer.new()
var _connecting: bool = false
var _searching: bool = false
var _pending_mode: String = "1v1"
## Erste Nachricht nach dem Verbinden (Suche, Raum erstellen oder Raum beitreten).
var _pending_msg: Dictionary = {}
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
			_send(_pending_msg)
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
	_connect_with({"type": "find_match", "mode": mode, "player_uid": str(Time.get_ticks_usec()), "version": NetVersion.VALUE, "name": MatchConfig.player_name})

## Privaten Raum erstellen - der Server schickt den Code zurueck (room_update).
func create_room(mode: String) -> void:
	_connect_with({"type": "create_room", "mode": mode, "version": NetVersion.VALUE, "name": MatchConfig.player_name})

## Einem Raum per Code beitreten (aus dem Einladungslink).
func join_room(code: String) -> void:
	_connect_with({"type": "join_room", "code": code, "version": NetVersion.VALUE, "name": MatchConfig.player_name})

## Revanche: Raum mit festem Code betreten - gibt es ihn noch nicht, wird er erstellt.
func rematch_room(code: String, mode: String) -> void:
	_connect_with({"type": "rematch_room", "code": code, "mode": mode, "version": NetVersion.VALUE, "name": MatchConfig.player_name})

## Host startet den Raum vorzeitig (2v2 mit 2-3 Spielern, Rest spielt die KI).
func start_room() -> void:
	if _searching and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_send({"type": "start_room"})

func _connect_with(first_msg: Dictionary) -> void:
	_pending_mode = first_msg.get("mode", "1v1")
	_pending_msg = first_msg
	if _searching:
		_ws.close()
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
		# Bei Raeumen bestimmt der Raum den Modus (wer per Link beitritt, hat keinen gewaehlt).
		if msg.has("mode"):
			MatchConfig.mode = msg.get("mode", MatchConfig.mode)
		MatchConfig.online_names = msg.get("names", [])
		MatchConfig.online_ai_slots = []
		for s in msg.get("ai_slots", []):
			MatchConfig.online_ai_slots.append(int(s))
		match_found.emit(msg.get("server_host", ""), int(msg.get("server_port", 0)), int(msg.get("slot", 0)), msg.get("team", ""), msg.get("token", ""))
	elif type == "room_update":
		room_update.emit(msg.get("code", ""), msg.get("mode", "1v1"), int(msg.get("players", 1)), int(msg.get("needed", 2)), bool(msg.get("host", false)))
	elif type == "room_starting":
		if msg.has("mode"):
			MatchConfig.mode = msg.get("mode", MatchConfig.mode)
		room_starting.emit()
	elif type == "no_match":
		_searching = false
		no_match.emit()
	elif type == "search_cancelled":
		_searching = false
		search_cancelled.emit()
	elif type == "error":
		_searching = false
		search_failed.emit(msg.get("reason", "unknown"))
