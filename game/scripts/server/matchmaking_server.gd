extends Node

## Dauerhaft laufender Prozess (siehe DEPLOYMENT.md/systemd-Unit). Zwei getrennte Listener:
##
## - ws_listen_port: WebSocket/JSON, fuer alle Spieler-Clients (Browser UND native Builds -
##   seit dem Browser-Support laeuft auch main_menu.gd komplett ueber WebSocket). Reine
##   Warteschlangen-Logik, keine Tick-Simulation. Wird von nginx als wss:// nach aussen
##   gespiegelt (siehe DEPLOYMENT.md).
## - listen_port: rohes TCP/JSON (NetMessage-Framing), ausschliesslich fuer den internen
##   "match_alive"-Rueckkanal von frisch gespawnten Match-Server-Prozessen. Laeuft immer
##   localhost-zu-localhost auf demselben Host, nie ueber das Internet/den Browser - bleibt
##   deshalb bewusst beim einfacheren rohen TCP.
##
## Paart Spieler nach Modus FIFO und startet bei genug Spielern automatisch einen dedizierten
## Match-Server-Prozess (scenes/server/DedicatedMatchServer.tscn) auf einem freien Port.

@export var listen_port: int = 7777
@export var ws_listen_port: int = 7778
@export var poll_interval: float = 0.05
## Wie lange ein gespawnter Match-Server Zeit hat, sich per "match_alive" zurueckzumelden,
## bevor er als fehlgeschlagen gilt und der Port wieder freigegeben wird.
@export var spawn_confirm_timeout: float = 10.0
## Fuer echte Deployments durch die tatsaechliche Domain/VPS-IP ersetzen (per --public-host=
## CLI-Argument, siehe _apply_cli_overrides) - localhost ist nur fuer lokale Tests richtig.
@export var public_host: String = "127.0.0.1"

var _internal_server := TCPServer.new()
var _ws_server := TCPServer.new()

## Verbindungen auf dem internen match_alive-Kanal: {peer, reader}.
var _internal_clients: Array = []
## Verbundene, noch nicht gematchte WebSocket-Clients. Jeder Eintrag: {ws, mode, uid}.
var _clients: Array = []
var queue_1v1: Array = []
var queue_2v2: Array = []
var _port_pool := PortPool.new()
## Gespawnte, noch laufende Matches: {match_id, pid, port, mode, spawn_time, confirmed}.
var _spawned_matches: Array = []
## Private Raeume (Einladungslink): Code -> {mode, clients, created}. clients[0] ist der Host.
var rooms: Dictionary = {}
## Ohne leicht verwechselbare Zeichen (0/O, 1/I/L).
const ROOM_CHARS: String = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
const ROOM_CODE_LENGTH: int = 4
## Raum verfaellt, wenn er so lange nicht gestartet wurde.
const ROOM_MAX_AGE: float = 1800.0
var _room_ping_timer: float = 0.0

## Live-Zahlen fuer https://.../live (wird alle 2 s als JSON geschrieben, leer = aus).
var stats_file: String = ""
## Rangliste (Siegesserien): Daten-Ordner (bleibt bei Updates erhalten, wenn ein Volume
## gemountet ist) und oeffentliche Datei fuers Hauptmenue.
var data_dir: String = ""
var board_file: String = ""
var leaderboard := Leaderboard.new()
## Forfeit-Siege zaehlen nur, wenn das Match mindestens so lange lief (sonst: Freund joint und
## geht sofort wieder = geschenkter Sieg).
const MIN_SECONDS_FOR_FORFEIT_WIN: float = 60.0
## Offline-Spiele gegen die KI: der Browser meldet Start und Ergebnis. Ein Sieg zaehlt nur, wenn
## seit dem Start mindestens so viel Zeit vergangen ist (ein Match dauert 4 Minuten).
const OFFLINE_MIN_SECONDS: float = 200.0
## Wer so kurz nach dem Start wieder geht (z.B. falscher Modus angeklickt), verliert nichts.
const OFFLINE_GRACE_SECONDS: float = 20.0
## uid -> {"ticket", "started", "name"} - laufendes Offline-Spiel je Spieler.
var _offline: Dictionary = {}
var _stats_timer: float = 0.0
var _stats_day: String = ""
var _today_matches: int = 0
var _today_players: int = 0
var _today_ai_matches: int = 0

