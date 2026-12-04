extends BallUnit

## Menschlicher Spieler. Bewegung, Schuss, Annahme, Dash und Dribbeln rechnet die
## Simulation (scripts/sim/sim.gd, Werte dort 1:1 von hier uebernommen). Dieser Node liest nur
## die Eingaben (wenn er der lokale Spieler ist) und zeichnet die Figur samt Schuss-Ring.
##
## Wartezeit, bevor man erneut dashen kann (fuer die Dash-Anzeige im HUD; Sim.DASH_COOLDOWN_TICKS).
@export var dash_cooldown: float = 1.5

## Dezenter Ring um den Spieler, der die Schuss-Reichweite zeigt (ab wo der Ball getroffen wird).
@export var shoot_ring_color: Color = Color(0.7, 0.7, 0.7, 0.35)
## Farbe, auf die der Ring beim Schiessen kurz aufleuchtet (schwarz - hebt sich vom dunkelblauen
## Punkte-Hintergrund ab).
@export var shoot_ring_flash_color: Color = Color(1.0, 1.0, 1.0, 1.0)
@export var shoot_ring_width: float = 4.0
## Duenner weisser Rand, der immer um die eigene Figur liegt.
@export var own_ring_width: float = 1.5
## Wie lange das Aufleuchten beim Schuss dauert, bevor es wieder zum dezenten Grau abklingt.
@export var shoot_ring_flash_duration: float = 0.15

## true = diese Figur wird von diesem Rechner aus gesteuert (offline der Mensch, online die
## eigene Figur). Fremde Online-Spieler sind reine Anzeige.
var is_local_human: bool = true
## Von der Simulation gespiegelt, fuer die Dash-Anzeige.
var dash_cooldown_timer: float = 0.0
var shoot_flash_timer: float = 0.0
## Seit dem letzten Tick gedrueckte Aktionen (Sim.IN_SHOOT/IN_TRAP/IN_DASH).
var _pending_actions: int = 0

var _replay: Node = null

func _ready() -> void:
	super._ready()
	_replay = get_node_or_null("../ReplayController")

## Waehrend der Wiederholung (inkl. Standbild am Ende) kein Aufleuchten.
func _in_replay() -> bool:
	return _replay != null and _replay.has_method("is_showing") and _replay.is_showing()

## Rein grafisch: dicker weisser Ring genau solange die Schuss-Taste gedrueckt ist.
var _ring_on: bool = false

func _set_ring(on: bool) -> void:
	if _ring_on != on:
		_ring_on = on
		queue_redraw()

func _process(_delta: float) -> void:
	# Absicherung (z.B. Maus ausserhalb des Fensters losgelassen, Wiederholung startet).
	if _ring_on and not _ring_by_touch and (_in_replay() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)):
		_set_ring(false)
	if _ring_by_touch and _in_replay():
		_ring_by_touch = false
		_set_ring(false)

func _input(event: InputEvent) -> void:
	if not is_local_human:
		return
	# Auf dem Handy erzeugt jede Beruehrung auch einen "Maus"-Klick - die zaehlen hier nicht
	# (dafuer gibt es die Touch-Buttons, touch_controls.gd).
	if event is InputEventMouseButton and event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_pending_actions |= Sim.IN_SHOOT
		# Sofort an/aus - ohne Verzoegerung oder Ausblenden.
		_set_ring(event.pressed and not _in_replay())
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		_pending_actions |= Sim.IN_TRAP
	elif event is InputEventKey and event.physical_keycode == KEY_SPACE and event.pressed and not event.echo:
		_pending_actions |= Sim.IN_DASH

## Eingabe fuer den naechsten Simulations-Tick (Richtung aus WASD/Pfeiltasten + gesammelte
## Klicks/Leertaste seit dem letzten Tick).
func take_sim_input() -> int:
	var x: int = 0
	var y: int = 0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		x += 1
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		y -= 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		y += 1
	if x == 0 and y == 0:
		var touch: Node = get_tree().get_first_node_in_group("touch_controls")
		if touch and touch.is_active():
			x = touch.axis.x
			y = touch.axis.y
	var v: int = Sim.dir_index_from_axes(x, y) | _pending_actions
	_pending_actions = 0
	var aim: int = _hold_aim()
	if aim >= 0:
		v |= Sim.IN_HOLD | (aim << Sim.IN_AIM_SHIFT)
	return v

## Ball halten: rechte Maustaste gedrueckt -> Richtung zur Maus (0..63), am Handy TRAP gehalten
## -> Richtung des Joysticks. -1 = nicht halten.
func _hold_aim() -> int:
	if _in_replay():
		return -1
	var dir: Vector2 = Vector2.ZERO
	var touch: Node = get_tree().get_first_node_in_group("touch_controls")
	if touch and touch.is_active() and touch.trap_held():
		dir = touch.hold_dir()
	elif Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		dir = get_global_mouse_position() - global_position
	if dir.length_squared() < 1.0:
		return -1
	return posmod(roundi(dir.angle() / (TAU / Sim.AIM_STEPS)), Sim.AIM_STEPS)

## Vom Touch-Steuerkreuz (Handy): Schuss/Annahme/Dash wie Maus/Leertaste.
func add_touch_action(bit: int) -> void:
	_pending_actions |= bit

var _ring_by_touch: bool = false

## Touch: weisser Ring solange der SHOOT-Button gehalten wird.
func set_touch_ring(on: bool) -> void:
	_ring_by_touch = on and not _in_replay()
	_set_ring(_ring_by_touch)

func discard_pending_input() -> void:
	_pending_actions = 0

func flash_shoot_ring() -> void:
	shoot_flash_timer = shoot_ring_flash_duration
	queue_redraw()

func _draw() -> void:
	# Andere (Online-)Spieler: normal wie jede Einheit (Fuellung + heller Rand).
	if not is_local_human:
		super._draw()
		return
	# Eigene Figur: schwarz mit duennem weissen Rand; beim Schiessen (und solange gehalten)
	# erscheint sofort der dicke weisse Rand - ohne Ein-/Ausblenden.
	draw_circle(Vector2.ZERO, radius, color, true, -1.0, true)
	if _ring_on:
		draw_arc(Vector2.ZERO, radius - outline_width / 2.0, 0, TAU, 48, shoot_ring_flash_color, outline_width, true)
	else:
		draw_arc(Vector2.ZERO, radius - own_ring_width / 2.0, 0, TAU, 48, shoot_ring_flash_color, own_ring_width, true)
	_draw_name()
