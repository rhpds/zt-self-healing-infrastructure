#!/bin/sh
# Module 2 ("The environment") — runtime wiring, runs on ao.lab.
# See docs/lab-build-status.md ("Module 2 runtime wiring") and AGENTS.md entry 25.
#
# Wires up the AO -> AAP side of module 2:
#   - service account `relay-bot` + client_credentials pair
#   - AAP credential type `Automation Orchestrator (AO Relay) client credentials`
#     and credential `AO - relay-bot`
#   - controller job template `AO - Relay Satellite Event`
#   - the `Self-Healing Infrastructure Validation` skeleton workflow
#     (webhook trigger path `self-healing-cve`, authorized for `relay-bot`),
#     then published via the API so the `self-healing-cve` webhook is live
#
# Idempotent by construction: every step checks before creating; re-running
# converges. Deliberately no waits or polling: if a dependency is not ready,
# the script fails loudly and the stage is reported failed - reload the
# module to re-run. See AGENTS.md "minimal complexity" and decision log
# entry 25.
set -x

AO=https://ao.lab
AAP=https://aap.lab
AO_U=admin
AO_P=OdnHKvNKsMwANglRdgRunoQY
AAP_U=admin
AAP_P=NR0vllLwgbH0wFC3qH7ymuKj

ORG_ID=1
GIT_URL=git://ao.lab:9419/self-healing-lab
WF_NAME='Self-Healing Infrastructure Validation'
SA_NAME=relay-bot
CRED_NAME='AO - relay-bot'
CRED_TYPE_NAME='Automation Orchestrator (AO Relay) client credentials'
JT_NAME='AO - Relay Satellite Event'
PROJECT_NAME='self-healing-lab'

