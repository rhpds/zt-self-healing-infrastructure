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
  echo "no host named ${HOST_NAME} found; nothing to fix (image may already be patched)"
  exit 0
fi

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