var _godot_executable: String = OS.get_executable_path()
var _project_path: String = ProjectSettings.globalize_path("res://")

func _ready() -> void:
	# Nur Vermittlung - 30 Durchlaeufe/s reichen, spart Server-CPU.
	Engine.max_fps = 30
	_apply_cli_overrides()
	leaderboard.setup(data_dir, board_file)
	var err_internal: Error = _internal_server.listen(listen_port)
	var err_ws: Error = _ws_server.listen(ws_listen_port)
	print("matchmaking_server: internal(match_alive) auf Port ", listen_port, " err=", err_internal,
		" | client(WebSocket) auf Port ", ws_listen_port, " err=", err_ws)

	var timer := Timer.new()
	timer.wait_time = poll_interval
	timer.autostart = true
	timer.timeout.connect(_poll)
	add_child(timer)

func _apply_cli_overrides() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			listen_port = int(arg.substr(7))
		elif arg.begins_with("--ws-port="):
			ws_listen_port = int(arg.substr(10))
		elif arg.begins_with("--public-host="):
			public_host = arg.substr(14)
		elif arg.begins_with("--stats-file="):
			stats_file = arg.substr(13)
		elif arg.begins_with("--data-dir="):
			data_dir = arg.substr(11)
		elif arg.begins_with("--board-file="):
			board_file = arg.substr(13)

func _poll() -> void:
	_poll_internal_server()
	_poll_ws_clients()
	_try_pair("1v1", queue_1v1, 2)
	_try_pair("2v2", queue_2v2, 4)
	_check_wait_timeouts()
	_check_rooms()
	_poll_spawned_matches()
	_stats_timer += poll_interval
	if _stats_timer >= 2.0:
		_stats_timer = 0.0
		_write_stats()

func _today() -> String:
	var d: Dictionary = Time.get_datetime_dict_from_system(true)
	return "%04d-%02d-%02d" % [d.year, d.month, d.day]

## Live-Zahlen: wer gerade sucht und wer gerade in Online-Matches spielt (nur echte Menschen, die
## im Spiel auf Multiplayer gedrueckt haben - Bots/Crawler kommen nie bis hierher).
func _write_stats() -> void:
	if stats_file.is_empty():
		return
	var in_matches: int = 0
	var ai_in_matches: int = 0
	var running: int = 0
	for m in _spawned_matches:
		if not m.confirmed:
			continue
		running += 1
		in_matches += m.clients.size()
		ai_in_matches += m.get("ai_count", 0)
	var data := {
		"updated": Time.get_unix_time_from_system(),
		"searching_1v1": queue_1v1.size(),
		"searching_2v2": queue_2v2.size(),
		"matches_running": running,
		"players_in_matches": in_matches,
		"ai_in_matches": ai_in_matches,
		"today": _stats_day,
		"today_matches": _today_matches,
		"today_players": _today_players,
		"today_ai_matches": _today_ai_matches,
		"rooms_open": rooms.size(),
		"players_in_rooms": _players_in_rooms(),
	}
	var f := FileAccess.open(stats_file + ".tmp", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data))
	f.close()
	DirAccess.rename_absolute(stats_file + ".tmp", stats_file)

## Nach so vielen Sekunden Suche: 2v2 mit mindestens 2 Wartenden -> zusammen gegen KI(s),
## sonst bekommt der Spieler "no_match" und spielt offline gegen die KI.
const AI_FILL_SECONDS: float = 10.0

