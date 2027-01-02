# [Profilarr](https://github.com/Dictionarry-Hub/profilarr)

Profilarr manages Sonarr and Radarr quality profiles, custom formats, quality definitions, naming, media settings and delay profiles from a web UI. It replaced the hourly configarr CronJob on 2026-12-04.

Profiles come from the [TRaSH-Guides PCD](https://github.com/Dictionarry-Hub/trash-pcd), a Profilarr database that tracks TRaSH-Guides. Local tweaks are stored as a user layer on top of that database, so they survive upstream updates.

> [!IMPORTANT]
> All of this configuration lives in Profilarr's SQLite database on the `profilarr-config` PVC, **not in Git**. Change it in the UI; this README records what was set up and why.

## Managed configuration

| Arr | Setting | Value | Deviation from TRaSH |
| --- | --- | --- | --- |
| Sonarr | Quality profile | `WEB-1080p` | Qualities: WEB 1080p, Bluray-1080p, HDTV-1080p, WEB 720p, Bluray-720p, HDTV-720p, Bluray-576p, Bluray-480p, WEB 480p, DVD, SDTV (1080p and below only, with SD fallback for older shows). Upgrade until WEB 1080p / score 10000, minimum score 0 |
| Sonarr | Quality definitions | `TRaSH / Series` | |
| Sonarr | Naming | `TRaSH / Current` | Local copy matching the existing library: `{Series Title} - S{season:00}E{episode:00} - {Episode Title} {Quality Full}`, folders `{Series Title}` / `Season {season}` |
| Radarr | Quality profile | `[SQP] SQP-1 (2160p)` | Renamed from TRaSH's `SQP-1 (2160p)` to match the existing Radarr profile (sync matches by name). Minimum score 0 instead of 1000, so the 1080p/720p fallbacks aren't starved |
| Radarr | Quality definitions | `TRaSH / SQP Streaming` | |
| Radarr | Naming | `TRaSH / Radarr Current` | Local copy matching the existing library: IMDb IDs in file names, `{Movie CleanTitle} ({Release Year}) [tmdbid-{TmdbId}]` folders, Replace Illegal Characters off |
| Both | Media settings | `TRaSH / Default` | |
| Both | Delay profile | `TRaSH / Default` | Usenet and torrent delay set to 600 minutes (10 hours) to match the existing Arr setting; TRaSH's default is 0 |

Sync triggers:

| Section | Trigger |
| --- | --- |
| Quality profiles (+ custom formats) | Hourly at `:00`, same as the old configarr schedule |
| Media management, delay profiles | Manual; these are local settings that don't follow TRaSH |

Drift detection runs daily on both instances and compares what Profilarr would sync against the live Arr config without writing anything.

### Name differences from the old configarr setup

The TRaSH PCD names two custom formats differently from TRaSH-Guides JSON (which configarr used). On the first sync Profilarr created the new names and zeroed the old ones, which were then deleted from the Arrs:

| Arr | Old name | Profilarr name | Notes |
| --- | --- | --- | --- |
| Sonarr | `HULU` | `Hulu` | |
| Radarr | `HDR` | `HDR10` | The PCD's `HDR10` is the broad "any HDR" format (HDR, HDR10, HDR10+, HLG, PQ, DV with HDR10 fallback), scored +500 in SQP-1 |

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Image | `ghcr.io/dictionarry-hub/profilarr:2.3.1` | |
| Parser sidecar | `ghcr.io/dictionarry-hub/profilarr-parser:2.3.1` | Custom format / quality profile testing; keep on the same version as the app |
| URL | `https://profilarr.ewatkins.dev` | Internal gateway only (`internal.ewatkins.dev` DNS target) |
| Port | `6868` | HTTP; parser on `localhost:5000` |
| Auth | Keycloak OIDC + local login | Client `profilarr`, redirect `https://profilarr.ewatkins.dev/auth/oidc/callback`. Profilarr has no user allowlist: anyone Keycloak authenticates for this client gets in, so restrict the client in Keycloak |
| Sonarr / Radarr | `http://{sonarr,radarr}.media.svc.cluster.local` | In-cluster services listen on port 80, not the apps' default ports |
| Config PVC | `profilarr-config`, 2Gi (`nfs-slow`) | Mounted at `/config`; SQLite database, linked PCD clones, logs and backups |
| Run as user/group | `99:100` | Non-root mode; read-only root filesystem |
| Memory limit | `1Gi` (app), `512Mi` (parser) | |

## Secrets

| Secret | Source | Contents |
| --- | --- | --- |
| `profilarr-secret` | Bitwarden Secrets Manager | `OIDC_CLIENT_SECRET` |

## Backups

Profilarr's own backups (Settings → Backups) are written to `/config/backups` on the same PVC. They protect against a bad change, not against losing the volume, so download a copy after significant changes.

## Links

- [Documentation](https://v2.dictionarry.dev/)
- [GitHub Repository](https://github.com/Dictionarry-Hub/profilarr)
- [TRaSH-Guides PCD](https://github.com/Dictionarry-Hub/trash-pcd)
