#!/bin/bash
set -x
OTOK=$(curl -sk -X POST https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"YUyf3BtKX5KKe4FRf5Sc7NskN/X0RDKz"}' \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
RESET_WF=e87aed08-9216-4fa4-9211-43b3137bcb79
curl -sk -X POST -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' \
  -d "{\"workflow_id\":\"$RESET_WF\",\"input\":{}}" \
  "https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/executions"
