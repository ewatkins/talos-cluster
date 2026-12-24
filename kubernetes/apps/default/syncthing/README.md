# [Syncthing](https://syncthing.net/)

An always-on Syncthing peer, so devices sync through the cluster even when they are never online at the same time.

| Setting | Value |
| --- | --- |
| UI | `https://syncthing.ewatkins.dev` (internal gateway, Keycloak login via Envoy `SecurityPolicy`) |
| Sync address | `tcp://192.168.40.155:22000` (`${SYNCTHING}`, Cilium LB, TCP + UDP) |
| Config / keys / index | `syncthing-config`, 1Gi `nfs-fast`, at `/var/syncthing/config` |
| Synced folders | `syncthing-data`, 100Gi `nfs-slow`, at `/var/syncthing/data`: put every folder under this path |
| Health | `/rest/noauth/health`, left outside the login for Gatus |

Syncthing's own GUI password is not set: the gateway's Keycloak login is the only way in. The UI shows a "GUI authentication" warning for this; it can be dismissed.

Local discovery (UDP broadcast) does not cross the pod network. On each LAN device, add this peer with the address `tcp://192.168.40.155:22000` (keep `dynamic` too, for when the device is away from home and goes through global discovery or a relay).

## Prerequisites

- Keycloak client `syncthing` (realm `master`, confidential, redirect URI `https://syncthing.ewatkins.dev/oauth2/callback`)
- Bitwarden item `syncthing` with `OIDC_CLIENT_SECRET`
