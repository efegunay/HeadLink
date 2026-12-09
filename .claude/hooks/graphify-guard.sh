#!/bin/bash
# PreToolUse hook (Bash|Grep -> "search", Read|Glob -> "read"): Graphify's advisory nudge toward
# the local code graph. It only adds context; it never blocks a tool call (always exit 0), so it
# cannot fight the test lock or the pre-commit test hook.
# Off switch for A/B measurement: GRAPHIFY_OFF=1. Also a no-op when graphify or the graph is missing.
# We call graphify through PATH instead of committing `graphify claude install`'s output, which
# hard-codes an absolute path like /root/.local/bin/graphify that breaks on other machines.
[ "${GRAPHIFY_OFF:-0}" = "1" ] && exit 0
root="${CLAUDE_PROJECT_DIR:-.}"
[ -f "$root/graphify-out/graph.json" ] || exit 0
g="$(command -v graphify || true)"
[ -n "$g" ] || g="$HOME/.local/bin/graphify"
[ -x "$g" ] || exit 0
cd "$root" || exit 0
export GRAPHIFY_HOOK_STRICT=0 GRAPHIFY_BACKEND=none   # advisory only, never deny; no LLM
"$g" hook-guard "${1:-search}" 2>/dev/null || true
exit 0
