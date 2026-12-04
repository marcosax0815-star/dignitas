extends Panel

## Tab-gedrueckt-Uebersicht: Tore, Vorlagen, Paraden und Ping fuer jede Einheit im Match (siehe
## ball_unit.gd::stat_goals/stat_assists/stat_saves, football.gd/goal.gd fuer die Zuordnung).
## Ping ist bislang nur fuer Offline-Matches gedacht (siehe MatchConfig) - dort gibt es keine
## echte Netzwerklatenz, deshalb ein reiner Platzhalter: "0 ms" fuer den Menschen, "-" fuer
## KI-Einheiten.
##
## Groesse und Position werden bei jedem refresh() neu berechnet statt fest in der .tscn zu
## stehen: bei 1v1 (2 Einheiten) waere ein auf 3v3 (6 Einheiten) ausgelegtes Panel ein grosser,
## halbleerer grauer Kasten - stattdessen passt sich die Hoehe der tatsaechlichen Zeilenzahl an
## und das Panel bleibt dabei immer mittig auf dem Bildschirm.

const COLUMN_WIDTH: float = 150.0
const ROW_HEIGHT: float = 34.0
## Muss zum "separation"-Wert von RowsContainer in HUD.tscn passen - sonst faellt die Hoehen-
## Berechnung unten kuerzer aus als das tatsaechlich gebrauchte Platz zwischen den Zeilen.
const ROW_SEPARATION: float = 4.0
const TITLE_HEIGHT: float = 46.0
const MARGIN: float = 16.0

@onready var rows_container: VBoxContainer = $RowsContainer
@onready var title_label: Label = $StatsTitleLabel

## Baut die Zeilen bei jedem Anzeigen (Tab gedrueckt) komplett neu auf, statt sie dauerhaft im
## Baum zu halten und nur Text zu aktualisieren - so ist es automatisch robust gegenueber
## 1v1/2v2/3v3 (unterschiedliche Einheitenzahl), ohne das vorher wissen zu muessen.
##
## free() statt queue_free(): refresh() laeuft jeden Frame, solange Tab gehalten wird (siehe
## hud.gd::_process()). queue_free() entfernt Kinder erst verzoegert - lief refresh() ein
## zweites Mal, bevor die alten Zeilen wirklich weg waren, zaehlte _relayout() unten
## voruebergehend alte UND neue Zeilen zusammen und berechnete das Panel zu gross (leerer
## grauer Bereich unten). free() entfernt sofort, dadurch ist die Zeilenzahl immer korrekt.
func refresh() -> void:
	for child in rows_container.get_children():
		child.free()

	var human: Node = null
	for u in get_tree().get_nodes_in_group("units"):
		if u.get_script() and u.get_script().resource_path.ends_with("player.gd") and u.get("is_local_human") == true:
			human = u
			break
	var online: bool = MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT
	var other_number: int = 1

	_add_row("PLAYER", "GOALS", "ASSISTS", "SAVES", "PING", true)

	var team_count: int = 0
	var opponent_count: int = 0
	for u in get_tree().get_nodes_in_group("units"):
		var label: String
		var ping: String
		if u == human:
			label = u.display_name if not str(u.get("display_name")).is_empty() else ("Player 1" if online else "You")
			ping = "0 ms"
		elif online and u.has_method("compute_sim_input"):
			ping = "-"
			var ai_mate: bool = human != null and is_equal_approx(u.own_goal_x, human.own_goal_x)
			label = "AI (Team)" if ai_mate else "AI"
		elif online:
			ping = "-"
			other_number += 1
			var mate: bool = human != null and is_equal_approx(u.own_goal_x, human.own_goal_x)
			var nm: String = u.display_name if not str(u.get("display_name")).is_empty() else "Player %d" % other_number
			label = "%s%s" % [nm, " (Team)" if mate else ""]
		else:
			ping = "-"
			if human != null and is_equal_approx(u.own_goal_x, human.own_goal_x):
				team_count += 1
				label = "AI (Team) %d" % team_count
			else:
				opponent_count += 1
				label = "AI (Opponent) %d" % opponent_count
		_add_row(label, str(u.stat_goals), str(u.stat_assists), str(u.stat_saves), ping, false)

	_relayout()

func _add_row(name_text: String, goals_text: String, assists_text: String, saves_text: String, ping_text: String, is_header: bool) -> void:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	var font_size: int = 20 if is_header else 18
	for column_text in [name_text, goals_text, assists_text, saves_text, ping_text]:
		var label := Label.new()
		label.text = column_text
		label.custom_minimum_size = Vector2(COLUMN_WIDTH, 0)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", font_size)
		if is_header:
			label.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
		row.add_child(label)
	rows_container.add_child(row)

## Berechnet Panel-Groesse aus der tatsaechlichen Zeilenzahl und zentriert es neu auf dem
## Bildschirm - Breite ist konstant (immer 5 Spalten), nur die Hoehe waechst/schrumpft mit der
## Anzahl der Einheiten (2/4/6 bei 1v1/2v2/3v3, jeweils +1 Kopfzeile). rows_container bekommt
## exakt die Hoehe seines Inhalts (inkl. Zeilenabstand) - vorher war sie groesser als noetig
## bemessen, das hinterliess unten einen leeren grauen Streifen im Panel.
func _relayout() -> void:
	var row_count: int = rows_container.get_child_count()
	var rows_height: float = row_count * ROW_HEIGHT + maxi(row_count - 1, 0) * ROW_SEPARATION

	var content_width: float = COLUMN_WIDTH * 5 + MARGIN * 2
	var content_height: float = TITLE_HEIGHT + rows_height + MARGIN

	size = Vector2(content_width, content_height)
	position = ((get_viewport_rect().size - size) / 2.0).round()

	title_label.position = Vector2(0, MARGIN * 0.5)
	title_label.size = Vector2(content_width, TITLE_HEIGHT - MARGIN * 0.5)

	rows_container.position = Vector2(MARGIN, TITLE_HEIGHT)
	rows_container.size = Vector2(content_width - MARGIN * 2, rows_height)
