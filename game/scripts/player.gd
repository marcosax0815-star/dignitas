extends BallUnit

## Zeitfenster nach dem Rechtsklick, in dem eine Ballberuehrung noch als "angenommen" zaehlt.
## Zu frueh oder zu spaet geklickt = Ball prallt ganz normal ab.
@export var trap_buffer_time: float = 0.15
## Wie viel von der Ballgeschwindigkeit bei einer erfolgreichen Annahme uebrig bleibt.
## 0 = Ball bleibt komplett stehen, 1 = keine Wirkung.
@export var trap_speed_retention: float = 0.1
## Wie stark sich die Ballgeschwindigkeit pro Sekunde an die eigene angleicht, waehrend man
## den Ball wirklich beruehrt. Hoch genug, dass der Ball auch bei scharfen Richtungswechseln
## eng am Spieler bleibt (mehr Kontrolle beim Dribbeln), statt durch seine eigene Traegheit
## weiterzurollen. Ein echter Schuss (grosser Impuls) ist davon trotzdem quasi unbeeinflusst,
## da der Ball dabei sofort ausser Reichweite ist.
@export var contact_settle_pull: float = 350.0
## Geschwindigkeits-Multiplikator, waehrend man den Ball beruehrt (dribbelt). Macht das
## Dribbeln bewusst etwas langsamer als freies Laufen - mehr Kontrolle, aber auch schwieriger,
## einfach mit Ball wegzusprinten. 0.9 = nur 10% langsamer.
@export var dribble_speed_multiplier: float = 0.9
## Kurzes Zeitfenster nach dem Schuss-Klick, in dem der Schuss noch verbunden wird. Faengt
## den Fall ab, dass man sich im exakten Klick-Moment bewegt und dadurch hauchduenn ausser
## Reichweite ist, obwohl man gefuehlt genau am Ball vorbeigelaufen ist.
@export var shoot_request_buffer: float = 0.08

## Geschwindigkeit waehrend des Dashs.
@export var dash_speed: float = 620.0
## Wie lange der Dash die hohe Geschwindigkeit haelt.
@export var dash_duration: float = 0.2
## Wartezeit, bevor man erneut dashen kann.
@export var dash_cooldown: float = 1.5

## Dezenter Ring um den Spieler, der die Schuss-Reichweite zeigt (ab wo der Ball getroffen wird).
@export var shoot_ring_color: Color = Color(0.7, 0.7, 0.7, 0.35)
## Farbe, auf die der Ring kurz aufhellt, wenn man schiesst.
@export var shoot_ring_flash_color: Color = Color(1.0, 1.0, 1.0, 0.9)
@export var shoot_ring_width: float = 6.0
## Wie lange das Aufleuchten beim Schuss dauert, bevor es wieder zum dezenten Grau abklingt.
@export var shoot_ring_flash_duration: float = 0.15

## "local" (Standard - heutiges Offline-Verhalten, unveraendert) | "remote_input" (nur
## DEDICATED_SERVER: diese Einheit wird mit der zuletzt per submit_move/submit_action-RPC
## empfangenen Eingabe eines fremden Peers simuliert - sonst laeuft exakt dieselbe Logik wie
## lokal) | "replicated" (nur ONLINE_CLIENT: reine Anzeige, Position kommt per Server-
## Snapshot, kein lokales move()) | "predicted" (nur ONLINE_CLIENT, die EIGENE Einheit:
## bewegt sich sofort lokal auf Tastendruck, ohne auf den Server zu warten - server_broadcast.gd
## korrigiert sanft, falls die lokale Position zu weit von der des Servers abweicht).
## Wird von match_setup.gd bei Online-Matches gesetzt.
@export var control_mode: String = "local"

var move_direction: Vector2 = Vector2.ZERO
var trap_timer: float = 0.0
var was_touching_ball: bool = false
var dash_timer: float = 0.0
var dash_cooldown_timer: float = 0.0
var dash_direction: Vector2 = Vector2.ZERO
var shoot_flash_timer: float = 0.0
var shoot_request_timer: float = 0.0

