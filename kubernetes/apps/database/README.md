# Database

Database operators, clusters, and management tools that back applications across the cluster. All resources deploy into the `database` namespace.

## Apps

| App | Description |
| --- | --- |
| [crunchy-postgres-operator](crunchy-postgres-operator/README.md) | PGO operator (v6.0.0) managing two HA PostgreSQL 16 clusters: a general-purpose 3-replica cluster with PgBouncer and pgBackRest backups to NFS/Garage/R2, and a VectorChord-enabled cluster for Immich |
| [valkey](valkey/README.md) | Shared Valkey (`valkey.database:6379`) for application caches, sessions and job queues; built from the `components/valkey` component, which immich and netbox also use for their own instances |
| [mariadb](mariadb/README.md) | 3-node Galera MariaDB cluster with MaxScale proxy, managed by the MariaDB Operator; hosts databases for Minecraft plugins and the Calagopus database host |
| [redisinsight](redisinsight/README.md) | Web GUI (`redis/redisinsight:3.2.0`) for inspecting and querying Valkey at `https://redis.ewatkins.dev` |
