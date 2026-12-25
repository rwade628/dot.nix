#!/usr/bin/env bash
# Builds one flake output and pushes its closure to Attic, unless every path
# is already in a binary cache. Runs on Linux and macOS runners.
#
# Usage: build_and_push.sh <flake-attr>   (needs ATTIC_ENDPOINT, ATTIC_TOKEN)
set -euo pipefail

attr=$1
summary=${GITHUB_STEP_SUMMARY:-/dev/null}

# Cheap upfront diagnostic: lists exactly which derivations aren't
# substitutable from any configured cache and would have to be built
# from scratch - before spending any real time on the build below.
# This is what would have flagged nodejs-slim-26.9.0 as the blocker in
# seconds instead of two hours. Raw `nix build --dry-run` output is
# mostly noise for that purpose: eval-time chatter (copying/unpacking/
# trace lines from resolving flake inputs) and, when nothing needs
# building, a paths-to-fetch list that can run into the thousands of
# lines. Reshape it into: the fetch count/size as one line, a bolded
# "nothing to build" when fully cached, or the derivation list under a
# collapsed <details> (still there, just not unfolded by default).
#
# The plan also gates the rest of the job: when nothing has to be built,
# every output is already substitutable from a cache, so `Build` would
# only download the whole closure to throw it away (--no-link) and
# there'd be nothing new to push to Attic. Skipping those steps saves
# that bandwidth (theirs and ours) and still finishes green.
nix build --dry-run --no-link ".#$attr" > /tmp/plan.log 2>&1 || { cat /tmp/plan.log; exit 1; }
needs_build=false
if grep -q 'will be built:$' /tmp/plan.log; then
  needs_build=true
fi
{
  echo "### Build plan for \`$attr\`"
  echo
  awk '
    /^copying path '"'"'/ { next }
    /^unpacking '"'"'/ { next }
    /^trace: / { next }
    /will be built:$/ {
      header = $0
      sub(/:$/, "", header)
      print "**" header "**"
      print ""
      print "<details><summary>Show derivations</summary>"
      print ""
      print "```"
      state = "building"
      next
    }
    /will be fetched/ {
      if (state == "building") {
        print "```"
        print "</details>"
        print ""
      } else if (state != "fetching") {
        print "Nothing to build from source."
        print ""
      }
      print
      state = "fetching"
      next
    }
    state == "building" && /^  / { print; next }
    state == "fetching" && /^  / { next }
    /^[[:space:]]*$/ { next }
    { print }
    END {
      if (state == "building") { print "```"; print "</details>" }
    }
  ' /tmp/plan.log
  if [ "$(grep -c 'will be built:$' /tmp/plan.log)" = 0 ]; then
    echo "**Already fully cached - skipping build and push, nothing to download.**"
  fi
} | tee -a "$summary"

if [ "$needs_build" = false ]; then
  exit 0
fi

# Answers "did this just pull from cache.nixos.org (free CDN), from
# fafnir over the tailnet (homelab's own bandwidth), or actually
# compile from source?" - fafnir's nix-cache-info advertises Priority
# 41 vs. cache.nixos.org's 40 (lower wins), so on runners it's only
# ever hit for paths that aren't mirrored upstream; this just makes
# that visible instead of it being buried in the full build log. attic
# push below dedupes server-side against what fafnir already has, so
# re-pushing an unchanged closure is cheap - see
# https://docs.attic.rs/tutorial.html.
show_sources() {
  {
    echo "### Fetch/build breakdown for \`$attr\`"
    echo
    if [ -s /tmp/build-stderr.log ]; then
      built=$(grep -c "^building '" /tmp/build-stderr.log || true)
      echo "- Built from source: **${built:-0}**"
      grep -oE "copying path '[^']+' from '[^']+'\.\.\.$" /tmp/build-stderr.log \
        | sed -E "s/.*from '([^']+)'\.\.\.\$/\1/" \
        | sed -E 's#^https://cache\.nixos\.org.*#cache.nixos.org (public)#; s#^http://attic\.warbler-matrix\.ts\.net.*#fafnir (homelab)#; s#^https://nix-community\.cachix\.org.*#nix-community (cachix)#' \
        | sort | uniq -c | sort -rn \
        | awk '{count=$1; $1=""; sub(/^ /, ""); print "- Fetched from " $0 ": **" count "**"}'
    else
      echo "No build log captured (step above didn't run or produced no output)."
    fi
  } | tee -a "$summary"
}

# -L/--print-build-logs streams each derivation's build output live
# instead of staying silent until failure (or success) - so a slow
# from-source build is visibly making progress rather than looking
# hung, and its full log is inline here instead of needing a
# separate `nix log` run against a store path from a finished job.
# stderr (where -L's substitution/build messages go) is teed to a
# file so the next step can report where paths actually came from,
# without losing the live-streamed log in the Actions UI.
nix build -L --no-link --print-out-paths ".#$attr" \
  > /tmp/out-paths \
  2> >(tee /tmp/build-stderr.log >&2) || { show_sources; exit 1; }
show_sources

nix run --inputs-from . nixpkgs#attic-client -- login ci "$ATTIC_ENDPOINT" "$ATTIC_TOKEN"
# -j 1: fafnir's sqlite DB is single-writer; concurrent uploads of large
# NARs (e.g. CUDA libs) exhaust its connection pool and 500/time out.
# That only serializes this job, though: after any big NAR lands
# (from this job or a sibling matrix job), the server's per-chunk
# cleanup can starve the pool for 30s and 500 the next request,
# whatever its size. Pushes are idempotent (already-cached paths are
# skipped), so just retry.
#
# --ignore-upstream-cache-filter: push cache.nixos.org-signed paths
# too. Its Fastly POP for the house (JAX) caps each stream at
# ~0.6 MB/s even on cache hits, while these runners pull at full
# speed - so fafnir mirrors whole closures and hosts fetch over the
# tailnet. Costs ~35-40 GiB at 30-day retention (PVC is 100Gi).
for attempt in 1 2 3; do
  xargs nix run --inputs-from . nixpkgs#attic-client -- push -j 1 --ignore-upstream-cache-filter fafnir < /tmp/out-paths && exit 0
  echo "::warning::attic push failed (attempt $attempt/3), retrying in 30s"
  sleep 30
done
exit 1
