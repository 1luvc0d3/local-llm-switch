# Local LLM Switch

Run open-weight LLMs on an Apple Silicon Mac with [Ollama](https://ollama.com), and control them from a small Mac app: install what's missing, download models, load and unload them, and shut everything down to get your memory back.

Two pieces, use either or both:

| Piece | What it is |
| --- | --- |
| [`app/index.html`](app/index.html) | **Local LLM Switch**, a one-window Mac app that runs as an installed Claude desktop artifact. |
| [`scripts/setup-local-llm.sh`](scripts/setup-local-llm.sh) | A shell script that does the same setup from Terminal, plus `claude-local` aliases for Claude Code. |

## Requirements

- macOS on Apple Silicon. 24 GB of memory is recommended for the default models.
- About 20 GB of free disk for one model, or 40 GB for both.
- For the app: the [Claude desktop app](https://claude.ai/download), signed in.

## Local LLM Switch (the app)

### What it does

- **Setup checklist.** Checks for Homebrew, Ollama (0.14.0 or later), the background service, the daily model, OrbStack and Open WebUI. It installs each missing item when you click its button. Nothing is installed on launch.
- **Power button.** Starts the Ollama service. Turning it off unloads models, stops the service and (optionally) Open WebUI, then asks before it stops OrbStack.
- **Models.** Lists downloaded models with Load and Unload. Loading one model unloads the other first. Recommended models download with a progress bar, and you can download any other Ollama model by name.
- **Memory meter and menu bar item.** Show how many GB the models use, with Shut down, Unload models and Open WebUI in the menu.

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

A Claude artifact can run commands on your Mac only if it belongs to your own Claude account or organization. A copy shared from someone else's account can't get that permission. So publish your own copy:

1. Clone this repo.
2. In [Claude Code](https://claude.com/claude-code) with the claude.ai artifacts connector, ask:
   > Publish `app/index.html` as a new artifact titled "Local LLM Switch" and declare the `desktop` capability.
3. Open the artifact in the Claude desktop app and choose **Install as app**.
4. Open the installed app and click **Allow access** (command access plus a menu bar item). Each new version you publish asks again.

### Settings

The constants at the top of the `<script type="module">` block set the service label, host and port, context length (16K), keep-alive (10 min), the Open WebUI port and image, and the recommended models. Change them before you publish.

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
- The app has full command access once you allow it. Its commands are fixed strings. Model names are sent to `curl` as JSON on stdin, never placed in a shell command line.
- `claude-local` sets `ANTHROPIC_API_KEY=""`, so local sessions can't fall through to paid API calls.

## Uninstall

```bash
./scripts/setup-local-llm.sh --uninstall   # service + aliases
ollama rm gemma4:26b; ollama rm batiai/qwen3.6-35b:iq3
brew uninstall ollama; rm -rf ~/.ollama
docker rm -f open-webui; docker volume rm open-webui
```

## Status

The app has been checked against stubbed command output. Its install paths haven't been run on a clean Mac yet. Reports and pull requests are welcome.

## License

[MIT](LICENSE)