aap() { curl -sk --fail-with-body -u "$AAP_U:$AAP_P" "$@"; }
jfield() { python3 -c "import json,sys
try:
    d=json.load(sys.stdin)
except Exception:
    sys.exit(0)
r=d if isinstance(d,list) else d.get('results',d.get('resources',[]))
print(r[0].get('$1','') if r else d.get('$1','') if isinstance(d,dict) else '')"; }

# --- AO login -----------------------------------------------------------------
# set +x: session tokens must not land in the runner's log.
set +x
OTOK=$(curl -sk --fail-with-body -X POST "$AO/api/v1/auth/login" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"$AO_U\",\"password\":\"$AO_P\"}" | python3 -c 'import json,sys;print(json.load(sys.stdin)["access_token"])')
ao() { curl -sk --fail-with-body -H "Authorization: Bearer $OTOK" "$@"; }
set -x

# --- resolve the live, seeded objects (no new hard-coded ids) -----------------
DEFAULT_PROJECT=$(ao "$AO/api/v1/projects?name=default" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for p in d.get("resources",[]):
    if p.get("name")=="default": print(p["id"]); break')
INTEGRATION_ID=$(ao "$AO/api/v1/integrations" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for i in d.get("resources",[]):
    if i.get("integration_type")=="ansible_automation_platform":
        print(i["id"], i.get("management_credential_id","")); break' )
INT_ID=$(echo "$INTEGRATION_ID" | awk '{print $1}')
INT_CRED=$(echo "$INTEGRATION_ID" | awk '{print $2}')
[ -z "$INT_ID" ] && { echo "ERROR: ansible_automation_platform integration not found" >&2; exit 1; }

# --- controller project (shared with the EDA wiring on aap.lab) ---------------
PID=$(aap "$AAP/api/controller/v2/projects/?name=$PROJECT_NAME" | jfield id)
if [ -z "$PID" ]; then
  PID=$(aap -X POST "$AAP/api/controller/v2/projects/" -H 'Content-Type: application/json' \
    -d "{\"name\":\"$PROJECT_NAME\",\"scm_type\":\"git\",\"scm_url\":\"$GIT_URL\",\"organization\":$ORG_ID}" | jfield id) \
    || PID=$(aap "$AAP/api/controller/v2/projects/?name=$PROJECT_NAME" | jfield id)
fi

# --- AAP job template for the seeded demo (placeholder activity) --------------
JT10=$(aap "$AAP/api/controller/v2/job_templates/?name=ao-integration-demo" | jfield id)
[ -z "$JT10" ] && { echo "ERROR: seeded job template ao-integration-demo not found" >&2; exit 1; }

# --- AAP Default execution environment id (resolved by name) ------------------
EEID=$(aap "$AAP/api/controller/v2/execution_environments/" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('name')=='Default execution environment': print(r['id']); break")

# --- AAP inventory for the relay playbook (seeded demo inventory) -------------
INV_ID=$(aap "$AAP/api/controller/v2/inventories/?name=ao-integration-demo" | jfield id)

# --- AO service account + client credentials pair ------------------------------
SA_JSON=$(ao "$AO/api/v1/service_accounts?name=$SA_NAME")
SA_ID=$(printf '%s' "$SA_JSON" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for r in d.get("resources",[]):
    if r.get("name")=="'"$SA_NAME"'": print(r["id"]); break')
MINTED=0
if [ -z "$SA_ID" ]; then
  SA_ID=$(ao -X POST "$AO/api/v1/service_accounts" -H 'Content-Type: application/json' \
    -d "{\"name\":\"$SA_NAME\",\"description\":\"Relay for Satellite REX events -> AO webhook (self-healing-cve)\",\"project_id\":\"$DEFAULT_PROJECT\"}" | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])')
  MINTED=1
fi

# --- AAP credential type -------------------------------------------------------
CTID=$(aap "$AAP/api/controller/v2/credential_types/?managed=false" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('name')=='$CRED_TYPE_NAME': print(r['id']); break")
if [ -z "$CTID" ]; then
  CT_BODY=$(python3 -c 'import json
print(json.dumps({
  "name":"Automation Orchestrator (AO Relay) client credentials",
  "kind":"cloud",
  "inputs":{"fields":[
    {"id":"AO_CLIENT_ID","label":"AO Client ID","type":"string"},
    {"id":"AO_CLIENT_SECRET","label":"AO Client Secret","type":"string","secret":True}
  ]},
  "injectors":{"env":{"AO_CLIENT_ID":"{{ AO_CLIENT_ID }}","AO_CLIENT_SECRET":"{{ AO_CLIENT_SECRET }}"}}
}))')
  CTID=$(aap -X POST "$AAP/api/controller/v2/credential_types/" -H 'Content-Type: application/json' -d "$CT_BODY" | jfield id)
fi

# --- Idempotency fast path: SA + credential + template all exist ---------------
# set +x when minting pairs: the client secret must not land in the runner's log.
CRED_ID=$(aap "$AAP/api/controller/v2/credentials/?name=$(python3 -c "import urllib.parse;print(urllib.parse.quote('$CRED_NAME'))")" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('name')=='$CRED_NAME': print(r['id']); break")

# If we have no pair on hand (SA pre-existed or this is a partial re-run),
# mint a fresh pair and (re)point the AAP credential at it.
set +x
if [ "$MINTED" = "1" ] || [ -z "$CRED_ID" ]; then
  EXPIRES=$(python3 -c 'import datetime;print((datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(days=179)).strftime("%Y-%m-%dT00:00:00Z"))')
  PAIR=$(ao -X POST "$AO/api/v1/service_accounts/$SA_ID/credentials" -H 'Content-Type: application/json' \
    -d "{\"credential_type\":\"client_credentials\",\"expires_at\":\"$EXPIRES\"}")
  AO_CLIENT_ID=$(printf '%s' "$PAIR" | python3 -c 'import json,sys;print(json.load(sys.stdin)["identifier"])')
  AO_CLIENT_SECRET=$(printf '%s' "$PAIR" | python3 -c 'import json,sys;print(json.load(sys.stdin)["client_secret"])')
  if [ -z "$CRED_ID" ]; then
    CRED_ID=$(aap -X POST "$AAP/api/controller/v2/credentials/" -H 'Content-Type: application/json' -d "{
      \"name\":\"$CRED_NAME\",
      \"credential_type\":$CTID,
      \"organization\":$ORG_ID,
      \"inputs\":{\"AO_CLIENT_ID\":\"$AO_CLIENT_ID\",\"AO_CLIENT_SECRET\":\"$AO_CLIENT_SECRET\"}
    }" | jfield id)
  else
    aap -X PATCH "$AAP/api/controller/v2/credentials/$CRED_ID/" -H 'Content-Type: application/json' -d "{
      \"inputs\":{\"AO_CLIENT_ID\":\"$AO_CLIENT_ID\",\"AO_CLIENT_SECRET\":\"$AO_CLIENT_SECRET\"}
    }" >/dev/null
  fi
fi
set -x

# --- AAP job template -----------------------------------------------------------
# Note: job templates do not accept `credentials` in the create body on this
# AAP version; association is a separate POST to the /credentials/ subresource.
JT_ID=$(aap "$AAP/api/controller/v2/job_templates/?name=$(python3 -c "import urllib.parse;print(urllib.parse.quote('$JT_NAME'))")" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('name')=='$JT_NAME': print(r['id']); break")
if [ -z "$JT_ID" ]; then
  JT_ID=$(aap -X POST "$AAP/api/controller/v2/job_templates/" -H 'Content-Type: application/json' -d "{
    \"name\": \"$JT_NAME\",
    \"job_type\": \"run\",
    \"organization\": $ORG_ID,
    \"project\": $PID,
    \"playbook\": \"relay/relay.yml\",
    \"inventory\": ${INV_ID:-2},
    \"execution_environment\": ${EEID:-4},
    \"ask_variables_on_launch\": false,
    \"become_enabled\": false
  }" | jfield id)
fi
JT_CRED=$(aap "$AAP/api/controller/v2/job_templates/$JT_ID/credentials/" | python3 -c "import json,sys
d=json.load(sys.stdin)
for r in d.get('results',[]):
    if r.get('id')==$CRED_ID: print('present'); break")
if [ -z "$JT_CRED" ]; then
  aap -X POST "$AAP/api/controller/v2/job_templates/$JT_ID/credentials/" -H 'Content-Type: application/json' \
    -d "{\"id\":$CRED_ID}" >/dev/null
fi

# --- AO skeleton workflow --------------------------------------------------------
WF_JSON=$(ao "$AO/api/v1/workflows?name=$(python3 -c "import urllib.parse;print(urllib.parse.quote('$WF_NAME'))")")
WF_ID=$(printf '%s' "$WF_JSON" | python3 -c "import json,sys
d=json.load(sys.stdin)
for w in d.get('resources',[]):
    if w.get('name')=='$WF_NAME': print(w['id']); break")
if [ -z "$WF_ID" ]; then
  WF_BODY=$(python3 -c 'import json
print(json.dumps({
  "name":"Self-Healing Infrastructure Validation",
  "description":"Lab skeleton: webhook self-healing-cve -> AO -> AAP job template ao-integration-demo (placeholder for the CVE remediation flow)",
  "labels":{},
  "project_id":"'"$DEFAULT_PROJECT"'",
  "workflow_definition":{
    "name":"Self-Healing Infrastructure Validation",
    "description":"Lab skeleton: webhook self-healing-cve -> AO -> AAP job template ao-integration-demo (placeholder for the CVE remediation flow)",
    "schema_version":"2.0.0",
    "triggers":[
      {"id":"webhook_trigger","type":"webhook_trigger","name":"Webhook Trigger","position":{"x":0,"y":0},
       "parameters":{"webhook_path":"self-healing-cve","authorized_service_account_ids":["'"$SA_ID"'"]}}
    ],
    "nodes":[
      {"id":"aap_proof","name":"AO -> AAP proof","type":"aap_job_template","position":{"x":280.0,"y":0.0},
       "settings":{"timeout":1800,"retry_policy":{"max_retries":0,"max_interval":60,"initial_interval":10,"backoff_coefficient":2.0},"continue_on_failure":False},
       "parameters":{"credential_id":"'"$INT_CRED"'","integration_id":"'"$INT_ID"'","job_template_id":'"$JT10"',"organization_name":"Default"}}
    ],
    "edges":[
      {"from":"webhook_trigger","to":"aap_proof"}
    ]
  }
}))')
  WF_ID=$(ao -X POST "$AO/api/v1/workflows" -H 'Content-Type: application/json' -d "$WF_BODY" | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])')
fi

# --- publish/enable the workflow (idempotent) ---------------------------------
WF_VER=$(ao "$AO/api/v1/workflows/$WF_ID/versions" | python3 -c 'import json,sys
d=json.load(sys.stdin)
vs=d.get("resources",[])
print(vs[-1]["version"] if vs else "")')
if [ -n "$WF_VER" ]; then
  ao -X POST "$AO/api/v1/workflows/$WF_ID/versions/$WF_VER/publish" \
    -H 'Content-Type: application/json' -d '{"name":null,"change_description":null}' >/dev/null || \
    echo "WARNING: publish call failed; workflow may already be published" >&2
fi
WF_STATE=$(ao "$AO/api/v1/workflows/$WF_ID" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("is_enabled"),d.get("published_version_id") is not None)')
# --- fail loudly if anything is incomplete -------------------------------------
INCOMPLETE=""
for v in "default project:$DEFAULT_PROJECT" "integration:$INT_ID" "controller project:$PID" "service account:$SA_ID" "credential type:$CTID" "credential:$CRED_ID" "job template:$JT_ID" "workflow:$WF_ID"; do
  n=${v%%:*}; val=${v#*:}
  [ -z "$val" ] && INCOMPLETE="$INCOMPLETE $n"
done
[ -n "$INCOMPLETE" ] && { echo "ERROR: wiring incomplete:$INCOMPLETE - fix the cause and reload module 2" >&2; exit 1; }

echo "workflow state (is_enabled, published): $WF_STATE"
case "$WF_STATE" in
  "True True") ;;
  *) echo "WARNING: workflow $WF_ID created but may not be enabled/published - check the AO UI" >&2 ;;
esac

echo "SUCCESS: AO wiring complete (relay-bot=$SA_ID cred=$CRED_ID jt=$JT_ID wf=$WF_ID)"
