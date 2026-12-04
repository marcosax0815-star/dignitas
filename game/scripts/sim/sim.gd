class_name Sim
extends RefCounted

## Deterministische Spielphysik fuer Dignitas (ersetzt Godots RigidBody-Physik).
##
## Warum: Godots eingebaute Physik rechnet auf verschiedenen Rechnern/Plattformen (z.B. Server
## nativ vs. Browser/WASM) nicht bitgenau gleich. Fuer das Online-Spiel nach Haxball-Art
## (es werden nur Eingaben verschickt, jeder Rechner simuliert selbst und rechnet bei
## verspaeteten Eingaben zurueck) MUSS aber jeder Rechner exakt dasselbe Ergebnis bekommen.
##
## Deshalb rechnet diese Klasse ausschliesslich mit Ganzzahlen (Festkomma):
##   - Positionen in Milli-Pixeln (1 px = 1000), Geschwindigkeiten in Milli-Pixeln pro Sekunde
##   - Richtungen/Faktoren mit 1_000_000 skaliert (N)
##   - feste Tickrate 120/s (wie bisher physics_ticks_per_second)
## Ganzzahl-Arithmetik ist auf allen Plattformen identisch. Einzige Gleitkomma-Operation ist
## sqrt() in isqrt() - die ist laut IEEE-754 ueberall exakt gerundet und wird danach noch
## ganzzahlig korrigiert.
##
## Der komplette Zustand steckt in EINEM PackedInt64Array (schnell kopierbar fuer Rollback,
## einfach zu vergleichen/hashen). Alles Unveraenderliche (Geometrie, Werte pro Einheit) liegt
## separat und ist auf allen Rechnern gleich, weil es aus denselben Startparametern entsteht.
##
## Spielwerte wurden 1:1 aus der alten Physik uebernommen (ball_unit.gd, player.gd,
## football.gd, Main.tscn, goal.gd, corner_triangle.gd), inkl. Godots Regeln fuer Daempfung
## (Projekt-Standard 0.1 + Koerperwert) und Abprallen (Summe beider Materialien, max. 1).

const TICK_RATE: int = 120
const P: int = 1000          ## Positionen: 1 px = 1000
const N: int = 1000000       ## Richtungen/Faktoren
const R2: int = 707107       ## 1/sqrt(2) * N

## Eingabe-Bits pro Einheit und Tick (siehe encode_input()).
const IN_DIR_MASK: int = 15
const IN_SHOOT: int = 16
const IN_TRAP: int = 32
const IN_DASH: int = 64
const IN_POWER_SHIFT: int = 8   ## KI-Schuss: Staerke in Promille (0 = kein Schuss)
## Ball halten (rechte Maustaste gedrueckt halten) - nur Menschen. Die Richtung zur Maus steckt
## in den Bits ab IN_AIM_SHIFT (0..63 = 64 Richtungen; bei KIs stehen dort die Schussstaerke).
const IN_HOLD: int = 128
const IN_AIM_SHIFT: int = 8
const AIM_STEPS: int = 64
## Halten: Ball wird zu einem Punkt knapp vor der Figur (Richtung Maus) gezogen - mit begrenzter
## Kraft, damit es weich aussieht und man ihn bei schnellen Bewegungen/Zweikaempfen verlieren kann.
const HOLD_GAP: int = 4 * P              ## Abstand vor der Figur
const HOLD_FULL: int = 18 * P            ## bis zu diesem Abstand volle Kraft ...
const HOLD_RANGE: int = 40 * P           ## ... danach schwaecher, ab hier gar nicht mehr
const HOLD_SPRING: int = 10              ## wie stark zum Zielpunkt gezogen wird (pro Sekunde)
const HOLD_MAX_REL: int = 420 * P        ## so schnell darf der Ball hoechstens um einen herumwandern
const HOLD_ACCEL_PER_TICK: int = (2100 * P) / TICK_RATE
const HOLD_MULT: int = 880000            ## Figur ist beim Halten etwas langsamer (0.88)
## Halten muss man TIMEN: Rechtsklick oeffnet ein kurzes Fenster (GRAB_WINDOW_TICKS) - nur wenn
## der Ball darin auf hoechstens GRAB_GAP herankommt, hat man ihn. Dann nur kurz (HOLD_TICKS),
## danach laesst man ihn automatisch los und muss eine Pause machen (HOLD_COOLDOWN_TICKS).
## Verpasst man ihn, kurz warten (MISS_COOLDOWN_TICKS) - Dauerklicken hilft also nicht.
const GRAB_GAP: int = 14 * P
const GRAB_WINDOW_TICKS: int = 18        ## 0.15 s
const HOLD_TICKS: int = 72               ## 0.6 s
const HOLD_COOLDOWN_TICKS: int = 360     ## 3 s Pause nach dem Halten
const MISS_COOLDOWN_TICKS: int = 60      ## 0.5 s nach einem verpassten Versuch
## cos/sin der 64 Halte-Richtungen (x 1e6) - fest eingetragen, damit Browser und Server exakt
## gleich rechnen.
const AIM_X: Array[int] = [
	1000000, 995185, 980785, 956940, 923880, 881921, 831470, 773010,
	707107, 634393, 555570, 471397, 382683, 290285, 195090, 98017,
	0, -98017, -195090, -290285, -382683, -471397, -555570, -634393,
	-707107, -773010, -831470, -881921, -923880, -956940, -980785, -995185,
	-1000000, -995185, -980785, -956940, -923880, -881921, -831470, -773010,
	-707107, -634393, -555570, -471397, -382683, -290285, -195090, -98017,
	0, 98017, 195090, 290285, 382683, 471397, 555570, 634393,
	707107, 773010, 831470, 881921, 923880, 956940, 980785, 995185,
]
const AIM_Y: Array[int] = [
	0, 98017, 195090, 290285, 382683, 471397, 555570, 634393,
	707107, 773010, 831470, 881921, 923880, 956940, 980785, 995185,
	1000000, 995185, 980785, 956940, 923880, 881921, 831470, 773010,
	707107, 634393, 555570, 471397, 382683, 290285, 195090, 98017,
	0, -98017, -195090, -290285, -382683, -471397, -555570, -634393,
	-707107, -773010, -831470, -881921, -923880, -956940, -980785, -995185,
	-1000000, -995185, -980785, -956940, -923880, -881921, -831470, -773010,
	-707107, -634393, -555570, -471397, -382683, -290285, -195090, -98017,
]

