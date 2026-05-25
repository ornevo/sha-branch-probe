#!/usr/bin/env bash
# Probe whether GitHub will accept branch names that look like commit SHAs.
# Usage: GH_TOKEN=<token> ./probe.sh <context>
#   <context>  free-form tag for the report column ("actions" or "laptop")
set -u
set -o pipefail

CONTEXT="${1:-}"
if [[ -z "$CONTEXT" ]]; then
  echo "usage: GH_TOKEN=<token> $0 <context-tag>" >&2
  exit 2
fi

if [[ -z "${GH_TOKEN:-}" ]]; then
  echo "GH_TOKEN env var is required" >&2
  exit 2
fi

REPO="ornevo/sha-branch-probe"
SENTINEL_40="1111111111111111111111111111111111111111"
SENTINEL_64="1111111111111111111111111111111111111111111111111111111111111111"

# Resolve the SHA of main's tip so we can point new refs at it.
BASE_SHA="$(GH_TOKEN="$GH_TOKEN" gh api "repos/$REPO/git/refs/heads/main" --jq '.object.sha')"
if [[ -z "$BASE_SHA" ]]; then
  echo "failed to resolve base SHA of main" >&2
  exit 3
fi

echo "context=$CONTEXT repo=$REPO base_sha=$BASE_SHA"
echo "sentinel_40=$SENTINEL_40"
echo "sentinel_64=$SENTINEL_64"

# Attempts get added in later tasks.
