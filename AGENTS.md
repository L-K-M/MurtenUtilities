# AGENTS.md

Guidance for AI coding agents working in the **MurtenUtilities** repository.

## What MurtenUtilities Is

Murten Utilities is a macOS utility *suite* — one app that collects Docker
Cleaner, Developer Cleanup, Startup Manager, App Permission Checkup, Shortcut
Detective, Local Network Access, Zen Session Recovery, Software Update Finder,
CI Runner Manager and System Monitor behind a Norton-Utilities-style home
screen. Their source targets keep the legacy app names. An opt-in menu-bar
companion suggests when a tool would help. The product plan is
[PLAN.md](PLAN.md); the contracts are
[docs/architecture.md](docs/architecture.md); per-module status is
[docs/modules.md](docs/modules.md). All ten rostered tools are available;
eligible tools also contribute opt-in watchers and suggestion routes.

## Tech Stack

- **Language:** Swift 6 toolchain (`swift-tools-version: 6.2`,
  `swiftLanguageModes: .v5`), macOS 26+ deployment.
- **Layout:** `Package.swift` at the root (no `.xcodeproj`):
  - `Sources/MurtenCore/` — pure logic: registry, findings, rules, the
    suggestion ledger and store, routes, settings, the watch coordinator.
    No AppKit, no process spawning, no privilege; builds on Linux.
  - `Sources/MurtenModuleKit/` — `SuiteModuleProvider`, the contract every
    migrated module implements.
  - `Sources/MurtenShell/` — the app as a testable library: `AppModel`,
    live services, scenes (`Window` home + opt-in `MenuBarExtra`), views.
  - `Sources/MurtenUtilities/` — the executable: `@main` and the module
    catalog (one file per module under `Catalog/`).
  - `Sources/<Tool>…` — one block of targets per migrated module
    ([docs/migrating-a-module.md](docs/migrating-a-module.md)).