## 8 Richtungen wie WASD (Index 0 = keine Bewegung).
const DIRS: Array = [
	[0, 0], [N, 0], [R2, R2], [0, N], [-R2, R2], [-N, 0], [-R2, -R2], [0, -N], [R2, -R2],
]

## Beschleunigungs-Kurven (vorberechnet, damit keine pow()-Funktion gebraucht wird):
## eased(k) = (curve^(k/84) - 1) / (curve - 1), k = Ticks seit Anlaufbeginn (0.7 s = 84 Ticks).
## Dieselben Richtungen als flache Listen (schneller im Zugriff pro Tick).
const DIR_X: PackedInt64Array = [0, N, R2, 0, -R2, -N, -R2, 0, R2]
const DIR_Y: PackedInt64Array = [0, 0, R2, N, R2, 0, -R2, -N, -R2]
const RAMP_TICKS: int = 84
const EASE_PLAYER: Array = [0, 10428, 20888, 31381, 41906, 52465, 63057, 73682, 84340, 95031, 105756, 116514, 127306, 138132, 148992, 159885, 170813, 181775, 192771, 203802, 214867, 225967, 237101, 248270, 259474, 270714, 281988, 293298, 304643, 316024, 327440, 338892, 350379, 361903, 373463, 385058, 396691, 408359, 420064, 431806, 443584, 455399, 467251, 479141, 491067, 503031, 515032, 527071, 539147, 551261, 563413, 575603, 587832, 600098, 612403, 624746, 637128, 649549, 662008, 674507, 687044, 699621, 712237, 724893, 737588, 750323, 763098, 775913, 788767, 801662, 814598, 827574, 840590, 853647, 866745, 879884, 893064, 906286, 919548, 932852, 946198, 959586, 973015, 986486, 1000000]
const EASE_AI: Array = [0, 8777, 17617, 26518, 35482, 44508, 53598, 62752, 71970, 81253, 90601, 100015, 109495, 119041, 128654, 138335, 148084, 157902, 167788, 177744, 187769, 197865, 208032, 218270, 228581, 238963, 249419, 259948, 270550, 281228, 291980, 302808, 313712, 324692, 335750, 346885, 358098, 369390, 380761, 392213, 403744, 415357, 427051, 438827, 450686, 462628, 474654, 486765, 498961, 511242, 523609, 536063, 548605, 561235, 573954, 586761, 599659, 612647, 625727, 638898, 652162, 665519, 678970, 692515, 706155, 719892, 733724, 747654, 761681, 775807, 790033, 804358, 818783, 833310, 847939, 862671, 877506, 892446, 907490, 922640, 937896, 953259, 968731, 984311, 1000000]

## --- Spielwerte (aus der alten Physik) ---------------------------------------------------
const UNIT_RADIUS: int = 40 * P
const BALL_RADIUS: int = 18 * P
const UNIT_INV_MASS: int = N / 2       ## Masse 2
const BALL_INV_MASS: int = N           ## Masse 1
## Daempfung pro Tick: 1 - dt * (0.1 Projekt-Standard + Koerperwert).
const UNIT_DAMP: int = N - (N * 15) / (10 * TICK_RATE)   ## 1.4 + 0.1
const BALL_DAMP: int = N - (N * 12) / (10 * TICK_RATE)   ## 1.1 + 0.1
## Abprall-Faktoren (Summe der beiden Materialien, wie Godot), skaliert mit N.
const E_UNIT_UNIT: int = 300000
const E_UNIT_BALL: int = 300000
const E_BALL_WALL: int = 850000    ## Innenwaende/Torrueckwand 0.7 + Ball 0.15
const E_BALL_CORNER: int = 550000  ## Ecke 0.4 + 0.15
const E_POST: int = 700000         ## Pfosten 0.55 + 0.15
const E_OUTER: int = 150000        ## Aussenwand 0.0 + 0.15

const KICK_RANGE: int = 8 * P
const KICK_IMPULSE: int = 1450 * P   ## Masse 1 -> direkt Geschwindigkeitsaenderung
const DASH_SPEED: int = 620 * P
const DASH_TICKS: int = 24           ## 0.2 s
const DASH_COOLDOWN_TICKS: int = 180 ## 1.5 s
const TRAP_TICKS: int = 18           ## 0.15 s
const SHOOT_BUFFER_TICKS: int = 10   ## 0.08 s
const TRAP_RETENTION: int = 100000   ## 0.1
## Schuss direkt gegen eine Wand (Ball liegt an der Wand an): Die Figur bekommt zusaetzlich einen
## Rueckstoss weg von der Wand. Der Rest laeuft ganz normal - der Ball prallt von der Wand zurueck,
## trifft die schon zuruecklaufende Figur und schiebt sie weiter weg; dadurch fliegen Figur UND
## Ball weiter als ohne.
const WALL_KICK_PROBE: int = 20 * P     ## so weit voraus wird nach einer Wand gesucht
const WALL_KICK_MIN_DEPTH: int = 10 * P ## so tief muesste der Ball dort in der Wand stecken
const WALL_KICK_RECOIL: int = 300 * P   ## zusaetzlicher Rueckstoss der Figur
## Wie stark der Ball beim Beruehren in Laufrichtung mitgezogen wird ("Kleben"). War 350.
const CONTACT_PULL_PER_TICK: int = (260 * P) / TICK_RATE
const DRIBBLE_MULT: int = 900000     ## 0.9
const TOUCH_TOLERANCE: int = 1 * P   ## Kontakt gilt auch bei minimalem Abstand nach Abprall

const COLLISION_ITERATIONS: int = 3

const MASK_UNIT: int = 1
const MASK_BALL: int = 2

