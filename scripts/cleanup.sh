#!/usr/bin/env bash
# Delete everything the demo created by removing the resource group.
# Usage: ./scripts/cleanup.sh <resource-group>
set -euo pipefail
RG="${1:?resource group name}"
read -r -p "Delete resource group '$RG' and everything in it? This can't be undone. [y/N] " ok
[[ "$ok" == "y" || "$ok" == "Y" ]] || { echo "Cancelled."; exit 0; }
az group delete -n "$RG" --yes --no-wait
echo "Deletion started. Both resources stay soft-deleted for 48 hours; to reuse the names sooner:"
echo "  az cognitiveservices account purge -g $RG -n <prefix>-cs -l <location>"
echo "  az cognitiveservices account purge -g $RG -n <prefix>-models -l <location>"
