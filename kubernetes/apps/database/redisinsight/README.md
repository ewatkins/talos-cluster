# [RedisInsight](https://github.com/redis/RedisInsight)

A web-based GUI for exploring and managing Redis-compatible databases. Used to query and inspect Valkey: connect with the standard Redis connection format (`valkey.database.svc.cluster.local:6379`, or `immich-valkey.media` / `netbox-valkey.default`).

## Configuration

| Setting | Value |
| --- | --- |
| Chart | `bjw-s/app-template` (`chartRef` to the `app-template` OCIRepository) |
| Image | `redis/redisinsight:3.2.0` |
| Strategy | Recreate |
| Port | 5540 |
| URL | `https://redis.ewatkins.dev` (internal gateway) |
| CPU request | 15m |
| Memory limit | 204 Mi |
| Logging | stdout only (`RI_STDOUT_LOGGER=true`, `RI_FILES_LOGGER=false`) |
| Security | all capabilities dropped, `allowPrivilegeEscalation: false` |

The Kubernetes Service is named `redisinsight-svc` (not `redisinsight`) to avoid conflicts with the `REDISINSIGHT_HOST` and `REDISINSIGHT_PORT` environment variables that the application reads.

## Links

- [Documentation](https://redis.io/docs/latest/connect/insight/)
- [GitHub Repository](https://github.com/redis/RedisInsight)