- **UI chrome:** [Rigi](https://github.com/L-K-M/Rigi) `RigiUI` — the classic
  AppKit controls shared with Lucerne and Sion — pinned to an **immutable
  commit** in `Package.swift` (Rigi has no tags; bump deliberately). Modules'
  own panes are SwiftUI; Rigi provides window chrome, status bars, wells and
  palettes — see docs/ui-direction.md.
- **Dependency discipline:** Rigi is the one sanctioned dependency. Nothing
  else without a documented reason in PLAN.md.

## Build & Test

```sh
swift build            # package (fetches Rigi on first run)
swift test             # full test suite
./scripts/build-app.sh # dist/MurtenUtilities.app, ad-hoc signed (--debug, --universal)
```

`scripts/build.sh` / `scripts/release.sh` are thin stubs over the shared
`lkm-build` / `lkm-release` engines (the `release-tool` repo); the build engine
delegates assembly to `scripts/build-app.sh` via the `swiftpm` kind — which
also regenerates the icon via `scripts/make-icon.swift` from the committed
master (`scripts/generate-app-icon.sh` compiles `media-sources/icon.swift`
with the shared artwork into `assets/MurtenUtilities-icon.png`). Releases
are cut by tagging: `scripts/release.sh X.Y.Z --push` — see `CICD.md`.

## Conventions

- Standard Swift API Design Guidelines; one type per file; `// MARK:` sections.
- Keep `MurtenCore` free of AppKit, process spawning and privilege — it is the
  half that must stay unit-testable. Migrated tools keep their own `*Core`
  purity the same way.
- Comments explain *why*; the detection-vs-repair split and the opt-in
  resident design are deliberate and load-bearing.

## Critical Constraints

- **Detection never repairs.** A `Watcher` produces `Suggestion`s; remediation
  lives in the module behind explicit user confirmation. Do not give a watcher
  a write path.
- **Watchers observe unprivileged.** If a check needs privilege to *run*, it
  is not a watcher — put it in the module's tool flow.
- **The suite is opt-in, not nagware.** Resident mode, launch at login
  (`SMAppService`), and notifications are off until the user turns them on;
  suggestions dedupe and snooze. No modal alerts for findings.
- **Light appearance only.** `NSRequiresAquaSystemAppearance` keeps the app
  aqua under a dark system — a deliberate product decision
  (docs/ui-direction.md). Don't add dark-appearance paths; changing it means
  redesigning Rigi theming first.
- **Per-module privilege stays per-module.** Merging tools into one binary
  must not union their privileges into an ambient grant — each repair asks at
  its own write time, exactly as the standalone apps do today.
- **Bundle id is `ch.lkmc.MurtenUtilities`** — keep it and
  `NSHumanReadableCopyright` ("Public domain (Unlicense)") consistent with
  `LICENSE`; `ci.yml` asserts both.

## Do / Don't

- **Do** update `README.md`/`AGENTS.md`/`PLAN.md`/`docs/` when behavior,
  module status or workflows change.
- **Don't** add third-party dependencies beyond Rigi; system frameworks only.
- **Don't** commit signing credentials or provisioning profiles.
- **Don't** build the suggestion engine into a notification firehose — when in
  doubt, quieter is correct.

## Mac checks on GitHub

GitHub has few Mac machines, so its Mac jobs run only for releases and when
started by hand: `gh workflow run ci.yml --ref <branch>`. On pull requests
they are skipped. After changing code that only a Mac can build, run the build
and the tests on a Mac before merging, or start the job by hand and wait for
it.

<!-- shared-rules:start -->

## Working practices

- Follow explicit task instructions over the default workflow below.
- Writing the code is not finishing the task. A task is finished when
  its changes are merged to main through a PR that passed CI and review,
  or when the user explicitly accepts a different end state.
- Start every task on current code. Fetch first, then cut the task
  branch from origin/main — never from a stale local branch or an old
  checkout. To continue existing work, rebase or merge the latest
  origin/main into it before editing. Never overwrite existing work to
  update.
- Resolve ambiguity before making consequential changes. State low-risk
  assumptions; ask when scope, safety, or expected behavior is unclear.
- Keep changes focused. Do not modify unrelated code, formatting, or comments.
- Prefer surgical edits over whole-file rewrites when the result is equivalent.
- Stage only intended files. Inspect the diff before committing.

## Communication

- Be concise, factual, and direct. Preserve necessary context and uncertainty.
- Avoid praise, motivational filler, emojis, and em dashes in new prose.
- Address the reader directly in user-facing copy.
- Report what was verified and what remains unverified. Never imply that an
  unavailable check passed.

## Code design

- Prefer early returns and shallow nesting. Separate logical blocks with
  blank lines.
- Use descriptive constants or enums for meaningful or repeated values.
  Use existing standard definitions for protocol/specification constants.
  Keep obvious, one-off values inline.
- Use enums for behavioral modes that would otherwise require ambiguous
  boolean arguments.
- Default members to private. Widen visibility only for required consumers,
  and review the change as an API design decision.
- Follow the repository's declared dependency boundaries. UI and controllers
  must use application services rather than directly accessing databases,
  subprocesses, sockets, or other low-level mechanisms.
- Encapsulate low-level mechanics behind domain-oriented interfaces.
- Reuse genuinely shared logic. Avoid speculative abstractions and layers
  that only forward calls.
- Prefer pure functions for business rules and immutable data where practical.
  Isolate side effects; document non-obvious state ownership or synchronization.
- Explain non-obvious intent, constraints, and tradeoffs in comments.
  Do not narrate obvious code. Add examples or diagrams when they clarify it.

## Validation and errors

- Validate untrusted input at entry points. Where practical, represent valid
  states in types and enforce persistent invariants in database schemas.
- Represent absence and failure explicitly.
- Use assertions for internal programming invariants, not external-input
  validation or required runtime error handling.
- Prefer explicit, actionable errors over silent failure or undocumented
  fallback. Document intentional recovery behavior.
- Never report a skipped or failed operation as successful.

## Bug fixes

1. Identify the root cause and define an observable success criterion.
2. Add a regression test and observe the relevant failure before fixing it.
3. Implement the fix and observe the test passing.
4. Check surrounding behavior for regressions and architectural consistency.

If an automated regression test is impractical, document the reproduction
and verification procedure. State any inability to reproduce the failure.

## Verification

- Run relevant tests and lint after changes.
- Choose coverage by affected behavior and risk, not patch size.
- Use integration or end-to-end tests for critical workflows and boundaries;
  test isolated business rules at the lowest effective level.
- Run broader suites for cross-cutting or high-risk changes, and the full
  required release checks before releasing.
- Validate the requested command, options, platform, and configuration.
  Unrelated green CI is not proof that the reported problem is fixed.
- Recheck after the final edit. Distinguish local checks from CI results.

## Commit messages

- Use a capitalized, imperative subject without a final period.
- Target 50 characters; never exceed 72.
- Separate the subject and body with one blank line.
- Wrap body text at 72 characters.
- Explain what changed and why. Leave implementation mechanics to the code.

## Implementation and review

Unless explicitly instructed otherwise:

1. Work on a focused branch cut from the latest origin/main and open a PR
   against main before reporting the task as done.
2. Inspect CI results and completed review feedback for the latest commit.
   A successful reviewer job does not mean the review found no problems.
3. Address important findings or explain why they do not apply. Handle minor
   findings according to the stopping rules below.
4. Evaluate each fix in the surrounding project, add regression coverage,
   and rerun affected checks before pushing.
5. Repeat until a stopping criterion is met.
6. Merge without asking again once the stopping criterion is met, required
   checks pass on the latest commit, and no unresolved blockers or required
   human review requests remain.

### Reviewer context limits

The automated PR reviewer does not see the user's original prompt or
conversation. It may suggest changes that go against or beyond what the
user asked for. Do not implement such suggestions. Note each conflict and
report it to the user at the end of the thread.

### Automated review stopping rules

Judge findings by verified impact, not the reviewer's severity label.
Important findings concern correctness, security, data loss, broken builds,
or materially degraded behavior/performance.

Track completed review rounds and consecutive rounds without important
findings. Reruns of the same revision and integration failures do not count.

- No applicable actionable feedback: finish immediately.
- First minor-only round: optionally fix worthwhile, low-risk findings.
  Do not manufacture another push merely to obtain another review.
- Two consecutive rounds without important findings: stop responding to
  automated nitpicks, even if actionable minor suggestions remain.
  Defer worthwhile leftovers rather than continuing the cycle.
- A confirmed important finding resets the minor-only streak. Address it
  and verify the fix before continuing.

After ten completed rounds, enter stabilization:

- Stop optional cleanup, refactoring, and nitpick fixes.
- One completed review without confirmed important findings is sufficient
  to finish, even if minor suggestions remain.
- Continue only for confirmed important defects. If resolving them stalls,
  report the blockers rather than continuing indefinitely.

These limits end optional automated-feedback work. They do not waive
confirmed blockers, unresolved human review requests, or required checks.

### Reviewer integration failures

After two consecutive reviewer timeouts on a PR, waive automated review and
continue once required checks pass and no human blocker remains. Report the
waiver; never claim review passed. After two other consecutive integration
failures, stop and report the review gap.

## Ending a task

- A task ends with its changes merged to main — not with code written,
  and not with a PR merely opened. An open PR is work in progress:
  monitor CI on the latest commit, address review findings per the
  stopping rules, and merge once the criteria are met.
- Never finish with uncommitted changes or unpushed commits in the
  worktree. Commit, push, and open or update the PR first.
- If a step is impossible (missing push access, CI failure, reviewer
  outage), report the exact blocker instead. Never present unreviewed or
  unmerged work as finished.
- Before finishing, confirm: the requested behavior is implemented
  without unrelated changes; relevant checks pass on the latest code;
  important review findings are addressed or rejected with reasons;
  deferred suggestions, remaining risks, and validation gaps are
  disclosed.
- The final response states where the work stands: branch, PR, CI
  status, review rounds completed, and whether it is merged.

<!-- shared-rules:end -->
