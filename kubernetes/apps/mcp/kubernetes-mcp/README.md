# kubernetes-mcp

Read-only Kubernetes tools for [Hermes](../../ai/hermes), at `http://kubernetes-mcp.mcp.svc.cluster.local:8080/mcp`.

- **RBAC is the real limit:** `app/rbac.yaml` grants only `get`, `list` and `watch`, and leaves out Secrets and ConfigMaps. The server's own `read_only` setting is a second layer.
- **No route and no login:** the server has no authentication, so `app/networkpolicy.yaml` admits only the Hermes pod. Do not add an HTTPRoute without adding authentication.
- Pod logs and specs are readable, and what Hermes reads goes to its model provider.
