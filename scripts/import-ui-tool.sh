#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-cattle-ai-agent-system}"
CONFIGMAP="${CONFIGMAP:-rancher-ai-ui}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_FILE="${1:-$SCRIPT_DIR/../ui-tools/github-issues-tool.json}"

if [ ! -f "$TOOL_FILE" ]; then
  echo "Tool file not found: $TOOL_FILE" >&2
  exit 1
fi

echo "Importing custom UI tool from $TOOL_FILE into ConfigMap $NAMESPACE/$CONFIGMAP..."

CURRENT_JSON="$(kubectl -n "$NAMESPACE" get configmap "$CONFIGMAP" -o jsonpath='{.data.config}')"

if [ -z "$CURRENT_JSON" ]; then
  echo "ConfigMap $NAMESPACE/$CONFIGMAP does not exist or has no data.config. Open Rancher AI settings first to publish built-in UI tools." >&2
  exit 1
fi

UPDATED_JSON="$(node -e '
  const fs = require("fs");
  const current = JSON.parse(process.argv[1]);
  const tool = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));

  current.tools = Array.isArray(current.tools) ? current.tools : [];
  const idx = current.tools.findIndex((t) => t.name === tool.name);

  if (idx >= 0) {
    current.tools[idx] = tool;
  } else {
    current.tools.push(tool);
  }

  process.stdout.write(JSON.stringify(current));
' "$CURRENT_JSON" "$TOOL_FILE")"

PATCH_PAYLOAD="$(node -e '
  process.stdout.write(JSON.stringify({ data: { config: process.argv[1] } }));
' "$UPDATED_JSON")"

kubectl -n "$NAMESPACE" patch configmap "$CONFIGMAP" --type merge -p "$PATCH_PAYLOAD"

echo "Done! Tool registered in $NAMESPACE/$CONFIGMAP."
