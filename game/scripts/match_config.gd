extends Node

## Vom Hauptmenü gesetzt, bevor zu Main.tscn gewechselt wird. "1v1", "2v2" oder "3v3".
var mode: String = "1v1"

## Basis-Groesse beider Maps relativ zur Original-Geometrie in Main.tscn (1.0 = Original,
## 0.9 = 10% kleiner). Gilt fuer 1v1, 2v2 UND 3v3 gleichermassen.
var global_map_scale: float = 1.0

## Wie viel groesser die komplette Arena im 2v2-Modus zusaetzlich zu global_map_scale ist
## (mehr Platz fuer 4 statt 2 Einheiten). Wird von arena_scaler.gd und match_setup.gd
## gemeinsam genutzt, damit Feld-Geometrie und KI-Spawnpunkte immer zueinander passen.
var arena_scale_2v2: float = 1.1

## Nochmal 10% groesser als arena_scale_2v2 (1.1 * 1.1), fuer 6 statt 4 Einheiten im 3v3-Modus.
var arena_scale_3v3: float = 1.21

## OFFLINE = heutiges Verhalten (Mensch + KI, ein Prozess). DEDICATED_SERVER = dieser Prozess
## IST der autoritative Match-Server ohne eigenen menschlichen Spieler (von
## dedicated_server_bootstrap.gd gesetzt). ONLINE_CLIENT = dieser Prozess ist ein reiner
## Client, der einem entfernten DEDICATED_SERVER-Prozess per Matchmaking zugewiesen wurde.
enum SessionKind { OFFLINE, DEDICATED_SERVER, ONLINE_CLIENT }
var session_kind: SessionKind = SessionKind.OFFLINE

## Nur bei ONLINE_CLIENT gesetzt (vom Matchmaking-Client nach match_found): wohin/als wer
## sich dieser Client mit dem zugewiesenen dedizierten Match-Server verbindet.
var online_server_host: String = ""
var online_server_port: int = 0
var online_slot: int = 0
var online_token: String = ""
## Online: Slots, die von einer KI gespielt werden (z.B. 2v2 mit nur 2 Menschen -> [2, 3]).
var online_ai_slots: Array = []
## Einladungslink (?room=CODE) wurde schon benutzt - nach dem Match nicht nochmal beitreten.
var room_link_used: bool = false

## Woher das letzte Match kam ("offline", "search" = Online-Suche, "room" = privater Raum) -
## bestimmt, was "PLAY AGAIN" auf dem Siegerbildschirm macht.
var last_entry: String = "offline"
## Code des letzten privaten Raums (fuer die Revanche).
var last_room_code: String = ""
## Auftrag ans Hauptmenue beim naechsten Oeffnen: "" / "search" / "rematch".
var menu_action: String = ""

## Naechster Revanche-Raum: ABCD -> ABCD-2 -> ABCD-3 ... (beide Spieler rechnen gleich).
func rematch_code(code: String) -> String:
	var dash: int = code.rfind("-")
	if dash > 0 and code.substr(dash + 1).is_valid_int():
		return "%s-%d" % [code.substr(0, dash), int(code.substr(dash + 1)) + 1]
	return code + "-2"

## Eigener Spielername (im Hauptmenue gewaehlt, im Browser gespeichert). Leer = noch keiner.
var player_name: String = ""
## Namen aller Online-Slots (vom Matchmaking-Server, Index = Slot).
var online_names: Array = []
const NAME_MAX_LENGTH: int = 14
const PROFILE_PATH: String = "user://profile.cfg"

## Geheime Geraete-ID fuer die Rangliste (wird beim ersten Start erzeugt und im Browser
## gespeichert; oeffentlich steht nur ein Hash davon).
var player_uid: String = ""

func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_PATH) == OK:
		player_name = clean_name(str(cfg.get_value("player", "name", "")))
		player_uid = str(cfg.get_value("player", "uid", ""))
	if player_uid.length() < 16 and OS.get_cmdline_user_args().is_empty():
		player_uid = Crypto.new().generate_random_bytes(16).hex_encode()
		cfg.set_value("player", "uid", player_uid)
		cfg.save(PROFILE_PATH)

## Eigene oeffentliche Kennung in der Rangliste (gleicher Hash wie auf dem Server).
func public_id() -> String:
	return player_uid.sha256_text().left(12)

func set_player_name(n: String) -> void:
	player_name = clean_name(n)
	var cfg := ConfigFile.new()
	cfg.load(PROFILE_PATH)
	cfg.set_value("player", "name", player_name)
	cfg.save(PROFILE_PATH)

## Name eines Online-Spielers (vom Matchmaking-Server); fuer sich selbst immer der eigene.
func online_name(slot: int) -> String:
	if slot == online_slot and not player_name.is_empty():
		return player_name
	if slot >= 0 and slot < online_names.size():
		var n: String = clean_name(str(online_names[slot]))
		if not n.is_empty():
			return n
	return "Player %d" % (slot + 1)

## Steuerzeichen raus, Leerzeichen zusammenfassen, Laenge begrenzen.
static func clean_name(n: String) -> String:
	var out: String = ""
	for ch in n.strip_edges():
		if ch.unicode_at(0) >= 32:
			out += ch
	while out.contains("  "):
		out = out.replace("  ", " ")
	return out.left(NAME_MAX_LENGTH).strip_edges()

## Nur bei DEDICATED_SERVER gesetzt (von dedicated_server_bootstrap.gd aus den CLI-Argumenten):
## Slot-Index -> erwartetes Einmal-Token, das ein frisch verbundener Peer beim Authentifizieren
## vorweisen muss, bevor er diesem Slot zugeordnet wird.
var dedicated_slot_tokens: Dictionary = {}
## Nur bei DEDICATED_SERVER: eigene Match-ID (fuer die "match_alive"-Rueckmeldung an den
## Matchmaking-Server) und dessen Adresse.
var dedicated_match_id: String = ""
var matchmaking_host: String = "127.0.0.1"
var matchmaking_port: int = 7777

## --- Showcase-/Aufnahme-Modus (fuer automatisch erzeugte TikTok-/Shorts-Clips) ---
## Nur aktiv, wenn das Spiel mit "-- --showcase" gestartet wird (siehe
## scripts/showcase/showcase_director.gd und den Ordner shorts-pipeline/). Im normalen Spiel
## bleibt showcase=false und nichts hiervon hat irgendeine Wirkung.
var showcase: bool = false
## Alle "--schluessel=wert"-Argumente nach "--" (z.B. --mode=2v2 --seed=42 --duration=120).
var showcase_args: Dictionary = {}

func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if not args.has("--showcase"):
		return
	showcase = true
	for a in args:
		if a.begins_with("--") and a.contains("="):
			var kv: PackedStringArray = a.substr(2).split("=", true, 1)
			showcase_args[kv[0]] = kv[1]
	mode = str(showcase_args.get("mode", "2v2"))
	# Seed hier (so frueh wie moeglich) setzen - die KIs wuerfeln in ihrem _ready() ihre
	# "Persoenlichkeit" aus, das muss fuer reproduzierbare Aufnahmen schon vorher feststehen.
	if showcase_args.has("seed"):
		seed(int(showcase_args["seed"]))
	else:
		randomize()
