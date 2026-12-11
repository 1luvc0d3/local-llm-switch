#!/usr/bin/env bash
# setup-local-llm.sh — local LLM setup for an Apple Silicon Mac (tuned for 24 GB)
#
# What it does:
#   1. Checks you're on Apple Silicon and installs Homebrew + Ollama if missing
#   2. Runs Ollama as a LaunchAgent bound to 127.0.0.1 only, with a larger context window
#   3. Pulls gemma4:26b (daily driver) and runs a quick speed test
#   4. Adds a `claude-local` alias so Claude Code can use the local model
#   Optional: --with-qwen (coding model), --webui (Open WebUI on localhost:3000 via OrbStack/Docker)
#
# Usage:
#   chmod +x setup-local-llm.sh
#   ./setup-local-llm.sh                    # base setup
#   ./setup-local-llm.sh --with-qwen --webui
#   ./setup-local-llm.sh --context 32768    # bigger context (watch memory pressure)
#   ./setup-local-llm.sh --uninstall        # remove LaunchAgent + alias (keeps models and Ollama)
#
# Safe to re-run: every step checks before acting.

set -euo pipefail

MAIN_MODEL="gemma4:26b"
CODE_MODEL="batiai/qwen3.6-35b:iq3"
CONTEXT_LENGTH=16384
WITH_QWEN=0
WITH_WEBUI=0
UNINSTALL=0

PLIST_LABEL="com.local.ollama"
PLIST_PATH="$HOME/Library/LaunchAgents/${PLIST_LABEL}.plist"
LOG_DIR="$HOME/Library/Logs/ollama"
ZSHRC="$HOME/.zshrc"
MARK_BEGIN="# >>> local-llm (setup-local-llm.sh) >>>"
MARK_END="# <<< local-llm (setup-local-llm.sh) <<<"
OLLAMA_URL="http://127.0.0.1:11434"

# ---------- helpers ----------
c_blue=$'\033[1;34m'; c_green=$'\033[1;32m'; c_yellow=$'\033[1;33m'; c_red=$'\033[1;31m'; c_off=$'\033[0m'
step() { printf '\n%s==>%s %s\n' "$c_blue" "$c_off" "$*"; }
ok()   { printf '%s  ✓%s %s\n' "$c_green" "$c_off" "$*"; }
warn() { printf '%s  !%s %s\n' "$c_yellow" "$c_off" "$*"; }
die()  { printf '%s  ✗%s %s\n' "$c_red" "$c_off" "$*" >&2; exit 1; }

usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# ---------- args ----------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --with-qwen) WITH_QWEN=1 ;;
    --webui)     WITH_WEBUI=1 ;;
    --context)   shift; [[ "${1:-}" =~ ^[0-9]+$ ]] || die "--context needs a number"; CONTEXT_LENGTH="$1" ;;
    --uninstall) UNINSTALL=1 ;;
    -h|--help)   usage ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
  shift
done

remove_alias_block() {
  [[ -f "$ZSHRC" ]] || return 0
  if grep -qF "$MARK_BEGIN" "$ZSHRC"; then
    cp "$ZSHRC" "$ZSHRC.bak.$(date +%s)"
    awk -v b="$MARK_BEGIN" -v e="$MARK_END" '
      $0==b {skip=1; next}
      $0==e {skip=0; next}
      !skip' "$ZSHRC" > "$ZSHRC.tmp" && mv "$ZSHRC.tmp" "$ZSHRC"
  fi
}

# ---------- uninstall ----------
if [[ $UNINSTALL -eq 1 ]]; then
  step "Uninstalling local-llm setup"
  launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
  rm -f "$PLIST_PATH" && ok "Removed LaunchAgent"
  remove_alias_block && ok "Removed claude-local alias from ~/.zshrc (backup saved)"
  warn "Left Ollama and downloaded models in place. To remove them too:"
  echo "     ollama rm $MAIN_MODEL; ollama rm $CODE_MODEL; brew uninstall ollama; rm -rf ~/.ollama"
  exit 0
