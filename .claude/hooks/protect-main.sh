#!/usr/bin/env bash
# PreToolUse hook (Bash): stop Claude from committing or pushing to main.
#
# Every change must go through a pull request (see CLAUDE.md). This hook is the
# local guard for Claude; GitHub branch protection is the server-side guard for
# everyone. Limitation: it checks the branch at the moment the command starts,
# so a chained command like `git switch main && git commit` is not caught here,
# which is why the server-side protection exists too.
set -euo pipefail

input=$(cat)
cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
cwd=$(jq -r '.cwd // "."' <<<"$input")
branch=$(git -C "$cwd" branch --show-current 2>/dev/null || true)

deny() {
  jq -n --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

# Matches "git commit" and "git -C <dir> commit", at the start or after ; & | or a space.
if [[ "$cmd" =~ (^|[[:space:]\;\&\|])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$) ]] \
  && [[ "$branch" == "main" ]]; then
  deny "Committing on main is not allowed. Create a branch first: git switch -c <type>/<short-description>, then open a PR."
fi

# Inspect only the "git push ..." parts of the command, each up to the next ; & | or
# newline, so text elsewhere (a commit message or PR body mentioning "main") is ignored.
push_segments=$(grep -oE "git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+push([[:space:]][^;&|]*)?" <<<"$cmd" || true)

if [[ -n "$push_segments" ]]; then
  # A push from main, or any push naming main as the target (main, :main, HEAD:main).
  if [[ "$branch" == "main" ]] || grep -qE "[[:space:]:]main([[:space:]]|$)" <<<"$push_segments"; then
    deny "Pushing to main is not allowed. Push your feature branch and open a PR with gh pr create."
  fi
fi

exit 0
