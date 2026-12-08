#!/bin/bash
# PreToolUse hook (Edit|Write|MultiEdit|NotebookEdit): keep workers from changing existing tests
# to make them pass. Creating a NEW test file is allowed (new logic needs a new XCTest).
# Escape hatch, only when the brief says "Tests: may change" or the user asked for it:
#   touch .claude/allow-test-edits     (gitignored; delete it when done)
#   or start Claude with CLAUDE_ALLOW_TEST_EDITS=1
# Exit 2 blocks the edit and shows the message to Claude.
input="$(cat)"
path="$(printf '%s' "$input" | grep -oE '"(file_path|notebook_path)" *: *"[^"]*"' | head -1 | sed -E 's/.*: *"([^"]*)"/\1/')"
[ -n "$path" ] || exit 0
printf '%s' "$path" | grep -Eq '(^|/)Tests/' || exit 0
root="${CLAUDE_PROJECT_DIR:-.}"
case "$path" in /*) ;; *) path="$root/$path" ;; esac
[ -e "$path" ] || exit 0
[ "${CLAUDE_ALLOW_TEST_EDITS:-}" = "1" ] && exit 0
[ -e "$root/.claude/allow-test-edits" ] && exit 0
cat >&2 <<MSG
Blocked: $path is an existing test file and tests are locked.
Fix the code, not the test. Only if the brief says "Tests: may change" or the user asked,
run: touch .claude/allow-test-edits, retry, and say in the PR which tests changed and why.
MSG
exit 2