fi

# ---------- 1. preflight ----------
step "Checking this Mac"
[[ "$(uname -s)" == "Darwin" ]] || die "This script is for macOS."
[[ "$(uname -m)" == "arm64" ]]  || die "Apple Silicon (arm64) required."
RAM_GB=$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))
ok "Apple Silicon, ${RAM_GB} GB unified memory"
if (( RAM_GB < 24 )); then
  warn "Under 24 GB: gemma4:26b won't fit comfortably."
  MAIN_MODEL="gemma4:e4b"
  WITH_QWEN=0
  warn "Using $MAIN_MODEL and skipping the Qwen coding model."
fi
FREE_GB=$(df -g "$HOME" | awk 'NR==2{print $4}')
NEED_GB=20; (( WITH_QWEN )) && NEED_GB=40
(( FREE_GB >= NEED_GB )) || die "Need ~${NEED_GB} GB free disk; you have ${FREE_GB} GB."
ok "${FREE_GB} GB free disk"

# ---------- 2. Homebrew + Ollama ----------
step "Installing Ollama"
if ! command -v brew >/dev/null 2>&1; then
  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  else
    die "Homebrew not found. Install it from https://brew.sh, then re-run this script."
  fi
fi
if command -v ollama >/dev/null 2>&1; then
  ok "Ollama already installed ($(ollama --version 2>/dev/null | awk '{print $NF}'))"
  brew list ollama >/dev/null 2>&1 && brew upgrade ollama >/dev/null 2>&1 || true
else
  brew install ollama
  ok "Ollama installed"
fi
OLLAMA_BIN="$(command -v ollama)"

