extends Node

## Nur als Kind auf der EINEN Einheit angehaengt, die diesem Client tatsaechlich gehoert
## (siehe match_setup.gd::_spawn_online_player). Tastet lokale Eingaben ab und schickt sie
## per RPC an den Server (Peer 1) - das eigentliche player.gd bleibt dabei im
## "replicated"-Modus (keine lokale Physik/move(), Position kommt per Server-Snapshot).

var _player: Node = null
var _last_sent_direction: Vector2 = Vector2.ZERO
var _ticks_since_send: int = 0

func _ready() -> void:
	_player = get_parent()

func _physics_process(_delta: float) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	var direction: Vector2 = _player._read_local_input()
	_ticks_since_send += 1
	# Bei Aenderung sofort, sonst alle paar Ticks als Abgleich - mit dem Client-Tick, damit der
	# Server zurueckmelden kann, welcher Stand der Vorhersage seinem Zustand entspricht.
	if direction != _last_sent_direction or _ticks_since_send >= 12:
		_player.rpc_id(1, "submit_move", direction, _player.predict_tick)
		_last_sent_direction = direction
		_ticks_since_send = 0

func _input(event: InputEvent) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		# Kosmetisch sofort lokal sichtbar (kein Gameplay-Effekt) - die eigentliche Aktion
		# geht per RPC an den Server, der sie wie einen lokalen Klick behandelt.
		_player.shoot_flash_timer = _player.shoot_ring_flash_duration
		_player.queue_redraw()
		# Schuss sofort lokal anzeigen (Ball fliegt gleich los), der Server bestaetigt.
		if _player.control_mode == "predicted" and not _player.freeze and _player.is_near_ball():
			var broadcast: Node = get_tree().get_first_node_in_group("server_broadcast")
			if broadcast:
				var dir: Vector2 = (_player.football.global_position - _player.global_position).normalized()
				broadcast.predict_kick(dir * _player.kick_impulse / _player.football.mass)
		_player.rpc_id(1, "submit_action", PlayerAction.SHOOT)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		_player.rpc_id(1, "submit_action", PlayerAction.TRAP)
	elif event is InputEventKey and event.physical_keycode == KEY_SPACE and event.pressed and not event.echo:
		# Dash sofort lokal (vorhergesagt) und parallel an den Server.
		if _player.control_mode == "predicted" and not _player.freeze:
			_player._try_dash()
		_player.rpc_id(1, "submit_action", PlayerAction.DASH)
