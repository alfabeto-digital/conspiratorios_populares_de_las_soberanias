{ inputs, ... }: {
  # VPS como `computador` desechable: relay L4 puro. Recibe el :80/:443 público y lo
  # reenvía CIFRADO a Caddy de la midu por un túnel WireGuard, sin terminar TLS ni ver
  # texto claro. HAProxy en `mode tcp` + `send-proxy-v2` antepone PROXY protocol v2 para
  # que Caddy conserve la IP real del cliente. Reemplaza al stack de Pangolin/Gerbil/Traefik.
  flake.nixosModules.wireguard-relay = { config, lib, pkgs, cfg, ... }: {

    # Clave privada WireGuard del VPS (sops). La pública va en la config de la midu (no es secreta).
    sops.secrets.wg_private_key = {};

    # El VPS es el extremo PÚBLICO del túnel; la midu marca hacia aquí (NAT traversal), así que
    # este peer no lleva `endpoint`. `allowedIPs` restringe el túnel a la IP WireGuard de la midu.
    networking.wireguard.interfaces.wg0 = {
      ips            = [ cfg.wg_vps_address ];
      listenPort     = cfg.wg_port;
      privateKeyFile = config.sops.secrets.wg_private_key.path;
      peers = [{
        publicKey  = cfg.wg_midu_pubkey;
        # 10.89.0.2/32 = la midu (relay y AdGuard); midu_lan_ip/32 = IP LAN de la midu, para que el
        # VPS enrute hacia la midu el tráfico de los clientes VPN a los servicios internos (split-horizon).
        allowedIPs = [ "${cfg.wg_midu_address}/32" "${cfg.midu_lan_ip}/32" ];
      }];
    };

    # HAProxy alcanza el backend por el túnel; que arranque tras levantar wg0.
    systemd.services.haproxy = {
      after = [ "wireguard-wg0.service" ];
      wants = [ "wireguard-wg0.service" ];
    };

    services.haproxy = {
      enable = true;
      config = ''
        global
          log stdout format raw local0
          maxconn 2048

        defaults
          mode    tcp
          log     global
          option  tcplog
          timeout connect 10s
          timeout client  1h
          timeout server  1h

        # :443 público -> Caddy de la midu (TLS extremo a extremo; HAProxy no descifra).
        frontend https_in
          bind :443
          default_backend midu_https
        backend midu_https
          server midu ${cfg.wg_midu_address}:443 send-proxy-v2

        # :80 público -> Caddy de la midu (ACME HTTP-01 y redirecciones las hace Caddy).
        frontend http_in
          bind :80
          default_backend midu_http
        backend midu_http
          server midu ${cfg.wg_midu_address}:80 send-proxy-v2
      '';
    };
  };
}
