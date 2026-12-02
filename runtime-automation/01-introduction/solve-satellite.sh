#!/bin/bash
set -x
SATELLITE_URL=${SATELLITE_URL:-https://satellite.lab}
hammer -u admin -p bc31c9a6-9ff0-11ec-9587-00155d1b0702 host list --search 'name ~ .lab' 2>/dev/null || \
  hammer host list | tail -5
