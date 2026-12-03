# Online-Server fuer Dignitas (Railway baut dieses Image automatisch aus GitHub).
# Ein Container = nginx (Website + oeffentlicher Port, WebSocket-Weiterleitung) + Godot-Matchmaking-
# Server, der pro Match einen eigenen Godot-Prozess startet. TLS (wss://) macht Railway.
FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends nginx curl unzip ca-certificates \
 && rm -rf /var/lib/apt/lists/*

ARG GODOT_VERSION=4.7.1
RUN curl -fsSL -o /tmp/godot.zip "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" \
 && unzip -q /tmp/godot.zip -d /opt/godot \
 && mv /opt/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64 /opt/godot/godot \
 && chmod +x /opt/godot/godot \
 && rm /tmp/godot.zip

COPY game /app
# Einmal importieren, damit der Server beim Start sofort bereit ist.
RUN /opt/godot/godot --headless --path /app --import >/dev/null 2>&1 || true

# Die Website (Browser-Version des Spiels) liefert derselbe Server aus - so passen Spiel und
# Server immer zusammen (gleiches Update). Grosse Dateien vorab komprimiert (schneller Download).
COPY site /srv/site
RUN gzip -k -9 /srv/site/index.wasm /srv/site/index.pck /srv/site/index.js /srv/site/index.html

COPY server/nginx.conf.template /etc/nginx/dignitas.conf.template
COPY server/start.sh /start.sh
RUN chmod +x /start.sh

CMD ["/start.sh"]
