extends Node

## Existiert als Node in Main.tscn in JEDEM Modus (bei OFFLINE inaktiv), an identischem Pfad
## auf Client UND Server (/root/Main/ServerBroadcast) - genau wie net_auth.gd, aus demselben
## Grund (Godots RPC-Pfadaufloesung).
##
## Server (DEDICATED_SERVER): broadcastet alle 1/snapshot_rate Sekunden Position/Rotation
## aller Einheiten (per unit_id, nicht per Gruppen-Reihenfolge) + des Balls + Punktestand an
## alle Clients. Client (ONLINE_CLIENT): schreibt das direkt auf global_position/rotation -
## dieselbe Technik, die reset_to_start()/replay_controller.gd schon nutzen. Traegt dadurch
## auch Tor-/Rundenwechsel automatisch mit, ohne eigene Zusatzlogik.
@export var snapshot_rate: float = 60.0

var _accumulated: float = 0.0
## Nur Client: unit_id -> Node, einmalig aufgebaut sobald der erste Snapshot ankommt.
var _unit_by_id: Dictionary = {}
var _football: Football = null
var _game_manager: Node = null

func _ready() -> void:
	_football = get_tree().get_first_node_in_group("football") as Football
	# GameManager steht in Main.tscn NACH diesem Node - in _ready() ist er noch nicht in seiner
	# Gruppe. Deshalb erst einen Frame spaeter nachschlagen (vorher kamen Punktestand, Zeit und
	# Ereignisse online deshalb nie an).
	_lookup_game_manager.call_deferred()

func _lookup_game_manager() -> void:
	_game_manager = get_tree().get_first_node_in_group("game_manager")
	if _game_manager == null:
		_game_manager = get_node_or_null("../GameManager")

func _physics_process(delta: float) -> void:
	if MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT:
		_physics_process_client(delta)
		return
	if MatchConfig.session_kind != MatchConfig.SessionKind.DEDICATED_SERVER:
		return
	_accumulated += delta
	var interval: float = 1.0 / snapshot_rate
	if _accumulated < interval:
		return
	_accumulated = 0.0

	var units_payload: Array = []
	for unit in get_tree().get_nodes_in_group("units"):
		units_payload.append([unit.unit_id, unit.global_position, unit.rotation, unit.linear_velocity, unit.freeze])
	var football_payload: Array = []
	if _football:
		football_payload = [_football.global_position, _football.rotation, _football.visible, _football.linear_velocity, _football.freeze]

	var score_player: int = _game_manager.score_player if _game_manager else 0
	var score_ai: int = _game_manager.score_ai if _game_manager else 0
	var meta: Array = [0.0, "regulation", 0.0]
	if _game_manager:
		meta = [_game_manager.match_time_remaining, _game_manager.match_phase, _game_manager.overtime_elapsed]
	rpc("apply_snapshot", units_payload, football_payload, score_player, score_ai, meta)

@rpc("authority", "unreliable", "call_remote")
func apply_snapshot(units_payload: Array, football_payload: Array, score_player: int, score_ai: int, meta: Array = []) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	if _unit_by_id.is_empty():
		_rebuild_unit_cache()
	_latest_units = units_payload
	_latest_football = football_payload
	_latest_time = Time.get_ticks_msec() / 1000.0
	for entry in units_payload:
		if entry[0] == _own_unit_id:
			_own_server_pos = entry[1]
			_own_server_vel = entry[3]
			_own_server_frozen = entry[4]
			_has_own_server_pos = true
	if _game_manager:
		_game_manager.score_player = score_player
		_game_manager.score_ai = score_ai
		var hud: Node = _game_manager.hud
		if hud and hud.has_method("set_score"):
			hud.set_score(score_player, score_ai)
		# Spielzeit kommt vom Server (der Client zaehlt nicht selbst, siehe game_manager.gd).
		if meta.size() == 3 and hud:
			_game_manager.match_phase = meta[1]
			if meta[1] == "overtime" and hud.has_method("set_match_overtime_elapsed"):
				hud.set_match_overtime_elapsed(meta[2])
			elif hud.has_method("set_match_time"):
				hud.set_match_time(meta[0])

