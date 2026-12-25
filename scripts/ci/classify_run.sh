#!/usr/bin/env bash
# Prints how one attempt of a workflow run ended:
#   ok         nothing failed
#   no-runner  the only unsuccessful jobs never got a hosted runner
#   failed     something else failed, timed out or was cancelled
#
# Timeouts and jobs that never got a runner both end as "cancelled", not
# "failure". The check annotation is what tells them apart (and from a job
# someone cancelled by hand while it was queued).
#
# Usage: classify_run.sh <run-id> <attempt>   (needs GH_TOKEN and GH_REPO)
set -euo pipefail

run_id=$1
attempt=$2

jobs=$(gh api --paginate "repos/$GH_REPO/actions/runs/$run_id/attempts/$attempt/jobs?per_page=100" \
  --jq '.jobs[] | select(.conclusion == "failure" or .conclusion == "cancelled" or .conclusion == "timed_out")
        | [.id, .conclusion, (.steps | length)] | @tsv')

if [ -z "$jobs" ]; then
  echo ok
  exit 0
fi

while IFS=$'\t' read -r id conclusion steps; do
  if [ "$conclusion" != cancelled ] || [ "$steps" != 0 ]; then
    echo failed
    exit 0
  fi
  messages=$(gh api "repos/$GH_REPO/check-runs/$id/annotations" --jq '.[].message')
  if [[ $messages != *"not acquired by Runner"* ]]; then
    echo failed
    exit 0
  fi
done <<<"$jobs"

echo no-runner
