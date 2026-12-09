# Notes for Claude

## Working agreement with Hassan (read first, every session)

Hassan briefs, tests, approves and decides. Claude executes. This has been repeated many times: do not hand him execution steps.

- **Never give Hassan commands to paste, buttons to click, or steps to run** (terminal, Telegram, web dashboards, settings pages, anything) when any route lets Claude do it. Find that route first:
  1. Do it in this session (tools, `gh api`, MCP connectors, CI on GitHub Actions).
  2. Reach his Mac: `list_computer_folders` then `request_computer_folder`, then computer use if it is offered.
  3. Start a session that runs on his Mac: `mcp__ccd_session__start_session` with `target: "local"`, a self-contained prompt that says "do everything yourself, the user only approves", then tell him only "click Start on the card and choose Local / This Mac".
  4. For anything in a browser that no tool covers: hand him a ready-to-paste prompt for the **Claude in Chrome** extension, not manual steps.
- **Only truly human steps go to him:** typing passwords or secrets, OAuth sign-ins, 2FA codes, macOS permission dialogs (name the exact button), physical actions.
- When he must decide, give a recommendation and one clear choice. Do not offer him "run these commands" as an option.
- Report results and send pictures yourself (screenshots, CI artifacts) instead of asking him to look.

## Machines and access (learned 2026-12)

- Mac mini (`macmini.lan`): Remote Control lists folders `PROJ` and `HsnSZ`, but they were **not offered to cloud sessions** (reason not shown: hidden-folder location, an outdated Claude app, or cloud command access off). Until that is fixed, use a local `start_session` card for anything that needs macOS. When he uses "Do this task here", the job comes back to the cloud, so tell him to pick **Local** on the card.
- Cloud sessions are Linux. For Swift on Linux: swift.org downloads are blocked and Docker Hub rate-limits, but `mirror.gcr.io/v2/library/swift/...` works. Pull the image index for `6.0-noble`, take the largest layer of the amd64 manifest, and untar it; `usr/bin/swiftc` then compiles Foundation-only code and tests.
- macOS builds: use a GitHub Actions `macos-15` job (free on public repos). From the cloud container, `gh api` can read run status and **job logs**, but **artifact downloads are blocked** (blob host) and `actions/permissions` is refused. To get files out of CI, print them into the log (for example `base64 -b 76`) and decode them from the log.

## Shipping (Hassan granted standing permission to merge, 2026-12-09, in his own words: "standing permission to merge")

- Build on a `claude/...` branch, run `./Tests/run.sh` and let the **Build** workflow pass on macOS. Then merge to `main` without asking.
- The **Release** workflow (`.github/workflows/release.yml`) then builds, signs with the `MP_RELEASE_KEY` secret, bumps the version (`feat` gives minor, otherwise patch) and publishes. Installed apps check hourly and show "Update now" in the menu bar panel.
- If a macOS job is cancelled with "not acquired by Runner", that is GitHub capacity, not a code failure.
- The Release workflow runs on every push to `main` and publishes whenever Sources, Resources or build.sh changed since the last tag, so a failed release catches up on the next push. Cloud sessions cannot push tags, start workflows or re-run jobs (the proxy and token refuse it); a normal push to `main` is the way to trigger a release. On a Mac, pushing a tag `vX.Y` publishes exactly that version.
- Report to him: what shipped, the version, and that the update is waiting in the app.

## This repository

- Swift macOS menu bar app, built with `./build.sh` (swiftc, no Xcode project), tests with `./Tests/run.sh`. Releases publish themselves from `main` (see Shipping). `./release.sh` on the Mac is only a fallback.
- `Sources/WarmthRules.swift`, `Sources/SleepRules.swift` and `Sources/ScheduleRules.swift` are Foundation-only, so their tests also run on Linux. Everything else needs macOS: check it with the `Build` workflow (`.github/workflows/build.yml`), which also uploads a test app, renders the Warmth page with `MonitorPilot snapshot Warmth`, and prints that picture into the log as base64.
- `MonitorPilot snapshot <page> <png>` renders any main-window page without showing it. `MonitorPilot warmth` prints the Warmth schedule.
- Settings are JSON blobs in UserDefaults (`settings`, `warmth`, `whitePoint`) under `com.hassan.monitorpilot`. New fields must decode when missing (optional, or `decodeIfPresent`), so older saves still load.
