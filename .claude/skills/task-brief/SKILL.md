---
name: task-brief
description: Turn a request into a checkable brief before non-trivial work or before handing work to a subagent. Use when a task touches more than one file or its "done" is unclear.
---
Write this brief (in the thread or the PR description), filling only what is real:

## Goal
One or two sentences: what is true when this is finished, and why.

## Context
What cannot be guessed from the code: earlier decisions, what was tried, user constraints.

## Risk
Low / risky (see "Risky areas" in CLAUDE.md), and why.

## Files
- Touch: paths
- Do not touch: paths (`Vendor/`, `configs/dcs.json`; see CLAUDE.md)
- Tests: locked (default) or "may change" with the reason. New test files are always allowed.

## Out of scope
What not to do even if it looks related (refactors, renames, other bugs you notice: list them
in the PR instead).

## Acceptance command (required)
The exact command(s) whose output proves the goal, e.g.
`swift test --filter HeadLinkCoreTests.MapperTests/testHoldKeepsHeadCameraRelation`.
It must fail before the change
when that is possible. In the cloud, CI runs it on the PR: name the check that must be green
("macOS build and test", plus "iOS app build (unsigned)" for `iOS/` changes).
No brief without one; if you cannot write it, the goal is not clear yet: ask.

## Done when (checkable)
- [ ] observable condition, e.g. a test that fails before and passes after
- [ ] acceptance command passes; PR CI is green
- [ ] `reviewer` agent: APPROVE

## Stop conditions
Stop and report if CI or review is still red after 2 fix rounds, the work needs files outside "Touch",
or the goal turns out to be ambiguous. Ask one short question instead of guessing.
