# relay del túnel cifrado en contenedores (Ruta B)

Este directorio despliega el `computador` desechable como relay del túnel cifrado usando contenedores,
para correr en cualquier sistema operativo con Podman o Docker. Replica en función al módulo NixOS
`wireguard-relay.nix` de la Ruta A, para `contextos` donde no usamos NixOS en el `computador` desechable.

## las rutas para conectarse a internet

El `computador` desechable filtra el tráfico de entrada sin almacenar `datos`. Tenemos tres rutas según
cómo lo desplegamos:

- **Ruta A (NixOS)**: el `computador` desechable es un VPS arrendado con NixOS; el relay se declara en
  `wireguard-relay.nix`.
- **Ruta B (Podman, cualquier SO)**: el `computador` desechable es un VPS arrendado con cualquier SO; el
  relay corre en contenedores con la configuración de este directorio.
- **Ruta C (Cloudflare)**: el `computador` desechable es una cuenta de Cloudflare. Cloudflare se dedica
  explícitamente a monitorear patrones de tráfico con propósitos comerciales, así que esta ruta cede esa
  visibilidad a cambio de no arrendar un VPS.

En las Rutas A y B el relay usa WireGuard como protocolo del túnel y HAProxy como reenviador de capa 4.
HAProxy trabaja en `mode tcp`: reenvía el tráfico cifrado sin terminar TLS, de modo que el `computador`
desechable nunca ve texto claro. Con `send-proxy-v2` antepone el PROXY protocol v2 para que Caddy, en el
`computador` local, conserve la IP real de quien se conecta.

## qué contiene

- `docker-compose.yml`: dos contenedores que comparten namespace de red, WireGuard (extremo público) y
  HAProxy (reenvío :80/:443 hacia el `computador` local).
- `haproxy.cfg`: el reenvío L4 con PROXY protocol, idéntico en función al de la Ruta A.
- `wireguard/wg_confs/wg0.conf.template`: plantilla del extremo del túnel; la rellenamos con las claves.

## replicación

Lo hacemos en el `computador` desechable.

1. Generamos el par de claves WireGuard de este `computador` desechable:
   ```sh
   priv=$(wg genkey); echo "privada: $priv"; echo "pública: $(printf '%s' "$priv" | wg pubkey)"
   ```
   La pública la registramos en el `computador` local como el peer del túnel.

2. Copiamos la plantilla y la rellenamos:
   ```sh
   cp wireguard/wg_confs/wg0.conf.template wireguard/wg_confs/wg0.conf
   ```
   En `wg0.conf` ponemos la clave privada de este `computador` desechable y la clave pública del
   `computador` local. `wg0.conf` está en `.gitignore` y nunca se commitea.

3. Levantamos el relay:
   ```sh
   podman compose up -d     # o: docker compose up -d
   ```

4. Abrimos en el firewall del `computador` desechable el UDP `51820` (WireGuard) y los TCP `80` y `443`.

## el otro extremo

El `computador` local marca hacia este relay (NAT traversal) y Caddy acepta el PROXY protocol para leer
la IP real. Esa parte se configura en el `computador` local, igual que en la Ruta A: ver
`modules/nixos/network/wireguard-client.nix` y el branch `tunnel_type == "wireguard"` de `caddy.nix`.