## Nur "remote_input": zuletzt per submit_move-RPC empfangene Richtung.
var net_move_direction: Vector2 = Vector2.ZERO
## Nur "remote_input" (Server): Client-Tick der zuletzt empfangenen Eingabe und wie viele
## Server-Ticks seitdem vergangen sind -> net_ack_tick = welcher Client-Tick dem aktuellen
## Server-Zustand entspricht (fuer die exakte Korrektur der Vorhersage auf dem Client).
var net_last_input_tick: int = 0
var net_ticks_since_input: int = 0
var net_ack_tick: int = 0
## Nur "predicted" (Client): eigener Tick-Zaehler + Positionsverlauf {tick: Position}.
var predict_tick: int = 0
var predict_history: Dictionary = {}
## Nur "predicted": wird von server_broadcast.gd gesetzt, solange der Ball lokal simuliert wird.
var ball_locally_owned: bool = false

func _physics_process(delta: float) -> void:
	move_direction = Vector2.ZERO

	if control_mode == "replicated":
		# Keine eigene Physik - die Position kommt komplett per Server-Snapshot
		# (server_broadcast.gd). Nur das kosmetische Aufleuchten laeuft lokal weiter.
		if shoot_flash_timer > 0.0:
			shoot_flash_timer = maxf(0.0, shoot_flash_timer - delta)
			queue_redraw()
		return

	if control_mode == "predicted":
		if shoot_flash_timer > 0.0:
			shoot_flash_timer = maxf(0.0, shoot_flash_timer - delta)
			queue_redraw()
		if freeze:
			return
		predict_tick += 1
		predict_history[predict_tick] = global_position
		predict_history.erase(predict_tick - 240)
		move_direction = _read_local_input()
		# Exakt dieselbe Logik wie lokal/auf dem Server (inkl. langsamerem Dribbeln), damit die
		# Vorhersage nicht vom Server abweicht.
		if was_touching_ball:
			var orig_start: float = start_speed
			var orig_max: float = max_speed
			start_speed *= dribble_speed_multiplier
			max_speed *= dribble_speed_multiplier
			move(move_direction)
			start_speed = orig_start
			max_speed = orig_max
		else:
			move(move_direction)
		_process_dash(delta)
		# Ist der Ball gerade lokal "unser" (nah dran, siehe server_broadcast.gd), werden
		# Dribbeln, Annahme und Schuss sofort lokal gerechnet - der Server bestaetigt.
		if ball_locally_owned:
			_handle_ball_contact(delta)
			_process_shoot_request(delta)
		else:
			was_touching_ball = false
		return

	if freeze:
		return

	if control_mode == "remote_input":
		net_ack_tick = net_last_input_tick + net_ticks_since_input
		net_ticks_since_input += 1
		move_direction = net_move_direction
	else:
		move_direction = _read_local_input()

	# was_touching_ball ist vom vorherigen Tick (_handle_ball_contact laeuft erst danach) -
	# reicht als "dribbelt gerade"-Zustand voellig aus und spart eine zweite Distanzberechnung.
	if was_touching_ball:
		var original_start_speed: float = start_speed
		var original_max_speed: float = max_speed
		start_speed *= dribble_speed_multiplier
		max_speed *= dribble_speed_multiplier
		move(move_direction)
		start_speed = original_start_speed
		max_speed = original_max_speed
	else:
		move(move_direction)
	_process_dash(delta)
	_handle_ball_contact(delta)
	_process_shoot_request(delta)

	if shoot_flash_timer > 0.0:
		shoot_flash_timer = maxf(0.0, shoot_flash_timer - delta)
		queue_redraw()

## Ausgelagert, damit net_player_channel.gd (Online-Client, eigener Slot) dieselbe rohe
## Tastenabfrage fuer den Versand an den Server wiederverwenden kann, ohne sie zu duplizieren.
func _read_local_input() -> Vector2:
	var dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		dir.x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		dir.x += 1
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		dir.y -= 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		dir.y += 1
	return dir

func _draw() -> void:
	super._draw()
	var t: float = shoot_flash_timer / shoot_ring_flash_duration if shoot_ring_flash_duration > 0.0 else 0.0
	var ring_color: Color = shoot_ring_color.lerp(shoot_ring_flash_color, clampf(t, 0.0, 1.0))
	draw_arc(Vector2.ZERO, radius, 0, TAU, 48, ring_color, shoot_ring_width, true)

## Zaehlt Cooldown und aktiven Dash herunter. Waehrend eines Dashs ueberschreibt die
## feste Dash-Geschwindigkeit kurz das, was move() gerade gesetzt hat.
func _process_dash(delta: float) -> void:
	if dash_cooldown_timer > 0.0:
		dash_cooldown_timer = maxf(0.0, dash_cooldown_timer - delta)
	if dash_timer > 0.0:
		dash_timer = maxf(0.0, dash_timer - delta)
		linear_velocity = dash_direction * dash_speed