## --- Zustand: Indizes im PackedInt64Array --------------------------------------------------
const G_TICK: int = 0
const G_UNITS_FROZEN: int = 1
const G_BALL_FROZEN: int = 2
const G_BALL_VISIBLE: int = 3
const G_LAST_TOUCHER: int = 4
const G_PREV_TOUCHER: int = 5
const G_LAST_TOUCH_TICK: int = 6
const G_PREV_TOUCH_TICK: int = 7
const B_X: int = 8
const B_Y: int = 9
const B_VX: int = 10
const B_VY: int = 11
const B_PX: int = 12
const B_PY: int = 13
const UNITS_START: int = 14
const U_STRIDE: int = 17
const U_X: int = 0
const U_Y: int = 1
const U_VX: int = 2
const U_VY: int = 3
const U_RAMP: int = 4
const U_LDX: int = 5
const U_LDY: int = 6
const U_DASH_T: int = 7
const U_DASH_CD: int = 8
const U_DDX: int = 9
const U_DDY: int = 10
const U_TRAP_T: int = 11
const U_SHOOT_T: int = 12
const U_TOUCHING: int = 13
## 1 = Spieler hat das Match verlassen: Einheit ist aus dem Spiel (kein Bewegen, keine Kollision).
const U_GONE: int = 14
## Ball halten (getimt): >0 = laeuft noch so viele Ticks, <0 = Abklingzeit, 0 = bereit.
const U_HOLD_T: int = 15
## Versuchs-Fenster nach einem Rechtsklick (Ticks), in dem der Ball ankommen muss.
const U_HOLD_W: int = 16
## Wohin eine entfernte Einheit geschoben wird (weit ausserhalb des Feldes).
const GONE_POS: int = -1000000 * P

var state: PackedInt64Array = PackedInt64Array()
var unit_count: int = 0

## Unveraenderliche Werte pro Einheit.
var _start_x: PackedInt64Array = PackedInt64Array()
var _start_y: PackedInt64Array = PackedInt64Array()
var _speed_start: PackedInt64Array = PackedInt64Array()
var _speed_max: PackedInt64Array = PackedInt64Array()
var _accel_tick: PackedInt64Array = PackedInt64Array()
var _stop_tick: PackedInt64Array = PackedInt64Array()
var _is_human: PackedInt64Array = PackedInt64Array()
var _ease: Array = []
var _ball_start_x: int = 0
var _ball_start_y: int = 0

## Geometrie: [x, y, r, e, mask], [cx, cy, half_w, half_h, e, mask], [ax, ay, R, sx, sy, e]
var _circles: Array = []
var _rects: Array = []
var _corners: Array = []
## Flache Kopien fuer die Kollisionspruefung (pro Tick viele Zugriffe -> Packed-Arrays).
var _circ_f: PackedInt64Array = PackedInt64Array()   ## je 5: x, y, r, e, mask
var _rect_f: PackedInt64Array = PackedInt64Array()   ## je 6: cx, cy, hw, hh, e, mask
var _corn_f: PackedInt64Array = PackedInt64Array()   ## je 6: ax, ay, R, sx, sy, e
## Tore: [mouth_x, center_y, half_h, inward_sign, side]  (side 0 = linkes Tor, 1 = rechtes)
var _goals: Array = []

## Ereignisse des letzten step() - z.B. ["goal", side, x, y] oder ["kick", unit, vx, vy].
var events: Array = []

## Baut eine neue Simulation. scale = Arenagroesse wie arena_scaler.gd (1v1 1.0, 2v2 1.1, ...).
## units: Array von Dictionaries {x, y (Pixel, schon skaliert), human (bool),
## start_speed, max_speed, acceleration, stop_deceleration (Pixel-Werte wie in den Szenen)}.
func setup(scale: float, units: Array, ball_x: float, ball_y: float) -> void:
	unit_count = units.size()
	state.resize(UNITS_START + U_STRIDE * unit_count)
	state.fill(0)
	_start_x.resize(unit_count)
	_start_y.resize(unit_count)
	_speed_start.resize(unit_count)
	_speed_max.resize(unit_count)
	_accel_tick.resize(unit_count)
	_stop_tick.resize(unit_count)
	_is_human.resize(unit_count)
	_ease = []
	for i in range(unit_count):
		var u: Dictionary = units[i]
		_start_x[i] = _px(u.x)
		_start_y[i] = _px(u.y)
		_speed_start[i] = _px(u.start_speed)
		_speed_max[i] = _px(u.max_speed)
		_accel_tick[i] = _px(u.acceleration) / TICK_RATE
		_stop_tick[i] = _px(u.stop_deceleration) / TICK_RATE
		_is_human[i] = 1 if u.human else 0
		_ease.append(EASE_PLAYER if u.human else EASE_AI)
	_ball_start_x = _px(ball_x)
	_ball_start_y = _px(ball_y)
	_build_geometry(scale)
	_circ_f = PackedInt64Array()
	for c in _circles:
		_circ_f.append_array(PackedInt64Array([c[0], c[1], c[2], c[3], c[4]]))
	_rect_f = PackedInt64Array()
	for w in _rects:
		_rect_f.append_array(PackedInt64Array([w[0], w[1], w[2], w[3], w[4], w[5]]))
	_corn_f = PackedInt64Array()
	for c in _corners:
		_corn_f.append_array(PackedInt64Array([c[0], c[1], c[2], c[3], c[4], c[5]]))
	state[G_BALL_VISIBLE] = 1
	state[G_LAST_TOUCHER] = -1
	state[G_PREV_TOUCHER] = -1
	reset_positions()

## Pixel (float) -> Festkomma. Nur beim Aufbau benutzt; round() auf exakt darstellbaren Werten
## ist auf allen Plattformen gleich.
static func _px(v: float) -> int:
	return int(round(v * P))

static func encode_input(dir_index: int, shoot: bool, trap: bool, dash: bool, kick_power_milli: int = 0) -> int:
	var v: int = dir_index & IN_DIR_MASK
	if shoot:
		v |= IN_SHOOT
	if trap:
		v |= IN_TRAP
	if dash:
		v |= IN_DASH
	v |= (clampi(kick_power_milli, 0, 1000) << IN_POWER_SHIFT)
	return v

## Richtungs-Index aus Tastenachsen (-1/0/1).
static func dir_index_from_axes(x: int, y: int) -> int:
	for i in range(DIRS.size()):
		var d: Array = DIRS[i]
		if signi(d[0]) == x and signi(d[1]) == y:
			return i
	return 0

## Exakte ganzzahlige Wurzel (deterministisch, siehe Kopfkommentar).
static func isqrt(n: int) -> int:
	if n <= 0:
		return 0
	var x: int = int(sqrt(float(n)))
	while x * x > n:
		x -= 1
	while (x + 1) * (x + 1) <= n:
		x += 1
	return x

