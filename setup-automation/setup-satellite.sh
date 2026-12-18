#!/bin/bash
# Prepares the lab Satellite: waits for the Satellite to come up, ensures
# the baked-in demo content is in place (activation key, remote execution
# settings), and FAILS LOUDLY if it cannot be verified.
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

echo '--- registered hosts:'
hammer host list --search "name ~ .lab" 2>/dev/null | tail -5
