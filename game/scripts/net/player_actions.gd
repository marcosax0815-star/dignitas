class_name PlayerAction
extends RefCounted

## Gemeinsame Aktions-IDs fuer die submit_action-RPC (player.gd sendende und empfangende
## Seite) - an einer Stelle definiert, damit sie nie auseinanderdriften koennen.
const SHOOT: int = 0
const TRAP: int = 1
const DASH: int = 2
