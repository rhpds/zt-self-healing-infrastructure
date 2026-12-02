#!/bin/bash
# Brings the stock RHEL 10.1 image (rhel-10-1-04-15-26) in line with the
# purpose-built rhel-10-1-patched-20261120 baseline:
#   - fully patched (latest errata from the Satellite repos)
#   - no RHSM/insights identity (safe to register and to clone)
#   - the two demo CVEs present at the deliberately vulnerable builds and
#     pinned with dnf versionlock
#   - registered to Satellite, insights uploaded
# Runs as ansible on test1.lab.
set -x

SAT=${SAT:-satellite.lab}
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}

# Strip any inherited RHSM/insights identity (never `subscription-manager
# unregister`, which would delete the original host's record).
sudo rm -f /etc/pki/consumer/*.pem /etc/pki/consumer/*.crt
sudo rm -rf /etc/pki/entitlement/*
sudo rm -rf /var/lib/rhsm/*
sudo rm -f /etc/insights-client/.registered /etc/insights-client/.unregistered /etc/insights-client/machine-id
sudo rm -f /etc/rhsm/facts/*.facts

REG_JSON=$(curl -sk -u "admin:$SAT_PASSWORD" -X POST \
  -H 'Content-Type: application/json' \
  -d '{"organization_id":1,"location_id":2,"activation_keys":["RHEL10"],"insecure":true,"force":true,"setup_insights":true,"setup_remote_execution":true}' \
  "https://$SAT/api/v2/host_registration_commands")
echo "$REG_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("command",""))' > /tmp/register.sh
chmod +x /tmp/register.sh
sudo sh /tmp/register.sh

# Patch to the current baseline, matching rhel-10-1-patched-20261120.
sudo dnf -y update

# Put back only the two deliberately vulnerable demo builds.
sudo dnf -y downgrade \
  ca-certificates-2025.2.80_v9.0.305-102.el10_1.noarch \
  libbrotli-1.1.0-7.el10_1.x86_64
sudo dnf -y install python3-dnf-plugin-versionlock
sudo dnf versionlock add ca-certificates libbrotli
sudo insights-client
sudo /usr/libexec/rhsm-package-profile-uploader 2>/dev/null || true

echo '--- installed:'
rpm -q ca-certificates libbrotli
echo '--- applicable security errata:'
sudo dnf updateinfo list installed --security | tail -5
