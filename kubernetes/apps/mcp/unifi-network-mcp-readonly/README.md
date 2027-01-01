# unifi-network-mcp-readonly

A second copy of [unifi-network-mcp](../unifi-network-mcp/README.md) for [Hermes](../../ai/hermes), limited to reads by `UNIFI_MAX_EFFECT=read` and `UNIFI_NETWORK_READ_ONLY=true`. Endpoint: `http://unifi-network-mcp-readonly.mcp.svc.cluster.local:3000/mcp`.

- **Why a second copy:** the main server allows changes and has no login, and read-only mode applies to a whole server.
- **No route:** only the Hermes pod may connect (`app/networkpolicy.yaml`). Hermes' own egress policy keeps it away from the main server.
- It shares `unifi-network-mcp-secret`, so the read-only limit comes from this server, not from the UniFi account.
