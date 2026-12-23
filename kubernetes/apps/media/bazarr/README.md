# [Bazarr](https://www.bazarr.media/)

Bazarr automatically downloads and manages subtitles for the media library, working alongside Sonarr and Radarr to keep subtitle files in sync with new and existing content.

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Image | `ghcr.io/home-operations/bazarr:1.5.6` | |
| URL | `https://bazarr.ewatkins.dev` | Internal gateway only (`internal.ewatkins.dev` DNS target) |
| Port | `6767` | HTTP |
| Auth | Keycloak OIDC | Client `bazarr`, redirect `https://bazarr.ewatkins.dev/auth/oidc/callback`; set through `DYNACONF_AUTH__*` env vars, which override `config.yaml`. Only the user ID in `OIDC_ALLOWED_SUBJECT` can sign in |
| Timezone | `America/Chicago` | |
| Config storage | `bazarr-config` PVC, 5Gi (`nfs-slow`) | Mounted at `/opt/bazarr/data` and `/config` |
| Media library | NFS `storage.ewatkins.dev:/mnt/user/arrdata` | Mounted at `/mnt/arrdata`; shared with all *arr apps |
| Run as user/group | `99:100` | |
| Memory limit | `1Gi` | |

Saving settings in the UI writes the current values, including these overrides, to `config.yaml`. To turn OIDC off, remove the env vars and also check `auth.type` in that file.

## Secrets

| Secret | Source | Contents |
| --- | --- | --- |
| `bazarr-secret` | Bitwarden Secrets Manager | `OIDC_CLIENT_SECRET`, `OIDC_ALLOWED_SUBJECT` (Keycloak user ID) |
| `bazarr-db-secret` | crunchy-postgres ClusterSecretStore | PostgreSQL connection |

## Links

- [Documentation](https://wiki.bazarr.media/)
- [GitHub Repository](https://github.com/morpheus65535/bazarr)
