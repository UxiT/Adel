import Darwin
import Foundation

final class PtyProcess: @unchecked Sendable {
    private final class ReapState: @unchecked Sendable {
        private let lock = NSLock()
        private var reaped = false

        var isReaped: Bool { lock.withLock { reaped } }

        func markReaped() {
            lock.withLock { reaped = true }
        }
    }

    private let ioQueue = DispatchQueue(label: "artel.pty", qos: .userInitiated)
    private let lock = NSLock()
    private let reapState = ReapState()
    private var readBuffer = [UInt8](repeating: 0, count: 16384)
    private var masterFD: Int32 = -1
    private var childPID: pid_t = -1
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var terminated = false
    private var exited = false
    private var exitCallbackFired = false
    private let onData: @Sendable (Data) -> Void
    private let onExit: @Sendable (Int32?) -> Void

    init?(executable: String,
          args: [String],
          environment: [String: String],
          currentDirectory: String?,
          initialCols: UInt16 = 80,
          initialRows: UInt16 = 24,
          onData: @escaping @Sendable (Data) -> Void,
          onExit: @escaping @Sendable (Int32?) -> Void) {
        self.onData = onData
        self.onExit = onExit

        let execPath = strdup(executable)
        let cwdPath = currentDirectory.flatMap { $0.isEmpty ? nil : strdup($0) }
        var argvStorage: [UnsafeMutablePointer<CChar>?] = [strdup(executable)]
        argvStorage.append(contentsOf: args.map { strdup($0) })
        argvStorage.append(nil)

        let envStrings = environment.map { "\($0.key)=\($0.value)" }
        var envpStorage: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
        envpStorage.append(nil)

        defer {
            if let execPath { free(execPath) }
            if let cwdPath { free(cwdPath) }
            for ptr in argvStorage { if let ptr { free(ptr) } }
            for ptr in envpStorage { if let ptr { free(ptr) } }
        }

        var ws = winsize(
            ws_row: max(1, initialRows),
            ws_col: max(1, initialCols),
            ws_xpixel: 0,
            ws_ypixel: 0
        )

        var fd: Int32 = -1
        let pid = argvStorage.withUnsafeMutableBufferPointer { argvBuf in
            envpStorage.withUnsafeMutableBufferPointer { envpBuf in
                forkpty(&fd, nil, nil, &ws)
            }
        }
        guard pid >= 0 else { return nil }

        if pid == 0 {
            if let cwdPath {
                _ = chdir(cwdPath)
            }
            argvStorage.withUnsafeMutableBufferPointer { argvBuf in
                envpStorage.withUnsafeMutableBufferPointer { envpBuf in
                    _ = execve(execPath, argvBuf.baseAddress, envpBuf.baseAddress)
                }
            }
            _exit(127)
        }

        let fdFlags = fcntl(fd, F_GETFD)
        if fdFlags >= 0 { _ = fcntl(fd, F_SETFD, fdFlags | FD_CLOEXEC) }
        let statusFlags = fcntl(fd, F_GETFL)
        if statusFlags >= 0 { _ = fcntl(fd, F_SETFL, statusFlags | O_NONBLOCK) }

        self.masterFD = fd
        self.childPID = pid

        startSources(fd: fd, pid: pid)
    }

    deinit {
        terminate()
    }

