extends Control

## Steuerung fuer Handy/Tablet (nur auf Touch-Geraeten sichtbar):
##   - linke Bildschirmhaelfte: Joystick erscheint dort, wo der Daumen aufsetzt (8 Richtungen).
##     Zieht man ueber den Rand hinaus, wandert er mit - Richtungswechsel gehen dadurch sofort,
##     ohne den Daumen erst weit zurueckzuziehen.
##   - rechts unten im Bogen um den Daumen: SHOOT (gross), TRAP (links daneben), DASH (darueber).
##     Gedrueckt halten von SHOOT = weisser Ring wie mit der Maus.
## Alle Groessen sind in Bildschirm-Pixeln festgelegt, damit sie auf jedem Handy gleich gross unter
## dem Daumen liegen (das Spiel selbst wird je nach Handy unterschiedlich stark verkleinert).
## Waehrend der Wiederholung und im Spielmenue ausgeblendet.

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")

# --- Groessen in Bildschirm-Pixeln ---
const JOY_RADIUS_PX: float = 58.0
const KNOB_RADIUS_PX: float = 24.0
## So weit hinter dem Daumen laeuft der Joystick-Mittelpunkt mit (Anteil vom Radius).
const JOY_FOLLOW: float = 0.8
const DEADZONE_PX: float = 9.0
const SHOOT_RADIUS_PX: float = 44.0
const SMALL_RADIUS_PX: float = 31.0
## Mittelpunkt von SHOOT: Abstand zum rechten/unteren Rand.
const SHOOT_INSET_PX := Vector2(84.0, 78.0)
## TRAP links neben SHOOT, DASH darueber (relativ zu SHOOT) - ein Bogen um den Daumen.
const TRAP_OFFSET_PX := Vector2(-104.0, 20.0)
const DASH_OFFSET_PX := Vector2(-4.0, -102.0)
## Ruhestellung des Joystick-Hinweises (Mittelpunkt, Abstand zum linken/unteren Rand).
const JOY_IDLE_INSET_PX := Vector2(110.0, 100.0)
## Puffer beim Richtungswechsel (Grad), damit es genau zwischen zwei Richtungen nicht flackert.
const DIR_HYSTERESIS_DEG: float = 9.0
## Kurzes Vibrieren beim Druecken (nur Android, Millisekunden).
const VIBRATE_MS: int = 12

const FILL := Color(0.04, 0.05, 0.08, 0.5)
const RING := Color(1, 1, 1, 0.85)

var axis: Vector2i = Vector2i.ZERO      ## aktuelle Richtung (-1/0/1 je Achse)
var _last_axis: Vector2 = Vector2.RIGHT  ## letzte Richtung (zum Ball-Halten, wenn man steht)

var _u: float = 1.0                     ## Spiel-Einheiten pro Bildschirm-Pixel
var _joy_index: int = -1
var _joy_origin: Vector2 = Vector2.ZERO
var _joy_pos: Vector2 = Vector2.ZERO
var _dir_angle: float = NAN             ## gerade gewaehlte Richtung (Winkel), NAN = keine
var _pressed: Dictionary = {}           ## Touch-Index -> Button-Name
var _press_anim: Dictionary = {}        ## Button-Name -> 1.0 beim Druecken, klingt ab
var _buttons: Dictionary = {}           ## Name -> {pos, r, label}
var _player: Node = null
var _replay: Node = null

func _ready() -> void:
	add_to_group("touch_controls")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = (DisplayServer.is_touchscreen_available() or UiScale.is_touch()) and not MatchConfig.showcase
	_update_metrics()
	get_viewport().size_changed.connect(_update_metrics)

func _update_metrics() -> void:
	_u = 1.0 / maxf(UiScale.px_per_unit(get_viewport()), 0.05)

func px(v: float) -> float:
	return v * _u

func is_active() -> bool:
	return visible and not _menu_open() and not _in_replay()

## Spielmenue/Optionen offen -> Touch-Steuerung aus (die Buttons dort sollen gehen).
func _menu_open() -> bool:
	var hud: Node = get_parent()
	for n in ["LeaveMenuPanel", "OptionsPanel", "ControlsPanel", "MatchEndScreen"]:
		var panel: Node = hud.get_node_or_null(n)
		if panel and panel.visible:
			return true
	return false

func _in_replay() -> bool:
	if _replay == null or not is_instance_valid(_replay):
		_replay = get_node_or_null("../../ReplayController")
	return _replay != null and _replay.has_method("is_showing") and _replay.is_showing()

