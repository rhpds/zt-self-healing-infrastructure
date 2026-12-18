#!/bin/bash
# This script runs as root on satellite.lab (via setup-automation/main.yml).
# Based on rh1-lb2075d-sat-lightspeed-ansible (registration essentials), kept
# deliberately close to it: wait for the Satellite to come up, make sure the
# RHEL10 activation key exists and is usable, prep the two RHEL 10 clients
# (ansible user + stale CDN identity strip — these images are stock, not
# purpose-built), then generate the registration command once and run it on
# each client over ssh. Verifies the registration afterwards.
#
# Idempotent. The activation key is deleted and re-created so re-provisioning
# starts from a clean slate.
set -x

SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
ORG=${ORG:-Acme Org}
LOCATION=${LOCATION:-Vancouver}
ACTIVATION_KEY=${ACTIVATION_KEY:-RHEL10}
CLIENTS=${CLIENTS:-"web1.lab test1.lab"}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1800}   # seconds to wait for the Satellite to become usable

now() { date +%s; }
end=$(( $(now) + WAIT_TIMEOUT ))

echo "waiting for the Satellite to answer (hammer + ${ACTIVATION_KEY} activation key)..."
while true; do
  if timeout 20 hammer -u admin -p "$SAT_PASSWORD" organization list >/dev/null 2>&1 && \
     timeout 20 hammer -u admin -p "$SAT_PASSWORD" activation-key info --name "$ACTIVATION_KEY" --organization "$ORG" >/dev/null 2>&1; then
    echo "satellite is usable"
    break
  fi
  if [ "$(now)" -ge "$end" ]; then
    echo "FATAL: timed out after ${WAIT_TIMEOUT}s waiting for the Satellite or the ${ACTIVATION_KEY} activation key"
    exit 1
  fi
  echo "waiting for the satellite... $(date)"
  sleep 15
done

# Remote execution on the RHEL 10 clients as ansible (idempotent, image-baked)
timeout 20 hammer -u admin -p "$SAT_PASSWORD" settings set --name remote_execution_ssh_user --value ansible || true
timeout 20 hammer -u admin -p "$SAT_PASSWORD" settings set --name remote_execution_effective_user --value root || true
timeout 20 hammer -u admin -p "$SAT_PASSWORD" settings set --name remote_execution_effective_user_method --value sudo || true

# Delete the key this script creates to keep re-provisioning idempotent.
timeout 20 hammer -u admin -p "$SAT_PASSWORD" activation-key delete --name "$ACTIVATION_KEY" --organization "$ORG" || true
timeout 30 hammer -u admin -p "$SAT_PASSWORD" activation-key create --name "$ACTIVATION_KEY" --organization "$ORG" \
  --lifecycle-environment Library --content-view "Default Organization View" || { echo "FATAL: could not create the ${ACTIVATION_KEY} activation key"; exit 1; }
if ! timeout 20 hammer -u admin -p "$SAT_PASSWORD" activation-key info --name "$ACTIVATION_KEY" --organization "$ORG" >/dev/null 2>&1; then
  echo "FATAL: the ${ACTIVATION_KEY} activation key is not usable after creation"
  exit 1
fi
echo "activation key ${ACTIVATION_KEY} is usable"

# --- client prep: REX user + drop the stale CDN identity ----------------------
for CLIENT in $CLIENTS; do
  echo "=== preparing ${CLIENT} (ansible user + CDN identity strip) ==="
  timeout 15 ssh -n -o BatchMode=yes -o ConnectTimeout=5 root@"${CLIENT}" true 2>/dev/null || { echo "FATAL: ${CLIENT} is not reachable over ssh"; exit 1; }
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${CLIENT}" bash -s <<'PREP_EOF' || { echo "FATAL: client prep failed on ${CLIENT}"; exit 1; }
set -e
id ansible >/dev/null 2>&1 || useradd -m -s /bin/bash ansible
echo 'ansible ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/ansible
chmod 0440 /etc/sudoers.d/ansible
rm -f /etc/pki/consumer/*.pem /etc/pki/consumer/*.crt
rm -rf /etc/pki/entitlement/* /var/lib/rhsm/* /etc/rhsm/facts/*.facts
rm -f /etc/insights-client/.registered /etc/insights-client/.unregistered /etc/insights-client/machine-id
PREP_EOF
done

# Create a host registration script.
SAT_HOST_REGISTRATION_SCRIPT=$(timeout 60 hammer -u admin -p "$SAT_PASSWORD" host-registration generate-command \
  --organization "$ORG" \
  --location "$LOCATION" \
  --activation-keys "$ACTIVATION_KEY" \
  --insecure true \
  --force true \
  --setup-insights true \
  --setup-remote-execution true)
if ! grep -q 'register?activation_keys=' <<<"$SAT_HOST_REGISTRATION_SCRIPT"; then
  echo "FATAL: could not generate the registration command from hammer"
  exit 1
fi

for CLIENT in $CLIENTS; do
  echo "=== registering ${CLIENT} ==="
  ssh -n root@"${CLIENT}" bash -c "$SAT_HOST_REGISTRATION_SCRIPT" || { echo "FATAL: registration failed on ${CLIENT}"; exit 1; }
  timeout 30 ssh -n root@"${CLIENT}" 'subscription-manager identity >/dev/null 2>&1' || { echo "FATAL: ${CLIENT} is not registered (subscription-manager identity failed)"; exit 1; }
  timeout 300 ssh -n root@"${CLIENT}" 'insights-client || true'
  timeout 300 ssh -n root@"${CLIENT}" '/usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true'
  echo "=== ${CLIENT} registered ==="
done

echo '--- registered hosts:'
timeout 20 hammer -u admin -p "$SAT_PASSWORD" host list --search 'name ~ .lab' 2>/dev/null | tail -5
