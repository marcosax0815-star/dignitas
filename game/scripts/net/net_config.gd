class_name NetConfig
extends RefCounted

## Alles rund um oeffentliche Server-Adressen an einer Stelle (nicht in Gameplay-Code
## verstreut). USE_TLS_PROXY schaltet zwischen lokalem Test (ws://, kein TLS) und echtem
## Deployment hinter einem nginx-Reverse-Proxy mit Let's-Encrypt-Zertifikat (wss://) um -
## vor einem Produktions-Export umstellen und PUBLIC_HOST auf die echte Domain setzen
## (siehe DEPLOYMENT.md).
## Schaltet den Multiplayer-Button im Hauptmenue frei. Erst auf true setzen, wenn ein
## erreichbarer Online-Server laeuft (sonst sucht der Button ins Leere).
const ONLINE_ENABLED: bool = true
const USE_TLS_PROXY: bool = true
## Online-Server auf Railway (Projekt "dignitas", Settings -> Networking).
const PUBLIC_HOST: String = "dignitas-production-02727ada.up.railway.app"
## Nur fuer lokale Tests des Server-Containers (server/, Dockerfile): gleiche Proxy-Pfade wie
## im echten Betrieb, aber unverschluesselt (ws://), weil lokal kein TLS davor sitzt.
const PROXY_WITHOUT_TLS: bool = false

## Client-seitiger WebSocket-Port des Matchmaking-Servers (siehe matchmaking_server.gd's
## ws_listen_port). Getrennt vom rohen TCP-Port 7777, der ausschliesslich fuer den internen
## "match_alive"-Rueckkanal von Match-Server-Prozessen genutzt wird und nie den Browser sieht.
const MATCHMAKING_WS_PORT: int = 7778

## Wird das Spiel direkt vom Railway-Server ausgeliefert, liegt der Server unter derselben
## Adresse wie die Seite (funktioniert dann auch nach einer Umbenennung der Railway-Domain).
static func server_host() -> String:
	if OS.has_feature("web"):
		var page_host: Variant = JavaScriptBridge.eval("location.host", true)
		if page_host is String and (page_host as String).ends_with(".up.railway.app"):
			return page_host
	return PUBLIC_HOST

## URL, mit der matchmaking_client.gd sich zum Matchmaking-Server verbindet.
static func matchmaking_url() -> String:
	if USE_TLS_PROXY:
		return "wss://%s/ws/matchmaking" % server_host()
	if PROXY_WITHOUT_TLS:
		return "ws://%s/ws/matchmaking" % PUBLIC_HOST
	return "ws://%s:%d" % [PUBLIC_HOST, MATCHMAKING_WS_PORT]

## URL, mit der main_menu.gd sich nach match_found zum zugewiesenen dedizierten Match-Server
## verbindet. host/port kommen vom Matchmaking-Server (dessen public_host/Port-Pool) -
## im TLS-Fall wird der Port als Pfad ueber den nginx-Reverse-Proxy geroutet, siehe DEPLOYMENT.md.
static func match_server_url(host: String, port: int) -> String:
	# Hinter dem Proxy laufen Matchmaking und Match-Server unter derselben oeffentlichen
	# Adresse - die vom Server gemeldete Adresse wird dann nicht gebraucht.
	if USE_TLS_PROXY:
		return "wss://%s/match/%d/" % [server_host(), port]
	if PROXY_WITHOUT_TLS:
		return "ws://%s/match/%d/" % [host, port]
	return "ws://%s:%d" % [host, port]
