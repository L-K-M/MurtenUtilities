# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-30

### Added

- System Monitor's space lens takes "macOS and the rest" apart, much of which
  Storage settings lists as System Data: macOS's own volumes, swap, the symbol
  cache, Xcode simulators, macOS downloads, temporary files, logs, files
  shared by all accounts and local snapshots. What stays unidentified is shown
  as such. It is measured only when opened and never asks for access.
- Developer Cleanup's Managed cleanup lists installed Xcode simulator
  runtimes, their caches and macOS's symbol cache, which can grow to tens of
  gigabytes on a developer's Mac, and explains how to remove them. The space
  lens links to it, and to the local snapshots.

### Fixed

- On macOS 27, opening System Monitor in a window of the default size ended
  the app, and so did opening its inspector. Its sidebar and inspector are
  now at most 210 and 320 points wide, and a page that gets too narrow beside
  them scrolls sideways.
- Opening the space lens made macOS ask for access to Apple Music and Photos.
  What Photos, Photo Booth, Music, iTunes, TV, GarageBand, Logic and iMovie
  keep in your home folder now counts as app data, which is measured after
  you press Measure.
- The space lens counted a folder that is a link to another disk as space on
  the startup disk.
- The space lens counted purgeable files in folders but not in the used
  space, so "macOS and the rest" came out too small. Used space now includes
  them, and the lens says how much is purgeable.

## [0.2.0] - 2026-12-27

### Added

- The suite spine: findings and rules, a persisted suggestion ledger
  (episodes, snooze, dismissal, staleness, throttled opt-in notifications),
  the watch coordinator (cadence, timeouts, back-off, pauses, cancellation),
  validated `murten://` routes, and the `SuiteModuleProvider` contract.
- Home window with the suggestion feed, opt-in menu-bar companion, Settings
  (background checks, per-module notifications, pauses, launch at login,
  update checks off by default), Tool menu and module windows.
- All ten rostered tools: Docker Cleaner, Developer Cleanup, Startup Manager,
  App Permission Checkup, Shortcut Detective, Local Network Access, Zen
  Session Recovery, Software Update Finder, CI Runner Manager and System
  Monitor, with their panes, tests and eligible watchers.
- App Permission Checkup can reset every Device Control and Data Access
  decision after inventorying all recorded clients, safely quitting affected
  apps, and verifying they remain closed before each service-wide reset.
- Ad-hoc builds omit Startup Manager and System Monitor's privileged helpers;
  their helper-backed actions remain disabled until a Developer ID build.
- App Permission Checkup's All permissions view lists every recorded
  privacy decision on the Mac, not just the watch list's three
  device-control permissions. It reads the macOS privacy databases
  read-only, on demand, and needs Full Disk Access. It shows per-app and
  per-permission views with search. Its Leftover, Look-alike, Broken (code
  requirement no longer met) and High-risk filters sit beside macOS,
  Managed, disconnected-disk and missing-Automation-target flags. Confirmed,
  bundle-scoped resets of an entry, an app or all leftovers are checked
  against a fresh read. Entries tccutil cannot reset get System Settings
  steps. Copy Report puts a plain-text report on the clipboard. On macOS
  27, where the per-user database is out of reach, the view links each
  per-user Settings list.
- App Permission Checkup's File Access window helps when macOS refuses files
  or drives although a permission is on. It lists running programs whose file
  was deleted or replaced, which macOS can no longer identify, and can ask
  macOS to look every permission up again without changing any.

### Changed

- App Permission Checkup's Reset All shows live process states with names,
  PIDs and executable paths, retains exited rows, and supports in-place
  retries. Per-process Force Quit requires a data-loss confirmation and a
  fresh identity check. An unchecked, session-only risk acknowledgement
  permits resetting with apps still running without bypassing inventory,
  client-scope or reset-result verification.
- App Permission Checkup's Reset All now inventories and clears
  ScreenCapture (Screen & System Audio Recording) and AudioCapture (System
  Audio Recording Only) alongside Accessibility, PostEvent and ListenEvent,
  and links to the Privacy_ScreenCapture settings pane. The watch list,
  Test Pad and watcher checks still cover only the original three
  device-control/input permissions.
- App Permission Checkup's per-app Repair dialog now offers ScreenCapture
  and AudioCapture with explicit bundle-scoped commands, including
  `tccutil reset ScreenCapture com.microsoft.teams2`. Its bounded review
  scrolls while confirmation controls stay visible. Results distinguish
  command success from unverified effective access and explain that MDM
  policy cannot be overridden. Reset All still stops if entries remain,
  explains possible policy or app recreation, and suggests per-app repair
  without silently retrying narrower commands.

