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
	for entry in units_payload:
		var node: Node = _unit_by_id.get(entry[0])
		if node:
			node.global_position = entry[1]
			node.rotation = entry[2]
	if _football and football_payload.size() == 3:
		_football.global_position = football_payload[0]
		_football.rotation = football_payload[1]
		_football.visible = football_payload[2]
	if _game_manager:
		_game_manager.score_player = score_player
		_game_manager.score_ai = score_ai
		if _game_manager.hud and _game_manager.hud.has_method("set_score"):
			_game_manager.hud.set_score(score_player, score_ai)

func _rebuild_unit_cache() -> void:
	_unit_by_id.clear()
	for unit in get_tree().get_nodes_in_group("units"):
		_unit_by_id[unit.unit_id] = unit