func _check_wait_timeouts() -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	for queue in [queue_1v1, queue_2v2]:
		var expired: bool = false
		for c in queue:
			if now - float(c.get("queued_at", now)) >= AI_FILL_SECONDS:
				expired = true
				break
		if not expired:
			continue
		if queue == queue_2v2 and queue.size() >= 2:
			# Alle Wartenden (2 oder 3) spielen zusammen, Rest fuellt die KI auf.
			var humans: Array = []
			while not queue.is_empty() and humans.size() < 4:
				humans.append(queue.pop_front())
			print("matchmaking_server: 2v2 mit ", humans.size(), " Spielern + KI")
			_spawn_match("2v2", humans)
		else:
			# Allein: Match gegen die KI auf dem Server (zaehlt dann auch fuer die Rangliste).
			var mode: String = "2v2" if queue == queue_2v2 else "1v1"
			for i in range(queue.size() - 1, -1, -1):
				var c: Dictionary = queue[i]
				if now - float(c.get("queued_at", now)) >= AI_FILL_SECONDS:
					queue.remove_at(i)
					print("matchmaking_server: ", mode, " allein gegen KI")
					_spawn_match(mode, [c], true, true)

## match_alive-Rueckkanal: unveraendertes rohes TCP/NetMessage-Framing.
func _poll_internal_server() -> void:
	while _internal_server.is_connection_available():
		var conn: StreamPeerTCP = _internal_server.take_connection()
		_internal_clients.append({"peer": conn, "reader": NetMessage.Reader.new()})

	for i in range(_internal_clients.size() - 1, -1, -1):
		var client: Dictionary = _internal_clients[i]
		var peer: StreamPeerTCP = client.peer
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_internal_clients.remove_at(i)
			continue
		var available: int = peer.get_available_bytes()
		if available > 0:
			var chunk: PackedByteArray = peer.get_data(available)[1]
			var messages: Array = client.reader.feed(chunk)
			for msg in messages:
				_handle_internal_message(client, msg)

func _handle_internal_message(client: Dictionary, msg: Dictionary) -> void:
	if msg.get("type", "") == "match_result":
		_apply_match_result(msg)
		client.peer.disconnect_from_host()
		return
	if msg.get("type", "") == "match_alive":
		var match_id: String = msg.get("match_id", "")
		for m in _spawned_matches:
			if m.match_id == match_id:
				if not m.confirmed:
					m.confirmed = true
					print("matchmaking_server: match ", match_id, " bestaetigt lebendig")
					_send_match_found(m)
		client.peer.disconnect_from_host()

## Offline-Spiel gegen die KI (Rangliste). Start: Ticket merken - lief noch ein altes Spiel,
## das nie beendet wurde (Tab zu), zaehlt das als Niederlage. Ergebnis: nur mit passendem Ticket,
## Sieg nur nach mindestens OFFLINE_MIN_SECONDS.
func _handle_offline(msg: Dictionary) -> void:
	var uid: String = Leaderboard.clean_uid(str(msg.get("player_uid", "")))
	var ticket: String = str(msg.get("ticket", "")).left(64)
	if uid.is_empty() or ticket.is_empty():
		return
	var name: String = MatchConfig.clean_name(str(msg.get("name", "")))
	var now: float = Time.get_ticks_msec() / 1000.0
	var open: Dictionary = _offline.get(uid, {})
	if str(msg.get("type", "")) == "offline_start":
		if not open.is_empty() and now - float(open.started) >= OFFLINE_GRACE_SECONDS:
			print("matchmaking_server: Offline-Spiel abgebrochen -> Niederlage")
			leaderboard.record(uid, name, false)
			leaderboard.save()
		_offline[uid] = {"ticket": ticket, "started": now}
		return
	if open.is_empty() or str(open.ticket) != ticket:
		return
	_offline.erase(uid)
	var elapsed: float = now - float(open.started)
	var won: bool = bool(msg.get("won", false))
	if won and elapsed < OFFLINE_MIN_SECONDS:
		print("matchmaking_server: Offline-Sieg nach nur ", int(elapsed), " s - nicht gewertet")
		return
	if not won and elapsed < OFFLINE_GRACE_SECONDS:
		return
	leaderboard.record(uid, name, won)
	leaderboard.save()
	print("matchmaking_server: Offline-Spiel gewertet (", "Sieg" if won else "Niederlage", ")")

