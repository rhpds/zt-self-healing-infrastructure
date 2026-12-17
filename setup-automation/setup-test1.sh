#!/bin/bash
# Brings test1.lab in line with the lab's Satellite-managed state:
#   - an `ansible` user exists for Satellite remote execution (sudo to root)
#   - any stale Red Hat CDN identity is removed (the image ships with an
#     expired certificate pointed at cdn.redhat.com)
#   - the host registers to satellite.lab with the RHEL10 activation key
#     (insights + remote execution set up in the same step)
#   - an insights upload and package-profile upload are triggered so the
#     Satellite vulnerability/errata views populate
# Runs as root on test1.lab. Idempotent.
set -x
set -e

SAT=${SAT:-satellite.lab}
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
ORG=${ORG:-Acme Org}
LOCATION=${LOCATION:-Vancouver}
ACTIVATION_KEY=${ACTIVATION_KEY:-RHEL10}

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

# 3. register to satellite.lab with insights + remote execution enabled
REG_CMD=$(ssh -n -o BatchMode=yes -o ConnectTimeout=10 root@"${SAT}" \
  "hammer -u admin -p '${SAT_PASSWORD}' host-registration generate-command \
     --activation-keys '${ACTIVATION_KEY}' --organization '${ORG}' --location '${LOCATION}' \
     --insecure true --force true --setup-insights true --setup-remote-execution true")
grep -q 'register?activation_keys=' <<<"$REG_CMD" || { echo "FATAL: could not obtain a registration command from ${SAT}"; exit 1; }
bash -c "$REG_CMD"

# 4. insights + package profile so Satellite shows packages/errata/CVEs
insights-client || echo 'WARNING: insights-client upload failed'
/usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true

echo '--- installed:'
rpm -q ca-certificates libbrotli
echo '--- applicable security errata:'
dnf updateinfo list installed --security | tail -10