    private func startSources(fd: Int32, pid: pid_t) {
        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        reader.setEventHandler { [weak self] in
            self?.drainRead()
        }
        reader.setCancelHandler { [weak self] in
            self?.closeMasterFD()
        }
        lock.withLock { readSource = reader }
        reader.resume()

        let proc = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: ioQueue)
        proc.setEventHandler { [weak self] in
            self?.reapChild()
        }
        lock.withLock { exitSource = proc }
        proc.resume()
    }

    private func drainRead() {
        while true {
            let fd = lock.withLock { masterFD }
            guard fd >= 0 else { return }
            let count = readBuffer.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress, raw.count)
            }
            if count > 0 {
                let chunk = readBuffer.withUnsafeBytes { raw in
                    Data(bytes: raw.baseAddress!, count: count)
                }
                onData(chunk)
            } else if count == 0 {
                cancelReadSource()
                return
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return }
                cancelReadSource()
                return
            }
        }
    }

    private func cancelReadSource() {
        let source: DispatchSourceRead? = lock.withLock {
            let s = readSource
            readSource = nil
            return s
        }
        source?.cancel()
    }

    private func closeMasterFD() {
        let fd: Int32 = lock.withLock {
            let current = masterFD
            masterFD = -1
            return current
        }
        if fd >= 0 { _ = Darwin.close(fd) }
    }

    private func reapChild() {
        let pid = lock.withLock { () -> pid_t in
            if exited || terminated { return -1 }
            return childPID
        }
        guard pid > 0 else { return }

        var status: Int32 = 0
        var waited: pid_t = 0
        while true {
            waited = waitpid(pid, &status, WNOHANG)
            if waited == -1 && errno == EINTR { continue }
            break
        }
        guard waited == pid || waited == -1 else { return }
        reapState.markReaped()

        let code: Int32?
        if waited == pid {
            if (status & 0x7F) == 0 {
                code = (status >> 8) & 0xFF
            } else {
                code = 128 + (status & 0x7F)
            }
        } else {
            code = nil
        }

        let (procSource, shouldNotify) = lock.withLock { () -> (DispatchSourceProcess?, Bool) in
            exited = true
            let s = exitSource
            exitSource = nil
            let fire = !exitCallbackFired && !terminated
            exitCallbackFired = true
            return (s, fire)
        }
        procSource?.cancel()
        cancelReadSource()
        if shouldNotify {
            onExit(code)
        }
    }

    func write(_ data: Data) {
        guard !data.isEmpty else { return }
        ioQueue.async { [weak self] in
            guard let self else { return }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                var offset = 0
                let total = raw.count
                var retries = 0
                while offset < total {
                    let fd = self.lock.withLock { self.masterFD }
                    guard fd >= 0 else { return }
                    let written = Darwin.write(fd, base.advanced(by: offset), total - offset)
                    if written > 0 {
                        offset += written
                        retries = 0
                    } else if written == -1 && errno == EINTR {
                        continue
                    } else if written == -1 && (errno == EAGAIN || errno == EWOULDBLOCK) && retries < 200 {
                        retries += 1
                        usleep(1000)
                    } else {
                        return
                    }
                }
            }
        }
    }

    func resize(cols: UInt16, rows: UInt16, widthPixels: UInt16 = 0, heightPixels: UInt16 = 0) {
        let fd = lock.withLock { masterFD }
        guard fd >= 0 else { return }
        var ws = winsize(
            ws_row: max(1, rows),
            ws_col: max(1, cols),
            ws_xpixel: widthPixels,
            ws_ypixel: heightPixels
        )
        _ = ioctl(fd, TIOCSWINSZ, &ws)
    }

    func terminate() {
        let (pid, alreadyExited, reader, proc) = lock.withLock {
            () -> (pid_t, Bool, DispatchSourceRead?, DispatchSourceProcess?) in
            guard !terminated else { return (-1, true, nil, nil) }
            terminated = true
            exitCallbackFired = true
            let r = readSource
            readSource = nil
            let p = exitSource
            exitSource = nil
            return (childPID, exited, r, p)
        }
        guard pid > 0 || reader != nil || proc != nil else { return }
        reader?.cancel()
        proc?.cancel()
        closeMasterFD()
        if pid > 0 && !alreadyExited && !reapState.isReaped {
            _ = kill(pid, SIGHUP)
            let state = reapState
            let queue = ioQueue
            queue.async {
                Self.reapTerminatedProcess(pid: pid, state: state)
            }
        }
    }

    private static func reapTerminatedProcess(pid: pid_t, state: ReapState) {
        guard !state.isReaped else { return }
        var status: Int32 = 0
        var reaped = false
        for _ in 0..<10 {
            let res = waitpid(pid, &status, WNOHANG)
            if res == pid || (res == -1 && errno != EINTR) {
                reaped = true
                break
            }
            usleep(10_000)
        }
        if !reaped {
            _ = kill(pid, SIGTERM)
            for _ in 0..<10 {
                let res = waitpid(pid, &status, WNOHANG)
                if res == pid || (res == -1 && errno != EINTR) {
                    reaped = true
                    break
                }
                usleep(10_000)
            }
        }
        if !reaped {
            _ = kill(pid, SIGKILL)
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        }
        state.markReaped()
    }
}
