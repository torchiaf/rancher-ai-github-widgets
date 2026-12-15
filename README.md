# Rancher AI GitHub Widgets

Custom Rancher UI extension that registers GitHub UI tool widgets for the **Rancher AI Assistant (Liz)** GitHub custom agent.

## How it works

1. **Extension registration**: Registers the dynamic Vue component `rancher-ai-ui-tool-show-github-issues` with Rancher's extension manager (`pkg/rancher-ai-github-widgets/index.ts`).
2. **Cluster UI tool definition**: `ui-tools/github-issues-tool.json` defines the `show-github-issues` UI tool (`metadata.custom: true`) for the GitHub agent.
3. **Inline rendering in Liz**: When the GitHub agent returns issues, Liz invokes `show-github-issues`, and `rancher-ai-ui` automatically resolves `rancher-ai-ui-tool-show-github-issues` and renders `GitHubIssuesWidget.vue` inline inside the chat message.

## Setup

### 1. Build & serve the extension

```bash
yarn install
yarn build-pkg rancher-ai-github-widgets
yarn serve-pkgs
```

Then load the extension in Rancher (**Extensions → Developer Load**).

### 2. Import the GitHub UI tool into the cluster

```bash
./scripts/import-ui-tool.sh
```

This merges `ui-tools/github-issues-tool.json` into the `cattle-ai-agent-system/rancher-ai-ui` ConfigMap (idempotent; preserved across built-in UI tool updates).

### 3. Ask Liz

With your GitHub `AIAgentConfig` enabled, ask Liz:

> *"Show me the open issues in rancher/rancher-ai-ui"*

Liz will call the GitHub MCP server, invoke `show-github-issues`, and render the interactive GitHub issues table right inside the chat message.
