#!/bin/sh
set -e
# Railway gibt den oeffentlichen Port per $PORT vor und die Domain per $RAILWAY_PUBLIC_DOMAIN.
PORT="${PORT:-8080}"
HOST="${PUBLIC_HOST:-${RAILWAY_PUBLIC_DOMAIN:-localhost}}"
sed "s/__PORT__/${PORT}/" /etc/nginx/dignitas.conf.template > /etc/nginx/nginx.conf
nginx
echo "Dignitas-Server: Port ${PORT}, oeffentliche Adresse ${HOST}"
exec /opt/godot/godot --headless --path /app res://scenes/server/MatchmakingServer.tscn -- \
  --port=7777 --ws-port=7778 --public-host="${HOST}" --stats-file=/srv/site/live.json
