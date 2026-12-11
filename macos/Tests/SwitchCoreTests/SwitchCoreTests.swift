import Testing
@testable import SwitchCore

struct SwitchCoreTests {
    let allInstalled = """
    LOADED=1
    LOGIN=1
    PLIST=1
    BREW=/opt/homebrew/bin/brew
    OLLAMA=/opt/homebrew/bin/ollama
    CLIVER=0.40.21
    MEM=75%
    DISK=230483124
    ORBAPP=1
    ORB=0
    WEBUI=vmoff
    """

    @Test func testParseStatus() {
        let s = SystemStatus.parse(allInstalled, totalMemory: 25_769_803_776)
        #expect(s.serviceLoaded)
        #expect(s.plistExists)
        #expect(s.ollamaPath == "/opt/homebrew/bin/ollama")
        #expect(s.memoryFreePercent == 75)
        #expect(s.freeDisk == 230_483_124 * 1024)
        #expect(s.webUI == .vmOff)
        #expect(s.orbStackInstalled)
    }

    @Test func testVersions() {
        #expect(versionAtLeast("0.40.21"))
        #expect(versionAtLeast("ollama version is 0.14.0"))
        #expect(!versionAtLeast("0.13.9"))
        #expect(versionAtLeast("1.0.0"))
        #expect(versionAtLeast(""))
    }

    @Test func testNothingInstalled() {
        let steps = setupSteps(SystemStatus.parse("", totalMemory: 0), .down)
        #expect(steps.map(\.state) == [.missing, .missing, .missing, .unknown, .missing, .unknown])
        #expect(steps[0].action == .installHomebrew)
        #expect(steps[1].blockedBy == "Needs Homebrew")
        #expect(steps[2].blockedBy == "Needs Ollama")
        #expect(steps[3].blockedBy == "Needs the service")
        #expect(steps[5].blockedBy == "Needs OrbStack")
    }

    @Test func testAllInstalledButOff() {
        let steps = setupSteps(SystemStatus.parse(allInstalled, totalMemory: 1), .down)
        #expect(steps.map(\.state) == [.ok, .ok, .ok, .unknown, .ok, .unknown])
        #expect(steps[3].action == .turnOn)
        #expect(steps[5].action == .startOrbStack)
    }

    @Test func testModelMissingWhenUp() {
        let o = OllamaSnapshot(up: true, version: "0.40.21", running: [], installed: [InstalledModel(name: "other:latest", size: 1)])
        let steps = setupSteps(SystemStatus.parse(allInstalled, totalMemory: 1), o)
        #expect(steps[3].state == .missing)
        #expect(steps[3].action == .pull(Config.mainModel.tag))
    }

    @Test func testOutdatedOllama() {
        let o = OllamaSnapshot(up: true, version: "0.13.2", running: [], installed: [])
        let steps = setupSteps(SystemStatus.parse(allInstalled, totalMemory: 1), o)
        #expect(steps[1].state == .outdated)
        #expect(steps[1].action == .upgradeOllama)
    }

    @Test func testPullProgress() {
        var p = PullProgress()
        #expect(p.apply(#"{"status":"pulling manifest"}"#) == "pulling manifest")
        #expect(p.apply(#"{"status":"pulling a","digest":"sha256:a","total":100,"completed":50}"#) == nil)
        #expect(p.apply(#"{"status":"pulling b","digest":"sha256:b","total":100}"#) == nil)
        #expect(p.fraction == 0.25)
        #expect(p.apply(#"{"status":"verifying sha256 digest"}"#) == "verifying sha256 digest")
        _ = p.apply(#"{"status":"success"}"#)
        #expect(p.succeeded)
        #expect(p.apply(#"{"error":"pull model manifest: file does not exist"}"#) == "Error: pull model manifest: file does not exist")
        #expect(p.error != nil)
        #expect(p.apply("not json") == nil)
    }

    @Test func testCleanLineAndNames() {
        #expect(cleanTerminalLine("\u{1B}[1;34m==>\u{1B}[0m Pouring") == "==> Pouring")
        #expect(cleanTerminalLine("10%\r50%\r100%") == "100%")
        #expect(isValidModelName("gemma4:e4b"))
        #expect(isValidModelName("batiai/qwen3.6-35b:iq3"))
        #expect(!isValidModelName("x; rm -rf ~"))
        #expect(!isValidModelName(""))
    }

    @Test func testPlistHasLocalhostOnly() {
        let p = Config.launchAgentPlist(ollamaPath: "/opt/homebrew/bin/ollama", logDirectory: "/Users/a&b/Library/Logs/ollama")
        #expect(p.contains("<string>127.0.0.1:11434</string>"))
        #expect(p.contains("/Users/a&amp;b/Library/Logs/ollama/ollama.log"))
        #expect(!p.contains("0.0.0.0"))
    }
}
