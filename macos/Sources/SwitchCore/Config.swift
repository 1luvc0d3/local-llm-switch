import Foundation

/// A model the app recommends and offers to download.
public struct RecommendedModel: Identifiable, Equatable, Sendable {
    public let tag: String
    public let name: String
    public let role: String
    public let gigabytes: Int
    public let isMain: Bool
    public var id: String { tag }
}

/// Every setting in one place. These match scripts/setup-local-llm.sh so the app and
/// the script manage the same service.
public enum Config {
    public static let serviceLabel = "com.local.ollama"
    public static let ollamaHost = "127.0.0.1"
    public static let ollamaPort = 11434
    public static var hostPort: String { "\(ollamaHost):\(ollamaPort)" }
    public static var apiBase: URL { URL(string: "http://\(hostPort)")! }

    public static let contextLength = 16384
    public static let keepAlive = "10m"
    public static let maxLoadedModels = 1
    public static let minimumOllamaVersion = [0, 14, 0]

    public static let webUIPort = 3000
    public static let webUIImage = "ghcr.io/open-webui/open-webui:main"
    public static let webUIContainer = "open-webui"
    public static var webUIURL: URL { URL(string: "http://localhost:\(webUIPort)")! }

    public static let homebrewInstaller = "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"

    public static let models: [RecommendedModel] = [
        RecommendedModel(tag: "gemma4:26b", name: "Gemma 4 26B", role: "Daily model: writing, summaries, chat", gigabytes: 15, isMain: true),
        RecommendedModel(tag: "batiai/qwen3.6-35b:iq3", name: "Qwen 3.6 35B-A3B, 3-bit", role: "Coding model; tight fit, run alone", gigabytes: 15, isMain: false),
    ]
    public static var mainModel: RecommendedModel { models.first { $0.isMain }! }

    /// Apps launched from Finder get a minimal PATH, so every script starts with this.
    public static var shellPrelude: String {
        #"export PATH=/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:/usr/bin:/bin:/usr/sbin:/sbin; U=$(id -u); L=\#(serviceLabel); P="$HOME/Library/LaunchAgents/$L.plist"; API=http://\#(hostPort); "#
    }

    /// The LaunchAgent, identical in shape to the one setup-local-llm.sh writes.
    public static func launchAgentPlist(ollamaPath: String, logDirectory: String) -> String {
        let x = { (s: String) in s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>\(serviceLabel)</string>
          <key>ProgramArguments</key>
          <array><string>\(x(ollamaPath))</string><string>serve</string></array>
          <key>EnvironmentVariables</key>
          <dict>
            <key>OLLAMA_HOST</key><string>\(hostPort)</string>
            <key>OLLAMA_CONTEXT_LENGTH</key><string>\(contextLength)</string>
            <key>OLLAMA_KEEP_ALIVE</key><string>\(keepAlive)</string>
            <key>OLLAMA_MAX_LOADED_MODELS</key><string>\(maxLoadedModels)</string>
          </dict>
          <key>RunAtLoad</key><true/>
          <key>KeepAlive</key><true/>
          <key>StandardOutPath</key><string>\(x(logDirectory))/ollama.log</string>
          <key>StandardErrorPath</key><string>\(x(logDirectory))/ollama.err.log</string>
        </dict>
        </plist>

        """
    }
}

/// Fixed shell scripts. None of them take user input; model names go to Ollama's HTTP API instead.
public enum Scripts {
    public static let status = #"""
    launchctl print gui/$U/$L >/dev/null 2>&1 && echo LOADED=1 || echo LOADED=0
    launchctl print-disabled gui/$U 2>/dev/null | grep -F "\"$L\"" | grep -Eq "=> (true|disabled)" && echo LOGIN=0 || echo LOGIN=1
    [ -f "$P" ] && echo PLIST=1 || echo PLIST=0
    echo "BREW=$(command -v brew)"
    echo "OLLAMA=$(command -v ollama)"
    command -v ollama >/dev/null && echo "CLIVER=$(ollama -v 2>&1 | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | tail -1)"
    echo "MEM=$(memory_pressure -Q 2>/dev/null | grep -Eo '[0-9]+%' | tail -1)"
    echo "DISK=$(df -k "$HOME" | awk 'NR==2{print $4}')"
    { [ -d /Applications/OrbStack.app ] || [ -d "$HOME/Applications/OrbStack.app" ] || command -v orb >/dev/null; } && echo ORBAPP=1 || echo ORBAPP=0
    if pgrep -xq OrbStack; then
      echo ORB=1
      O=$(docker inspect -f '{{.State.Running}}' open-webui 2>&1)
      case "$O" in true|false) echo "WEBUI=$O";; *"No such"*) echo WEBUI=missing;; *) echo WEBUI=unknown;; esac
    else echo ORB=0; echo WEBUI=vmoff; fi
    """#

    public static let waitForOllama = #"for i in $(seq 1 30); do curl -s --max-time 1 $API/api/version >/dev/null && exit 0; sleep 0.5; done; exit 1"#

    public static func startService(keepLoginDisabled: Bool) -> String {
        "launchctl enable gui/$U/$L; launchctl bootstrap gui/$U \"$P\" 2>/dev/null; "
            + (keepLoginDisabled ? "launchctl disable gui/$U/$L; " : "")
            + waitForOllama
    }

    public static let stopService = "launchctl bootout gui/$U/$L 2>/dev/null; true"
    public static func setLogin(_ on: Bool) -> String { "launchctl \(on ? "enable" : "disable") gui/$U/$L" }
    public static let lintPlist = #"plutil -lint "$P""#

    /// Same as setup-local-llm.sh: keep a second Ollama from holding the port.
    public static let stopOtherOllama = #"brew services stop ollama >/dev/null 2>&1; if pgrep -xq Ollama; then osascript -e 'quit app "Ollama"' >/dev/null 2>&1; sleep 2; fi; true"#

    public static let waitForDocker = #"open -ga OrbStack; for i in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 1; done; docker info >/dev/null 2>&1 || { echo "OrbStack's Docker engine didn't come up in 60 s. Open OrbStack once to finish its first-run setup."; exit 1; }"#

    public static var createWebUI: String {
        """
        \(waitForDocker)
        if docker ps -a --format '{{.Names}}' | grep -qx \(Config.webUIContainer); then echo "\(Config.webUIContainer) already exists; starting it."; docker start \(Config.webUIContainer); exit $?; fi
        docker run -d -p 127.0.0.1:\(Config.webUIPort):8080 --add-host=host.docker.internal:host-gateway -e OLLAMA_BASE_URL=http://host.docker.internal:\(Config.ollamaPort) -v open-webui:/app/backend/data --name \(Config.webUIContainer) --restart unless-stopped \(Config.webUIImage)
        """
    }
    public static var startWebUI: String { "\(waitForDocker); docker start \(Config.webUIContainer)" }
    public static var stopWebUI: String { "docker stop \(Config.webUIContainer) >/dev/null 2>&1; true" }
    public static var otherContainers: String { "docker ps --format '{{.Names}}' 2>/dev/null | grep -vx \(Config.webUIContainer); true" }
    public static let stopOrbStack = #"orb stop >/dev/null 2>&1 || osascript -e 'quit app "OrbStack"' >/dev/null 2>&1; true"#

    public static let installOllama = "brew install ollama"
    public static let upgradeOllama = "brew upgrade ollama"
    public static let installOrbStack = "brew install --cask orbstack && open -ga OrbStack"
    public static var installHomebrew: String { #"/bin/bash -c "$(curl -fsSL \#(Config.homebrewInstaller))""# }
}
