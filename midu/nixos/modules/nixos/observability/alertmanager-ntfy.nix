{ inputs, ... }: {
  # Adaptador Alertmanager -> ntfy. Alertmanager solo sabe mandar su JSON crudo por webhook; este
  # servicio lo recibe en loopback, lo traduce a una notificación legible (título, severidad como
  # prioridad, tags) y la publica en ntfy con su formato JSON (respeta UTF-8, p.ej. acentos).
  flake.nixosModules.alertmanager-ntfy = { config, lib, pkgs, cfg, ... }:
  let
    adapter = pkgs.writers.writePython3 "alertmanager-ntfy" { flakeIgnore = [ "E501" ]; } ''
      import http.server
      import json
      import os
      import urllib.request

      NTFY_BASE = "http://127.0.0.1:" + os.environ.get("NTFY_PORT", "2586") + "/"
      TOPIC = os.environ.get("NTFY_TOPIC", "alerts")
      LISTEN_PORT = int(os.environ.get("LISTEN_PORT", "9101"))
      PRIO = {"critical": 5, "warning": 4, "info": 3}


      def publish(alert):
          status = alert.get("status", "firing")
          labels = alert.get("labels", {})
          ann = alert.get("annotations", {})
          name = labels.get("alertname", "alerta")
          sev = labels.get("severity", "info")
          summary = ann.get("summary")
          if not summary:
              summary = ", ".join(k + "=" + v for k, v in labels.items())
          resolved = status == "resolved"
          payload = {
              "topic": TOPIC,
              "title": ("[resuelto] " if resolved else "") + name,
              "message": summary,
              "priority": 2 if resolved else PRIO.get(sev, 3),
              "tags": ["white_check_mark"] if resolved else ["rotating_light"],
          }
          body = json.dumps(payload).encode("utf-8")
          req = urllib.request.Request(NTFY_BASE, data=body, headers={"Content-Type": "application/json"})
          try:
              urllib.request.urlopen(req, timeout=5)
          except Exception:
              pass


      class Handler(http.server.BaseHTTPRequestHandler):
          def do_POST(self):
              length = int(self.headers.get("Content-Length", 0))
              try:
                  data = json.loads(self.rfile.read(length))
              except Exception:
                  self.send_response(400)
                  self.end_headers()
                  return
              for alert in data.get("alerts", []):
                  publish(alert)
              self.send_response(204)
              self.end_headers()

          def log_message(self, *args):
              pass


      if __name__ == "__main__":
          http.server.HTTPServer(("127.0.0.1", LISTEN_PORT), Handler).serve_forever()
    '';
  in {
    systemd.services.alertmanager-ntfy = {
      description = "Adaptador Alertmanager -> ntfy";
      wantedBy    = [ "multi-user.target" ];
      after       = [ "network.target" ];
      serviceConfig = {
        ExecStart   = "${adapter}";
        DynamicUser = true;
        Restart     = "on-failure";
        Environment = [
          "NTFY_PORT=${toString cfg.ntfy_port}"
          "NTFY_TOPIC=alerts"
          "LISTEN_PORT=${toString cfg.alertmanager_ntfy_port}"
        ];
      };
    };
  };
}
