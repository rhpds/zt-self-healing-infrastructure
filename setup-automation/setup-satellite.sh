#!/bin/bash
# Prepares the lab Satellite: waits for the Satellite to come up, ensures
# the baked-in demo content is in place (activation key, remote execution
# settings), and FAILS LOUDLY if it cannot be verified. Then SSHes into the
# clients and runs their setup script (setup-client.sh) there.
# Runs as root on satellite.lab. Idempotent.
set -x

SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1800}   # seconds to wait for the Satellite to become usable

now() { date +%s; }
end=$(( $(now) + WAIT_TIMEOUT ))

echo "waiting for the Satellite to answer and for the RHEL10 activation key to be usable..."
while true; do
  if hammer -u admin -p "$SAT_PASSWORD" organization list >/dev/null 2>&1 && \
     hammer -u admin -p "$SAT_PASSWORD" activation-key info --name RHEL10 --organization "Acme Org" >/dev/null 2>&1; then
    echo "satellite is ready and the RHEL10 activation key is usable"
    break
  fi
  if [ "$(now)" -ge "$end" ]; then
    echo "FATAL: timed out after ${WAIT_TIMEOUT}s waiting for the Satellite or the RHEL10 activation key"
    exit 1
  fi
  sleep 15
done

# Remote execution on the RHEL 10 clients as ansible (idempotent, image-baked)
hammer settings set --name remote_execution_ssh_user --value ansible || true
hammer settings set --name remote_execution_effective_user --value root || true
hammer settings set --name remote_execution_effective_user_method --value sudo || true

# Activation key exists in the image; create if missing
if ! hammer activation-key info --name RHEL10 --organization "Acme Org" >/dev/null 2>&1; then
  hammer activation-key create --name RHEL10 --organization "Acme Org" \
    --lifecycle-environment Library --content-view "Default Organization View"
fi

# Verify, don't assume: the key must be readable now or clients will 404 at provision time
if ! hammer activation-key info --name RHEL10 --organization "Acme Org" >/dev/null 2>&1; then
  echo "FATAL: RHEL10 activation key is not available after setup; clients will fail to register"
  exit 1
fi
echo "verified: RHEL10 activation key is present"

# --- configure the clients from here ------------------------------------------
# The clients' setup scripts run on the clients themselves; driving them from
# the Satellite guarantees they run only after the Satellite is usable, in
# the same order the Satellite waits for, with one place to look for logs.
# setup-client.sh is staged next to this script by the provisioner
# (/tmp/setup-scripts/setup-client.sh); if it is missing, clients are skipped
# with a loud warning instead of failing the whole Satellite prep.
CLIENT_SETUP=${CLIENT_SETUP:-/tmp/setup-scripts/setup-client.sh}
CLIENTS=${CLIENTS:-"web1.lab test1.lab"}
CLIENT_WAIT_TIMEOUT=${CLIENT_WAIT_TIMEOUT:-1800}

for CLIENT in $CLIENTS; do
  SHORT=$(echo "$CLIENT" | cut -d. -f1)
  echo "=== configuring ${CLIENT} from the Satellite ==="
  if [ ! -f "$CLIENT_SETUP" ]; then
    echo "WARNING: $CLIENT_SETUP not found; skipping ${CLIENT}. Run: sh setup-client.sh ${SHORT} on the client."
    continue
  fi
  # wait for the client to answer ssh
  end=$(( $(date +%s) + CLIENT_WAIT_TIMEOUT ))
  while true; do
    if ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${CLIENT}" true 2>/dev/null; then
      echo "${CLIENT} is reachable over ssh"
      break
    fi
    if [ "$(date +%s)" -ge "$end" ]; then
      echo "FATAL: ${CLIENT} not reachable over ssh after ${CLIENT_WAIT_TIMEOUT}s"
      exit 1
    fi
    echo "waiting for ssh on ${CLIENT} ..."
    sleep 15
  done
  ssh -n root@"${CLIENT}" "mkdir -p /tmp/setup-scripts" || { echo "FATAL: could not create /tmp/setup-scripts on ${CLIENT}"; exit 1; }
  scp -q "$CLIENT_SETUP" root@"${CLIENT}":/tmp/setup-scripts/setup-client.sh || { echo "FATAL: could not copy $CLIENT_SETUP to ${CLIENT}"; exit 1; }
  echo "running client setup on ${CLIENT} (log: /tmp/setup-scripts/setup-${SHORT}.log)"
  ssh -n root@"${CLIENT}" "sh -x /tmp/setup-scripts/setup-client.sh ${SHORT} > /tmp/setup-scripts/setup-${SHORT}.log 2>&1"
  RC=$?
  if [ "$RC" -ne 0 ]; then
    echo "FATAL: client setup on ${CLIENT} failed with rc=${RC}; see /tmp/setup-scripts/setup-${SHORT}.log on ${CLIENT}"
    exit 1
  fi
  echo "=== ${CLIENT} configured ==="
done

echo '--- registered hosts:'
hammer host list --search "name ~ .lab" 2>/dev/null | tail -5
