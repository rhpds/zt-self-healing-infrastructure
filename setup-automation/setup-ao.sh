#!/bin/bash
# Fixes the AO -> AAP integration on ao.lab so the seeded "ao-aap-integration-demo"
# workflow (and anything else that talks to AAP) can reach AAP. Runs as root on ao.lab.
#
# What it does:
#   1. waits for both AO (this host) and aap.lab to answer (either VM may win the
#      provisioning boot race, so no ordering assumptions are made)
#   2. allowlists aap.lab in AO's SSRF guard (APP_INTEGRATION_URL_ALLOWED_HOSTS) by
#      editing the quadlet files and recreating the api/worker containers
#   3. points the "AAP - *" Ansible Automation Platform integration at https://aap.lab
#      and its managed credential at the static module-1 AAP admin credential
#      (admin / NR0vllLwgbH0wFC3qH7ymuKj; basic auth; the old OAuth token belonged
#      to the dead 35.193.239.163 AAP and is unusable here)
#   4. revalidates the integration and reports success/failure
#
# The integration and credential are updated in place (IDs preserved), so the
# pre-seeded workflow needs no changes. Safe to re-run.
set -x
set -e

AO_URL=${AO_URL:-https://ao.lab}
AAP_URL=${AAP_URL:-https://aap.lab}
AAP_ADMIN_PASSWORD=${AAP_ADMIN_PASSWORD:-NR0vllLwgbH0wFC3qH7ymuKj}   # documented in lab module 01
AO_ADMIN_PASSWORD=${AO_ADMIN_PASSWORD:-OdnHKvNKsMwANglRdgRunoQY}     # documented in lab module 01
QUADLET_DIR=${QUADLET_DIR:-/home/ansible/.config/containers/systemd}
ALLOWED_HOST=${ALLOWED_HOST:-aap.lab}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1800}   # seconds to wait for peer services (either can boot first)

now() { date +%s; }
deadline() { echo $(( $(now) + WAIT_TIMEOUT )); }

wait_for() { # wait_for <description> <url> <grep-pattern>
  local desc="$1" url="$2" pattern="$3" end rc
  end=$(deadline)
  while [ "$(now)" -lt "$end" ]; do
    if BODY=$(curl -sk --connect-timeout 5 "$url" 2>/dev/null); then
      if printf '%s' "$BODY" | grep -q "$pattern"; then
        echo "OK: $desc is ready"
        return 0
      fi
    fi
    echo "waiting for $desc ($url)..."
    sleep 10
  done
  echo "FATAL: timed out after ${WAIT_TIMEOUT}s waiting for $desc ($url)"
  return 1
}

ANSIBLE_UID=$(id -u ansible) || { echo 'FATAL: no ansible user on this host'; exit 1; }
# ansible cannot chdir into this script's directory (and into rhel's home at all); neutralize cwd
as_ansible() { ( cd / && runuser -u ansible -- env XDG_RUNTIME_DIR=/run/user/${ANSIBLE_UID} "$@" ); }

# --- 1. wait for both sides ---------------------------------------------------
wait_for 'aap.lab gateway' "${AAP_URL}/api/gateway/v1/ping/" '"status":"good"'
# AO answers as soon as the ingress is up; any HTTP response (even a 401) counts as up
wait_for 'ao.lab ingress' "${AO_URL}/api/v1/credential_types" ''

# --- 2. allowlist aap.lab in AO's SSRF guard -----------------------------------
# base_url resolves to a private RFC1918 address, which AO rejects at write time and
# at runtime unless the hostname is in APP_INTEGRATION_URL_ALLOWED_HOSTS (JSON array).
# NOTE: in the quadlet file the value must be wrapped in double quotes and the inner
# JSON quotes backslash-escaped, i.e. exactly:
#   Environment=APP_INTEGRATION_URL_ALLOWED_HOSTS="[\"aap.lab\"]"
pre_edit=0
for f in "$QUADLET_DIR"/ao-backend.container "$QUADLET_DIR"/ao-worker.container "$QUADLET_DIR"/ao-background-worker.container; do
  [ -f "$f" ] || continue
  if grep -q 'APP_INTEGRATION_URL_ALLOWED_HOSTS' "$f"; then
    pre_edit=1
  fi
done
python3 - "$QUADLET_DIR" "$ALLOWED_HOST" <<'EOF'
import sys
quadlet_dir, host = sys.argv[1], sys.argv[2]
anchor = 'Environment=APP_SERVER_PUBLIC_URL=https://ao.lab\n'
line = 'Environment=APP_INTEGRATION_URL_ALLOWED_HOSTS="[\\"%s\\"]"\n' % host
for name in ('ao-backend', 'ao-worker', 'ao-background-worker'):
    p = f'{quadlet_dir}/{name}.container'
    try:
        s = open(p).read()
    except FileNotFoundError:
        print(f'WARNING: {p} not found; skipping (allowlist must be set some other way)')
        continue
    if 'APP_INTEGRATION_URL_ALLOWED_HOSTS' in s:
        print(f'{p}: allowlist already present, leaving alone')
        continue
    if anchor not in s:
        print(f'WARNING: anchor line not found in {p}; skipping')
        continue
    open(p, 'w').write(s.replace(anchor, anchor + line, 1))
    print(f'{p}: allowlist added')
EOF
# recreate the api/worker containers if the allowlist is missing from the running pod,
# or we just added it to the quadlet files
if as_ansible sh -c 'podman container exists backend'; then
  if as_ansible sh -c "podman inspect backend --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -q ALLOWED_HOSTS" && [ "$pre_edit" = 1 ]; then
    echo 'allowlist already active in the running backend container'
  else
    echo 'recreating AO api/worker containers to pick up the allowlist'
    as_ansible systemctl --user daemon-reload
    as_ansible systemctl --user restart ao-backend ao-worker ao-background-worker
  fi
else
  echo 'WARNING: backend container not found; skipping container recreate'
fi

# --- 3. log into AO and fix credential + integration ---------------------------
login() {
  curl -sk --connect-timeout 5 -X POST "${AO_URL}/api/v1/auth/login" \
    -H 'Content-Type: application/json' \
    -d "{\"username\":\"admin\",\"password\":\"${AO_ADMIN_PASSWORD}\"}" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))'
}

