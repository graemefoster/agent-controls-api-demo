#!/usr/bin/env bash
# Call the Agent Controls API (Unified Moderate) with each request in requests/.
#
#   ./scripts/call-api.sh                                  # run every request in requests/
#   ./scripts/call-api.sh requests/output-kubernetes.json  # run one, print the full response
#
# Needs .env from deploy.sh and POLICY_ID from publish_policy.py.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
set -a; source "$ROOT/.env"; set +a
: "${POLICY_ID:?No POLICY_ID in .env. Run python app/publish_policy.py first.}"

# 2026-09-01-preview is the version the service answers today (tested in Australia East and
# East US 2). Microsoft's quickstart shows 2026-10-15-preview, which uses a different request
# format and returned 404 in both regions.
API_VERSION="${UNIFIED_MODERATE_API_VERSION:-2026-09-01-preview}"
TOKEN="$(az account get-access-token --resource https://cognitiveservices.azure.com --query accessToken -o tsv)"
URL="$AGENT_CONTROLS_ENDPOINT/contentsafety/content:unifiedModerate?api-version=$API_VERSION"

# Add the policy ID to a request file and print it.
read -r -d '' PREPARE_PY <<'EOF' || true
import json, os, sys
body = json.load(open(sys.argv[1]))
body["policyId"] = os.environ["POLICY_ID"]
print(json.dumps(body))
EOF

# Turn "<json body>\n<http status>" into one summary line.
read -r -d '' SUMMARY_PY <<'EOF' || true
import json, sys
body, _, status = sys.stdin.read().rpartition("\n")
try:
    r = json.loads(body)
except ValueError:
    print(f"HTTP {status}: {body[:200]}")
    sys.exit()
if status != "200":
    print(f"HTTP {status}: {json.dumps(r)[:200]}")
    sys.exit()
verdict = r.get("verdict", "?")
reason = r.get("reason") or (r.get("acsVerdict") or {}).get("reason") or ""
print(f"{verdict:<8} {reason}")
EOF

# Print the full response, pretty.
read -r -d '' FULL_PY <<'EOF' || true
import json, sys
body, _, status = sys.stdin.read().rpartition("\n")
print("HTTP", status)
try:
    print(json.dumps(json.loads(body), indent=2))
except ValueError:
    print(body)
EOF

call() {
  python3 -c "$PREPARE_PY" "$1" | curl -sS -X POST "$URL" \
    -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
    -w '\n%{http_code}' -d @-
}

if [[ $# -eq 1 ]]; then
  echo "== $(basename "$1")"
  call "$1" | python3 -c "$FULL_PY"
  exit 0
fi

printf "%-26s %-8s %s\n" "REQUEST" "VERDICT" "REASON"
for f in "$ROOT"/requests/*.json; do
  printf "%-26s " "$(basename "$f" .json)"
  call "$f" | python3 -c "$SUMMARY_PY"
done
