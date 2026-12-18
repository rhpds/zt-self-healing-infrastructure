#!/bin/bash
# Prepares the lab Satellite and registers the clients from it.
# Model: rhpds/rh1-lb2075c-sat-lightspeed/setup-automation/setup-satellite.sh
#   - wait for the Satellite to come up (hammer answers, RHEL10 activation
#     key usable) so a not-yet-ready Satellite is never treated as done
#   - client prep (ansible user for REX, strip stale CDN identity — our
#     clients are stock RHEL 10.1 images), then generate the registration
#     command ONCE with hammer and run it on each client over ssh
#   - verify each registration with subscription-manager identity
# Idempotent. Runs as root on satellite.lab.
set -x

SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1800}   # seconds to wait for the Satellite to become usable
CLIENT_WAIT_TIMEOUT=${CLIENT_WAIT_TIMEOUT:-1800}
REGISTER_ATTEMPTS=${REGISTER_ATTEMPTS:-5}
CLIENTS=${CLIENTS:-"web1.lab test1.lab"}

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

# --- client prep: REX user + drop the stale CDN identity ----------------------
for CLIENT in $CLIENTS; do
  SHORT=$(echo "$CLIENT" | cut -d. -f1)
  echo "=== preparing ${CLIENT} (ansible user + CDN identity strip) ==="
  end=$(( $(now) + CLIENT_WAIT_TIMEOUT ))
  while true; do
    if ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${CLIENT}" true 2>/dev/null; then
      echo "${CLIENT} is reachable over ssh"
      break
    fi
    if [ "$(now)" -ge "$end" ]; then
      echo "FATAL: ${CLIENT} not reachable over ssh after ${CLIENT_WAIT_TIMEOUT}s"
      exit 1
    fi
    echo "waiting for ssh on ${CLIENT} ..."
    sleep 15
  done
  ssh -n root@"${CLIENT}" bash -s <<'PREP_EOF' || { echo "FATAL: client prep failed on ${CLIENT}"; exit 1; }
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
SAT_HOST_REGISTRATION_SCRIPT=$(hammer host-registration generate-command \
  --organization "Acme Org" \
  --location "Vancouver" \
  --activation-keys "RHEL10" \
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
  ATTEMPT=1
  while [ "$ATTEMPT" -le "$REGISTER_ATTEMPTS" ]; do
    if ssh -n root@"${CLIENT}" bash -c "$SAT_HOST_REGISTRATION_SCRIPT" && \
       ssh -n root@"${CLIENT}" 'subscription-manager identity >/dev/null 2>&1'; then
      echo "${CLIENT} registered (attempt ${ATTEMPT})"
      break
    fi
    echo "registration attempt ${ATTEMPT} of ${REGISTER_ATTEMPTS} failed for ${CLIENT}; retrying in 30s"
    ATTEMPT=$((ATTEMPT + 1))
    sleep 30
  done
  if [ "$ATTEMPT" -gt "$REGISTER_ATTEMPTS" ]; then
    echo "FATAL: ${CLIENT} failed to register after ${REGISTER_ATTEMPTS} attempts"
    exit 1
  fi
  ssh -n root@"${CLIENT}" 'insights-client || echo "WARNING: insights-client upload failed on ${CLIENT}"'
  ssh -n root@"${CLIENT}" '/usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true'
done

echo '--- registered hosts:'
hammer host list --search "name ~ .lab" 2>/dev/null | tail -5