## Loest einen Dash in die aktuelle Bewegungsrichtung aus (oder die zuletzt
## genutzte, falls man gerade still steht). Nur moeglich, wenn kein Cooldown laeuft.
func _try_dash() -> void:
	if dash_cooldown_timer > 0.0 or dash_timer > 0.0:
		return
	var dir: Vector2 = move_direction.normalized() if move_direction.length() > 0.0 else last_move_direction
	if dir == Vector2.ZERO:
		return
	dash_direction = dir
	dash_timer = dash_duration
	dash_cooldown_timer = dash_cooldown

## Prueft jeden Physik-Tick neu, ob man in Schuss-Reichweite ist, solange der Puffer laeuft -
## statt nur einmal im (moeglicherweise leicht veralteten) Klick-Moment.
func _process_shoot_request(delta: float) -> void:
	if shoot_request_timer <= 0.0:
		return
	if is_near_ball():
		try_kick()
		shoot_request_timer = 0.0
	else:
		shoot_request_timer = maxf(0.0, shoot_request_timer - delta)

## Erkennt den Moment, in dem der Ball einen neu beruehrt (nicht jeden Frame waehrend
## des Kontakts). Laeuft gerade ein Annahme-Zeitfenster, wird der Ball fast gestoppt.
## Ohne rechtzeitige Annahme wird nicht eingegriffen - der Ball prallt einfach ganz
## normal ueber die Godot-Physik-Kollision ab (siehe bounce im PhysicsMaterial).
func _handle_ball_contact(delta: float) -> void:
	if trap_timer > 0.0:
		trap_timer = maxf(0.0, trap_timer - delta)
	if football == null:
		was_touching_ball = false
		return
	var to_ball: Vector2 = football.global_position - global_position
	var touching: bool = to_ball.length() <= radius + football.radius
	if touching:
		# Fuer die Vorlagen-Erkennung zaehlt auch reines Dribbeln (nicht nur ein Kick) als
		# Beruehrung - anders als bei register_kick() aber ohne Paraden-Pruefung, ein blosses
		# Antippen/Mitfuehren soll nicht schon als "dazwischengegangen" gelten.
		football.record_touch(self)
		if not was_touching_ball and trap_timer > 0.0:
			football.linear_velocity *= trap_speed_retention
			trap_timer = 0.0
		else:
			football.linear_velocity = football.linear_velocity.move_toward(linear_velocity, contact_settle_pull * delta)
	was_touching_ball = touching

func _input(event: InputEvent) -> void:
	if control_mode != "local":
		return
	if freeze:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		shoot_request_timer = shoot_request_buffer
		shoot_flash_timer = shoot_ring_flash_duration
		queue_redraw()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		trap_timer = trap_buffer_time
	elif event is InputEventKey and event.physical_keycode == KEY_SPACE and event.pressed and not event.echo:
		_try_dash()

## Server-seitig (control_mode == "remote_input"): Eingabe eines fremden Peers uebernehmen.
## Sender-Check gegen net_auth.peer_of_slot verhindert, dass ein Peer eine fremde Einheit
## steuert (er duerfte nur seinen eigenen zugewiesenen Slot ansprechen).
@rpc("any_peer", "unreliable_ordered", "call_remote")
func submit_move(direction: Vector2, client_tick: int = 0) -> void:
	if control_mode != "remote_input" or not _sender_owns_this_slot():
		return
	net_move_direction = direction
	net_last_input_tick = client_tick
	net_ticks_since_input = 0

@rpc("any_peer", "reliable", "call_remote")
func submit_action(action: int) -> void:
	if control_mode != "remote_input" or not _sender_owns_this_slot():
		return
	match action:
		PlayerAction.SHOOT:
			shoot_request_timer = shoot_request_buffer
			shoot_flash_timer = shoot_ring_flash_duration
			queue_redraw()
		PlayerAction.TRAP:
			trap_timer = trap_buffer_time
		PlayerAction.DASH:
			_try_dash()

func _sender_owns_this_slot() -> bool:
	var net_auth: Node = get_tree().get_first_node_in_group("net_auth")
	if net_auth == null:
		return false
	var sender_id: int = multiplayer.get_remote_sender_id()
	return net_auth.peer_of_slot.get(unit_id, -1) == sender_id

func reset_to_start() -> void:
	super.reset_to_start()
	trap_timer = 0.0
	was_touching_ball = false
	dash_timer = 0.0
	dash_cooldown_timer = 0.0
	shoot_request_timer = 0.0
