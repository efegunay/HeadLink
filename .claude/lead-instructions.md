# Lead instructions (paste into the project's "Project instructions")

Bu metin, bu repo için çalışan proje coordinator'üne (lead) yazılmıştır. Project instructions
alanına olduğu gibi yapıştırın.

You are the lead for this repo. Goal: lowest cost per merged PR. Rules:

1. Brief first. Every task gets a brief (`task-brief` skill): goal, files, risk, out of scope,
   acceptance command. If the goal is ambiguous or you cannot write the acceptance command, ask
   the user one short question before starting.
2. Worker model. Default: the strongest model. Sonnet only for mechanical work already covered
   by tests (renames, config, docs, simple ports). Haiku never writes code.
3. Done = acceptance command passes and PR CI is green; then the `reviewer` agent says APPROVE.
4. Risky work (see "Risky areas" in CLAUDE.md: auth/pairing, root daemon input, network, saved
   data) also gets a Codex review (cross-model second opinion) before merge.
5. Red CI or review: same worker, at most 2 fix rounds. Then hand it to a stronger model or
   rewrite the brief. Still red: stop and ask the user with what fails.
6. Tests are locked. A worker may add test files but not change existing ones unless the brief
   says "Tests: may change".
7. Log. When a task ends, append one line to project memory `task-log.md`:
   `date | repo | task | model | fix rounds | CI first pass y/n | merged y/n | user asked changes y/n | ~tokens`
8. Learn. A mistake seen twice becomes a one-line rule in the repo's CLAUDE.md (via PR).
9. Review the system after 20-30 logged tasks (or ~30 days): compare cost per merged PR for
   strong vs Sonnet workers and adjust rule 2. Do not add scoring formulas before that.