# Claude Code compatibility needs Ollama >= 0.14.0
VER="$(ollama --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | tail -1 || true)"
if [[ -n "$VER" ]]; then
  MAJ=${VER%%.*}; REST=${VER#*.}; MIN=${REST%%.*}
  if (( MAJ == 0 && MIN < 14 )); then
    die "Ollama $VER is too old for Claude Code (need 0.14.0+). Run: brew upgrade ollama"
  fi
fi

# ---------- 3. Run Ollama as a LaunchAgent (localhost only, bigger context) ----------
step "Configuring Ollama service (127.0.0.1 only, context ${CONTEXT_LENGTH})"
# Avoid two servers fighting over port 11434
brew services stop ollama >/dev/null 2>&1 || true
if pgrep -xq "Ollama"; then
  warn "The Ollama menu-bar app is running; quitting it so this service owns port 11434."
  osascript -e 'quit app "Ollama"' >/dev/null 2>&1 || true
  sleep 2
fi

mkdir -p "$(dirname "$PLIST_PATH")" "$LOG_DIR"
cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${PLIST_LABEL}</string>
  <key>ProgramArguments</key>
  <array><string>${OLLAMA_BIN}</string><string>serve</string></array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>OLLAMA_HOST</key><string>127.0.0.1:11434</string>
    <key>OLLAMA_CONTEXT_LENGTH</key><string>${CONTEXT_LENGTH}</string>
    <key>OLLAMA_KEEP_ALIVE</key><string>10m</string>
    <key>OLLAMA_MAX_LOADED_MODELS</key><string>1</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>${LOG_DIR}/ollama.log</string>
  <key>StandardErrorPath</key><string>${LOG_DIR}/ollama.err.log</string>
</dict>
</plist>
EOF
plutil -lint "$PLIST_PATH" >/dev/null || die "Generated plist is invalid."

launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"

printf '  waiting for server'
for _ in $(seq 1 30); do
  if curl -fsS "$OLLAMA_URL/api/version" >/dev/null 2>&1; then printf '\n'; break; fi
  printf '.'; sleep 1
done
curl -fsS "$OLLAMA_URL/api/version" >/dev/null 2>&1 || die "Ollama didn't start. Check $LOG_DIR/ollama.err.log"
ok "Ollama running at $OLLAMA_URL (starts automatically at login)"

# Security check: confirm nothing is listening on all interfaces
if lsof -nP -iTCP:11434 -sTCP:LISTEN 2>/dev/null | grep -Eq '\*:11434|0\.0\.0\.0:11434'; then
  warn "Something is listening on 0.0.0.0:11434 — Ollama has no auth. Investigate before continuing."
else
  ok "Bound to localhost only"
fi

# ---------- 4. Models ----------
step "Pulling $MAIN_MODEL (~15 GB, first run takes a while)"
ollama pull "$MAIN_MODEL"
ok "$MAIN_MODEL ready"

if (( WITH_QWEN )); then
  step "Pulling $CODE_MODEL (coding model, tight fit on 24 GB)"
  ollama pull "$CODE_MODEL"
  ok "$CODE_MODEL ready"
fi

# ---------- 5. Smoke test ----------
step "Speed test ($MAIN_MODEL)"
ollama run "$MAIN_MODEL" --verbose "In two sentences: what is a mixture-of-experts model?" 2>&1 \
  | grep -E 'eval rate|^[A-Za-z]' | tail -6 || warn "Smoke test failed — try: ollama run $MAIN_MODEL"
ollama stop "$MAIN_MODEL" >/dev/null 2>&1 || true

# ---------- 6. Claude Code alias ----------
step "Adding claude-local alias to ~/.zshrc"
remove_alias_block
cat >> "$ZSHRC" <<EOF
$MARK_BEGIN
# Claude Code against local Ollama. Regular \`claude\` is untouched.
alias claude-local='ANTHROPIC_AUTH_TOKEN=ollama ANTHROPIC_BASE_URL=$OLLAMA_URL ANTHROPIC_API_KEY="" claude --model $MAIN_MODEL'
EOF
if (( WITH_QWEN )); then
  echo "alias claude-local-code='ANTHROPIC_AUTH_TOKEN=ollama ANTHROPIC_BASE_URL=$OLLAMA_URL ANTHROPIC_API_KEY=\"\" claude --model $CODE_MODEL'" >> "$ZSHRC"
fi
cat >> "$ZSHRC" <<EOF
alias llm-chat='ollama run $MAIN_MODEL'
alias llm-gpu-boost='sudo sysctl iogpu.wired_limit_mb=20480'   # lets GPU use ~20 GB; resets on reboot
$MARK_END
EOF
ok "Aliases: claude-local$( (( WITH_QWEN )) && echo ', claude-local-code'), llm-chat, llm-gpu-boost"
command -v claude >/dev/null 2>&1 || warn "Claude Code not found on PATH — install it to use claude-local."

# ---------- 7. Optional Open WebUI ----------
if (( WITH_WEBUI )); then
  step "Starting Open WebUI (localhost:3000)"
  if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    warn "Docker isn't running (start OrbStack), then re-run with --webui."
  elif docker ps -a --format '{{.Names}}' | grep -qx open-webui; then
    docker start open-webui >/dev/null && ok "Open WebUI already exists — started it"
  else
    docker run -d -p 127.0.0.1:3000:8080 \
      --add-host=host.docker.internal:host-gateway \
      -e OLLAMA_BASE_URL=http://host.docker.internal:11434 \
      -v open-webui:/app/backend/data --name open-webui --restart unless-stopped \
      ghcr.io/open-webui/open-webui:main >/dev/null
    ok "Open WebUI running at http://localhost:3000 (create the admin account on first visit)"
  fi
fi

# ---------- done ----------
step "Done"
cat <<EOF
  Open a new terminal (or: source ~/.zshrc), then try:
    llm-chat                 chat in the terminal
    claude-local             Claude Code on $MAIN_MODEL
$( (( WITH_QWEN )) && echo "    claude-local-code        Claude Code on the Qwen coding model" )
$( (( WITH_WEBUI )) && echo "    http://localhost:3000    Open WebUI" )

  Tips:
    • Watch Activity Monitor → Memory Pressure. Yellow/red = lower --context or close apps.
    • Logs: $LOG_DIR
    • Undo: $0 --uninstall
EOF