## Match-Server meldet das Ende: Gewinner-Team bekommt +1 Serie, Verlierer faellt auf 0.
## Hat jemand verlassen, verliert er; seine Gegner bekommen den Sieg nur, wenn lange genug
## gespielt wurde. Nur gewertete Matches (Schnellsuche, auch gegen die KI).
func _apply_match_result(msg: Dictionary) -> void:
	var match_id: String = str(msg.get("match_id", ""))
	for m in _spawned_matches:
		if m.match_id != match_id or m.get("result_applied", false):
			continue
		m["result_applied"] = true
		if not m.get("ranked", false):
			print("matchmaking_server: Match ", match_id, " ungewertet (privater Raum)")
			return
		var winner_team: String = "left" if bool(msg.get("left_won", true)) else "right"
		var leaver: int = int(msg.get("leaver_slot", -1))
		var elapsed: float = float(msg.get("elapsed", 0.0))
		for i in range(m.clients.size()):
			var c: Dictionary = m.clients[i]
			var won: bool = m.teams[i] == winner_team
			var counts: bool = leaver < 0 or elapsed >= MIN_SECONDS_FOR_FORFEIT_WIN
			leaderboard.record(str(c.get("uid", "")), str(c.get("name", "")), won, counts)
		leaderboard.save()
		print("matchmaking_server: Ergebnis ", match_id, " -> ", winner_team, " gewinnt (Rangliste aktualisiert)")
		return

## Spieler-Clients: WebSocket-Handshake ueber die rohe TCP-Verbindung, danach Text-Frames
## mit demselben JSON-Vokabular wie zuvor (find_match/searching/match_found/...).
func _poll_ws_clients() -> void:
	while _ws_server.is_connection_available():
		var conn: StreamPeerTCP = _ws_server.take_connection()
		var ws := WebSocketPeer.new()
		ws.accept_stream(conn)
		_clients.append({"ws": ws})

	for i in range(_clients.size() - 1, -1, -1):
		var client: Dictionary = _clients[i]
		var ws: WebSocketPeer = client.ws
		ws.poll()
		var state: int = ws.get_ready_state()
		if state == WebSocketPeer.STATE_CLOSED:
			queue_1v1.erase(client)
			queue_2v2.erase(client)
			_leave_room(client)
			_clients.remove_at(i)
			continue
		if state != WebSocketPeer.STATE_OPEN or client.get("done", false):
			continue
		while ws.get_available_packet_count() > 0:
			var parsed: Variant = JSON.parse_string(ws.get_packet().get_string_from_utf8())
			if parsed is Dictionary:
				_handle_message(client, parsed)

