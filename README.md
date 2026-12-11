# Local LLM Switch

Run open-weight LLMs on an Apple Silicon Mac with [Ollama](https://ollama.com), and control them from a small Mac app: install what's missing, download models, load and unload them, and shut everything down to get your memory back.

https://github.com/user-attachments/assets/c92ebcb9-44dc-41ee-a461-65804d8c88e8

*The demo shows the real app's interface driven by a script; nothing was installed or downloaded to make it. Recorded with [`demo/`](demo/README.md).*

Two pieces, use either or both:

| Piece | What it is |
| --- | --- |
| [`macos/`](macos) | **Local LLM Switch**, a native SwiftUI Mac app with a window and a menu bar item. |
| [`scripts/setup-local-llm.sh`](scripts/setup-local-llm.sh) | A shell script that does the same setup from Terminal, plus `claude-local` aliases for Claude Code. |

## Requirements

- macOS 14 Sonoma or later, on Apple Silicon. 24 GB of memory is recommended for the default models.
- About 20 GB of free disk for one model, or 40 GB for both.

## Local LLM Switch (the app)

### What it does

- **Setup checklist.** Checks for Homebrew, Ollama (0.14.0 or later), the background service, the daily model, OrbStack and Open WebUI. It installs each missing item when you click its button. Nothing is installed on launch.
- **Power button.** Starts the Ollama service. Turning it off unloads models, stops the service and (optionally) Open WebUI, then asks before it stops OrbStack.
- **Models.** Lists downloaded models with Load and Unload. Loading one model unloads the other first. Recommended models download with a progress bar, and you can download any other Ollama model by name.
- **Memory meter and menu bar item.** Show how many GB the models use. The menu has Shut Down, Unload Models, Open WebUI and Show Window, and keeps working after you close the window.

### How each prerequisite is installed

| Item | How | Notes |
| --- | --- | --- |
| Homebrew | Opens the [official installer](https://brew.sh) in Terminal | Asks for your Mac password in Terminal, never in the app |
| Ollama | `brew install ollama` | **Update** runs `brew upgrade ollama` only when you click it |
| Background service | Writes `~/Library/LaunchAgents/com.local.ollama.plist` | Never overwrites an existing file. Stops `brew services` or the Ollama menu-bar app first so two servers don't fight over port 11434 |
| Models | Ollama's `/api/pull` | Checks free disk first. A cancelled download resumes next time |
| OrbStack | `brew install --cask orbstack` | Optional |
| Open WebUI | `docker run … ghcr.io/open-webui/open-webui:main` | Optional. Bound to `127.0.0.1:3000`. Reuses an existing `open-webui` container |

If a Homebrew step fails because it needs a password, the app offers **Run in Terminal instead**.

### Install it

1. Download `LocalLLMSwitch-<version>.zip` from [Releases](../../releases) and unzip it.
2. Drag **Local LLM Switch** into Applications.
3. Open it. The app isn't signed with an Apple Developer ID, so macOS blocks the first launch:
   - Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Local LLM Switch, then confirm.
   - Or, in Terminal: `xattr -dr com.apple.quarantine "/Applications/Local LLM Switch.app"`

You only do this once per version. If you'd rather not trust a downloaded binary, build it yourself (below); the result is identical.

### Build from source

Needs the Xcode command line tools (`xcode-select --install`). Full Xcode isn't required.

```bash
./scripts/build-app.sh                 # → dist/Local LLM Switch.app and dist/LocalLLMSwitch-0.1.0.zip
cd macos && swift test                 # unit tests (status parsing, setup steps, download progress)
VERSION=1.2.0 BUNDLE_ID=com.example.llmswitch ./scripts/build-app.sh
```

Releases are automated: release-please keeps a release PR open from the merged PR titles, and merging it builds the zip and attaches it to the GitHub release.

### Settings

All settings live in [`macos/Sources/SwitchCore/Config.swift`](macos/Sources/SwitchCore/Config.swift): the service label, host and port, context length (16K), keep-alive (10 min), the Open WebUI port and image, and the recommended models. They match the setup script, so both manage the same service.

### Code layout

| Path | What's in it |
| --- | --- |
| `macos/Sources/SwitchCore/` | Settings, the fixed shell scripts, status parsing, the setup checklist and download progress. No UI; unit-tested. |
| `macos/Sources/LocalLLMSwitch/` | The SwiftUI app: window, menu bar item, process runner and Ollama HTTP client. |
| `scripts/build-app.sh` | Builds, bundles, ad-hoc signs and zips the app. |
| `scripts/make-icon.swift` | Draws the app icon. |

## The setup script

```bash
chmod +x scripts/setup-local-llm.sh
./scripts/setup-local-llm.sh                      # Ollama, service, gemma4:26b, aliases
./scripts/setup-local-llm.sh --with-qwen --webui  # plus the coding model and Open WebUI
./scripts/setup-local-llm.sh --context 32768      # bigger context window
./scripts/setup-local-llm.sh --uninstall          # remove the service and aliases
```

It adds these aliases to `~/.zshrc`: `llm-chat`, `claude-local`, `claude-local-code` (with `--with-qwen`) and `llm-gpu-boost`.

## Default models

| Model | Ollama tag | Size | Role |
| --- | --- | --- | --- |
| Gemma 4 26B (MoE) | `gemma4:26b` | ~15 GB | Daily model: writing, summaries, chat |
| Qwen 3.6 35B-A3B, 3-bit | `batiai/qwen3.6-35b:iq3` | ~15 GB | Coding. Tight fit on 24 GB, so run it alone |

The Qwen build is a community quantization, not an official Ollama tag. Treat it as third-party content.

## Security

- Ollama has no authentication, so everything listens on `127.0.0.1` only. Don't change `OLLAMA_HOST` to `0.0.0.0`.
- Open WebUI is published on `127.0.0.1:3000`, not `0.0.0.0`.
- The app isn't sandboxed, because it runs `brew`, `launchctl` and `docker`. Its shell commands are fixed strings in `Config.swift`. Model names go to Ollama's HTTP API as JSON, never into a shell command.
- `claude-local` sets `ANTHROPIC_API_KEY=""`, so local sessions can't fall through to paid API calls.

## Uninstall

```bash
./scripts/setup-local-llm.sh --uninstall   # service + aliases
ollama rm gemma4:26b; ollama rm batiai/qwen3.6-35b:iq3
brew uninstall ollama; rm -rf ~/.ollama
docker rm -f open-webui; docker volume rm open-webui
```

## Status

The status checks, checklist and download progress are unit-tested, and the app has been run against a Mac that already had everything installed. The install steps haven't been run on a clean Mac yet. Reports and pull requests are welcome.

## Contributing

Issues and pull requests are welcome. PR titles follow [Conventional Commits](https://www.conventionalcommits.org) (`fix: ...`, `feat: ...`), and CI runs the unit tests, the app build and a check against a real Ollama. [`CLAUDE.md`](CLAUDE.md) covers the layout, tests and rules for changes.

## License

[MIT](LICENSE)