func _build_geometry(s: float) -> void:
	_circles = []
	_rects = []
	_corners = []
	_goals = []
	var inner_mask: int = MASK_BALL
	var both: int = MASK_UNIT | MASK_BALL
	# Innenwaende + Torrueckwaende (nur fuer den Ball), wie Main.tscn * Arenagroesse.
	for r in [
		[1280.0, -16.0, 2656.0, 32.0], [1280.0, 1456.0, 2656.0, 32.0],
		[-16.0, 264.0, 32.0, 528.0], [-16.0, 1176.0, 32.0, 528.0],
		[2576.0, 264.0, 32.0, 528.0], [2576.0, 1176.0, 32.0, 528.0],
		[-96.0, 720.0, 32.0, 1440.0], [2656.0, 720.0, 32.0, 1440.0],
	]:
		_rects.append([_px(r[0] * s), _px(r[1] * s), _px(r[2] * s / 2.0), _px(r[3] * s / 2.0), E_BALL_WALL, inner_mask])
	# Aussenwaende (Spieler und Ball).
	for r in [
		[1280.0, -330.0, 3280.0, 60.0], [1280.0, 1770.0, 3280.0, 60.0],
		[-330.0, 720.0, 60.0, 2160.0], [2890.0, 720.0, 60.0, 2160.0],
	]:
		_rects.append([_px(r[0] * s), _px(r[1] * s), _px(r[2] * s / 2.0), _px(r[3] * s / 2.0), E_OUTER, both])
	# Abgerundete Ecken (nur Ball): Viertelkreis um (Ecke + dir * groesse).
	var size: float = 112.0 * s
	for c in [[0.0, 0.0, 1, 1], [2560.0, 0.0, -1, 1], [0.0, 1440.0, 1, -1], [2560.0, 1440.0, -1, -1]]:
		_corners.append([_px(c[0] * s + c[2] * size), _px(c[1] * s + c[3] * size), _px(size), c[2], c[3], E_BALL_CORNER])
	# Tore: Muendung bei x = 0 bzw. 2560 (*s), halbe Hoehe 192 (*s); Pfosten r = 10 (nicht skaliert).
	var half_h: float = 192.0 * s
	var cy: float = 720.0 * s
	for g in [[0.0, 1, 0], [2560.0 * s, -1, 1]]:
		var mouth_x: float = g[0]
		_goals.append([_px(mouth_x), _px(cy), _px(half_h), g[1], g[2]])
		for py in [cy - half_h, cy + half_h]:
			_circles.append([_px(mouth_x), _px(py), 10 * P, E_POST, both])

## Alle Einheiten und den Ball auf die Startpositionen (Anstoss).
func reset_positions() -> void:
	for i in range(unit_count):
		var b: int = UNITS_START + i * U_STRIDE
		if state[b + U_GONE] != 0:
			continue
		state[b + U_X] = _start_x[i]
		state[b + U_Y] = _start_y[i]
		state[b + U_VX] = 0
		state[b + U_VY] = 0
		state[b + U_RAMP] = 0
		state[b + U_LDX] = 0
		state[b + U_LDY] = 0
		state[b + U_DASH_T] = 0
		state[b + U_TRAP_T] = 0
		state[b + U_SHOOT_T] = 0
		state[b + U_TOUCHING] = 0
		state[b + U_HOLD_T] = 0
		state[b + U_HOLD_W] = 0
	state[B_X] = _ball_start_x
	state[B_Y] = _ball_start_y
	state[B_VX] = 0
	state[B_VY] = 0
	state[B_PX] = _ball_start_x
	state[B_PY] = _ball_start_y
	state[G_BALL_VISIBLE] = 1

## Spieler hat das Match verlassen (online 2v2): Einheit verschwindet dauerhaft vom Feld.
func remove_unit(i: int) -> void:
	if i < 0 or i >= unit_count:
		return
	var b: int = UNITS_START + i * U_STRIDE
	for k in range(U_STRIDE):
		state[b + k] = 0
	state[b + U_GONE] = 1
	state[b + U_X] = GONE_POS
	state[b + U_Y] = GONE_POS

func is_unit_gone(i: int) -> bool:
	return state[UNITS_START + i * U_STRIDE + U_GONE] != 0

func set_units_frozen(value: bool) -> void:
	state[G_UNITS_FROZEN] = 1 if value else 0

func set_ball_frozen(value: bool) -> void:
	state[G_BALL_FROZEN] = 1 if value else 0

## Ein Tick. inputs: PackedInt64Array/Array mit einem Eingabewert pro Einheit.
func step(inputs) -> void:
	events = []
	state[G_TICK] += 1
	var units_frozen: bool = state[G_UNITS_FROZEN] != 0
	var ball_frozen: bool = state[G_BALL_FROZEN] != 0

	if not units_frozen:
		for i in range(unit_count):
			if state[UNITS_START + i * U_STRIDE + U_GONE] != 0:
				continue
			_update_unit(i, int(inputs[i]) if i < inputs.size() else 0, ball_frozen)

	# Daempfung
	if not units_frozen:
		for i in range(unit_count):
			var b: int = UNITS_START + i * U_STRIDE
			if state[b + U_GONE] != 0:
				continue
			state[b + U_VX] = state[b + U_VX] * UNIT_DAMP / N
			state[b + U_VY] = state[b + U_VY] * UNIT_DAMP / N
	state[B_PX] = state[B_X]
	state[B_PY] = state[B_Y]
	if not ball_frozen:
		state[B_VX] = state[B_VX] * BALL_DAMP / N
		state[B_VY] = state[B_VY] * BALL_DAMP / N

	# Bewegen
	if not units_frozen:
		for i in range(unit_count):
			var b: int = UNITS_START + i * U_STRIDE
			if state[b + U_GONE] != 0:
				continue
			state[b + U_X] += state[b + U_VX] / TICK_RATE
			state[b + U_Y] += state[b + U_VY] / TICK_RATE
	if not ball_frozen:
		state[B_X] += state[B_VX] / TICK_RATE
		state[B_Y] += state[B_VY] / TICK_RATE

	# Zusammenstoesse
	for _it in range(COLLISION_ITERATIONS):
		_resolve_collisions(units_frozen, ball_frozen)

	if not ball_frozen:
		_check_goals()

