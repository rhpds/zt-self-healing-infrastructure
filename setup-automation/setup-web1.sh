#!/bin/bash
# Prepares the production client: registers it to the Satellite, installs the
# deliberately vulnerable packages, pins them, and uploads insights.
# Runs as ansible on web1.lab.
set -x

SAT=${SAT:-satellite.lab}
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}

REG_JSON=$(curl -sk -u "admin:$SAT_PASSWORD" -X POST \
  -H 'Content-Type: application/json' \
  -d '{"organization_id":1,"location_id":2,"activation_keys":["RHEL10"],"insecure":true,"force":true,"setup_insights":true,"setup_remote_execution":true}' \
  "https://$SAT/api/v2/host_registration_commands")
echo "$REG_JSON" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("command",""))' > /tmp/register.sh
chmod +x /tmp/register.sh
sudo sh /tmp/register.sh

sudo dnf -y update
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