func _handle_message(client: Dictionary, msg: Dictionary) -> void:
	var type: String = msg.get("type", "")
	if type == "offline_start" or type == "offline_result":
		_handle_offline(msg)
		return
	if type in ["find_match", "create_room", "join_room", "rematch_room"] and not _version_ok(client, msg):
		return
	if msg.has("name"):
		client["name"] = MatchConfig.clean_name(str(msg.get("name", "")))
	if type == "find_match":
		_leave_room(client)
		var mode: String = msg.get("mode", "1v1")
		client["uid"] = Leaderboard.clean_uid(str(msg.get("player_uid", "")))
		var queue: Array = queue_2v2 if mode == "2v2" else queue_1v1
		if not queue.has(client):
			client["queued_at"] = Time.get_ticks_msec() / 1000.0
			queue.append(client)
		_send(client.ws, {"type": "searching"})
	elif type == "cancel_search":
		queue_1v1.erase(client)
		queue_2v2.erase(client)
		_leave_room(client)
		_send(client.ws, {"type": "search_cancelled"})
	elif type == "create_room":
		_leave_queues_and_room(client)
		var code: String = _new_room_code()
		var mode2: String = "2v2" if msg.get("mode", "1v1") == "2v2" else "1v1"
		rooms[code] = {"mode": mode2, "clients": [client], "created": Time.get_ticks_msec() / 1000.0}
		client["room"] = code
		print("matchmaking_server: Raum ", code, " (", mode2, ") erstellt")
		_send_room_update(code)
	elif type == "join_room":
		var code2: String = str(msg.get("code", "")).strip_edges().to_upper()
		if client.get("room", "") == code2 and rooms.has(code2):
			_send_room_update(code2)
			return
		if not rooms.has(code2):
			_send(client.ws, {"type": "error", "reason": "room_not_found"})
			return
		var room: Dictionary = rooms[code2]
		if room.clients.size() >= _room_needed(room.mode):
			_send(client.ws, {"type": "error", "reason": "room_full"})
			return
		_leave_queues_and_room(client)
		room.clients.append(client)
		client["room"] = code2
		print("matchmaking_server: Raum ", code2, " ", room.clients.size(), "/", _room_needed(room.mode))
		if room.clients.size() >= _room_needed(room.mode):
			_start_room(code2)
		else:
			_send_room_update(code2)
	elif type == "rematch_room":
		# Revanche: fester Code (alter Code + "-2" ...). Gibt es den Raum schon -> beitreten,
		# sonst mit genau diesem Code erstellen.
		var code4: String = _clean_room_code(str(msg.get("code", "")))
		if code4.is_empty():
			_send(client.ws, {"type": "error", "reason": "room_not_found"})
			return
		if rooms.has(code4):
			if client.get("room", "") == code4:
				_send_room_update(code4)
				return
			var room4: Dictionary = rooms[code4]
			if room4.clients.size() >= _room_needed(room4.mode):
				_send(client.ws, {"type": "error", "reason": "room_full"})
				return
			_leave_queues_and_room(client)
			room4.clients.append(client)
			client["room"] = code4
			if room4.clients.size() >= _room_needed(room4.mode):
				_start_room(code4)
			else:
				_send_room_update(code4)
		else:
			_leave_queues_and_room(client)
			var mode4: String = "2v2" if msg.get("mode", "1v1") == "2v2" else "1v1"
			rooms[code4] = {"mode": mode4, "clients": [client], "created": Time.get_ticks_msec() / 1000.0}
			client["room"] = code4
			print("matchmaking_server: Revanche-Raum ", code4, " (", mode4, ") erstellt")
			_send_room_update(code4)
	elif type == "start_room":
		# Nur der Host, und erst ab 2 Spielern (Rest fuellt die KI auf).
		var code3: String = client.get("room", "")
		if rooms.has(code3) and is_same(rooms[code3].clients[0], client) and rooms[code3].clients.size() >= 2:
			_start_room(code3)

## Nur gleiche Versionen zusammen spielen lassen (sonst rechnen Client und Server anders).
func _version_ok(client: Dictionary, msg: Dictionary) -> bool:
	var version: int = int(msg.get("version", 0))
	if version == NetVersion.VALUE:
		return true
	var reason: String = "version_client_old" if version < NetVersion.VALUE else "version_server_old"
	if version == 0:
		# Ganz alte Version ohne Versions-Check zeigt den Text direkt an.
		reason = "New version at " + public_host
	_send(client.ws, {"type": "error", "reason": reason})
	return false

# --- Private Raeume -------------------------------------------------------------------------

## Nur Buchstaben, Ziffern und "-", hoechstens 16 Zeichen.
func _clean_room_code(code: String) -> String:
	var out: String = ""
	for ch in code.strip_edges().to_upper():
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "-":
			out += ch
	return out.left(16)

func _room_needed(mode: String) -> int:
	return 4 if mode == "2v2" else 2

func _new_room_code() -> String:
	while true:
		var code: String = ""
		for i in range(ROOM_CODE_LENGTH):
			code += ROOM_CHARS[randi() % ROOM_CHARS.length()]
		if not rooms.has(code):
			return code
	return ""

func _leave_queues_and_room(client: Dictionary) -> void:
	queue_1v1.erase(client)
	queue_2v2.erase(client)
	_leave_room(client)

