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
	add_to_group("server_broadcast")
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
		var ack: int = unit.net_ack_tick if "net_ack_tick" in unit else 0
		units_payload.append([unit.unit_id, unit.global_position, unit.rotation, unit.linear_velocity, unit.freeze, ack])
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
	_latest_by_id.clear()
	for entry in units_payload:
		_latest_by_id[entry[0]] = entry
	_latest_football = football_payload
	_latest_time = Time.get_ticks_msec() / 1000.0
	_snapshots.append([_latest_time, units_payload])
	while _snapshots.size() > 16:
		_snapshots.pop_front()
	for entry in units_payload:
		if entry[0] == _own_unit_id:
			_own_server_pos = entry[1]
			_own_server_vel = entry[3]
			_own_server_frozen = entry[4]
			_own_ack_tick = entry[5]
			_has_own_server_pos = true
			_new_own_state = true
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
var _latest_by_id: Dictionary = {}
var _latest_football: Array = []
var _latest_time: float = 0.0
var _own_unit_id: int = -1
var _own_unit: Node = null
var _own_server_pos: Vector2 = Vector2.ZERO
var _own_server_vel: Vector2 = Vector2.ZERO
var _has_own_server_pos: bool = false
var _own_server_frozen: bool = false
var _own_ack_tick: int = 0
var _new_own_state: bool = false
## Fuer die weiche Darstellung fremder Spieler: [Empfangszeit, units_payload], aelteste zuerst.
var _snapshots: Array = []
## Fremde Spieler werden so weit in der Vergangenheit gezeigt und zwischen zwei Snapshots
## interpoliert - ruckelfrei, auch bei abrupten Richtungswechseln (anders als Vorausrechnen).
const OPPONENT_INTERP_DELAY: float = 0.05
## Ball-"Besitz": ist die eigene Figur nah am Ball, simuliert der Client ihn selbst (gleiche
## Physik + gleiche Dribbel-/Annahme-/Schusslogik wie der Server) - sonst wuerde der Ball beim
## Anstossen zwischen lokaler Physik und Server-Position hin- und herzittern. Danach weich
## zurueck zur Server-Position.
const BALL_OWN_MARGIN: float = 45.0
var _ball_local_until: float = 0.0
var _ball_was_local: bool = false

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
	var now: float = Time.get_ticks_msec() / 1000.0
	var lead: float = minf(now - _latest_time + _rtt, MAX_LEAD)
	var k: float = 1.0 - exp(-FOLLOW_SHARPNESS * delta)
	_show_opponents(now, lead)
	if _football and _latest_football.size() == 5:
		_football.visible = _latest_football[2]
		_update_ball(now, lead, k)

func _update_ball(now: float, lead: float, k: float) -> void:
	var server_ball_frozen: bool = _latest_football[4]
	var own_ok: bool = _own_unit != null and is_instance_valid(_own_unit) and not _own_unit.freeze
	if own_ok and not server_ball_frozen:
		var reach: float = _own_unit.radius + _football.radius + BALL_OWN_MARGIN
		if _own_unit.global_position.distance_to(_football.global_position) < reach:
			_ball_local_until = now + maxf(0.15, _rtt + 0.08)
	var local: bool = own_ok and not server_ball_frozen and now < _ball_local_until
	if local:
		if not _ball_was_local:
			# Uebergang: lokal mit der (hochgerechneten) Server-Geschwindigkeit weiterrollen.
			_football.freeze = false
			_football.linear_velocity = _latest_football[3]
		_ball_was_local = true
		_own_unit.ball_locally_owned = true
		return
	if _own_unit and is_instance_valid(_own_unit):
		_own_unit.ball_locally_owned = false
	_ball_was_local = false
	# Sonst reine Anzeige: als kinematisches Hindernis (wird nicht lokal weggeschubst).
	_football.freeze_mode = RigidBody2D.FREEZE_MODE_KINEMATIC
	_football.freeze = true
	var ball_lead: float = 0.0 if server_ball_frozen else lead
	_follow(_football, _latest_football[0] + _latest_football[3] * ball_lead, _latest_football[1], k)

