#!/bin/bash
set -x
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
hammer -u admin -p "$SAT_PASSWORD" job-invocation list --search "web1.lab" | head -5
echo '--- AO executions for Self-Healing Infrastructure Validation:'
OTOK=$(curl -sk -X POST https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"YUyf3BtKX5KKe4FRf5Sc7NskN/X0RDKz"}' \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
curl -sk -H "Authorization: Bearer $OTOK" \
  "https://orchestrator-orchestrator.apps.sno.tmm.lab/api/v1/workflows" \
  | python3 -c 'import json,sys
for w in json.load(sys.stdin).get("resources",[]):
    print(w["id"], "|", w["name"])'
