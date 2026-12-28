import Foundation
import Testing
@testable import ArtelCore

@Suite struct TerminalProfileTests {
    private func terminal(_ profile: String? = nil) -> SessionRecord {
        SessionRecord(name: "Terminal", projectID: UUID(), cwd: "/tmp", model: nil,
                      permissionMode: "", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                      kind: .terminal, terminalProfileID: profile)
    }

    @Test func newTerminalsStartWithOceanAndRespectSavedDefaults() throws {
        var profiles = TerminalProfiles()
        #expect(profiles.resolve(nil).palette == .ocean)
        profiles.makeDefault("graphite")
        let saved = try JSONEncoder.artel.encode(profiles)
        let restored = try JSONDecoder.artel.decode(TerminalProfiles.self, from: saved)
        #expect(restored.resolve(nil) == .standard)
    }

    @Test func legacySettingsKeepLoginShellAndGlobalFont() throws {
        let json = #"{"settings":{"fonts":{"terminal":{"size":17}}},"sessions":[{"id":"s","kind":"terminal","name":"Shell","cwd":"/tmp","projectID":"\#(UUID())"}]}"#
        let state = try JSONDecoder.artel.decode(AppState.self, from: Data(json.utf8))
        let profile = state.settings.terminalProfile(for: state.sessions[0])
        #expect(profile == .standard)
        #expect(profile.shell(loginShell: "/bin/zsh") == "/bin/zsh")
        #expect((profile.font ?? state.settings.fonts.terminal).size == 17)
        #expect(profile.optionAsMeta)
    }

    @Test func defaultAndLastTerminalAreIndependent() throws {
        var state = AppState()
        let custom = TerminalProfile(name: "Build", palette: .ocean, shellPath: "/bin/bash",
                                     font: FontChoice(family: "Menlo", size: 15), optionAsMeta: false)
        state.settings.terminalProfiles.save(custom)
        state.sessions = [terminal(custom.id)]
        state.lastSessionSettings = SessionLaunchSettings(state.sessions[0])
        state.settings.terminalProfiles.makeDefault("paper")
        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(state == decoded)
        let profiles = decoded.settings.terminalProfiles
        #expect(profiles.resolve(nil).palette == .paper)
        #expect(profiles.resolve(decoded.lastSessionSettings?.terminalProfileID) == custom)
        #expect(decoded.settings.terminalProfile(for: decoded.sessions[0]) == custom)
        #expect(custom.shell(loginShell: "/bin/zsh") == "/bin/bash")
    }

    @Test func changesFollowIdentityAndDoNotAffectAgents() {
        var settings = AppSettings()
        let record = terminal("graphite")
        var profile = settings.terminalProfile(for: record)
        profile.name = "Work"
        profile.palette = .paper
        profile.shellPath = "/bin/bash"
        settings.terminalProfiles.save(profile)
        #expect(settings.terminalProfile(for: record) == profile)
        var agent = record
        agent.kind = .agent
        #expect(settings.terminalProfile(for: agent) == .standard)
    }

    @Test func invalidNamesAndUnknownDefaultsAreIgnored() {
        var profiles = TerminalProfiles()
        let initial = profiles
        profiles.save(TerminalProfile(name: "  \n"))
        profiles.save(TerminalProfile(name: " Ocean "))
        profiles.save(TerminalProfile(name: "pApEr"))
        profiles.makeDefault("missing")
        #expect(profiles == initial)
        profiles.save(TerminalProfile(id: "work", name: "  Build  "))
        #expect(profiles.resolve("work").name == "Build")
    }

    @Test func deletionRetargetsExistingAndRepeatedPanesAndKeepsOneProfile() {
        var state = AppState()
        state.settings.terminalProfiles.makeDefault("ocean")
        let terminal = terminal("paper")
        state.sessions = [terminal]
        state.lastSessionSettings = .terminal(projectID: terminal.projectID, profileID: "paper")
        state.removeTerminalProfile("paper")
        #expect(state.sessions.first?.terminalProfileID == "ocean")
        #expect(state.lastSessionSettings?.terminalProfileID == "ocean")
        state.removeTerminalProfile("ocean")
        state.removeTerminalProfile("graphite")
        #expect(state.settings.terminalProfiles.items == [.standard])
        #expect(state.settings.terminalProfiles.defaultID == TerminalProfile.standard.id)
        #expect(state.sessions.first?.terminalProfileID == TerminalProfile.standard.id)
        #expect(state.lastSessionSettings?.terminalProfileID == TerminalProfile.standard.id)
    }

