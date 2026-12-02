# Deployment: Matchmaking-Server + Browser-Client

Diese Anleitung ist für dich zum Ausführen auf deinem eigenen VPS (z.B. Hetzner) - ich habe
keinen Zugriff auf deine Server-Infrastruktur.

## Was läuft wo

- **Ein** dauerhaft laufender Godot-Prozess: der Matchmaking-Server (`scenes/server/MatchmakingServer.tscn`).
  Er hat zwei Listener: einen WebSocket-Port für Spieler-Clients (Standard 7778) und einen
  rohen TCP-Port ausschließlich für den internen "match_alive"-Rückkanal (Standard 7777, nie
  von außen erreichbar).
- Er startet automatisch weitere, kurzlebige Prozesse pro Match (`scenes/server/DedicatedMatchServer.tscn`)
  auf Ports 8100–8199 und beendet sie wieder, wenn das Match vorbei ist. Diese sprechen ebenfalls
  WebSocket (kein ENet mehr), damit Browser-Clients sich direkt verbinden können.
- **nginx** davor: terminiert TLS (Let's Encrypt) und reicht sowohl den statischen HTML5-Client
  als auch die WebSocket-Verbindungen (als `wss://`) durch. Das ist zwingend nötig, weil Browser
  von einer HTTPS-Seite aus keine unverschlüsselten `ws://`-Verbindungen erlauben.
- Nach außen (Internet) müssen nur noch **80 und 443** offen sein - 7777, 7778 und 8100–8199
  bleiben rein intern (localhost zwischen Godot-Prozessen und nginx).

## Voraussetzungen auf dem VPS

1. Godot 4.7.1 Linux-Binary (Konsolen-Export, kein Editor nötig) unter `/opt/dignitas/dignitas_server.x86_64`.
   Am einfachsten: das offizielle `Godot_v4.7.1-stable_linux.x86_64` von godotengine.org herunterladen
   und umbenennen - ein eigener Export ist für die Server-Prozesse **nicht nötig**, das Projekt
   lässt sich direkt mit der Engine ausführen (genau wie lokal beim Testen).
2. Das komplette Projektverzeichnis nach `/opt/dignitas` kopieren (z.B. per `rsync`/`scp`).
3. nginx + certbot installieren (`apt install nginx certbot python3-certbot-nginx`).
4. Eine Domain (oder Subdomain), die per DNS-A-Record auf die VPS-IP zeigt - für das
   Let's-Encrypt-Zertifikat zwingend nötig.
5. Firewall: nur **TCP 80 und 443** von außen freigeben (`ufw allow 80/tcp`, `ufw allow 443/tcp`).
   7777/7778/8100-8199 NICHT nach außen öffnen - die laufen nur noch über nginx auf localhost.

## systemd-Unit

Datei `/etc/systemd/system/dignitas-matchmaking.service`:

```ini
[Unit]
Description=Dignitas Matchmaking Server
After=network.target

[Service]
ExecStart=/opt/dignitas/dignitas_server.x86_64 --headless --path /opt/dignitas scenes/server/MatchmakingServer.tscn -- --port=7777 --ws-port=7778 --public-host=DEINE_DOMAIN
Restart=on-failure
RestartSec=3
User=dignitas
WorkingDirectory=/opt/dignitas

[Install]
WantedBy=multi-user.target
```

**Wichtig:** `--public-host=DEINE_DOMAIN` durch die tatsächliche Domain ersetzen (z.B.
`dignitas.example.com`, ohne `https://` oder Port) - das ist die Adresse, die Clients zum
Verbinden mit dem zugewiesenen Match-Server über den nginx-Proxy zurückbekommen.

Einrichten:

```bash
sudo useradd -r -s /bin/false dignitas   # falls noch kein eigener Nutzer existiert
sudo systemctl daemon-reload
sudo systemctl enable --now dignitas-matchmaking
sudo systemctl status dignitas-matchmaking
journalctl -u dignitas-matchmaking -f    # Live-Logs (Pairing/Spawn/Reap-Ereignisse)
```

## nginx-Konfiguration

Datei `/etc/nginx/sites-available/dignitas` (Symlink nach `sites-enabled`):

```nginx
server {
    listen 80;
    server_name DEINE_DOMAIN;
    location /.well-known/acme-challenge/ { root /var/www/certbot; }
    location / { return 301 https://$host$request_uri; }
}

server {
    listen 443 ssl http2;
    server_name DEINE_DOMAIN;

    ssl_certificate     /etc/letsencrypt/live/DEINE_DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/DEINE_DOMAIN/privkey.pem;

    # Statischer HTML5-Client (Godot-Web-Export, siehe unten)
    root /opt/dignitas/web-client;
    index index.html;
    location / {
        try_files $uri $uri/ =404;
    }

    # Matchmaking: wss://DEINE_DOMAIN/ws/matchmaking
    location /ws/matchmaking {
        proxy_pass http://127.0.0.1:7778;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 3600s;
    }

    # Match-Server: wss://DEINE_DOMAIN/match/<port>/ - Port kommt aus der URL, die der
    # Matchmaking-Server dem Client mitgibt (net_config.gd's match_server_url()).
    location ~ ^/match/(\d+)/ {
        proxy_pass http://127.0.0.1:$1/;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 3600s;
    }
}
```

Zertifikat holen (einmalig, danach erneuert certbot automatisch per Timer):

```bash
sudo certbot --nginx -d DEINE_DOMAIN
```

## Client-Konfiguration vor dem Export

`scripts/net/net_config.gd` steuert, wohin sich der Client verbindet - vor einem
Produktions-Export anpassen:

```gdscript
const USE_TLS_PROXY: bool = true          # false = nur fuer lokale Tests
const PUBLIC_HOST: String = "DEINE_DOMAIN"  # ohne https://, ohne Port
```

## Web-Export bauen

1. In Godot: Editor → Verwalten der Export-Vorlagen → Vorlagen für 4.7.1 installieren
   (einmalig, falls noch nicht geschehen).
2. `net_config.gd` wie oben auf `USE_TLS_PROXY = true` und die echte Domain umstellen.
3. Projekt → Exportieren… → Preset "Web" (bereits als `export_presets.cfg` im Projekt
   angelegt) → Exportieren als Release, Zielordner z.B. `build/web/`.
4. Den kompletten Inhalt von `build/web/` (inkl. `index.html`, `.wasm`, `.pck`) nach
   `/opt/dignitas/web-client/` auf dem VPS kopieren.

Lokal testen (ohne VPS, `USE_TLS_PROXY = false`, `PUBLIC_HOST = "127.0.0.1"`): Export nach
`build/web/`, dort einen simplen Webserver starten (z.B. `python -m http.server 8000`) und
`http://localhost:8000` öffnen - `http://` erlaubt unverschlüsseltes `ws://`, dafür ist kein
TLS nötig. Matchmaking- und Match-Server dafür lokal mit der normalen Godot-Engine starten
(`Godot_v4.7.1-stable_win64.exe --path . scenes/server/MatchmakingServer.tscn`).

## Bekannte Grenzen (siehe auch Plan)

- Kein Wiederverbinden bei Verbindungsabbruch mitten im Match.
- WebSocket läuft intern über TCP - anders als ENet/UDP gibt es kein echtes "unreliable"
  (Paketverlust blockiert kurz nachfolgende Nachrichten, statt sie einfach zu verwerfen).
  Bei normaler Verbindungsqualität nicht spürbar; falls sich das in der Praxis als Ruckeln
  zeigt, wäre WebRTC-Datenkanäle die Nachrüst-Option (deutlich mehr Infrastruktur: Signaling-
  Server, meist ein TURN-Server).
- Ein VPS = eine Obergrenze für gleichzeitige Matches (grobe Schätzung 10-20, real erst auf
  dem echten Server zu prüfen).
