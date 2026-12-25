#!/usr/bin/env bash
# Re-runs a workflow run whose only problem was that GitHub had no runner for
# some of its jobs, until it gets one, fails for another reason, is superseded
# by a newer run, or runs out of retries. Prints progress to stderr and the
# final state (see classify_run.sh, plus "superseded") to stdout.
#
# Usage: retry_no_runner.sh <run-id>   (needs GH_TOKEN and GH_REPO)
set -euo pipefail

run_id=$1
max_retries=${MAX_RETRIES:-4}
retry_delay=${RETRY_DELAY:-1800}
poll_interval=${POLL_INTERVAL:-60}
here=$(dirname "$0")

log() { echo "$*" >&2; }

run=$(gh api "repos/$GH_REPO/actions/runs/$run_id")
workflow_id=$(jq -r .workflow_id <<<"$run")
attempt=$(jq -r .run_attempt <<<"$run")
state=$("$here/classify_run.sh" "$run_id" "$attempt")
log "attempt $attempt: $state"

for ((retry = 1; retry <= max_retries; retry++)); do
  [ "$state" = no-runner ] || break

  log "retry $retry/$max_retries in ${retry_delay}s"
  sleep "$retry_delay"

  # A newer run builds newer code, and an old nightly couldn't push its
  # lockfile once main has moved.
  newest=$(gh api "repos/$GH_REPO/actions/workflows/$workflow_id/runs?per_page=1" --jq '.workflow_runs[0].id')
  if [ "$newest" != "$run_id" ]; then
    log "superseded by run $newest"
    state=superseded
    break
  fi

  # Someone may have re-run it by hand during the delay; wait for that instead.
  current=$(gh api "repos/$GH_REPO/actions/runs/$run_id" --jq .run_attempt)
  if [ "$current" = "$attempt" ]; then
    gh run rerun "$run_id" --failed >&2
  fi

  while :; do
    sleep "$poll_interval"
    # A failed poll is retried; the job's own timeout bounds this loop.
    status=$(gh api "repos/$GH_REPO/actions/runs/$run_id" --jq '"\(.run_attempt) \(.status)"') || continue
    [ "${status#* }" = completed ] && [ "${status% *}" -gt "$attempt" ] && break
  done
  attempt=${status% *}
  state=$("$here/classify_run.sh" "$run_id" "$attempt")
  log "attempt $attempt: $state"
done

echo "$state"