func _process(delta: float) -> void:
	if not visible:
		return
	var vis: Vector2 = get_viewport().get_visible_rect().size
	position = Vector2.ZERO
	size = vis
	var shoot: Vector2 = vis - SHOOT_INSET_PX * _u
	_buttons = {
		"shoot": {"pos": shoot, "r": px(SHOOT_RADIUS_PX), "label": "SHOOT"},
		"trap": {"pos": shoot + TRAP_OFFSET_PX * _u, "r": px(SMALL_RADIUS_PX), "label": "TRAP"},
		"dash": {"pos": shoot + DASH_OFFSET_PX * _u, "r": px(SMALL_RADIUS_PX), "label": "DASH"},
	}
	if (_menu_open() or _in_replay()) and (_joy_index != -1 or not _pressed.is_empty()):
		_release_all()
	for k in _press_anim.keys():
		_press_anim[k] = maxf(0.0, _press_anim[k] - delta * 6.0)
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
	if not visible:
		# Erstes Antippen auf einem Geraet, das sich nicht als Touch gemeldet hat -> einschalten.
		if event is InputEventScreenTouch and event.pressed and not MatchConfig.showcase:
			visible = true
			_update_metrics()
		else:
			return
	if event is InputEventScreenTouch:
		if event.pressed and not event.canceled:
			if not _menu_open() and not _in_replay():
				_on_touch_down(event.index, event.position)
		else:
			_on_touch_up(event.index)
	elif event is InputEventScreenDrag and event.index == _joy_index:
		_joy_pos = event.position
		_follow()
		_update_axis()

func _on_touch_down(index: int, pos: Vector2) -> void:
	# Naechstgelegenen Button nehmen (Trefferflaeche etwas groesser als der Kreis).
	var best: String = ""
	var best_d: float = INF
	for name in _buttons:
		var b: Dictionary = _buttons[name]
		var d: float = pos.distance_to(b.pos) / b.r
		if d <= 1.35 and d < best_d:
			best = name
			best_d = d
	if not best.is_empty():
		_pressed[index] = best
		_press_anim[best] = 1.0
		_press_button(best)
		return
	var vis: Vector2 = get_viewport().get_visible_rect().size
	if _joy_index == -1 and pos.x < vis.x * 0.5 and pos.y > px(36.0):
		_joy_index = index
		_joy_origin = pos
		_joy_pos = pos
		_dir_angle = NAN
		_update_axis()

func _on_touch_up(index: int) -> void:
	if index == _joy_index:
		_joy_index = -1
		axis = Vector2i.ZERO
		_dir_angle = NAN
	if _pressed.has(index):
		var name: String = _pressed[index]
		_pressed.erase(index)
		if name == "shoot":
			var p: Node = _own_player()
			if p:
				p.set_touch_ring(false)

func _release_all() -> void:
	for idx in _pressed.keys():
		_on_touch_up(idx)
	_on_touch_up(_joy_index)

func _press_button(name: String) -> void:
	var p: Node = _own_player()
	if p == null:
		return
	match name:
		"shoot":
			p.add_touch_action(Sim.IN_SHOOT)
			p.set_touch_ring(true)
			_vibrate()
		"trap":
			p.add_touch_action(Sim.IN_TRAP)
			_vibrate()
		"dash":
			if _dash_ratio(p) <= 0.0:
				_vibrate()
			p.add_touch_action(Sim.IN_DASH)

## TRAP-Button gerade gedrueckt gehalten? (= Ball halten)
func trap_held() -> bool:
	return "trap" in _pressed.values()

## Halte-Richtung am Handy: wohin der Joystick zeigt (bzw. zuletzt gezeigt hat).
func hold_dir() -> Vector2:
	if _joy_index != -1 and (_joy_pos - _joy_origin).length() > px(DEADZONE_PX):
		return (_joy_pos - _joy_origin).normalized()
	return _last_axis

func _vibrate() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("navigator.vibrate && navigator.vibrate(%d)" % VIBRATE_MS, true)

## Zieht der Daumen ueber den Rand, laeuft der Mittelpunkt hinterher.
func _follow() -> void:
	var d: Vector2 = _joy_pos - _joy_origin
	var limit: float = px(JOY_RADIUS_PX) * JOY_FOLLOW
	if d.length() > limit:
		_joy_origin = _joy_pos - d.normalized() * limit

