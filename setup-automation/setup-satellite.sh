#!/bin/bash
# Prepares the lab Satellite at provision time: a fast sanity check only.
# Registering the clients is a runtime step — Module 1's Solve button runs
# the full registration flow (runtime-automation/01-introduction/
# solve-satellite.sh) — so provisioning stays quick and the showroom
# workload finishes, letting the lab boot fast.
# Runs as root on satellite.lab. Never fails the provision.
set -x

SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}

echo "provision-time sanity check: is the Satellite answering?"
if timeout 20 hammer -u admin -p "$SAT_PASSWORD" organization list >/dev/null 2>&1; then
  echo "satellite answers hammer"
  if timeout 20 hammer -u admin -p "$SAT_PASSWORD" activation-key info --name RHEL10 --organization "Acme Org" >/dev/null 2>&1; then
    echo "RHEL10 activation key is usable; Module 1 Solve will register the clients"
  else
    echo "WARNING: RHEL10 activation key not visible yet; Module 1 Solve will verify/create it"
  fi
else
  echo "WARNING: Satellite not usable yet; Module 1 Solve will register the clients"
fi
exit 0