OTOK=''
for i in $(seq 1 36); do
  OTOK=$(login || true)
  [ -n "$OTOK" ] && break
  echo "waiting for AO login to come up... ($i)"
  sleep 10
done
[ -n "$OTOK" ] || { echo 'FATAL: could not log into AO'; exit 1; }

INTEGRATION_JSON=$(curl -sk --connect-timeout 5 -H "Authorization: Bearer $OTOK" "${AO_URL}/api/v1/integrations")
echo "integrations: $INTEGRATION_JSON" | head -c 2000; echo

python3 - "$INTEGRATION_JSON" <<'EOF' > /tmp/setup-ao-ids
import json, sys
data = json.loads(sys.argv[1])
aa = [i for i in data.get('resources', []) if i.get('integration_type') == 'ansible_automation_platform']
if not aa:
    raise SystemExit('no ansible_automation_platform integration found')
if len(aa) > 1:
    print('WARNING: multiple AAP integrations found, using the first', file=sys.stderr)
i = aa[0]
print(i['id'])
print(i.get('management_credential_id') or '')
print((i.get('configuration') or {}).get('base_url', ''))
print(i.get('validation_status', ''))
EOF
INTEGRATION_ID=$(sed -n 1p /tmp/setup-ao-ids)
CREDENTIAL_ID=$(sed -n 2p /tmp/setup-ao-ids)
CUR_BASE_URL=$(sed -n 3p /tmp/setup-ao-ids)
[ -n "$INTEGRATION_ID" ] || { echo 'FATAL: could not identify the AAP integration'; exit 1; }
[ -n "$CREDENTIAL_ID" ] || { echo 'FATAL: integration has no management_credential_id'; exit 1; }
echo "integration: $INTEGRATION_ID (base_url=$CUR_BASE_URL) credential: $CREDENTIAL_ID"

