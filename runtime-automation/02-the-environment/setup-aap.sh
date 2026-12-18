#!/bin/sh
# Module 2 ("The environment") — runtime wiring, runs on aap.lab.
# See docs/lab-build-status.md ("Module 2 runtime wiring") and AGENTS.md entry 25.
#
# Wires up everything the attendee touches in this module:
#   - the controller project (`self-healing-lab`, required by the relay job
#     template) and the EDA project + rulebook `satellite-rex-events.yml`
#   - the EDA credential, event stream, AYW token and `Satellite REX Events`
#     activation
#   - the Satellite webhook `AAP EDA Webhook` (+ custom payload template)
#
# Idempotent by construction: every step checks before creating; re-running
# converges. Deliberately no waits or polling: if a dependency (project sync,
# API availability) is not ready, the script fails loudly and the stage is
# reported failed - reload the module to re-run. See AGENTS.md "minimal
# complexity" and decision log entry 25.
set -x

AAP=https://aap.lab
SAT=https://satellite.lab
AAP_U=admin
AAP_P=NR0vllLwgbH0wFC3qH7ymuKj
SAT_U=admin
SAT_P=bc31c9a6-9ff0-11ec-9587-00155d1b0702

# Static lab credential for the Satellite -> EDA event stream webhook auth.
# Public by design (like the module 01 lab image credentials); see AGENTS.md
# "Credentials policy".
EDA_USER=satellite-rex-events
EDA_PASS=16f53b540d8cc6b0e7cf2825d70974259236630d

ORG_ID=1
LOCATION_ID=2
DE_ID=1
GIT_URL=git://ao.lab:9419/self-healing-lab
TOKEN_NAME='Self-Healing Lab EDA'

# Single-shot JSON helpers. jq is not guaranteed; python3 is.
aap() { curl -sk --fail-with-body -u "$AAP_U:$AAP_P" "$@"; }
sat() { curl -sk --fail-with-body -u "$SAT_U:$SAT_P" "$@"; }
jfield() { python3 -c "import json,sys
try:
    d=json.load(sys.stdin)
except Exception:
    sys.exit(0)
r=d if isinstance(d,list) else d.get('results',d.get('resources',[]))
print(r[0].get('$1','') if r else d.get('$1','') if isinstance(d,dict) else '')"; }

# --- controller project (needed by the relay job template) -----------------
PID=$(aap "$AAP/api/controller/v2/projects/?name=self-healing-lab" | jfield id)
if [ -z "$PID" ]; then
  PID=$(aap -X POST "$AAP/api/controller/v2/projects/" -H 'Content-Type: application/json' \
    -d "{\"name\":\"self-healing-lab\",\"scm_type\":\"git\",\"scm_url\":\"$GIT_URL\",\"organization\":$ORG_ID}" | jfield id)
fi
# Trigger a sync only if none ever ran.
CLAST=$(aap "$AAP/api/controller/v2/projects/$PID/" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status","") if isinstance(d,dict) else "")')
case "$CLAST" in
  successful|running) ;;
  *) aap -X POST "$AAP/api/controller/v2/projects/$PID/sync/" >/dev/null || true ;;
esac

# --- EDA project + rulebook --------------------------------------------------
EPID=$(aap "$AAP/api/eda/v1/projects/?name=self-healing-lab" | jfield id)
if [ -z "$EPID" ]; then
  EPID=$(aap -X POST "$AAP/api/eda/v1/projects/" -H 'Content-Type: application/json' \
    -d "{\"name\":\"self-healing-lab\",\"url\":\"$GIT_URL\",\"organization_id\":$ORG_ID,\"scm_type\":\"git\"}" | jfield id)
fi
MLS=$(aap "$AAP/api/eda/v1/projects/$EPID/" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("last_successful_run") or "")')
if [ -z "$MLS" ]; then
  aap -X POST "$AAP/api/eda/v1/projects/$EPID/sync/" >/dev/null || true
fi

