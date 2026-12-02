#!/bin/bash
set -x
OTOK=$(curl -sk -X POST https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"YUyf3BtKX5KKe4FRf5Sc7NskN/X0RDKz"}' \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
PENDING=$(curl -sk -H "Authorization: Bearer $OTOK" \
  "https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/approvals?limit=10" \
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
  "https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/approvals/$PENDING"
