# [Keycloak](https://www.keycloak.org/)

Keycloak is the central identity provider for this cluster. It provides Single Sign-On (SSO) via OIDC for Alexandrie, Paperless-ngx, and Forgejo. It runs with a custom login theme that overrides the default Keycloak UI with a dark frosted-glass design served from a ConfigMap.

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Image | `quay.io/keycloak/keycloak` | Tag in `app/helmrelease.yaml` | Official Keycloak image |
| Chart | `app-template 4.6.2` via `oci://ghcr.io/bjw-s-labs/helm/app-template` | |
| Replicas | 2 | Rolling update with max 1 unavailable |
| Hostname | `https://keycloak.ewatkins.dev` | Also accessible at `auth.ewatkins.dev` |
| DNS | CNAME to Cloudflare Tunnel (`cfargotunnel.com`) | Publicly accessible via Cloudflare Tunnel |
| Routing | Both gateways, one HTTPRoute each | See [Access](#access); HSTS header set (`max-age=31449600; includeSubDomains`) |
| Database | PostgreSQL | JDBC URI sourced from `keycloak-db-secret` (crunchy-postgres user `keycloak-admin`) |
| Admin credentials | `keycloak-admin-secret` | Sourced from Bitwarden Secrets Manager |
| Proxy headers | `xforwarded` | Required behind Envoy Gateway; trusted pod CIDR `10.69.0.0/16` |
| HTTP port | 8080 | Service exposes port 80 → container port 8080 |
| Health/management port | 9000 | Used for startup, readiness, and liveness probes |
| Login theme | `ewatkins` (custom) | Mounted from `keycloak-theme` ConfigMap into `/opt/keycloak/themes/ewatkins/login` |
| Theme caching | Disabled | `KC_SPI_THEME_CACHE_THEMES=false`, `KC_SPI_THEME_STATIC_MAX_AGE=-1` |
| Resources | requests: 100m CPU, 666Mi memory; limits: 2048Mi memory | |

## Access

`keycloak.ewatkins.dev` and `auth.ewatkins.dev` are served by both gateways,
and which one a client reaches depends on its DNS:

| Client | DNS answer | Gateway | `/admin` |
| --- | --- | --- | --- |
| Internet | Cloudflare (DNSEndpoint, `cloudflare-dns`) | external, via the Cloudflare tunnel | Refused for everyone |
| LAN, tailnet | `192.168.40.40` (UniFi, `unifi-dns`) | internal | Management VLAN (`192.168.70.0/24`) and the pod range |

- The pod range is there for the tailnet: the Tailscale subnet router SNATs to
  its pod address, which changes on restart. Pods can already reach the
  `keycloak` Service directly, so it adds no access. The internet can't reach
  the internal gateway: the tunnel only forwards to the external one.
- The client address is the connection's source; neither gateway trusts
  `X-Forwarded-For` (no `clientIPDetection` in their ClientTrafficPolicies).
- The external routes (`keycloak`, `keycloak-admin`) carry
  `external-dns.kubernetes.io/controller: none`, so `unifi-dns` only publishes
  the internal gateway's address. In external-dns v0.24 the route-level
  `target` annotation is ignored (it is read from Gateways only), and the
  `external-dns.alpha.kubernetes.io/` prefix is legacy and not read.
- Tailnet devices must resolve `ewatkins.dev` through the LAN DNS; through
  public DNS they reach the external gateway and get 403 on `/admin`.
- Fallback when the console is unreachable: `kcadm.sh` in a Keycloak pod, as
  the breakglass admin (see the comment in `app/helmrelease.yaml`).

Realm settings live in Keycloak's database, not Git: brute-force detection is
on (10 failures, lockout 1 min growing to 15 min, no permanent lockout) and the
password policy is `length(14) and notUsername and notEmail` (set 2026-12-17).

## Secrets

| Secret | Source | Contents |
| --- | --- | --- |
| `keycloak-admin-secret` | Bitwarden Secrets Manager | Bootstrap admin password (`KC_ADMIN_PASSWORD`) |
| `keycloak-db-secret` | crunchy-postgres ClusterSecretStore | JDBC URI for PostgreSQL user `keycloak-admin` |

## Custom Theme

The `keycloak-theme` ConfigMap provides three files mounted into the `ewatkins` login theme directory:

| File | Mount path |
| --- | --- |
| `theme.properties` | `/opt/keycloak/themes/ewatkins/login/theme.properties` |
| `login.css` | `/opt/keycloak/themes/ewatkins/login/resources/css/login.css` |
| `messages_en.properties` | `/opt/keycloak/themes/ewatkins/login/messages/messages_en.properties` |

The theme inherits from the default `keycloak` parent, hides the username/password form in favor of social provider buttons (GitHub and Google), and applies a dark frosted-glass card with a forest background image.

## Integrated Applications

| App | Protocol | Notes |
| --- | --- | --- |
| [Alexandrie](../../default/alexandrie/README.md) | OIDC | Client ID `alexandrie`, redirect `https://notes.ewatkins.dev/login/oidc/callback`; configured via indexed `OIDC_1_*` env vars |
| [Bazarr](../../media/bazarr/README.md) | OIDC | Client ID `bazarr`, redirect `https://bazarr.ewatkins.dev/auth/oidc/callback`; allowed user ID set in Bitwarden |
| [Paperless-ngx](../../media/paperless/README.md) | OIDC | `allauth.socialaccount.providers.openid_connect` |
| [Profilarr](../../media/profilarr/README.md) | OIDC | Client ID `profilarr`, redirect `https://profilarr.ewatkins.dev/auth/oidc/callback`; no allowlist in the app, so access is restricted on the client |
| [Forgejo](../../development/forgejo/README.md) | OIDC | External authentication only |
| [Homelable](../../default/homelable/README.md) | OIDC | Client ID `homelable`, redirect `https://homelab.ewatkins.dev/api/v1/auth/oidc/callback`; exclusive — replaces local login |
| [Radarr](../../media/radarr/README.md) | OIDC | Client ID `radarr`, redirect `https://radarr.ewatkins.dev/signin-oidc`; one allowed identity, set in Bitwarden |
| [Calagopus](../../default/calagopus/README.md#single-sign-on-keycloak) | OIDC | Client ID `calagopus`, redirect `https://mcpanel.ewatkins.dev/api/auth/oauth/<provider UUID>`; provider set up in the panel's admin area, login only |
| NetBox | OIDC | Client ID `netbox`, redirect `https://ipam.ewatkins.dev/oauth/complete/oidc/`; client role `admin` maps to NetBox superuser; local login form hidden (`LOGIN_FORM_HIDDEN` in the `netbox-sso` ConfigMap) |
| [Sonarr](../../media/sonarr/README.md) | OIDC | Client ID `sonarr`, redirect `https://sonarr.ewatkins.dev/signin-oidc`; one allowed identity, set in Bitwarden |
| [Garage Web UI](../../storage/garage/README.md) | OIDC (Envoy SecurityPolicy) | Client ID `garage-webui`, issuer `https://keycloak.ewatkins.dev/realms/master` |

## Flux Dependencies

The Keycloak Kustomization `dependsOn` the `crunchy-postgres-operator-cluster` Kustomization so the database is available before Keycloak starts.

## Links

- [Documentation](https://www.keycloak.org/documentation)
- [GitHub Repository](https://github.com/keycloak/keycloak)
- [Helm Chart (app-template)](https://github.com/bjw-s-labs/helm-charts)
