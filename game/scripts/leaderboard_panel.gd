extends Control

## Rangliste links im Hauptmenue: die laengsten Siegesserien (Online-Siege am Stueck) mit den
## Namen der Spieler. Unten die eigene aktuelle Serie. Die Daten kommen vom Server
## (leaderboard.json, wird alle 30 s neu geladen - siehe main_menu.gd).

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")
const PANEL_SIZE := Vector2(400, 500)
const BG := Color(0.04, 0.05, 0.08, 0.86)
const LINE := Color(1, 1, 1, 0.55)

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
	var x1: float = w - 26.0
	# Ueberschrift steht auf dem Button darueber - hier nur die Erklaerung.
	_text("Online wins in a row", Vector2(x0, 36), 14, Color(1, 1, 1, 0.55))
	draw_line(Vector2(x0, 52), Vector2(x1, 52), Color(1, 1, 1, 0.25), 1.5, true)

	var y: float = 88.0
	if not _loaded:
		_text("Could not load" if _failed else "Loading...", Vector2(x0, y), 16, Color(1, 1, 1, 0.5))
	elif _top.is_empty():
		_text("No streaks yet.", Vector2(x0, y), 16, Color(1, 1, 1, 0.75))
		_text("Be the first!", Vector2(x0, y + 28), 16, Color(1, 1, 1, 0.75))
	else:
		for i in range(mini(_top.size(), 10)):
			var e: Dictionary = _top[i]
			var me: bool = str(e.get("id", "")) == _my_id
			if me:
				draw_rect(Rect2(Vector2(x0 - 10, y - 21), Vector2(x1 - x0 + 20, 29)), Color(1, 1, 1, 0.12))
			var col := Color(1, 1, 1, 0.95 if i < 3 else 0.8)
			_text("%d" % (i + 1), Vector2(x0, y), 16, Color(1, 1, 1, 0.5))
			var nm: String = str(e.get("name", "Player"))
			_text(_fit(nm, 16, 230.0), Vector2(x0 + 40, y), 16, col)
			_text_right(str(int(e.get("best", 0))), Vector2(x1, y), 18, col)
			y += 33.0

	# Eigene Serie unten
	draw_line(Vector2(x0, h - 74), Vector2(x1, h - 74), Color(1, 1, 1, 0.25), 1.5, true)
	if _mine.size() >= 2:
		_text("YOUR STREAK", Vector2(x0, h - 40), 14, Color(1, 1, 1, 0.6))
		_text_right("%d   (BEST %d)" % [int(_mine[0]), int(_mine[1])], Vector2(x1, h - 40), 16, Color(1, 1, 1, 0.95))
	else:
		_text("Win online matches", Vector2(x0, h - 46), 13, Color(1, 1, 1, 0.55))
		_text("to get on the list", Vector2(x0, h - 26), 13, Color(1, 1, 1, 0.55))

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