## --- Einheiten ------------------------------------------------------------------------------
func _update_unit(i: int, inp: int, ball_frozen: bool) -> void:
	var b: int = UNITS_START + i * U_STRIDE
	var di: int = inp & IN_DIR_MASK
	if di >= 9:
		di = 0
	var dx: int = DIR_X[di]
	var dy: int = DIR_Y[di]
	var human: bool = _is_human[i] != 0

	if human:
		if (inp & IN_SHOOT) != 0:
			state[b + U_SHOOT_T] = SHOOT_BUFFER_TICKS
		if (inp & IN_TRAP) != 0:
			state[b + U_TRAP_T] = TRAP_TICKS
		if (inp & IN_DASH) != 0:
			_try_dash(b, dx, dy)

	var holding: bool = human and _update_hold(b, inp, ball_frozen)
	# Langsamer beim Dribbeln (wie player.gd) und beim Halten.
	var mult: int = N
	if holding:
		mult = HOLD_MULT
	elif human and state[b + U_TOUCHING] != 0:
		mult = DRIBBLE_MULT
	_move(i, b, dx, dy, mult)
	if human:
		_process_dash(b)
		_ball_contact(i, b, ball_frozen)
		if holding:
			_hold_ball(b, (inp >> IN_AIM_SHIFT) % AIM_STEPS)
		_process_shoot(i, b, ball_frozen)
	else:
		var power: int = (inp >> IN_POWER_SHIFT) & 1023
		if power > 0 and not ball_frozen:
			_kick(i, b, power * 1000)

## Getimtes Halten: startet nur, wenn im Annahme-Fenster (Rechtsklick gerade gedrueckt) der Ball
## nah genug ist; laeuft hoechstens HOLD_TICKS und endet frueher, wenn man loslaesst oder den Ball
## verliert. Danach Abklingzeit. Gibt zurueck, ob in diesem Tick gehalten wird.
func _update_hold(b: int, inp: int, ball_frozen: bool) -> bool:
	var ht: int = state[b + U_HOLD_T]
	if ht < 0:
		# Pause laeuft
		state[b + U_HOLD_T] = ht + 1
		state[b + U_HOLD_W] = 0
		return false
	if ball_frozen:
		state[b + U_HOLD_T] = 0
		state[b + U_HOLD_W] = 0
		return false
	var gap: int = _ball_gap(b)
	if ht == 0:
		# Noch nicht am Halten: Rechtsklick oeffnet das Versuchs-Fenster.
		if (inp & IN_TRAP) != 0 and state[b + U_HOLD_W] == 0:
			state[b + U_HOLD_W] = GRAB_WINDOW_TICKS
		var w: int = state[b + U_HOLD_W]
		if w <= 0:
			return false
		if gap <= GRAB_GAP and (inp & IN_HOLD) != 0:
			state[b + U_HOLD_W] = 0
			ht = HOLD_TICKS
		else:
			w -= 1
			state[b + U_HOLD_W] = w
			if w == 0:
				state[b + U_HOLD_T] = -MISS_COOLDOWN_TICKS
			return false
	if (inp & IN_HOLD) == 0 or gap > HOLD_RANGE:
		state[b + U_HOLD_T] = -HOLD_COOLDOWN_TICKS
		return false
	ht -= 1
	state[b + U_HOLD_T] = ht if ht > 0 else -HOLD_COOLDOWN_TICKS
	return true

## Abstand zwischen Figur- und Ballrand.
func _ball_gap(b: int) -> int:
	var dx: int = state[B_X] - state[b + U_X]
	var dy: int = state[B_Y] - state[b + U_Y]
	return isqrt(dx * dx + dy * dy) - UNIT_RADIUS - BALL_RADIUS

## Ball halten: Wunsch-Geschwindigkeit = Geschwindigkeit der Figur + Zug zum Haltepunkt (Richtung
## Maus). Die Ball-Geschwindigkeit naehert sich dem nur mit begrenzter Beschleunigung - je weiter
## weg der Ball, desto schwaecher. Liegt der Haltepunkt hinter einem, rollt der Ball an der Figur
## entlang herum (die normale Kollision schiebt ihn aussen vorbei).
func _hold_ball(b: int, aim: int) -> void:
	var gap: int = _ball_gap(b)
	var strength: int = N
	if gap > HOLD_FULL:
		strength = N * (HOLD_RANGE - gap) / (HOLD_RANGE - HOLD_FULL)
	if strength <= 0:
		return
	var hold_dist: int = UNIT_RADIUS + BALL_RADIUS + HOLD_GAP
	var ax: int = AIM_X[aim]
	var ay: int = AIM_Y[aim]
	# Liegt der Haltepunkt mehr als 60 Grad neben dem Ball: Ziel ist erst ein Punkt 60 Grad
	# weiter auf dem Kreis um die Figur - der Ball wandert so aussen herum statt in die Figur.
	var bdx: int = state[B_X] - state[b + U_X]
	var bdy: int = state[B_Y] - state[b + U_Y]
	var bl: int = isqrt(bdx * bdx + bdy * bdy)
	if bl > 0:
		var ux: int = bdx * N / bl
		var uy: int = bdy * N / bl
		if (ux * ax + uy * ay) / N < 500000:
			var side: int = 1 if (ux * ay - uy * ax) >= 0 else -1
			# um 60 Grad Richtung Haltepunkt drehen (cos 60 = 0.5, sin 60 = 0.866)
			ax = (ux * 500000 - side * uy * 866025) / N
			ay = (uy * 500000 + side * ux * 866025) / N
	var tx: int = state[b + U_X] + ax * hold_dist / N
	var ty: int = state[b + U_Y] + ay * hold_dist / N
	var sx: int = (tx - state[B_X]) * HOLD_SPRING
	var sy: int = (ty - state[B_Y]) * HOLD_SPRING
	var sl: int = isqrt(sx * sx + sy * sy)
	if sl > HOLD_MAX_REL:
		sx = sx * HOLD_MAX_REL / sl
		sy = sy * HOLD_MAX_REL / sl
	_vel_toward(B_VX, state[b + U_VX] + sx, state[b + U_VY] + sy, HOLD_ACCEL_PER_TICK * strength / N)

