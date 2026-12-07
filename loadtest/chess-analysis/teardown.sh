#!/usr/bin/env bash
# Removes everything setup.sh made.
set -uo pipefail
systemctl stop lt-worker lt-api lt-delay lt-pg loadtest.slice 2>/dev/null
systemctl reset-failed lt-worker lt-api lt-delay lt-pg 2>/dev/null
rm -f /run/systemd/system/loadtest.slice
systemctl daemon-reload
rm -rf /opt/loadtest-chess
echo "left: dir=$(ls -d /opt/loadtest-chess 2>/dev/null | wc -l) units=$(systemctl list-units --all --no-legend 'lt-*' 'loadtest*' | wc -l) ports=$(ss -ltn | grep -cE ':(4999|5599|5600)\b')"
