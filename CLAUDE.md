# CLAUDE.md

Guidance for Claude Code (and other agents) working in this repository.

## What this is

**Local LLM Switch**: a native SwiftUI Mac app (macOS 14+, Apple Silicon) that installs, starts, stops and manages a local Ollama setup, plus `scripts/setup-local-llm.sh`, which does the same setup from Terminal. Both manage the same LaunchAgent (`com.local.ollama`, `127.0.0.1:11434` only).

## Layout

| Path | What's in it |
| --- | --- |
| `macos/Sources/SwitchCore/` | Pure logic, no UI: `Config.swift` (every setting and every fixed shell script), `Status.swift` (status parsing, setup checklist, download progress, helpers) |
| `macos/Sources/SwitchApp/` | The app's library: `AppState` (actions, plus a demo mode that runs nothing), `Shell` (process runner), `OllamaClient` (HTTP), `Views`, `DemoWindow` |
| `macos/Sources/LocalLLMSwitch/` | The `@main` app: window and menu bar item |
| `macos/Sources/SwitchE2E/` | `swift run switch-e2e`: checks against a real Ollama |
| `macos/Sources/SwitchDemo/` | `swift run switch-demo`: renders the real views with scripted state into frames for the demo video |
| `demo/` | The demo video pipeline (Node, Playwright, ffmpeg); see `demo/README.md` |
| `macos/Tests/SwitchCoreTests/` | Swift Testing unit tests for SwitchCore |
| `scripts/build-app.sh`, `scripts/make-icon.swift` | Build, bundle, icon, ad-hoc sign, zip |
| `scripts/setup-local-llm.sh` | The Terminal setup script |

## Build and test

Needs the Xcode command line tools; full Xcode isn't required. Tests use Swift Testing (`import Testing`), not XCTest, because the command line tools ship only Swift Testing.

```bash
cd macos && swift build          # debug build
cd macos && swift test           # unit tests
./scripts/check.sh               # unit tests + script syntax; CI runs this
./scripts/build-app.sh           # dist/Local LLM Switch.app + zip (VERSION=, BUNDLE_ID= to override)
```

The app can't be built or tested on Linux (SwiftUI, AppKit). If you can't run Swift, say so in the PR: CI on `macos-15` is then the only verification.

### End-to-end

`.github/workflows/e2e.yml` runs nightly, on PRs and by hand:

- `e2e`: installs Ollama with Homebrew, runs `ollama serve`, then `swift run switch-e2e`. It pulls `smollm2:135m`, loads and unloads it with `keep_alive` the way the app does, decodes `/api/version`, `/api/tags`, `/api/ps` and the streamed `/api/pull` with SwitchCore's types, and runs the status script.
- `upstream`: the recommended model tags (read from `Config.swift`), the Open WebUI image, the OrbStack cask, the Ollama formula and the Homebrew installer URL still exist.

Scheduled failures open a `nightly-e2e` issue that closes itself when a run passes. To reproduce locally: `ollama serve &` then `cd macos && swift run switch-e2e` (it pulls and then deletes a ~270 MB model).

## Rules for changes

- Every shell command the app runs is a fixed string in `Config.swift` (`Scripts`). Never build a shell command from user input or from Ollama/API output. Model names go to Ollama's HTTP API as JSON.
- Everything listens on `127.0.0.1`. Never change `OLLAMA_HOST` or the Open WebUI port binding to `0.0.0.0`.
- The app never installs anything without a click, never overwrites an existing LaunchAgent plist or `open-webui` container, and never runs `brew upgrade` unasked.
- A status the app can't check (Ollama off, OrbStack off) is `.unknown`, never `.missing`.
- Keep `Config.swift` and `scripts/setup-local-llm.sh` in step (label, port, context, keep-alive, models, Docker flags).
- Add or update unit tests in `macos/Tests/` for logic changes in SwitchCore.
- Demo mode (`AppState(demo: true)`) must stay inert: every action and `refresh()` returns early, so the recorder can't run a command or call Ollama. `.demoTarget(...)` only marks where the demo pointer goes.

## Commits and PRs

- Never push to `main`; work on a branch and open a PR. PRs are squash-merged and the PR title becomes the commit, so titles follow Conventional Commits (CI's `pr-title` check enforces it): `feat:`, `fix:`, `perf:`, `refactor:`, `docs:`, `test:`, `build:`, `ci:`, `chore:`, optional scope (`fix(app): ...`), `!` for breaking.
- Don't bump versions by hand.

## Releases

Don't bump versions or push tags by hand. On every push to `main`, release-please (`.github/workflows/release.yml`) keeps a `chore(main): release X.Y.Z` PR open, computed from the PR titles merged since the last release (`feat:` minor, `fix:`/`perf:` patch, `!` major). It bumps `version.txt` and `CHANGELOG.md`. Merging it tags `vX.Y.Z` and creates the GitHub release; the `build` job then runs the tests, builds the app at that version and attaches `LocalLLMSwitch-X.Y.Z.zip`. Release PRs always need a human. For minor and major releases (`X.Y.0`) the job also puts the demo video at the top of the release notes, using the first `github.com/user-attachments` link in `README.md`; patch releases keep the plain changelog.

`RELEASE_PLEASE_TOKEN` is a fine-grained PAT for this repo only (Contents, Pull requests and Workflows: read & write). If it expires, release-please and the auto-merge sweep fail: rotate it.

## Dependencies

The Swift package has no dependencies. Dependabot (`.github/dependabot.yml`) updates GitHub Actions monthly with `ci(deps):` titles: minor/patch grouped in one PR, majors in another.

## Auto-merge

`.github/workflows/auto-merge.yml` merges low-risk PRs without a human once the required checks (`test`, `pr-title`) pass. The rule lives in `.github/scripts/auto-merge-eligible.sh`: Dependabot GitHub Actions minor/patch updates that don't touch `release.yml`. Majors, release PRs, code changes and agent PRs always need a human. The `evaluate` job runs from main (`pull_request_target`, never checks out PR code) and marks an eligible head commit with an `auto-merge/eligible` status; the `sweep` job (push to main, every 30 minutes) enables squash auto-merge for marked PRs and updates the ones that fall behind main, using `RELEASE_PLEASE_TOKEN` since merges and pushes made with `GITHUB_TOKEN` don't trigger workflows. Test rule changes locally: `REPO=1luvc0d3/local-llm-switch PR=<n> .github/scripts/auto-merge-eligible.sh` (Dependabot PRs also need `DEPS` and `ECOSYSTEM`, as fetch-metadata outputs them).

## Scheduled maintenance agents

Three Claude Code routines run against this repo and post as the maintainer's account, signing each comment with `— automated maintenance (Claude routine: ...)`: a daily watch (nightly-e2e failures, new Ollama releases, upstream changes), a weekly triage (issues, PRs, a Maintenance log comment) and a monthly health report (a Project health comment). They only open issues, comments and PRs from `claude/*` branches, never merge, and none of their PRs is auto-merge eligible.
