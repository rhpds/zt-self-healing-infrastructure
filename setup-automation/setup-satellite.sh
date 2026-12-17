#!/bin/bash
# Prepares the lab Satellite: verifies the baked-in demo content is in
# place. Runs as root on satellite.lab.
set -x

# Remote execution on the RHEL 10 clients as ansible (idempotent, image-baked)
hammer settings set --name remote_execution_ssh_user --value ansible >/dev/null 2>&1 || true
hammer settings set --name remote_execution_effective_user --value root >/dev/null 2>&1 || true
hammer settings set --name remote_execution_effective_user_method --value sudo >/dev/null 2>&1 || true

# Activation key exists in the image; create if missing
if ! hammer activation-key info --name RHEL10 --organization "Acme Org" >/dev/null 2>&1; then
  hammer activation-key create --name RHEL10 --organization "Acme Org" \
    --lifecycle-environment Library --content-view "Default Organization View" >/dev/null
fi

echo '--- registered hosts:'
hammer host list --search "name ~ .lab" 2>/dev/null | tail -5