func _move(i: int, b: int, d0: int, d1: int, mult: int) -> void:
	var vx: int = state[b + U_VX]
	var vy: int = state[b + U_VY]
	if d0 != 0 or d1 != 0:
		var ldx: int = state[b + U_LDX]
		var ldy: int = state[b + U_LDY]
		if ldx != 0 or ldy != 0:
			var dot: int = (ldx * d0 + ldy * d1) / N
			if dot < 0:
				state[b + U_RAMP] = state[b + U_RAMP] * clampi(N + dot, 0, N) / N
		state[b + U_LDX] = d0
		state[b + U_LDY] = d1
		state[b + U_RAMP] = mini(state[b + U_RAMP] + 1, RAMP_TICKS)
		var eased: int = _ease[i][state[b + U_RAMP]]
		var s0: int = _speed_start[i] * mult / N
		var s1: int = _speed_max[i] * mult / N
		var cap: int = s0 + (s1 - s0) * eased / N
		var tx: int = d0 * cap / N
		var ty: int = d1 * cap / N
		_vel_toward(b + U_VX, tx, ty, _accel_tick[i])
	else:
		_vel_toward(b + U_VX, 0, 0, _stop_tick[i])
		state[b + U_RAMP] = 0
		state[b + U_LDX] = 0
		state[b + U_LDY] = 0

## Geschwindigkeit (state[vi], state[vi+1]) um hoechstens step_len Richtung (tx, ty) aendern.
func _vel_toward(vi: int, tx: int, ty: int, step_len: int) -> void:
	var x: int = state[vi]
	var y: int = state[vi + 1]
	var dx: int = tx - x
	var dy: int = ty - y
	var dist: int = isqrt(dx * dx + dy * dy)
	if dist <= step_len or dist == 0:
		state[vi] = tx
		state[vi + 1] = ty
		return
	state[vi] = x + dx * step_len / dist
	state[vi + 1] = y + dy * step_len / dist

func _try_dash(b: int, dx: int, dy: int) -> void:
	if state[b + U_DASH_CD] > 0 or state[b + U_DASH_T] > 0:
		return
	if dx == 0 and dy == 0:
		dx = state[b + U_LDX]
		dy = state[b + U_LDY]
	if dx == 0 and dy == 0:
		return
	state[b + U_DDX] = dx
	state[b + U_DDY] = dy
	state[b + U_DASH_T] = DASH_TICKS
	state[b + U_DASH_CD] = DASH_COOLDOWN_TICKS

func _process_dash(b: int) -> void:
	if state[b + U_DASH_CD] > 0:
		state[b + U_DASH_CD] -= 1
	if state[b + U_DASH_T] > 0:
		state[b + U_DASH_T] -= 1
		state[b + U_VX] = state[b + U_DDX] * DASH_SPEED / N
		state[b + U_VY] = state[b + U_DDY] * DASH_SPEED / N

func _ball_contact(i: int, b: int, ball_frozen: bool) -> void:
	if state[b + U_TRAP_T] > 0:
		state[b + U_TRAP_T] -= 1
	if ball_frozen:
		state[b + U_TOUCHING] = 0
		return
	var dx: int = state[B_X] - state[b + U_X]
	var dy: int = state[B_Y] - state[b + U_Y]
	var reach: int = UNIT_RADIUS + BALL_RADIUS + TOUCH_TOLERANCE
	var touching: bool = dx * dx + dy * dy <= reach * reach
	if touching:
		_record_touch(i)
		if state[b + U_TOUCHING] == 0 and state[b + U_TRAP_T] > 0:
			state[B_VX] = state[B_VX] * TRAP_RETENTION / N
			state[B_VY] = state[B_VY] * TRAP_RETENTION / N
			state[b + U_TRAP_T] = 0
		else:
			_vel_toward(B_VX, state[b + U_VX], state[b + U_VY], CONTACT_PULL_PER_TICK)
	state[b + U_TOUCHING] = 1 if touching else 0

func _process_shoot(i: int, b: int, ball_frozen: bool) -> void:
	if state[b + U_SHOOT_T] <= 0:
		return
	if not ball_frozen and _in_kick_range(b):
		_wall_kick_recoil(b)
		_kick(i, b, N)
		state[b + U_SHOOT_T] = 0
	else:
		state[b + U_SHOOT_T] -= 1

func _in_kick_range(b: int) -> bool:
	var dx: int = state[B_X] - state[b + U_X]
	var dy: int = state[B_Y] - state[b + U_Y]
	var reach: int = UNIT_RADIUS + BALL_RADIUS + KICK_RANGE
	return dx * dx + dy * dy <= reach * reach

## Schuss entlang der Linie Einheit -> Ball (power mit N skaliert).
func _kick(i: int, b: int, power: int) -> void:
	if not _in_kick_range(b):
		return
	var dx: int = state[B_X] - state[b + U_X]
	var dy: int = state[B_Y] - state[b + U_Y]
	var dist: int = isqrt(dx * dx + dy * dy)
	var nx: int = N
	var ny: int = 0
	if dist > 0:
		nx = dx * N / dist
		ny = dy * N / dist
	events.append(["kick", i, state[B_VX], state[B_VY]])
	_record_touch(i)
	var dv: int = KICK_IMPULSE * power / N
	state[B_VX] += nx * dv / N
	state[B_VY] += ny * dv / N

## Liegt der Ball in Schussrichtung an einer Wand an: Figur zusaetzlich von der Wand wegstossen.
func _wall_kick_recoil(b: int) -> void:
	var dx: int = state[B_X] - state[b + U_X]
	var dy: int = state[B_Y] - state[b + U_Y]
	var dist: int = isqrt(dx * dx + dy * dy)
	if dist == 0:
		return
	var nx: int = dx * N / dist
	var ny: int = dy * N / dist
	var depth_now: int = _ball_wall_depth(state[B_X], state[B_Y])
	var depth_ahead: int = _ball_wall_depth(state[B_X] + nx * WALL_KICK_PROBE / N, state[B_Y] + ny * WALL_KICK_PROBE / N)
	if depth_ahead - depth_now < WALL_KICK_MIN_DEPTH:
		return
	state[b + U_VX] -= nx * WALL_KICK_RECOIL / N
	state[b + U_VY] -= ny * WALL_KICK_RECOIL / N

