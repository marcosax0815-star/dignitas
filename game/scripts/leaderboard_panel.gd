extends Control

## Rangliste links im Hauptmenue: die laengsten Siegesserien (Online-Siege am Stueck) mit den
## Namen der Spieler. Unten die eigene aktuelle Serie. Die Daten kommen vom Server
## (leaderboard.json, wird alle 30 s neu geladen - siehe main_menu.gd).
## Gut lesbar: grosse Schrift, fast deckender Hintergrund, abwechselnd hinterlegte Zeilen.

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")
const PANEL_SIZE := Vector2(470, 610)
const BG := Color(0.035, 0.04, 0.065, 0.96)
const LINE := Color(1, 1, 1, 0.6)
const ROW_H: float = 40.0
const NAME_FS: int = 20
const NUM_FS: int = 22

var _top: Array = []
var _mine: Array = []          ## [aktuelle Serie, beste Serie] oder leer
var _loaded: bool = false
var _failed: bool = false
var _my_id: String = ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = PANEL_SIZE
	_my_id = MatchConfig.public_id()

func set_data(data: Dictionary) -> void:
	_top = data.get("top", [])
	var players: Dictionary = data.get("players", {})
	_mine = players.get(_my_id, [])
	_loaded = true
	_failed = false
	queue_redraw()

func set_failed() -> void:
	if not _loaded:
		_failed = true
		queue_redraw()

func _draw() -> void:
	var w: float = PANEL_SIZE.x
	var h: float = PANEL_SIZE.y
	var cut: float = 26.0
	# Kasten mit abgeschraegten Ecken (oben rechts / unten links) und heller Kante
	var box := PackedVector2Array([Vector2(0, 0), Vector2(w - cut, 0), Vector2(w, cut),
		Vector2(w, h), Vector2(cut, h), Vector2(0, h - cut)])
	draw_colored_polygon(box, BG)
	var outline := box.duplicate()
	outline.append(box[0])
	draw_polyline(outline, LINE, 2.0, true)

	var x0: float = 26.0
	var x1: float = w - 28.0
	# Kopf: was gezaehlt wird + Spaltenueberschriften
	_text("Most online wins in a row", Vector2(x0, 40), 16, Color(1, 1, 1, 0.75))
	_text("#", Vector2(x0, 76), 14, Color(1, 1, 1, 0.5))
	_text("PLAYER", Vector2(x0 + 46, 76), 14, Color(1, 1, 1, 0.5))
	_text_right("WINS", Vector2(x1, 76), 14, Color(1, 1, 1, 0.5))
	draw_line(Vector2(x0 - 8, 88), Vector2(x1 + 8, 88), Color(1, 1, 1, 0.3), 1.5, true)

	var y0: float = 96.0
	if not _loaded:
		_text("Could not load" if _failed else "Loading...", Vector2(x0, y0 + 32), NAME_FS, Color(1, 1, 1, 0.6))
	elif _top.is_empty():
		_text("No one on the list yet.", Vector2(x0, y0 + 32), NAME_FS, Color(1, 1, 1, 0.85))
		_text("Be the first!", Vector2(x0, y0 + 66), NAME_FS, Color(1, 1, 1, 0.85))
	else:
		for i in range(mini(_top.size(), 10)):
			var e: Dictionary = _top[i]
			var top_y: float = y0 + i * ROW_H
			var base: float = top_y + ROW_H * 0.5 + NAME_FS * 0.38
			var me: bool = str(e.get("id", "")) == _my_id
			# abwechselnd hinterlegt, eigene Zeile heller
			if me:
				draw_rect(Rect2(Vector2(x0 - 10, top_y + 2), Vector2(x1 - x0 + 20, ROW_H - 4)), Color(1, 1, 1, 0.2))
			elif i % 2 == 0:
				draw_rect(Rect2(Vector2(x0 - 10, top_y + 2), Vector2(x1 - x0 + 20, ROW_H - 4)), Color(1, 1, 1, 0.055))
			_text("%d" % (i + 1), Vector2(x0, base), 18, Color(1, 1, 1, 0.95 if i < 3 else 0.6))
			var nm: String = str(e.get("name", "Player"))
			_text(_fit(nm, NAME_FS, 300.0), Vector2(x0 + 46, base), NAME_FS, Color(1, 1, 1, 1.0))
			_text_right(str(int(e.get("best", 0))), Vector2(x1, base + 1), NUM_FS, Color(1, 1, 1, 1.0))

	# Eigene Serie unten
	draw_line(Vector2(x0 - 8, h - 82), Vector2(x1 + 8, h - 82), Color(1, 1, 1, 0.3), 1.5, true)
	if _mine.size() >= 2:
		_text("YOUR STREAK", Vector2(x0, h - 48), 16, Color(1, 1, 1, 0.75))
		_text_right("%d" % int(_mine[0]), Vector2(x1, h - 46), 24, Color(1, 1, 1, 1.0))
		_text("BEST  %d" % int(_mine[1]), Vector2(x0, h - 22), 14, Color(1, 1, 1, 0.55))
	else:
		_text("Win online matches", Vector2(x0, h - 50), 16, Color(1, 1, 1, 0.7))
		_text("to get on the list", Vector2(x0, h - 26), 16, Color(1, 1, 1, 0.7))

func _text(t: String, pos: Vector2, fs: int, col: Color) -> void:
	draw_string(FONT, pos, t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

func _text_right(t: String, pos: Vector2, fs: int, col: Color) -> void:
	var tw: float = FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(FONT, Vector2(pos.x - tw, pos.y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

## Zu lange Namen mit "..." kuerzen.
func _fit(t: String, fs: int, max_w: float) -> String:
	if FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= max_w:
		return t
	while t.length() > 1 and FONT.get_string_size(t + "...", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > max_w:
		t = t.left(t.length() - 1)
	return t + "..."
