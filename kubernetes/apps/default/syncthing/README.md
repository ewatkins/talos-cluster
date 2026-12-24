# [Syncthing](https://syncthing.net/)

An always-on Syncthing peer, so devices sync through the cluster even when they are never online at the same time.

| Setting | Value |
| --- | --- |
| UI | `https://syncthing.ewatkins.dev` (internal gateway, Keycloak login via Envoy `SecurityPolicy`) |
| Sync address | `tcp://192.168.40.155:22000` (`${SYNCTHING}`, Cilium LB, TCP + UDP) |
| Config / keys / index | `syncthing-config`, 1Gi `nfs-fast`, at `/var/syncthing/config` |
| Synced folders | `syncthing-data`, 100Gi `nfs-slow`, at `/var/syncthing/data`: put every folder under this path |
| Health | `/rest/noauth/health`, left outside the login for Gatus |

Syncthing's own GUI login is set too (user and password in the Bitwarden item `syncthing`), because the ClusterIP service `syncthing-app:8384` is reachable from any pod without going through Keycloak. In the browser you only log in to Keycloak: the gateway sends the Syncthing credentials on every request (`HTTPRouteFilter` `syncthing-gui-credential`, fed by the `syncthing-gui` ExternalSecret).

The password lives in Syncthing's `config.xml` on `syncthing-config`. To set or rotate it, change GUI_PASSWORD in Bitwarden, then in the pod:

```bash
K=$(sed -n 's:.*<apikey>\(.*\)</apikey>.*:\1:p' /var/syncthing/config/config.xml)
syncthing cli --gui-address 127.0.0.1:8384 --gui-apikey "$K" config gui user set admin
syncthing cli --gui-address 127.0.0.1:8384 --gui-apikey "$K" config gui password set '<GUI_PASSWORD>'
```

Local discovery (UDP broadcast) does not cross the pod network. On each LAN device, add this peer with the address `tcp://192.168.40.155:22000` (keep `dynamic` too, for when the device is away from home and goes through global discovery or a relay).

## Prerequisites

- Keycloak client `syncthing` (realm `master`, confidential, redirect URI `https://syncthing.ewatkins.dev/oauth2/callback`)
- Bitwarden item `syncthing` with `OIDC_CLIENT_SECRET`
