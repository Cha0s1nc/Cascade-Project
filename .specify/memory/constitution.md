# Cascade Constitution

## Core Principles

### I. One UI per Platform Family

- Flutter (`flutter/`) is the app for Windows, Linux, macOS and Android. Swift (`apple/`) is the
  app for iOS, iPadOS and tvOS, so those keep the system's own look, Liquid Glass included.
- New desktop and Android features MUST be built in Flutter. Electron (`desktop/`) and the Swift
  Mac app take fixes only: Electron until 3.0 sunsets it, the Swift Mac app until the Flutter Mac
  build reaches parity (`docs/apple-flutter-plan.md`).
- A screen MUST NOT mix SwiftUI and Flutter. Swift under Flutter as a service plugin is allowed.
- Apps that share a behavior MUST share its meaning: the same settings store keys, the same server
  calls and the same defaults, so a person moving between apps loses nothing. Flutter's gaps are
  tracked one line per feature in `flutter/PARITY.md`.

Rationale: one developer cannot keep three UIs in step; every design change made twice is a change
that drifts.

### II. The Server Is the Truth

- Anything that writes to Jellyfin or Cascade Server MUST read the response and only change local
  state once the server accepted it. A refused write MUST look refused.
- Endpoints MUST be checked against the server's own OpenAPI spec, never written from memory.
- Features that need the server's help go in the Cascade Server plugin (`server/`) and are
  discovered through its capabilities, so every client gets them at once and old servers degrade
  cleanly.

Rationale: write paths reporting success on an HTTP 403, and calls to endpoints that do not exist,
are the bugs this codebase has paid for most (CODEMAP.md, rules 1 and 2).

### III. Say What Leaves the Machine

- A change that makes Cascade contact a new server MUST say so in its pull request, and the README
  and the website MUST keep listing every outside service the apps talk to.
- Cascade MUST NOT bundle shared API keys or run a central relay that carries people's credentials
  or listening history. Third-party services use the person's or the server owner's own key
  (Spicy Lyrics included).
- Access tokens MUST NOT be stored in a plain settings file: the system's secret store, or a file
  only the user can read where the secret store cannot work (the ad-hoc signed Mac apps).
- Lyrics translation and other processing that can run on the device MUST run on the device.
- Testing MUST NOT send playback reports to a real server: run with reports off
  (`-cascade.noReports`, `CASCADE_NO_REPORTS=1`).

Rationale: Cascade is a personal media client; trust depends on people knowing exactly where
their data goes.

### IV. Tested Logic (NON-NEGOTIABLE)

- Logic decided from data (versions, parsing, queue rules, timing) MUST live in the core layers
  (`desktop/src/core/`, `apple/CascadeKit`, `flutter/lib/core/`) with tests, not in UI code.
- Every non-trivial change MUST leave at least one runnable check behind: the smallest test that
  fails if the logic breaks.
- A bug fix MUST come with a test that fails without the fix, where the bug can be reproduced in a
  test at all.
- `npm test` from the repo root, `npm run typecheck` in `desktop/`, and `flutter analyze` and
  `flutter test` in `flutter/` MUST pass before a change lands. Apple UI changes MUST build both
  the `CascadeiOS` and `CascadetvOS` schemes.
- Performance claims MUST be measured, not guessed, before a fix is called a fix.

Rationale: the apps play audio for hours unattended; regressions that only show up in use are the
expensive kind.

### V. Simplicity and Root Causes

- Code MUST match the code around it: naming, comment density and idioms.
- Before writing something new, reuse what the codebase already has, then the standard library,
  then the platform's native feature, then an installed dependency. New dependencies MUST NOT be
  added without asking first.
- No speculative abstractions, configuration or scaffolding for needs that do not exist yet.
- A deliberate shortcut MUST be marked with a `ponytail:` comment naming its limit and the upgrade
  path.
- A bug MUST be fixed at its root, in the shared code every caller goes through, not patched at the
  one call site that was reported.
- Comments explain why, not what the next line does.

Rationale: the smallest correct change is the cheapest to review, test and undo.

### VI. Accessible and Calm by Default

- Every control MUST be reachable by keyboard and labeled for screen readers.
- Motion MUST respect the system's Reduce Motion setting and the apps' own motion setting.
- Text MUST keep at least 4.5:1 contrast against its background in both light and dark mode.

Rationale: a music player is used for long stretches by everyone; nobody should be locked out of it.

## Constraints

- Writing, in code, comments, docs, commit messages and the UI: American English, and no em dashes.
- GitHub Markdown (release notes, pull requests, issues) MUST write each paragraph on one line;
  GitHub renders every newline as a break.
- Commit messages explain why, not only what, and end with the project's attribution line. They
  MUST NOT carry links to AI sessions.
- Apple builds target Apple silicon only (arm64) on every platform.
- Source code is GPL-3.0 with the app store permission at the top of `LICENSE`. The artwork in
  `shared/assets/` is not GPL and MUST NOT be replaced or added to by contributions.
- The supported servers are Jellyfin 10.11 and 12; Cascade Server's features MUST stay optional.

## Development Workflow

- Work lands on `dev`; pull requests target `dev`, one change per pull request. `stable` is the
  release branch and only the maintainer merges into it.
- Release markers (`Release (...)`, `[BETA]`) appear only in a commit's first line and only from the
  maintainer; a stable release needs its `CHANGELOG.md` section.
- Plans for multi-step work live in `docs/` and are updated when a decision changes; Flutter's
  progress lives in `flutter/PARITY.md`.
- Visual changes SHOULD be seen running in the app before they are called done; what was not seen
  MUST be said plainly in the commit or the pull request.

## Governance

- This constitution states the project's non-negotiable rules. Practical detail lives in
  `CONTRIBUTING.md` (how to contribute) and `CODEMAP.md` (where things are and the rules learned the
  hard way). Where they conflict with this document, this document wins and they are corrected.
- Amendments are made with `/speckit-constitution`, in a commit or pull request of their own that
  says what changed and why.
- Versioning is semantic: MAJOR for removing or redefining a principle, MINOR for adding a
  principle or section or materially expanding one, PATCH for wording and clarifications.
- Every plan's Constitution Check (`/speckit-plan`) and every code review checks a change against
  these principles. A justified exception MUST be written down in the plan's Complexity Tracking,
  with why the simpler path was not enough.

**Version**: 1.0.0 | **Ratified**: 2026-12-01 | **Last Amended**: 2026-12-01
