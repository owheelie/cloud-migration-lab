#!/usr/bin/env bash
# Read-only check of this repo's GitHub security settings and its files.
# Run it from the repo root after any settings change, or before a release.
# Exit code: 0 if every check passes, 1 if anything needs a look.
# Usage: scripts/security-audit.sh   (needs gh, signed in)
set -uo pipefail

repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
workflows=(.github/workflows/*.yml)
fail=0

check() {
  local name=$1 want=$2 got=$3
  if [[ "$got" == "$want" ]]; then
    printf "  ok      %-36s %s\n" "$name" "$got"
  else
    printf "  REVIEW  %-36s got '%s', want '%s'\n" "$name" "$got" "$want"
    fail=1
  fi
}

echo "Security audit of $repo"
echo
echo "GitHub settings:"
settings=$(gh api "repos/$repo")
actions=$(gh api "repos/$repo/actions/permissions")
check "Ruleset protect-main" "active" \
  "$(gh api "repos/$repo/rulesets" --jq '[.[] | select(.name=="protect-main") | .enforcement][0] // "missing"')"
check "Default workflow token" "read" \
  "$(gh api "repos/$repo/actions/permissions/workflow" --jq .default_workflow_permissions)"
check "Allowed actions" "selected" "$(jq -r .allowed_actions <<<"$actions")"
check "SHA pinning required" "true" "$(jq -r .sha_pinning_required <<<"$actions")"
check "Secret scanning" "enabled" "$(jq -r .security_and_analysis.secret_scanning.status <<<"$settings")"
check "Push protection" "enabled" "$(jq -r .security_and_analysis.secret_scanning_push_protection.status <<<"$settings")"
check "Dependabot security fixes" "enabled" "$(jq -r .security_and_analysis.dependabot_security_updates.status <<<"$settings")"
check "Delete branches after merge" "true" "$(jq -r .delete_branch_on_merge <<<"$settings")"
check "Private vulnerability reporting" "true" \
  "$(gh api "repos/$repo/private-vulnerability-reporting" --jq .enabled)"
check "Open Dependabot alerts" "0" \
  "$(gh api "repos/$repo/dependabot/alerts" --jq '[.[] | select(.state=="open")] | length')"
check "Open code scanning alerts" "0" \
  "$(gh api "repos/$repo/code-scanning/alerts" --jq '[.[] | select(.state=="open")] | length')"

echo
echo "Files and this machine:"
check "Actions not pinned to a SHA" "0" \
  "$(grep -hE 'uses: [^@]+@' "${workflows[@]}" | grep -cvE '@[0-9a-f]{40}')"
check "Checkouts keeping git credentials" "0" \
  "$(( $(grep -h 'actions/checkout@' "${workflows[@]}" | wc -l) - $(grep -h 'persist-credentials: false' "${workflows[@]}" | wc -l) ))"
check "Jobs without a time limit" "0" \
  "$(( $(grep -h 'runs-on:' "${workflows[@]}" | wc -l) - $(grep -h 'timeout-minutes:' "${workflows[@]}" | wc -l) ))"
check "AWS account IDs in tracked files" "0" \
  "$(git grep -IE '(^|[^0-9])[0-9]{12}([^0-9]|$)' -- . ':!*package-lock.json' ':!*.terraform.lock.hcl' | wc -l)"
check "gh token file permissions" "-rw-------" "$(stat -c %A ~/.config/gh/hosts.yml 2>/dev/null || echo missing)"
check "pre-commit hook installed" "yes" "$([[ -f .git/hooks/pre-commit ]] && echo yes || echo no)"

echo
if [[ $fail -eq 0 ]]; then echo "All checks passed."; else echo "Something needs a look."; fi
exit "$fail"