- Corrected uneven or pinched limbs in Startup Manager, Local Network Access
  and CI Runner Manager. System Monitor's seated figure now faces left, with
  feet pointing left toward the display. Software Update Finder removes the
  ladder entirely, standing securely on the floor while lowering a yellow
  download into a blue tray. App Permission Checkup uses a simple supported
  kneeling pose with one hand on a magnifier and the other on the knee.
  Developer Cleanup retains the upper body and broom but now has equal-width
  connected legs and left-facing shoes. Docker Cleaner adopts a simple deep
  squat with a clear common floor shared with the containers. Separated the
  network cable from the helper's calf. Closed contact gaps at the
  recovery figure's shoulders, the detective's elbow and the monitor stand.
- Distinct actions and compositions for all ten tool illustrations: a deep
  squat clearing containers, sweeping with connected legs, a startup lever,
  kneeling keyhole inspection, a lounging keyboard detective, cable joining,
  seated recovery, lowering a download into a tray, sprinting CI stages and
  a left-facing seated monitor operator.
- The app icon is a colourful retro Mac workshop, with a perched helper
  and a large wrench on a sunflower-yellow plate.
- The ten tool icons now use colourful flowing stick figures, with larger
  artwork in the home tiles and matching illustrations in suggestions and
  background-check settings.
- Deployment floor raised to macOS 26.
- Modules use descriptive, task-oriented names instead of their source app
  brands; stable routes, settings and on-disk formats are unchanged.
- Locked the app's appearance to light (`NSRequiresAquaSystemAppearance`) —
  a documented product decision, not a missing feature; dark mode would be a
  Rigi redesign, not a reskin.
- App Permission Checkup's Reset All moved out of its Settings panel into an
  always-visible All apps section at the bottom of the pane sidebar, separate
  from per-app repair and available without a watch-list selection; its
  confirmation is a fixed-size sheet with a scrollable review body and
  persistent heading and Cancel/confirmation controls.

### Fixed

- VoiceOver, Voice Control and Switch Control can open tools from the home
  grid again: the tiles looked like buttons to them but offered no press
  action.
- The daily suite update check now repeats while the app keeps running and
  starts as soon as you turn it on; it used to run only at launch. A failed
  check retries within the hour and reports next to Check Now instead of
  raising a home-window banner, and Check Now says when you already have the
  latest release.
- A notification is withdrawn once its suggestion resolves or you snooze or
  dismiss it, and when you switch its tool's background check off. A
  notification clicked while the app is still launching opens its tool.
- Settings › Background Checks keeps each Check and Notify caption next to its
  own switch, names the tool in the switches' accessibility labels, explains
  why the tab is disabled while the menu-bar companion is off, and says when a
  tool cannot be checked on this Mac. The home window's hint about background
  checks has an Open Settings button.
- The home window's status bar no longer counts an unavailable tool as
  available.
- Opened up the tool figures' cramped torso proportions and made artwork
  fitting uniform in non-square frames. App-icon resampling retains alpha.
- Widened the System Monitor illustration's screen and kept the ten-tool
  home grid within the default window without a scrollbar.
- Prevented a startup freeze or crash when the menu-bar companion is off.
- Developer Cleanup now applies every completed measurement before marking a
  scan ready.
- Startup Manager serializes journal access across concurrent tasks.
- Developer Cleanup: Stop now stops an administrator delete. The rest of a
  batch of system-area items or local snapshots used to be deleted anyway;
  now nothing further is deleted once the item in progress is done.
- CI Runner Manager can remove a Forgejo runner whose `.service` marker is
  missing; removal used to fail before the runner was stopped.
- Shortcut Detective no longer leaves an event tap registered after each
  scan's Input Monitoring check.
- Shortcut Detective's live capture switches a tap back on when macOS
  disables it, instead of reporting it as listening while it hears nothing.
- Docker Cleaner encodes the build-cache ID it sends to the daemon instead
  of pasting it into the request.
- System Monitor no longer drops the processes its privileged helper reads
  for it. With the helper installed, other users' and system processes went
  missing from the process table and were counted as identity failures.

## [0.1.0] - 2026-11-01

### Added

- Initial project scaffold: SwiftPM package with `MurtenCore` (module registry,
  suggestion model, watcher protocol) and the `MurtenUtilities` app shell
  (SwiftUI home window + menu-bar companion, RigiUI status bar).
- Standard fleet plumbing: CI, tag-driven releases (universal `.zip` + `.dmg`),
  automated PR review, Dependabot, and the build/release engine stubs.
- Product plan: `PLAN.md`, `docs/architecture.md`, `docs/modules.md`,
  `docs/ui-direction.md`.
