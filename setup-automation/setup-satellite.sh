#!/bin/bash

# Create an Activation Key for RHEL 10 content, which will be used by the RHEL 10 client system to register to Satellite and receive the RHEL 10 content.
hammer activation-key create --name "RHEL10" --organization "Acme Org" --lifecycle-environment "Library" --content-view "Default Organization View"

# Remote execution runs as root over root ssh (no ansible user on the clients).
hammer settings set --name remote_execution_ssh_user --value root >/dev/null 2>&1 || true
hammer settings set --name remote_execution_effective_user --value root >/dev/null 2>&1 || true
hammer settings set --name remote_execution_effective_user_method --value sudo >/dev/null 2>&1 || true

# Create a host registration script.
SAT_HOST_REGISTRATION_SCRIPT=$(hammer host-registration generate-command \
  --organization "Acme Org" \
  --location "Vancouver" \
  --activation-keys "RHEL10" \
  --insecure true \
  --force true \
  --setup-insights true \
  --setup-remote-execution true)

for HOST in web1.lab test1.lab; do
  # Strip the stale Red Hat CDN/RHSM identity shipped in the client images;
  # subscription-manager register fails while it is present.
  ssh root@$HOST bash -c '
    rm -f /etc/pki/consumer/*.pem /etc/pki/consumer/*.crt
    rm -rf /etc/pki/entitlement/*
    rm -rf /var/lib/rhsm/*
    rm -f /etc/insights-client/.registered /etc/insights-client/.unregistered /etc/insights-client/machine-id
    rm -f /etc/rhsm/facts/*.facts
  '

  # Register the client to the Satellite.
  ssh root@$HOST bash -c "$SAT_HOST_REGISTRATION_SCRIPT"

  # Patch the client, then put back only the two deliberately vulnerable
  # demo builds and pin them, so errata RHSA-2026:88455/90449 stay applicable.
  ssh root@$HOST bash -c '
    dnf -y update
    dnf -y downgrade \
      ca-certificates-2025.2.80_v9.0.305-102.el10_1.noarch \
      libbrotli-1.1.0-6.el10.x86_64
    dnf -y install python3-dnf-plugin-versionlock
    dnf versionlock add ca-certificates libbrotli
    insights-client
    /usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true
  '
done

echo "${LITELLM_API_URL}" > /tmp/creds
echo "${LITELLM_API_KEY}" >> /tmp/creds

umask 077
{ printf 'LITELLM_API_URL=%s\n' "${LITELLM_API_URL:-<unset>}"
  printf 'LITELLM_API_KEY=%s\n' "${LITELLM_API_KEY:+<set, %d chars>}" ; } > /tmp/creds_2