# Rulebook registered by the EDA project sync. If not there yet, fail loudly
# and let the attendee reload module 2 (re-runs are cheap).
RB_JSON=$(aap "$AAP/api/eda/v1/rulebooks/?name=satellite-rex-events")
RULEBOOK_ID=$(printf '%s' "$RB_JSON" | jfield id)
if [ -z "$RULEBOOK_ID" ]; then
  RB_JSON=$(aap "$AAP/api/eda/v1/rulebooks/")
  RULEBOOK_ID=$(printf '%s' "$RB_JSON" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for r in d.get("results",[]):
    if r.get("name","").startswith("satellite-rex-events"):
        print(r["id"]); break')
fi
if [ -z "$RULEBOOK_ID" ]; then
  echo "ERROR: rulebook satellite-rex-events is not registered yet (EDA project sync pending)." >&2
  echo "Reload module 2 to re-run this wiring." >&2
  exit 1
fi
read RB_NAME RB_HASH <<EOF
$(aap "$AAP/api/eda/v1/rulebooks/$RULEBOOK_ID/sources/" | python3 -c 'import json,sys
d=json.load(sys.stdin)
r=d.get("results",[])
print(r[0]["name"], r[0]["rulebook_hash"]) if r else print("satellite_rex_events", "")')
EOF
[ -z "$RB_HASH" ] && { echo "ERROR: could not read rulebook_hash for rulebook $RULEBOOK_ID" >&2; exit 1; }

# --- EDA credential (Basic Event Stream auth) --------------------------------
# set +x: the basic-auth password must not land in the runner's log.
set +x
CID=$(aap "$AAP/api/eda/v1/eda-credentials/?name=satellite-rex-events" | jfield id)
if [ -z "$CID" ]; then
  CID=$(aap -X POST "$AAP/api/eda/v1/eda-credentials/" -H 'Content-Type: application/json' -d "{
    \"name\": \"satellite-rex-events\",
    \"credential_type_id\": 7,
    \"organization_id\": $ORG_ID,
    \"inputs\": {\"auth_type\": \"basic\", \"username\": \"$EDA_USER\", \"password\": \"$EDA_PASS\", \"http_header_key\": \"Authorization\"}
  }" | jfield id)
fi
set -x

# --- EDA event stream --------------------------------------------------------
SID=$(aap "$AAP/api/eda/v1/event-streams/?name=satellite-rex-events" | jfield id)
if [ -z "$SID" ]; then
  STREAM_JSON=$(aap -X POST "$AAP/api/eda/v1/event-streams/" -H 'Content-Type: application/json' \
    -d "{\"name\":\"satellite-rex-events\",\"eda_credential_id\":$CID,\"organization_id\":$ORG_ID}")
  SID=$(printf '%s' "$STREAM_JSON" | jfield id)
fi
STREAM_JSON=$(aap "$AAP/api/eda/v1/event-streams/?name=satellite-rex-events")
SID=$(printf '%s' "$STREAM_JSON" | jfield id)
INGEST_URL=$(printf '%s' "$STREAM_JSON" | jfield url)
# Fallback: build the ingest URL from the stream uuid if the url field is absent.
if [ -z "$INGEST_URL" ]; then
  STREAM_UUID=$(printf '%s' "$STREAM_JSON" | jfield uuid)
  [ -n "$STREAM_UUID" ] && INGEST_URL="https://aap.lab/eda-event-streams/api/eda/v1/external_event_stream/$STREAM_UUID/post/"
fi
[ -z "$INGEST_URL" ] && { echo "ERROR: cannot determine event stream ingest URL" >&2; exit 1; }

# --- AYW token (lets the EDA activation call the controller) -----------------
# set +x: the token plaintext must not land in the runner's log.
set +x
# AAP 2.5+: the gateway mints the token; EDA keeps its own registry of them
# at /api/eda/v1/users/me/awx-tokens/ (the activation references THAT id).
TID=$(aap "$AAP/api/eda/v1/users/me/awx-tokens/" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('name')=='$TOKEN_NAME': print(r['id']); break")
if [ -z "$TID" ]; then
  GW_JSON=$(aap -X POST "$AAP/api/gateway/v1/tokens/" -H 'Content-Type: application/json' \
    -d "{\"description\":\"$TOKEN_NAME\",\"scope\":\"write\",\"expires\":\"$(python3 -c 'import datetime;print((datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(days=364)).strftime("%Y-%m-%dT00:00:00Z"))')\"}")
  GW_TOKEN=$(printf '%s' "$GW_JSON" | python3 -c 'import json,sys;print(json.load(sys.stdin)["token"])')
  TID=$(aap -X POST "$AAP/api/eda/v1/users/me/awx-tokens/" -H 'Content-Type: application/json' \
    -d "{\"name\":\"$TOKEN_NAME\",\"description\":\"Written by the module 2 wiring; lets the Satellite REX Events activation call the controller\",\"token\":\"$GW_TOKEN\"}" | jfield id)
fi
set -x

# --- EDA activation ----------------------------------------------------------
AID=$(aap "$AAP/api/eda/v1/activations/" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('name')=='Satellite REX Events': print(r['id']); break")
if [ -z "$AID" ]; then
  SM=$(python3 -c "print('- source_name: $RB_NAME\n  event_stream_id: $SID\n  event_stream_name: satellite-rex-events\n  rulebook_hash: $RB_HASH\n')")
  SM_JSON=$(python3 -c "import json;print(json.dumps('''$SM'''))")
  AID=$(aap -X POST "$AAP/api/eda/v1/activations/" -H 'Content-Type: application/json' -d "{
    \"name\": \"Satellite REX Events\",
    \"organization_id\": $ORG_ID,
    \"is_enabled\": true,
    \"decision_environment_id\": $DE_ID,
    \"rulebook_id\": $RULEBOOK_ID,
    \"restart_policy\": \"on-failure\",
    \"log_level\": \"error\",
    \"awx_token_id\": $TID,
    \"eda_credentials\": [],
    \"source_mappings\": $SM_JSON
  }" | jfield id)
fi

# --- Satellite webhook template ----------------------------------------------
TPL_ID=$(sat "$SAT/api/v2/webhook_templates" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for r in d.get("results",[]):
    if r.get("name")=="Self-Healing Infrastructure - Payload":
        print(r["id"]); break')
if [ -z "$TPL_ID" ]; then
  TPL_BODY=$(python3 -c 'import json
print(json.dumps({"webhook_template":{
  "name":"Self-Healing Infrastructure - Payload",
  "description":"Minimal payload for the self-healing-cve lab flow: event_name + job_invocation_id",
  "template":"<%= payload({ job_invocation_id: @object.job_invocation_id }) %>",
  "locations":[{"id":2}],
  "organizations":[{"id":1}],
  "snippet":False}}))')
  TPL_ID=$(sat -X POST "$SAT/api/v2/webhook_templates" -H 'Content-Type: application/json' -d "$TPL_BODY" | jfield id)
  [ -z "$TPL_ID" ] && TPL_ID=$(sat "$SAT/api/v2/webhook_templates" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for r in d.get("results",[]):
    if r.get("name")=="Self-Healing Infrastructure - Payload":
        print(r["id"]); break')
fi

# --- Satellite webhook ---------------------------------------------------------
# set +x: the webhook basic-auth password must not land in the runner's log.
set +x
WH_ID=$(sat "$SAT/api/v2/webhooks" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for r in d.get("results",[]):
    if r.get("name")=="AAP EDA Webhook":
        print(r["id"]); break')
if [ -z "$WH_ID" ]; then
  WH_BODY=$(python3 -c 'import json
print(json.dumps({"webhook":{
  "name":"AAP EDA Webhook",
  "event":"actions.remote_execution.run_host_job_succeeded",
  "http_method":"POST",
  "http_content_type":"application/json",
  "target_url":"'"$INGEST_URL"'",
  "user":"'"$EDA_USER"'",
  "password":"'"$EDA_PASS"'",
  "verify_ssl":False,
  "enabled":True,
  "webhook_template_id":'"$TPL_ID"'}}))')
  WH_ID=$(sat -X POST "$SAT/api/v2/webhooks" -H 'Content-Type: application/json' -d "$WH_BODY" | jfield id)
  [ -z "$WH_ID" ] && WH_ID=$(sat "$SAT/api/v2/webhooks" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for r in d.get("results",[]):
    if r.get("name")=="AAP EDA Webhook":
        print(r["id"]); break')
fi
set -x

# --- fail loudly if anything is incomplete -------------------------------------
INCOMPLETE=""
for v in "controller project:$PID" "EDA project:$EPID" "rulebook:$RULEBOOK_ID" "EDA credential:$CID" "event stream:$SID" "AYW token:$TID" "activation:$AID" "webhook template:$TPL_ID" "webhook:$WH_ID"; do
  n=${v%%:*}; val=${v#*:}
  [ -z "$val" ] && INCOMPLETE="$INCOMPLETE $n"
done
[ -n "$INCOMPLETE" ] && { echo "ERROR: wiring incomplete:$INCOMPLETE - fix the cause and reload module 2" >&2; exit 1; }

echo "SUCCESS: module 2 wiring complete (controller project=$PID eda project=$EPID rulebook=$RULEBOOK_ID activation=$AID stream=$SID webhook=$WH_ID)"