    @Test func invalidShellPathsFallBackToLoginShell() {
        for path in ["./bash", "zsh", "/bin", "/bin/bash -c echo", "/no/such/shell"] {
            let profile = TerminalProfile(name: "Work", shellPath: path)
            #expect(profile.shell(loginShell: "/bin/zsh") == "/bin/zsh")
        }
    }

    @Test func incompleteProfilesKeepUsablePresets() throws {
        let json = #"{"items":[{"name":"Incomplete"},{"id":"work","name":"Work","palette":"unknown"}],"defaultID":"missing"}"#
        let profiles = try JSONDecoder.artel.decode(TerminalProfiles.self, from: Data(json.utf8))
        #expect(profiles.items == [TerminalProfile(id: "work", name: "Work")])
        #expect(profiles.resolve("missing").id == "work")
        #expect(profiles.defaultID == "work")
        let empty = try JSONDecoder.artel.decode(TerminalProfiles.self, from: Data(#"{"items":[]}"#.utf8))
        #expect(empty.items == [.standard])
    }

    @Test func themeNameAndGhosttySettingsRoundTripAndDefaultSafely() throws {
        let legacyJSON = #"{"settings":{}}"#
        let legacyState = try JSONDecoder.artel.decode(AppState.self, from: Data(legacyJSON.utf8))
        #expect(!legacyState.settings.ghosttyUseUserConfig)
        #expect(legacyState.settings.agentThemeName == nil)
        #expect(legacyState.settings.terminalProfiles.resolve(nil).themeName == nil)

        var state = AppState()
        let themed = TerminalProfile(id: "tokyo", name: "Tokyo", palette: .graphite, themeName: "TokyoNight")
        state.settings.terminalProfiles.save(themed)
        state.settings.ghosttyUseUserConfig = true
        state.settings.agentThemeName = "Catppuccin Mocha"

        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(decoded.settings.ghosttyUseUserConfig)
        #expect(decoded.settings.agentThemeName == "Catppuccin Mocha")
        #expect(decoded.settings.terminalProfiles.resolve("tokyo").themeName == "TokyoNight")
        #expect(decoded.settings.terminalProfiles.resolve("tokyo") == themed)
    }

    @Test func devXSettingsRoundTripAndDefaultSafely() throws {
        let legacyState = try JSONDecoder.artel.decode(AppState.self, from: Data(#"{"settings":{}}"#.utf8))
        #expect(!legacyState.settings.terminalCopyOnSelect)
        #expect(legacyState.settings.terminalDimInactivePanes)
        #expect(legacyState.settings.terminalVisualBell)

        var state = AppState()
        state.settings.terminalCopyOnSelect = true
        state.settings.terminalDimInactivePanes = false
        state.settings.terminalVisualBell = false

        let decoded = try JSONDecoder.artel.decode(AppState.self, from: JSONEncoder.artel.encode(state))
        #expect(decoded.settings.terminalCopyOnSelect)
        #expect(!decoded.settings.terminalDimInactivePanes)
        #expect(!decoded.settings.terminalVisualBell)
    }

    @Test func tmuxConfigEnablesClipboardAndTruecolorEnv() {
        #expect(Tmux.config.contains(":clipboard"))
        #expect(Tmux.config.contains(#"update-environment "COLORTERM""#))
        #expect(Tmux.config.contains(#"update-environment "TERM_PROGRAM""#))
    }

    @Test func ghosttyCapabilitiesAreScopedToTheAttachingClient() {
        let login = ["TERM": "dumb", "TERMINFO": "/custom", "PATH": "/bin"]
        let tmux = Tmux(executable: "tmux", environment: login)
        let directory = URL(fileURLWithPath: "/Adel.app/Contents/Resources/terminfo")
        let client = tmux.attachEnvironment(ghosttyTerminfo: directory)
        #expect(client["TERM"] == "xterm-ghostty")
        #expect(client["TERMINFO"] == directory.path)
        #expect(client["COLORTERM"] == "truecolor")
        #expect(client["PATH"] == login["PATH"])
        #expect(tmux.attachArgs("preview").suffix(5) == ["-T", "RGB,extkeys,clipboard,hyperlinks", "attach-session", "-t", "=preview"])
        #expect(tmux.environment == login)

        let fallback = tmux.attachEnvironment(ghosttyTerminfo: nil)
        #expect(fallback["TERM"] == "xterm-256color")
        #expect(fallback["TERMINFO"] == login["TERMINFO"])
    }

    @Test(.enabled(if: LegacyAideTests.tmuxBinary != nil))
    func currentDirectoriesFollowEachActiveShell() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/adel-cwd-\(UUID().uuidString.prefix(8))")
        let child = root.appendingPathComponent("two words: папка")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tmux = Tmux(executable: try #require(LegacyAideTests.tmuxBinary),
                        configFile: URL(fileURLWithPath: "/dev/null"),
                        environment: ["TMUX_TMPDIR": root.path, "HOME": root.path, "PATH": "/usr/bin:/bin"])
        try tmux.newSession(name: "first", cwd: root.path, env: [:], command: ["/bin/sh", "-i"])
        defer { tmux.kill("first") }
        try tmux.newSession(name: "other", cwd: root.path, env: [:], command: ["/bin/sh", "-i"])
        defer { tmux.kill("other") }

        func expectDirectories(first: String) async throws {
            let expected = ["first": first, "other": root.path]
            for _ in 0..<50 {
                if tmux.currentDirectories() == expected { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(tmux.currentDirectories() == expected)
        }

        try await expectDirectories(first: root.path)
        try tmux.sendLine("cd 'two words: '*", to: "first")
        try await expectDirectories(first: child.path)
        try tmux.sendLine("cd ..", to: "first")
        try await expectDirectories(first: root.path)
    }

    @Test(.enabled(if: LegacyAideTests.tmuxBinary != nil))
    func imagePassthroughOnFreshAndSurvivingServers() async throws {
        let dir = URL(fileURLWithPath: "/tmp/artel-img-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tmux = Tmux(executable: try #require(LegacyAideTests.tmuxBinary),
                        configFile: dir.appendingPathComponent("tmux.conf"),
                        environment: ["TMUX_TMPDIR": dir.path, "HOME": dir.path, "PATH": "/usr/bin:/bin"])
        try Tmux.writeConfig(to: tmux.configFile)
        let prompt = #"Inspect "light.png" and '$HOME' $(echo literal)"#
        let command = ["/bin/sh", "-c", #"printf '%s' "$1" > prompt; exec /bin/sleep 20"#, "test", prompt]
        try tmux.newSession(name: "preview", cwd: dir.path, env: [:], command: command, waitForClient: true)
        defer { _ = try? tmux.tmux(["kill-server"]) }

        func passthrough() throws -> String {
            try tmux.tmux(["display-message", "-p", "-t", "=preview:", "#{allow-passthrough}"]).stdout
        }
        #expect(try passthrough() == "all\n")
        #expect(try tmux.tmux(["set", "-g", "allow-passthrough", "on"]).ok)
        #expect(try passthrough() == "on\n")
        try Tmux.writeConfig(to: tmux.configFile, updating: tmux)
        #expect(try passthrough() == "all\n")

        let output = dir.appendingPathComponent("prompt")
        for _ in 0..<100 {
            if (try? String(contentsOf: output, encoding: .utf8)) == prompt { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try String(contentsOf: output, encoding: .utf8) == prompt)
    }

    @Test func terminalClickFindsOnlyThePathUnderThePointer() {
        let viewport = "\nSee README.md and \"Long File Name.txt\"\nFolder/main.swift:8:2, other.md"
        #expect(TerminalLinkResolver.path(in: viewport, row: 0, column: 8) == nil)
        #expect(TerminalLinkResolver.path(in: viewport, row: 1, column: 4) == "README.md")
        #expect(TerminalLinkResolver.path(in: viewport, row: 1, column: 14) == nil)
        #expect(TerminalLinkResolver.path(in: viewport, row: 1, column: 24) == "Long File Name.txt")
        #expect(TerminalLinkResolver.path(in: viewport, row: 2, column: 19) == "Folder/main.swift:8:2")
        #expect(TerminalLinkResolver.path(in: viewport, row: 2, column: 25) == "other.md")
        #expect(TerminalLinkResolver.path(in: viewport, row: 2, column: 40) == nil)
        #expect(TerminalLinkResolver.path(in: viewport, row: 3, column: 0) == nil)
    }

    @Test func terminalLinkResolverHandlesFilesLinesAndRejectsWebURLs() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("artel-link-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let rootFile = root.appendingPathComponent("README.md")
        let subFile = sub.appendingPathComponent("main.swift")
        try "hi".write(to: rootFile, atomically: true, encoding: .utf8)
        try "hi".write(to: subFile, atomically: true, encoding: .utf8)

        #expect(TerminalLinkResolver.resolve("https://example.com/a.swift", cwd: sub.path) == nil)
        #expect(TerminalLinkResolver.resolve("http://example.com", cwd: sub.path) == nil)
        #expect(TerminalLinkResolver.resolve("mailto:a@b.com", cwd: sub.path) == nil)
        #expect(TerminalLinkResolver.resolve("missing.swift", cwd: sub.path, projectRoot: root.path) == nil)

        let abs = TerminalLinkResolver.resolve(subFile.path, cwd: "/tmp")
        #expect(abs?.url == subFile.standardizedFileURL)
        #expect(abs?.line == nil)
        #expect(abs?.isDirectory == false)

        let withLine = TerminalLinkResolver.resolve("main.swift:42", cwd: sub.path)
        #expect(withLine?.url == subFile.standardizedFileURL)
        #expect(withLine?.line == 42)

        let withLineCol = TerminalLinkResolver.resolve("main.swift:12:7,", cwd: sub.path)
        #expect(withLineCol?.url == subFile.standardizedFileURL)
        #expect(withLineCol?.line == 12)

        let fromRoot = TerminalLinkResolver.resolve("README.md", cwd: sub.path, projectRoot: root.path)
        #expect(fromRoot?.url == rootFile.standardizedFileURL)

        let fileURL = TerminalLinkResolver.resolve(rootFile.absoluteString, cwd: "/tmp")
        #expect(fileURL?.url == rootFile.standardizedFileURL)

        let fragment = TerminalLinkResolver.resolve(rootFile.absoluteString + "#L17", cwd: "/tmp") {
            Issue.record("An absolute path should skip the pane lookup")
            return nil
        }
        #expect(fragment == ResolvedTerminalFile(url: rootFile.standardizedFileURL, line: 17))

        let changedDirectory = TerminalLinkResolver.resolve("main.swift:7:2:", cwd: root.path) { sub.path }
        #expect(changedDirectory == ResolvedTerminalFile(url: subFile.standardizedFileURL, line: 7))
        let duplicate = sub.appendingPathComponent("README.md")
        try "local".write(to: duplicate, atomically: true, encoding: .utf8)
        #expect(TerminalLinkResolver.resolve("README.md", cwd: root.path, currentDirectory: { sub.path })?.url == duplicate.standardizedFileURL)

        let dir = TerminalLinkResolver.resolve("sub", cwd: root.path)
        #expect(dir?.url == sub.standardizedFileURL)
        #expect(dir?.isDirectory == true)
    }

    @Test func clipboardStagingWritesImageSweepsStaleFilesAndEscapesPaths() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("artel-clip-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let oldFile = dir.appendingPathComponent("image-old.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: oldFile)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: oldFile.path)

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let staged = try TerminalClipboardStaging.stage(
            data: pngBytes,
            fileExtension: ".PNG!",
            in: dir,
            staleAge: 1800,
            now: now
        )
        #expect(staged.pathExtension == "png")
        #expect(try Data(contentsOf: staged) == pngBytes)
        #expect(!fm.fileExists(atPath: oldFile.path))
        #expect(TerminalClipboardStaging.escapeShellPath("/tmp/my screen (1).png") == #"/tmp/my\ screen\ \(1\).png"#)
    }
}
