# HeadLink

macOS head tracker for games: an iPhone (ARKit face tracking), the Mac camera or AirPods send
head pose; a root daemon filters it and moves the in-game camera through a virtual HID mouse.
User docs: README.md. Release steps: RELEASING.md.

## Layout
- `Sources/HeadLinkCore`: shared logic (filters, mapper, engine, pairing, settings). Tests cover this.
- `Sources/headlink`: CLI and root LaunchDaemon (`headlink daemon`).
- `Sources/HeadLinkMenu`: SwiftUI menu bar app (profiles, pairing, tuning, Mac camera and AirPods sources).
- `Sources/VirtualHIDBridge`: C++ bridge to the vendored Karabiner VirtualHIDDevice client (`Vendor/karabiner`).
- `iOS/`: iPhone app, a separate Xcode project (not part of the Swift package).
- `configs/*.json`: bundled game profiles. `tools/*.py`: experimental gaze analysis scripts.

## Commands (macOS with Xcode only)
- Build: `swift build`
- Test: `swift test` (XCTest, `Tests/HeadLinkCoreTests`)
- Developer install (sudo, replaces the installed daemon and app): `zsh install.sh`
- Release (signs and notarizes, needs Apple credentials): `scripts/make-pkg.sh <version>`, `scripts/ios-release.sh <version>`
- No linter or formatter is configured.
- CI (`.github/workflows/ci.yml`): `swift build`, `swift test` and an unsigned iOS build on
  every PR, on GitHub's macOS runner.

Cloud (Linux) sessions cannot build or test: every target imports macOS frameworks. Say so in
the PR ("not built or tested; CI runs it") and read the PR's CI result instead of claiming it
works. Never run `install.sh`, the release scripts, or `sudo` commands without being asked.

## Done means
- Run the brief's acceptance command (on a Mac, or let CI run it) and quote the result in the PR.
- The PR's CI is green. Red: fix it, at most 2 rounds, then stop and report what fails.
- Existing tests are locked (`.claude/hooks/test-lock.sh` guards `Tests/`). Fix code, not tests,
  unless the brief says "Tests: may change". New test files are fine.

## Risky areas (say so in the brief; reviewer looks harder)
- Root daemon: `Sources/headlink/Daemon.swift`, `Sources/headlink/main.swift`.
- Network input and pairing: `Sources/HeadLinkCore/UDPReceiver.swift`, `Pairing.swift`,
  `iOS/HeadLinkPhone/PhonePairing.swift`.
- Control channel (127.0.0.1 + token): `Sources/HeadLinkCore/Control.swift`.
- Mouse/HID output: `Sources/HeadLinkCore/MouseOutput.swift`, `Sources/VirtualHIDBridge/`.
- Privileged and release scripts: `install.sh`, `uninstall.sh`, `scripts/`.

## Rules that are easy to get wrong
- Pairing packet format is duplicated: `Sources/HeadLinkCore/Pairing.swift` and
  `iOS/HeadLinkPhone/PhonePairing.swift` must change together, or phones stop being accepted.
- New setting: add a default, a `CodingKeys` case and a `decodeIfPresent(...) ?? d.x` line in
  `Settings.swift` so old profiles keep loading. User-facing keys go in the README profile table.
- The daemon runs as root: keep pose input validated, mouse output clamped, the control channel
  on 127.0.0.1 with the token check. Treat changes there as security-sensitive.
- Do not edit `Vendor/` (third-party; pinned to the driver version in `scripts/vhid.env`).
- `configs/dcs.json` is tuned in play; do not change its values unless asked.

## Code graph (Graphify, experimental)
Skip this section entirely when the environment has `GRAPHIFY_OFF=1` (A/B measurement runs).
- If `graphify-out/graph.json` exists, ask the graph before the first grep or file read for a
  "where/who calls/what depends on" question: `graphify def NAME`, `graphify callers NAME`,
  `graphify importers FILE`, `graphify outline FILE`, `graphify query "<question>" --budget 1500`.
  Then read only the lines it points to.
- The graph is a hint, not the truth: it misses typealiases, some constructor calls and anything
  in headers it cannot parse. `callers` already cross-checks with rg; for anything else, confirm
  with grep before changing code.
- Local only. Never add the hosted MCP (`api.graphify.com`) and never run an LLM backend
  (`GRAPHIFY_BACKEND=none`). After code changes, `graphify update .` (no LLM, ~1 s).
- Log `graphify on/off` in the task log line so the two can be compared.

## Code style
- Swift, 4-space indent, `///` doc comments that explain *why* (units in the comment: s, °, counts).
- Logic goes in HeadLinkCore with an XCTest; UI and OS glue stay thin.
- Match the surrounding code; no new dependencies without asking.

## Git
- One clone on the Mac, `~/Developer/HeadLink`, based on `origin/main`. Keep repos out of
  iCloud-synced folders such as `~/Documents`: iCloud adds `* 2` duplicate files that break
  the build. Every task gets its own branch from `origin/main` (joystick work: from
  `feat/joystick`): `feat/<topic>`, `fix/<topic>` or `chore/<topic>`; one branch, one task.
- A parallel task gets a worktree next to the clone, `../HeadLink-<topic>`. Remove the worktree
  (`git worktree remove`) once its branch is merged or dropped.
- `main` is the release and packaging branch: only work meant for the next release is merged
  into it.
- `feat/joystick` (joystick output, Pico bridge) is a long-lived branch on top of `main` and is
  never merged into it. When `main` moves, bring it in (`git rebase main` while the branch is
  unpushed, otherwise `git merge main`; never rebase a pushed branch) and build and test
  before going on. A fix that is not joystick-specific goes on its own `fix/` branch from
  `main`, not on `feat/joystick`.
- Dropped or stale work is kept as `archive/<YYYY-MM-DD>-<topic>` and never merged into main.
  Do not delete archive branches.
- Private notes stay in the working folder but out of git through `.git/info/exclude` (local,
  never pushed), not `.gitignore`. Do not commit them, and keep local signing settings
  (Xcode team, bundle id) out of commits.
- Push and open PRs only when the owner says so (a task brief that asks for a PR counts). In the
  owner's local clone the push URL is disabled on purpose; do not change it unless asked.
- Commit subject in imperative mood, under ~70 chars ("Add …", "Fix …"), body says what and why.
- One logical change per commit. Work on a branch and open a PR; never force-push or rewrite main.
- Before opening a PR, run the `reviewer` agent on the diff and fix BLOCKING findings.
