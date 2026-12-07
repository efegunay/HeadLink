---
name: task-brief
description: Turn a request into a checkable brief before non-trivial work or before handing work to a subagent. Use when a task touches more than one file or its "done" is unclear.
---
Write this brief (in the thread or the PR description), filling only what is real:

## Goal
One or two sentences: what is true when this is finished, and why.

## Context
What cannot be guessed from the code: earlier decisions, what was tried, user constraints.

## Files
- Touch: paths
- Do not touch: paths (always `Vendor/`; see CLAUDE.md)

## Done when (checkable)
- [ ] observable condition, e.g. a test that fails before and passes after
- [ ] `swift build && swift test` pass on a Mac (or stated as not verified in the cloud)
- [ ] `reviewer` agent: APPROVE

## Stop conditions
Stop and report if the same error survives 3 attempts, the work needs files outside "Touch",
or the goal turns out to be ambiguous. Ask one short question instead of guessing.