## --- Client-Anzeige -------------------------------------------------------------------------
## Die eigene Einheit wird sofort lokal bewegt (Vorhersage, siehe player.gd "predicted") und ist
## damit der Server-Zeit um ungefaehr einen Ping voraus. Damit Ball und andere Spieler dazu
## passen (sonst "trifft" man den Ball optisch, verfehlt ihn aber auf dem Server), werden sie
## anhand ihrer Geschwindigkeit um dieselbe Zeit nach vorne gerechnet und weich nachgefuehrt.

## Ab dieser Abweichung wird gesprungen statt geglaettet (Tor, Anstoss-Reset).
const TELEPORT_DISTANCE: float = 300.0
## Maximal so weit wird vorausgerechnet - schuetzt bei sehr hohem Ping vor wilden Spruengen.
const MAX_LEAD: float = 0.25
## Wie schnell die Anzeige der Zielposition folgt (hoeher = direkter, niedriger = weicher).
const FOLLOW_SHARPNESS: float = 22.0

var _latest_units: Array = []
var _latest_football: Array = []
var _latest_time: float = 0.0
var _own_unit_id: int = -1
var _own_unit: Node = null
var _own_server_pos: Vector2 = Vector2.ZERO
var _own_server_vel: Vector2 = Vector2.ZERO
var _has_own_server_pos: bool = false
var _own_server_frozen: bool = false

## Ping (Hin+Zurueck) in Sekunden, geglaettet. Startwert konservativ.
var _rtt: float = 0.08
var _ping_timer: float = 0.0
var _ping_label: Label = null

func _process(delta: float) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	_ping_timer -= delta
	if _ping_timer <= 0.0:
		_ping_timer = 0.5
		rpc_id(1, "net_ping", Time.get_ticks_msec())
	if _latest_units.is_empty():
		return
	var lead: float = minf(Time.get_ticks_msec() / 1000.0 - _latest_time + _rtt, MAX_LEAD)
	var k: float = 1.0 - exp(-FOLLOW_SHARPNESS * delta)
	for entry in _latest_units:
		if entry[0] == _own_unit_id:
			continue
		var node: Node = _unit_by_id.get(entry[0])
		if node:
			# Eingefrorene Einheiten (Wiederholung, Anstoss) nicht vorausrechnen.
			var unit_lead: float = 0.0 if entry[4] else lead
			_follow(node, entry[1] + entry[3] * unit_lead, entry[2], k)
	if _football and _latest_football.size() == 5:
		var ball_lead: float = 0.0 if _latest_football[4] else lead
		_follow(_football, _latest_football[0] + _latest_football[3] * ball_lead, _latest_football[1], k)
		_football.visible = _latest_football[2]

func _follow(node: Node, target: Vector2, rot: float, k: float) -> void:
	if node.global_position.distance_to(target) > TELEPORT_DISTANCE:
		node.global_position = target
	else:
		node.global_position = node.global_position.lerp(target, k)
	node.rotation = rot
	# Lokale Physik soll diese reinen Anzeige-Objekte nicht zusaetzlich weiterschieben.
	node.linear_velocity = Vector2.ZERO
	node.angular_velocity = 0.0

