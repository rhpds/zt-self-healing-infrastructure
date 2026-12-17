#!/bin/bash
# Triggers the CVE Demo Reset workflow to restore the lab for the next
# attendee. The reset workflow is NOT seeded into the AO image yet;
# set RESET_WF (or seed it) and this solves as before. Until then it
# reports and exits 0.
set -x
AO_URL=${AO_URL:-https://ao.lab}
AO_PASSWORD=${AO_PASSWORD:-OdnHKvNKsMwANglRdgRunoQY}   # documented in lab module 01
RESET_WF=${RESET_WF:-}   # TODO: seed workflow id once the CVE content lands in ao-*.lab images
if [ -z "$RESET_WF" ]; then
  echo 'CVE Demo Reset workflow is not seeded yet; nothing to solve.'
  echo 'See the open items in AGENTS.md.'
  exit 0
fi
OTOK=$(curl -sk -X POST "$AO_URL/api/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"admin\",\"password\":\"$AO_PASSWORD\"}" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
curl -sk -X POST -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' \
  -d "{\"workflow_id\":\"$RESET_WF\",\"input\":{}}" \
  "$AO_URL/api/v1/executions"