## Fremde Spieler: zwischen den zwei Snapshots um (jetzt - OPPONENT_INTERP_DELAY) interpolieren.
func _show_opponents(now: float, lead: float) -> void:
	if _snapshots.is_empty():
		return
	var render_time: float = now - OPPONENT_INTERP_DELAY
	var older: Array = _snapshots[0]
	var newer: Array = _snapshots[0]
	for i in range(_snapshots.size()):
		if _snapshots[i][0] <= render_time:
			older = _snapshots[i]
			newer = _snapshots[mini(i + 1, _snapshots.size() - 1)]
	var span: float = newer[0] - older[0]
	var t: float = clampf((render_time - older[0]) / span, 0.0, 1.0) if span > 0.0 else 1.0
	var older_by_id: Dictionary = {}
	for entry in older[1]:
		older_by_id[entry[0]] = entry
	for entry in newer[1]:
		if entry[0] == _own_unit_id:
			continue
		var node: Node = _unit_by_id.get(entry[0])
		if node == null:
			continue
		var from: Array = older_by_id.get(entry[0], entry)
		var a: Vector2 = from[1]
		var b: Vector2 = entry[1]
		var shown: Vector2 = b if a.distance_to(b) > TELEPORT_DISTANCE else a.lerp(b, t)
		# Nah an der eigenen Figur (Zweikampf, Schieben): auf "jetzt" hochrechnen, damit beide
		# zur selben Zeit gezeigt werden - sonst kaempft die eigene Vorhersage gegen eine
		# veraltete Gegnerposition. Weit weg: weiche, leicht verzoegerte Anzeige.
		var latest: Array = _latest_by_id.get(entry[0], entry)
		if _own_unit and is_instance_valid(_own_unit) and not latest[4]:
			var contact: float = _own_unit.radius + node.radius
			var w: float = clampf(1.0 - (_own_unit.global_position.distance_to(shown) - contact) / 90.0, 0.0, 1.0)
			if w > 0.0:
				shown = shown.lerp(latest[1] + latest[3] * lead, w)
		node.global_position = shown
		node.rotation = lerp_angle(from[2], entry[2], t)
		node.linear_velocity = Vector2.ZERO
		node.angular_velocity = 0.0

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
		# Verlauf vor dem Einfrieren passt nach Reset/Wiederholung nicht mehr.
		_own_unit.predict_history.clear()
		_own_unit.global_position = _own_unit.global_position.lerp(_own_server_pos, minf(1.0, 20.0 * delta)) \
			if _own_unit.global_position.distance_to(_own_server_pos) < TELEPORT_DISTANCE else _own_server_pos
		return
	if not _new_own_state:
		return
	_new_own_state = false
	# Exakter Abgleich: der Server meldet, bis zu welchem Client-Tick er unsere Eingaben
	# verarbeitet hat (ack). Seine Position muss also unserer damaligen Vorhersage entsprechen
	# (Verlauf[ack + 1], siehe player.gd). Nur wenn die abweicht (Zusammenstoss, Ballkontakt -
	# Dinge, die nur der Server rechnet), wird korrigiert - und zwar weich ueber ein paar Ticks.
	var history: Dictionary = _own_unit.predict_history
	var predicted_then: Variant = history.get(_own_ack_tick + 1)
	if predicted_then == null:
		return
	var error: Vector2 = _own_server_pos - (predicted_then as Vector2)
	var distance: float = error.length()
	if distance > TELEPORT_DISTANCE:
		_own_unit.global_position += error
		history.clear()
	elif distance > 6.0:
		# Kleine Abweichungen (Netz-Timing, wenige Pixel) bewusst ignorieren - das waere nur
		# sichtbares Zittern ohne Nutzen.
		var correction: Vector2 = error * 0.3
		_own_unit.global_position += correction
		# Bereits vorhergesagte, neuere Verlaufspunkte mitverschieben, sonst wuerde dieselbe
		# Abweichung beim naechsten Snapshot nochmal korrigiert.
		for tick in history.keys():
			if tick > _own_ack_tick:
				history[tick] = history[tick] + correction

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
	# Fremde Spieler sind auf dem Client feste (kinematische) Hindernisse: die eigene Figur
	# prallt an ihnen ab statt hineinzufahren, schubst sie aber lokal nicht weg - wohin sie
	# wirklich geschoben werden, entscheidet der Server.
	for unit in _unit_by_id.values():
		if unit != _own_unit:
			unit.freeze_mode = RigidBody2D.FREEZE_MODE_KINEMATIC
			unit.freeze = true
