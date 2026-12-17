#!/bin/bash
# Lists AO workflows. The CVE demo content is not seeded yet; this lists
# whatever workflows exist on the (clean) AO install.
# TODO: once the CVE workflows are seeded, name the expected workflow here.
set -x
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
AO_URL=${AO_URL:-https://ao.lab}
AO_PASSWORD=${AO_PASSWORD:-OdnHKvNKsMwANglRdgRunoQY}   # documented in lab module 01
hammer -u admin -p "$SAT_PASSWORD" job-invocation list --search "web1.lab" | head -5
echo '--- AO workflows:'
OTOK=$(curl -sk -X POST "$AO_URL/api/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"admin\",\"password\":\"$AO_PASSWORD\"}" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
curl -sk -H "Authorization: Bearer $OTOK" \
  "$AO_URL/api/v1/workflows" \
  | python3 -c 'import json,sys
for w in json.load(sys.stdin).get("resources",[]):
    print(w["id"], "|", w["name"])'
