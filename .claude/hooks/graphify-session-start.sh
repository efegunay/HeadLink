#!/bin/bash
# SessionStart hook, cloud sessions only: install Graphify and build a code-only graph locally.
# Local only: tree-sitter parsing, no LLM, no API key, nothing sent out (GRAPHIFY_BACKEND=none).
# Never uses the hosted MCP (api.graphify.com). The graph is not committed (graphify-out/ is
# gitignored); rebuilding takes ~1-2 s for a ~75-file repo, so committing it is not worth the diff noise.
# Off switch: GRAPHIFY_OFF=1 (set it in the cloud environment's variables to measure without it).
# A failure here must not break the session: every step is best-effort.
[ "${CLAUDE_CODE_REMOTE:-}" = "true" ] || exit 0
[ "${GRAPHIFY_OFF:-0}" = "1" ] && exit 0
# First, before any early exit: keep the whole session's graphify calls LLM-free.
[ -n "${CLAUDE_ENV_FILE:-}" ] && echo "export GRAPHIFY_BACKEND=none GRAPHIFY_QUERY_LOG_DISABLE=1 GRAPHIFY_HOOK_STRICT=0" >> "$CLAUDE_ENV_FILE"
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
export GRAPHIFY_BACKEND=none GRAPHIFY_QUERY_LOG_DISABLE=1
if ! command -v graphify > /dev/null && [ ! -x "$HOME/.local/bin/graphify" ]; then
    command -v uv > /dev/null || exit 0
    uv tool install --quiet 'graphifyy>=0.9,<0.10' > /dev/null 2>&1 || exit 0
fi
g="$(command -v graphify || echo "$HOME/.local/bin/graphify")"   # uv default bin dir
# Skip the rebuild when the graph was built from this commit and the tree is clean.
head="$(git rev-parse HEAD 2>/dev/null || true)"
if [ -f graphify-out/graph.json ] && [ -n "$head" ] && [ -z "$(git status --porcelain 2>/dev/null)" ] \
   && grep -q "\"built_at_commit\": *\"$head\"" graphify-out/graph.json; then
    exit 0
fi
timeout 120 "$g" extract . --code-only > /dev/null 2>&1 || exit 0
timeout 60 "$g" cluster-only . --no-label > /dev/null 2>&1 || true
exit 0
