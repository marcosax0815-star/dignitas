extends Node

## Wird als eigene Einstiegsszene gestartet (scenes/server/DedicatedMatchServer.tscn), von
## matchmaking_server.gd per OS.create_process() mit CLI-Argumenten gespawnt. Liest die
## Argumente, setzt MatchConfig entsprechend, startet den WebSocket-Server-Peer und tauscht
## sich danach selbst gegen Main.tscn aus (nicht als Kind einhaengen!) - nur so landet Main
## als echter SceneTree-Root, exakt wie beim Client, der ebenfalls direkt in Main.tscn bootet.
## Das ist Voraussetzung dafuer, dass Godots RPC-Pfad-Aufloesung (matcht per NodePath
## relativ zum SceneTree-Root) auf beiden Seiten dieselben Pfade sieht.
##
## WebSocket statt ENet, damit Browser-Clients (kein rohes UDP aus JS ansprechbar) sich
## verbinden koennen - nginx terminiert TLS davor, dieser Server spricht selbst nur
## unverschluesseltes ws:// auf localhost (siehe DEPLOYMENT.md).

func _ready() -> void:
	# Ohne Grenze laeuft ein Server ohne Bildschirm mit 100 % CPU; 240/s reicht fuer 120 Ticks + Netz.
	Engine.max_fps = 240
	var args: Dictionary = _parse_args()

	var port: int = int(args.get("server-port", "0"))
	var mode: String = args.get("mode", "1v1")
	var slot_count: int = 4 if mode == "2v2" else 2

	var tokens: Dictionary = {}
	for i in range(slot_count):
		if args.has("slot%d-token" % i):
			tokens[i] = args["slot%d-token" % i]

	MatchConfig.mode = mode
	MatchConfig.session_kind = MatchConfig.SessionKind.DEDICATED_SERVER
	MatchConfig.dedicated_slot_tokens = tokens
	MatchConfig.online_ai_slots = []
	if args.has("ai-slots"):
		for part in String(args["ai-slots"]).split(",", false):
			MatchConfig.online_ai_slots.append(int(part))
	MatchConfig.dedicated_match_id = args.get("match-id", "")
	MatchConfig.matchmaking_host = args.get("matchmaking-host", "127.0.0.1")
	MatchConfig.matchmaking_port = int(args.get("matchmaking-port", "7777"))

	var peer := WebSocketMultiplayerPeer.new()
	var err: Error = peer.create_server(port)
	print("dedicated_server_bootstrap: WebSocket-Server auf Port ", port, " gestartet, err=", err, " mode=", mode)
	multiplayer.multiplayer_peer = peer

	# Deferred: die SceneTree haengt gerade noch diesen Node als Root-Scene ein (CLI-Boot direkt
	# in diese Szene) - ein sofortiger change_scene_to_file() innerhalb von _ready() trifft auf
	# einen "Parent node is busy adding/removing children"-Fehler und die Szene wechselt nie.
	get_tree().change_scene_to_file.call_deferred("res://scenes/Main.tscn")

## CLI-Argumente kommen als "--key=value" nach dem "--"-Separator (Godot-Konvention),
## abrufbar ueber OS.get_cmdline_user_args().
func _parse_args() -> Dictionary:
	var result: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			continue
		var stripped: String = arg.substr(2)
		var eq: int = stripped.find("=")
		if eq != -1:
			result[stripped.substr(0, eq)] = stripped.substr(eq + 1)
	return result
