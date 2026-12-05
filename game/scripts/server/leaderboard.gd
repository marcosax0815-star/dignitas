class_name Leaderboard
extends RefCounted

## Rangliste der Siegesserien (nur auf dem Matchmaking-Server).
##   - Jeder Spieler wird ueber seine geheime Geraete-ID (player_uid, im Browser gespeichert)
##     erkannt, angezeigt wird sein zuletzt benutzter Name.
##   - Sieg in einem gewerteten Online-Match: Serie +1 (Bestwert merken). Niederlage: Serie 0.
##   - Gespeichert in data_dir/leaderboard.json (mit IDs), veroeffentlicht als public_file
##     (ohne IDs - nur ein kurzer Hash, damit jeder Browser seinen eigenen Eintrag findet).

const TOP_COUNT: int = 10

var data_file: String = ""
var public_file: String = ""
## uid -> {"name": String, "streak": int, "best": int, "best_at": int (Unix-Zeit)}
var players: Dictionary = {}

func setup(data_dir: String, public_path: String) -> void:
	public_file = public_path
	if not data_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(data_dir)
		data_file = data_dir.path_join("leaderboard.json")
		var f := FileAccess.open(data_file, FileAccess.READ)
		if f:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				players = parsed.get("players", {})
	print("leaderboard: ", players.size(), " Spieler geladen (", data_file, ")")
	_publish()

## Kurzer, nicht umkehrbarer Hash der ID - so steht die echte ID nirgends oeffentlich.
static func public_id(uid: String) -> String:
	return uid.sha256_text().left(12)

## Nur Buchstaben/Ziffern, 8-40 Zeichen - sonst keine gueltige ID (dann wird nicht gewertet).
static func clean_uid(uid: String) -> String:
	var out: String = ""
	for ch in uid:
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
			out += ch
	return out if out.length() >= 8 and out.length() <= 40 else ""

## Ein Spieler hat gewonnen (won) bzw. verloren. counts_win=false: Sieg zaehlt nicht (z.B.
## Gegner nach wenigen Sekunden gegangen) - die Serie bleibt dann einfach stehen.
func record(uid: String, name: String, won: bool, counts_win: bool = true) -> void:
	if uid.is_empty():
		return
	var p: Dictionary = players.get(uid, {"name": "", "streak": 0, "best": 0, "best_at": 0})
	if not name.is_empty():
		p.name = name
	if won:
		if counts_win:
			p.streak = int(p.streak) + 1
			if int(p.streak) > int(p.best):
				p.best = int(p.streak)
				p.best_at = int(Time.get_unix_time_from_system())
	else:
		p.streak = 0
	players[uid] = p

func save() -> void:
	if not data_file.is_empty():
		var f := FileAccess.open(data_file + ".tmp", FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify({"players": players}))
			f.close()
			DirAccess.rename_absolute(data_file + ".tmp", data_file)
	_publish()

## Oeffentliche Datei fuer das Hauptmenue: Top 10 nach bester Serie (bei Gleichstand zaehlt,
## wer sie zuerst geschafft hat) + aktuelle/beste Serie aller Spieler unter ihrem Hash.
func _publish() -> void:
	if public_file.is_empty():
		return
	var ranked: Array = []
	var mine: Dictionary = {}
	for uid in players:
		var p: Dictionary = players[uid]
		if int(p.best) <= 0:
			continue
		ranked.append({"name": str(p.name) if not str(p.name).is_empty() else "Player",
			"best": int(p.best), "streak": int(p.streak), "at": int(p.best_at), "id": public_id(uid)})
		mine[public_id(uid)] = [int(p.streak), int(p.best)]
	ranked.sort_custom(func(a, b) -> bool:
		if a.best != b.best:
			return a.best > b.best
		return a.at < b.at)
	var top: Array = []
	for i in range(mini(TOP_COUNT, ranked.size())):
		var r: Dictionary = ranked[i]
		top.append({"name": r.name, "best": r.best, "streak": r.streak, "id": r.id})
	var f := FileAccess.open(public_file + ".tmp", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"top": top, "players": mine, "updated": int(Time.get_unix_time_from_system())}))
		f.close()
		DirAccess.rename_absolute(public_file + ".tmp", public_file)
