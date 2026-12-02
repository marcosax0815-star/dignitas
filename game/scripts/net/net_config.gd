class_name NetConfig
extends RefCounted

## Alles rund um oeffentliche Server-Adressen an einer Stelle (nicht in Gameplay-Code
## verstreut). USE_TLS_PROXY schaltet zwischen lokalem Test (ws://, kein TLS) und echtem
## Deployment hinter einem nginx-Reverse-Proxy mit Let's-Encrypt-Zertifikat (wss://) um -
## vor einem Produktions-Export umstellen und PUBLIC_HOST auf die echte Domain setzen
## (siehe DEPLOYMENT.md).
const USE_TLS_PROXY: bool = false
const PUBLIC_HOST: String = "127.0.0.1"

## Client-seitiger WebSocket-Port des Matchmaking-Servers (siehe matchmaking_server.gd's
## ws_listen_port). Getrennt vom rohen TCP-Port 7777, der ausschliesslich fuer den internen
## "match_alive"-Rueckkanal von Match-Server-Prozessen genutzt wird und nie den Browser sieht.
const MATCHMAKING_WS_PORT: int = 7778

## URL, mit der matchmaking_client.gd sich zum Matchmaking-Server verbindet.
static func matchmaking_url() -> String:
	if USE_TLS_PROXY:
		return "wss://%s/ws/matchmaking" % PUBLIC_HOST
	return "ws://%s:%d" % [PUBLIC_HOST, MATCHMAKING_WS_PORT]

## URL, mit der main_menu.gd sich nach match_found zum zugewiesenen dedizierten Match-Server
## verbindet. host/port kommen vom Matchmaking-Server (dessen public_host/Port-Pool) -
## im TLS-Fall wird der Port als Pfad ueber den nginx-Reverse-Proxy geroutet, siehe DEPLOYMENT.md.
static func match_server_url(host: String, port: int) -> String:
	if USE_TLS_PROXY:
		return "wss://%s/match/%d/" % [host, port]
	return "ws://%s:%d" % [host, port]
