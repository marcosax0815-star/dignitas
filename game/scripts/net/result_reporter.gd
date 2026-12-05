class_name ResultReporter
extends Node

## Schickt eine einzelne Nachricht an den Matchmaking-Server ueber eine eigene, kurze
## WebSocket-Verbindung - z.B. Start und Ergebnis eines Offline-Spiels fuer die Rangliste.
## Haengt sich an die Wurzel des Szenenbaums (ueberlebt den Wechsel zurueck ins Menue) und
## raeumt sich danach selbst auf.

var _ws := WebSocketPeer.new()
var _msg: Dictionary = {}
var _t: float = 0.0
var _sent: bool = false

static func send(msg: Dictionary) -> void:
	if not NetConfig.ONLINE_ENABLED or MatchConfig.player_uid.is_empty() or MatchConfig.showcase:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var r := ResultReporter.new()
	r._msg = msg
	tree.root.add_child.call_deferred(r)

func _ready() -> void:
	if _ws.connect_to_url(NetConfig.matchmaking_url()) != OK:
		queue_free()

func _process(delta: float) -> void:
	_t += delta
	_ws.poll()
	var state: int = _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN and not _sent:
		_ws.send_text(JSON.stringify(_msg))
		_sent = true
		_t = 0.0
	elif _sent and _t > 1.5:
		# kurz offen gelassen, damit die Nachricht sicher rausgeht
		_ws.close()
		queue_free()
	elif state == WebSocketPeer.STATE_CLOSED or _t > 15.0:
		queue_free()
