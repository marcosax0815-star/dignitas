extends Control

## Steuerung fuer Handy/Tablet (nur sichtbar auf Geraeten mit Touchscreen):
##   - linke Bildschirmhaelfte: Joystick erscheint dort, wo der Daumen aufsetzt (8 Richtungen)
##   - rechts: SHOOT (gross, gedrueckt halten = weisser Ring wie mit der Maus), TRAP, DASH
## Die Eingaben landen bei der eigenen Figur (player.gd) genau wie Tastatur/Maus.
## Im Hochformat wird ein Hinweis zum Drehen des Handys angezeigt.

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")
const JOY_RADIUS: float = 120.0
const KNOB_RADIUS: float = 52.0
const DEADZONE: float = 0.25

var axis: Vector2i = Vector2i.ZERO      ## aktuelle Richtung (-1/0/1 je Achse)

var _joy_index: int = -1
var _joy_origin: Vector2 = Vector2.ZERO
var _joy_pos: Vector2 = Vector2.ZERO
var _pressed: Dictionary = {}          ## Touch-Index -> Button-Name
var _buttons: Dictionary = {}          ## Name -> {pos, r, label}
var _player: Node = null

func _ready() -> void:
	add_to_group("touch_controls")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = DisplayServer.is_touchscreen_available() and not MatchConfig.showcase

func is_active() -> bool:
	return visible and not _menu_open()

## Spielmenue/Optionen offen -> Touch-Steuerung ausblenden (die Buttons dort sollen gehen).
func _menu_open() -> bool:
	var hud: Node = get_parent()
	for n in ["LeaveMenuPanel", "OptionsPanel", "ControlsPanel"]:
		var panel: Node = hud.get_node_or_null(n)
		if panel and panel.visible:
			return true
	return false

func _process(_delta: float) -> void:
	if not visible:
		return
	var vis: Vector2 = get_viewport().get_visible_rect().size
	position = Vector2.ZERO
	size = vis
	_buttons = {
		"shoot": {"pos": Vector2(vis.x - 290, vis.y - 200), "r": 95.0, "label": "SHOOT"},
		"trap": {"pos": Vector2(vis.x - 500, vis.y - 110), "r": 66.0, "label": "TRAP"},
		"dash": {"pos": Vector2(vis.x - 230, vis.y - 410), "r": 66.0, "label": "DASH"},
	}
	queue_redraw()

func _own_player() -> Node:
	if _player and is_instance_valid(_player) and _player.get("is_local_human") == true and _player.get("sim_index") != -1:
		return _player
	_player = null
	for u in get_tree().get_nodes_in_group("units"):
		if u.has_method("add_touch_action") and u.get("is_local_human") == true and u.get("sim_index") != -1:
			_player = u
			break
	return _player

func _input(event: InputEvent) -> void:
	if visible and _menu_open():
		return
	if not visible:
		# Erstes Antippen auf einem Geraet, das sich nicht als Touch gemeldet hat -> einschalten.
		if event is InputEventScreenTouch and event.pressed and not MatchConfig.showcase:
			visible = true
		else:
			return
	if event is InputEventScreenTouch:
		if event.pressed:
			_on_touch_down(event.index, event.position)
		else:
			_on_touch_up(event.index)
	elif event is InputEventScreenDrag and event.index == _joy_index:
		_joy_pos = event.position
		_update_axis()

func _on_touch_down(index: int, pos: Vector2) -> void:
	for name in _buttons:
		var b: Dictionary = _buttons[name]
		if pos.distance_to(b.pos) <= b.r * 1.25:
			_pressed[index] = name
			_press_button(name)
			return
	var vis: Vector2 = get_viewport().get_visible_rect().size
	# Oben rechts liegt der Menue-Button - dort keinen Joystick starten.
	if _joy_index == -1 and pos.x < vis.x * 0.5 and pos.y > 110.0:
		_joy_index = index
		_joy_origin = pos
		_joy_pos = pos
		_update_axis()

func _on_touch_up(index: int) -> void:
	if index == _joy_index:
		_joy_index = -1
		axis = Vector2i.ZERO
	if _pressed.has(index):
		var name: String = _pressed[index]
		_pressed.erase(index)
		if name == "shoot":
			var p: Node = _own_player()
			if p:
				p.set_touch_ring(false)

func _press_button(name: String) -> void:
	var p: Node = _own_player()
	if p == null:
		return
	match name:
		"shoot":
			p.add_touch_action(Sim.IN_SHOOT)
			p.set_touch_ring(true)
		"trap":
			p.add_touch_action(Sim.IN_TRAP)
		"dash":
			p.add_touch_action(Sim.IN_DASH)

## Joystick-Auslenkung -> eine von 8 Richtungen (wie die Tastatur).
func _update_axis() -> void:
	var v: Vector2 = (_joy_pos - _joy_origin) / JOY_RADIUS
	if v.length() < DEADZONE:
		axis = Vector2i.ZERO
		return
	var a: float = snappedf(v.angle(), PI / 4.0)
	axis = Vector2i(roundi(cos(a)), roundi(sin(a)))

func _draw() -> void:
	if _menu_open():
		return
	var vis: Vector2 = size
	if vis.y > vis.x:
		# Hochformat: Hinweis zum Drehen.
		draw_rect(Rect2(Vector2.ZERO, vis), Color(0.02, 0.025, 0.04, 1.0))
		var t: String = "Rotate your phone"
		var fs: int = 46
		var ts: Vector2 = FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(FONT, Vector2((vis.x - ts.x) / 2.0, vis.y / 2.0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.95))
		return
	# Joystick
	var base: Vector2 = _joy_origin if _joy_index != -1 else Vector2(230, vis.y - 230)
	var alpha: float = 0.55 if _joy_index != -1 else 0.22
	draw_circle(base, JOY_RADIUS, Color(1, 1, 1, alpha * 0.25), true, -1.0, true)
	draw_arc(base, JOY_RADIUS, 0, TAU, 64, Color(1, 1, 1, alpha), 3.0, true)
	var knob: Vector2 = base
	if _joy_index != -1:
		knob = base + (_joy_pos - base).limit_length(JOY_RADIUS)
	draw_circle(knob, KNOB_RADIUS, Color(1, 1, 1, alpha + 0.15), true, -1.0, true)
	# Buttons
	for name in _buttons:
		var b: Dictionary = _buttons[name]
		var down: bool = name in _pressed.values()
		draw_circle(b.pos, b.r, Color(1, 1, 1, 0.35 if down else 0.12), true, -1.0, true)
		draw_arc(b.pos, b.r, 0, TAU, 64, Color(1, 1, 1, 0.8), 3.0, true)
		if name == "dash":
			# Abklingzeit als Bogen, der sich wieder fuellt.
			var p: Node = _own_player()
			if p and p.get("dash_cooldown") and p.dash_cooldown > 0.0 and p.dash_cooldown_timer > 0.0:
				var ratio: float = 1.0 - clampf(p.dash_cooldown_timer / p.dash_cooldown, 0.0, 1.0)
				draw_circle(b.pos, b.r, Color(0, 0, 0, 0.45), true, -1.0, true)
				draw_arc(b.pos, b.r - 6.0, -PI / 2.0, -PI / 2.0 + TAU * ratio, 64, Color(1, 1, 1, 0.9), 6.0, true)
		var fs2: int = 24 if name == "shoot" else 20
		var ls: Vector2 = FONT.get_string_size(b.label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs2)
		draw_string(FONT, b.pos + Vector2(-ls.x / 2.0, fs2 * 0.35), b.label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs2, Color(1, 1, 1, 0.9))
