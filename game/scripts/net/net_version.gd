class_name NetVersion
extends RefCounted

## Versionsnummer von Online-Technik + Physik. Bei JEDER Aenderung an scripts/sim/sim.gd oder
## am Netzwerk-Protokoll (server_broadcast.gd) um 1 erhoehen. Der Matchmaking-Server laesst nur
## Spieler mit derselben Version zusammen spielen - sonst wuerden alte (noch im Browser
## geladene) und neue Versionen unterschiedlich rechnen und alles ruckelt/springt.
const VALUE: int = 11
