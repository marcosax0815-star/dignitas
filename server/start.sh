#!/bin/sh
set -e
# Railway gibt den oeffentlichen Port per $PORT vor und die Domain per $RAILWAY_PUBLIC_DOMAIN.
PORT="${PORT:-8080}"
HOST="${PUBLIC_HOST:-${RAILWAY_PUBLIC_DOMAIN:-localhost}}"
sed "s/__PORT__/${PORT}/" /etc/nginx/dignitas.conf.template > /etc/nginx/nginx.conf
nginx
# Rangliste: dauerhaft gespeichert, wenn in Railway ein Volume angehaengt ist (Railway setzt dann
# RAILWAY_VOLUME_MOUNT_PATH) - sonst im Container (geht bei jedem Update verloren).
DATA_DIR="${RAILWAY_VOLUME_MOUNT_PATH:-/srv/data}"
mkdir -p "${DATA_DIR}"
echo "Dignitas-Server: Port ${PORT}, oeffentliche Adresse ${HOST}, Daten in ${DATA_DIR}"
exec /opt/godot/godot --headless --path /app res://scenes/server/MatchmakingServer.tscn -- \
  --port=7777 --ws-port=7778 --public-host="${HOST}" --stats-file=/srv/site/live.json \
  --data-dir="${DATA_DIR}" --board-file=/srv/site/leaderboard.json