## Eigene Einheit: Server-Position auf "jetzt" hochrechnen und nur korrigieren, wenn die
## Vorhersage danach noch spuerbar abweicht (z.B. Zusammenstoss, den nur der Server kennt).
func _physics_process_client(delta: float) -> void:
	if _own_unit == null or not _has_own_server_pos or not is_instance_valid(_own_unit):
		return
	# Server hat alle eingefroren (nach Tor: Wiederholung, Reset, Countdown): eigene Figur
	# stoppt ebenfalls und zeigt einfach die Server-Position (z.B. Wiederholung, Anstosspunkt).
	_own_unit.freeze = _own_server_frozen
	if _own_server_frozen:
		_own_unit.global_position = _own_unit.global_position.lerp(_own_server_pos, minf(1.0, 20.0 * delta)) \
			if _own_unit.global_position.distance_to(_own_server_pos) < TELEPORT_DISTANCE else _own_server_pos
		return
	var lead: float = minf(Time.get_ticks_msec() / 1000.0 - _latest_time + _rtt, MAX_LEAD)
	var server_now: Vector2 = _own_server_pos + _own_server_vel * lead
	var error: Vector2 = server_now - _own_unit.global_position
	var distance: float = error.length()
	if distance > TELEPORT_DISTANCE:
		_own_unit.global_position = server_now
	elif distance > 18.0:
		_own_unit.global_position += error * minf(1.0, 6.0 * delta)

## --- Ereignisse vom Server (Explosion, Wiederholung, Countdown, Ergebnis) ---------------------
const GOAL_EXPLOSION_SCENE: PackedScene = preload("res://scenes/GoalExplosion.tscn")

@rpc("authority", "reliable", "call_remote")
func net_event(event_name: String, args: Array) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	var hud: Node = _game_manager.hud if _game_manager else null
	match event_name:
		"goal_fx":
			var explosion := GOAL_EXPLOSION_SCENE.instantiate()
			explosion.position = args[0]
			if _football:
				_football.get_parent().add_child(explosion)
		"replay_start":
			if hud:
				hud.show_recording_badge()
				hud.hide_dash_indicator()
		"replay_end":
			if hud:
				hud.hide_recording_badge()
				hud.show_dash_indicator()
		"countdown":
			if hud:
				hud.show_countdown(args[0])
		"countdown_end":
			if hud:
				hud.hide_countdown()
		"banner":
			if hud:
				hud.show_banner(args[0])
		"hide_banner":
			if hud:
				hud.hide_banner()
		"result":
			# Server meldet aus Sicht des linken Teams ("player") - fuer Spieler im rechten Team
			# umdrehen.
			var left_won: bool = args[0]
			var i_am_left: bool = MatchConfig.online_slot < (2 if MatchConfig.mode == "2v2" else 1)
			if hud:
				hud.show_match_result(left_won == i_am_left)

## --- Ping -----------------------------------------------------------------------------------
@rpc("any_peer", "unreliable", "call_remote")
func net_ping(client_time_ms: int) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.DEDICATED_SERVER:
		return
	rpc_id(multiplayer.get_remote_sender_id(), "net_pong", client_time_ms)

@rpc("authority", "unreliable", "call_remote")
func net_pong(client_time_ms: int) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	var sample: float = (Time.get_ticks_msec() - client_time_ms) / 1000.0
	_rtt = lerpf(_rtt, sample, 0.3)
	_show_ping()

func _show_ping() -> void:
	if _ping_label == null:
		var layer := CanvasLayer.new()
		layer.layer = 50
		add_child(layer)
		_ping_label = Label.new()
		_ping_label.position = Vector2(12, 8)
		_ping_label.add_theme_font_size_override("font_size", 14)
		_ping_label.modulate = Color(1, 1, 1, 0.6)
		layer.add_child(_ping_label)
	_ping_label.text = "Ping: %d ms" % int(round(_rtt * 1000.0))

func _rebuild_unit_cache() -> void:
	_unit_by_id.clear()
	for unit in get_tree().get_nodes_in_group("units"):
		_unit_by_id[unit.unit_id] = unit
		if "control_mode" in unit and unit.control_mode == "predicted":
			_own_unit = unit
			_own_unit_id = unit.unit_id
	# Keine Kollisions-Ausnahmen: die eigene Einheit stoesst lokal sofort sichtbar gegen Ball
	# und Spieler (fuehlt sich direkter an), der Server hat trotzdem immer das letzte Wort.
