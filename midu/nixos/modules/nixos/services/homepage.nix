{ inputs, ... }: {
  # Homepage (gethomepage) en inicio.<domain>, tras Authelia. Conserva TODOS los widgets/integraciones.
  # Se le aplica el look del sitio main con customCSS (vidrio, paleta gruvbox, fuentes, fondo) y la
  # animación ambiental (Game of Life) con customJS, que inyecta un <canvas> detrás del contenido.
  # Las fuentes y la textura se sirven mismo-origen por Caddy (/fonts/*, /images/*; ver caddy inicio).
  flake.nixosModules.homepage = { config, lib, pkgs, cfg, ... }:
  let
    d = cfg.domain;
    mon = port: "http://localhost:${toString port}";
    # Descarga TODOS los calendarios del usuario de Nextcloud (los enumera por PROPFIND) y los combina
    # en un único .ics. Usa el Basic auth incrustado en la URL del secreto (urllib no lo manda solo, así
    # que construimos la cabecera). Al enumerar, cualquier calendario nuevo (cumpleaños, holidays, etc.)
    # se incluye automáticamente. Recibe: <ruta_del_secreto> <archivo_de_salida>.
    mergeIcal = pkgs.writers.writePython3Bin "homepage-ical-merge"
      { libraries = [ pkgs.python3Packages.icalendar ];
        flakeIgnore = [ "E501" "E302" "E303" "E305" "E306" "W291" "W293" "W391" ]; } ''
      import base64
      import os
      import sys
      import urllib.parse
      import urllib.request
      import xml.etree.ElementTree as ET
      from datetime import date
      from icalendar import Calendar, Event

      secret_file = sys.argv[1]
      out_dir = sys.argv[2]
      max_cals = int(sys.argv[3]) if len(sys.argv) > 3 else 12

      raw = open(secret_file, encoding="utf-8").read().strip()
      parts = urllib.parse.urlsplit(raw)
      user = urllib.parse.unquote(parts.username or "")
      password = urllib.parse.unquote(parts.password or "")
      auth = base64.b64encode(f"{user}:{password}".encode()).decode()
      netloc = parts.hostname + (f":{parts.port}" if parts.port else "")

      # Raíz de calendarios: .../calendars/<user>/ (a partir de la URL dada, sea de un calendario o ya la raíz).
      path = parts.path
      idx = path.find("/calendars/")
      if idx != -1:
          user_seg = path[idx + len("/calendars/"):].split("/", 1)[0]
          home_path = path[:idx] + "/calendars/" + user_seg + "/"
      else:
          home_path = path
      home = urllib.parse.urlunsplit((parts.scheme, netloc, home_path, "", ""))

      def dav(url, method="GET", body=None, extra=None):
          headers = {"Authorization": "Basic " + auth}
          if extra:
              headers.update(extra)
          req = urllib.request.Request(url, data=body, method=method, headers=headers)
          return urllib.request.urlopen(req, timeout=30).read()

      PROPFIND = (b'<?xml version="1.0" encoding="utf-8"?>'
                  b'<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>')
      listing = dav(home, "PROPFIND", PROPFIND, {"Depth": "1", "Content-Type": "application/xml"})
      tree = ET.fromstring(listing)

      CAL = "{urn:ietf:params:xml:ns:caldav}calendar"
      SUB = "{http://calendarserver.org/ns/}subscribed"
      calendars = []
      for resp in tree.iter("{DAV:}response"):
          rtype = resp.find(".//{DAV:}resourcetype")
          if rtype is None or not any(c.tag in (CAL, SUB) for c in rtype):
              continue
          href_el = resp.find("{DAV:}href")
          name_el = resp.find(".//{DAV:}displayname")
          if href_el is None or not href_el.text:
              continue
          name = (name_el.text or "").strip() if name_el is not None else ""
          calendars.append((href_el.text, name))

      # Orden estable por href: cada calendario cae siempre en el mismo "slot" (y por tanto color).
      calendars.sort(key=lambda c: c[0])

      def new_cal():
          c = Calendar()
          c.add("prodid", "-//alfabeto.digital//homepage-ical//ES")
          c.add("version", "2.0")
          return c

      # Evento centinela invisible: un calendario sin ningún VEVENT hace que el widget de Homepage
      # renderice un "API Error" por cada slot vacío (confirmado: 6 slots menos 3 calendarios daban 3
      # errores). Metemos un evento de día completo en 1970 (fuera de la vista mensual y de la agenda de
      # próximos días, así que no se ve) para que todo calendario servido tenga al menos un componente.
      def add_sentinel(cal, i):
          ev = Event()
          ev.add("uid", f"sentinel-{i}@alfabeto.digital")
          ev.add("dtstart", date(1970, 1, 1))
          ev.add("dtend", date(1970, 1, 2))
          ev.add("summary", "")
          cal.add_component(ev)

      def write_cal(path, cal):
          tmp = path + ".tmp"
          with open(tmp, "wb") as fh:
              fh.write(cal.to_ical())
          os.replace(tmp, path)
          os.chmod(path, 0o644)

      # Un .ics por calendario (calendar-0.ics ..). Los slots sin calendario se llenan vacíos para que
      # el widget no dé error. Cada slot tiene un color fijo en el config de Homepage.
      for i in range(max_cals):
          path = os.path.join(out_dir, f"calendar-{i}.ics")
          if i >= len(calendars):
              cal = new_cal()
              add_sentinel(cal, i)
              write_cal(path, cal)
              continue
          href, name = calendars[i]
          first = name.split()[0] if name else ""
          url = urllib.parse.urljoin(home, href).rstrip("/") + "/?export"
          try:
              src = Calendar.from_ical(dav(url))
          except Exception as exc:
              sys.stderr.write(f"omitido {href}: {exc}\n")
              cal = new_cal()
              add_sentinel(cal, i)
              write_cal(path, cal)
              continue
          cal = new_cal()
          seen_tz = set()
          n_events = 0
          for comp in src.subcomponents:
              if comp.name == "VTIMEZONE":
                  tzid = str(comp.get("TZID"))
                  if tzid in seen_tz:
                      continue
                  seen_tz.add(tzid)
              elif comp.name == "VEVENT":
                  n_events += 1
                  if first:
                      summary = str(comp.get("SUMMARY", ""))
                      if not summary.startswith(first + ":"):
                          comp["SUMMARY"] = first + ": " + summary
              cal.add_component(comp)
          # Un calendario real sin eventos también dispara el "API Error"; le ponemos el centinela.
          if n_events == 0:
              add_sentinel(cal, i)
          write_cal(path, cal)
    '';
    # Pronóstico de 8 días (Open-Meteo, datos abiertos, sin API key). Reduce los arrays paralelos a una
    # lista de objetos {name,label} ya formateados, que el widget customapi (dynamic-list) muestra tal cual.
    # Recibe: <lat> <long> <tz> <archivo_de_salida>.
    forecastJson = pkgs.writers.writePython3Bin "homepage-forecast"
      { flakeIgnore = [ "E501" "E302" "E303" "E305" "E306" "W291" "W293" "W391" ]; } ''
      import json
      import os
      import sys
      import urllib.parse
      import urllib.request
      from datetime import date

      lat, lon, tz, out_file = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
      query = urllib.parse.urlencode({
          "latitude": lat, "longitude": lon, "timezone": tz,
          "daily": "weathercode,temperature_2m_max,temperature_2m_min",
          "forecast_days": "8",
      })
      url = "https://api.open-meteo.com/v1/forecast?" + query
      data = json.loads(urllib.request.urlopen(url, timeout=30).read())
      daily = data["daily"]

      DIAS = ["lun", "mar", "mié", "jue", "vie", "sáb", "dom"]
      WMO = {
          0: "Despejado", 1: "Casi despejado", 2: "Parcial", 3: "Nublado",
          45: "Niebla", 48: "Niebla", 51: "Llovizna", 53: "Llovizna", 55: "Llovizna",
          56: "Llovizna helada", 57: "Llovizna helada", 61: "Lluvia", 63: "Lluvia",
          65: "Lluvia fuerte", 66: "Lluvia helada", 67: "Lluvia helada", 71: "Nieve",
          73: "Nieve", 75: "Nieve fuerte", 77: "Granizo", 80: "Chubascos", 81: "Chubascos",
          82: "Chubascos fuertes", 85: "Chubascos de nieve", 86: "Chubascos de nieve",
          95: "Tormenta", 96: "Tormenta", 99: "Tormenta",
      }
      items = []
      for i, t in enumerate(daily["time"]):
          d = date.fromisoformat(t)
          name = f"{DIAS[d.weekday()]} {d.day}"
          tmax = round(daily["temperature_2m_max"][i])
          tmin = round(daily["temperature_2m_min"][i])
          cond = WMO.get(daily["weathercode"][i], "")
          items.append({"name": name, "label": f"{tmax}° / {tmin}°  {cond}"})

      tmp = out_file + ".tmp"
      with open(tmp, "w", encoding="utf-8") as fh:
          json.dump(items, fh, ensure_ascii=False)
      os.replace(tmp, out_file)
      os.chmod(out_file, 0o644)
    '';
    # Colores (paleta de H / gruvbox mapeada a nombres de gethomepage), uno por calendario descubierto.
    calColors = [ "orange" "yellow" "teal" "blue" "green" "rose" ];
    # Una integración ical por slot (calendar-<i>.ics) con su color. El servicio de descarga llena los
    # slots con los calendarios descubiertos (auto); los slots vacíos no muestran nada.
    calIntegrations = lib.genList (i: {
      type  = "ical";
      name  = "cal${toString i}";
      url   = "http://127.0.0.1:${toString cfg.ical_proxy_port}/calendar-${toString i}.ics";
      color = builtins.elemAt calColors i;
    }) (builtins.length calColors);
  in {
    # Secretos de los widgets. Se declaran aquí los nuevos; grafana_admin_password y
    # nextcloud_admin_password ya los declaran sus módulos. sops.templates arma un archivo .env
    # (HOMEPAGE_VAR_*) que systemd lee como root por environmentFiles; Homepage sustituye
    # {{HOMEPAGE_VAR_X}} en el config de cada widget. AdGuard no lleva credencial (corre sin login
    # en loopback, protegido por Authelia en su vhost).
    sops.secrets.forgejo_homepage_token = { };
    # URL iCal con credenciales del calendario de Nextcloud. El widget calendar NO sabe autenticarse
    # (su cliente ignora las credenciales en la URL), así que esta URL la usa el servicio de descarga
    # de abajo (curl, que sí autentica) y el widget lee la copia local sin credenciales.
    sops.secrets.nextcloud_ical_url = { };

    sops.templates."homepage.env".content = ''
      HOMEPAGE_VAR_GRAFANA_PASSWORD=${config.sops.placeholder.grafana_admin_password}
      HOMEPAGE_VAR_FORGEJO_TOKEN=${config.sops.placeholder.forgejo_homepage_token}
      HOMEPAGE_VAR_NEXTCLOUD_TOKEN=${config.sops.placeholder.nextcloud_serverinfo_token}
    '';

    # Descarga del calendario a una copia local (curl sí manda el Basic auth incrustado en la URL) y la
    # sirve sin autenticación solo en 127.0.0.1, para que el widget la lea. Las credenciales quedan en
    # sops y nunca pasan por el config del widget. Se refresca cada 15 min.
    systemd.tmpfiles.rules = [ "d /var/lib/homepage-ical 0755 root root - -" ];

    systemd.services.homepage-ical-fetch = {
      description = "Descargar calendarios y pronóstico para Homepage";
      wantedBy = [ "multi-user.target" ];
      after    = [ "network-online.target" ];
      wants    = [ "network-online.target" ];
      serviceConfig.Type = "oneshot";
      # Combina todos los calendarios del usuario y genera el pronóstico, en /var/lib/homepage-ical/.
      # Cada uno escribe de forma atómica y conserva la copia anterior si falla (red, etc.).
      script = ''
        ${mergeIcal}/bin/homepage-ical-merge ${config.sops.secrets.nextcloud_ical_url.path} /var/lib/homepage-ical ${toString (builtins.length calColors)} || echo "merge de calendarios falló" >&2
        ${forecastJson}/bin/homepage-forecast ${toString cfg.latitude} ${toString cfg.longitude} ${cfg.timezone} /var/lib/homepage-ical/forecast.json || echo "pronóstico falló" >&2
      '';
    };
    systemd.timers.homepage-ical-fetch = {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = "1min"; OnUnitActiveSec = "15min"; Persistent = true; };
    };
    systemd.services.homepage-ical-serve = {
      description = "Servir el calendario iCal cacheado en 127.0.0.1 para Homepage";
      wantedBy = [ "multi-user.target" ];
      after    = [ "homepage-ical-fetch.service" ];
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 -m http.server ${toString cfg.ical_proxy_port} --bind 127.0.0.1 --directory /var/lib/homepage-ical";
        Restart   = "always";
        DynamicUser = true;
      };
    };
    # Homepage cachea las variables de entorno al arrancar: si el env/secreto cambia hay que
    # reiniciar el proceso para que las relea. sops-nix lo reinicia cuando la plantilla cambia.
    sops.templates."homepage.env".restartUnits = [ "homepage-dashboard.service" ];

    services.homepage-dashboard = {
      enable          = true;
      listenPort      = cfg.homepage_port;
      allowedHosts    = "inicio.${d}";
      environmentFiles = [ config.sops.templates."homepage.env".path ];

      settings = {
        title       = "alfabeto.digital";
        headerStyle = "clean";
        cardBlur    = "sm";
        color       = "stone";
        # Tres columnas en escritorio para todas las capas (en móvil gethomepage colapsa a una).
        layout = {
          "Comunicaciones"   = { style = "row"; columns = 3; };
          "Enrutamiento"     = { style = "row"; columns = 3; };
          "Observabilidad"   = { style = "row"; columns = 3; };
          "Agenda"           = { style = "row"; columns = 2; };   # calendario (ancho) + próximos eventos
          "Colaboración"     = { style = "row"; columns = 3; };
          "Descubribilidad"  = { style = "row"; columns = 3; };
          "Reproducibilidad" = { style = "row"; columns = 3; };
          "Navegación"       = { style = "row"; columns = 3; };
        };
      };

      # Widgets de cabecera: saludo, reloj (datetime), clima (openmeteo = Open-Meteo, datos abiertos,
      # sin API key), recursos y búsqueda. Las coordenadas del clima vienen de config.nix.
      widgets = [
        { greeting = { text_size = "4xl"; text = "alfabeto.digital"; }; }
        { datetime = { text_size = "xl"; locale = "es"; format = { dateStyle = "long"; timeStyle = "short"; hour12 = false; }; }; }
        { openmeteo = { label = "Clima"; latitude = cfg.latitude; longitude = cfg.longitude; timezone = cfg.timezone; units = "metric"; cache = 15; }; }
        { resources = { cpu = true; memory = true; disk = "/"; }; }
        { search = { provider = "duckduckgo"; target = "_blank"; }; }
      ];

      # Grupos = capas de la memoria (ver base_de_conocimientos/midu/servicios.md).
      services = [
        { "Comunicaciones" = [
            { "Correo" = { href = "https://mail.${d}";   icon = "stalwart"; siteMonitor = mon cfg.stalwart_port; description = "correo (Stalwart)"; }; }
            { "Matrix" = { href = "https://matrix.${d}"; icon = "matrix";   siteMonitor = mon cfg.dendrite_port; description = "mensajería federada (Dendrite)"; }; }
            { "ntfy"   = { href = "https://ntfy.${d}";   icon = "ntfy";     siteMonitor = mon cfg.ntfy_port;     description = "notificaciones push"; }; }
          ]; }
        { "Enrutamiento" = [
            { "Authelia" = { href = "https://auth.${d}";    icon = "authelia";     siteMonitor = mon cfg.authelia_port; description = "inicio de sesión único + 2FA"; }; }
            { "AdGuard"  = { href = "https://adguard.${d}"; icon = "adguard-home"; siteMonitor = mon cfg.adguard_port;  description = "DNS local + bloqueo";
                widget = {
                  type   = "adguard";
                  url    = "http://localhost:${toString cfg.adguard_port}";
                  fields = [ "queries" "blocked" "latency" ];
                };
              }; }
            # WireGuard es UDP (sin UI web). El icono enlaza a la doc; el estado se ve en el widget
            # (prometheusmetric sobre el exporter de wg0) y el LED usa el exporter como siteMonitor.
            { "WireGuard" = {
                href        = "https://info.${d}";
                icon        = "wireguard";
                description = "túnel cifrado (relay + VPN)";
                # WireGuard es UDP (sin HTTP), pero su exporter sí responde por HTTP: lo usamos como
                # siteMonitor para encender el LED cuando el túnel está instrumentado y arriba.
                siteMonitor = "http://localhost:${toString cfg.wireguard_exporter_port}/metrics";
                widget = {
                  type    = "prometheusmetric";
                  url     = "http://localhost:${toString cfg.prometheus_port}";
                  metrics = [
                    { label = "Enviado";       query = "sum(wireguard_sent_bytes_total)";             format = { type = "bytes"; }; }
                    { label = "Recibido";      query = "sum(wireguard_received_bytes_total)";         format = { type = "bytes"; }; }
                    { label = "Último saludo"; query = "min(wireguard_latest_handshake_delay_seconds)"; format = { type = "number"; suffix = "s"; }; }
                  ];
                };
              }; }
          ]; }
        { "Observabilidad" = [
            { "Grafana"      = { href = "https://grafana.${d}";    icon = "grafana";      siteMonitor = mon cfg.grafana_port;      description = "métricas y logs";
                widget = {
                  type     = "grafana";
                  url      = "http://localhost:${toString cfg.grafana_port}";
                  username = "admin";
                  password = "{{HOMEPAGE_VAR_GRAFANA_PASSWORD}}";
                  version  = 2;   # Grafana > 10.4: usa la API de alertas nueva (la vieja daba 404)
                  fields   = [ "dashboards" "datasources" ];
                };
              }; }
            { "Prometheus"   = { href = "https://prometheus.${d}"; icon = "prometheus";   siteMonitor = mon cfg.prometheus_port;   description = "recolección de métricas";
                widget = {
                  type   = "prometheus";
                  url    = "http://localhost:${toString cfg.prometheus_port}";
                  fields = [ "targets_up" "targets_down" "targets_total" ];
                };
              }; }
            { "Alertmanager" = { href = "https://alerts.${d}";     icon = "alertmanager"; siteMonitor = mon cfg.alertmanager_port; description = "alertas a ntfy"; }; }
            { "Cockpit"      = { href = "https://cockpit.${d}";    icon = "cockpit";      siteMonitor = mon cfg.cockpit_port;      description = "gestión del sistema"; }; }
          ]; }
        { "Colaboración" = [
            { "Nextcloud" = { href = "https://cloud.${d}"; icon = "nextcloud"; siteMonitor = "http://localhost:${toString cfg.nextcloud_port}/status.php"; description = "archivos, documentos, calendario";
                # El widget nativo de Nextcloud en homepage 1.12.3 no soporta el NC-Token y el basic-auth
                # admin da 401; usamos customapi contra el endpoint serverinfo con el NC-Token por
                # cabecera (confirmado 200) y mapeamos los campos del JSON.
                widget = {
                  type    = "customapi";
                  # skipUpdate/skipApps evitan los chequeos lentos de serverinfo (la respuesta tardaba
                  # ~2s y mientras tanto el widget mostraba el error que luego desaparecía).
                  url     = "https://cloud.${d}/ocs/v2.php/apps/serverinfo/api/v1/info?format=json&skipUpdate=true&skipApps=true";
                  headers = { "NC-Token" = "{{HOMEPAGE_VAR_NEXTCLOUD_TOKEN}}"; };
                  mappings = [
                    { label = "Espacio libre"; format = "bytes";  field = { ocs = { data = { nextcloud = { system  = "freespace"; }; }; }; }; }
                    { label = "Archivos";      format = "number"; field = { ocs = { data = { nextcloud = { storage = "num_files"; }; }; }; }; }
                    { label = "Usuarios";      format = "number"; field = { ocs = { data = { nextcloud = { storage = "num_users"; }; }; }; }; }
                  ];
                };
              }; }
          ]; }
        { "Agenda" = [
            # Calendario y próximos eventos desde Nextcloud (feed iCal secreto, en sops). El widget
            # calendar no autentica: usa la URL iCal secreta. `id` deja estas tarjetas siempre visibles
            # (ver customCSS). El icono enlaza a la app Calendario de Nextcloud.
            { "Calendario" = {
                id          = "cal-mes";
                href        = "https://cloud.${d}/apps/calendar";
                icon        = "mdi-calendar-month";
                description = "este mes";
                widget = {
                  type           = "calendar";
                  view           = "monthly";
                  maxEvents      = 10;
                  firstDayInWeek = "monday";
                  timezone       = cfg.timezone;
                  integrations   = calIntegrations;
                };
              }; }
            { "Próximos eventos" = {
                id          = "cal-agenda";
                href        = "https://cloud.${d}/apps/calendar/listMonth/now";
                icon        = "mdi-calendar-clock";
                description = "agenda";
                widget = {
                  type         = "calendar";
                  view         = "agenda";
                  maxEvents    = 8;
                  previousDays = 0;
                  timezone     = cfg.timezone;
                  integrations = calIntegrations;
                };
              }; }
            # Pronóstico de 8 días (customapi en modo dynamic-list) leyendo el forecast.json local.
            { "Pronóstico" = {
                id          = "clima-8d";
                href        = "https://open-meteo.com/";
                icon        = "mdi-weather-partly-cloudy";
                description = "8 días";
                widget = {
                  type     = "customapi";
                  url      = "http://127.0.0.1:${toString cfg.ical_proxy_port}/forecast.json";
                  display  = "dynamic-list";
                  mappings = { name = "name"; label = "label"; limit = 8; };
                };
              }; }
          ]; }
        { "Descubribilidad" = [
            { "Sitio principal"       = { href = "https://${d}";      icon = "mdi-web";               siteMonitor = "https://${d}";      description = "la cara pública de alfabeto.digital"; }; }
            { "Base de conocimientos" = { href = "https://info.${d}"; icon = "mdi-book-open-variant"; siteMonitor = "https://info.${d}"; description = "la documentación navegable (Hugo)"; }; }
          ]; }
        { "Reproducibilidad" = [
            { "Forgejo" = { href = "https://git.${d}"; icon = "forgejo"; siteMonitor = mon cfg.forgejo_http_port; description = "repositorios git";
                widget = {
                  type   = "gitea";   # Forgejo es compatible con el widget de Gitea
                  url    = "http://localhost:${toString cfg.forgejo_http_port}";
                  key    = "{{HOMEPAGE_VAR_FORGEJO_TOKEN}}";
                  fields = [ "repositories" "issues" "pulls" ];
                };
              }; }
          ]; }
        { "Navegación" = [
            { "Vaultwarden"     = { href = "https://warden.${d}"; icon = "vaultwarden"; siteMonitor = mon cfg.vaultwarden_port; description = "gestor de contraseñas"; }; }
            # El widget `syncthing` no existe en homepage-dashboard 1.12.3 (el que trae nixpkgs 26.05);
            # se añadió después. Queda como tarjeta de enlace + LED hasta que se actualice el paquete.
            { "Syncthing"       = { href = "https://sync.${d}";   icon = "syncthing";   siteMonitor = mon cfg.syncthing_port;   description = "sincronización (por el túnel)"; }; }
            { "Syncthing local" = { href = "https://localhost:8384/"; icon = "syncthing"; description = "Syncthing en este dispositivo"; }; }
          ]; }
      ];

      # Look del sitio main: paleta gruvbox, vidrio y fuentes. Fuentes y textura, mismo-origen (Caddy).
      # Clases estables de gethomepage (comprobadas contra el código fuente):
      #   .services-group / .services-list  -> contenedores del grupo (sin caja propia)
      #   li.service > div.service-card     -> la tarjeta
      #   .service-icon / .service-title-text -> icono y bloque de texto
      #   .service-tags (absolute top/right) -> contenedor de los badges de estado
      #   .site-monitor-status > div         -> badge del siteMonitor (color text-emerald/rose segun estado)
      customCSS = ''
        @font-face { font-family:"ShureTechMono Nerd Font"; src:url("/fonts/ShareTechMono/ShureTechMonoNerdFont-Regular.ttf") format("truetype"); font-display:swap; }
        @font-face { font-family:"GohuFont 14 Nerd Font"; src:url("/fonts/Gohu/GohuFont14NerdFont-Regular.ttf") format("truetype"); font-display:swap; }
        @font-face { font-family:"DepartureMono Nerd Font"; src:url("/fonts/DepartureMono/DepartureMonoNerdFont-Regular.otf") format("opentype"); font-display:swap; }
        @font-face { font-family:"ProFont IIx Nerd Font"; src:url("/fonts/ProFont/ProFontIIxNerdFont-Regular.ttf") format("truetype"); font-display:swap; }
        @font-face { font-family:"DaddyTimeMono Nerd Font"; src:url("/fonts/DaddyTimeMono/DaddyTimeMonoNerdFont-Regular.ttf") format("truetype"); font-display:swap; }

        :root {
          --g-peach:#d65d0e;
          --glass-hi:rgba(255,251,224,0.55); --glass-edge:rgba(255,251,224,0.40); --glass-shadow:rgba(0,0,0,0.20);
          --btn-bg:rgba(249,245,215,0.82);
          --page-grad:linear-gradient(0deg,#f9f5d7,#f9f5d7c5);
          --gfg:#282828; --gmuted:#665c54;
        }
        html.dark {
          --glass-hi:rgba(213,196,161,0.16); --glass-edge:rgba(213,196,161,0.16); --glass-shadow:rgba(0,0,0,0.45);
          --btn-bg:rgba(50,48,47,0.80);
          --page-grad:linear-gradient(0deg,#282828,#282828c5);
          --gfg:#fbf1c7; --gmuted:#bdae93;
        }

        /* Fondo de la página con textura + degradado; la tipografía del main. */
        body {
          background: var(--page-grad), url('/images/bg-texture.jpg') !important;
          background-size: cover !important; background-attachment: fixed !important;
          font-family:"ShureTechMono Nerd Font", ui-monospace, monospace !important;
          color: var(--gfg);
        }

        /* El canvas inyectado por customJS va detrás; el contenido de la app, delante. */
        #life-bg { position: fixed; inset: 0; z-index: 0; pointer-events: none; }
        #life-canvas { display: block; width: 100%; height: 100%; }
        #__next { position: relative; z-index: 1; background: transparent !important; }

        /* Margen interno para que las sombras no se corten, y bordes izquierdo/derecho simétricos.
           #inner_wrapper es overflow-auto: su barra de scroll vertical come espacio solo a la derecha
           y desalinea los bordes; `scrollbar-gutter: stable both-edges` reserva ese hueco en AMBOS
           lados, así el margen derecho iguala al izquierdo. Se incluye la cabecera (#information-widgets)
           para que quede alineada con los grupos. */
        #inner_wrapper { padding-inline: 0.75rem !important; scrollbar-gutter: stable both-edges !important; }
        #information-widgets, #services, #layout-groups, #bookmarks, #tabs {
          margin-left: 1.3rem !important; margin-right: 1.3rem !important;
        }

        /* El fondo del documento (html) al tono base y el pie transparente, para que el final de la
           página se funda con el fondo y con la barra del navegador/Android (sin franja clara/oscura).
           El fondo con textura de body usa attachment:fixed, que en móvil a veces no cubre el borde
           inferior; el color sólido de html rellena esa zona en el tono correcto. */
        html { background-color: #f9f5d7 !important; }
        html.dark { background-color: #282828 !important; }
        #footer { background: transparent !important; }

        /* Título de la página (saludo) = H1 del sitio main: DepartureMono + peach, grande. */
        .information-widget-greeting span {
          font-family:"DepartureMono Nerd Font", ui-monospace, monospace !important;
          color: var(--g-peach) !important;
          font-size: 2.75rem !important; line-height: 1.1 !important;
        }
        /* Títulos de sección (capas) = H2 del sitio main: DaddyTimeMono + teal. */
        .service-group-name {
          font-family:"DaddyTimeMono Nerd Font", ui-monospace, monospace !important;
          color: #66981a !important; letter-spacing: .02em;
        }

        /* Sin cajón de sección ni cajón de tarjeta: los contenedores quedan transparentes. */
        .services-group, .services-list, .service-card {
          background: transparent !important;
          border: none !important;
          box-shadow: none !important;
          backdrop-filter: none !important;
        }
        /* Separador bajo cada sección (se nota sobre todo cuando está colapsada). Va después de la
           regla de arriba para ganarle al `border: none`. */
        .services-group {
          border-bottom: 1px solid var(--glass-edge) !important;
          padding-bottom: 10px !important; margin-bottom: 10px !important;
        }
        /* La tarjeta inseta su contenido 14px por cada lado (padding-left + margin-right), así el título
           (icono + texto) y los widgets que cuelgan debajo comparten EXACTAMENTE la misma caja: mismo
           borde izquierdo y mismo borde derecho, sin depender de márgenes por elemento. El margin-right
           además da aire a la sombra derecha; el LED va anclado a la caja de borde de .service-card. */
        .service-card { padding: 0 0 0 14px !important; overflow: visible !important; margin-right: 14px !important; }

        /* El icono y el texto quedan separados: dos cajas de vidrio con un hueco entre ellas. El icono
           enlaza al servicio; el cuerpo de la tarjeta (el texto) despliega/pliega sus widgets al hacer
           clic (ver customJS). Las dos cajas siempre visibles. */
        .service-title { gap: 8px !important; align-items: stretch !important; }

        /* Vidrio compartido por las dos cajas (como .icon-box del sitio main). */
        .service-icon, .service-title-text {
          border-radius: 12px !important;
          background: var(--btn-bg) !important;
          border: 1px solid var(--glass-edge) !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          backdrop-filter: blur(6px) !important;
          transition: transform .18s ease, box-shadow .12s ease, color .18s ease !important;
        }

        /* Icono en caja cuadrada 1:1, más grande. align-self:center lo mantiene cuadrado aunque la
           tarjeta de texto sea más alta. El insetado de 14px lo da ahora el padding-left de la tarjeta
           (compartido con los widgets), así su sombra izquierda no la corta el borde lateral fijo. */
        .service-icon {
          width: 64px !important; min-width: 64px !important; height: 64px !important;
          aspect-ratio: 1 / 1 !important; align-self: center !important; padding: 10px !important;
        }

        .service-name { color: var(--gfg) !important; }
        .service-description { color: var(--gmuted) !important; }

        /* Pulsación (hover + clic) en iconos, tarjetas y botones: se levanta al pasar el ratón y se
           hunde (sombra interior) al pulsar, como los botones de vidrio del sitio main. button:not(.group)
           excluye el encabezado colapsable de cada capa. */
        @media (hover: hover) {
          .service-icon:hover, .service-title-text:hover, .service-tag:hover, button:not(.group):hover {
            transform: translateY(-2px) !important;
            box-shadow: 6px 6px 10px var(--glass-shadow), -6px -6px 10px var(--glass-hi) !important;
          }
          .service-card:hover .service-name { color: var(--g-peach) !important; }
        }
        .service-icon:active, .service-title-text:active, .service-tag:active, button:not(.group):active {
          transform: translateY(0) !important;
          box-shadow: inset 3px 3px 6px var(--glass-shadow), inset -3px -3px 6px var(--glass-hi) !important;
        }

        /* Estado del servicio: el "27 MS" se convierte en un LED (verde arriba, rojo caído). Su centro
           va en el centro del círculo de la esquina redondeada: a distancia r (12px) de los dos bordes.
           El LED mide 9px, así que su contenedor se ancla a 12 - 9/2 = 7.5px de cada borde. margin:0
           anula el mr-2 del contenedor. */
        .service-tags {
          top: 7.5px !important; right: 7.5px !important; left: auto !important; margin: 0 !important;
          gap: 4px !important; z-index: 20 !important;
        }
        .site-monitor-status, .ping-status, .docker-status {
          background: transparent !important; padding: 0 !important;
          border-radius: 0 !important; overflow: visible !important;
        }
        .site-monitor-status > div, .ping-status > div, .docker-status > div {
          width: 9px !important; height: 9px !important; min-width: 9px !important;
          border-radius: 50% !important;
          background: currentColor !important;          /* toma el color del texto: emerald=verde, rose=rojo */
          box-shadow: 0 0 6px currentColor !important;  /* brillo del LED */
          font-size: 0 !important; line-height: 0 !important;
          text-indent: -9999px !important; overflow: hidden !important;
        }

        /* Desplegar al hacer clic: los widgets (cualquier hijo de la tarjeta que no sea el título ni
           el LED) arrancan plegados y se despliegan cuando customJS añade .expanded a la tarjeta.
           Estilo: fuente de código (ProFont), esquinas como los botones (12px) y, al desplegar,
           separación vertical del icono+tarjeta y un relieve hundido (se conserva el fondo que trae
           gethomepage). */
        .service-card > :not(.service-title):not(.service-tags) {
          max-height: 0 !important; overflow: hidden !important; opacity: 0 !important;
          font-family: "ProFont IIx Nerd Font", ui-monospace, monospace !important;
          border-radius: 12px !important;
          /* Márgenes laterales a 0 para neutralizar cualquier margen (incluso negativo, de Tailwind) del
             contenedor del widget; así queda EXACTAMENTE dentro de la caja de la tarjeta, igual de ancho
             que el título de arriba. El borde izquierdo lo alinea el padding-left de .service-card. */
          margin-left: 0 !important; margin-right: 0 !important; width: auto !important; max-width: 100% !important;
          transition: max-height .25s ease, opacity .2s ease, margin-top .25s ease !important;
        }
        .service-card.expanded > :not(.service-title):not(.service-tags) {
          max-height: 480px !important; opacity: 1 !important;
          margin-top: 12px !important;
          padding: 8px !important;
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi) !important;
        }
        /* Bloques internos del widget: mismas esquinas redondeadas que los botones; conservan su fondo. */
        .service-card.expanded > :not(.service-title):not(.service-tags) [class*="rounded"] {
          border-radius: 10px !important;
        }
        /* Chevron indicador (solo en tarjetas con widget), con su centro en el centro del círculo de la
           esquina inferior derecha: una caja de 12x12 con el glifo centrado, anclada a 6px de cada
           borde (centro de la caja = 6 + 6 = 12px = r). */
        .service-card.has-widget .service-title-text { position: relative; }
        .service-card.has-widget .service-title-text::after {
          content: "\25BE"; position: absolute; right: 6px; bottom: 6px;
          width: 12px; height: 12px; display: grid; place-items: center;
          font-size: 11px; line-height: 1;
          color: var(--g-peach); opacity: .6; transition: transform .2s ease;
        }
        .service-card.expanded.has-widget .service-title-text::after { transform: rotate(180deg); }

        /* El calendario y los próximos eventos son plegables como el pronóstico (chevron + animación de
           abrir/cerrar), pero arrancan ABIERTOS: customJS les añade .expanded una sola vez al cargar, y
           un clic en el cuerpo los cierra y los vuelve a abrir. Les damos más altura máxima que al resto
           porque la vista mensual y la agenda son más altas que un widget de lista. */
        #cal-mes .service-card.expanded > :not(.service-title):not(.service-tags),
        #cal-agenda .service-card.expanded > :not(.service-title):not(.service-tags) {
          max-height: 1000px !important;
        }

        /* Sin efecto de hover en el contenedor de estos dos (se conserva el de :active y el plegado). */
        #cal-mes .service-icon:hover, #cal-mes .service-title-text:hover,
        #cal-agenda .service-icon:hover, #cal-agenda .service-title-text:hover {
          transform: none !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
        }

        /* La fecha de la agenda (span.w-12) en una línea y con ANCHO FIJO, para que el punto de color
           del calendario (el elemento siguiente) empiece siempre en la misma x. */
        #cal-mes span.w-12, #cal-agenda span.w-12 {
          white-space: nowrap !important; width: 3.2rem !important; min-width: 3.2rem !important; flex: none !important;
        }
      '';

      # Animación ambiental: Game of Life en células de color, detrás del contenido (variante de life.js).
      customJS = ''
        (function () {
          if (document.getElementById("life-bg")) return;
          var bg = document.createElement("div"); bg.id = "life-bg";
          var canvas = document.createElement("canvas"); canvas.id = "life-canvas"; canvas.setAttribute("aria-hidden", "true");
          bg.appendChild(canvas);
          document.body.insertBefore(bg, document.body.firstChild);
          var host = bg, ctx = canvas.getContext("2d");
          if (!ctx) return;
          var CELL = 8, STEP_MS = 560, ALPHA = 0.5;
          var PAL = ["#d79921","#66981a","#458588","#cc311d","#cc241d","#b16286","#1a8598","#af3a03","#98971a","#1a984c","#b16276","#926faf","#d65d0e"];
          var dpr = Math.max(1, window.devicePixelRatio || 1);
          var reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          var W=0,H=0,cols=0,rows=0,cw=0,ch=0,g=null,c=null,last=0;
          function ix(x,y){ return ((y+rows)%rows)*cols + ((x+cols)%cols); }
          function seed(){ for(var i=0;i<g.length;i++){ if(Math.random()<0.12){ g[i]=1; c[i]=(Math.random()*PAL.length)|0; } } }
          function resize(){ var w=Math.max(1,host.clientWidth), h=Math.max(1,host.clientHeight);
            canvas.width=Math.round(w*dpr); canvas.height=Math.round(h*dpr); canvas.style.width=w+"px"; canvas.style.height=h+"px";
            ctx.setTransform(dpr,0,0,dpr,0,0); W=w; H=h; cols=Math.max(8,Math.floor(w/CELL)); rows=Math.max(8,Math.floor(h/CELL));
            cw=w/cols; ch=h/rows; g=new Uint8Array(cols*rows); c=new Uint8Array(cols*rows); seed(); }
          function inject(){ var live=0,i; for(i=0;i<g.length;i++) live+=g[i];
            if(live<g.length*0.04){ for(var k=0;k<30;k++){ var x=(Math.random()*cols)|0,y=(Math.random()*rows)|0,cc=(Math.random()*PAL.length)|0;
              g[ix(x,y)]=1; c[ix(x,y)]=cc; g[ix(x+1,y)]=1; c[ix(x+1,y)]=cc; g[ix(x,y+1)]=1; c[ix(x,y+1)]=cc; } } }
          function step(){ var ng=new Uint8Array(g.length), nc=new Uint8Array(g.length);
            for(var y=0;y<rows;y++) for(var x=0;x<cols;x++){ var n=0,cnt={};
              for(var dy=-1;dy<=1;dy++) for(var dx=-1;dx<=1;dx++){ if(dx||dy){ var j=ix(x+dx,y+dy); if(g[j]){ n++; cnt[c[j]]=(cnt[c[j]]||0)+1; } } }
              var i=ix(x,y);
              if(g[i]&&(n===2||n===3)){ ng[i]=1; nc[i]=c[i]; }
              else if(!g[i]&&n===3){ ng[i]=1; var b=0,bv=-1; for(var k in cnt){ if(cnt[k]>bv){bv=cnt[k];b=k;} } nc[i]=b; } }
            g=ng; c=nc; }
          function draw(){ ctx.clearRect(0,0,W,H); ctx.globalAlpha=ALPHA;
            for(var y=0;y<rows;y++) for(var x=0;x<cols;x++){ var i=ix(x,y); if(g[i]){ ctx.fillStyle=PAL[c[i]%PAL.length]; ctx.fillRect(x*cw,y*ch,cw-0.5,ch-0.5); } }
            ctx.globalAlpha=1; }
          function frame(t){ requestAnimationFrame(frame); if(reduce) return; if(t-last>=STEP_MS){ step(); inject(); last=t; draw(); } }
          resize(); draw();
          if(!reduce) requestAnimationFrame(frame);
          if(window.ResizeObserver) new ResizeObserver(function(){ resize(); draw(); }).observe(host);
          else window.addEventListener("resize", function(){ resize(); draw(); });
        })();

        // Click para desplegar los widgets de una tarjeta. El icono conserva su enlace; el cuerpo de
        // la tarjeta togglea el panel. Delegación en captura para preempt al <a> del texto, y
        // MutationObserver porque gethomepage refresca los widgets por su cuenta.
        (function () {
          function tagWidgets() {
            document.querySelectorAll(".service-card").forEach(function (c) {
              var has = Array.prototype.some.call(c.children, function (x) {
                return !x.classList.contains("service-title") && !x.classList.contains("service-tags");
              });
              c.classList.toggle("has-widget", has);
            });
          }
          // El calendario y los próximos eventos arrancan abiertos, pero una sola vez (dataset): así un
          // clic del usuario puede cerrarlos sin que el refresco de widgets los vuelva a abrir solos.
          function openByDefault() {
            document.querySelectorAll("#cal-mes .service-card, #cal-agenda .service-card").forEach(function (c) {
              if (!c.dataset.defaultOpen) {
                c.dataset.defaultOpen = "1";
                c.classList.add("expanded");
              }
            });
          }
          function refresh() { tagWidgets(); openByDefault(); }
          document.addEventListener("click", function (e) {
            var card = e.target.closest && e.target.closest(".service-card");
            if (!card) return;
            if (e.target.closest(".service-icon")) return;        // icono = enlace al servicio
            if (!card.classList.contains("has-widget")) return;    // nada que desplegar
            e.preventDefault();
            card.classList.toggle("expanded");
          }, true);
          refresh();
          if (window.MutationObserver) {
            new MutationObserver(refresh).observe(document.body, { childList: true, subtree: true });
          }
        })();
      '';
    };
  };
}
