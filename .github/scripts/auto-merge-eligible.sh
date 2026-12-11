#!/usr/bin/env bash
# Decides whether a pull request may be auto-merged. Used by .github/workflows/auto-merge.yml,
# which runs it from main (pull_request_target), so a PR can't change the rules that judge it.
# It reads the PR through the API and never checks out or runs PR code.
#
# Eligible: Dependabot GitHub Actions updates, minor or patch, unless the PR touches
# release.yml (PR CI never runs it, so passing checks say nothing about it).
# Everything else (majors, release PRs, any code change, agent PRs) waits for a human.
# GitHub still merges only once the required checks pass.
#
# Usage: REPO=owner/name PR=123 [DEPS=<json>] [ECOSYSTEM=github_actions] auto-merge-eligible.sh
# Prints eligible=true|false and reason=..., and appends them to $GITHUB_OUTPUT when set.
set -euo pipefail

: "${REPO:?REPO is required}" "${PR:?PR is required}"

eligible=false
reason="not an auto-merge category"

pr_json=$(gh api "repos/$REPO/pulls/$PR")
author=$(jq -r '.user.login' <<<"$pr_json")
draft=$(jq -r '.draft' <<<"$pr_json")
state=$(jq -r '.state' <<<"$pr_json")
files=$(gh api --paginate "repos/$REPO/pulls/$PR/files" --jq '.[].filename')

if [ "$state" != open ]; then
  reason="PR is $state"
elif [ "$draft" = true ]; then
  reason="draft"
elif [ "$author" = 'dependabot[bot]' ]; then
  deps=${DEPS:-[]}
  [ -n "$deps" ] || deps='[]'
  ecosystem=${ECOSYSTEM:-}
  if [ "$ecosystem" != github_actions ]; then
    reason="Dependabot ecosystem '$ecosystem' has no auto-merge rule"
  elif grep -qx '.github/workflows/release.yml' <<<"$files"; then
    reason="GitHub Actions update touches release.yml"
  elif grep -qv '^\.github/workflows/' <<<"$files"; then
    reason="changes files outside .github/workflows/"
  else
    ok=$(jq 'length > 0 and all(.[];
      .updateType == "version-update:semver-minor" or .updateType == "version-update:semver-patch")' <<<"$deps")
    if [ "$ok" = true ]; then
      eligible=true
      reason="Dependabot GitHub Actions minor/patch update"
    else
      reason="Dependabot update outside the auto-merge rules (major or unknown)"
    fi
  fi
fi

echo "eligible=$eligible"
echo "reason=$reason"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    echo "eligible=$eligible"
    echo "reason=$reason"
  } >>"$GITHUB_OUTPUT"
fi
