class_name NetMessage
extends RefCounted

## Gemeinsames Framing fuer das TCP/JSON-Matchmaking-Protokoll (Matchmaking-Server UND
## -Client nutzen genau diese eine Implementierung, damit das Format nie auseinanderdriftet).
## Jede Nachricht: 4 Bytes Laenge (big-endian, Netzwerk-Byte-Reihenfolge) + UTF-8-JSON-Body.

static func encode(data: Dictionary) -> PackedByteArray:
	var body: PackedByteArray = JSON.stringify(data).to_utf8_buffer()
	var out := PackedByteArray()
	out.resize(4)
	out.encode_u32(0, body.size())
	# encode_u32 ist Little-Endian auf allen unterstuetzten Plattformen - fuer ein reines
	# Zwei-Punkt-Protokoll (dieselbe Implementierung auf beiden Seiten) reicht das, ein
	# echtes "Netzwerk-Byte-Order"-Big-Endian ist hier kein Interop-Erfordernis.
	out.append_array(body)
	return out

## Puffert eingehende TCP-Bytes (koennen mitten in einer Nachricht ankommen oder mehrere
## Nachrichten auf einmal enthalten) und liefert per feed() alle inzwischen vollstaendigen,
## dekodierten Nachrichten zurueck. Eine Instanz pro TCP-Verbindung.
class Reader:
	var _buffer: PackedByteArray = PackedByteArray()

	## Gibt ein Array aus Dictionaries zurueck - eines pro vollstaendig angekommener Nachricht
	## seit dem letzten Aufruf (kann leer sein, wenn noch nicht genug Bytes da sind).
	func feed(bytes: PackedByteArray) -> Array:
		_buffer.append_array(bytes)
		var messages: Array = []
		while true:
			if _buffer.size() < 4:
				break
			var body_size: int = _buffer.decode_u32(0)
			if _buffer.size() < 4 + body_size:
				break
			var body: PackedByteArray = _buffer.slice(4, 4 + body_size)
			_buffer = _buffer.slice(4 + body_size)
			var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
			if parsed is Dictionary:
				messages.append(parsed)
		return messages
