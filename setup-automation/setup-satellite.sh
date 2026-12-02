#!/bin/bash
# Prepares the lab Satellite: pins for the SNO rails and verifies the
# baked-in demo content is in place. Runs as root on satellite.lab.
set -x

SNO_HOST=$(getent hosts sno | awk 'NR==1{print $1}')
[ -z "$SNO_HOST" ] && SNO_HOST=$(getent hosts sno.lab | awk 'NR==1{print $1}')
echo "SNO host resolves to: ${SNO_HOST:-unknown}"
if [ -n "$SNO_HOST" ]; then
  grep -q 'aap-aap.apps.sno.tmm.lab' /etc/hosts || \
    echo "$SNO_HOST aap-aap.apps.sno.tmm.lab console-openshift-console.apps.sno.tmm.lab orchestrator-orchestrator.apps.sno.tmm.lab" >> /etc/hosts
fi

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