# point the managed credential at the static module-1 AAP admin credential
curl -sk --connect-timeout 5 -X PATCH "${AO_URL}/api/v1/credentials/${CREDENTIAL_ID}" \
  -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' \
  -d "{\"name\":\"AAP - aap.lab-admin\",\"description\":\"AAP gateway admin on aap.lab\",\"inputs\":{\"username\":\"admin\",\"password\":\"${AAP_ADMIN_PASSWORD}\"}}" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("credential now:", d.get("name"), d.get("inputs"))'

# point the integration at aap.lab (in place; keeps the IDs the demo workflow references)
curl -sk --connect-timeout 5 -X PATCH "${AO_URL}/api/v1/integrations/${INTEGRATION_ID}" \
  -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' \
  -d '{"name":"AAP - aap.lab","description":"AAP gateway admin on aap.lab","configuration":{"base_url":"https://aap.lab","allow_http":false,"insecure_skip_tls_verify":true,"ca_certificate":null,"integration_type":"ansible_automation_platform"}}' \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("integration now:", d.get("name"), (d.get("configuration") or {}).get("base_url"))'

# --- 4. revalidate -------------------------------------------------------------
echo 'triggering integration validation...'
curl -sk --connect-timeout 10 -X POST "${AO_URL}/api/v1/integrations/${INTEGRATION_ID}/validate" \
  -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' -d '{}'
echo
FINAL=''
for i in $(seq 1 24); do
  sleep 5
  FINAL=$(curl -sk --connect-timeout 5 -H "Authorization: Bearer $OTOK" "${AO_URL}/api/v1/integrations/${INTEGRATION_ID}")
  echo "$FINAL" | grep -q '"validation_status":"validating"' || break
done
echo "$FINAL" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("validation_status:", d.get("validation_status")); print("validation_error:", d.get("validation_error"))'
echo "$FINAL" | grep -q '"validation_status":"available"' \
  && echo 'SUCCESS: AO -> AAP integration is available' \
  || { echo 'FAILURE: integration did not validate; check AO UI and the log above'; exit 1; }

# --- serve the lab repo over git:// at boot (needed by AAP/EDA project syncs) -
# AAP and EDA spawn isolated execution environments that cannot route to
# aap.lab at all; they CAN reach ao.lab. The AAP project `self-healing-lab`
# and the EDA project `self-healing-lab` therefore clone from this host's
# git daemon on port 9419. The content below is byte-identical to
# rulebooks/ and relay/ in the git repo; the repo is the source of truth.
# Idempotent; installs a systemd unit so the daemon survives reboots.
LAB_SRC=/root/lab-seed-src/self-healing-lab
LAB_SEED=/root/lab-seed/self-healing-lab

rm -rf "$LAB_SRC"
mkdir -p "$LAB_SRC/rulebooks" "$LAB_SRC/relay"

cat > "$LAB_SRC/rulebooks/satellite-rex-events.yml" <<'RULEBOOK_EOF'
---
# EDA rulebook: Satellite REX events for the Self-Healing Infrastructure lab.
#
# Fed by the `satellite-rex-events` event stream (basic-auth webhook), which
# the Satellite webhook `AAP EDA Webhook` posts to on
#   actions.remote_execution.run_host_job_succeeded
# (remote execution job succeeded on web1.lab).
#
# The `name` of the source is how the activation's `source_mappings` pairs
# this source with the `satellite-rex-events` event stream; keep it stable.
# The webhook is dedicated to that single Satellite event type, so any event
# that arrives here is a REX success. Keep the condition permissive; tighten
# once the exact Satellite payload shape is observed (see AGENTS.md /
# docs/lab-build-status.md).
- name: Satellite REX Events
  hosts: all
  sources:
    - name: satellite_rex_events
      ansible.eda.webhook:
        host: 0.0.0.0
        port: 5000
  rules:
    - name: REX job succeeded on a Satellite-managed host
      condition: event.payload != null
      action:
        run_job_template:
          name: AO - Relay Satellite Event
          organization: Default
