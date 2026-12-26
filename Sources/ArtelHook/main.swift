import ArtelCore
import Foundation

let env = ProcessInfo.processInfo.environment
func value(_ key: String, legacy: String) -> String? {
    (env[key] ?? env[legacy]).flatMap { $0.isEmpty ? nil : $0 }
}
guard let sessionID = value(ArtelEnv.sessionID, legacy: LegacyAide.sessionIDEnv) else { exit(0) }

let input = FileHandle.standardInput.readDataToEndOfFile()
guard let event = HookEvent.fromRawHookInput(input, artelSessionID: sessionID),
      let payload = try? JSONEncoder.artel.encode(event) else { exit(0) }

let eventsDir = value(ArtelEnv.eventsDir, legacy: LegacyAide.eventsDirEnv)
    .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppPaths.eventsDir
try? EventLog.appendEncoded(payload, sessionID: event.artelSessionID, dir: eventsDir)

var candidates: [String] = []
for path in [value(ArtelEnv.socket, legacy: LegacyAide.socketEnv), AppPaths.socket.path].compactMap({ $0 }) {
    if !candidates.contains(path) { candidates.append(path) }
}
for path in candidates where HookSocket.send(payload, to: path) { break }
exit(0)
