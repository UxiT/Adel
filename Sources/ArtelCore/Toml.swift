import Foundation

public enum TomlValue: Equatable, Hashable, Sendable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case array([TomlValue])
    case table([String: TomlValue])

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var intValue: Int? {
        if case .int(let i) = self { return i }
        return nil
    }

    public var arrayValue: [TomlValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var stringArrayValue: [String]? {
        guard case .array(let items) = self else { return nil }
        var out: [String] = []
        out.reserveCapacity(items.count)
        for item in items {
            guard case .string(let s) = item else { return nil }
            out.append(s)
        }
        return out
    }

    public var tableValue: [String: TomlValue]? {
        if case .table(let t) = self { return t }
        return nil
    }
}

public struct TomlError: LocalizedError, Equatable, Sendable {
    public let line: Int
    public let message: String

    public init(line: Int, message: String) {
        self.line = line
        self.message = message
    }

    public var errorDescription: String? {
        "Line \(line): \(message)"
    }
}

public enum Toml {
    public static func parse(_ text: String) throws -> [String: TomlValue] {
        var parser = Parser(text)
        return try parser.parseDocument()
    }

    public static func formatKey(_ key: String) -> String {
        let isBare = !key.isEmpty && key.unicodeScalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_" || scalar == "-"
        }
        return isBare ? key : quoteString(key)
    }

    public static func quoteString(_ value: String) -> String {
        var out = "\""
        for ch in value {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default: out.append(ch)
            }
        }
        out += "\""
        return out
    }

    public static func multilineString(_ value: String) -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n")
        if !normalized.contains("\n") {
            return quoteString(normalized)
        }
        if !normalized.contains("'''") {
            let suffix = normalized.hasSuffix("\n") ? "" : "\n"
            return "'''\n" + normalized + suffix + "'''"
        }
        var escaped = ""
        var quoteRun = 0
        for ch in normalized {
            if ch == "\"" {
                quoteRun += 1
                if quoteRun == 3 {
                    escaped += "\\\""
                    quoteRun = 0
                } else {
                    escaped.append(ch)
                }
            } else {
                quoteRun = 0
                if ch == "\\" {
                    escaped += "\\\\"
                } else {
                    escaped.append(ch)
                }
            }
        }
        let suffix = escaped.hasSuffix("\n") ? "" : "\n"
        return "\"\"\"\n" + escaped + suffix + "\"\"\""
    }

    public static func stringArray(_ items: [String]) -> String {
        "[" + items.map(quoteString).joined(separator: ", ") + "]"
    }

    private struct Parser {
        private let chars: [Character]
        private var index = 0
        private var line = 1

        init(_ text: String) {
            let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            self.chars = Array(normalized)
        }

        private var isAtEnd: Bool { index >= chars.count }
        private var current: Character { chars[index] }

        private func peek(_ offset: Int = 1) -> Character? {
            let target = index + offset
            return target >= 0 && target < chars.count ? chars[target] : nil
        }

        @discardableResult
        private mutating func advance() -> Character {
            let ch = chars[index]
            index += 1
            if ch == "\n" { line += 1 }
            return ch
        }

        private mutating func skipHorizontalWhitespace() {
            while !isAtEnd && (current == " " || current == "\t") { advance() }
        }

        private mutating func skipWhitespaceAndComments() {
            while !isAtEnd {
                let ch = current
                if ch == " " || ch == "\t" || ch == "\n" {
                    advance()
                } else if ch == "#" {
                    while !isAtEnd && current != "\n" { advance() }
                } else {
                    break
                }
            }
        }

        private mutating func expectLineEnd() throws {
            skipHorizontalWhitespace()
            if isAtEnd { return }
            if current == "#" {
                while !isAtEnd && current != "\n" { advance() }
                if !isAtEnd { advance() }
                return
            }
            if current == "\n" {
                advance()
                return
            }
            throw TomlError(line: line, message: "Unexpected character '\(current)' at end of line")
        }

        mutating func parseDocument() throws -> [String: TomlValue] {
            var root: [String: TomlValue] = [:]
            var currentPath: [String] = []

            while true {
                skipWhitespaceAndComments()
                if isAtEnd { break }

                if current == "[" {
                    currentPath = try parseTableHeader()
                    try ensureTable(at: currentPath, in: &root, headerLine: line)
                    try expectLineEnd()
                    continue
                }

                let keyStartLine = line
                let keyPath = try parseKeyPath()
                skipHorizontalWhitespace()
                guard !isAtEnd, current == "=" else {
                    throw TomlError(line: keyStartLine, message: "Expected '=' after key '\(keyPath.joined(separator: "."))'")
                }
                advance()
                skipHorizontalWhitespace()
                let value = try parseValue()
                try insert(value, at: currentPath + keyPath, in: &root, valueLine: keyStartLine)
                try expectLineEnd()
            }

            return root
        }

        private mutating func parseTableHeader() throws -> [String] {
            let headerLine = line
            advance()
            if !isAtEnd && current == "[" {
                throw TomlError(line: headerLine, message: "Array of tables ('[[...]]') is not supported here")
            }
            skipHorizontalWhitespace()
            let path = try parseKeyPath()
            skipHorizontalWhitespace()
            guard !isAtEnd, current == "]" else {
                throw TomlError(line: headerLine, message: "Expected ']' to close table header")
            }
            advance()
            return path
        }

        private mutating func parseKeyPath() throws -> [String] {
            var parts: [String] = []
            while true {
                skipHorizontalWhitespace()
                parts.append(try parseSingleKey())
                skipHorizontalWhitespace()
                if !isAtEnd && current == "." {
                    advance()
                    continue
                }
                break
            }
            return parts
        }

        private mutating func parseSingleKey() throws -> String {
            guard !isAtEnd else {
                throw TomlError(line: line, message: "Expected key name")
            }
            if current == "\"" {
                if peek() == "\"" && peek(2) == "\"" {
                    throw TomlError(line: line, message: "Multiline strings cannot be used as keys")
                }
                return try parseBasicString()
            }
            if current == "'" {
                if peek() == "'" && peek(2) == "'" {
                    throw TomlError(line: line, message: "Multiline strings cannot be used as keys")
                }
                return try parseLiteralString()
            }
            var key = ""
            while !isAtEnd {
                let ch = current
                if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                    key.append(advance())
                } else {
                    break
                }
            }
            guard !key.isEmpty else {
                throw TomlError(line: line, message: "Invalid key starting with '\(current)'")
            }
            return key
        }

        private mutating func parseValue() throws -> TomlValue {
            guard !isAtEnd else {
                throw TomlError(line: line, message: "Expected value")
            }
            switch current {
            case "\"":
                if peek() == "\"" && peek(2) == "\"" {
                    return .string(try parseMultilineBasicString())
                }
                return .string(try parseBasicString())
            case "'":
                if peek() == "'" && peek(2) == "'" {
                    return .string(try parseMultilineLiteralString())
                }
                return .string(try parseLiteralString())
            case "[":
                return .array(try parseArray())
            default:
                return try parseScalar()
            }
        }

        private mutating func parseBasicString() throws -> String {
            let startLine = line
            advance()
            var out = ""
            while !isAtEnd {
                let ch = advance()
                if ch == "\"" { return out }
                if ch == "\n" {
                    throw TomlError(line: startLine, message: "Unterminated string literal")
                }
                if ch == "\\" {
                    out.append(try parseEscape(startLine: line))
                } else {
                    out.append(ch)
                }
            }
            throw TomlError(line: startLine, message: "Unterminated string literal")
        }

        private mutating func parseMultilineBasicString() throws -> String {
            let startLine = line
            advance(); advance(); advance()
            if !isAtEnd && current == "\n" { advance() }
            var out = ""
            while !isAtEnd {
                if current == "\"" && peek() == "\"" && peek(2) == "\"" {
                    advance(); advance(); advance()
                    return out
                }
                let ch = advance()
                if ch == "\\" {
                    if !isAtEnd && (current == "\n" || current == " " || current == "\t") {
                        var sawNewline = false
                        while !isAtEnd && (current == " " || current == "\t" || current == "\n") {
                            if current == "\n" { sawNewline = true }
                            advance()
                        }
                        if !sawNewline {
                            throw TomlError(line: line, message: "Invalid backslash escape")
                        }
                        continue
                    }
                    out.append(try parseEscape(startLine: line))
                } else {
                    out.append(ch)
                }
            }
            throw TomlError(line: startLine, message: "Unterminated multiline string")
        }

        private mutating func parseEscape(startLine: Int) throws -> Character {
            guard !isAtEnd else {
                throw TomlError(line: startLine, message: "Unterminated escape sequence")
            }
            let esc = advance()
            switch esc {
            case "b": return "\u{08}"
            case "t": return "\t"
            case "n": return "\n"
            case "f": return "\u{0C}"
            case "r": return "\r"
            case "\"": return "\""
            case "\\": return "\\"
            case "u": return try parseUnicodeEscape(digits: 4, startLine: startLine)
            case "U": return try parseUnicodeEscape(digits: 8, startLine: startLine)
            default:
                throw TomlError(line: startLine, message: "Invalid escape sequence '\\\(esc)'")
            }
        }

        private mutating func parseUnicodeEscape(digits: Int, startLine: Int) throws -> Character {
            var hex = ""
            for _ in 0..<digits {
                guard !isAtEnd else {
                    throw TomlError(line: startLine, message: "Incomplete unicode escape")
                }
                hex.append(advance())
            }
            guard let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) else {
                throw TomlError(line: startLine, message: "Invalid unicode scalar '\\u\(hex)'")
            }
            return Character(scalar)
        }

        private mutating func parseLiteralString() throws -> String {
            let startLine = line
            advance()
            var out = ""
            while !isAtEnd {
                let ch = advance()
                if ch == "'" { return out }
                if ch == "\n" {
                    throw TomlError(line: startLine, message: "Unterminated literal string")
                }
                out.append(ch)
            }
            throw TomlError(line: startLine, message: "Unterminated literal string")
        }

        private mutating func parseMultilineLiteralString() throws -> String {
            let startLine = line
            advance(); advance(); advance()
            if !isAtEnd && current == "\n" { advance() }
            var out = ""
            while !isAtEnd {
                if current == "'" && peek() == "'" && peek(2) == "'" {
                    advance(); advance(); advance()
                    return out
                }
                out.append(advance())
            }
            throw TomlError(line: startLine, message: "Unterminated multiline literal string")
        }

        private mutating func parseArray() throws -> [TomlValue] {
            let startLine = line
            advance()
            var items: [TomlValue] = []
            while true {
                skipWhitespaceAndComments()
                if isAtEnd {
                    throw TomlError(line: startLine, message: "Unterminated array")
                }
                if current == "]" {
                    advance()
                    return items
                }
                items.append(try parseValue())
                skipWhitespaceAndComments()
                if isAtEnd {
                    throw TomlError(line: startLine, message: "Unterminated array")
                }
                if current == "," {
                    advance()
                    continue
                }
                if current == "]" {
                    advance()
                    return items
                }
                throw TomlError(line: line, message: "Expected ',' or ']' in array, found '\(current)'")
            }
        }

        private mutating func parseScalar() throws -> TomlValue {
            let startLine = line
            var raw = ""
            while !isAtEnd {
                let ch = current
                if ch == " " || ch == "\t" || ch == "\n" || ch == "#" || ch == "," || ch == "]" {
                    break
                }
                raw.append(advance())
            }
            if raw == "true" { return .bool(true) }
            if raw == "false" { return .bool(false) }
            let cleaned = raw.replacingOccurrences(of: "_", with: "")
            if !cleaned.isEmpty, let intVal = Int(cleaned), raw.first != "_", raw.last != "_" {
                return .int(intVal)
            }
            throw TomlError(line: startLine, message: "Invalid value '\(raw)'")
        }

        private func ensureTable(at path: [String], in root: inout [String: TomlValue], headerLine: Int) throws {
            guard !path.isEmpty else { return }
            let key = path[0]
            if path.count == 1 {
                if let existing = root[key] {
                    guard case .table = existing else {
                        throw TomlError(line: headerLine, message: "Key '\(key)' is already defined as a non-table value")
                    }
                } else {
                    root[key] = .table([:])
                }
                return
            }
            var child: [String: TomlValue]
            if let existing = root[key] {
                guard case .table(let table) = existing else {
                    throw TomlError(line: headerLine, message: "Key '\(key)' is already defined as a non-table value")
                }
                child = table
            } else {
                child = [:]
            }
            try ensureTable(at: Array(path.dropFirst()), in: &child, headerLine: headerLine)
            root[key] = .table(child)
        }

        private func insert(_ value: TomlValue, at path: [String], in root: inout [String: TomlValue], valueLine: Int) throws {
            guard let key = path.first else { return }
            if path.count == 1 {
                if root[key] != nil {
                    throw TomlError(line: valueLine, message: "Duplicate key '\(key)'")
                }
                root[key] = value
                return
            }
            var child: [String: TomlValue]
            if let existing = root[key] {
                guard case .table(let table) = existing else {
                    throw TomlError(line: valueLine, message: "Key '\(key)' is already defined as a non-table value")
                }
                child = table
            } else {
                child = [:]
            }
            try insert(value, at: Array(path.dropFirst()), in: &child, valueLine: valueLine)
            root[key] = .table(child)
        }
    }
}