## Wie tief ein Ball an Position (px, py) in Waenden/Pfosten/Ecken stecken wuerde (0 = frei).
func _ball_wall_depth(px: int, py: int) -> int:
	var r: int = BALL_RADIUS
	var deepest: int = 0
	var nc: int = _circ_f.size()
	var ci: int = 0
	while ci < nc:
		if (_circ_f[ci + 4] & MASK_BALL) != 0:
			var cx: int = px - _circ_f[ci]
			var cy: int = py - _circ_f[ci + 1]
			var rs: int = r + _circ_f[ci + 2]
			var d2: int = cx * cx + cy * cy
			if d2 < rs * rs:
				deepest = maxi(deepest, rs - isqrt(d2))
		ci += 5
	var nr: int = _rect_f.size()
	var ri: int = 0
	while ri < nr:
		var w0: int = _rect_f[ri]
		var w1: int = _rect_f[ri + 1]
		var w2: int = _rect_f[ri + 2]
		var w3: int = _rect_f[ri + 3]
		var w5: int = _rect_f[ri + 5]
		ri += 6
		if (w5 & MASK_BALL) == 0:
			continue
		var qx: int = clampi(px, w0 - w2, w0 + w2)
		var qy: int = clampi(py, w1 - w3, w1 + w3)
		var ex: int = px - qx
		var ey: int = py - qy
		var e2: int = ex * ex + ey * ey
		if e2 == 0:
			deepest = maxi(deepest, r * 2)
		elif e2 < r * r:
			deepest = maxi(deepest, r - isqrt(e2))
	var n: int = _corn_f.size()
	var k: int = 0
	while k < n:
		var c0: int = _corn_f[k]
		var c1: int = _corn_f[k + 1]
		var c2: int = _corn_f[k + 2]
		var c3: int = _corn_f[k + 3]
		var c4: int = _corn_f[k + 4]
		k += 6
		if (px - c0) * c3 >= 0 or (py - c1) * c4 >= 0:
			continue
		var fx: int = c0 - px
		var fy: int = c1 - py
		var over: int = isqrt(fx * fx + fy * fy) - (c2 - r)
		if over > 0:
			deepest = maxi(deepest, over)
	return deepest

func _record_touch(i: int) -> void:
	state[G_PREV_TOUCHER] = state[G_LAST_TOUCHER]
	state[G_PREV_TOUCH_TICK] = state[G_LAST_TOUCH_TICK]
	state[G_LAST_TOUCHER] = i
	state[G_LAST_TOUCH_TICK] = state[G_TICK]

## --- Zusammenstoesse -------------------------------------------------------------------------
func _resolve_collisions(units_frozen: bool, ball_frozen: bool) -> void:
	if not units_frozen:
		# Einheit <-> Einheit
		for i in range(unit_count):
			var bi: int = UNITS_START + i * U_STRIDE
			if state[bi + U_GONE] != 0:
				continue
			for j in range(i + 1, unit_count):
				var bj: int = UNITS_START + j * U_STRIDE
				if state[bj + U_GONE] != 0:
					continue
				_circle_pair(bi, UNIT_RADIUS, UNIT_INV_MASS, bj, UNIT_RADIUS, UNIT_INV_MASS, E_UNIT_UNIT)
		# Einheit <-> Ball
		if not ball_frozen:
			for i in range(unit_count):
				if state[UNITS_START + i * U_STRIDE + U_GONE] != 0:
					continue
				_circle_pair(UNITS_START + i * U_STRIDE, UNIT_RADIUS, UNIT_INV_MASS, B_X, BALL_RADIUS, BALL_INV_MASS, E_UNIT_BALL)
		# Einheit <-> statisch
		for i in range(unit_count):
			if state[UNITS_START + i * U_STRIDE + U_GONE] != 0:
				continue
			_static_shapes(UNITS_START + i * U_STRIDE, UNIT_RADIUS, MASK_UNIT)
	elif not ball_frozen:
		# Einheiten stehen still (unbeweglich), Ball laeuft trotzdem gegen sie.
		for i in range(unit_count):
			if state[UNITS_START + i * U_STRIDE + U_GONE] != 0:
				continue
			_circle_pair(UNITS_START + i * U_STRIDE, UNIT_RADIUS, 0, B_X, BALL_RADIUS, BALL_INV_MASS, E_UNIT_BALL)
	if not ball_frozen:
		_static_shapes(B_X, BALL_RADIUS, MASK_BALL)
		_ball_corners()

## Zwei Kreise; a/b sind Basis-Indizes, an denen x, y, vx, vy hintereinander stehen
## (gilt fuer Einheiten und den Ball). inv = inverse Masse (0 = unbeweglich).
func _circle_pair(a: int, ra: int, inv_a: int, b: int, rb: int, inv_b: int, e: int) -> void:
	var dx: int = state[b] - state[a]
	var dy: int = state[b + 1] - state[a + 1]
	var rs: int = ra + rb
	var d2: int = dx * dx + dy * dy
	if d2 >= rs * rs:
		return
	var inv_sum: int = inv_a + inv_b
	if inv_sum == 0:
		return
	var dist: int = isqrt(d2)
	var nx: int = N
	var ny: int = 0
	if dist > 0:
		nx = dx * N / dist
		ny = dy * N / dist
	var pen: int = rs - dist
	# Lage korrigieren (nach Massen aufgeteilt)
	var pa: int = pen * inv_a / inv_sum
	var pb: int = pen - pa
	if inv_a > 0:
		state[a] -= nx * pa / N
		state[a + 1] -= ny * pa / N
	if inv_b > 0:
		state[b] += nx * pb / N
		state[b + 1] += ny * pb / N
	# Geschwindigkeit (Impuls mit Abprall), nur wenn sie aufeinander zu laufen
	var vrel: int = ((state[b + 2] - state[a + 2]) * nx + (state[b + 3] - state[a + 3]) * ny) / N
	if vrel >= 0:
		return
	var k: int = (N + e) * vrel / N
	if inv_a > 0:
		var ka: int = k * inv_a / inv_sum
		state[a + 2] += nx * ka / N
		state[a + 3] += ny * ka / N
	if inv_b > 0:
		var kb: int = k * inv_b / inv_sum
		state[b + 2] -= nx * kb / N
		state[b + 3] -= ny * kb / N

