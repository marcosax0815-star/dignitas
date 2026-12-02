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
@export var snapshot_rate: float = 30.0

var _accumulated: float = 0.0
## Nur Client: unit_id -> Node, einmalig aufgebaut sobald der erste Snapshot ankommt.
var _unit_by_id: Dictionary = {}
var _football: Football = null
var _game_manager: Node = null

func _ready() -> void:
	_football = get_tree().get_first_node_in_group("football") as Football
	_game_manager = get_tree().get_first_node_in_group("game_manager")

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
		units_payload.append([unit.unit_id, unit.global_position, unit.rotation])
	var football_payload: Array = []
	if _football:
		football_payload = [_football.global_position, _football.rotation, _football.visible]

	var score_player: int = _game_manager.score_player if _game_manager else 0
	var score_ai: int = _game_manager.score_ai if _game_manager else 0
	rpc("apply_snapshot", units_payload, football_payload, score_player, score_ai)

@rpc("authority", "unreliable", "call_remote")
func apply_snapshot(units_payload: Array, football_payload: Array, score_player: int, score_ai: int) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	if _unit_by_id.is_empty():
		_rebuild_unit_cache()
	# Nicht mehr direkt anwenden, sondern puffern: _process() zeigt fremde Einheiten und den
	# Ball leicht zeitversetzt und weich interpoliert zwischen zwei Snapshots an (statt 30x pro
	# Sekunde ruckartig zu springen). Die eigene Einheit wird vorhergesagt, siehe _reconcile_own.
	_snapshots.append([Time.get_ticks_msec() / 1000.0, units_payload, football_payload])
	while _snapshots.size() > 12:
		_snapshots.pop_front()
	for entry in units_payload:
		if entry[0] == _own_unit_id:
			_own_server_pos = entry[1]
			_has_own_server_pos = true
	if _game_manager:
		_game_manager.score_player = score_player
		_game_manager.score_ai = score_ai
		if _game_manager.hud and _game_manager.hud.has_method("set_score"):
			_game_manager.hud.set_score(score_player, score_ai)

## Wie weit die Anzeige fremder Einheiten/des Balls hinter dem neuesten Snapshot herlaeuft.
## ~2 Snapshot-Intervalle: genug Puffer fuer gleichmaessige Bewegung trotz Netz-Schwankungen.
const INTERP_DELAY: float = 0.07
## Ab dieser Sprungweite (Tor, Anstoss-Reset) wird nicht interpoliert, sondern gesprungen.
const TELEPORT_DISTANCE: float = 300.0

var _snapshots: Array = []
var _own_unit_id: int = -1
var _own_unit: Node = null
var _own_server_pos: Vector2 = Vector2.ZERO
var _has_own_server_pos: bool = false

func _process(_delta: float) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT or _snapshots.is_empty():
		return
	var render_time: float = Time.get_ticks_msec() / 1000.0 - INTERP_DELAY
	var older: Array = _snapshots[0]
	var newer: Array = _snapshots[0]
	for i in range(_snapshots.size()):
		if _snapshots[i][0] <= render_time:
			older = _snapshots[i]
			newer = _snapshots[mini(i + 1, _snapshots.size() - 1)]
	var span: float = newer[0] - older[0]
	var t: float = clampf((render_time - older[0]) / span, 0.0, 1.0) if span > 0.0 else 1.0

	var older_units: Dictionary = {}
	for entry in older[1]:
		older_units[entry[0]] = entry
	for entry in newer[1]:
		var id: int = entry[0]
		if id == _own_unit_id:
			continue
		var node: Node = _unit_by_id.get(id)
		if node == null:
			continue
		var from: Array = older_units.get(id, entry)
		_place(node, from[1], entry[1], from[2], entry[2], t)

	if _football and older[2].size() == 3 and newer[2].size() == 3:
		_place(_football, older[2][0], newer[2][0], older[2][1], newer[2][1], t)
		_football.visible = newer[2][2]

func _place(node: Node, a: Vector2, b: Vector2, rot_a: float, rot_b: float, t: float) -> void:
	if a.distance_to(b) > TELEPORT_DISTANCE:
		node.global_position = b
		node.rotation = rot_b
	else:
		node.global_position = a.lerp(b, t)
		node.rotation = lerp_angle(rot_a, rot_b, t)
	# Lokale Physik soll diese reinen Anzeige-Objekte nicht zusaetzlich weiterschieben.
	node.linear_velocity = Vector2.ZERO
	node.angular_velocity = 0.0

## Eigene (vorhergesagte) Einheit: laeuft lokal sofort. Die Server-Position ist immer etwas
## aelter (Netz-Laufzeit), deshalb erst korrigieren, wenn die Abweichung groesser ist, als
## sich durch die Laufzeit erklaeren laesst - dann weich, bei grossen Spruengen (Tor-Reset,
## Zusammenstoss auf dem Server) sofort.
func _physics_process_client(delta: float) -> void:
	if _own_unit == null or not _has_own_server_pos or not is_instance_valid(_own_unit):
		return
	var error: Vector2 = _own_server_pos - _own_unit.global_position
	var distance: float = error.length()
	var tolerance: float = 35.0 + _own_unit.linear_velocity.length() * 0.18
	if distance > TELEPORT_DISTANCE:
		_own_unit.global_position = _own_server_pos
	elif distance > tolerance:
		_own_unit.global_position += error * minf(1.0, 8.0 * delta)
	elif _own_unit.linear_velocity.length() < 5.0 and distance > 2.0:
		# Im Stillstand kleine Restabweichung langsam ausgleichen.
		_own_unit.global_position += error * minf(1.0, 4.0 * delta)

func _rebuild_unit_cache() -> void:
	_unit_by_id.clear()
	for unit in get_tree().get_nodes_in_group("units"):
		_unit_by_id[unit.unit_id] = unit
		if "control_mode" in unit and unit.control_mode == "predicted":
			_own_unit = unit
			_own_unit_id = unit.unit_id
	# Die eigene Einheit kollidiert lokal mit nichts Fremdem: Ball und andere Spieler werden
	# hier nur angezeigt, echte Zusammenstoesse rechnet der Server.
	if _own_unit:
		if _football:
			_own_unit.add_collision_exception_with(_football)
		for unit in _unit_by_id.values():
			if unit != _own_unit:
				_own_unit.add_collision_exception_with(unit)
