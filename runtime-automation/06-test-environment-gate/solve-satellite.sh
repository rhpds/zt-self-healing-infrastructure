#!/bin/bash
# Approves the test-environment (pre-production) gate of the CVE workflow.
set -x
AO_URL=${AO_URL:-https://ao.lab}
AO_PASSWORD=${AO_PASSWORD:-OdnHKvNKsMwANglRdgRunoQY}   # documented in lab module 01
OTOK=$(curl -sk -X POST "$AO_URL/api/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"admin\",\"password\":\"$AO_PASSWORD\"}" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
PENDING=$(curl -sk -H "Authorization: Bearer $OTOK" \
  "$AO_URL/api/v1/approvals?limit=10" \
  | python3 -c 'import json,sys
for a in json.load(sys.stdin).get("resources",[]):
    if a.get("status") == "pending" and a.get("approval_node_id") == "approve_validation":
        print(a["id"]); break')
if [ -z "$PENDING" ]; then
  echo "No pending test-environment gate found; it may already be approved or not yet reached."
  exit 0
fi
echo "approving $PENDING"
curl -sk -X PATCH -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' \
  -d '{"status":"approved","notes":"approved from lab console"}' \
  "$AO_URL/api/v1/approvals/$PENDING"
