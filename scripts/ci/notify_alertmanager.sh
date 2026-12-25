#!/usr/bin/env bash
# Posts one alert to the homelab's Alertmanager, which routes it to Pushover.
#
# Usage: notify_alertmanager.sh <alertname> <severity> <summary> <run-url>
# (needs ALERTMANAGER_URL, a tailnet address, so join the tailnet first)
set -euo pipefail

# ALERTMANAGER_URL is stored with a trailing slash to match ATTIC_ENDPOINT's
# convention - strip it so this doesn't double up.
jq -n --arg name "$1" --arg severity "$2" --arg summary "$3" --arg url "$4" '[{
  labels: {alertname: $name, severity: $severity, job: "dot.nix-nightly"},
  annotations: {summary: $summary, description: "\($summary)\nRun: \($url)"}
}]' | curl -sf --retry 3 -X POST "${ALERTMANAGER_URL%/}/api/v2/alerts" \
  -H 'Content-Type: application/json' -d @-