## Auslenkung -> eine von 8 Richtungen (wie die Tastatur), mit kleinem Puffer gegen Flackern.
func _update_axis() -> void:
	var v: Vector2 = _joy_pos - _joy_origin
	var dz: float = px(DEADZONE_PX) * (0.7 if axis != Vector2i.ZERO else 1.0)
	if v.length() < dz:
		axis = Vector2i.ZERO
		_dir_angle = NAN
		return
	var a: float = v.angle()
	if not is_nan(_dir_angle) and absf(angle_difference(_dir_angle, a)) < deg_to_rad(22.5 + DIR_HYSTERESIS_DEG):
		return
	_dir_angle = snappedf(a, PI / 4.0)
	axis = Vector2i(roundi(cos(_dir_angle)), roundi(sin(_dir_angle)))
	_last_axis = Vector2(axis)

## 0 = Dash bereit, sonst Anteil der restlichen Abklingzeit.
func _dash_ratio(p: Node) -> float:
	if p and p.get("dash_cooldown") and p.dash_cooldown > 0.0 and p.dash_cooldown_timer > 0.0:
		return clampf(p.dash_cooldown_timer / p.dash_cooldown, 0.0, 1.0)
	return 0.0

func _draw() -> void:
	if _menu_open():
		return
	var vis: Vector2 = size
	if vis.y > vis.x:
		# Hochformat: Hinweis zum Drehen.
		draw_rect(Rect2(Vector2.ZERO, vis), Color(0.02, 0.025, 0.04, 1.0))
		var t: String = "Rotate your phone"
		var fs: int = roundi(px(22.0))
		var ts: Vector2 = FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(FONT, Vector2((vis.x - ts.x) / 2.0, vis.y / 2.0), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.95))
		return
	if _in_replay():
		return
	_draw_joystick(vis)
	var p: Node = _own_player()
	for name in _buttons:
		_draw_button(name, _buttons[name], p)

func _draw_joystick(vis: Vector2) -> void:
	var r: float = px(JOY_RADIUS_PX)
	var active: bool = _joy_index != -1
	var base: Vector2 = _joy_origin if active else Vector2(px(JOY_IDLE_INSET_PX.x), vis.y - px(JOY_IDLE_INSET_PX.y))
	var a: float = 1.0 if active else 0.35
	draw_circle(base, r, Color(FILL, FILL.a * a), true, -1.0, true)
	draw_arc(base, r, 0, TAU, 64, Color(1, 1, 1, 0.55 * a), px(2.0), true)
	# Gewaehlte Richtung als helles Stueck auf dem Ring.
	if active and not is_nan(_dir_angle):
		draw_arc(base, r, _dir_angle - PI / 8.0, _dir_angle + PI / 8.0, 16, Color(1, 1, 1, 0.95), px(4.5), true)
	var knob: Vector2 = base
	if active:
		knob = base + (_joy_pos - base).limit_length(r)
	draw_circle(knob, px(KNOB_RADIUS_PX), Color(1, 1, 1, 0.22 * a + (0.2 if active else 0.0)), true, -1.0, true)
	draw_arc(knob, px(KNOB_RADIUS_PX), 0, TAU, 48, Color(1, 1, 1, 0.9 * a), px(2.0), true)

func _draw_button(name: String, b: Dictionary, p: Node) -> void:
	var down: bool = name in _pressed.values()
	var anim: float = _press_anim.get(name, 0.0)
	var r: float = b.r * (0.93 if down else 1.0 - 0.04 * anim)
	var pos: Vector2 = b.pos
	draw_circle(pos, r, Color(1, 1, 1, 0.32) if down else FILL, true, -1.0, true)
	draw_arc(pos, r, 0, TAU, 64, RING, px(3.0 if down else 2.0), true)
	var label_alpha: float = 0.95
	if name == "dash":
		# Abklingzeit: dunkler, ein Bogen fuellt sich wieder auf.
		var ratio: float = _dash_ratio(p)
		if ratio > 0.0:
			draw_circle(pos, r, Color(0, 0, 0, 0.45), true, -1.0, true)
			draw_arc(pos, r - px(4.0), -PI / 2.0, -PI / 2.0 + TAU * (1.0 - ratio), 48, Color(1, 1, 1, 0.9), px(4.0), true)
			label_alpha = 0.4
	var fs: int = roundi(px(15.0 if name == "shoot" else 12.0))
	var ls: Vector2 = FONT.get_string_size(b.label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	draw_string(FONT, pos + Vector2(-ls.x / 2.0, fs * 0.36), b.label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, label_alpha))
