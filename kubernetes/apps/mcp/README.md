# MCP

Model Context Protocol servers that expose cluster-adjacent systems as tools for LLM agents. Each server speaks streamable HTTP so agents (Claude Code, Open WebUI, n8n) can attach over the network rather than spawning a local stdio process.

## Apps

| App | Description |
| --- | --- |
| [kubernetes-mcp](kubernetes-mcp/README.md) | Read-only view of this cluster, in-cluster only, for Hermes |
| [proxmox-mcp](proxmox-mcp/README.md) | Proxmox VE tools at `proxmox-mcp.ewatkins.dev` |
| [unifi-network-mcp](unifi-network-mcp/README.md) | UniFi Network controller tools at `unifi-mcp.ewatkins.dev` |
| [unifi-network-mcp-readonly](unifi-network-mcp-readonly/README.md) | Read-only copy of the UniFi tools, in-cluster only, for Hermes |
