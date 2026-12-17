#!/bin/bash
# Fixes the seeded ao-integration-demo inventory host on aap.lab so AAP jobs
# don't try to SSH to host.containers.internal, which does not resolve on the
# RHEL 10.1 VM (the seeded value only worked in the old OpenShift-based demo
# environment). Runs as root on aap.lab.
#
# The inventory host is patched in place with the variable
#   ansible_connection: local
# so ping.yml runs inside the automation execution environment. That is all an
# integration proof needs: no DNS, no SSH, no keys. Safe to re-run.
#
# It also deletes the stale seeded job history: all jobs and all project
# updates from the baked image (the demo only needs job template 10 /
# inventory 2 / the AO -> AAP integration; see AGENTS.md decision 11).
# Idempotent: records that are already gone are simply not listed on re-run.
# Non-terminal records (pending/running/waiting) are skipped, not deleted.
# Exits non-zero if the API is unreachable/unauthorized or any delete fails.
set -x
set -e

AAP_URL=${AAP_URL:-https://aap.lab}
AAP_ADMIN_PASSWORD=${AAP_ADMIN_PASSWORD:-NR0vllLwgbH0wFC3qH7ymuKj}   # documented in lab module 01
HOST_NAME=${HOST_NAME:-host.containers.internal}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1800}   # seconds to wait for AAP to come up (boot order is not controllable)

now() { date +%s; }
end=$(( $(now) + WAIT_TIMEOUT ))
while true; do
  BODY=$(curl -sk --connect-timeout 5 "${AAP_URL}/api/gateway/v1/ping/" 2>/dev/null || true)
  if printf '%s' "$BODY" | grep -q '"status":"good"'; then
    echo 'OK: aap.lab gateway is ready'
    break
  fi
  if [ "$(now)" -ge "$end" ]; then
    echo "FATAL: timed out after ${WAIT_TIMEOUT}s waiting for ${AAP_URL}"
    exit 1
  fi
  echo 'waiting for aap.lab gateway...'
  sleep 10
done

# find the seeded host(s) by name
HOSTS_JSON=$(curl -sk --connect-timeout 5 -u "admin:${AAP_ADMIN_PASSWORD}" \
  "${AAP_URL}/api/controller/v2/hosts/?name=${HOST_NAME}")
echo "hosts: $HOSTS_JSON" | head -c 2000; echo

