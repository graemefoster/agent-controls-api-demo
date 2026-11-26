#!/usr/bin/env bash
# Create the resource group, Content Safety resource and judge model, then write .env.
#
# Usage:   ./scripts/deploy.sh <resource-group> <name-prefix> [location]
# Example: ./scripts/deploy.sh rg-agent-controls-api agentctl-api-1234 australiaeast
set -euo pipefail

RG="${1:?resource group name}"
PREFIX="${2:?name prefix (globally unique, lowercase, letters/digits/hyphens)}"
LOCATION="${3:-australiaeast}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== Signed in as: $(az account show --query user.name -o tsv)  ($(az account show --query name -o tsv))"
USER_OID="$(az ad signed-in-user show --query id -o tsv)"

az provider register --namespace Microsoft.CognitiveServices --wait -o none
az group create -n "$RG" -l "$LOCATION" -o none
echo "== Deploying Content Safety resource and judge model (a few minutes)..."
OUT="$(az deployment group create -g "$RG" -n agent-controls-api-demo \
  -f "$ROOT/infra/main.bicep" \
  -p namePrefix="$PREFIX" location="$LOCATION" userObjectId="$USER_OID" \
  --query properties.outputs -o json)"

get() { python3 -c "import json,sys; print(json.load(sys.stdin)['$1']['value'])" <<<"$OUT"; }

cat > "$ROOT/.env" <<EOF
CONTENT_SAFETY_ACCOUNT_ID=$(get contentSafetyAccountId)
AGENT_CONTROLS_ENDPOINT=$(get agentControlsEndpoint)
JUDGE_ENDPOINT=$(get judgeEndpoint)
MODEL=$(get modelDeployment)
EOF

echo "== Wrote .env:"
cat "$ROOT/.env"
echo
echo "Next: python app/publish_policy.py   (role assignments can take a few minutes to apply)"