## Spieler verlaesst seinen Raum (Abbrechen/Tab zu). Leerer Raum wird geloescht; ging der Host,
## wird der naechste Spieler Host.
func _leave_room(client: Dictionary) -> void:
	var code: String = client.get("room", "")
	client.erase("room")
	if code.is_empty() or not rooms.has(code):
		return
	var room: Dictionary = rooms[code]
	room.clients.erase(client)
	if room.clients.is_empty():
		rooms.erase(code)
		print("matchmaking_server: Raum ", code, " geschlossen")
	else:
		_send_room_update(code)

func _send_room_update(code: String) -> void:
	var room: Dictionary = rooms[code]
	for i in range(room.clients.size()):
		_send(room.clients[i].ws, {
			"type": "room_update", "code": code, "mode": room.mode,
			"players": room.clients.size(), "needed": _room_needed(room.mode), "host": i == 0,
		})

func _start_room(code: String) -> void:
	var room: Dictionary = rooms[code]
	rooms.erase(code)
	for c in room.clients:
		c.erase("room")
	print("matchmaking_server: Raum ", code, " startet mit ", room.clients.size(), " Spielern")
	for c in room.clients:
		_send(c.ws, {"type": "room_starting", "mode": room.mode})
	_spawn_match(room.mode, room.clients, false)

func _players_in_rooms() -> int:
	var n: int = 0
	for code in rooms:
		n += rooms[code].clients.size()
	return n

## Alte Raeume aufraeumen und regelmaessig ein Lebenszeichen schicken (haelt die Verbindung
## durch Proxys hindurch offen, waehrend man auf den Freund wartet).
func _check_rooms() -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	for code in rooms.keys():
		if now - float(rooms[code].created) > ROOM_MAX_AGE:
			for c in rooms[code].clients:
				c.erase("room")
				_send(c.ws, {"type": "error", "reason": "room_expired"})
			rooms.erase(code)
	_room_ping_timer += poll_interval
	if _room_ping_timer >= 20.0:
		_room_ping_timer = 0.0
		for code in rooms:
			_send_room_update(code)

func _send(ws: WebSocketPeer, data: Dictionary) -> void:
	# Client kann sich inzwischen schon getrennt haben (z.B. Suche abgebrochen).
	if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(JSON.stringify(data))

func _try_pair(mode: String, queue: Array, needed: int) -> void:
	while queue.size() >= needed:
		var matched: Array = []
		for i in range(needed):
			matched.append(queue.pop_front())
		_spawn_match(mode, matched)

