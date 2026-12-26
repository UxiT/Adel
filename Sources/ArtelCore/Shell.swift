import Foundation
import os
#if canImport(Darwin)
import Darwin
#endif

public struct ProcessResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var ok: Bool { status == 0 }
}

public enum Shell {
    public static let defaultMaxOutputBytes = 16 * 1024 * 1024

    @discardableResult
    public static func run(_ executable: String, _ args: [String], environment: [String: String]? = nil,
                           cwd: String? = nil, timeout: TimeInterval = 30,
                           maxOutputBytes: Int = defaultMaxOutputBytes) throws -> ProcessResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        if let environment { p.environment = environment }
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        try p.run()

        let stopReading = OSAllocatedUnfairLock(initialState: false)
        let shouldStop: @Sendable () -> Bool = { stopReading.withLock { $0 } }
        nonisolated(unsafe) var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            outData = readBounded(out.fileHandleForReading, limit: maxOutputBytes, shouldStop: shouldStop)
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            errData = readBounded(err.fileHandleForReading, limit: maxOutputBytes, shouldStop: shouldStop)
            group.leave()
        }

        let timedOut = sem.wait(timeout: .now() + timeout) == .timedOut
        if timedOut && p.isRunning {
            p.terminate()
            if sem.wait(timeout: .now() + 0.2) == .timedOut && p.isRunning {
                let pid = p.processIdentifier
                if pid > 0 { kill(pid, SIGKILL) }
            }
        }
        p.waitUntilExit()
        if timedOut {
            if group.wait(timeout: .now() + 0.1) == .timedOut {
                stopReading.withLock { $0 = true }
                group.wait()
            }
        } else {
            group.wait()
        }
        return ProcessResult(status: p.terminationStatus,
                             stdout: String(decoding: outData, as: UTF8.self),
                             stderr: String(decoding: errData, as: UTF8.self))
    }

    private static func readBounded(_ handle: FileHandle, limit: Int, shouldStop: @Sendable () -> Bool) -> Data {
        let fd = handle.fileDescriptor
        let cap = max(0, limit)
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while true {
            if shouldStop() { break }
            pfd.revents = 0
            let ready = poll(&pfd, 1, 50)
            if ready == 0 { continue }
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            let n = read(fd, &buf, buf.count)
            if n > 0 {
                if data.count < cap {
                    let take = min(n, cap - data.count)
                    data.append(buf, count: take)
                }
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        return data
    }
}

public enum ShellEnvironment {
    public static func loadLoginEnvironment(timeout: TimeInterval = 8) -> [String: String] {
        var base = ProcessInfo.processInfo.environment
        let shell = base["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let marker = "__ARTEL_ENV__"
        if let result = try? Shell.run(shell, ["-l", "-c", "echo \(marker); /usr/bin/env -0"], timeout: timeout),
           result.ok, let range = result.stdout.range(of: marker + "\n") {
            let payload = result.stdout[range.upperBound...]
            for entry in payload.split(separator: "\0") {
                guard let eq = entry.firstIndex(of: "=") else { continue }
                let key = String(entry[..<eq])
                if ["PWD", "OLDPWD", "SHLVL", "_", "TERM_PROGRAM", "TERM_SESSION_ID"].contains(key) { continue }
                base[key] = String(entry[entry.index(after: eq)...])
            }
        }
        base["PATH"] = augmentedPath(base["PATH"])
        return base
    }

    public static func augmentedPath(_ path: String?) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var parts = (path ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        for extra in ["\(home)/.local/bin", "\(home)/.kimi-code/bin", "/opt/homebrew/bin", "/opt/homebrew/sbin",
                      "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] where !parts.contains(extra) {
            parts.append(extra)
        }
        return parts.joined(separator: ":")
    }

    public static func which(_ name: String, path: String?) -> String? {
        for dir in (path ?? "").split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}
