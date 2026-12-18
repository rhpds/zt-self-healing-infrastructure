#!/bin/bash

# Create an Activation Key for RHEL 10 content, which will be used by the RHEL 10 client system to register to Satellite and receive the RHEL 10 content.
hammer activation-key create --name "RHEL10" --organization "Acme Org" --lifecycle-environment "Library" --content-view "Default Organization View"

# Create a host registration script.
SAT_HOST_REGISTRATION_SCRIPT=$(hammer host-registration generate-command \
  --organization "Acme Org" \
  --location "Vancouver" \
  --activation-keys "RHEL10" \
  --insecure true \
  --force true \
  --setup-insights true \
  --setup-remote-execution true)

ssh root@web1.lab bash -c "$SAT_HOST_REGISTRATION_SCRIPT"
ssh root@test1.lab bash -c "$SAT_HOST_REGISTRATION_SCRIPT"
