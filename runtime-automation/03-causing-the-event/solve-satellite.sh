#!/bin/bash
set -x
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
hammer -u admin -p "$SAT_PASSWORD" job-invocation create \
  --job-template "Run Command - Script Default" \
  --search-query "name = web1.lab" \
  --inputs command=uptime \
  --async