RULEBOOK_EOF

cat > "$LAB_SRC/relay/relay.yml" <<'RELAY_EOF'
---
# Relay the Satellite event into Automation Orchestrator.
# Invoked by the `AO - Relay Satellite Event` job template from the
# `Satellite REX Events` EDA activation.
#
# Expects AO_CLIENT_ID and AO_CLIENT_SECRET in the environment (injected by
# the `AO - relay-bot` credential via the `Automation Orchestrator (AO Relay)
# client credentials` credential type's env injector). These belong to the
# `relay-bot` AO service account, which is authorized on the `self-healing-cve`
# webhook trigger. The playbook mints a short-lived access token per run; AO
# access tokens expire in minutes, so no long-lived token is stored.
#
# Endpoints default to the lab VM; override with the AO_URL / AO_WEBHOOK_PATH
# environment variables if the lab is rebuilt elsewhere.
- name: Relay Satellite event to Automation Orchestrator
  hosts: localhost
  gather_facts: false
  tasks:
    - name: Mint a short-lived AO access token (client_credentials grant)
      ansible.builtin.uri:
        url: "{{ lookup('ansible.builtin.env', 'AO_URL') | default('https://ao.lab', true) }}/api/v1/auth/token"
        method: POST
        body_format: form-urlencoded
        body:
          grant_type: client_credentials
          client_id: "{{ lookup('ansible.builtin.env', 'AO_CLIENT_ID') }}"
          client_secret: "{{ lookup('ansible.builtin.env', 'AO_CLIENT_SECRET') }}"
        return_content: true
        validate_certs: false
        status_code: [200]
      register: ao_token_response

    - name: POST the Satellite event payload to AO's webhook trigger
      ansible.builtin.uri:
        url: "{{ lookup('ansible.builtin.env', 'AO_URL') | default('https://ao.lab', true) }}/api/v1/webhooks/{{ lookup('ansible.builtin.env', 'AO_WEBHOOK_PATH') | default('self-healing-cve', true) }}"
        method: POST
        headers:
          Authorization: "Bearer {{ ao_token_response.json.access_token }}"
        body_format: json
        body: "{{ ansible_eda.event.payload | default({}) | to_json }}"
        return_content: true
        validate_certs: false
        status_code: [200, 201, 202]
      register: ao_response

    - name: Show AO's response
      ansible.builtin.debug:
        var: ao_response.content
RELAY_EOF

git -C "$LAB_SRC" init -q
git -C "$LAB_SRC" add -A
git -C "$LAB_SRC" -c user.name='lab' -c user.email='lab@ao.lab' commit -qm 'self-healing-lab: rulebook + relay playbook'
rm -rf "$LAB_SEED"
mkdir -p /root/lab-seed
git clone --bare --quiet "$LAB_SRC" "$LAB_SEED"

cat > /etc/systemd/system/lab-seed-git-daemon.service <<'UNIT_EOF'
[Unit]
Description=git daemon serving the self-healing-lab repo (AAP/EDA project syncs)
After=network.target

[Service]
ExecStart=/usr/bin/git daemon --export-all --base-path=/root/lab-seed --port=9419 --reuseaddr
Restart=always

[Install]
WantedBy=multi-user.target
UNIT_EOF
systemctl daemon-reload
systemctl enable --now lab-seed-git-daemon.service
git ls-remote git://127.0.0.1:9419/self-healing-lab refs/heads/master \
  && echo 'SUCCESS: self-healing-lab repo served on ao.lab:9419'
