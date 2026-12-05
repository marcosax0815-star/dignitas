extends Node

## Existiert als Node in Main.tscn in JEDEM Modus (bei OFFLINE inaktiv), an identischem Pfad
## auf Client UND Server (/root/Main/NetAuth) - Godots RPC-Aufloesung matcht per NodePath
## relativ zum SceneTree-Root, deshalb muss dieser Pfad auf beiden Seiten gleich sein.
##
## Server (DEDICATED_SERVER): nimmt die authenticate-RPC frisch verbundener Peers entgegen,
## ordnet sie anhand ihres Einmal-Tokens einem Slot zu (Schutz gegen Fremde, die sich als
## gematchter Spieler ausgeben), meldet dem Matchmaking-Server einmalig "match_alive".
## Client (ONLINE_CLIENT): schickt sein eigenes Token einmalig beim Start.

const AUTH_TIMEOUT: float = 5.0

## Server: ein angemeldeter Spieler hat das Match verlassen (Tab zu, "Spiel verlassen", ...).
signal slot_disconnected(slot: int)

## Nur Server, beide Richtungen gepflegt fuer O(1)-Lookup je nachdem was gerade gebraucht wird.
var slot_of_peer: Dictionary = {}
var peer_of_slot: Dictionary = {}
var _pending_since: Dictionary = {}

func _ready() -> void:
	add_to_group("net_auth")
	if MatchConfig.session_kind == MatchConfig.SessionKind.DEDICATED_SERVER:
		multiplayer.peer_connected.connect(_on_peer_connected)
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
		_report_alive()
	elif MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT:
		rpc_id(1, "authenticate", MatchConfig.online_token)

func _on_peer_connected(id: int) -> void:
	_pending_since[id] = Time.get_ticks_msec() / 1000.0

func _on_peer_disconnected(id: int) -> void:
	if slot_of_peer.has(id):
		var slot: int = slot_of_peer[id]
		peer_of_slot.erase(slot)
		slot_of_peer.erase(id)
		print("net_auth: Slot ", slot, " hat das Match verlassen")
		slot_disconnected.emit(slot)
	slot_of_peer.erase(id)
	_pending_since.erase(id)

func _process(_delta: float) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.DEDICATED_SERVER:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	for id in _pending_since.keys():
		if now - _pending_since[id] > AUTH_TIMEOUT:
			print("net_auth: peer ", id, " hat sich nicht rechtzeitig authentifiziert, trenne")
			multiplayer.multiplayer_peer.disconnect_peer(id)

@rpc("any_peer", "reliable", "call_remote")
func authenticate(token: String) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.DEDICATED_SERVER:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if slot_of_peer.has(sender_id):
		return
	for slot in MatchConfig.dedicated_slot_tokens.keys():
		if MatchConfig.dedicated_slot_tokens[slot] == token:
			slot_of_peer[sender_id] = slot
			peer_of_slot[slot] = sender_id
			_pending_since.erase(sender_id)
			# Einmal-Token: nach Gebrauch entfernen, sonst koennte sich ein zweiter Peer mit
			# demselben (mitgehoerten) Token denselben Slot erschleichen.
			MatchConfig.dedicated_slot_tokens.erase(slot)
			print("net_auth: peer ", sender_id, " authentifiziert als Slot ", slot)
			return
	print("net_auth: peer ", sender_id, " hat ein ungueltiges/bereits verbrauchtes Token gesendet, trenne")
	multiplayer.multiplayer_peer.disconnect_peer(sender_id)

## Einmaliger Bericht an den Matchmaking-Server beim Start ("ich lebe, host mich nicht ab") -
## derselbe TCP/JSON-Kanal, den auch die Matchmaking-Warteschlange nutzt.
func _report_alive() -> void:
	if MatchConfig.dedicated_match_id.is_empty():
		return
	send_to_matchmaking({"type": "match_alive", "match_id": MatchConfig.dedicated_match_id})

## Eine Nachricht ueber den internen TCP-Kanal an den Matchmaking-Server schicken
## (match_alive beim Start, match_result am Ende fuer die Rangliste).
func send_to_matchmaking(msg: Dictionary) -> void:
	var tcp := StreamPeerTCP.new()
	var err: Error = tcp.connect_to_host(MatchConfig.matchmaking_host, MatchConfig.matchmaking_port)
	if err != OK:
		print("net_auth: konnte matchmaking_server nicht erreichen (", msg.get("type", ""), "), err=", err)
		return
	var waited: int = 0
	while tcp.get_status() == StreamPeerTCP.STATUS_CONNECTING and waited < 100:
		tcp.poll()
		await get_tree().create_timer(0.02).timeout
		waited += 1
	if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		tcp.put_data(NetMessage.encode(msg))
		tcp.poll()
		print("net_auth: ", msg.get("type", ""), " gemeldet fuer ", MatchConfig.dedicated_match_id)
		# Kurz offen lassen, damit die Daten sicher rausgehen.
		await get_tree().create_timer(0.5).timeout
		tcp.poll()
		tcp.disconnect_from_host()
	else:
		print("net_auth: ", msg.get("type", ""), " Verbindung fehlgeschlagen, status=", tcp.get_status())
