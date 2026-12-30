{ inputs, ... }: {
  # Homepage (gethomepage) en home.<domain>, tras Authelia. Conserva TODOS los widgets/integraciones.
  # Se le aplica el look del sitio main con customCSS (vidrio, paleta gruvbox, fuentes, fondo) y la
  # animación ambiental (Game of Life) con customJS, que inyecta un <canvas> detrás del contenido.
  # Las fuentes y la textura se sirven mismo-origen por Caddy (/fonts/*, /images/*; ver caddy inicio).
  flake.nixosModules.homepage = { config, lib, pkgs, cfg, storagePath, ... }:
  let
    d = cfg.domain;
    mon = port: "http://localhost:${toString port}";
    # Descarga TODOS los calendarios del usuario de Nextcloud (los enumera por PROPFIND, así cualquier
    # calendario nuevo entra solo) usando el Basic auth incrustado en la URL del secreto (urllib no lo
    # manda solo, construimos la cabecera). Escribe un .ics por calendario (calendar-<i>.ics) para la
    # vista mensual y un eventos.json (próximos eventos, recurrencias expandidas, con nombre y color por
    # calendario) para la agenda que dibuja el customJS. Recibe: <ruta_del_secreto> <dir_salida> <n_slots>.
    mergeIcal = pkgs.writers.writePython3Bin "homepage-ical-merge"
      { libraries = [ pkgs.python3Packages.icalendar pkgs.python3Packages.recurring-ical-events ];
        flakeIgnore = [ "E501" "E302" "E303" "E305" "E306" "E702" "W291" "W293" "W391" ]; } ''
      import base64
      import json
      import os
      import sys
      import urllib.parse
      import urllib.request
      import xml.etree.ElementTree as ET
      from datetime import date, datetime, timedelta, timezone
      import recurring_ical_events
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

      # Orden estable por href y, encima, el calendario de alfabeto.digital primero (slot 0), para que
      # siempre reciba el color peach; el resto se reparte los colores siguientes en orden estable.
      calendars.sort(key=lambda c: c[0])
      prim = [c for c in calendars if "alfabeto" in (c[1] or "").lower()]
      rest = [c for c in calendars if "alfabeto" not in (c[1] or "").lower()]
      calendars = prim + rest

      # Paleta de la identidad visual (colores de H), un color por slot. El slot 0 (alfabeto.digital)
      # es peach. Se usa como LED de cada evento en la agenda (eventos.json) y nombra el color del
      # calendario en la vista mensual (ver calColors en Nix, mismo orden de tonos).
      PALETTE = ["#d65d0e", "#66981a", "#458588", "#d79921", "#98971a", "#b16286"]
      DIAS = ["lun", "mar", "mié", "jue", "vie", "sáb", "dom"]
      DIASL = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
      MESES = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]

      def new_cal():
          c = Calendar()
          c.add("prodid", "-//alfabeto.digital//homepage-ical//ES")
          c.add("version", "2.0")
          return c

      # Evento centinela invisible: un calendario sin ningún VEVENT hace que el widget de calendario
      # (vista mensual) renderice un "API Error" por cada slot vacío. Metemos un evento de día completo
      # en 1970 (fuera de la vista mensual, no se ve) para que todo .ics servido tenga un componente.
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

      def to_dt(x):
          # Normaliza a UTC para que el orden por isoformat sea correcto aunque los eventos vengan con
          # distinta zona horaria (una fecha sin hora se toma como medianoche UTC).
          if isinstance(x, datetime):
              dt = x if x.tzinfo else x.replace(tzinfo=timezone.utc)
              return dt.astimezone(timezone.utc)
          return datetime(x.year, x.month, x.day, tzinfo=timezone.utc)

      now = datetime.now(timezone.utc)
      horizon = now + timedelta(days=45)
      agenda = []

      # Un .ics por calendario (calendar-0.ics ..) para la vista mensual; los slots sin calendario se
      # llenan con el centinela. En paralelo se expanden las recurrencias de cada calendario en la ventana
      # [ahora, +45 días] para construir eventos.json: la agenda de próximos eventos la dibuja nuestro
      # propio JS (no el widget), para separarla en columnas con el nombre del calendario y su LED.
      for i in range(max_cals):
          path = os.path.join(out_dir, f"calendar-{i}.ics")
          color = PALETTE[i] if i < len(PALETTE) else PALETTE[-1]
          if i >= len(calendars):
              cal = new_cal()
              add_sentinel(cal, i)
              write_cal(path, cal)
              continue
          href, name = calendars[i]
          first = name.split()[0] if name else "cal"
          if name and "alfabeto" in name.lower():   # el calendario de alfabeto.digital se muestra completo
              first = "alfabeto.digital"
          url = urllib.parse.urljoin(home, href).rstrip("/") + "/?export"
          try:
              src = Calendar.from_ical(dav(url))
          except Exception as exc:
              sys.stderr.write(f"omitido {href}: {exc}\n")
              cal = new_cal()
              add_sentinel(cal, i)
              write_cal(path, cal)
              continue
          # Eventos próximos (recurrencias expandidas) para la agenda, con el SUMMARY sin modificar.
          try:
              for ev in recurring_ical_events.of(src).between(now, horizon):
                  ds = ev.get("DTSTART")
                  if ds is None:
                      continue
                  x = ds.dt
                  dd = x.date() if isinstance(x, datetime) else x
                  agenda.append({
                      "ord": to_dt(x).isoformat(),
                      "dia": str(dd.day),
                      "mes": MESES[dd.month - 1],
                      "dow": DIASL[dd.weekday()],
                      "hora": x.strftime("%H:%M") if isinstance(x, datetime) else "",
                      "calendario": first,
                      "color": color,
                      "evento": str(ev.get("SUMMARY", "")),
                  })
          except Exception as exc:
              sys.stderr.write(f"agenda {href}: {exc}\n")
          # .ics para la vista mensual: prefija el nombre del calendario en el SUMMARY (como antes).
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
          if n_events == 0:
              add_sentinel(cal, i)
          write_cal(path, cal)

      # eventos.json: ordenado por fecha/hora y recortado a los próximos 12.
      agenda.sort(key=lambda e: e["ord"])
      agenda = agenda[:12]
      for e in agenda:
          e.pop("ord", None)
      ev_tmp = os.path.join(out_dir, "eventos.json.tmp")
      with open(ev_tmp, "w", encoding="utf-8") as fh:
          json.dump(agenda, fh, ensure_ascii=False)
      os.replace(ev_tmp, os.path.join(out_dir, "eventos.json"))
      os.chmod(os.path.join(out_dir, "eventos.json"), 0o644)
    '';
    # Pronóstico (Open-Meteo, datos abiertos, sin API key). Emite un objeto {dias, actual, horas}: `dias` =
    # 8 días {fecha,tmax,tmin,glyph,desc} para el widget de pronóstico; `actual` = clima actual {temp,glyph,
    # desc}; `horas` = próximas 6 horas {hora,temp,glyph} para el bloque reloj+clima bajo el buscador. Todo
    # lo dibuja nuestro propio JS. Recibe: <lat> <long> <tz> <archivo_de_salida>.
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
          "daily": "weathercode,temperature_2m_max,temperature_2m_min,precipitation_sum",
          "current": "temperature_2m,weather_code,relative_humidity_2m,apparent_temperature,precipitation,wind_speed_10m",
          "hourly": "temperature_2m,weather_code,precipitation_probability,precipitation",
          "forecast_days": "8",
          "forecast_hours": "7",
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
      # Glifos de la Nerd Font (set "weather": contorno monocromo que combina con la tipografía del portal).
      GLYPH = {
          0: "", 1: "", 2: "", 3: "",
          45: "", 48: "", 51: "", 53: "", 55: "",
          56: "", 57: "", 61: "", 63: "", 65: "",
          66: "", 67: "", 71: "", 73: "", 75: "",
          77: "", 80: "", 81: "", 82: "", 85: "",
          86: "", 95: "", 96: "", 99: "",
      }
      dps = daily.get("precipitation_sum", [])
      items = []
      for i, t in enumerate(daily["time"]):
          d = date.fromisoformat(t)
          code = daily["weathercode"][i]
          items.append({
              "fecha": f"{DIAS[d.weekday()]} {d.day}",
              "tmax": round(daily["temperature_2m_max"][i]),
              "tmin": round(daily["temperature_2m_min"][i]),
              "glyph": GLYPH.get(code, ""),
              "desc": WMO.get(code, ""),
              "precip": dps[i] if i < len(dps) else None,
          })

      # Clima actual y próximas 6 horas (para el bloque reloj+clima). Reutiliza WMO/GLYPH e incluye métricas:
      # probabilidad de lluvia (de la hora actual), precipitación (mm), sensación térmica, humedad y viento.
      cur = data.get("current", {})
      ccode = cur.get("weather_code")
      hourly = data.get("hourly", {})
      htime = hourly.get("time", [])
      cur_time = cur.get("time", "")
      pp = hourly.get("precipitation_probability", [])
      start = next((i for i, t in enumerate(htime) if t > cur_time), 0)   # primera hora futura (ISO comparable)
      cur_idx = max(0, start - 1)   # hora actual (la última <= ahora)
      def rnd(x):
          return round(x) if x is not None else None
      actual = {
          "temp": rnd(cur.get("temperature_2m")),
          "glyph": GLYPH.get(ccode, ""),
          "desc": WMO.get(ccode, ""),
          "feels": rnd(cur.get("apparent_temperature")),
          "humedad": rnd(cur.get("relative_humidity_2m")),
          "viento": rnd(cur.get("wind_speed_10m")),
          "precip": cur.get("precipitation"),
          "rain": pp[cur_idx] if cur_idx < len(pp) else None,
      }
      hprecip = hourly.get("precipitation", [])
      horas = []
      for i in range(start, min(start + 6, len(htime))):   # próximas 6 horas
          hcode = hourly["weather_code"][i]
          horas.append({
              "hora": htime[i][11:16],
              "temp": round(hourly["temperature_2m"][i]),
              "glyph": GLYPH.get(hcode, ""),
              "rain": pp[i] if i < len(pp) else None,
              "precip": hprecip[i] if i < len(hprecip) else None,
          })
      out = {"dias": items, "actual": actual, "horas": horas}

      tmp = out_file + ".tmp"
      with open(tmp, "w", encoding="utf-8") as fh:
          json.dump(out, fh, ensure_ascii=False)
      os.replace(tmp, out_file)
      os.chmod(out_file, 0o644)
    '';
    # Colores de la VISTA MENSUAL (nombres de la paleta de gethomepage; el widget calendar solo acepta
    # esos nombres, no hex). OJO: la paleta NO incluye "orange" (slate, gray, zinc, neutral, stone, amber,
    # yellow, lime, green, emerald, teal, cyan, sky, blue, indigo, violet, purple, fuchsia, pink, rose,
    # red, white); un nombre fuera de la paleta deja los puntos sin color. Para el slot 0 (alfabeto.digital)
    # usamos "amber", el tono más cercano al peach que sí existe. Mismo orden de tonos que PALETTE del
    # script de descarga; la agenda usa el hex exacto (peach) como LED, así que el slot 0 sale amber en la
    # vista mensual y peach en la agenda (lo más cercano posible).
    calColors = [ "amber" "teal" "blue" "yellow" "green" "purple" ];
    # Una integración ical por slot (calendar-<i>.ics) con su color. El servicio de descarga llena los
    # slots con los calendarios descubiertos (auto); los slots vacíos no muestran nada.
    calIntegrations = lib.genList (i: {
      type  = "ical";
      name  = "cal${toString i}";
      url   = "http://127.0.0.1:${toString cfg.ical_proxy_port}/calendar-${toString i}.ics";
      color = builtins.elemAt calColors i;
    }) (builtins.length calColors);
  in {
    # Secretos de los widgets. Se declaran aquí los nuevos; grafana_admin_password ya lo declara su
    # módulo, y nextcloud_serverinfo_token lo declara nextcloud.nix. sops.templates arma un archivo .env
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
      allowedHosts    = "home.${d}";
      environmentFiles = [ config.sops.templates."homepage.env".path ];

      settings = {
        title       = cfg.hostname;   # título = hostname (de config.nix)
        language    = "es";   # traduce textos de widgets nativos (p.ej. el clima: "Cloudy" -> "Nublado")
        headerStyle = "clean";
        cardBlur    = "sm";
        color       = "stone";
        # Tres columnas en escritorio para todas las capas (en móvil gethomepage colapsa a una).
        # layout como LISTA, no attrset: Nix ordena las claves de un attrset alfabéticamente al serializar, y
        # gethomepage toma de ahí el orden de las secciones (por eso salían alfabéticas). La lista preserva el
        # orden. Agenda primero (sin cabecera), luego las capas de la memoria en el orden del roadmap.
        layout = [
          { "Agenda"           = { style = "row"; columns = 2; header = false; }; }   # sin cabecera: sin título ni plegado
          { "Servicios"        = { style = "row"; columns = 1; }; }                   # capa madre: apila sus secciones a lo ancho
          # Las capas de servicios arrancan RECOGIDAS (solo su tarjeta); el chevron de Servicios las despliega/recoge todas.
          { "Comunicaciones"   = { style = "row"; columns = 3; initiallyCollapsed = true; }; }
          { "Observabilidad"   = { style = "row"; columns = 3; initiallyCollapsed = true; }; }
          { "Procesamiento"    = { style = "row"; columns = 3; initiallyCollapsed = true; }; }
          { "Descubribilidad"  = { style = "row"; columns = 3; initiallyCollapsed = true; }; }
          { "Reproducibilidad" = { style = "row"; columns = 3; initiallyCollapsed = true; }; }
          { "Navegación"       = { style = "row"; columns = 3; initiallyCollapsed = true; }; }
        ];
      };

      # Widgets de cabecera. El orden del DOM es este; el customCSS los reparte en filas:
      #   fila 1: título (greeting) + íconos del sistema (los dos resources),
      #   fila 2: el buscador (lo inyecta el customJS, con 4 botones),
      #   fila 3: fecha/hora (datetime) + clima (openmeteo), justo antes de los servicios.
      # El buscador nativo (`search`) no permite varios destinos con botones, así que lo reemplaza el
      # customJS. Las coordenadas del clima vienen de config.nix.
      widgets = [
        { greeting = { text_size = "4xl"; text = cfg.hostname; }; }   # saludo = hostname (de config.nix)
        # Íconos del sistema: CPU, memoria, temperatura de CPU y disco de sistema (sin etiqueta).
        { resources = { cpu = true; memory = true; cputemp = true; disk = "/"; }; }
        # Espacio del arreglo RAID 1 (almacenamiento local en espejo), sin etiqueta.
        { resources = { disk = storagePath; }; }
        { datetime = { text_size = "xl"; locale = "es"; format = { dateStyle = "long"; timeStyle = "short"; hour12 = false; }; }; }
        { openmeteo = { label = "Clima"; latitude = cfg.latitude; longitude = cfg.longitude; timezone = cfg.timezone; units = "metric"; cache = 15; }; }
      ];

      # Grupos = capas de la memoria (ver base_de_conocimientos/midu/servicios.md). Agenda va primero (bloque
      # del tablero, sin cabecera); luego las capas en el orden del roadmap. El orden de las secciones lo fija
      # `layout` (lista), porque gethomepage lo toma de ahí; el orden de esta lista se mantiene en sincronía.
      services = [
        { "Agenda" = [
            # Orden: Próximos eventos y Pronóstico primero (abiertos por defecto), luego el Calendario
            # (cerrado por defecto). Próximos eventos y Pronóstico NO usan widget nativo: los dibuja nuestro
            # customJS desde /datos/eventos.json y /datos/forecast.json (mismo-origen por Caddy), en columnas.
            # La vista mensual (Calendario) sí usa el widget nativo calendar con las integraciones iCal
            # (feed secreto, auto-descubierto, cada calendario con su color).
            # Próximos eventos: tarjeta sin widget nativo; el customJS inyecta la agenda en 3 columnas
            # (fecha | nombre del calendario + LED | evento) leyendo /datos/eventos.json.
            { "Próximos eventos" = {
                id          = "cal-agenda";
                href        = "https://cloud.${d}/apps/calendar/listMonth/now";
                icon        = "mdi-calendar-clock";
              }; }
            # Calendario (vista mensual): widget nativo calendar con las integraciones iCal.
            { "Calendario" = {
                id          = "cal-mes";
                href        = "https://cloud.${d}/apps/calendar";
                icon        = "mdi-calendar-month";
                widget = {
                  type           = "calendar";
                  view           = "monthly";
                  maxEvents      = 10;
                  firstDayInWeek = "monday";
                  timezone       = cfg.timezone;
                  integrations   = calIntegrations;
                };
              }; }
            # Pronóstico: tarjeta sin widget nativo; el customJS inyecta el pronóstico en columnas
            # (día | mín/máx | ícono | descripción) leyendo /datos/forecast.json.
            { "Pronóstico del clima" = {
                id          = "clima-8d";
                href        = "https://open-meteo.com/";
                icon        = "mdi-weather-partly-cloudy";
              }; }
          ]; }
        { "Servicios" = [
          { "Comunicaciones" = [
            { "Stalwart" = { href = "https://mail.${d}";   icon = "stalwart"; siteMonitor = mon cfg.stalwart_port; description = "servidor de correo"; }; }
            { "Matrix" = { href = "https://matrix.${d}"; icon = "matrix";   siteMonitor = mon cfg.dendrite_port; description = "mensajería federada (Dendrite)"; }; }
            { "ntfy"   = { href = "https://ntfy.${d}";   icon = "ntfy";     siteMonitor = mon cfg.ntfy_port;     description = "notificaciones push"; }; }
            # Caddy no tiene UI propia; el icono enlaza a la doc y el LED usa su API de administración
            # (localhost:2019/metrics, las métricas Prometheus de Caddy) como siteMonitor.
            { "Caddy" = { href = "https://info.${d}"; icon = "caddy"; siteMonitor = "http://localhost:2019/metrics"; description = "proxy inverso + HTTPS automático"; }; }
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
            { "AdGuard"  = { href = "https://adguard.${d}"; icon = "adguard-home"; siteMonitor = mon cfg.adguard_port;  description = "DNS local + bloqueo";
                widget = {
                  type   = "adguard";
                  url    = "http://localhost:${toString cfg.adguard_port}";
                  fields = [ "queries" "blocked" "latency" ];
                };
              }; }
            { "Authelia" = { href = "https://auth.${d}";    icon = "authelia";     siteMonitor = mon cfg.authelia_port; description = "inicio de sesión único + 2FA"; }; }
          ]; }
          { "Observabilidad" = [
            { "Prometheus"   = { href = "https://prometheus.${d}"; icon = "prometheus";   siteMonitor = mon cfg.prometheus_port;   description = "recolección de métricas";
                widget = {
                  type   = "prometheus";
                  url    = "http://localhost:${toString cfg.prometheus_port}";
                  fields = [ "targets_up" "targets_down" "targets_total" ];
                };
              }; }
            # Loki no tiene UI propia (los logs se consultan en Grafana). El icono enlaza a la doc y el LED
            # usa su endpoint /ready como siteMonitor.
            { "Loki"         = { href = "https://info.${d}"; icon = "loki"; siteMonitor = "http://localhost:${toString cfg.loki_port}/ready"; description = "agregación de logs"; }; }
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
            { "Alertmanager" = { href = "https://alerts.${d}";     icon = "alertmanager"; siteMonitor = mon cfg.alertmanager_port; description = "alertas a ntfy"; }; }
            { "Homepage"     = { href = "https://home.${d}";       icon = "homepage";     siteMonitor = mon cfg.homepage_port;     description = "portal de servicios"; }; }
            { "Cockpit"      = { href = "https://cockpit.${d}";    icon = "cockpit";      siteMonitor = mon cfg.cockpit_port;      description = "gestión del sistema"; }; }
          ]; }
          { "Procesamiento" = [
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
            # EuroOffice = la suite ofimática Collabora Online integrada en Nextcloud (collabora.<dominio>).
            { "EuroOffice" = { id = "svc-eurooffice"; href = "https://collabora.${d}"; icon = "collabora"; siteMonitor = mon cfg.collabora_port; description = "suite ofimática (Collabora)"; }; }
            { "OpenProject" = { href = "https://projects.${d}"; icon = "openproject"; siteMonitor = mon cfg.openproject_port; description = "gestión de proyectos"; }; }
          ]; }
          { "Descubribilidad" = [
            # Hugo sirve el sitio principal (dominio raíz) y la base de conocimientos (info.<dominio>). El
            # icono enlaza al sitio principal; los dos glifos de URL (en el mapa QL, por href) llevan uno al
            # sitio principal y otro a la base de conocimientos.
            { "Hugo" = { href = "https://${d}"; icon = "hugo"; siteMonitor = "https://info.${d}"; description = "sitio principal + base de conocimientos"; }; }
            { "SearXNG"               = { href = "https://search.${d}"; icon = "searxng"; siteMonitor = mon cfg.searxng_port; description = "metabúsqueda sin rastreo"; }; }
            { "Karakeep"              = { href = "https://keep.${d}"; icon = "karakeep"; siteMonitor = mon cfg.karakeep_port; description = "marcadores y conocimiento"; }; }
            { "Traductor"             = { href = "https://home.${d}/traducir/"; icon = "mdi-translate"; siteMonitor = "http://localhost:${toString cfg.libretranslate_port}/traducir/"; description = "traducción soberana (LibreTranslate)"; }; }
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
            # Podman (contenedores) y Terminal (configuración: bash, aliases) no tienen UI web: tarjetas de
            # enlace a la doc, sin LED.
            { "Podman"   = { href = "https://info.${d}"; icon = "podman";      description = "contenedores"; }; }
            { "Terminal" = { href = "https://info.${d}"; icon = "mdi-console"; description = "configuración de terminal"; }; }
          ]; }
        { "Navegación" = [
            # PostgreSQL no tiene UI web (ni habla HTTP). El icono enlaza a la doc y el LED usa su exporter
            # de Prometheus (localhost:postgres_exporter_port/metrics) como siteMonitor.
            { "PostgreSQL"      = { href = "https://info.${d}"; icon = "postgres"; siteMonitor = "http://localhost:${toString cfg.postgres_exporter_port}/metrics"; description = "base de datos compartida"; }; }
            { "Paperless-ngx"   = { href = "https://paperless.${d}"; icon = "paperless-ngx"; siteMonitor = mon cfg.paperless_port; description = "gestión documental (OCR)"; }; }
            { "Firefly III"     = { href = "https://firefly.${d}"; icon = "firefly-iii"; siteMonitor = mon cfg.firefly_port; description = "finanzas personales"; }; }
            { "Immich"          = { href = "https://photos.${d}"; icon = "immich"; siteMonitor = mon cfg.immich_port; description = "fotos y videos"; }; }
            # El widget `syncthing` no existe en homepage-dashboard 1.12.3; queda como tarjeta de enlace + LED.
            # El acceso LOCAL (localhost) y el REMOTO son accesos rápidos (glifos) que inyecta el customJS
            # (ver el mapa QL por href en customJS).
            { "Syncthing"       = { href = "https://sync.${d}";   icon = "syncthing";   siteMonitor = mon cfg.syncthing_port;   description = "sincronización (por el túnel)"; }; }
            { "Vaultwarden"     = { href = "https://warden.${d}"; icon = "vaultwarden"; siteMonitor = mon cfg.vaultwarden_port; description = "gestor de contraseñas"; }; }
          ]; }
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
          --btn-bg:rgba(249,245,215,0.7);   /* cajas que emergen (botón): fondo al 70% */
          --ev-bg:rgba(249,245,215,0.3);   /* tarjetas hundidas (agenda): fondo al 30% */
          --page-grad:linear-gradient(0deg,#f9f5d7,#f9f5d7c5);
          /* velo del color base sobre la animación, para separar el fondo de los botones */
          --page-scrim:rgba(249,245,215,0.40);
          --gfg:#282828; --gmuted:#665c54;
          --g-green:#98971a; --g-yellow:#d79921; --g-red:#cc241d;   /* gruvbox: semáforo de la precipitación */
        }
        html.dark {
          --glass-hi:rgba(213,196,161,0.16); --glass-edge:rgba(213,196,161,0.16); --glass-shadow:rgba(0,0,0,0.45);
          --btn-bg:rgba(50,48,47,0.7);   /* cajas que emergen (botón): fondo al 70% */
          --ev-bg:rgba(50,48,47,0.3);   /* tarjetas hundidas (agenda): fondo al 30% */
          --page-grad:linear-gradient(0deg,#282828,#282828c5);
          --page-scrim:rgba(40,40,40,0.40);
          --gfg:#fbf1c7; --gmuted:#bdae93;
          --g-green:#b8bb26; --g-yellow:#fabd2f; --g-red:#fb4934;   /* variantes brillantes para fondo oscuro */
        }
        /* Semáforo de la precipitación (gruvbox): clases globales que usan los tres widgets del clima. */
        .midu-p-green  { color: var(--g-green) !important; }
        .midu-p-yellow { color: var(--g-yellow) !important; }
        .midu-p-red    { color: var(--g-red) !important; }

        /* Fondo de la página con textura + degradado; la tipografía del main. */
        body {
          background: var(--page-grad), url('/images/bg-texture.jpg') !important;
          background-size: cover !important; background-attachment: fixed !important;
          font-family:"ShureTechMono Nerd Font", ui-monospace, monospace !important;
          color: var(--gfg);
        }

        /* Nada se selecciona como texto (widgets, tarjetas, encabezados, buscador y sus resultados), tampoco lo que
           se agregue después. La excepción son los campos de escritura, que necesitan cursor, corregir y pegar. */
        body, body *:not(input):not(textarea) { -webkit-user-select: none !important; user-select: none !important; }
        input, textarea { -webkit-user-select: text !important; user-select: text !important; }

        /* El canvas inyectado por customJS va detrás; el contenido de la app, delante. */
        #life-bg { position: fixed; inset: 0; z-index: 0; pointer-events: none; }
        #life-canvas { display: block; width: 100%; height: 100%; }
        #__next { position: relative; z-index: 1; background: var(--page-scrim) !important; }

        /* Zona de seguridad para que las sombras no se corten en el borde de la página, y bordes
           izquierdo/derecho simétricos. #inner_wrapper es overflow-auto (scroll vertical), así que recorta
           en su caja de relleno: el `padding-inline` es el único colchón garantizado ahí. Lo fijamos en 1rem
           (16px), por encima del alcance de las sombras (4px de desplazamiento + 8px de blur = 12px), para
           que la sombra de las tarjetas y cajas de los extremos entre completa en cuadro. No se puede usar
           `overflow-x: visible` (con overflow-y auto se vuelve auto) ni `overflow-clip-margin` (solo con
           `overflow: clip`, que rompería el scroll). `scrollbar-gutter: stable both-edges` reserva el hueco
           de la barra en AMBOS lados para que el margen derecho iguale al izquierdo. */
        #inner_wrapper { padding-inline: 1rem !important; scrollbar-gutter: stable both-edges !important; }
        /* Cada sección (grupo de servicios) va dentro de un panel de headlessui con overflow:hidden (para la
           animación de plegar/desplegar la sección). Ese panel recortaba las sombras de las tarjetas de los
           extremos (lados, arriba y abajo, incluido el borde inferior de la sección). Le damos una zona de
           seguridad con padding (14px a los lados, 12px arriba/abajo), compensada con margen negativo igual,
           para que las tarjetas queden en el mismo sitio y la sombra entre completa. Al plegar la sección el
           alto va a 0 y, con box-sizing border-box, el padding también se recorta (no asoma ninguna franja).
           El id del panel es dinámico, así que lo targeteamos por prefijo. */
        [id^="headlessui-disclosure-panel"] {
          padding: 12px 14px !important;
          margin: -12px -14px !important;
          max-width: none !important;
        }
        /* El contenido lo encajona un contenedor Tailwind (.container) a ~1280px y lo centra, dejando mucho
           margen a los lados en pantallas anchas. Le quitamos el ancho máximo para aprovechar todo el ancho
           (así los íconos del sistema y las tarjetas llegan hasta el borde). */
        #inner_wrapper .container { max-width: none !important; width: 100% !important; }
        /* Borde lateral a cada lado (porcentaje del ancho, escalable). Subido desde 0.35rem para dar aire. */
        #information-widgets, #services, #layout-groups, #bookmarks, #tabs {
          margin-left: 3% !important; margin-right: 3% !important;
        }
        /* En móvil reducimos las bandas laterales (colchón de #inner_wrapper + margen de las secciones) para
           aprovechar más ancho. Acumulado: 25% + otro 25% = 1rem -> 0.56rem y 3% -> 1.69%. */
        @media (max-width: 640px) {
          #inner_wrapper { padding-inline: 0.56rem !important; }
          #information-widgets, #services, #layout-groups, #bookmarks, #tabs {
            margin-left: 1.69% !important; margin-right: 1.69% !important;
          }
        }

        /* El fondo del documento (html) al tono base y el pie transparente, para que el final de la
           página se funda con el fondo y con la barra del navegador/Android (sin franja clara/oscura).
           El fondo con textura de body usa attachment:fixed, que en móvil a veces no cubre el borde
           inferior; el color sólido de html rellena esa zona en el tono correcto. */
        html { background-color: #f9f5d7 !important; }
        html.dark { background-color: #282828 !important; }
        #footer { background: transparent !important; }

        /* Título de la página (saludo) = H1 del sitio main: DepartureMono + peach. El tamaño se limita con
           clamp al ancho de la pantalla (7vw) y nunca supera 2.75rem, para que en móvil no desborde ni
           cree scroll horizontal. */
        .information-widget-greeting span {
          font-family:"DepartureMono Nerd Font", ui-monospace, monospace !important;
          color: var(--g-peach) !important;
          font-size: clamp(1.2rem, 7vw, 2.75rem) !important; line-height: 1.1 !important;
          overflow-wrap: anywhere;
        }

        /* Encabezado en filas apiladas. Estructura real de gethomepage (confirmada por sondeo del DOM):
             #information-widgets (lo ponemos en columna)
               ├─ #widgets-wrap  ->  .information-widget-greeting (título) + 2 wrappers de recursos + #information-widgets-right (vacío)
               ├─ .midu-search   (lo inyecta el customJS)
               └─ #midu-dtw      (fecha/hora + clima, movidos por el customJS)
           Fila 1 = título + íconos; fila 2 = buscador; fila 3 = fecha/hora + clima. */
        #information-widgets {
          display: flex !important; flex-direction: column !important; align-items: stretch !important;
          gap: 18px !important; max-width: 100% !important;
        }
        /* Fila 1: el título empuja los íconos a la derecha (margin-right:auto). Los dos wrappers de recursos
           y su contenedor interno se APLANAN con display:contents, así CPU, RAM, disco, temperatura y RAID
           fluyen como un solo conjunto en #widgets-wrap y se acomodan juntos (temp y RAID en la misma línea).
           El contenedor derecho quedó vacío (movimos fecha/clima) y se oculta para que no reste espacio. */
        #widgets-wrap {
          display: flex !important; flex-direction: row !important; flex-wrap: wrap !important;
          align-items: center !important; justify-content: flex-end !important; gap: 10px 20px !important;
        }
        #widgets-wrap > .information-widget-greeting { flex: 0 1 auto !important; min-width: 0; margin-right: auto !important; }
        #widgets-wrap > :not(.information-widget-greeting):not(#information-widgets-right):not(.midu-net),
        #widgets-wrap > :not(.information-widget-greeting):not(#information-widgets-right):not(.midu-net) > div { display: contents !important; }
        #widgets-wrap > #information-widgets-right:empty { display: none !important; }
        /* Widgets del sistema (CPU, RAM, disco, temperatura, RAID) un 25% más grandes en todos los anchos. zoom
           escala el widget completo (letra e ícono) sin depender del marcado interno de gethomepage. El widget
           de red (.midu-net) usa las MISMAS clases de gethomepage, así que hereda este zoom y el mismo aspecto. */
        #widgets-wrap .information-widget-resource { zoom: 1.25; }
        /* Quitamos el margen derecho propio de cada widget (mr-3): así el último llega al mismo borde derecho que
           el resto de secciones de la página; la separación entre widgets la da el gap del contenedor. */
        #widgets-wrap .information-widget-resource { margin-right: 0 !important; }
        /* Fila 2: buscador centrado al 70% (100% en móvil), con el doble de separación vertical. */
        #information-widgets .midu-search { width: 70% !important; align-self: center !important; margin: 21.6px auto !important; }
        /* Fila 3: fecha/hora + clima (lo arma el customJS), centrada. */
        /* Fila 3: bloque reloj + clima (lo arma el customJS, estilo widget de clima de la referencia):
           clima actual + hora grande + fecha completa, y debajo las próximas 6 horas. */
        /* font-size 1.15rem = todo un 15% más grande (lo que hereda); los tamaños explícitos ya van
           escalados ×1.15, y el ícono principal del clima va al doble. */
        /* Las dos filas (clima+reloj arriba, horas abajo) van CENTRADAS dentro de un bloque ajustado al contenido
           y centrado en pantalla. La fila de horas se agranda (más abajo) para que sea la más ancha, así la parte
           de arriba queda centrada sobre ella y el glifo del clima no se corta. */
        /* gap 28px = el doble de separación entre el bloque reloj+clima y la info adicional (métricas). */
        #midu-dtw { display: flex; flex-direction: column; align-items: center; align-self: center; width: fit-content; max-width: 100%; gap: 28px; font-size: 1.15rem; font-family: "ProFont IIx Nerd Font", ui-monospace, monospace; }
        /* Fila superior: reloj + grupo del clima. Los dos bloques se ESTIRAN a la MISMA ALTURA (align-items:
           stretch). El reloj (más alto, por "15:03") manda la altura; el clima la rellena repartiendo glifo
           ARRIBA y descripción ABAJO (justify-content: space-between), de modo que el glifo queda al nivel de
           "15:03" y la descripción al nivel de "28 de diciembre". gap 38px = 20% más de separación reloj↔clima. */
        #midu-dtw .midu-wc-weather { display: flex; align-items: stretch; justify-content: center; flex-wrap: wrap; gap: 38px; }
        /* Grupo del clima: (glifo + temperaturas) arriba y la descripción abajo, repartidos a toda la altura. */
        #midu-dtw .midu-wc-ctg { display: flex; flex-direction: column; align-items: center; justify-content: space-between; gap: 6px; }
        #midu-dtw .midu-wc-cc { display: flex; align-items: center; justify-content: center; gap: 16px; }
        #midu-dtw .midu-wc-cico { font-family:"ShureTechMono Nerd Font","ProFont IIx Nerd Font",ui-monospace,monospace; font-size: 3.9rem; line-height: 1; }
        #midu-dtw .midu-wc-temps { display: flex; flex-direction: column; align-items: center; gap: 2px; }
        #midu-dtw .midu-wc-tmax { font-size: 1.9rem; font-weight: 700; line-height: 1.05; color: var(--gfg); }
        #midu-dtw .midu-wc-tmin { font-size: 1.3rem; color: var(--gmuted); }
        /* La descripción se parte cuando es larga; su letra toma el tamaño que antes tenía el día + mes. */
        #midu-dtw .midu-wc-cdesc { color: var(--gmuted); white-space: normal; max-width: 9em; line-height: 1.15; font-size: 1.03rem; text-align: center; }
        /* Métricas del clima: prob. lluvia, precipitación, sensación, humedad, viento. 25% más de ancho por elemento. */
        #midu-dtw .midu-wc-stats { display: flex; flex-wrap: nowrap; align-items: flex-start; justify-content: center; gap: 20px; }
        #midu-dtw .midu-wc-stat { display: flex; flex-direction: column; align-items: center; gap: 1px; min-width: 0; }
        #midu-dtw .midu-wc-stat-ico { font-family:"ShureTechMono Nerd Font","ProFont IIx Nerd Font",ui-monospace,monospace; font-size: 1.5rem; line-height: 1; color: var(--gfg); }
        #midu-dtw .midu-wc-stat-val { font-weight: 700; color: var(--gfg); white-space: nowrap; }
        #midu-dtw .midu-wc-stat-lbl { color: var(--gmuted); font-size: .78em; white-space: normal; max-width: 9.4em; text-align: center; line-height: 1.1; }
        #midu-dtw .midu-wc-now { display: flex; flex-direction: column; align-items: center; }
        #midu-dtw .midu-wc-time { font-size: 3rem; font-weight: 700; line-height: 1; color: var(--gfg); }
        #midu-dtw .midu-wc-day { font-weight: 700; }
        /* El día + mes toma el tamaño que antes tenía la descripción. line-height 1.15 igual que la descripción,
           para que sus líneas base coincidan (si no, el interlineado "normal" ~1.5 deja la fecha más arriba y la
           descripción se ve un poco por debajo). */
        #midu-dtw .midu-wc-date { color: var(--gmuted); font-size: 1.15rem; line-height: 1.15; }
        /* Tablet/móvil: FORZAMOS las 5 métricas en una sola fila (se reparten el ancho; la tipografía encoge
           en móvil con la regla de ≤640). */
        @media (max-width: 1024px) {
          #midu-dtw { width: 100% !important; }
          #midu-dtw .midu-wc-stats { flex-wrap: nowrap !important; width: 100% !important; gap: 8px !important; }
          #midu-dtw .midu-wc-stat { flex: 1 1 0 !important; }
        }
        @media (max-width: 640px) {
          /* móvil: título centrado en su fila; los íconos del sistema fluyen debajo (temp y RAID juntos).
             El row-gap de #widgets-wrap (18px) iguala el espacio título↔íconos con el espacio íconos↔buscador
             (= el gap de 18px de #information-widgets, quitándole la separación extra del buscador). */
          /* los íconos se reparten de borde a borde para ocupar el mismo ancho que el buscador. */
          #widgets-wrap { gap: 18px 10px !important; justify-content: space-between !important; }
          #widgets-wrap > .information-widget-greeting { flex: 1 1 100% !important; margin-right: 0 !important; text-align: center !important; }
          /* El doble de separación entre los íconos del sistema y el buscador: al gap de 18px del contenedor
             le sumamos 18px de margen superior en el buscador (18 + 18 = 36, el doble). */
          #information-widgets .midu-search { width: 100% !important; margin: 18px auto 0 !important; }
          /* Doble espacio arriba y abajo del bloque reloj + clima (widget principal): arriba, al gap de 18px
             del contenedor le sumamos 18px (= 36); abajo, como es el último hijo no hay gap, ponemos 36px. */
          #midu-dtw { margin-top: 18px !important; margin-bottom: 36px !important; width: 100% !important; }
          #midu-dtw .midu-wc-weather { gap: 19px !important; }
          /* En MÓVIL las métricas pasan a 3 + 2 (centradas) con letra/elementos más grandes (en tablet/desktop
             se quedan en 5, por la regla de ≤1024). */
          #midu-dtw .midu-wc-stats { flex-wrap: wrap !important; justify-content: center !important; gap: 14px 10px !important; }
          #midu-dtw .midu-wc-stat { flex: 0 0 calc(33.333% - 7px) !important; }
          #midu-dtw .midu-wc-stat-ico { font-size: 1.8rem !important; }
          #midu-dtw .midu-wc-stat-val { font-size: 1.15rem !important; }
          #midu-dtw .midu-wc-stat-lbl { font-size: .8rem !important; }
        }

        /* En desktop, el doble de separación entre el bloque reloj + clima y las tarjetas de abajo (próximos
           eventos / pronóstico). En móvil ya se maneja en el bloque de arriba. */
        @media (min-width: 641px) {
          #midu-dtw { margin-bottom: 36px !important; }
        }

        /* Al enfocar el buscador (clic o Ctrl+K): desenfocamos TODO lo demás (encabezado salvo el buscador, y los
           servicios), dejando nítidos el buscador y sus respuestas inline. La clase midu-search-active la pone/
           quita el customJS con el foco. Transición suave en los contenedores afectados. */
        #information-widgets > :not(.midu-search), #services, #layout-groups, #bookmarks, #tabs {
          transition: filter .2s ease !important;
        }
        body.midu-search-active #information-widgets > :not(.midu-search),
        body.midu-search-active #services,
        body.midu-search-active #layout-groups,
        body.midu-search-active #bookmarks,
        body.midu-search-active #tabs {
          filter: blur(7px) !important;
        }

        /* Buscador propio (lo inyecta el customJS): una barra de vidrio a todo el ancho con input + 4
           botones (DuckDuckGo sin IA, duck.ai, traductor, conversor de moneda). */
        .midu-search {
          display: flex !important; flex-wrap: wrap; align-items: flex-start; gap: 8px;
          width: 100%; padding: 10px 12px; border-radius: 12px;
          background: var(--btn-bg); border: 1px solid var(--glass-edge);
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi);
        }
        /* El campo es un textarea que crece por filas (alto ajustado por JS). Sin barra de redimensión ni scroll
           (lo gestiona autoGrow); los botones quedan arriba (align-items:flex-start del contenedor). */
        .midu-search .midu-q {
          flex: 1 1 10rem; min-width: 0; background: transparent; border: none;
          color: var(--gfg); font-family: inherit; font-size: 1rem; padding: 6px 4px;
          resize: none; overflow: hidden; line-height: 1.4; display: block; box-sizing: border-box;
        }
        /* Sin el outline azul del navegador al enfocar; en su lugar, un halo peach sutil en la barra. */
        .midu-search .midu-q:focus, .midu-search .midu-q:focus-visible { outline: none !important; box-shadow: none !important; }
        .midu-search:focus-within { box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi), 0 0 0 2px var(--g-peach); }
        .midu-search .midu-q::placeholder { color: var(--gmuted); }
        /* Espejo invisible con el que autoGrow mide cuántas líneas ocupa el texto de ayuda. */
        .midu-search { position: relative; }
        .midu-search .midu-q-mirror { position: absolute; top: 0; left: 0; height: 0; visibility: hidden; pointer-events: none; }
        .midu-search .midu-sbtns { display: flex; gap: 6px; flex: 0 0 auto; flex-wrap: wrap; }
        /* Botones = íconos (glifos Nerd Font). Cuadrados, sin texto. */
        .midu-search .midu-sbtns button {
          font-family: "ShureTechMono Nerd Font", "ProFont IIx Nerd Font", ui-monospace, monospace;
          cursor: pointer; color: var(--gfg);
          background: var(--btn-bg); border: 1px solid var(--glass-edge); border-radius: 8px;
          width: 38px; height: 38px; padding: 0 !important;
          /* centrado del glifo con !important: una regla en capa de gethomepage lo desalineaba (el mismo
             problema que vimos con los widgets ocultos); el estilo propio con !important gana. */
          display: inline-flex !important; align-items: center !important; justify-content: center !important;
          text-align: center !important; font-size: 1.25rem !important; line-height: 1 !important; overflow: hidden;
          box-shadow: 3px 3px 6px var(--glass-shadow), -3px -3px 6px var(--glass-hi);
          transition: transform .12s ease, box-shadow .12s ease, color .12s ease;
        }
        /* El glifo va en un span (line-height:0 => su línea base queda en el centro vertical del botón) que
           el customJS centra por la caja de TINTA real en X e Y (los glifos de la Nerd Font tienen tamaños
           y bearings irregulares, así que flex por sí solo no basta). */
        .midu-search .midu-sbtns .midu-ico { display: inline-block; line-height: 1; }
        .midu-search .midu-sbtns button:hover  { color: var(--g-peach); transform: translateY(-1px); }
        .midu-search .midu-sbtns button:active { transform: translateY(0); box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi); }
        /* Modo activo (lo marca el customJS): acento peach persistente hasta cambiar de modo. */
        .midu-search .midu-sbtns button.midu-active {
          color: var(--g-peach); border-color: var(--g-peach);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi), 0 0 0 1px var(--g-peach);
        }
        /* Resultado del buscador (catálogos, listas de precios, conversión): grilla de 3 columnas en
           escritorio que baja a 2 y luego a 1 en móvil. Los mensajes de una línea ocupan todo el ancho. */
        .midu-search .midu-sresult {
          flex: 1 1 100%; color: var(--gmuted); font-size: 1.08rem;
          /* Separador entre la fila del buscador + botones y los resultados: una línea CENTRADA al 70% del ancho
             (30% más corta), dibujada como fondo (no como borde, que ocuparía todo el ancho). El padding-top es el
             espacio entre esa línea y los resultados (doble que antes). */
          margin-top: 10px; padding: 24px 4px 2px;
          background-image: linear-gradient(to right, transparent 15%, var(--glass-edge) 15%, var(--glass-edge) 85%, transparent 85%);
          background-repeat: no-repeat; background-size: 100% 1px; background-position: top center;
          display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 6px 16px;
          /* Se extiende usando casi todo el alto de la pantalla (así el pronóstico del clima cabe sin barra de
             scroll cuando hay espacio), dejando un margen para no tocar el borde inferior. Si aun así no cabe
             (pantallas bajas), aparece el scroll interno. */
          max-height: calc(100vh - 140px); overflow-y: auto;
        }
        .midu-search .midu-sresult[hidden] { display: none; }
        .midu-search .midu-sr-item { min-width: 0; }
        .midu-search .midu-sr-full { grid-column: 1 / -1; }
        /* Resultado del traductor: DOS columnas lado a lado (original | traducción); se apilan en 1 col si no caben.
           El botón de copiar va al final de la 2ª columna, alineado a la derecha. */
        .midu-search .midu-tr { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px 20px; align-items: start; }
        @media (max-width: 560px) { .midu-search .midu-tr { grid-template-columns: 1fr; } }
        .midu-search .midu-tr-col { min-width: 0; }
        .midu-search .midu-tr-src { color: var(--gmuted); line-height: 1.35; white-space: pre-wrap; word-break: break-word; }
        .midu-search .midu-tr-dst { display: flex; flex-direction: column; align-items: flex-end; gap: 8px; }
        .midu-search .midu-tr-text { width: 100%; color: var(--gfg); line-height: 1.3; white-space: pre-wrap; word-break: break-word; }
        .midu-search .midu-tr-copy {
          flex: 0 0 auto; width: 34px; height: 34px; display: inline-flex; align-items: center; justify-content: center;
          border-radius: 9px; cursor: pointer; color: var(--gfg); font-size: 1.1rem;
          background: var(--btn-bg); border: 1px solid var(--glass-edge);
          box-shadow: 2px 2px 4px var(--glass-shadow), -2px -2px 4px var(--glass-hi);
          transition: color .15s ease, box-shadow .12s ease, transform .15s ease;
        }
        .midu-search .midu-tr-copy:hover { color: var(--g-peach); transform: translateY(-1px); }
        .midu-search .midu-tr-copy:active { box-shadow: inset 2px 2px 4px var(--glass-shadow), inset -2px -2px 4px var(--glass-hi); transform: none; }
        .midu-search .midu-tr-copy.midu-ok { color: #66981a; }   /* teal gruvbox: confirmación de copiado */
        /* Lista de servicios: cada ítem = ícono + nombre (tarjeta de vidrio hundido). Los de la Agenda son enlaces
           (midu-app-link); los demás, acordeones (midu-svc) que importan su widget al pulsar. */
        .midu-search .midu-app {
          display: flex; align-items: center; gap: 8px; text-decoration: none; cursor: pointer;
          color: var(--gfg); min-width: 0; align-self: start;
        }
        .midu-search .midu-svc-head {
          display: flex; align-items: center; gap: 8px; width: 100%; cursor: pointer;
          color: var(--gfg); text-align: left;
          padding: 6px 10px; border-radius: 10px;
          background: var(--ev-bg); border: 1px solid var(--glass-edge);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi);
        }
        .midu-search .midu-app-link {
          padding: 6px 10px; border-radius: 10px;
          background: var(--ev-bg); border: 1px solid var(--glass-edge);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi);
        }
        .midu-search .midu-app:hover, .midu-search .midu-svc-head:hover { color: var(--g-peach); }
        /* Foco de teclado (navegación con Tab/flechas): halo peach para ver el elemento activo. */
        .midu-search .midu-svc-head:focus-visible, .midu-search .midu-app-link:focus-visible {
          outline: none; color: var(--g-peach);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi), 0 0 0 2px var(--g-peach);
        }
        /* Foco en los enlaces DENTRO de un widget importado (navegación con flechas): halo peach. El !important es
           necesario porque el ícono y el nombre traen su sombra de vidrio con !important, que si no gana. */
        .midu-search .midu-svc-body a:focus-visible {
          outline: none !important; border-radius: 10px !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi), 0 0 0 2px var(--g-peach) !important;
          color: var(--g-peach) !important;
        }
        .midu-search .midu-app-ic { flex: 0 0 auto; width: 22px; height: 22px; display: inline-flex; align-items: center; justify-content: center; }
        .midu-search .midu-app-ic img, .midu-search .midu-app-ic svg { width: 100%; height: 100%; object-fit: contain; }
        .midu-search .midu-app-ic .midu-glyph-ink { font-size: 18px !important; line-height: 1 !important; transform: none !important; }
        .midu-search .midu-app-nm { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        /* Acordeón: el ítem abierto ocupa toda la fila y muestra el widget importado debajo de su cabecera. */
        .midu-search .midu-svc { display: flex; flex-direction: column; align-items: stretch; gap: 8px; }
        .midu-search .midu-svc.midu-open { grid-column: 1 / -1; }
        .midu-search .midu-svc-body { width: 100%; }
        .midu-search .midu-svc-body:empty { display: none; }
        .midu-search .midu-sresult-list { width: 100%; }
        /* En escritorio, el widget importado (ancho de su contenido) se centra en la fila del acordeón. */
        @media (min-width: 900px) { .midu-search .midu-sresult-list { justify-content: center !important; } }
        /* Separador de sección: línea superior a todo el ancho + título peach. */
        .midu-search .midu-sr-head { grid-column: 1 / -1; margin-top: 8px; color: var(--g-peach); font-weight: bold; }
        /* Reloj mundial: una tarjeta por lugar (hora grande + lugar y, debajo, diferencia · día). */
        .midu-search .midu-clocks { grid-column: 1 / -1; display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
        .midu-search .midu-ck { display: flex; align-items: center; gap: 12px; padding: 8px 12px; border-radius: 10px; background: var(--ev-bg); border: 1px solid var(--glass-edge); box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi); backdrop-filter: blur(6px); font-family: "ProFont IIx Nerd Font", ui-monospace, monospace; font-size: 0.9em; }
        .midu-search .midu-ck-time { font-size: 1.53rem; font-weight: bold; line-height: 1; color: var(--gfg); }
        .midu-search .midu-ck-meta { display: flex; flex-direction: column; min-width: 0; }
        .midu-search .midu-ck-place { font-weight: bold; }
        .midu-search .midu-ck-sub { color: var(--gmuted); font-size: .8em; }
        /* Clima: lista de lugares (botones de vidrio) y, al elegir uno, la tarjeta del clima actual. */
        .midu-search .midu-wx-place {
          display: flex; flex-direction: column; align-items: flex-start; gap: 2px; cursor: pointer; text-align: left;
          color: var(--gfg); padding: 6px 10px; border-radius: 10px;
          background: var(--ev-bg); border: 1px solid var(--glass-edge);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi);
        }
        /* Lugares sugeridos: tantas tarjetas iguales por fila como quepan (2 o más en móvil). */
        .midu-search .midu-wx-sugg { grid-column: 1 / -1; display: grid; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); gap: 10px; }
        .midu-search .midu-wx-place:hover { color: var(--g-peach); }
        .midu-search .midu-wx-place:focus-visible { outline: none; box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi), 0 0 0 2px var(--g-peach); }
        .midu-search .midu-wx-name { font-weight: bold; }
        .midu-search .midu-wx-sub { color: var(--gmuted); font-size: .82em; }
        /* Widget del clima del lugar elegido: clima actual + lluvia/humedad/viento + próximas horas (estilo del
           bloque reloj + clima de la cabecera). */
        /* Widget del clima del lugar: fila 1 = clima actual; fila 2 = info adicional; separador; luego los dos
           pronósticos (horas y días) como tarjetas. Cada bloque va en su propia fila (columna del widget). */
        .midu-search .midu-wx-widget { display: flex; flex-direction: column; align-items: center; gap: 16px; }
        /* Clima actual: glifo + (tmáx / tmín) + (ubicación / descripción), los tres centrados verticalmente. */
        .midu-search .midu-wx-cur { display: flex; align-items: center; justify-content: center; gap: 16px; }
        .midu-search .midu-wx-glyph { font-size: 3.8rem !important; line-height: 1; color: var(--gfg); }
        .midu-search .midu-wx-temps { display: flex; flex-direction: column; align-items: flex-start; gap: 1px; }
        .midu-search .midu-wx-temp { font-size: 2.4rem; font-weight: 700; line-height: 1.05; color: var(--gfg); }
        .midu-search .midu-wx-tmin { font-size: 1.5rem; color: var(--gmuted); line-height: 1.05; }
        .midu-search .midu-wx-cur-meta { display: flex; flex-direction: column; min-width: 0; }
        .midu-search .midu-wx-place2 { font-weight: bold; }
        /* La descripción se parte si es larga (evita que desborde a lo ancho). */
        .midu-search .midu-wx-desc { color: var(--gmuted); font-size: .9em; white-space: normal; max-width: 10em; line-height: 1.2; }
        /* Info adicional en SU PROPIA fila: 5 elementos en desktop; en tablet/móvil máximo 3 (3 + 2 centrados). */
        .midu-search .midu-wx-stats { display: flex; flex-wrap: nowrap; align-items: flex-start; justify-content: center; gap: 18px; width: 100%; }
        .midu-search .midu-wx-stat { display: flex; flex-direction: column; align-items: center; gap: 1px; min-width: 0; }
        .midu-search .midu-wx-stat-ico { font-size: 1.5rem !important; line-height: 1; color: var(--gfg); }
        .midu-search .midu-wx-stat-val { font-weight: 700; color: var(--gfg); white-space: nowrap; }
        .midu-search .midu-wx-stat-lbl { color: var(--gmuted); font-size: .78em; white-space: normal; max-width: 7.5em; text-align: center; line-height: 1.1; }
        /* Separador entre la info adicional y los pronósticos. */
        .midu-search .midu-wx-sep { width: 70%; height: 1px; background: linear-gradient(90deg, transparent, var(--glass-edge) 20%, var(--glass-edge) 80%, transparent); border: none; }
        /* Pronósticos como tarjetas (mismo formato que el widget de Pronóstico del clima): 6 por fila en desktop,
           3 por fila en tablet/móvil. Reutiliza .midu-forecast/.midu-fc. */
        .midu-search .midu-forecast { display: flex; width: 100%; }
        .midu-search .midu-wx-fc .midu-fc { flex: 1 1 calc(16.666% - 7px); }
        /* En desktop/tablet la letra de las tarjetas del buscador es más grande que en el widget de la cabecera
           (ya incluye el +20% pedido para desktop). */
        @media (min-width: 768px) {
          .midu-search .midu-wx-fc .midu-fc-day { font-size: 1.08rem; }
          .midu-search .midu-wx-fc .midu-fc-glyph { font-size: 2.64rem; }
          .midu-search .midu-wx-fc .midu-fc-max { font-size: 1.56rem; }
          .midu-search .midu-wx-fc .midu-fc-min { font-size: 1.26rem; }
          .midu-search .midu-wx-fc .midu-fc-rain { font-size: 1.08rem; }
          .midu-search .midu-wx-fc .midu-fc-precip { font-size: 1.02rem; }
          .midu-search .midu-wx-fc .midu-fc-sky { font-size: 1.02rem; }
        }
        /* Tablet/móvil: la info adicional se mantiene en UNA fila de 5 (se reparten el ancho); los pronósticos
           pasan a 3 por fila. */
        @media (max-width: 1024px) {
          .midu-search .midu-wx-stats { flex-wrap: nowrap !important; gap: 8px !important; }
          .midu-search .midu-wx-stat { flex: 1 1 0 !important; }
          .midu-search .midu-wx-fc .midu-fc { flex: 1 1 calc(33.333% - 6px); }
        }
        @media (max-width: 640px) {
          .midu-search .midu-wx-cur { gap: 10px !important; }
          .midu-search .midu-wx-glyph { font-size: 2.9rem !important; }
          .midu-search .midu-wx-temp { font-size: 1.8rem !important; }
          .midu-search .midu-wx-tmin { font-size: 1.2rem !important; }
          /* En MÓVIL la info adicional pasa a 3 + 2 (centradas) con letra/elementos más grandes. */
          .midu-search .midu-wx-stats { flex-wrap: wrap !important; justify-content: center !important; gap: 14px 10px !important; }
          .midu-search .midu-wx-stat { flex: 0 0 calc(33.333% - 7px) !important; }
          .midu-search .midu-wx-stat-ico { font-size: 1.8rem !important; }
          .midu-search .midu-wx-stat-val { font-size: 1.15rem !important; }
          .midu-search .midu-wx-stat-lbl { font-size: .8rem !important; }
        }
        @media (max-width: 900px) { .midu-search .midu-sresult { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
        @media (max-width: 560px) { .midu-search .midu-sresult { grid-template-columns: 1fr; } }
        /* En MÓVIL los resultados inline se adaptan por completo a su contenido (p. ej. las tarjetas del clima):
           sin alto máximo ni scroll interno; si hace falta, hace scroll la página entera. */
        @media (max-width: 640px) {
          .midu-search .midu-sresult { max-height: none !important; overflow-y: visible !important; }
          /* Los nombres de los resultados se leen completos (varias líneas) en vez de recortarse con "…". */
          .midu-search .midu-app-nm { white-space: normal; overflow: visible; overflow-wrap: anywhere; }
        }
        /* Encabezados de sección como TARJETAS (caja de glifo + barra de título), al estilo de las tarjetas
           de la agenda. El glifo por sección lo inyecta el customJS (span.midu-group-glyph) por nombre,
           porque mezclan FA/MDI/PUA y el `icon` nativo de gethomepage solo acepta nombres. Niveles por
           profundidad de anidación del roadmap:
             H2 Servicios  = capa madre (sin .subgroup)         -> teal     #66981a
             H3 capas      = .subgroup no anidada en otra        -> amarillo #d79921
             H4 subcapas   = .subgroup dentro de otra .subgroup  -> azul     #458588
           Fuente DaddyTimeMono; tamaño ~ al título de las tarjetas de la agenda; glifo en fuente Nerd. */
        button.group:has(> .service-group-name) {
          gap: 8px !important; align-items: stretch !important; margin-bottom: 6px !important; position: relative !important;
        }
        /* Ocultamos el chevron svg nativo de gethomepage y usamos EL MISMO triángulo (▾) que las tarjetas de
           la Agenda, para que todos los indicadores de plegado se vean igual. El ▾ va dentro de la barra del
           título (::after), que así llega hasta el borde (1378) alineada con las barras de la Agenda. La
           rotación la maneja customJS marcando .midu-collapsed en el botón según el estado real de gethomepage. */
        button.group:has(> .service-group-name) > svg { display: none !important; }
        .service-group-name {
          /* Mismo tipo y tamaño que el título de las tarjetas de la agenda (ShureTechMono ~19px). */
          font-family: "ShureTechMono Nerd Font", ui-monospace, monospace !important;
          letter-spacing: .02em; font-weight: 500 !important; font-size: 1.2rem !important;
          flex: 1 1 auto !important; display: flex !important; align-items: center !important;
          position: relative !important;
          padding: 8px 14px !important; border-radius: 12px !important;
          background: var(--btn-bg) !important; border: 1px solid var(--glass-edge) !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          backdrop-filter: blur(6px) !important;
        }
        /* Caja del glifo = misma que el ícono de las tarjetas de la agenda (64px). Al medir 64 (y no 48) el
           título se corre a la misma x que el de la agenda, quedando alineados. align-self:center la mantiene
           cuadrada aunque la barra de título estire la fila. */
        .midu-group-glyph {
          flex: 0 0 auto !important; align-self: center !important;
          display: grid !important; place-items: center !important;
          width: 64px !important; height: 64px !important; border-radius: 12px !important;
          background: var(--btn-bg) !important; border: 1px solid var(--glass-edge) !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          backdrop-filter: blur(6px) !important;
        }
        /* Glifo interno (lo centra centerIco por su tinta, dejando la caja quieta). Compartido por los
           encabezados de sección y las tarjetas de la agenda. */
        .midu-glyph-ink {
          font-family: "ShureTechMono Nerd Font", "ProFont IIx Nerd Font", ui-monospace, monospace !important;
          font-size: 2rem !important; line-height: 1 !important; color: var(--gfg) !important;
        }
        /* Agenda (y EuroOffice): ocultamos el ícono nativo y centramos nuestro glifo Nerd en su caja. */
        #cal-agenda .service-icon, #cal-mes .service-icon, #clima-8d .service-icon, #svc-eurooffice .service-icon {
          display: grid !important; place-items: center !important;
        }
        #cal-agenda .service-icon > :not(.midu-glyph-ink),
        #cal-mes .service-icon > :not(.midu-glyph-ink),
        #clima-8d .service-icon > :not(.midu-glyph-ink),
        #svc-eurooffice .service-icon > :not(.midu-glyph-ink) { display: none !important; }

        /* (Todas las categorías son ahora listas planas de servicios: ya no hay subcategorías anidadas, así que
           cada una usa la rejilla compacta de tarjetas de más abajo, igual que el resto.) */

        /* ===== Plegado de Servicios: las categorías viven en un contenedor flex-wrap, para que una categoría
           RECOGIDA (solo su cabecera) se vuelva una tarjeta compacta y varias quepan por fila (3 en escritorio,
           2 en tablet, 1 en móvil), mientras que una categoría DESPLEGADA ocupa su propia fila completa
           (cabecera + servicios). Trabajamos sobre el contenedor de categorías (el div que contiene directamente
           las .subgroup), que SÍ es modificable por CSS, y no sobre el panel plegable (clase Tailwind block!, que
           no se puede tocar por CSS). El contenedor de categorías lo ponemos flex-wrap por JS (layoutServicios),
           porque puede ser el panel block! o un wrapper intermedio; el estilo inline gana en ambos casos. El
           chevron de Servicios pliega/expande TODAS a la vez (customJS). ===== */
        /* Categoría recogida = tarjeta compacta (1/3 en escritorio). */
        .services-group.subgroup:has(> button[aria-expanded="false"]) {
          flex: 0 0 calc(33.333% - 7px) !important; max-width: calc(33.333% - 7px) !important;
        }
        /* Categoría desplegada: su ancho = nº de servicios (--n) en columnas, es decir n/7 del total (3 servicios
           -> hasta la 3.ª columna, 7 -> toda la pantalla). Así varias categorías estrechas pueden compartir fila.
           En tablet/móvil ocupa el ancho completo (la rejilla interna se cae a 4/3 por fila). */
        .services-group.subgroup:has(> button[aria-expanded="true"]) {
          flex: 0 1 calc(var(--n, 7) / 7 * 100% - 10px) !important; max-width: 100% !important;
        }
        @media (max-width: 1399px) {
          .services-group.subgroup:has(> button[aria-expanded="true"]) {
            flex-basis: 100% !important;
          }
        }
        @media (min-width: 900px) and (max-width: 1399px) {
          .services-group.subgroup:has(> button[aria-expanded="false"]) {
            flex-basis: calc(50% - 5px) !important; max-width: calc(50% - 5px) !important;
          }
        }
        @media (max-width: 899px) {
          .services-group.subgroup:has(> button[aria-expanded="false"]) {
            flex-basis: 100% !important; max-width: 100% !important;
          }
        }

        /* ===== Chevron (▾, el mismo de la Agenda) en todas las secciones plegables (Servicios y cada categoría). ===== */
        .service-group-name::after {
          content: "\25BE"; position: absolute; right: 12px; top: 50%;
          transform: translateY(-50%);
          font-size: 11px; line-height: 1; color: var(--g-peach); opacity: .6;
          transition: transform .2s ease; pointer-events: none;
        }
        /* Abierta = ▴ (rotado 180, como la Agenda); recogida = ▾. midu-collapsed lo pone customJS. */
        button.group:not(.midu-collapsed) > .service-group-name::after { transform: translateY(-50%) rotate(180deg); }

        /* Mismo color que las tarjetas de la agenda (gfg), uniforme en todas las secciones (glifo + título). */
        .service-group-name, .midu-group-glyph { color: var(--gfg) !important; }

        /* Sin cajón de sección ni cajón de tarjeta: los contenedores quedan transparentes. */
        .services-group, .services-list, .service-card {
          background: transparent !important;
          border: none !important;
          box-shadow: none !important;
          backdrop-filter: none !important;
        }
        /* Sin separadores entre secciones (los quitamos a petición); conservamos solo la separación vertical. */
        .services-group {
          padding-bottom: 10px !important; margin-bottom: 10px !important;
        }
        /* La tarjeta va a los bordes de su celda (sin inset), para ocupar el mismo ancho que el título de
           sección y el buscador. El título (icono + texto) y los widgets que cuelgan debajo siguen
           compartiendo la misma caja porque ambos arrancan en el borde de .service-card. El LED va
           anclado a la caja de borde de .service-card. */
        .service-card { padding: 0 !important; overflow: visible !important; margin-right: 0 !important; }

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
        /* Títulos más grandes en las tarjetas de la agenda, el pronóstico y el calendario. */
        #cal-agenda .service-name, #clima-8d .service-name, #cal-mes .service-name {
          font-size: 1.2em !important; line-height: 1.15 !important;
        }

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
          top: 8px !important; right: 8px !important; left: auto !important; margin: 0 !important;
          gap: 4px !important; z-index: 20 !important;
          background: transparent !important; padding: 0 !important; border: none !important; box-shadow: none !important;
        }
        /* El estado (siteMonitor) es, en el DOM, el texto de latencia dentro de una caja
           (.service-tag > .site-monitor-status > div). Todas las insignias son esta MISMA estructura, así que se
           unifican con una sola regla: reseteamos la insignia exterior (.service-tag), convertimos la caja
           (.site-monitor-status) en un CÍRCULO y su texto en un PUNTO (9px) centrado. */
        .service-tag {
          background: transparent !important; border: none !important; box-shadow: none !important; padding: 0 !important;
        }
        .site-monitor-status, .ping-status, .docker-status {
          width: 22px !important; height: 22px !important; min-width: 22px !important; border-radius: 50% !important;
          display: flex !important; align-items: center !important; justify-content: center !important;
          background: var(--btn-bg) !important; border: 1px solid var(--glass-edge) !important;
          box-shadow: 2px 2px 4px var(--glass-shadow), -2px -2px 4px var(--glass-hi) !important;
          padding: 0 !important; overflow: visible !important;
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
        /* Al desplegar NO hay contenedor exterior: el bloque del widget es transparente (sin fondo, borde ni
           sombra) y cada tarjeta interna de datos lleva el vidrio hundido. Igual que la agenda/el pronóstico.
           Excepción: el calendario es un panel único (ver más abajo). */
        .service-card.expanded > :not(.service-title):not(.service-tags) {
          max-height: 480px !important; opacity: 1 !important;
          margin-top: 12px !important;
          padding: 0 !important;
          background: transparent !important;
          border: none !important;
          box-shadow: none !important;
          backdrop-filter: none !important;
        }
        /* Las cajas de datos internas de los widgets quedan PLANAS (sin vidrio propio): el vidrio lo pone ahora
           la tarjeta unificada del servicio (más abajo). Solo conservamos esquinas suaves. EXCLUIMOS la lista
           de la Agenda (:not(:has(#cal-mes))): el calendario pinta sus puntos de actividad con clases de color
           nativas (bg-amber-500, bg-teal-500, …) sobre elementos rounded-sm, y este aplanado los dejaba
           transparentes. La agenda y el pronóstico de esa lista no usan cajas rounded de Tailwind, así que no
           pierden nada. */
        .services-list:not(:has(#cal-mes)) .service-card.expanded > :not(.service-title):not(.service-tags) [class*="rounded"] {
          border-radius: 10px !important;
          background: transparent !important;
          border: none !important;
          box-shadow: none !important;
          backdrop-filter: none !important;
        }
        /* Todos los widgets de servicio usan la misma fuente de código que los demás (ProFont IIx), salvo
           los glifos (clima), que conservan la suya. */
        .service-card.expanded > :not(.service-title):not(.service-tags) *:not([class*="glyph"]) {
          font-family: "ProFont IIx Nerd Font", ui-monospace, monospace !important;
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

        /* ======== Tarjetas unificadas de servicio (todas las secciones SALVO Agenda, excluida con
           :not(:has(#cal-mes))) ========
           Una tarjeta de vidrio hundido por servicio, en grilla 4/2/1, con el ícono grande arriba, nombre +
           descripción centrados, los datos del widget en línea (siempre visibles) y, al pie, una fila de
           accesos rápidos (glifos). La Agenda conserva su diseño propio. */
        /* minmax(0, 1fr): columnas SIEMPRE iguales (sin que el contenido ancho de una tarjeta ensanche su
           columna); así las 4 tarjetas miden lo mismo de ancho. */
        /* :where() baja la especificidad del filtro de agenda a cero: sin esto, el #cal-mes (un id) le
           ganaría a las reglas de aplanado (display:contents, solo clases) de las capas con subcategoría, y
           los ul.services-list internos quedarían como rejillas propias (íconos apilados). Con :where la
           regla pesa como una sola clase y el aplanado gana. */
        /* flex-wrap (no grid): así cada tarjeta expandida puede tomar SOLO el ancho que necesita y empujar a las
           demás, y cada categoría ocupa tantas columnas como servicios tenga. --n = nº de servicios de la
           categoría (lo fija el JS sizeCategories); en escritorio cada tarjeta mide 1/n del ancho de la categoría
           (= 1/7 del total, porque la categoría mide n/7). En tablet/móvil se cae a 4/3 tarjetas por fila. */
        .services-list:where(:not(:has(#cal-mes))) {
          /* flex-direction:row es imprescindible: el ul trae la clase Tailwind flex-col (columna), que sin esto
             apilaría los servicios verticalmente. */
          display: flex !important; flex-direction: row !important; flex-wrap: wrap !important;
          gap: 10px !important; align-items: flex-start !important;
        }
        .services-list:not(:has(#cal-mes)) > * {
          height: auto !important; align-self: flex-start !important;
          flex: 0 0 calc((100% - (var(--n, 7) - 1) * 10px) / var(--n, 7)) !important;
          min-width: 0 !important;
        }
        @media (max-width: 1399px) { .services-list:not(:has(#cal-mes)) > * { flex-basis: calc((100% - 30px) / 4) !important; } }
        @media (max-width: 899px)  { .services-list:not(:has(#cal-mes)) > * { flex-basis: calc((100% - 20px) / 3) !important; } }
        /* Tarjeta compacta: columna, sin caja propia (el ícono y el nombre traen la suya). */
        .services-list:not(:has(#cal-mes)) .service-card {
          display: flex !important; flex-direction: column !important; align-items: center !important;
          gap: 8px !important; padding: 6px 4px !important; height: auto !important; position: relative !important;
          font-family: "ProFont IIx Nerd Font", ui-monospace, monospace !important;
          background: transparent !important; border: none !important; box-shadow: none !important; backdrop-filter: none !important;
        }
        /* Título en columna: icono grande arriba, nombre y descripción centrados. */
        .services-list:not(:has(#cal-mes)) .service-title {
          flex-direction: column !important; align-items: center !important; text-align: center !important;
          gap: 6px !important; width: 100% !important; padding: 0 !important;
        }
        .services-list:not(:has(#cal-mes)) .service-name,
        .services-list:not(:has(#cal-mes)) .service-description { text-align: center !important; }
        /* Nombre = botón con efecto POP (vidrio emergente); al pulsarlo despliega/pliega la tarjeta. */
        .services-list:not(:has(#cal-mes)) .service-title-text {
          width: 100% !important; display: flex !important; justify-content: center !important; align-items: center !important;
          cursor: pointer !important; border-radius: 10px !important; padding: 8px 12px !important;
          background: var(--btn-bg) !important; border: 1px solid var(--glass-edge) !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          transition: transform .12s ease, box-shadow .12s ease, color .15s ease !important;
        }
        @media (hover: hover) {
          .services-list:not(:has(#cal-mes)) .service-title-text:hover {
            transform: translateY(-2px) !important; color: var(--g-peach) !important;
            box-shadow: 6px 6px 10px var(--glass-shadow), -6px -6px 10px var(--glass-hi) !important;
          }
        }
        .services-list:not(:has(#cal-mes)) .service-title-text:active {
          transform: translateY(0) !important;
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi) !important;
        }
        /* Descripción SIEMPRE oculta. */
        .services-list:not(:has(#cal-mes)) .service-description { display: none !important; }
        .services-list:not(:has(#cal-mes)) .service-icon {
          width: 64px !important; min-width: 64px !important; height: 64px !important; padding: 8px !important;
        }
        /* Por DEFECTO ocultos (LED, glifos de enlaces, datos y widgets); se despliegan apilados en columna al
           pulsar el nombre (.expanded). El LED pasa a flujo (static, gethomepage lo pone absolute en la esquina)
           para apilarse con el resto en lugar de flotar sobre el ícono. */
        .services-list:not(:has(#cal-mes)) .service-card > :not(.service-title) {
          max-height: 0 !important; opacity: 0 !important; overflow: hidden !important;
          position: static !important; width: 100% !important; margin: 0 !important; padding: 0 !important;
          background: transparent !important; border: none !important; box-shadow: none !important; backdrop-filter: none !important;
          display: flex !important; flex-direction: column !important; align-items: center !important; gap: 6px !important;
          transition: max-height .25s ease, opacity .2s ease !important;
        }
        .services-list:not(:has(#cal-mes)) .service-card.expanded > :not(.service-title) {
          max-height: 480px !important; opacity: 1 !important; overflow: visible !important; margin-top: 6px !important;
        }
        /* EXPANDIDA (al pulsar el nombre): el ELEMENTO (li) toma SOLO el ancho de su contenido (width:max-content),
           así desplaza lateralmente a las tarjetas siguientes (se quedan en la misma fila mientras quepan) y les
           deja espacio, en vez de reservar columnas de más. La tarjeta recupera el formato amplio: contenedor
           hundido con ícono + nombre + descripción + widgets a la izquierda y los glifos de URL en columna a la
           derecha, ajustado al contenido. */
        .services-list:not(:has(#cal-mes)) > *:has(.service-card.expanded) {
          flex: 0 1 auto !important; width: auto !important; max-width: 100% !important;
        }
        .services-list:not(:has(#cal-mes)) .service-card.expanded {
          width: max-content !important; max-width: 100% !important; position: relative !important;
          display: grid !important;
          grid-template-columns: auto auto !important;
          grid-template-areas: "title links" "data links" !important;
          align-items: center !important; gap: 8px 24px !important;
          padding: 48px 16px 16px !important; border-radius: 14px !important;   /* padding-top = zona del LED */
          background: var(--ev-bg) !important; border: 1px solid var(--glass-edge) !important;
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi) !important;
          backdrop-filter: blur(6px) !important;
        }
        /* En MÓVIL la tarjeta expandida ocupa el ancho completo (una por fila), como estaba bien. */
        @media (max-width: 899px) {
          .services-list:not(:has(#cal-mes)) > *:has(.service-card.expanded) { flex-basis: 100% !important; width: 100% !important; }
          .services-list:not(:has(#cal-mes)) .service-card.expanded { width: 100% !important; grid-template-columns: 1fr auto !important; }
        }
        /* Columna izquierda: ícono arriba, nombre + descripción debajo, todo CENTRADO (como antes). */
        .services-list:not(:has(#cal-mes)) .service-card.expanded .service-title {
          grid-area: title !important; flex-direction: column !important; align-items: center !important;
          justify-content: center !important; text-align: center !important; gap: 8px !important; width: 100% !important;
        }
        .services-list:not(:has(#cal-mes)) .service-card.expanded .service-title-text {
          width: auto !important; max-width: 100% !important; flex-direction: column !important;
          align-items: center !important; justify-content: center !important;
        }
        .services-list:not(:has(#cal-mes)) .service-card.expanded .service-name { text-align: center !important; }
        /* La descripción aparece DEBAJO del ícono (dentro del botón del nombre), centrada. */
        .services-list:not(:has(#cal-mes)) .service-card.expanded .service-description {
          display: block !important; color: var(--gmuted) !important; text-align: center !important;
        }
        /* Widgets/datos debajo del título, centrados. */
        .services-list:not(:has(#cal-mes)) .service-card.expanded > :not(.service-title):not(.service-tags):not(.midu-links) {
          grid-area: data !important; width: 100% !important; align-items: center !important;
        }
        /* Glifos de URL: columna a la derecha, centrada verticalmente. */
        .services-list:not(:has(#cal-mes)) .service-card.expanded .midu-links {
          grid-area: links !important; flex-direction: column !important; flex-wrap: nowrap !important;
          justify-content: center !important; align-self: center !important; margin: 0 !important;
        }
        /* LED del exporter en la esquina superior derecha; el padding-top de 48px es su zona de seguridad y
           lo separa de los glifos de URL. */
        .services-list:not(:has(#cal-mes)) .service-card.expanded .service-tags {
          position: absolute !important; top: 12px !important; right: 16px !important;
        }
        /* Sin chevron: el estado plegado/desplegado lo da el propio botón del nombre. */
        .services-list:not(:has(#cal-mes)) .service-title-text::after { display: none !important; }
        /* Accesos rápidos (glifos): botones circulares que "emergen". display:flex explícito (se crea por JS,
           no pasa por setHTML, así que su display no lo fija el mapa DISP) y gap real entre glifos. */
        .midu-links { display: flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 10px; margin-top: 4px; }
        .midu-link {
          width: 41px; height: 41px; align-items: center; justify-content: center; border-radius: 50%;
          color: var(--gfg); text-decoration: none;
          background: var(--btn-bg); border: 1px solid var(--glass-edge);
          box-shadow: 2px 2px 4px var(--glass-shadow), -2px -2px 4px var(--glass-hi);
          transition: color .15s ease, box-shadow .12s ease, transform .15s ease;
        }
        .midu-link:hover { color: var(--g-peach); transform: translateY(-1px); }
        .midu-link:active { box-shadow: inset 2px 2px 4px var(--glass-shadow), inset -2px -2px 4px var(--glass-hi); transform: none; }
        .midu-link-glyph { font-family: "ShureTechMono Nerd Font", "ProFont IIx Nerd Font", ui-monospace, monospace; font-size: 1.26rem; line-height: 1; }

        /* INFO (datos del widget) = 3 tarjetas INDIVIDUALES apiladas, cada una con el dato + la descripción en
           la MISMA LÍNEA y con efecto HUNDIDO. El contenedor es una grilla de una columna max-content centrada:
           todas las tarjetas de dato toman el ancho de la MÁS GRANDE entre ellas y el grupo queda CENTRADO con
           el resto (icono + descripción). */
        .services-list:not(:has(#cal-mes)) .service-card.midu-has-data > :not(.service-title):not(.service-tags):not(.midu-links) {
          display: grid !important; grid-auto-flow: row !important; grid-template-columns: max-content !important;
          justify-content: center !important; gap: 6px !important; width: 100% !important;
          background: transparent !important; border: none !important; box-shadow: none !important; padding: 0 !important;
        }
        /* Acotado al CONTENEDOR DE DATOS (> :not(title):not(tags):not(links)): así NO agarra el LED, cuya
           insignia .site-monitor-status también contiene "rounded" (rounded-b-[3px]) y se pintaba como tarjeta
           de dato en las tarjetas con info. */
        .services-list:not(:has(#cal-mes)) .service-card.midu-has-data > :not(.service-title):not(.service-tags):not(.midu-links) [class*="rounded"] {
          display: flex !important; flex-direction: row !important; align-items: baseline !important; justify-content: flex-start !important;
          gap: 6px !important; white-space: nowrap !important;
          padding: 5px 10px !important; border-radius: 10px !important;
          background: var(--ev-bg) !important; border: 1px solid var(--glass-edge) !important;
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi) !important;
        }
        /* La etiqueta (último hijo de cada tarjeta de dato): Mayúscula inicial y el resto en minúscula. */
        .services-list:not(:has(#cal-mes)) .service-card.midu-has-data > :not(.service-title):not(.service-tags):not(.midu-links) [class*="rounded"] > :last-child { text-transform: lowercase !important; }
        .services-list:not(:has(#cal-mes)) .service-card.midu-has-data > :not(.service-title):not(.service-tags):not(.midu-links) [class*="rounded"] > :last-child::first-letter { text-transform: uppercase !important; }

        /* Tarjetas CON enlaces: a la IZQUIERDA icono + nombre + descripción + info (en columna); a la DERECHA,
           pegados al margen, los glifos en columna. Ambos bloques centrados verticalmente (align-content), así
           la tarjeta queda equilibrada aunque un lado sea más alto que el otro. */
        /* col1 = 1fr: el bloque izquierdo (icono + descripción + info) OCUPA todo el espacio disponible hasta
           el gap y la columna de glifos; si el contenido es ancho, se envuelve en vez de empujar los glifos
           fuera de la tarjeta. Filas: dos espaciadores 1fr arriba/abajo centran VERTICALMENTE el icono +
           descripción + info; los glifos (columna derecha) abarcan toda la altura y se centran también. */
        /* (Diseño compacto) Ya no usamos la grilla lateral para las tarjetas con enlaces: en el nuevo modelo
           el ícono y el nombre van arriba, y al desplegar el LED, los datos y los glifos de enlace se apilan en
           columna bajo el nombre (reglas de arriba). */

        /* Tarjetas SIN enlaces (solo icono + descripción, o con info pero sin enlaces): centrado horizontal y
           vertical. */
        .services-list:not(:has(#cal-mes)) .service-card:not(.midu-has-links) {
          justify-content: center !important;
        }

        /* Los tres (calendario, próximos eventos, pronóstico) son plegables (chevron + animación). Próximos
           eventos y pronóstico arrancan ABIERTOS; el calendario, cerrado (customJS añade .expanded una sola
           vez al cargar a los dos primeros). A la vista mensual y la agenda les damos más altura máxima que
           al resto porque son más altas que un widget de lista. */
        #cal-mes .service-card.expanded > :not(.service-title):not(.service-tags),
        #cal-agenda .service-card.expanded > :not(.service-title):not(.service-tags),
        #clima-8d .service-card.expanded > :not(.service-title):not(.service-tags) {
          /* Alto suficiente para 12 eventos revelados o el pronóstico con los 6 días abiertos, sin recortar ni
             que el contenido se solape con el widget siguiente. */
          max-height: 2600px !important;
        }
        /* El calendario es un panel único (la cuadrícula del mes): el vidrio hundido va en el CONTENEDOR y
           dentro se conserva la visualización nativa (puntos de color, celdas, eventos del día con su color
           de calendario), porque sus elementos quedaron fuera de la regla de tarjetas internas de arriba. */
        #cal-mes .service-card.expanded > :not(.service-title):not(.service-tags) {
          background: var(--ev-bg) !important;
          backdrop-filter: blur(6px) !important;
          border: 1px solid var(--glass-edge) !important;
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi) !important;
          padding: 8px !important;
        }
        /* En desktop/tablet la Agenda usa multicolumna: col1 = próximos eventos; col2 = pronóstico + calendario
           apilados sin hueco (break-before: column fuerza que la 2ª columna empiece en el calendario; el pronóstico
           queda arriba en col1... según el orden de render). break-inside: avoid mantiene cada widget entero. En
           móvil (<768) se mantiene la pila de una columna. */
        @media (min-width: 768px) {
          .services-list:has(#cal-mes) {
            display: block !important; columns: 2 !important; column-gap: 8px !important;
          }
          .services-list:has(#cal-mes) > * { break-inside: avoid; margin-bottom: 8px; }
          #cal-mes { break-before: column !important; }
        }
        /* La agenda NO lleva el recuadro del widget desplegable (fondo de gethomepage + relieve hundido +
           padding): cada evento es su propia tarjeta de vidrio, sin contenedor que las agrupe. */
        #cal-agenda .service-card.expanded > :not(.service-title):not(.service-tags),
        #clima-8d .service-card.expanded > :not(.service-title):not(.service-tags) {
          background: transparent !important;
          box-shadow: none !important;
          border: none !important;
          backdrop-filter: none !important;
          /* Al estar desplegado usamos overflow:visible: las sombras de las tarjetas internas se ven sin
             necesidad del margen negativo que antes hacía sobresalir el contenedor 12px por la derecha (y lo
             desalineaba del calendario y de las secciones). Sin margen horizontal, el borde cae en la misma x
             que el resto; el padding-top da la separación con el título. */
          overflow: visible !important;
          padding: 12px 0 0 0 !important;
          margin: 0 !important;
          max-width: none !important; width: auto !important;
        }

        /* Sin efecto de hover en el contenedor de estos dos (se conserva el de :active y el plegado). */
        #cal-mes .service-icon:hover, #cal-mes .service-title-text:hover,
        #cal-agenda .service-icon:hover, #cal-agenda .service-title-text:hover {
          transform: none !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
        }

        /* Fechas de la vista mensual (span.w-12) en una línea y con ANCHO FIJO. */
        #cal-mes span.w-12 {
          white-space: nowrap !important; width: 3.2rem !important; min-width: 3.2rem !important; flex: none !important;
        }
        /* Eventos del día: 15% más grandes. Cada evento es la fila que contiene su fecha (span.w-12) como
           hijo directo; :has la selecciona sin agrandar los números de la cuadrícula del mes. */
        #cal-mes :has(> span.w-12) { font-size: 1.15em !important; }
        /* Evento del día (leyenda inferior del calendario, p.ej. "Holidays: Fiesta de la Inmaculada
           Concepción"): gethomepage lo trunca en una línea. Lo mostramos completo, que parta en las líneas
           que haga falta, y un poco más grande. */
        #cal-mes [class*="truncate"] {
          white-space: normal !important;
          overflow: visible !important;
          text-overflow: clip !important;
          overflow-wrap: anywhere !important;
          line-height: 1.3 !important;
          /* El texto trae h-5 (altura fija de 20px); con dos líneas desbordaba sin empujar la caja. Con
             altura automática crece y arrastra a la fila (que también tenía h-5). */
          height: auto !important;
          min-height: 0 !important;
        }
        /* La fila de cada evento de la leyenda crece a varias líneas sin montarse con la siguiente:
           altura automática, alineada arriba, con separación entre eventos. */
        #cal-mes *:has(> [class*="truncate"]) {
          height: auto !important;
          min-height: 0 !important;
          /* Centrado vertical: el led y el check quedan a media altura del nombre (equilibrado también
             cuando ocupa dos líneas). Ya no hace falta flex-start porque la fila crece con el texto. */
          align-items: center !important;
          margin-bottom: 8px !important;
          /* La fila trae text-xs; la devolvemos a la fuente base del widget para que el 0.9em del nombre
             (abajo) sea 10% menor que el RESTO del calendario (números de día, etc.), no que ese text-xs. */
          font-size: inherit !important;
        }
        /* EL CULPABLE del solapamiento: el nombre del evento va en un <div class="absolute …"> DENTRO del
           .truncate, fuera de flujo, así que no da altura (la fila quedaba a la altura del led + el check).
           Lo devolvemos al flujo (static) para que empuje la altura de su contenedor y de la fila. El tamaño
           de letra va aquí porque este div trae su propio text-xs; rem para igualar móvil y desktop. */
        #cal-mes [class*="truncate"] > div {
          position: static !important;
          white-space: normal !important;
          overflow-wrap: anywhere !important;
          /* 10% menor que el resto de la fuente del widget: em relativo a la base (la fila ya no impone su
             text-xs). Al ser relativo, se mantiene proporcional en móvil y desktop. */
          font-size: 0.9em !important;
          line-height: 1.3 !important;
        }
        /* Separación entre la fila de navegación (‹ mes año ›) y la cuadrícula del mes (días + celdas). */
        #cal-mes .pl-1.pr-1.pb-1 { margin-top: 12px !important; }

        /* Widgets propios (agenda y pronóstico) que dibuja nuestro customJS a partir de /datos/*.json.
           Heredan de la regla de plegado la caja, la fuente de código y la animación de abrir/cerrar.
           Cada fila es una grilla de columnas IGUALES (1fr) que se reparten todo el ancho disponible, con
           el contenido de cada columna alineado a la izquierda (justify-items: start). */
        .midu-widget { display: flex !important; flex-direction: column !important; gap: 4px; width: 100%; }
        .midu-row { display: grid; align-items: center; justify-items: start; gap: 8px; padding: 3px 2px; }
        .midu-row + .midu-row { border-top: 1px solid var(--glass-edge); }
        .midu-widget .midu-fecha { color: var(--gmuted); white-space: nowrap; }
        /* Fila de encabezados: atenuada, en negrita y con un filete debajo (sin doble línea con la 1ª fila). */
        .midu-head > * { color: var(--gmuted) !important; font-weight: 700 !important; }
        .midu-head { border-bottom: 1px solid var(--glass-edge); padding-bottom: 4px; margin-bottom: 2px; }
        .midu-head + .midu-row { border-top: none; }
        .midu-empty { color: var(--gmuted); padding: 4px 2px; }
        .midu-led {
          width: 9px; height: 9px; min-width: 9px; border-radius: 50%;
          display: inline-block; box-shadow: 0 0 6px currentColor;
        }

        /* Agenda de próximos eventos: una TARJETA por evento (sin fondo en el contenedor, cada evento es su
           tarjeta). Dentro: fecha grande | día completo + calendario (coloreado) + hora | nombre del evento
           (parte en líneas). */
        /* El contenedor no tiene fondo: cada evento es su propia tarjeta de vidrio. */
        .midu-agenda { gap: 8px !important; background: transparent !important; }
        /* Tarjeta de vidrio por evento (fondo al 50%, borde, sombra y blur, como las demás cajas de vidrio).
           fecha y meta (día+hora+calendario) de ANCHO FIJO para que el nombre del evento empiece en el mismo
           punto en todas las tarjetas. */
        .midu-agenda .midu-ev {
          display: flex; align-items: center; gap: 14px; padding: 8px 12px; border-radius: 12px;
          background: var(--ev-bg);
          border: 1px solid var(--glass-edge);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi);
          backdrop-filter: blur(6px);
        }
        .midu-agenda .midu-ev-date { display: flex; flex-direction: column; align-items: center; justify-content: center; flex: 0 0 2.8rem; line-height: 1.05; }
        .midu-agenda .midu-ev-day { font-size: 1.6245rem; font-weight: 700; color: var(--gfg); }
        .midu-agenda .midu-ev-mon { font-size: .6669rem; color: var(--gmuted); text-transform: uppercase; }
        .midu-agenda .midu-ev-meta { display: flex; flex-direction: column; align-items: flex-end; gap: 1px; flex: 0 0 auto; text-align: right; }
        .midu-agenda .midu-ev-dow { font-weight: 700; text-transform: capitalize; }
        .midu-agenda .midu-ev-time { font-size: 1.15em; font-weight: 700; color: var(--gfg); }
        .midu-agenda .midu-ev-cal { font-size: .85em; white-space: nowrap; }
        .midu-agenda .midu-ev-name { flex: 1 1 auto; min-width: 0; color: var(--gfg); white-space: normal; overflow-wrap: anywhere; padding-left: 12px; }

        /* Toda la letra de las tarjetas de los widgets de la sección Agenda, un 5% más pequeña. Esto baja el
           texto heredado y el relativo (em); los tamaños en rem (abajo) se reducen 5% uno a uno, porque rem
           no hereda el font-size del contenedor. */
        .services-list:has(#cal-mes) .service-card.expanded > :not(.service-title):not(.service-tags) {
          font-size: 0.95em !important;
        }

        /* Lista de eventos (9 visibles) y "más" (los 3 restantes, ocultos hasta pulsar el chevron). */
        .midu-agenda-list, .midu-agenda-more { flex-direction: column; gap: 8px; }
        /* Chevron (hacia abajo): ocupa el ancho del widget; revela/oculta la sección de abajo (como el pronóstico). */
        .midu-agenda-bar { align-items: center; justify-content: center; }
        .midu-agenda-chev {
          width: 100%; height: 18px; align-items: center; justify-content: center;
          color: var(--gmuted); cursor: pointer; border-radius: 4px; background: var(--glass-edge);
          font-family: "ShureTechMono Nerd Font", "ProFont IIx Nerd Font", ui-monospace, monospace;
          font-size: 1rem; line-height: 1; transition: color .15s ease, background .15s ease, transform .15s ease;
        }
        .midu-agenda-chev:hover { color: var(--g-peach); background: var(--glass-hi); }
        /* El glifo interno del chevron: solo ESTE rota (no el contenedor), por estilo (sin tocar el DOM). */
        .midu-chev-ico { line-height: 1; transition: transform .15s ease; }
        /* En móvil agrandamos el alto de los chevrones (agenda y pronóstico) para que sean fáciles de tocar. */
        @media (max-width: 640px) {
          .midu-agenda-chev, .midu-forecast .midu-agenda-chev { height: 40px !important; font-size: 1.2rem !important; }
        }

        /* Pronóstico: 8 tarjetas VERTICALES (contenido apilado) en una fila de izquierda a derecha (se
           envuelven a otra fila si no caben). Prioridad visual dentro de cada tarjeta, de arriba abajo:
           glifo del clima > máx/mín > cielo; la fecha va al final como contexto. Vidrio hundido como agenda. */
        .midu-forecast { flex-direction: row !important; flex-wrap: wrap !important; gap: 8px !important; }
        .midu-forecast .midu-fc {
          flex: 1 1 calc(16.666% - 7px); display: flex; flex-direction: column; align-items: center; text-align: center; gap: 2px;
          padding: 10px 6px; border-radius: 12px;
          background: var(--ev-bg); border: 1px solid var(--glass-edge);
          box-shadow: inset 2px 2px 5px var(--glass-shadow), inset -2px -2px 5px var(--glass-hi);
          backdrop-filter: blur(6px);
        }
        /* En pantallas reducidas las 6 no caben con holgura: pasan a 2 filas de 3 (base de 1/3 del ancho). */
        @media (max-width: 1200px) { .midu-forecast .midu-fc { flex: 1 1 calc(33.333% - 6px); } }
        /* Tamaños base de las tarjetas (agenda #clima-8d y, por defecto, el buscador): +20% respecto al tamaño
           anterior. Coinciden con el +20% que ya tenía el móvil, así que móvil y desktop quedan igualados aquí. */
        .midu-forecast .midu-fc-glyph { font-family: "ShureTechMono Nerd Font", "ProFont IIx Nerd Font", ui-monospace, monospace; font-size: 2.05rem; line-height: 1; }
        .midu-forecast .midu-fc-max { color: var(--g-peach); font-weight: 700; font-size: 1.25rem; }
        .midu-forecast .midu-fc-min { color: var(--gmuted); font-size: 1.03rem; }
        .midu-forecast .midu-fc-sky { color: var(--gfg); font-size: .82rem; white-space: normal; overflow-wrap: anywhere; }
        .midu-forecast .midu-fc-day { color: var(--gmuted); font-size: .8rem; text-transform: capitalize; }
        .midu-forecast .midu-fc-rain { color: var(--g-peach); font-size: .86rem; }
        .midu-forecast .midu-fc-precip { color: var(--gmuted); font-size: .84rem; }
        /* El chevron que revela los días ocupa toda la fila (como el carrete de la agenda); los días son una
           fila de ancho completo que se envuelve en tarjetas (se muestra/oculta con el chevron). */
        .midu-forecast .midu-agenda-bar { flex: 0 0 100% !important; margin-top: 2px; }
        .midu-forecast .midu-fc-days { flex: 0 0 100%; flex-wrap: wrap; gap: 8px; }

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

        // Plegar/desplegar SOLO al hacer clic en el título de la tarjeta (nunca dentro del widget: así el
        // calendario conserva sus acciones propias, p.ej. cargar los eventos del día). El icono conserva
        // su enlace. Además inyectamos dos widgets propios (agenda y pronóstico) leyendo /datos/*.json y
        // los dibujamos en columnas. MutationObserver porque gethomepage re-renderiza por su cuenta.
        (function () {
          function esc(s) {
            return String(s == null ? "" : s).replace(/[&<>"']/g, function (ch) {
              return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch];
            });
          }
          function hex(s) { return /^#[0-9a-fA-F]{3,8}$/.test(s || "") ? s : "#d65d0e"; }
          // Punto de quiebre estrecho (mismo que parte el pronóstico en 2 filas de 3): ahí el nombre
          // del calendario "alfabeto.digital" se abrevia a "a.d" en la agenda para no robar ancho.
          var MQ_ABBR = window.matchMedia ? window.matchMedia("(max-width: 1200px)") : { matches: false };
          // Pantallas pequeñas: en Próximos eventos el día de la semana se abrevia a 3 letras ("miércoles" -> "mié",
          // que el CSS capitaliza a "Mié") para no robar ancho en la tarjeta.
          var MQ_DOW = window.matchMedia ? window.matchMedia("(max-width: 420px)") : { matches: false };
          // innerHTML solo si cambió (evita que el propio MutationObserver entre en bucle con nuestras
          // mutaciones); guardamos la firma en una propiedad JS, no en un atributo del DOM. Forzamos display
          // en línea en cada elemento como cinturón de seguridad extra (defensivo); el display correcto ya
          // viene de las clases midu-*, que al no llevar prefijo "ad-" no las oculta ningún bloqueador.
          var DISP = {
            "midu-row": "grid", "midu-calcol": "flex", "midu-led": "inline-block",
            "midu-fecha": "block", "midu-evento": "block", "midu-desc": "block", "midu-empty": "block",
            "midu-tmax": "block", "midu-tmin": "block", "midu-glyph": "block",
            "midu-ev": "flex", "midu-ev-date": "flex", "midu-ev-meta": "flex",
            "midu-agenda-list": "flex", "midu-agenda-more": "flex", "midu-agenda-bar": "flex", "midu-agenda-chev": "flex", "midu-chev-ico": "inline-block",
            "midu-links": "flex", "midu-link": "flex",
            "midu-fc": "flex", "midu-fc-info": "flex", "midu-fc-temps": "flex", "midu-fc-days": "flex"
          };
          function setHTML(el, html) {
            if (el.__html === html) return;
            el.__html = html; el.innerHTML = html;
            el.querySelectorAll("*").forEach(function (n) {
              var d = null, cl = n.classList;
              for (var i = 0; i < cl.length; i++) { if (DISP[cl[i]] != null) { d = DISP[cl[i]]; break; } }
              if (d == null) d = (n.tagName === "B" || n.tagName === "I") ? "inline" : "block";
              n.style.setProperty("display", d, "important");
            });
          }
          // Centra un glifo Nerd Font por su caja de TINTA real (X e Y), no por su avance (que suele dejarlo
          // corrido a la derecha). actualBoundingBox* existe en Firefox. Lo comparten el buscador y los glifos
          // del clima (reloj+clima y pronóstico). Requiere line-height:1 y que el flex ya centre el avance.
          var cvx = document.createElement("canvas").getContext("2d");
          function centerIco(sp) {
            try {
              sp.style.transform = "none";
              var cs = getComputedStyle(sp);
              cvx.font = cs.fontSize + " " + cs.fontFamily;
              cvx.textBaseline = "alphabetic"; cvx.textAlign = "start";
              var ref = cvx.measureText("█");   // bloque lleno => ascenso/descenso reales de la fuente
              var m = cvx.measureText(sp.textContent);
              if (m.actualBoundingBoxRight == null) return;
              // X: centra la tinta dentro del avance (que el flex ya centra).
              var tx = (m.width - (m.actualBoundingBoxRight - m.actualBoundingBoxLeft)) / 2;
              // Y: con line-height:1 el flex centra la caja de la fuente (≈ el bloque); corregimos el desfase
              // entre el centro de la tinta del glifo y el centro de esa caja.
              var ty = ((m.actualBoundingBoxAscent - m.actualBoundingBoxDescent)
                      - (ref.actualBoundingBoxAscent - ref.actualBoundingBoxDescent)) / 2;
              sp.style.transform = "translate(" + tx.toFixed(2) + "px," + ty.toFixed(2) + "px)";
            } catch (e) {}
          }

          function tagWidgets() {
            document.querySelectorAll(".service-card").forEach(function (c) {
              var has = Array.prototype.some.call(c.children, function (x) {
                return !x.classList.contains("service-title") && !x.classList.contains("service-tags");
              });
              if (c.classList.contains("has-widget") !== has) c.classList.toggle("has-widget", has);
            });
          }
          // TODOS los widgets de servicio arrancan ABIERTOS, pero una sola vez por tarjeta (dataset): así un
          // clic del usuario puede cerrarlos sin que el refresco los vuelva a abrir. Solo las que tienen widget
          // (has-widget lo marca tagWidgets antes, en refresh); cada una se abre cuando su widget aparece.
          function openByDefault() {
            // La agenda completa (próximos eventos, pronóstico y calendario) arranca desplegada; las tarjetas
            // de servicio arrancan plegadas (se abren al pulsar el botón del nombre).
            document.querySelectorAll("#cal-agenda .service-card, #clima-8d .service-card, #cal-mes .service-card").forEach(function (c) {
              if (!c.dataset.defaultOpen) { c.dataset.defaultOpen = "1"; c.classList.add("expanded"); }
            });
          }
          // Inyecta (una vez) nuestro contenedor en una tarjeta y lo devuelve, o null si aún no existe.
          // Importante: las clases NO llevan prefijo "ad-" (midu-*), porque los bloqueadores de anuncios
          // ocultan con display:none !important (origen usuario, gana hasta a los estilos en línea) todo lo
          // que parezca publicidad por su clase (ad-widget, ad-row, ...); por eso antes no se veía nada.
          function box(sel, cls) {
            var card = document.querySelector(sel + " .service-card");
            if (!card) return null;
            var el = card.querySelector("." + cls);
            if (!el) { el = document.createElement("div"); el.className = "midu-widget " + cls; card.appendChild(el); }
            el.style.setProperty("display", "flex", "important");
            return el;
          }
          var TZ = "${cfg.timezone}";   // zona horaria de la midu para el reloj grande
          var cache = { forecast: null, agenda: null };
          var fcDaysOpen = false;   // pronóstico: ¿están revelados los 6 días? (lo alterna el chevron; persiste en la sesión)
          var agendaOpen = false;   // próximos eventos: ¿están revelados los 3 restantes? (chevron; persiste en la sesión)
          // Punto por defecto de las dos secciones plegables según el ancho, para alinear el borde inferior de las
          // columnas (próximos eventos | pronóstico): en escritorio los días del pronóstico abiertos; en tablet
          // ambos cerrados; en móvil (una sola columna) ambos abiertos.
          var MQ_TABLET = window.matchMedia ? window.matchMedia("(min-width: 768px) and (max-width: 1024px)") : { matches: false };
          var MQ_DESKTOP = window.matchMedia ? window.matchMedia("(min-width: 1025px)") : { matches: true };
          function applyFcDefaults() {
            if (MQ_DESKTOP.matches) { fcDaysOpen = true; agendaOpen = false; }
            else if (MQ_TABLET.matches) { fcDaysOpen = false; agendaOpen = false; }
            else { fcDaysOpen = true; agendaOpen = true; }
          }
          applyFcDefaults();
          // Al cruzar un breakpoint, volvemos al estado por defecto de ese ancho y re-renderizamos (renderForecast
          // y renderAgenda están declaradas como funciones, así que ya existen por hoisting).
          function onBreakpointChange() { applyFcDefaults(); renderForecast(); renderAgenda(); }
          if (MQ_TABLET.addEventListener) {
            MQ_TABLET.addEventListener("change", onBreakpointChange);
            MQ_DESKTOP.addEventListener("change", onBreakpointChange);
          }
          // Semáforo de la precipitación (mm): verde / amarillo / rojo (gruvbox). Clases globales reutilizadas por
          // los tres widgets (principal, buscador y pronóstico).
          function precipClass(mm) {
            if (mm == null) return "";
            mm = +mm;
            return (mm < 1) ? "midu-p-green" : (mm < 5) ? "midu-p-yellow" : "midu-p-red";
          }
          function renderForecast() {
            var el = box("#clima-8d", "midu-forecast"); if (!el) return;
            var fc = cache.forecast || {};
            var horas = fc.horas || [];
            var dias = (fc.dias || []).slice(1, 7);   // 6 días, desde mañana (índice 0 = hoy)
            if (!horas.length && !dias.length) { setHTML(el, '<div class="midu-empty">sin datos</div>'); return; }
            // 6 tarjetas de las próximas horas: hora, glifo, temp, prob. lluvia y precipitación.
            var hoursHTML = horas.map(function (h) {
              return '<div class="midu-fc">'
                + '<span class="midu-fc-day">' + esc(h.hora) + '</span>'
                + '<span class="midu-fc-glyph">' + esc(h.glyph) + '</span>'
                + '<span class="midu-fc-max">' + esc(h.temp) + '°</span>'
                + (h.rain != null ? '<span class="midu-fc-rain">' + esc(h.rain) + '%</span>' : "")
                + (h.precip != null ? '<span class="midu-fc-precip ' + precipClass(h.precip) + '">' + esc(h.precip) + ' mm</span>' : "")
                + '</div>';
            }).join("");
            // 6 tarjetas de los próximos días: fecha (al PRINCIPIO), glifo, tmáx, tmín, precipitación, descripción.
            var daysHTML = dias.map(function (x) {
              return '<div class="midu-fc">'
                + '<span class="midu-fc-day">' + esc(x.fecha) + '</span>'
                + '<span class="midu-fc-glyph">' + esc(x.glyph) + '</span>'
                + '<span class="midu-fc-max">' + esc(x.tmax) + '°</span>'
                + '<span class="midu-fc-min">' + esc(x.tmin) + '°</span>'
                + (x.precip != null ? '<span class="midu-fc-precip ' + precipClass(x.precip) + '">' + esc(x.precip) + ' mm</span>' : "")
                + '<span class="midu-fc-sky">' + esc(x.desc) + '</span>'
                + '</div>';
            }).join("");
            // Los días arrancan ocultos; un chevron (como el de la agenda) los revela. El estado persiste entre refrescos.
            // El glifo va en un span interno que SOLO rotamos por estilo (no tocamos su texto): cambiar textContent
            // dispararía el MutationObserver y entraría en bucle con el re-render.
            var bar = daysHTML ? '<div class="midu-agenda-bar midu-fc-bar"><span class="midu-agenda-chev midu-fc-chev"><span class="midu-chev-ico">\u{F0140}</span></span></div>' : "";
            setHTML(el, hoursHTML + bar + '<div class="midu-fc-days">' + daysHTML + '</div>');
            el.querySelectorAll(".midu-fc-glyph").forEach(centerIco);   // centra el glifo por su tinta (no por el avance)
            var daysEl = el.querySelector(".midu-fc-days");
            var chev = el.querySelector(".midu-fc-chev");
            var chevIco = el.querySelector(".midu-fc-chev .midu-chev-ico");
            function applyFcOpen() {
              if (daysEl) daysEl.style.setProperty("display", fcDaysOpen ? "flex" : "none", "important");
              if (chevIco) chevIco.style.transform = fcDaysOpen ? "rotate(180deg)" : "none";   // arriba cuando está abierto
            }
            if (chev) chev.onclick = function () { fcDaysOpen = !fcDaysOpen; applyFcOpen(); };
            applyFcOpen();
          }
          function renderAgenda() {
            var el = box("#cal-agenda", "midu-agenda"); if (!el) return;
            var it = cache.agenda;
            if (!it || !it.length) { setHTML(el, '<div class="midu-empty">sin eventos próximos</div>'); return; }
            var VIS = 9;   // se ven 9 eventos; el chevron revela los 3 restantes (hasta 12), ocultos por defecto.
            function card(x) {
              var c = hex(x.color);
              var hora = x.hora ? '<span class="midu-ev-time">' + esc(x.hora) + '</span>' : "";
              // En pantallas estrechas abreviamos "alfabeto.digital" a "a.d" (el único nombre largo).
              var cal = (x.calendario === "alfabeto.digital" && MQ_ABBR.matches) ? "a.d" : x.calendario;
              // En pantallas pequeñas, el día de la semana abreviado a 3 letras.
              var dow = MQ_DOW.matches ? (x.dow || "").slice(0, 3) : x.dow;
              return '<div class="midu-ev">'
                + '<div class="midu-ev-date"><span class="midu-ev-day">' + esc(x.dia) + '</span><span class="midu-ev-mon">' + esc(x.mes) + '</span></div>'
                + '<div class="midu-ev-meta"><span class="midu-ev-dow">' + esc(dow) + '</span>'
                + hora
                + '<span class="midu-ev-cal" style="color:' + c + '">' + esc(cal) + '</span></div>'
                + '<div class="midu-ev-name">' + esc(x.evento) + '</div>'
                + '</div>';
            }
            var first = it.slice(0, VIS).map(card).join("");
            var rest = it.slice(VIS).map(card).join("");
            // Los eventos restantes arrancan ocultos; un chevron (como el del pronóstico) los revela debajo. El glifo
            // va en un span interno que solo rotamos por estilo (cambiar textContent dispararía el MutationObserver).
            var bar = rest ? '<div class="midu-agenda-bar"><span class="midu-agenda-chev"><span class="midu-chev-ico">\u{F0140}</span></span></div>' : "";
            setHTML(el, '<div class="midu-agenda-list">' + first + '</div>' + bar + '<div class="midu-agenda-more">' + rest + '</div>');
            // Igualar el ancho de la columna meta (día+hora+calendario) a la más ancha, para que la fecha y
            // el nombre queden alineados entre tarjetas. Cambiar width inline no dispara el MutationObserver.
            var metas = el.querySelectorAll(".midu-ev-meta"), mw = 0;
            metas.forEach(function (m) { m.style.width = "auto"; });
            metas.forEach(function (m) { if (m.offsetWidth > mw) mw = m.offsetWidth; });
            metas.forEach(function (m) { m.style.width = mw + "px"; });
            var moreEl = el.querySelector(".midu-agenda-more");
            var chev = el.querySelector(".midu-agenda-chev");
            var chevIco = el.querySelector(".midu-agenda-chev .midu-chev-ico");
            function applyAgendaOpen() {
              if (moreEl) moreEl.style.setProperty("display", agendaOpen ? "flex" : "none", "important");
              if (chevIco) chevIco.style.transform = agendaOpen ? "rotate(180deg)" : "none";   // arriba cuando está abierto
            }
            if (chev) chev.onclick = function () { agendaOpen = !agendaOpen; applyAgendaOpen(); };
            applyAgendaOpen();
          }
          // Bloque reloj + clima bajo el buscador (#midu-dtw), estilo widget de clima: clima actual +
          // hora grande + fecha completa + próximas 6 horas. La hora/fecha salen del reloj local (TZ de la
          // midu); el clima, de /datos/forecast.json. Guardamos la firma en __html para no reentrar en el
          // MutationObserver (igual que setHTML) y no usamos setHTML aquí porque forzaría display block.
          function renderWeatherClock() {
            var dtw = document.querySelector("#midu-dtw");
            if (!dtw) return;
            var now = new Date(), hora, dia, fecha;
            try {
              hora  = new Intl.DateTimeFormat("es", { timeZone: TZ, hour: "2-digit", minute: "2-digit", hour12: false }).format(now);
              dia   = new Intl.DateTimeFormat("es", { timeZone: TZ, weekday: "long" }).format(now);
              fecha = new Intl.DateTimeFormat("es", { timeZone: TZ, day: "numeric", month: "long" }).format(now);
            } catch (e) {
              hora  = new Intl.DateTimeFormat("es", { hour: "2-digit", minute: "2-digit", hour12: false }).format(now);
              dia   = new Intl.DateTimeFormat("es", { weekday: "long" }).format(now);
              fecha = new Intl.DateTimeFormat("es", { day: "numeric", month: "long" }).format(now);
            }
            var fc = cache.forecast || {}, a = fc.actual, dias = fc.dias || [];
            var hoy = dias[0] || {};
            // Temperaturas de HOY (máx/mín diarias); si no hay diario, cae a la temperatura actual.
            var tmaxV = (hoy.tmax != null) ? hoy.tmax : (a ? a.temp : null);
            var tminV = hoy.tmin;
            // Fila superior: reloj + (glifo sobre temperaturas) + descripción, todo centrado verticalmente.
            var clock = "<div class='midu-wc-now'><span class='midu-wc-time'>" + esc(hora) + "</span>"
              + "<span class='midu-wc-day'>" + esc(dia) + "</span>"
              + "<span class='midu-wc-date'>" + esc(fecha) + "</span></div>";
            // Fila: reloj | grupo del clima (glifo al lado de las temperaturas, descripción debajo), alineados al
            // borde inferior. La descripción se parte si es larga.
            var cc = a ? ("<div class='midu-wc-cc'><span class='midu-wc-cico'>" + esc(a.glyph) + "</span>"
              + "<div class='midu-wc-temps'>"
              + (tmaxV != null ? "<span class='midu-wc-tmax'>" + esc(tmaxV) + "°</span>" : "")
              + (tminV != null ? "<span class='midu-wc-tmin'>" + esc(tminV) + "°</span>" : "")
              + "</div></div>") : "";
            var ctg = a ? ("<div class='midu-wc-ctg'>" + cc
              + "<span class='midu-wc-cdesc'>" + esc(a.desc) + "</span></div>") : "";
            var weather = "<div class='midu-wc-weather'>" + clock + ctg + "</div>";
            // Métricas (como el widget del buscador): prob. lluvia, precipitación, sensación, humedad, viento.
            function wstat(g, val, label, cls) {
              return (val == null) ? "" : "<div class='midu-wc-stat'><span class='midu-wc-stat-ico'>" + g + "</span>"
                + "<span class='midu-wc-stat-val" + (cls ? " " + cls : "") + "'>" + esc(val) + "</span><span class='midu-wc-stat-lbl'>" + label + "</span></div>";
            }
            var stats = a ? ("<div class='midu-wc-stats'>"
              + wstat("\u{F0597}", (a.rain != null ? a.rain + "%" : null), "probabilidad de lluvia")
              + wstat("\u{F0596}", (a.precip != null ? a.precip + " mm" : null), "precipitación esperada", precipClass(a.precip))
              + wstat("\u{F050F}", (a.feels != null ? a.feels + "°" : null), "sensación térmica")
              + wstat("\u{F058E}", (a.humedad != null ? a.humedad + "%" : null), "humedad relativa")
              + wstat("\u{F059D}", (a.viento != null ? a.viento + " km/h" : null), "velocidad del viento")
              + "</div>") : "";
            var html = weather + stats;
            if (dtw.__html !== html) { dtw.__html = html; dtw.innerHTML = html; }
            dtw.querySelectorAll(".midu-wc-cico, .midu-wc-stat-ico").forEach(centerIco);   // centra los glifos por su tinta (siempre, idempotente)
          }
          // Accesos rápidos (glifos) por servicio: se inyectan en una fila al pie de cada tarjeta. El mapa va
          // por el href principal de la tarjeta (único por servicio); los servicios que comparten href (los que
          // apuntan a la doc) no llevan accesos. Glifos Font Awesome (presentes en la Nerd Font), centrados.
          var QL = {
            "https://${d}": [
              { g: "", h: "https://${d}",      t: "Sitio principal" },
              { g: "", h: "https://info.${d}", t: "Base de conocimientos" }
            ],
            "https://adguard.${d}": [
              { g: "", h: "https://adguard.${d}/#logs",     t: "Registro" },
              { g: "", h: "https://adguard.${d}/#filters",  t: "Filtros" },
              { g: "", h: "https://adguard.${d}/#clients",  t: "Clientes" },
              { g: "", h: "https://adguard.${d}/#settings", t: "Ajustes" }
            ],
            "https://prometheus.${d}": [
              { g: "", h: "https://prometheus.${d}/targets", t: "Objetivos" },
              { g: "", h: "https://prometheus.${d}/alerts",  t: "Alertas" },
              { g: "", h: "https://prometheus.${d}/graph",   t: "Gráficos" }
            ],
            "https://grafana.${d}": [
              { g: "", h: "https://grafana.${d}/dashboards", t: "Tableros" },
              { g: "", h: "https://grafana.${d}/explore",    t: "Explorar" },
              { g: "", h: "https://grafana.${d}/alerting",   t: "Alertas" }
            ],
            "https://cockpit.${d}": [
              { g: "", h: "https://cockpit.${d}/system",          t: "Sistema" },
              { g: "", h: "https://cockpit.${d}/system/logs",     t: "Registros" },
              { g: "", h: "https://cockpit.${d}/system/services", t: "Servicios" },
              { g: "", h: "https://cockpit.${d}/network",         t: "Red" },
              { g: "", h: "https://cockpit.${d}/system/terminal", t: "Terminal" }
            ],
            "https://cloud.${d}": [
              { g: "", h: "https://cloud.${d}/apps/files/",                   t: "Archivos" },
              { g: "", h: "https://cloud.${d}/apps/contacts/",               t: "Contactos" },
              { g: "", h: "https://cloud.${d}/apps/integration_excalidraw/", t: "Excalidraw" },
              { g: "", h: "https://cloud.${d}/apps/forms/",                  t: "Forms" },
              { g: "", h: "https://cloud.${d}/settings/admin",               t: "Ajustes" }
            ],
            "https://git.${d}": [
              { g: "", h: "https://git.${d}/explore/repos", t: "Repositorios" },
              { g: "", h: "https://git.${d}/issues",        t: "Issues" },
              { g: "", h: "https://git.${d}/pulls",         t: "Pull requests" },
              { g: "", h: "https://git.${d}/explore",       t: "Explorar" },
              { g: "", h: "https://git.${d}/user/settings", t: "Ajustes" }
            ],
            "https://warden.${d}": [
              { g: "", h: "https://warden.${d}",                      t: "Bóveda" },
              { g: "", h: "https://warden.${d}/#/send",              t: "Enviar" },
              { g: "", h: "https://warden.${d}/#/settings/account",  t: "Ajustes" }
            ],
            "https://sync.${d}": [
              { g: "", h: "https://localhost:${toString cfg.syncthing_port}/", t: "Local" },
              { g: "", h: "https://sync.${d}",                                 t: "Remoto" }
            ],
            "https://alerts.${d}": [
              { g: "", h: "https://alerts.${d}/#/silences", t: "Silencios" }
            ]
          };
          function renderLinks() {
            document.querySelectorAll(".service-card").forEach(function (card) {
              if (card.closest("#cal-agenda, #clima-8d, #cal-mes")) return;   // la Agenda no lleva glifos
              var a = card.querySelector("a[href]"); if (!a) return;
              // Si el servicio no tiene accesos rápidos propios, le ponemos un único glifo "ir al servicio"
              // (enlace externo) hacia su URL, para que TODAS las tarjetas tengan su columna de glifos.
              var links = QL[(a.getAttribute("href") || "").replace(/\/+$/, "")]
                || [{ g: "", h: a.getAttribute("href"), t: "Ir al servicio" }];
              var row = card.querySelector(".midu-links");
              if (!row) { row = document.createElement("div"); row.className = "midu-links"; card.appendChild(row); }
              setHTML(row, links.map(function (l) {
                return '<a class="midu-link" href="' + l.h + '" target="_blank" rel="noopener" title="' + esc(l.t) + '" aria-label="' + esc(l.t) + '">'
                  + '<span class="midu-link-glyph">' + l.g + '</span></a>';
              }).join(""));
              row.querySelectorAll(".midu-link-glyph").forEach(centerIco);
            });
          }
          // Marca cada tarjeta de servicio (no Agenda) según su contenido, para elegir la distribución en CSS:
          //   midu-has-data  = tiene datos de widget (algún hijo que no es título, LED ni la fila de enlaces)
          //   midu-has-links = tiene la fila de accesos rápidos
          function tagCards() {
            document.querySelectorAll(".service-card").forEach(function (card) {
              if (card.closest("#cal-agenda, #clima-8d, #cal-mes")) return;
              var hasLinks = !!card.querySelector(".midu-links");
              var hasData = Array.prototype.some.call(card.children, function (x) {
                return !x.classList.contains("service-title") && !x.classList.contains("service-tags") && !x.classList.contains("midu-links");
              });
              card.classList.toggle("midu-has-links", hasLinks);
              card.classList.toggle("midu-has-data", hasData);
            });
          }
          // Glifo de cada sección (por nombre) como caja aparte antes del título. Van por texto en la fuente
          // Nerd (no por el `icon` nativo) porque mezclan FontAwesome, MDI y PUA (e22e). Idempotente.
          var GROUP_GLYPH = {
            "Servicios": "\u{F1D0}", "Comunicaciones": "\u{F0200}",
            "Observabilidad": "\u{F056E}", "Procesamiento": "\u{F4BC}",
            "Descubribilidad": "\u{E22E}", "Reproducibilidad": "\u{F13B7}", "Navegación": "\u{F0EC8}"
          };
          function injectGroupGlyphs() {
            document.querySelectorAll("button.group > h2.service-group-name").forEach(function (h) {
              var btn = h.parentElement;
              var name = (h.textContent || "").trim();
              // Estado de plegado para el chevron (abierto = ▴, recogido = ▾). Servicios no se pliega por su
              // cuenta (su chevron pliega/expande TODAS las categorías): su estado = "todas las categorías
              // recogidas". El resto usa aria-expanded de Headless UI.
              var collapsed;
              if (name === "Servicios") {
                var catBtns = [].slice.call(btn.parentElement.querySelectorAll(".services-group.subgroup > button.group"));
                collapsed = catBtns.length > 0 && catBtns.every(function (b) { return b.getAttribute("aria-expanded") === "false"; });
              } else {
                var exp = btn.getAttribute("aria-expanded");
                collapsed = exp !== null ? (exp === "false")
                                         : (btn.parentElement && btn.parentElement.children.length <= 1);
              }
              btn.classList.toggle("midu-collapsed", !!collapsed);
              var g = GROUP_GLYPH[name];
              if (!g) return;
              // Caja (queda quieta) + glifo interno (lo centra centerIco): si transformáramos la caja, se
              // movería toda (de ahí el corrimiento a la izquierda que se veía).
              var box = btn.querySelector(".midu-group-glyph");
              if (!box) {
                box = document.createElement("span"); box.className = "midu-group-glyph";
                var ink0 = document.createElement("span"); ink0.className = "midu-glyph-ink";
                box.appendChild(ink0); btn.insertBefore(box, h);
              }
              var ink = box.querySelector(".midu-glyph-ink");
              if (ink.textContent !== g) ink.textContent = g;
              centerIco(ink);
            });
          }
          // Glifos de las tarjetas de la agenda como texto Nerd (mismo trato que las secciones): reemplazan
          // el ícono mdi nativo con degradado por el glifo del hex pedido, centrado por su tinta.
          var AGENDA_GLYPH = { "cal-agenda": "\u{F00F0}", "cal-mes": "\u{F0E17}", "clima-8d": "\u{F0595}" };
          function setAgendaGlyphs() {
            Object.keys(AGENDA_GLYPH).forEach(function (id) {
              var card = document.getElementById(id); if (!card) return;
              var icon = card.querySelector(".service-icon"); if (!icon) return;
              var ink = icon.querySelector(".midu-glyph-ink");
              if (!ink) { ink = document.createElement("span"); ink.className = "midu-glyph-ink"; icon.appendChild(ink); }
              var g = AGENDA_GLYPH[id];
              if (ink.textContent !== g) ink.textContent = g;
              centerIco(ink);
            });
          }
          // Igual que la agenda, pero para tarjetas de servicio concretas (por id) a las que queremos un glifo
          // Nerd en vez del ícono nativo. EuroOffice usa F05F.
          var SERVICE_GLYPH = { "svc-eurooffice": "\u{F05F}" };
          function setServiceGlyphs() {
            Object.keys(SERVICE_GLYPH).forEach(function (id) {
              var card = document.getElementById(id); if (!card) return;
              var icon = card.querySelector(".service-icon"); if (!icon) return;
              var ink = icon.querySelector(".midu-glyph-ink");
              if (!ink) { ink = document.createElement("span"); ink.className = "midu-glyph-ink"; icon.appendChild(ink); }
              var g = SERVICE_GLYPH[id];
              if (ink.textContent !== g) ink.textContent = g;
              centerIco(ink);
            });
          }
          // Servicios: el contenedor directo de las categorías pasa a flex-wrap, para que las categorías recogidas
          // (tarjetas) se acomoden varias por fila y las desplegadas ocupen fila completa (el ancho por categoría
          // lo fija el CSS según aria-expanded). Lo hacemos por estilo inline porque ese contenedor puede ser el
          // panel plegable (clase block!), que el CSS no puede tocar; inline sí gana.
          // Fija --n = nº de servicios de cada categoría, para que su ancho sea n/7 y sus tarjetas 1/n (= 1/7 del
          // total). Se recalcula en cada refresco (si cambia el número de tarjetas).
          function sizeCategories() {
            document.querySelectorAll(".services-group.subgroup").forEach(function (cat) {
              var list = cat.querySelector("ul.services-list");
              var n = list ? list.querySelectorAll("li.service").length : 0;
              if (n > 0) cat.style.setProperty("--n", n);
            });
          }
          function layoutServicios() {
            var h = [].slice.call(document.querySelectorAll("button.group > h2.service-group-name"))
              .filter(function (x) { return (x.textContent || "").trim() === "Servicios"; })[0];
            if (!h) return;
            var grp = h.parentElement && h.parentElement.parentElement; if (!grp) return;
            var cat = grp.querySelector(".services-group.subgroup"); if (!cat) return;
            var wrap = cat.parentElement; if (!wrap) return;
            if (wrap.style.display !== "flex") {
              wrap.style.setProperty("display", "flex", "important");
              wrap.style.setProperty("flex-wrap", "wrap", "important");
              wrap.style.setProperty("align-items", "flex-start", "important");
              wrap.style.setProperty("gap", "10px", "important");
            }
          }
          function renderAll() { renderForecast(); renderAgenda(); renderWeatherClock(); renderLinks(); tagCards(); injectGroupGlyphs(); setAgendaGlyphs(); setServiceGlyphs(); layoutServicios(); sizeCategories(); }
          // Widget de red (latencia de ida y vuelta). Pedimos /ping (Caddy en la midu responde 204 vacío, SIN
          // Authelia ni backend), con cache desactivada, y cronometramos con performance.now().
          // Usa las MISMAS clases que los widgets de recursos de gethomepage para verse idéntico (ícono + valor +
          // etiqueta + barra). NOTA: desde el navegador se mide el viaje COMPLETO (dispositivo -> computador
          // desechable -> midu -> vuelta); no se puede aislar solo el tramo midu <-> computador desechable.
          var netTimer = null;
          function measureNet(el) {
            if (!el) return;
            var v = el.querySelector(".resource-value");
            var bar = el.querySelector(".resource-usage > div");
            var t0 = performance.now();
            fetch("/ping?_=" + Date.now(), { cache: "no-store", credentials: "same-origin" })
              .then(function () {
                var ms = Math.round(performance.now() - t0);
                if (v) v.textContent = ms + " ms";
                if (bar) bar.style.width = Math.min(100, Math.round(ms / 2)) + "%";   // 200 ms = barra llena
              })
              .catch(function () { if (v) v.textContent = "—"; if (bar) bar.style.width = "0%"; });
          }
          function buildNet() {
            var wrap = document.querySelector("#widgets-wrap"); if (!wrap) return;
            var el = wrap.querySelector(".midu-net");
            if (!el) {
              el = document.createElement("div");
              // Mismas clases que un .information-widget-resource de gethomepage + .midu-net para localizarlo.
              el.className = "flex-none flex flex-row items-center mr-3 py-1.5 information-widget-resource midu-net";
              el.innerHTML =
                "<svg viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round' height='1em' width='1em' class='text-theme-800 dark:text-theme-200 w-5 h-5 resource-icon'>"
                + "<polyline points='22 12 18 12 15 21 9 3 6 12 2 12'></polyline></svg>"
                + "<div class='flex flex-col ml-3 text-left min-w-[85px]'>"
                + "<div class='text-theme-800 dark:text-theme-200 text-xs flex flex-row justify-between gap-2'>"
                + "<div class='pl-0.5 resource-value'>…</div><div class='pr-1'>red</div></div>"
                + "<div class='mt-0.5 w-full bg-theme-800/30 rounded-full h-1 dark:bg-theme-200/20 resource-usage'>"
                + "<div class='bg-theme-800/70 h-1 rounded-full dark:bg-theme-200/50 transition-all duration-1000' style='width: 0%'></div>"
                + "</div></div>";
              wrap.appendChild(el);
            }
            if (!netTimer) {
              var tick = function () { measureNet(document.querySelector(".midu-net")); };
              tick();
              netTimer = setInterval(tick, 15000);
            }
          }
          // Orden de los widgets del sistema: cpu, ram, temp, net, almacenamiento 1, almacenamiento 2. Los nativos
          // salen en orden cpu, ram, temp, disco/, disco-almacenamiento; mandamos los dos discos al final con
          // order:1 (los demás order:0) y, como la red queda de última en el DOM pero con order:0, cae tras temp.
          // Cambiar `order` es un cambio de estilo (atributo), no de nodos: no dispara el MutationObserver.
          function reorderSysWidgets() {
            var rs = document.querySelectorAll("#widgets-wrap .information-widget-resource:not(.midu-net)");
            rs.forEach(function (el, i) { el.style.setProperty("order", (i >= 3) ? "1" : "0"); });
          }
          function fetchJSON(url, key, render) {
            fetch(url, { cache: "no-store", credentials: "same-origin" })
              .then(function (r) { return r.ok ? r.json() : null; })
              .then(function (d) { if (d) { cache[key] = d; render(); } })
              .catch(function () {});
          }
          function loadData() {
            fetchJSON("/datos/forecast.json", "forecast", function () { renderForecast(); renderWeatherClock(); });
            fetchJSON("/datos/eventos.json", "agenda", renderAgenda);
          }
          // Buscador propio: input + 4 botones. Tres redirigen la búsqueda (DuckDuckGo sin IA, duck.ai,
          // traductor SimplyTranslate) y el cuarto convierte moneda EN LÍNEA con una API FOSS sin clave
          // (fawazahmed0 currency-api, vía CDN con CORS; cubre COP y el resto de monedas). Clases midu-*
          // para que ningún bloqueador lo oculte.
          function buildSearch() {
            var host = document.querySelector("#information-widgets");
            if (!host || host.querySelector(".midu-search")) return;
            var box = document.createElement("div");
            box.className = "midu-search";
            box.innerHTML =
              '<textarea class="midu-q" rows="1" placeholder="Buscar" aria-label="Buscar"></textarea>'
              + '<div class="midu-sbtns">'
              +   '<button type="button" data-t="ddg" aria-label="Buscar (SearXNG, DuckDuckGo o servicios)"><span class="midu-ico">\u{F059F}</span></button>'
              +   '<button type="button" data-t="duckai" aria-label="duck.ai"><span class="midu-ico">\u{F06A9}</span></button>'
              +   '<button type="button" data-t="tr" aria-label="Traducir"><span class="midu-ico"></span></button>'
              +   '<button type="button" data-t="cur" aria-label="Convertir moneda"><span class="midu-ico"></span></button>'
              + '</div>'
              + '<div class="midu-sresult" hidden></div>'
              + '<textarea class="midu-q midu-q-mirror" rows="1" tabindex="-1" aria-hidden="true" readonly></textarea>';
            host.appendChild(box);
            var q = box.querySelector(".midu-q");
            var res = box.querySelector(".midu-sresult");
            function open2(u) { window.open(u, "_blank", "noopener"); }
            // El campo es un textarea que CRECE por filas: cuando el texto llega al borde (antes de los botones)
            // ajusta su alto al contenido, sumando filas según haga falta. Reseteamos a 'auto' para que también
            // encoja al borrar. Con el campo vacío medimos el texto de ayuda (placeholder), que en móvil puede ocupar
            // varias líneas: scrollHeight no lo cuenta en todos los navegadores, así que lo medimos como texto normal
            // en un campo espejo invisible del mismo ancho (sin tocar el campo real ni su historial de deshacer).
            var mirror = box.querySelector(".midu-q-mirror");
            function autoGrow() {
              var h;
              if (q.value) { q.style.height = "auto"; h = q.scrollHeight; }
              else { mirror.style.width = q.offsetWidth + "px"; mirror.value = q.placeholder; h = mirror.scrollHeight; }
              if (h) q.style.height = h + "px";
            }
            // Modo activo del buscador: "searx" (SearXNG, por defecto) y "search" (DuckDuckGo), ambos los
            // representa el botón de búsqueda (alterna entre ellos y cambia su glifo lupa/pato); "tr"
            // (traducir) o "cur" (convertir). El botón del modo activo se marca con midu-active (acento
            // peach) y se mantiene hasta cambiar de modo. El placeholder refleja el modo. duck.ai es una
            // acción instantánea: abre y no cambia el modo.
            var mode = "searx";
            var LABEL = {
              apps: "Buscar servicios",
              kb: "Buscar en la base de conocimientos",
              searx: "Buscar (SearXNG)",
              search: "Buscar (DuckDuckGo)",
              tr: "Traducir (ej: hello en es)",
              weather: "Clima",
              cur: "Convertir (ej: 100 usd cop)",
              calc: "Calcular (ej: 2+2*3)",
              clock: "Reloj mundial"
            };
            // Catálogos (moneda/idioma + su diminutivo) que se muestran al abrir convertir/traducir.
            var CUR = ["USD dólar", "EUR euro", "COP peso colombiano", "MXN peso mexicano", "BRL real brasileño", "GBP libra", "ARS peso argentino", "CLP peso chileno", "PEN sol peruano", "CAD dólar canadiense", "JPY yen", "CNY yuan", "ILS séquel israelí"];
            // Idiomas disponibles = los cargados en LibreTranslate (load-only en libretranslate.nix).
            // Mantener en sincronía con esa lista al ampliarla. "auto" detecta el origen.
            var LANGS = ["auto detectar", "es español", "en inglés", "fr francés", "pt portugués", "de alemán", "it italiano", "ru ruso", "zh chino", "ja japonés", "ar árabe"];
            var CUR_API = "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/";
            // Render en la grilla: items = celdas; msg = una línea a todo el ancho.
            function showItems(arr) { res.innerHTML = arr.map(function (x) { return '<span class="midu-sr-item">' + x + '</span>'; }).join(""); res.hidden = false; }
            function showMsg(html) { res.innerHTML = '<span class="midu-sr-full">' + html + '</span>'; res.hidden = false; }
            // Resultado del traductor: DOS COLUMNAS lado a lado (original | traducción). La traducción usa tamaño
            // de letra DINÁMICO (texto corto -> grande; se reduce al crecer, con piso = la fuente del buscador,
            // 1rem). El botón para COPIAR la traducción va al final de la segunda columna, alineado a la derecha.
            function showTranslation(src, out) {
              var len = (out || "").length;
              var size = Math.min(2.2, Math.max(1, 2.2 - (len - 15) / 140));   // rem; entre 1 (piso) y 2.2 (tope)
              res.innerHTML = '<div class="midu-sr-full midu-tr">'
                + '<div class="midu-tr-col midu-tr-src">' + esc(src || "") + '</div>'
                + '<div class="midu-tr-col midu-tr-dst">'
                +   '<div class="midu-tr-text" style="font-size:' + size.toFixed(2) + 'rem">' + esc(out) + '</div>'
                +   '<button type="button" class="midu-tr-copy" aria-label="Copiar traducción"><span class="midu-ico">\u{F018F}</span></button>'
                + '</div>'
                + '</div>';
              res.hidden = false;
              var ico = res.querySelector(".midu-tr-copy .midu-ico"); if (ico) centerIco(ico);
              var btn = res.querySelector(".midu-tr-copy");
              if (btn) btn.addEventListener("click", function () {
                var p = (navigator.clipboard && navigator.clipboard.writeText) ? navigator.clipboard.writeText(out) : Promise.reject();
                p.then(function () { btn.classList.add("midu-ok"); setTimeout(function () { btn.classList.remove("midu-ok"); }, 1200); }).catch(function () {});
              });
            }
            // Modo "apps": busca entre las apps del propio portal (las tarjetas de servicio). Reúne nombre +
            // enlace de cada tarjeta (el nombre vive en .service-name, sin su .service-description; el enlace, en
            // el ancla del ícono). Mientras escribimos mostramos las coincidencias como enlaces; Enter abre la
            // primera. Es la integración del buscador nativo de Homepage, hecha a mano para mantener el estilo.
            function appList() {
              return [].slice.call(document.querySelectorAll(".service-card")).map(function (card) {
                var nm = card.querySelector(".service-name"); if (!nm) return null;
                var c = nm.cloneNode(true);
                c.querySelectorAll(".service-description").forEach(function (e) { e.remove(); });
                var name = (c.textContent || "").trim();
                var a = card.querySelector("a.service-icon[href], a[href]");
                var href = a ? a.getAttribute("href") : null;
                // Ícono para la lista: si la tarjeta tiene glifo Nerd propio (Agenda, EuroOffice), ese glifo; si
                // no, el ícono nativo (img de dashboard-icons o svg/máscara de mdi) tal cual.
                var ic = card.querySelector(".service-icon");
                var inkEl = ic ? ic.querySelector(".midu-glyph-ink") : null;
                var icon = inkEl ? '<span class="midu-glyph-ink">' + (inkEl.textContent || "") + "</span>"
                                 : (ic ? ic.innerHTML : "");
                // Descripción (para que el buscador también busque en ella, no solo en el nombre).
                var descEl = card.querySelector(".service-description");
                var desc = descEl ? (descEl.textContent || "").trim() : "";
                // Agenda: no se importa su widget (Calendario, Próximos eventos, Pronóstico); se deja como enlace.
                var isAgenda = !!card.closest("#cal-agenda, #cal-mes, #clima-8d");
                return (name && href) ? { name: name, card: card, href: href, icon: icon, agenda: isAgenda, desc: desc } : null;
              }).filter(Boolean);
            }
            function matchApps(v) {
              var qn = (v || "").trim().toLowerCase();
              if (!qn) return [];
              return appList().filter(function (a) { return (a.name + " " + (a.desc || "")).toLowerCase().indexOf(qn) !== -1; });
            }
            // Importa una COPIA del widget de una tarjeta: la clona EXPANDIDA (ícono + nombre + datos del widget +
            // glifos de URL), reutilizando el estilo de .service-card.expanded (por eso la envuelve en un
            // ul.services-list), con todos sus enlaces abriendo en pestaña nueva. Los ids se quitan (evita ids
            // duplicados y que el contenedor herede reglas #id). Los datos son una instantánea del momento del clic.
            function buildClone(card) {
              var ul = document.createElement("ul"); ul.className = "services-list midu-sresult-list";
              var li = document.createElement("li"); li.className = "service";
              var clone = card.cloneNode(true);
              clone.classList.add("expanded");
              clone.removeAttribute("id");
              clone.querySelectorAll("[id]").forEach(function (e) { e.removeAttribute("id"); });
              // En íconos con glifo propio (EuroOffice), mostrar SOLO el glifo (lo hacía la regla #id original).
              clone.querySelectorAll(".service-icon").forEach(function (ic) {
                if (ic.querySelector(".midu-glyph-ink")) {
                  [].slice.call(ic.children).forEach(function (ch) { if (!ch.classList.contains("midu-glyph-ink")) ch.style.display = "none"; });
                }
              });
              clone.querySelectorAll("a[href]").forEach(function (x) { x.setAttribute("target", "_blank"); x.setAttribute("rel", "noopener"); });
              li.appendChild(clone); ul.appendChild(li);
              return ul;
            }
            // Resultados del modo servicios: la LISTA INICIAL es compacta (ícono + nombre) con TODOS los servicios.
            // Los de la Agenda son enlaces directos (su widget no se importa; mantienen su enlace original). Los
            // demás son acordeones: al pulsarlos importan una copia de su widget (con enlaces) debajo.
            function showApps(v) {
              var qn = (v || "").trim();
              var list = qn ? matchApps(v) : appList();   // sin texto: catálogo completo de servicios
              if (!list.length) { showMsg("Sin servicios que coincidan"); return; }
              res.innerHTML = "";
              list.forEach(function (a) {
                var ico = '<span class="midu-app-ic">' + a.icon + "</span>";
                var nm = '<span class="midu-app-nm">' + esc(a.name) + "</span>";
                if (a.agenda) {   // Agenda: enlace directo, sin importar widget
                  var link = document.createElement("a");
                  link.className = "midu-app midu-app-link"; link.href = a.href;
                  link.setAttribute("target", "_blank"); link.setAttribute("rel", "noopener");
                  link.innerHTML = ico + nm;
                  res.appendChild(link);
                  return;
                }
                // Servicio: cabecera clicable + cuerpo donde se importa el widget al pulsar (acordeón).
                var item = document.createElement("div"); item.className = "midu-app midu-svc";
                var head = document.createElement("button"); head.type = "button"; head.className = "midu-svc-head";
                head.innerHTML = ico + nm;
                var body = document.createElement("div"); body.className = "midu-svc-body";
                head.addEventListener("click", function () {
                  if (item.classList.contains("midu-open")) { item.classList.remove("midu-open"); body.innerHTML = ""; return; }
                  body.innerHTML = ""; body.appendChild(buildClone(a.card)); item.classList.add("midu-open");
                  body.querySelectorAll(".midu-glyph-ink, .midu-link-glyph, .midu-ico").forEach(centerIco);
                });
                item.appendChild(head); item.appendChild(body);
                res.appendChild(item);
              });
              res.hidden = false;
              res.querySelectorAll(".midu-app-ic .midu-glyph-ink, .midu-app-ic .midu-ico").forEach(centerIco);
            }
            // Base de conocimientos: replica el buscador del sitio Hugo (Hextra/FlexSearch). Descargamos (una vez)
            // el índice estable que publica info.<dominio> (search-data.json, mismo que usa el landing; el vhost de
            // info le pone CORS para home.<dominio>) y filtramos en el cliente. Cada resultado es un enlace a la
            // página en info.<dominio>.
            var kbIndex = null, kbLoading = false, kbWaiters = [];
            function loadKB(cb) {
              if (kbIndex) { cb(kbIndex); return; }
              kbWaiters.push(cb);
              if (kbLoading) return;
              kbLoading = true;
              fetch("https://info.${d}/search-data.json", { cache: "force-cache", credentials: "omit" })
                .then(function (r) { return r.ok ? r.json() : null; })
                .then(function (d) {
                  kbLoading = false;
                  // Hextra publica el índice como OBJETO indexado por URL: { "/ruta/": { title, content/data, … } }.
                  // Lo normalizamos a lista, guardando la URL (la clave) en __url. También aceptamos array por si
                  // cambiara el formato.
                  var arr;
                  if (Array.isArray(d)) arr = d;
                  else if (d && typeof d === "object") arr = Object.keys(d).map(function (k) {
                    var e = d[k]; if (e == null) e = {}; if (typeof e === "string") e = { title: e };
                    e.__url = k; return e;
                  });
                  else arr = [];
                  kbIndex = arr;
                  kbWaiters.forEach(function (w) { w(kbIndex); }); kbWaiters = [];
                })
                .catch(function () { kbLoading = false; var ws = kbWaiters; kbWaiters = []; ws.forEach(function (w) { w(); }); });
            }
            function kbFields(x) {
              var title = x.title || x.name || x.heading || "";
              var content = x.content || x.data || x.body || x.text || x.excerpt || x.summary || x.description || "";
              return {
                title: title,
                url:   x.__url || x.url || x.href || x.permalink || x.link || x.uri || "",
                text:  (title + " " + content).toLowerCase()
              };
            }
            function kbUrl(u) { if (!u) return "https://info.${d}/"; if (/^https?:/.test(u)) return u; return "https://info.${d}" + (u.charAt(0) === "/" ? u : "/" + u); }
            function kbMatches(v) {
              var qn = (v || "").trim().toLowerCase(); if (!qn || !kbIndex) return [];
              var out = [];
              for (var i = 0; i < kbIndex.length && out.length < 30; i++) {
                var f = kbFields(kbIndex[i]);
                if (f.title && f.text.indexOf(qn) !== -1) out.push(f);
              }
              return out;
            }
            function showKB(v) {
              if (!(v || "").trim()) { res.hidden = true; return; }   // sin texto, no mostramos nada
              if (!kbIndex) showMsg("Buscando…");
              loadKB(function () {
                if (!kbIndex) { showMsg("No se pudo cargar la base de conocimientos"); return; }
                var out = kbMatches(v);
                if (!out.length) { showMsg("Sin resultados en la base de conocimientos"); return; }
                res.innerHTML = out.map(function (f) {
                  return '<a class="midu-app midu-app-link" target="_blank" rel="noopener" href="' + kbUrl(f.url) + '">'
                    + '<span class="midu-app-ic"><span class="midu-glyph-ink">\u{F02D}</span></span>'
                    + '<span class="midu-app-nm">' + esc(f.title) + "</span></a>";
                }).join("");
                res.hidden = false;
              });
            }
            function setMode(m) {
              mode = m;
              stopClock();   // si venía del reloj, corta su refresco
              // Los relojes añadidos a mano se descartan al cambiar de modo/submodo (vuelven los predeterminados);
              // mientras sigas en el modo reloj (aunque cierres el buscador) se mantienen, porque eso no llama a
              // setMode.
              if (m !== "clock") extraZones = [];
              box.querySelectorAll(".midu-sbtns button").forEach(function (b) {
                var t = b.dataset.t;
                // el botón convertir agrupa tres submodos: convertir, calcular y reloj.
                var active = t === m
                  || (t === "ddg" && (m === "searx" || m === "search" || m === "apps" || m === "kb"))
                  || (t === "tr" && (m === "tr" || m === "weather"))
                  || (t === "cur" && (m === "cur" || m === "calc" || m === "clock"));
                b.classList.toggle("midu-active", active);
              });
              // El botón convertir alterna su glifo: f0d6 (convertir) / f0a9a (calcular) / f43a (reloj).
              var curIco = box.querySelector('.midu-sbtns button[data-t="cur"] .midu-ico');
              if (curIco) {
                curIco.textContent = m === "calc" ? "\u{F0A9A}" : m === "clock" ? "\u{F43A}" : "\u{F0D6}";
                centerIco(curIco);
              }
              // El botón traducir alterna su glifo: traducir (F05CA) / clima (F0595, parcialmente nublado).
              var trIco = box.querySelector('.midu-sbtns button[data-t="tr"] .midu-ico');
              if (trIco) {
                trIco.textContent = m === "weather" ? "\u{F0595}" : "\u{F05CA}";
                centerIco(trIco);
              }
              // El botón de búsqueda alterna su glifo: lupa (SearXNG) / pato (DuckDuckGo) / rejilla (servicios) /
              // libro (base de conocimientos). F233 = servicios, F02D = base de conocimientos.
              var ddgIco = box.querySelector('.midu-sbtns button[data-t="ddg"] .midu-ico');
              if (ddgIco) {
                ddgIco.textContent = m === "apps" ? "\u{F233}" : m === "kb" ? "\u{F02D}" : m === "search" ? "\u{F01E5}" : "\u{F059F}";
                centerIco(ddgIco);
              }
              // El prefijo "ctrl + k:" solo en escritorio (en móvil no hay atajo de teclado).
              var kbPrefix = (window.matchMedia && window.matchMedia("(max-width: 899px)").matches) ? "" : "ctrl + k: ";
              q.placeholder = kbPrefix + LABEL[m]; q.setAttribute("aria-label", LABEL[m]);
              autoGrow();   // el texto de ayuda cambia con el modo y puede ocupar otra cantidad de líneas
              if (m === "cur") showRates();          // convertir: precios + catálogo de monedas
              else if (m === "tr") showLangs();        // traducir: catálogo de idiomas
              else if (m === "clock") showClock();     // reloj: horas de los lugares
              else if (m === "apps") { if (document.activeElement === q) showApps(q.value); else res.hidden = true; } // servicios: catálogo al enfocar
              else if (m === "kb") { if (document.activeElement === q) showKB(q.value); else res.hidden = true; }   // base de conocimientos
              else if (m === "weather") showSuggested();   // clima: lugares sugeridos (al buscar con Enter, los que coincidan)
              else res.hidden = true;
            }
            // Separador de sección (línea + título a todo el ancho) y helper de celdas.
            function headSep(title) { return '<span class="midu-sr-head">' + esc(title) + '</span>'; }
            function itemsHTML(arr) { return arr.map(function (x) { return '<span class="midu-sr-item">' + x + '</span>'; }).join(""); }
            // Traducir: al abrir, catálogo de idiomas.
            function showLangs() { res.innerHTML = headSep("Idiomas disponibles") + itemsHTML(LANGS); res.hidden = false; }
            // Lista de precios por defecto al abrir convertir: 1 <divisa> en COP.
            function showRates() {
              var bases = ["usd", "gbp", "eur", "mxn", "ils"];
              showMsg("Cargando precios…");
              Promise.all(bases.map(function (b) {
                return fetch(CUR_API + b + ".json")
                  .then(function (r) { return r.ok ? r.json() : null; })
                  .then(function (d) {
                    var rate = d && d[b] && d[b]["cop"];
                    return "1 " + b.toUpperCase() + " = " + (rate != null ? Number(rate).toLocaleString("es-CO", { maximumFractionDigits: 0 }) + " COP" : "—");
                  })
                  .catch(function () { return "1 " + b.toUpperCase() + " = —"; });
              })).then(function (items) {
                if (mode !== "cur") return;
                res.innerHTML = itemsHTML(items) + headSep("Monedas disponibles") + itemsHTML(CUR);
                res.hidden = false;
              });
            }
            // Clima de un lugar (Open-Meteo, API pública con CORS). Al buscar (Enter) carga la LISTA de lugares
            // que coinciden (geocoding); al pulsar uno, muestra su clima actual. Código WMO -> descripción + glifo.
            function wmoDesc(c) {
              if (c === 0) return ["Despejado", "\u{F0599}"];
              if (c <= 3) return ["Parcialmente nublado", "\u{F0595}"];
              if (c === 45 || c === 48) return ["Niebla", "\u{F0591}"];
              if (c >= 51 && c <= 57) return ["Llovizna", "\u{F0597}"];
              if (c >= 61 && c <= 67) return ["Lluvia", "\u{F0597}"];
              if (c >= 71 && c <= 77) return ["Nieve", "\u{F0598}"];
              if (c >= 80 && c <= 82) return ["Chubascos", "\u{F0596}"];
              if (c >= 85 && c <= 86) return ["Chubascos de nieve", "\u{F0598}"];
              if (c >= 95) return ["Tormenta", "\u{F0593}"];
              return ["—", "\u{F0590}"];
            }
            // Lugares sugeridos: coordenadas fijas (GeoNames, las mismas del geocoding) porque hay homónimos, p. ej.
            // Mosquera en Nariño.
            var SUGGESTED = [
              { name: "Bogotá", latitude: 4.60971, longitude: -74.08175 },
              { name: "Chía", latitude: 4.85876, longitude: -74.05866 },
              { name: "Soacha", latitude: 4.57937, longitude: -74.21682 },
              { name: "Mosquera", latitude: 4.70592, longitude: -74.23021 },
              { name: "Cota", latitude: 4.80938, longitude: -74.098 },
              { name: "La Calera", latitude: 4.72069, longitude: -73.96926 },
              { name: "Haifa", latitude: 32.81303, longitude: 34.99928 }
            ];
            // Tarjeta de un lugar (sugerido o encontrado); al pulsarla se carga su clima.
            function placeHTML(p) {
              var sub = [p.admin1, p.country].filter(Boolean).join(", ");
              return '<button type="button" class="midu-wx-place" data-lat="' + p.latitude + '" data-lon="' + p.longitude + '" data-name="' + esc(p.name) + '">'
                + '<span class="midu-wx-name">' + esc(p.name) + '</span>'
                + (sub ? '<span class="midu-wx-sub">' + esc(sub) + '</span>' : "")
                + '</button>';
            }
            function showPlaces(html) {
              res.innerHTML = html;
              res.hidden = false;
              res.querySelectorAll(".midu-wx-place").forEach(function (b) {
                b.addEventListener("click", function () { showWeatherFor(b.dataset.lat, b.dataset.lon, b.dataset.name); });
              });
            }
            function showSuggested() { showPlaces(headSep("Lugares sugeridos") + '<div class="midu-wx-sugg">' + SUGGESTED.map(placeHTML).join("") + '</div>'); }
            function showWeatherSearch(v) {
              var qn = (v || "").trim(); if (!qn) { showSuggested(); return; }
              showMsg("Buscando lugares…");
              fetch("https://geocoding-api.open-meteo.com/v1/search?name=" + encodeURIComponent(qn) + "&count=8&language=es&format=json")
                .then(function (r) { return r.ok ? r.json() : null; })
                .then(function (d) {
                  if (mode !== "weather") return;
                  var list = (d && d.results) || [];
                  if (!list.length) { showMsg("Sin lugares para « " + esc(qn) + " »"); return; }
                  showPlaces(list.map(placeHTML).join(""));
                })
                .catch(function () { if (mode === "weather") showMsg("Error al buscar lugares"); });
            }
            function showWeatherFor(lat, lon, name) {
              showMsg("Cargando clima…");
              var url = "https://api.open-meteo.com/v1/forecast?latitude=" + lat + "&longitude=" + lon
                + "&current=temperature_2m,relative_humidity_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m"
                + "&hourly=temperature_2m,weather_code,precipitation_probability,precipitation"
                + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum"
                + "&timezone=auto&forecast_days=7";
              fetch(url)
                .then(function (r) { return r.ok ? r.json() : null; })
                .then(function (d) {
                  if (mode !== "weather") return;   // cambió de modo mientras cargaba
                  if (!d || !d.current) { showMsg("No se pudo cargar el clima"); return; }
                  var cur = d.current, h = d.hourly || {}, times = h.time || [], dl = d.daily || {};
                  var wd = wmoDesc(cur.weather_code);
                  // Temperaturas de HOY (máx/mín diarias); si no hay diario, cae a la temperatura actual.
                  var tmax = (dl.temperature_2m_max && dl.temperature_2m_max[0] != null) ? Math.round(dl.temperature_2m_max[0]) : Math.round(cur.temperature_2m);
                  var tmin = (dl.temperature_2m_min && dl.temperature_2m_min[0] != null) ? Math.round(dl.temperature_2m_min[0]) : null;
                  // índice de la hora actual en el arreglo horario (hora local del lugar).
                  var ct = (cur.time || "").slice(0, 13), idx = 0;
                  for (var i = 0; i < times.length; i++) { if (times[i].slice(0, 13) === ct) { idx = i; break; } }
                  var rainNow = (h.precipitation_probability && h.precipitation_probability[idx] != null) ? h.precipitation_probability[idx] : 0;
                  // próximas 6 horas (desde la siguiente a la actual) en formato TARJETA (igual que el widget de
                  // Pronóstico del clima): hora, glifo, temp, prob. lluvia, precipitación.
                  var hoursHTML = "";
                  for (var j = idx + 1; j <= idx + 6 && j < times.length; j++) {
                    var hw = wmoDesc(h.weather_code ? h.weather_code[j] : 0);
                    var hp = (h.precipitation_probability && h.precipitation_probability[j] != null) ? h.precipitation_probability[j] : null;
                    var hpp = (h.precipitation && h.precipitation[j] != null) ? h.precipitation[j] : null;
                    hoursHTML += "<div class='midu-fc'><span class='midu-fc-day'>" + esc(times[j].slice(11, 16)) + "</span>"
                      + "<span class='midu-fc-glyph'>" + hw[1] + "</span>"
                      + "<span class='midu-fc-max'>" + (h.temperature_2m ? Math.round(h.temperature_2m[j]) : "—") + "°</span>"
                      + (hp != null ? "<span class='midu-fc-rain'>" + hp + "%</span>" : "")
                      + (hpp != null ? "<span class='midu-fc-precip " + precipClass(hpp) + "'>" + hpp + " mm</span>" : "") + "</div>";
                  }
                  // próximos 6 días (desde mañana) en formato TARJETA: fecha, glifo, tmáx, tmín, precipitación, descripción.
                  var daysHTML = "";
                  var dt = dl.time || [], dmax = dl.temperature_2m_max || [], dmin = dl.temperature_2m_min || [], dcode = dl.weather_code || [], dprec = dl.precipitation_sum || [];
                  for (var k = 1; k <= 6 && k < dt.length; k++) {
                    var dw = wmoDesc(dcode[k] != null ? dcode[k] : 0);
                    var dp = (dprec[k] != null) ? dprec[k] : null;
                    var dlbl = "";
                    try { dlbl = new Intl.DateTimeFormat("es", { weekday: "short", day: "numeric" }).format(new Date(dt[k] + "T00:00:00")); } catch (e) { dlbl = dt[k].slice(5); }
                    daysHTML += "<div class='midu-fc'><span class='midu-fc-day'>" + esc(dlbl) + "</span>"
                      + "<span class='midu-fc-glyph'>" + dw[1] + "</span>"
                      + "<span class='midu-fc-max'>" + (dmax[k] != null ? Math.round(dmax[k]) : "—") + "°</span>"
                      + (dmin[k] != null ? "<span class='midu-fc-min'>" + Math.round(dmin[k]) + "°</span>" : "")
                      + (dp != null ? "<span class='midu-fc-precip " + precipClass(dp) + "'>" + dp + " mm</span>" : "")
                      + "<span class='midu-fc-sky'>" + esc(dw[0]) + "</span></div>";
                  }
                  function stat(glyph, val, label, cls) {
                    return "<div class='midu-wx-stat'><span class='midu-wx-stat-ico midu-glyph-ink'>" + glyph + "</span>"
                      + "<span class='midu-wx-stat-val" + (cls ? " " + cls : "") + "'>" + val + "</span><span class='midu-wx-stat-lbl'>" + label + "</span></div>";
                  }
                  // Fila 1: clima actual (glifo + ubicación + descripción). Fila 2 (propia): la info adicional.
                  // Separador. Luego los dos pronósticos (horas y días) como TARJETAS.
                  res.innerHTML = "<div class='midu-sr-full midu-wx-widget'>"
                    +   "<div class='midu-wx-cur'><span class='midu-wx-glyph midu-glyph-ink'>" + wd[1] + "</span>"
                    +     "<div class='midu-wx-temps'><span class='midu-wx-temp'>" + tmax + "°</span>"
                    +       (tmin != null ? "<span class='midu-wx-tmin'>" + tmin + "°</span>" : "") + "</div>"
                    +     "<div class='midu-wx-cur-meta'><span class='midu-wx-place2'>" + esc(name || "") + "</span>"
                    +       "<span class='midu-wx-desc'>" + esc(wd[0]) + "</span></div></div>"
                    +   "<div class='midu-wx-stats'>"
                    +     stat("\u{F0597}", rainNow + "%", "probabilidad de lluvia")
                    +     stat("\u{F0596}", (cur.precipitation != null ? cur.precipitation : 0) + " mm", "precipitación esperada", precipClass(cur.precipitation))
                    +     stat("\u{F050F}", Math.round(cur.apparent_temperature) + "°", "sensación térmica")
                    +     stat("\u{F058E}", Math.round(cur.relative_humidity_2m) + "%", "humedad relativa")
                    +     stat("\u{F059D}", Math.round(cur.wind_speed_10m) + " km/h", "velocidad del viento")
                    +   "</div>"
                    +   "<div class='midu-wx-sep'></div>"
                    + (hoursHTML ? "<div class='midu-forecast midu-wx-fc'>" + hoursHTML + "</div>" : "")
                    + ((hoursHTML && daysHTML) ? "<div class='midu-wx-sep'></div>" : "")
                    + (daysHTML ? "<div class='midu-forecast midu-wx-fc'>" + daysHTML + "</div>" : "")
                    + "</div>";
                  res.hidden = false;
                  res.querySelectorAll(".midu-wx-widget .midu-glyph-ink, .midu-wx-widget .midu-fc-glyph").forEach(centerIco);
                })
                .catch(function () { if (mode === "weather") showMsg("Error al cargar el clima"); });
            }
            // Reloj mundial: hora actual en varios lugares (como la imagen de referencia). Se refresca solo.
            var ZONES = [
              ["Bogotá", "America/Bogota"], ["Gaza", "Asia/Gaza"],
              ["Ciudad de México", "America/Mexico_City"], ["Nueva York", "America/New_York"],
              ["Londres", "Europe/London"], ["Madrid", "Europe/Madrid"], ["UTC", "UTC"]
            ];
            var extraZones = [];   // relojes añadidos por la persona (por nombre de lugar), durante la sesión.
            var clockTimer = null;
            // Normaliza para comparar: quita acentos, pasa a minúsculas y cambia "_" por espacio.
            function norm(s) { return (s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[_]+/g, " ").trim(); }
            // Nombres comunes (español/exónimos) -> zona horaria, porque los ids de zona usan nombres en inglés.
            var TZ_ALIAS = {
              "londres": "Europe/London", "tokio": "Asia/Tokyo", "nueva york": "America/New_York",
              "ciudad de mexico": "America/Mexico_City", "mexico": "America/Mexico_City", "bogota": "America/Bogota",
              "madrid": "Europe/Madrid", "paris": "Europe/Paris", "roma": "Europe/Rome", "moscu": "Europe/Moscow",
              "pekin": "Asia/Shanghai", "beijing": "Asia/Shanghai", "el cairo": "Africa/Cairo", "lima": "America/Lima",
              "buenos aires": "America/Argentina/Buenos_Aires", "sao paulo": "America/Sao_Paulo", "santiago": "America/Santiago",
              "berlin": "Europe/Berlin", "lisboa": "Europe/Lisbon", "atenas": "Europe/Athens", "estambul": "Europe/Istanbul",
              "dubai": "Asia/Dubai", "yakarta": "Asia/Jakarta", "seul": "Asia/Seoul", "sidney": "Australia/Sydney", "gaza": "Asia/Gaza"
            };
            // Resuelve un nombre de lugar a una zona horaria: alias comunes, luego la lista de zonas del navegador
            // (por ciudad: exacto, contiene o por palabra), y por último un id de zona escrito tal cual.
            function findTZ(name) {
              var nq = norm(name); if (!nq) return null;
              if (TZ_ALIAS[nq]) return TZ_ALIAS[nq];
              var list = [];
              try { list = Intl.supportedValuesOf ? Intl.supportedValuesOf("timeZone") : []; } catch (e) { list = []; }
              var contains = null;
              for (var i = 0; i < list.length; i++) {
                var city = norm(list[i].split("/").pop());
                if (city === nq) return list[i];
                if (!contains && (city.indexOf(nq) !== -1 || nq.indexOf(city) !== -1)) contains = list[i];
              }
              if (contains) return contains;
              var qwords = nq.split(/\s+/).filter(function (w) { return w.length >= 3; });
              for (var j = 0; j < list.length && qwords.length; j++) {
                var cw = norm(list[j].split("/").pop()).split(/\s+/);
                for (var k = 0; k < qwords.length; k++) { if (cw.indexOf(qwords[k]) !== -1) return list[j]; }
              }
              try { new Intl.DateTimeFormat("en", { timeZone: (name || "").trim() }); return (name || "").trim(); } catch (e2) { }
              return null;
            }
            // Añade un reloj nuevo con el nombre del lugar escrito (si se resuelve la zona). Evita duplicados.
            function addClock(v) {
              var tz = findTZ(v); if (!tz) return false;
              if (!ZONES.concat(extraZones).some(function (z) { return z[1] === tz; })) extraZones.push([(v || "").trim(), tz]);
              q.value = ""; autoGrow(); renderClock();
              return true;
            }
            // Offset de una zona respecto a UTC (minutos) y formato de diferencia con signo (+5, -1, +5:30).
            function tzOffsetMinutes(tz, date) {
              var p = new Intl.DateTimeFormat("en-US", { timeZone: tz, hour12: false, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" })
                .formatToParts(date).reduce(function (a, x) { a[x.type] = x.value; return a; }, {});
              var asUTC = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
              return Math.round((asUTC - date.getTime()) / 60000);
            }
            function fmtDiff(min) {
              var s = min < 0 ? "-" : "+", a = Math.abs(min), h = Math.floor(a / 60), m = a % 60;
              return s + h + (m ? ":" + (m < 10 ? "0" : "") + m : "");
            }
            function renderClock() {
              var now = new Date(), bog = tzOffsetMinutes("America/Bogota", now);
              var cards = ZONES.concat(extraZones).map(function (z) {
                var dia, hora, diff;
                try {
                  dia  = new Intl.DateTimeFormat("es", { timeZone: z[1], weekday: "long" }).format(now);
                  hora = new Intl.DateTimeFormat("es", { timeZone: z[1], timeStyle: "short", hour12: false }).format(now);
                  diff = fmtDiff(tzOffsetMinutes(z[1], now) - bog);
                } catch (e) { dia = "—"; hora = "—"; diff = "—"; }
                return "<div class='midu-ck'><span class='midu-ck-time'>" + esc(hora) + "</span>"
                  + "<span class='midu-ck-meta'><span class='midu-ck-place'>" + esc(z[0]) + "</span>"
                  + "<span class='midu-ck-sub'>" + esc(diff) + " · " + esc(dia) + "</span></span></div>";
              }).join("");
              res.innerHTML = '<div class="midu-clocks">' + cards + '</div>';
              res.hidden = false;
              // Iguala la altura de TODAS las tarjetas a la más alta (p. ej. "Ciudad de México" a 2 líneas),
              // no solo las de su misma fila de la grilla.
              var cks = res.querySelectorAll(".midu-ck"), maxH = 0;
              cks.forEach(function (c) { if (c.offsetHeight > maxH) maxH = c.offsetHeight; });
              cks.forEach(function (c) { c.style.minHeight = maxH + "px"; });
            }
            function stopClock() { if (clockTimer) { clearInterval(clockTimer); clockTimer = null; } }
            function showClock() { renderClock(); stopClock(); clockTimer = setInterval(renderClock, 15000); }
            function run() {
              var v = (q.value || "").trim();
              res.hidden = true;
              if (mode === "apps") {
                var am = matchApps(v);
                if (am.length) { var a0 = am[0].card.querySelector("a.service-icon[href], a[href]"); if (a0) open2(a0.getAttribute("href")); }
                else showApps(v);
                return;
              }
              if (mode === "kb") {   // base de conocimientos: abre el primer resultado
                loadKB(function () { var km = kbMatches(v); if (km.length) open2(kbUrl(km[0].url)); else showKB(v); });
                return;
              }
              if (mode === "searx") { open2("https://search.${d}/search?q=" + encodeURIComponent(v)); return; }
              if (mode === "search") { open2("https://noai.duckduckgo.com/?q=" + encodeURIComponent(v)); return; }
              if (mode === "clock") { if (!v || !addClock(v)) renderClock(); return; }   // escribe un lugar + Enter => reloj nuevo; si no se encuentra, se mantiene la cuadrícula
              if (mode === "weather") { showWeatherSearch(v); return; }   // escribe un lugar + Enter => lista de lugares
              if (mode === "tr") {
                // Formato "texto origen destino". Dos códigos => origen y destino; uno => destino (origen
                // auto); sin códigos => auto a español. Traducción mismo origen (LibreTranslate local en
                // /traducir, tras Authelia): el texto no sale de la midu y la respuesta se muestra inline.
                var toks = v.split(/\s+/), source = "auto", target = "es", query = v;
                var two = /^[a-zA-Z]{2}$/;
                if (toks.length >= 3 && two.test(toks[toks.length - 1]) && two.test(toks[toks.length - 2])) {
                  target = toks.pop().toLowerCase(); source = toks.pop().toLowerCase(); query = toks.join(" ");
                } else if (toks.length >= 2 && two.test(toks[toks.length - 1])) {
                  target = toks.pop().toLowerCase(); query = toks.join(" ");
                }
                if (!query) { showMsg("Escribe algo para traducir"); return; }
                // Los modelos Argos degeneran (repiten basura) con entradas sin puntuación final, sobre todo
                // de una sola palabra. Workaround conocido: mandar con punto y quitarlo del resultado.
                var sendQ = query, added = false;
                if (!/[.!?…。！？]\s*$/.test(query)) { sendQ = query + "."; added = true; }
                showMsg("Traduciendo…");
                fetch("/traducir/translate", {
                  method: "POST",
                  headers: { "Content-Type": "application/json" },
                  credentials: "same-origin",
                  body: JSON.stringify({ q: sendQ, source: source, target: target, format: "text" })
                })
                  .then(function (r) { return r.ok ? r.json() : null; })
                  .then(function (d) {
                    var out = d && d.translatedText;
                    if (!out) { showMsg("No se pudo traducir"); return; }
                    if (added) out = out.replace(/\s*[.。]\s*$/, "");   // quita el punto que agregamos
                    showTranslation(query, out);   // dos columnas (original | traducción) + tamaño dinámico + copiar
                  })
                  .catch(function () { showMsg("Error al traducir"); });
                return;
              }
              if (mode === "cur") {
                var m = v.match(/([\d.,]+)\s*([a-zA-Z]{3})\s*(?:to|a|en|->|-)?\s*([a-zA-Z]{3})/);
                if (!m) { showMsg("Escribe: 100 usd cop"); return; }
                var amt = parseFloat(m[1].replace(/,/g, "")), from = m[2].toLowerCase(), to = m[3].toLowerCase();
                showMsg("Convirtiendo…");
                fetch(CUR_API + from + ".json")
                  .then(function (r) { return r.ok ? r.json() : null; })
                  .then(function (d) {
                    var rate = d && d[from] && d[from][to];
                    if (rate != null) showMsg(amt + " " + from.toUpperCase() + " = " + (amt * rate).toLocaleString("es-CO", { maximumFractionDigits: 2 }) + " " + to.toUpperCase());
                    else showMsg("No se pudo convertir " + from.toUpperCase() + " → " + to.toUpperCase());
                  })
                  .catch(function () { showMsg("Error al consultar la tasa"); });
                return;
              }
              if (mode === "calc") {
                var expr = v;
                if (!expr) { showMsg("Escribe una operación, ej: 2+2*3"); return; }
                // Solo aritmética: dígitos y + - * / % ( ) . ; nada de código arbitrario.
                if (!/^[0-9+\-*/().%\s]+$/.test(expr)) { showMsg("Solo números y operadores (+ - * / % ( ))"); return; }
                try {
                  var r = Function('"use strict"; return (' + expr + ')')();
                  if (typeof r !== "number" || !isFinite(r)) { showMsg("Resultado no válido"); return; }
                  r = Math.round(r * 1e10) / 1e10;   // quita el ruido de coma flotante
                  showMsg(esc(expr) + " = " + r.toLocaleString("es-CO", { maximumFractionDigits: 10 }));
                } catch (e) { showMsg("No se pudo calcular"); }
                return;
              }
            }
            box.querySelectorAll("button").forEach(function (b) {
              b.addEventListener("click", function () {
                var t = b.dataset.t;
                if (t === "duckai") { open2("https://duck.ai"); return; }   // acción instantánea, sin modo
                if (t === "ddg") { setMode(mode === "searx" ? "search" : mode === "search" ? "apps" : mode === "apps" ? "kb" : "searx"); q.focus(); return; }  // SearXNG -> DuckDuckGo -> servicios -> base de conocimientos (Enter ejecuta)
                if (t === "cur") { setMode(mode === "cur" ? "calc" : mode === "calc" ? "clock" : "cur"); q.focus(); return; } // convertir -> calcular -> reloj
                if (t === "tr") { setMode(mode === "tr" ? "weather" : "tr"); q.focus(); return; }   // traducir <-> clima
                setMode(t); q.focus();                                      // (otros) cambia de modo
              });
            });
            // Navegación por teclado del buscador (el handler va en `box`, así atiende tanto el input como los
            // resultados):
            //  - TAB / Shift+TAB: recorre los modos y submodos (servicios, SearXNG, DuckDuckGo, traducir,
            //    convertir, calcular, reloj). En modo servicios con resultados, al estar en el input el siguiente
            //    TAB ENTRA a los resultados (enfoca el primero); otro TAB sale al siguiente submodo.
            //  - Flechas: dentro de los resultados, se mueven entre los elementos.
            //  - ESC: cierra. Enter en el input: ejecuta.
            var SUBMODES = ["searx", "search", "apps", "kb", "tr", "weather", "cur", "calc", "clock"];
            function stepMode(dir) { var i = SUBMODES.indexOf(mode); if (i < 0) i = 0; setMode(SUBMODES[(i + dir + SUBMODES.length) % SUBMODES.length]); q.focus(); }
            // Primer elemento al que entrar con Tab (la primera celda de la tabla).
            function resultItems() { return [].slice.call(res.querySelectorAll(".midu-svc-head, .midu-app-link")); }
            // Secuencia LINEAL de TODO lo navegable en orden del DOM: celdas de la tabla + enlaces internos de los
            // widgets abiertos (sin la descripción). La usan ←/→ para atravesar también la lista interna del widget.
            function linearSeq() { return [].slice.call(res.querySelectorAll(".midu-svc-head, .midu-app-link, .midu-svc-body a[href]:not(.service-title-text)")); }
            // Celdas de la TABLA (cabeceras de servicio + enlaces de la Agenda). El 2D opera solo sobre estas.
            function gridItems() { return [].slice.call(res.querySelectorAll(".midu-svc-head, .midu-app-link")); }
            // Enlaces navegables DENTRO de un widget (sin la descripción).
            function widgetLinksIn(scope) { return [].slice.call(scope.querySelectorAll(".midu-svc-body a[href]:not(.service-title-text)")); }
            // Celda de la tabla adyacente a un servicio (para salir del widget hacia la tabla).
            function nextGridAfter(svc) {
              var n = svc.nextElementSibling;
              while (n && !(n.matches && n.matches(".midu-svc, .midu-app-link"))) n = n.nextElementSibling;
              if (!n) return null;
              return n.matches(".midu-svc") ? n.querySelector(".midu-svc-head") : n;
            }
            function isOpenSvcHead(el) { return el && el.matches(".midu-svc-head") && el.closest(".midu-svc") && el.closest(".midu-svc").classList.contains("midu-open"); }
            // Agrupa las celdas de la tabla en FILAS por su posición vertical (en orden del DOM, que ya va de
            // arriba a abajo y de izquierda a derecha). Una tarjeta de servicio abierta ocupa toda su fila.
            function gridRows() {
              var rows = [], cur = null, lastTop = null;
              gridItems().forEach(function (el) {
                var t = Math.round(el.getBoundingClientRect().top);
                if (lastTop === null || Math.abs(t - lastTop) > 5) { cur = []; rows.push(cur); lastTop = t; }
                cur.push(el);
              });
              return rows;
            }
            // Secuencia COLUMNA-MAYOR de las celdas: baja por la columna 0 (todas sus filas), luego la columna 1,
            // etc. Así ↑/↓ recorren columnas completas y, al pasar el borde inferior/superior, saltan +1/-1 de
            // columna (del final de una columna al tope de la siguiente), con wrap circular al dar la vuelta.
            function colMajorSeq() {
              var rows = gridRows(), maxC = 0;
              rows.forEach(function (r) { if (r.length > maxC) maxC = r.length; });
              var seq = [];
              for (var c = 0; c < maxC; c++) { for (var r = 0; r < rows.length; r++) { if (rows[r][c]) seq.push(rows[r][c]); } }
              return seq;
            }
            function colMove(el, dir) {
              var seq = colMajorSeq(); if (!seq.length) return null;
              var i = seq.indexOf(el); if (i < 0) return seq[0];
              return seq[(i + dir + seq.length) % seq.length];
            }
            box.addEventListener("keydown", function (e) {
              var inRes = !!(e.target.closest && e.target.closest(".midu-sresult"));
              if (e.key === "Escape") { e.preventDefault(); dismissSearch(); q.blur(); return; }
              if (e.key === "Enter" && !e.shiftKey) { if (!inRes) { e.preventDefault(); run(); } return; }   // Enter ejecuta; en resultados activa el elemento (nativo); Shift+Enter = salto de línea

              if (e.key === "Tab") {
                e.preventDefault();
                if (e.shiftKey) {
                  if (inRes) { q.focus(); return; }                 // de los resultados -> input (servicios)
                  stepMode(-1); return;                             // input -> submodo anterior
                }
                if (inRes) { stepMode(1); return; }                 // de los resultados -> siguiente submodo
                if ((mode === "apps" || mode === "kb") && !res.hidden) { var it = resultItems(); if (it.length) { it[0].focus(); return; } }  // input -> entra a resultados
                stepMode(1); return;                                // input -> siguiente submodo
              }
              if (inRes && (e.key === "ArrowDown" || e.key === "ArrowRight" || e.key === "ArrowUp" || e.key === "ArrowLeft")) {
                e.preventDefault();
                var cur = e.target.closest(".midu-svc-head, .midu-app-link, .midu-svc-body a[href]:not(.service-title-text)");
                if (!cur) { var l0 = resultItems(); if (l0.length) l0[0].focus(); return; }

                // ←/→ : recorrido LINEAL por TODO lo navegable en orden del DOM (incluye los enlaces internos de
                // los widgets abiertos), ±1 con wrap. Así ←/→ atraviesan también la lista interna del widget.
                if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
                  var seq = linearSeq(); var si = seq.indexOf(cur); if (si < 0) si = 0;
                  var t = seq[(si + (e.key === "ArrowRight" ? 1 : -1) + seq.length) % seq.length];
                  if (t) t.focus();
                  return;
                }

                // ↑/↓ DENTRO de un widget: vertical entre sus enlaces. ↓ al siguiente (tras el último, a la celda
                // siguiente); ↑ al anterior (desde el primero, a la cabecera del servicio).
                var body = cur.closest(".midu-svc-body");
                if (body) {
                  var links = widgetLinksIn(body); var i = links.indexOf(cur);
                  if (e.key === "ArrowDown") {
                    if (i < links.length - 1) links[i + 1].focus();
                    else { var ng = nextGridAfter(body.closest(".midu-svc")) || gridItems()[0]; if (ng) ng.focus(); }
                  } else {
                    if (i > 0) links[i - 1].focus();
                    else { var hd = body.closest(".midu-svc").querySelector(".midu-svc-head"); if (hd) hd.focus(); }
                  }
                  return;
                }
                // ↑/↓ en la CELDA de la tabla: recorrido COLUMNA-MAYOR con wrap (al borde inferior/superior, +1/-1
                // de columna), con entrada/salida de widget.
                if (e.key === "ArrowDown") {
                  if (isOpenSvcHead(cur)) { var fl = widgetLinksIn(cur.closest(".midu-svc")); if (fl.length) { fl[0].focus(); return; } }
                  var dn = colMove(cur, 1); if (dn) dn.focus();
                  return;
                }
                var up = colMove(cur, -1);
                if (up && isOpenSvcHead(up)) { var wl = widgetLinksIn(up.closest(".midu-svc")); if (wl.length) { wl[wl.length - 1].focus(); return; } }
                if (up) up.focus();
                return;
              }
            });
            // En modo servicios/base de conocimientos, filtramos en vivo mientras se escribe; y siempre crecemos.
            q.addEventListener("input", function () { autoGrow(); if (mode === "apps") showApps(q.value); else if (mode === "kb") showKB(q.value); });
            // Al enfocar el buscador (clic o Ctrl+K), difuminamos TODO lo demás (encabezado y servicios), dejando
            // nítidos solo el buscador y sus respuestas inline (que viven dentro de .midu-search). Marcamos una
            // clase en el body y el CSS aplica el filtro de desenfoque a los contenedores; al perder el foco se
            // retira. (No usamos un velo superpuesto para no pelear con el apilamiento del buscador anidado.)
            // Al cerrar (clic fuera o ESC): quitamos el desenfoque, ocultamos y BORRAMOS los resultados inline
            // cargados; conservamos lo que ya estaba escrito en el campo (q.value no se toca).
            function dismissSearch() {
              document.body.classList.remove("midu-search-active"); res.hidden = true; res.innerHTML = "";
              // El espacio extra se retira un momento después, para no mover la página en medio del toque que cierra.
              clearTimeout(liftTimer);
              liftTimer = setTimeout(function () { if (liftEl) { liftEl.style.removeProperty("padding-bottom"); liftEl = null; } }, 400);
            }
            // En MÓVIL, al abrir el buscador subimos la página hasta dejarlo arriba, con LIFT_GAP px de aire, y el
            // encabezado queda fuera de vista. Si debajo no hay contenido suficiente para subir tanto (categorías
            // recogidas), agregamos al contenedor el espacio que falte mientras el buscador esté abierto.
            var LIFT_GAP = 20, liftEl = null, liftTimer = 0, liftUntil = 0;
            var MQ_LIFT = window.matchMedia ? window.matchMedia("(max-width: 640px)") : { matches: false };
            function scrollerOf(el) {
              for (var p = el.parentElement; p && p !== document.body; p = p.parentElement) {
                if (/auto|scroll/.test(getComputedStyle(p).overflowY) && p.clientHeight <= window.innerHeight + 1) return p;
              }
              return document.scrollingElement || document.documentElement;
            }
            function liftSearch() {
              if (!MQ_LIFT.matches || !document.body.classList.contains("midu-search-active")) return;
              var sc = scrollerOf(box), root = sc === document.scrollingElement;
              var padEl = root ? document.body : sc;
              var vv = window.visualViewport, seen = vv ? vv.offsetTop : 0;   // lo que el teclado desplaza la vista
              var delta = box.getBoundingClientRect().top - seen - LIFT_GAP;
              var target = Math.max(0, sc.scrollTop + delta);
              // Espacio que falta, sin contar los resultados: así no baja cuando la lista se acorta o se borra.
              var pad = parseFloat(getComputedStyle(padEl).paddingBottom) || 0;
              var room = sc.scrollHeight - pad - (res.hidden ? 0 : res.offsetHeight + 8) - sc.clientHeight;
              var need = Math.max(0, Math.ceil(target - room));
              if (need > 0 || liftEl) { liftEl = padEl; padEl.style.setProperty("padding-bottom", need + "px", "important"); }
              if (Math.abs(delta) > 1) sc.scrollTo({ top: target, behavior: "smooth" });
            }
            function openSearch() {
              clearTimeout(liftTimer);
              document.body.classList.add("midu-search-active");
              // Solo (re)construimos los resultados cuando aún no están visibles: así, al mover el foco DENTRO del
              // buscador (p. ej. al pulsar una cabecera o un resultado), no se rearma la lista y el acordeón abre.
              if (res.hidden) { if (mode === "apps") showApps(q.value); else if (mode === "kb") showKB(q.value); else if (mode === "weather") showSuggested(); }
            }
            // El teclado del teléfono aparece DESPUÉS del toque y puede frenar o correr el movimiento: durante un
            // momento volvemos a ajustar. Si la persona desliza la página, dejamos de hacerlo.
            function startLift() {
              liftUntil = Date.now() + 1500;
              liftSearch();
              setTimeout(reLift, 450); setTimeout(reLift, 900);
            }
            function reLift() { if (Date.now() < liftUntil) liftSearch(); }
            document.addEventListener("touchmove", function () { liftUntil = 0; }, { passive: true, capture: true });
            if (window.visualViewport) window.visualViewport.addEventListener("resize", reLift);
            box.addEventListener("focusin", function () {
              var wasActive = document.body.classList.contains("midu-search-active");
              openSearch();
              if (!wasActive) startLift();   // no al mover el foco dentro del propio buscador
            });
            // Al cerrar el teclado con "atrás" el campo conserva el foco y un nuevo toque no dispara focusin: por
            // eso el toque en el campo también lo abre y lo sube.
            q.addEventListener("click", function () { openSearch(); startLift(); });
            // Cerrar al hacer clic FUERA del buscador (robusto: no depende del foco, que en algunos navegadores no
            // pasa al botón al hacer clic). Dentro del buscador (cabeceras, enlaces de los clones) no cierra.
            document.addEventListener("mousedown", function (e) {
              if (e.target.closest && !e.target.closest(".midu-search")) dismissSearch();
            }, true);
            // centerIco vive ahora en el ámbito exterior (lo comparten los glifos del clima). Aquí solo recentramos.
            function recenter() { box.querySelectorAll(".midu-ico").forEach(centerIco); }
            recenter();
            if (document.fonts && document.fonts.ready) document.fonts.ready.then(recenter);
            setTimeout(recenter, 600);
            // El ancho del campo y la fuente cambian cuántas líneas ocupa el texto: volvemos a medir.
            window.addEventListener("resize", autoGrow);
            if (document.fonts && document.fonts.ready) document.fonts.ready.then(autoGrow);
            setMode("searx");   // modo inicial (SearXNG por defecto); al final para que centerIco/cvx ya existan al ajustar el glifo
          }
          // Reordena el encabezado a 3 filas: (1) #widgets-wrap = título + íconos del sistema,
          // (2) buscador, (3) #midu-dtw = fecha/hora + clima. gethomepage mete datetime y openmeteo dentro
          // de #information-widgets-right (junto a los íconos); los sacamos a #midu-dtw y lo dejamos de
          // último. Todo con guardas para no entrar en bucle con el MutationObserver.
          function layoutHeader() {
            var iw = document.querySelector("#information-widgets");
            if (!iw) return;
            var search = iw.querySelector(".midu-search");
            // Ocultamos los widgets nativos de fecha y clima (y su contenedor #information-widgets-right, que
            // los aloja), porque construimos un bloque propio (clima actual + reloj grande + próximas 6
            // horas) en #midu-dtw con renderWeatherClock().
            var right = iw.querySelector("#information-widgets-right");
            var dt = document.querySelector(".information-widget-datetime");
            var om = document.querySelector(".information-widget-openmeteo");
            if (right) right.style.setProperty("display", "none", "important");
            if (dt) dt.style.setProperty("display", "none", "important");
            if (om) om.style.setProperty("display", "none", "important");
            var dtw = iw.querySelector("#midu-dtw");
            if (!dtw) { dtw = document.createElement("div"); dtw.id = "midu-dtw"; }
            var ordered = dtw.parentElement === iw && search && search.parentElement === iw
              && search.nextElementSibling === dtw
              && search.previousElementSibling && search.previousElementSibling.id === "widgets-wrap";
            if (search && !ordered) { iw.appendChild(search); iw.appendChild(dtw); }
            renderWeatherClock();
          }
          // Las capas de servicios deben cargar RECOGIDAS. El initiallyCollapsed del layout no está surtiendo
          // efecto, así que lo forzamos por JS UNA sola vez (cuando las categorías ya existen): plegamos las que
          // estén abiertas. El flag evita volver a plegarlas cuando la persona las abra luego.
          var categoriesCollapsed = false;
          function collapseCategoriesOnce() {
            if (categoriesCollapsed) return;
            var cats = [].slice.call(document.querySelectorAll(".services-group.subgroup > button.group"));
            if (!cats.length) return;   // aún no renderizadas
            categoriesCollapsed = true;
            cats.forEach(function (b) { if (b.getAttribute("aria-expanded") === "true") b.click(); });
          }
          function refresh() { tagWidgets(); openByDefault(); renderAll(); buildSearch(); layoutHeader(); buildNet(); reorderSysWidgets(); collapseCategoriesOnce(); }

          document.addEventListener("click", function (e) {
            if (!e.target.closest) return;
            // Resultados del buscador (clones de tarjeta): dejamos que sus enlaces naveguen, sin plegar/desplegar.
            if (e.target.closest(".midu-sresult")) return;
            if (e.target.closest(".service-icon")) return;   // el ícono siempre enlaza a la URL del servicio
            // Agenda: plegar/desplegar al clic en el título (solo si tiene widget).
            var ag = e.target.closest("#cal-agenda .service-card, #clima-8d .service-card, #cal-mes .service-card");
            if (ag) {
              if (!e.target.closest(".service-title")) return;
              if (!ag.classList.contains("has-widget")) return;
              e.preventDefault(); ag.classList.toggle("expanded"); return;
            }
            // Servicios: el BOTÓN DEL NOMBRE (title-text, que es un <a> a la URL) ahora despliega/pliega la
            // tarjeta en vez de navegar; el ícono conserva su enlace a la URL.
            var svc = e.target.closest(".service-card");
            if (svc && e.target.closest(".service-title-text")) {
              e.preventDefault(); svc.classList.toggle("expanded");
            }
          }, true);

          // Teclado: UNIFICAMOS la búsqueda en NUESTRO buscador y desactivamos el quicklaunch nativo de
          // gethomepage. Ctrl+K enfoca el buscador; y cualquier tecla imprimible fuera de un campo redirige el
          // tecleo a nuestro input (enfocándolo) en vez de abrir la búsqueda nativa. Va en window + captura para
          // anticiparse al handler de gethomepage.
          window.addEventListener("keydown", function (e) {
            var el = e.target;
            var typing = el && (el.tagName === "INPUT" || el.tagName === "TEXTAREA" || el.isContentEditable);
            if ((e.ctrlKey || e.metaKey) && (e.key === "k" || e.key === "K")) {
              var qk = document.querySelector(".midu-search .midu-q");
              if (qk) { e.preventDefault(); e.stopPropagation(); qk.focus(); qk.select(); }
              return;
            }
            if (typing) return;   // si ya se escribe en un campo (incluido nuestro input), no interferimos
            if (e.ctrlKey || e.metaKey || e.altKey) return;
            // Barra espaciadora: solo enfocamos (sin meter un espacio inicial) y cortamos la nativa.
            if (e.key === " " || e.code === "Space") {
              var qs = document.querySelector(".midu-search .midu-q");
              if (qs) { e.preventDefault(); qs.focus(); }
              e.stopPropagation(); return;
            }
            // Cualquier otra tecla imprimible (un solo carácter): enfocamos nuestro input y dejamos que el
            // carácter entre ahí; cortamos la propagación para que gethomepage no abra su búsqueda.
            if (e.key && e.key.length === 1) {
              var qt = document.querySelector(".midu-search .midu-q");
              if (qt && document.activeElement !== qt) qt.focus();
              e.stopPropagation(); return;
            }
          }, true);

          // Servicios: su chevron NO pliega su panel (quedaría vacío); en su lugar pliega/expande TODAS las
          // categorías a la vez. Interceptamos su clic en captura para evitar el plegado nativo de Headless UI.
          document.addEventListener("click", function (e) {
            if (!e.target.closest) return;
            var btn = e.target.closest("button.group");
            if (!btn) return;
            var h = btn.querySelector(":scope > h2.service-group-name");
            if (!h || (h.textContent || "").trim() !== "Servicios") return;
            e.preventDefault(); e.stopPropagation();
            var grp = btn.parentElement;
            var cats = [].slice.call(grp.querySelectorAll(".services-group.subgroup > button.group"));
            var anyOpen = cats.some(function (b) { return b.getAttribute("aria-expanded") === "true"; });
            cats.forEach(function (b) {
              var open = b.getAttribute("aria-expanded") === "true";
              if (anyOpen ? open : !open) b.click();   // alguna abierta -> cerrar todas; ninguna -> abrir todas
            });
          }, true);

          refresh();
          loadData();
          setInterval(loadData, 600000);   // re-lee los JSON cada 10 min (el servidor los regenera cada 15)
          setInterval(renderWeatherClock, 30000);   // mantiene el reloj grande al minuto
          if (window.MutationObserver) {
            new MutationObserver(refresh).observe(document.body, { childList: true, subtree: true });
          }
          // Cuando la Nerd Font termina de cargar, re-renderiza para centrar los glifos del clima por su tinta
          // (si el primer render midió con la fuente de reserva, el centrado quedaría corrido).
          if (document.fonts && document.fonts.ready) document.fonts.ready.then(renderAll);
          // Al cruzar el punto de quiebre estrecho, redibuja la agenda para abreviar/expandir el nombre
          // del calendario (setHTML fuerza el display en línea, así que no sirve un swap solo con CSS).
          if (MQ_ABBR.addEventListener) MQ_ABBR.addEventListener("change", renderAgenda);
          // Lo mismo al cruzar el punto de quiebre pequeño, para abreviar/expandir el día de la semana.
          if (MQ_DOW.addEventListener) MQ_DOW.addEventListener("change", renderAgenda);
        })();
      '';
    };
  };
}
