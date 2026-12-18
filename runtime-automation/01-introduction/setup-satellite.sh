#!/bin/bash
# Module 1 — runs before the module loads. Registers the lab hosts to the
# Satellite so the rest of the lab sees web1.lab and test1.lab registered.
#
# The two RHEL 10 clients ship unregistered. This wires up remote execution
# on the Satellite, makes sure the RHEL10 activation key is usable, preps
# each client (ansible user + stale CDN identity strip) and registers both
# hosts. Safe to re-run; registration uses --force and is idempotent.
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
    echo "FATAL: timed out after ${WAIT_TIMEOUT}s waiting for the Satellite"
    exit 1
  fi
  echo "waiting for the satellite... $(date)"
  sleep 15
done

# Remote execution wiring (idempotent)
timeout 20 hammer -u admin -p "$SAT_PASSWORD" settings set --name remote_execution_ssh_user --value ansible || true
timeout 20 hammer -u admin -p "$SAT_PASSWORD" settings set --name remote_execution_effective_user --value root || true
timeout 20 hammer -u admin -p "$SAT_PASSWORD" settings set --name remote_execution_effective_user_method --value sudo || true

# Activation key — create if missing, verify usable either way
if ! timeout 20 hammer -u admin -p "$SAT_PASSWORD" activation-key info --name "$ACTIVATION_KEY" --organization "$ORG" >/dev/null 2>&1; then
  timeout 30 hammer -u admin -p "$SAT_PASSWORD" activation-key create --name "$ACTIVATION_KEY" --organization "$ORG" \
    --lifecycle-environment Library --content-view "Default Organization View" || { echo "FATAL: could not create the ${ACTIVATION_KEY} activation key"; exit 1; }
fi
timeout 20 hammer -u admin -p "$SAT_PASSWORD" activation-key info --name "$ACTIVATION_KEY" --organization "$ORG" >/dev/null 2>&1 || { echo "FATAL: the ${ACTIVATION_KEY} activation key is not usable"; exit 1; }
echo "activation key ${ACTIVATION_KEY} is usable"

# --- client prep: REX user + drop the stale CDN identity ----------------------
for CLIENT in $CLIENTS; do
  echo "=== preparing ${CLIENT} (ansible user + CDN identity strip) ==="
  end=$(( $(now) + WAIT_TIMEOUT ))
  while true; do
    if timeout 15 ssh -n -o BatchMode=yes -o ConnectTimeout=5 root@"${CLIENT}" true 2>/dev/null; then
      echo "${CLIENT} is reachable over ssh"
      break
    fi
    if [ "$(now)" -ge "$end" ]; then
      echo "FATAL: ${CLIENT} not reachable over ssh after ${WAIT_TIMEOUT}s"
      exit 1
    fi
    echo "waiting for ssh on ${CLIENT}... $(date)"
    sleep 15
  done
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

# --- generate the registration command ONCE and run it on each client ---------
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
  timeout 240 ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${CLIENT}" bash -c "$SAT_HOST_REGISTRATION_SCRIPT" || { echo "FATAL: registration failed on ${CLIENT}"; exit 1; }
  timeout 30 ssh -n root@"${CLIENT}" 'subscription-manager identity >/dev/null 2>&1' || { echo "FATAL: ${CLIENT} is not registered (subscription-manager identity failed)"; exit 1; }
  timeout 300 ssh -n root@"${CLIENT}" 'insights-client || true'
  timeout 300 ssh -n root@"${CLIENT}" '/usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true'
  echo "=== ${CLIENT} registered ==="
done

echo '--- registered hosts:'
timeout 20 hammer -u admin -p "$SAT_PASSWORD" host list --search 'name ~ .lab' 2>/dev/null | tail -5
