#!/bin/bash
# Shows the latest runs of the CVE validation workflow.
# The workflow is NOT seeded into the AO image yet; set WF_ID (or seed it)
# and this solves as before. Until then it reports and exits 0.
set -x
AO_URL=${AO_URL:-https://ao.lab}
AO_PASSWORD=${AO_PASSWORD:-OdnHKvNKsMwANglRdgRunoQY}   # documented in lab module 01
WF_ID=${WF_ID:-}   # TODO: seed workflow id once the CVE content lands in ao-*.lab images
if [ -z "$WF_ID" ]; then
  echo 'Self-Healing Infrastructure Validation workflow is not seeded yet; nothing to solve.'
  echo 'See the open items in AGENTS.md.'
  exit 0
fi
OTOK=$(curl -sk -X POST "$AO_URL/api/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"admin\",\"password\":\"$AO_PASSWORD\"}" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
echo "--- latest executions of Self-Healing Infrastructure Validation ($WF_ID):"
curl -sk -H "Authorization: Bearer $OTOK" \
  "$AO_URL/api/v1/executions?workflow_id=$WF_ID&limit=1" \
  | python3 -c 'import json,sys
d=json.load(sys.stdin)
for e in d.get("resources",[]):
    print("execution:", e.get("id"), "| status:", e.get("status"))'
echo "--- finder node output for that run:"
curl -sk -H "Authorization: Bearer $OTOK" \
  "$AO_URL/api/v1/executions?workflow_id=$WF_ID&limit=1" \
  | python3 -c 'import json,sys
d=json.load(sys.stdin)
res=d.get("resources",[])
print(json.dumps(res[0], indent=1)[:3000] if res else "no executions yet")'
