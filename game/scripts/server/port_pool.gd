class_name PortPool
extends RefCounted

## Verwaltet die Ports fuer dediziertie Match-Server-Prozesse. Ein fester Bereich reicht fuer
## v1 (ein einzelner VPS, kein Mehr-Server-Fleet) - siehe Plan fuer den benannten Kompromiss.
const RANGE_START: int = 8100
const RANGE_END: int = 8199

var _in_use: Dictionary = {}

## -1, wenn kein Port mehr frei ist (Server voll ausgelastet).
func allocate() -> int:
	for port in range(RANGE_START, RANGE_END + 1):
		if not _in_use.has(port):
			_in_use[port] = true
			return port
	return -1

func release(port: int) -> void:
	_in_use.erase(port)

func in_use_count() -> int:
	return _in_use.size()
