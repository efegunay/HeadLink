#!/bin/bash
# PreToolUse hook (Bash): before Claude runs `git commit`, build and test on macOS.
# Exit 2 blocks the commit and shows the output to Claude. Skips when it cannot run
# (Linux cloud sessions have no Swift for this package) or when no Swift files changed.
input="$(cat)"
echo "$input" | grep -Eq 'git( -C [^ ]+)? commit' || exit 0
[ "$(uname)" = "Darwin" ] && command -v swift > /dev/null || exit 0
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
git status --porcelain | grep -Eq '\.swift$|Package\.swift$|\.(cpp|h|hpp)$' || exit 0
if ! out="$(swift build 2>&1 && swift test 2>&1)"; then
    echo "$out" | tail -40 >&2
    echo "Commit blocked: swift build/test failed. Fix it before committing." >&2
    exit 2
fi
exit 0
