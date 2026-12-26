import Foundation

public struct TerminalProfile: Codable, Equatable, Identifiable, Sendable {
    public enum Palette: String, Codable, CaseIterable, Sendable {
        case graphite, ocean, paper
    }

    public let id: String
    public var name: String
    public var palette: Palette
    public var themeName: String?
    public var shellPath: String?
    public var font: FontChoice?
    public var optionAsMeta: Bool

    public init(id: String = UUID().uuidString, name: String, palette: Palette = .graphite,
                themeName: String? = nil, shellPath: String? = nil, font: FontChoice? = nil,
                optionAsMeta: Bool = true) {
        self.id = id
        self.name = name
        self.palette = palette
        self.themeName = themeName
        self.shellPath = shellPath
        self.font = font
        self.optionAsMeta = optionAsMeta
    }

    public static let standard = TerminalProfile(id: "graphite", name: "Graphite")
    public static let ocean = TerminalProfile(id: "ocean", name: "Ocean", palette: .ocean)

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        let scheme = try c.decodeIfPresent(String.self, forKey: .palette)
        palette = scheme.flatMap(Palette.init(rawValue:)) ?? .graphite
        themeName = try c.decodeIfPresent(String.self, forKey: .themeName)
        shellPath = try c.decodeIfPresent(String.self, forKey: .shellPath)
        font = try c.decodeIfPresent(FontChoice.self, forKey: .font)
        optionAsMeta = try c.decodeIfPresent(Bool.self, forKey: .optionAsMeta) ?? true
    }

    public func shell(loginShell: String) -> String {
        guard let shellPath, shellPath.hasPrefix("/"),
              FileManager.default.isExecutableFile(atPath: shellPath),
              (try? URL(fileURLWithPath: shellPath).resolvingSymlinksInPath()
                .resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { return loginShell }
        return shellPath
    }
}

public struct TerminalProfiles: Codable, Equatable, Sendable {
    public private(set) var items: [TerminalProfile] = [
        .standard,
        .ocean,
        TerminalProfile(id: "paper", name: "Paper", palette: .paper)
    ]
    public private(set) var defaultID = TerminalProfile.ocean.id

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if var stored = try? c.nestedUnkeyedContainer(forKey: .items) {
            items = []
            while !stored.isAtEnd {
                let entry = try stored.superDecoder()
                if let profile = try? TerminalProfile(from: entry) { save(profile) }
            }
            if items.isEmpty { items = [.standard] }
        }
        let preferred = try c.decodeIfPresent(String.self, forKey: .defaultID)
        defaultID = items.first { $0.id == preferred }?.id ?? items[0].id
    }

    public func resolve(_ id: String?) -> TerminalProfile {
        items.first { $0.id == (id ?? defaultID) } ?? items.first { $0.id == defaultID } ?? .standard
    }

    public mutating func makeDefault(_ id: String) {
        if items.contains(where: { $0.id == id }) { defaultID = id }
    }

    public func canSave(_ profile: TerminalProfile) -> Bool {
        let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !profile.id.isEmpty && !name.isEmpty && !items.contains {
            $0.id != profile.id && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    public mutating func save(_ profile: TerminalProfile) {
        guard canSave(profile) else { return }
        var profile = profile
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = items.firstIndex(where: { $0.id == profile.id }) {
            items[index] = profile
        } else {
            items.append(profile)
        }
    }

    fileprivate mutating func remove(_ id: String) {
        guard items.count > 1 else { return }
        items.removeAll { $0.id == id }
        if defaultID == id { defaultID = items[0].id }
    }
}

extension AppSettings {
    public func terminalProfile(for record: SessionRecord) -> TerminalProfile {
        guard record.isTerminal else { return .standard }
        return terminalProfiles.resolve(record.terminalProfileID ?? TerminalProfile.standard.id)
    }
}

extension AppState {
    public mutating func removeTerminalProfile(_ id: String) {
        settings.terminalProfiles.remove(id)
        let replacement = settings.terminalProfiles.defaultID
        for index in sessions.indices where sessions[index].isTerminal
            && (sessions[index].terminalProfileID ?? TerminalProfile.standard.id) == id {
            sessions[index].terminalProfileID = replacement
        }
        if lastSessionSettings?.isTerminal == true, lastSessionSettings?.terminalProfileID == id {
            lastSessionSettings?.terminalProfileID = replacement
        }
    }
}
