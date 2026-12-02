#!/bin/bash
set -x
OTOK=$(curl -sk -X POST https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"YUyf3BtKX5KKe4FRf5Sc7NskN/X0RDKz"}' \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
WF_ID=f50d0b2f-e97c-4c26-9be1-7ef5e5b3e6e6
echo "--- latest executions of Self-Healing Infrastructure Validation ($WF_ID):"
curl -sk -H "Authorization: Bearer $OTOK" \
  "https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/executions?workflow_id=$WF_ID&limit=1" \
  | python3 -c 'import json,sys
d=json.load(sys.stdin)
for e in d.get("resources",[]):
    print("execution:", e.get("id"), "| status:", e.get("status"))'
echo "--- finder node output for that run:"
curl -sk -H "Authorization: Bearer $OTOK" \
  "https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/executions?workflow_id=$WF_ID&limit=1" \
  | python3 -c 'import json,sys
d=json.load(sys.stdin)
res=d.get("resources",[])
print(json.dumps(res[0], indent=1)[:3000] if res else "no executions yet")'
