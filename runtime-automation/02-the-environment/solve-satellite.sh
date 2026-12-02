#!/bin/bash
set -x
SAT_PASSWORD=${SAT_PASSWORD:-bc31c9a6-9ff0-11ec-9587-00155d1b0702}
hammer -u admin -p "$SAT_PASSWORD" host list | tail -5
echo '--- security errata applicable to web1.lab and test1.lab:'
hammer -u admin -p "$SAT_PASSWORD" host reports --name web1.lab 2>/dev/null | head -3 || true
