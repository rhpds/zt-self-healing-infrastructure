#!/bin/bash
# Configures a lab client (web1.lab or test1.lab):
#   - an `ansible` user exists for Satellite remote execution (sudo to root)
#   - any stale Red Hat CDN identity is removed (the image ships with an
#     expired certificate pointed at cdn.redhat.com)
#   - the host waits for satellite.lab to be usable (hammer + RHEL10
#     activation key) before registering, then registers with insights +
#     remote execution set up in the same step
#   - retries registration a few times to ride out Satellite startup
#   - an insights upload and package-profile upload are triggered so the
#     Satellite vulnerability/errata views populate
# Runs as root on the client (the Satellite SSHes in and runs this).
# Usage: sh setup-client.sh [shortname]     (default: $(hostname -s))
# Idempotent.
set -x
set -e

HOST=${1:-$(hostname -s)}
SAT=${SAT:-satellite.lab}
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
ORG=${ORG:-Acme Org}
LOCATION=${LOCATION:-Vancouver}
ACTIVATION_KEY=${ACTIVATION_KEY:-RHEL10}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1800}   # seconds to wait for the Satellite + activation key
REGISTER_ATTEMPTS=${REGISTER_ATTEMPTS:-5}

# 1. ansible user for REX (connects as ansible, escalates to root via sudo)
if ! id ansible >/dev/null 2>&1; then
  useradd -m -s /bin/bash ansible
fi
echo 'ansible ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/ansible
chmod 0440 /etc/sudoers.d/ansible

# 2. strip the stale CDN identity (never `subscription-manager unregister`:
#    it can block on the expired CDN account instead of forcing)
rm -f /etc/pki/consumer/*.pem /etc/pki/consumer/*.crt
rm -rf /etc/pki/entitlement/* /var/lib/rhsm/* /etc/rhsm/facts/*.facts
rm -f /etc/insights-client/.registered /etc/insights-client/.unregistered /etc/insights-client/machine-id

# 3. wait for the satellite to answer and for the RHEL10 activation key to be usable
echo "waiting for ${SAT} to answer and to serve the '${ACTIVATION_KEY}' activation key..."
END=$(( $(date +%s) + WAIT_TIMEOUT ))
while true; do
  if ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${SAT}" \
       "hammer -u admin -p '${SAT_PASSWORD}' activation-key info --name '${ACTIVATION_KEY}' --organization '${ORG}' >/dev/null 2>&1"; then
    echo "satellite and the ${ACTIVATION_KEY} activation key are ready"
    break
  fi
  if [ "$(date +%s)" -ge "$END" ]; then
    echo "FATAL: ${SAT} never became ready (activation key '${ACTIVATION_KEY}' not usable after ${WAIT_TIMEOUT}s)"
    exit 1
  fi
  echo "waiting for ${SAT} ..."
  sleep 15
done

# 4. register to satellite.lab with insights + remote execution enabled (retry)
ATTEMPT=1
while [ "$ATTEMPT" -le "$REGISTER_ATTEMPTS" ]; do
  REG_CMD=$(ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${SAT}" \
    "hammer -u admin -p '${SAT_PASSWORD}' host-registration generate-command \
       --activation-keys '${ACTIVATION_KEY}' --organization '${ORG}' --location '${LOCATION}' \
       --insecure true --force true --setup-insights true --setup-remote-execution true") || true
  if grep -q 'register?activation_keys=' <<<"$REG_CMD"; then
    if bash -c "$REG_CMD" && subscription-manager identity >/dev/null 2>&1; then
      echo "registration succeeded (attempt ${ATTEMPT})"
      break
    fi
  fi
  echo "registration attempt ${ATTEMPT} of ${REGISTER_ATTEMPTS} failed; retrying in 30s"
  ATTEMPT=$((ATTEMPT + 1))
  sleep 30
done
if [ "$ATTEMPT" -gt "$REGISTER_ATTEMPTS" ]; then
  echo "FATAL: could not register to ${SAT} after ${REGISTER_ATTEMPTS} attempts"
  exit 1
fi

# 5. insights + package profile so Satellite shows packages/errata/CVEs
insights-client || echo 'WARNING: insights-client upload failed'
/usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true

echo "--- ${HOST}: installed:"
rpm -q ca-certificates libbrotli
echo "--- ${HOST}: applicable security errata:"
dnf updateinfo list installed --security | tail -10