## Reserviert einen Port, generiert pro Spieler ein Einmal-Token, startet den dedizierten
## Server per OS.create_process() mit allen Slot/Token/Team-Daten als CLI-Argumente und
## schickt jedem Client seine match_found-Antwort.
## ranked: zaehlt fuer die Rangliste (Schnellsuche ja, private Raeume nein).
## fallback: KI-Ersatz nach der Wartezeit - ist kein Port frei, spielt der Client offline.
func _spawn_match(mode: String, clients: Array, ranked: bool = true, fallback: bool = false) -> void:
	var port: int = _port_pool.allocate()
	if port == -1:
		for c in clients:
			_send(c.ws, {"type": "no_match"} if fallback else {"type": "error", "reason": "server_full"})
			# Nicht sofort erase()/close(): send_text() puffert nur, das eigentliche
			# Rausschreiben passiert erst beim naechsten poll() in _poll_ws_clients() - der
			# Client bleibt bewusst noch in _clients, bis er sich selbst trennt (STATE_CLOSED-
			# Zweig raeumt dann auf), sonst ginge die gepufferte Nachricht verloren.
			c["done"] = true
		return

	var match_id: String = str(Time.get_ticks_usec()) + "-" + str(port)
	# Team-Reihenfolge folgt match_setup.gd's bestehendem Slot-Layout: Slot 0/1 = linkes Team,
	# Slot 2/3 = rechtes Team (bei 1v1 nur Slot 0/1, je ein Team).
	var teams: Array = ["left", "left", "right", "right"] if mode == "2v2" else ["left", "right"]
	# Weniger Menschen als Plaetze: die restlichen Slots spielt die KI (Menschen zuerst ins
	# linke Team, damit 2 Spieler zusammen gegen 2 KIs spielen).
	var ai_slots: Array = []
	for s in range(clients.size(), teams.size()):
		ai_slots.append(s)

	var args := PackedStringArray([
		"--headless", "--path", _project_path,
		"res://scenes/server/DedicatedMatchServer.tscn",
		"--", "--server-port=%d" % port, "--mode=%s" % mode, "--match-id=%s" % match_id,
	])
	if not ai_slots.is_empty():
		args.append("--ai-slots=%s" % ",".join(ai_slots.map(func(x): return str(x))))
	# Namen aller Plaetze (Index = Slot), damit jeder sie unter den Figuren anzeigen kann.
	var names: Array = []
	for i in range(teams.size()):
		if i < clients.size():
			var n: String = str(clients[i].get("name", ""))
			names.append(n if not n.is_empty() else "Player %d" % (i + 1))
		else:
			names.append("AI")
	for i in range(clients.size()):
		clients[i]["names"] = names
		clients[i]["ai_slots"] = ai_slots
		var token: String = Crypto.new().generate_random_bytes(16).hex_encode()
		clients[i]["token"] = token
		clients[i]["slot"] = i
		clients[i]["team"] = teams[i]
		args.append("--slot%d-token=%s" % [i, token])

	var pid: int = OS.create_process(_godot_executable, args, false)
	print("matchmaking_server: Match ", match_id, " gespawnt, pid=", pid, " port=", port)

	if _stats_day != _today():
		_stats_day = _today()
		_today_matches = 0
		_today_players = 0
		_today_ai_matches = 0
	_today_matches += 1
	_today_players += clients.size()
	if not ai_slots.is_empty():
		_today_ai_matches += 1
	_spawned_matches.append({
		"ai_count": ai_slots.size(), "ranked": ranked, "teams": teams,
		"match_id": match_id, "pid": pid, "port": port, "mode": mode,
		"spawn_time": Time.get_ticks_msec() / 1000.0, "confirmed": false,
		"clients": clients,
	})
	for c in clients:
		# Bis der Match-Server "match_alive" meldet, nicht nochmal matchen.
		c["done"] = true

## match_found erst schicken, wenn der Match-Server wirklich lauscht (match_alive) - vorher
## liefen Clients, die schneller als der Prozessstart waren, in "connection refused".
func _send_match_found(m: Dictionary) -> void:
	var port: int = m.port
	for c in m.clients:
		_send(c.ws, {
			"type": "match_found",
			"server_host": public_host,
			"server_port": port,
			"slot": c.slot,
			"team": c.team,
			"token": c.token,
			"ai_slots": c.get("ai_slots", []),
			"mode": m.mode,
			"names": c.get("names", []),
		})
		# Nicht sofort erase()/close(): send_text() puffert nur, das eigentliche Rausschreiben
		# passiert erst beim naechsten poll() in _poll_ws_clients() - der Client bleibt bewusst
		# noch in _clients (mit done=true, damit er nicht nochmal gematcht wird), bis er sich
		# selbst trennt (STATE_CLOSED-Zweig raeumt dann auf).
		c["done"] = true

func _poll_spawned_matches() -> void:
	for i in range(_spawned_matches.size() - 1, -1, -1):
		var m: Dictionary = _spawned_matches[i]
		if not OS.is_process_running(m.pid):
			print("matchmaking_server: Match ", m.match_id, " Prozess beendet, Port ", m.port, " freigegeben")
			_port_pool.release(m.port)
			_spawned_matches.remove_at(i)
			continue
		var age: float = Time.get_ticks_msec() / 1000.0 - m.spawn_time
		if not m.confirmed and age > spawn_confirm_timeout:
			print("matchmaking_server: Match ", m.match_id, " hat sich nicht rechtzeitig gemeldet, wird beendet")
			for c in m.clients:
				_send(c.ws, {"type": "error", "reason": "server_start_failed"})
			OS.kill(m.pid)
			_port_pool.release(m.port)
			_spawned_matches.remove_at(i)