IDS=$(printf '%s' "$HOSTS_JSON" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print(" ".join(str(h["id"]) for h in d.get("results", [])))')

if [ -z "$IDS" ]; then
  echo "no host named ${HOST_NAME} found; nothing to patch (image may already be patched)"
else
  for id in $IDS; do
    CURRENT=$(curl -sk --connect-timeout 5 -u "admin:${AAP_ADMIN_PASSWORD}" \
      "${AAP_URL}/api/controller/v2/hosts/${id}/" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("variables",""))')
    if printf '%s' "$CURRENT" | grep -q 'ansible_connection:[[:space:]]*local'; then
      echo "host $id already has ansible_connection=local, leaving alone"
      continue
    fi
    echo "patching host $id (variables were: ${CURRENT:-<empty>})"
    curl -sk --connect-timeout 5 -u "admin:${AAP_ADMIN_PASSWORD}" -X PATCH \
      -H 'Content-Type: application/json' \
      -d '{"variables":"ansible_connection: local"}' \
      "${AAP_URL}/api/controller/v2/hosts/${id}/" \
      | python3 -c 'import json,sys; d=json.load(sys.stdin); print("host now:", d.get("name"), "->", repr(d.get("variables")))'
  done

  # verify
  FINAL=$(curl -sk --connect-timeout 5 -u "admin:${AAP_ADMIN_PASSWORD}" \
    "${AAP_URL}/api/controller/v2/hosts/?name=${HOST_NAME}")
  echo "$FINAL" | grep -q 'ansible_connection: local' \
    && echo 'SUCCESS: seeded demo host now uses ansible_connection=local' \
    || { echo 'FAILURE: host variables did not stick'; exit 1; }
fi

# delete the stale seeded jobs and project updates from the baked image;
# the demo does not use job/project-sync history. Records are fetched and
# deleted until no deletable ones remain (avoids pagination drift while
# mutating). Non-terminal records (pending/running/waiting) are skipped.
FAILED=0
delete_resource() { # delete_resource <jobs|project_updates>
  local resource="$1"
  local deleted=0 skipped=0
  while true; do
    local resp items
    resp=$(curl -sk --connect-timeout 5 -u "admin:${AAP_ADMIN_PASSWORD}" \
      "${AAP_URL}/api/controller/v2/${resource}/?page_size=200") || {
      echo "FATAL: could not reach ${AAP_URL} api/controller/v2/${resource}/"
      exit 1
    }
    items=$(printf '%s' "$resp" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(1)
print(" ".join("%d:%s" % (r["id"], r.get("status", "")) for r in d.get("results", [])))') || {
      echo "FATAL: unexpected response from ${AAP_URL} api/controller/v2/${resource}/ (auth failure?)"
      exit 1
    }
    [ -z "$items" ] && break
    local progress=0
    local item
    for item in $items; do
      local id="${item%%:*}" status="${item#*:}"
      case "$status" in
        pending|running|waiting)
          echo "skipping ${resource}/${id} (status=${status})"
          skipped=$((skipped + 1))
          continue
          ;;
      esac
      local code
      code=$(curl -sk --connect-timeout 5 -o /dev/null -w '%{http_code}' \
        -u "admin:${AAP_ADMIN_PASSWORD}" -X DELETE \
        "${AAP_URL}/api/controller/v2/${resource}/${id}/")
      case "$code" in
        2*)
          echo "deleted ${resource}/${id} (status=${status})"
          deleted=$((deleted + 1))
          progress=1
          ;;
        *)
          echo "WARNING: DELETE ${resource}/${id} -> HTTP ${code}"
          FAILED=$((FAILED + 1))
          ;;
      esac
    done
    [ "$progress" = 0 ] && break   # nothing left that is deletable
  done
  echo "${resource}: deleted=${deleted} skipped=${skipped}"
}

delete_resource jobs
delete_resource project_updates
if [ "$FAILED" -ne 0 ]; then
  echo "FAILURE: ${FAILED} item(s) could not be deleted"
  exit 1
fi
echo 'SUCCESS: stale jobs and project updates deleted'


# --- point EDA at the AAP controller -----------------------------------------
# The EDA containers ship with CONTROLLER_URL unset (the placeholder
# `default_controller_url`), which makes every activation whose rulebook uses
# controller actions (e.g. run_job_template) fail at startup with
#   ansible_rulebook.cli - ERROR - Terminating: Invalid controller url.
# Set CONTROLLER_URL to the local gateway's controller API path, keep the
# YAML document-end marker last, and restart the EDA stack so it is picked up.
# Idempotent.
EDA_SETTINGS=${EDA_SETTINGS:-/home/aap/aap/eda/etc/settings.yaml}
if [ -f "$EDA_SETTINGS" ] && ! grep -q "^CONTROLLER_URL:" "$EDA_SETTINGS"; then
  cp -a "$EDA_SETTINGS" "$EDA_SETTINGS.bak-$(date +%s)"
  python3 - "$EDA_SETTINGS" <<'PYEOF'
import sys
p = sys.argv[1]
lines = open(p).read().splitlines(keepends=True)
out, inserted = [], False
for l in lines:
    if l.strip() == '...' and not inserted:
        out.append("CONTROLLER_URL: 'https://aap.lab/api/controller/'\n")
        inserted = True
    out.append(l)
if not inserted:
    out.append("CONTROLLER_URL: 'https://aap.lab/api/controller/'\n")
open(p, 'w').write(''.join(out))
print('CONTROLLER_URL added to', p)
PYEOF
fi
EDAUID=$(id -u aap)
sudo -u aap XDG_RUNTIME_DIR=/run/user/${EDAUID} systemctl --user restart \
  automation-eda-daphne.service automation-eda-api.service automation-eda-web.service \
  automation-eda-worker-1.service automation-eda-worker-2.service \
  automation-eda-activation-worker-1.service automation-eda-activation-worker-2.service \
  && echo 'SUCCESS: EDA stack restarted to pick up CONTROLLER_URL' || echo 'WARNING: EDA stack restart failed; restart it manually to pick up CONTROLLER_URL'