## Kreis gegen statische Kreise (Pfosten) und Rechtecke (Waende).
func _static_shapes(a: int, r: int, mask: int) -> void:
	var px: int = state[a]
	var py: int = state[a + 1]
	var nc: int = _circ_f.size()
	var ci: int = 0
	while ci < nc:
		if (_circ_f[ci + 4] & mask) == 0:
			ci += 5
			continue
		var dx: int = px - _circ_f[ci]
		var dy: int = py - _circ_f[ci + 1]
		var rs: int = r + _circ_f[ci + 2]
		if dx >= rs or dx <= -rs or dy >= rs or dy <= -rs:
			ci += 5
			continue
		var d2: int = dx * dx + dy * dy
		if d2 >= rs * rs:
			ci += 5
			continue
		var dist: int = isqrt(d2)
		var nx: int = N
		var ny: int = 0
		if dist > 0:
			nx = dx * N / dist
			ny = dy * N / dist
		_push_static(a, nx, ny, rs - dist, _circ_f[ci + 3])
		px = state[a]
		py = state[a + 1]
		ci += 5
	var nr: int = _rect_f.size()
	var ri: int = 0
	while ri < nr:
		var w0: int = _rect_f[ri]
		var w1: int = _rect_f[ri + 1]
		var w2: int = _rect_f[ri + 2]
		var w3: int = _rect_f[ri + 3]
		var w4: int = _rect_f[ri + 4]
		var w5: int = _rect_f[ri + 5]
		ri += 6
		if (w5 & mask) == 0:
			continue
		px = state[a]
		py = state[a + 1]
		# Schneller Ausschluss: Kreis-Bounding-Box beruehrt das Rechteck nicht.
		if px - r >= w0 + w2 or px + r <= w0 - w2 or py - r >= w1 + w3 or py + r <= w1 - w3:
			continue
		var qx: int = clampi(px, w0 - w2, w0 + w2)
		var qy: int = clampi(py, w1 - w3, w1 + w3)
		var dx2: int = px - qx
		var dy2: int = py - qy
		var d22: int = dx2 * dx2 + dy2 * dy2
		if d22 >= r * r:
			continue
		if d22 > 0:
			var dist2: int = isqrt(d22)
			_push_static(a, dx2 * N / dist2, dy2 * N / dist2, r - dist2, w4)
		else:
			# Mittelpunkt im Rechteck: auf kuerzestem Weg hinaus.
			var left: int = px - (w0 - w2)
			var right: int = (w0 + w2) - px
			var top: int = py - (w1 - w3)
			var bottom: int = (w1 + w3) - py
			var m: int = mini(mini(left, right), mini(top, bottom))
			if m == left:
				_push_static(a, -N, 0, left + r, w4)
			elif m == right:
				_push_static(a, N, 0, right + r, w4)
			elif m == top:
				_push_static(a, 0, -N, top + r, w4)
			else:
				_push_static(a, 0, N, bottom + r, w4)

## Abgerundete Ecken: im Eckbereich muss der Ball innerhalb des Viertelkreises bleiben.
func _ball_corners() -> void:
	var n: int = _corn_f.size()
	var k: int = 0
	while k < n:
		var c0: int = _corn_f[k]
		var c1: int = _corn_f[k + 1]
		var c2: int = _corn_f[k + 2]
		var c3: int = _corn_f[k + 3]
		var c4: int = _corn_f[k + 4]
		var c5: int = _corn_f[k + 5]
		k += 6
		var px: int = state[B_X]
		var py: int = state[B_Y]
		# Nur zwischen Feldecke und Kreismittelpunkt (in beiden Achsen).
		if (px - c0) * c3 >= 0 or (py - c1) * c4 >= 0:
			continue
		var dx: int = c0 - px
		var dy: int = c1 - py
		var dist: int = isqrt(dx * dx + dy * dy)
		var limit: int = c2 - BALL_RADIUS
		if dist <= limit or dist == 0:
			continue
		# Normale zeigt zurueck ins Feld (zum Kreismittelpunkt).
		_push_static(B_X, dx * N / dist, dy * N / dist, dist - limit, c5)

## Gegen etwas Unbewegliches: hinausschieben und (falls hineinlaufend) abprallen.
func _push_static(a: int, nx: int, ny: int, pen: int, e: int) -> void:
	state[a] += nx * pen / N
	state[a + 1] += ny * pen / N
	var vn: int = (state[a + 2] * nx + state[a + 3] * ny) / N
	if vn >= 0:
		return
	var k: int = (N + e) * vn / N
	state[a + 2] -= nx * k / N
	state[a + 3] -= ny * k / N

## --- Tore ----------------------------------------------------------------------------------
## Zaehlt, sobald der GANZE Ball die Torlinie ueberquert hat (wie goal.gd).
func _check_goals() -> void:
	for g in _goals:
		var mouth_x: int = g[0]
		var inward: int = g[3]   ## +1: Feld liegt bei groesserem x (linkes Tor)
		var prev_signed: int = (mouth_x - state[B_PX]) * inward
		var curr_signed: int = (mouth_x - state[B_X]) * inward
		if prev_signed < BALL_RADIUS and curr_signed >= BALL_RADIUS:
			var span: int = curr_signed - prev_signed
			var cross_y: int = state[B_Y]
			if span > 0:
				cross_y = state[B_PY] + (state[B_Y] - state[B_PY]) * (BALL_RADIUS - prev_signed) / span
			if absi(cross_y - g[1]) <= g[2]:
				events.append(["goal", g[4], mouth_x, cross_y])
				state[G_BALL_FROZEN] = 1
				state[G_BALL_VISIBLE] = 0
				return

## --- Lesen fuer die Anzeige ----------------------------------------------------------------
func unit_pos(i: int) -> Vector2:
	var b: int = UNITS_START + i * U_STRIDE
	return Vector2(state[b + U_X], state[b + U_Y]) / float(P)

func unit_vel(i: int) -> Vector2:
	var b: int = UNITS_START + i * U_STRIDE
	return Vector2(state[b + U_VX], state[b + U_VY]) / float(P)

func unit_dash_cooldown_seconds(i: int) -> float:
	return float(state[UNITS_START + i * U_STRIDE + U_DASH_CD]) / TICK_RATE

func ball_pos() -> Vector2:
	return Vector2(state[B_X], state[B_Y]) / float(P)

func ball_vel() -> Vector2:
	return Vector2(state[B_VX], state[B_VY]) / float(P)

func tick() -> int:
	return state[G_TICK]

## Pruefsumme des Zustands (zum Erkennen von Abweichungen zwischen Rechnern).
func checksum() -> int:
	var h: int = 17
	for v in state:
		h = (h * 31 + posmod(v, 1000000007)) % 2147483647
	return h
