# ROADMAP: alfabeto.digital

## Semillas

- [x] NixOS + patrón dendrítico (import-tree)
- [x] Base de conocimiento
- [x] Cifrado en reposo (LUKS) + gestión de secretos (sops-nix/age)

## Servicios

### Comunicaciones

- [x] Stalwart: email (SMTP/IMAP)
- [x] Dendrite: mensajería Matrix
- [x] ntfy: notificaciones push

#### Enrutamiento

- [x] Caddy: reverse proxy con HTTPS automático
- [x] WireGuard + HAProxy: túnel cifrado (entre el `computador` local y el `computador` desechable)
- [ ] Investigación: WireGuard dentro del túnel ZeroTrust: cloudflared opera sobre TCP/HTTP; WireGuard necesita UDP. Requiere envolver UDP en TCP (udp2raw, wstunnel u otro adaptador) o usar Cloudflare WARP Gateway (capa de pago) que soporta UDP nativamente
- [x] AdGuard Home: DNS con bloqueo de rastreadores
- [x] Authelia: SSO + 2FA (TOTP)

### Observabilidad

- [x] Prometheus: métricas (node, systemd, postgres, caddy, authelia)
- [x] Loki + Alloy: agregación de logs desde journald
- [x] Grafana: dashboards de métricas y logs
- [x] Alertmanager: alertas → ntfy + adaptador para notificaciones legibles
- [x] Homepage: portal de servicios
- [x] Cockpit: gestión web del `computador` local

### Procesamiento
#### Gestión local de Inteligencia Artificial
- [ ] Ollama + Open WebUI: LLM chat local
- [ ] Hermes: agentes de IA
- [ ] Paperclip: coordinación de agentes

#### Colaboración
- [x] NextCloud: plataforma colaborativa
- [x] EuroOffice: colección ofimática
- [ ] FrankMD: wiki, editor de markdown
- [ ] OpenProject: estión de proyectos

#### Participación (Red Federada)
- [ ] Mastodon: microblogging federado
- [ ] Pixelfed: fotos federadas
- [ ] PeerTube: video federado
- [ ] Lemmy: Foros federado
- [ ] Mobilizon: eventos y grupos federados
- [ ] Bookwyrm: lectura social federada
- [ ] Castopod: podcast federado

### Descubribilidad

- [x] Hugo: sitio principal (`alfabeto.digital`)
- [x] Hugo: base de conocimientos (`info.alfabeto.digital`)
- [ ] SearXNG: motor de búsqueda
- [x] LibreTranslate: Traducción entre idiomas
- [ ] Karakeep: gestor de marcadores y conocimiento
- [ ] Sonarr: automatización de series de TV
- [ ] Radarr: automatización de películas
- [ ] Lidarr: automatización de música
- [ ] Readarr: atomatización de libros y audiolibros
- [ ] Prowlarr: gestor de indexadores
- [ ] Bazarr: automatización de subtítulos
- [ ] qBittorrent: cliente de torrents
- [ ] SABnzbd: cliente de Usenet

### Reproducibilidad

- [x] Podman: contenedores docker.
- [x] Forgejo: repositorio git
- [ ] Woodpecker CI: CI/CD para el flake NixOS integrado con Forgejo
- [ ] Restic: backups automatizados
- [ ] n8n: automatización de flujos de trabajo
- [x] Terminal: configuraciones, bash, aliases

### Navegación
- [ ] Immich: fotos y videos
- [ ] Jellyfin: consulta de video
- [ ] Navidrome: consulta de música
- [ ] Audiobookshelf: consulta de audiolibros y podcasts
- [ ] Calibre: consulta de libros
---
- [x] Postgresql: bases de datos
- [x] Syncthing: sincronización de archivos
- [ ] Pairdrop: transferencia de archivos efímera
- [x] Vaultwarden: gestión de contraseñas
- [ ] Archivebox: archivado web
- [ ] Paperless-ngx: gestión documental
- [ ] Firefly III: finanzas personales