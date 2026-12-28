import ArtelCore
import Foundation

let env = ProcessInfo.processInfo.environment
if let askpassSocket = env[ArtelEnv.askpassSocket], !askpassSocket.isEmpty {
    let token = env[ArtelEnv.askpassToken] ?? ""
    let prompt = CommandLine.arguments.dropFirst().first ?? ""
    exit(SSHAskpassClient.run(socketPath: askpassSocket, token: token, prompt: prompt))
}
func value(_ key: String, legacy: String) -> String? {
    (env[key] ?? env[legacy]).flatMap { $0.isEmpty ? nil : $0 }
}
let agentSessionID = value(ArtelEnv.sessionID, legacy: LegacyAide.sessionIDEnv)
guard let sessionID = agentSessionID ?? env[ArtelEnv.terminalID], !sessionID.isEmpty else { exit(0) }

let input = FileHandle.standardInput.readDataToEndOfFile()
guard let event = HookEvent.fromRawHookInput(input, artelSessionID: sessionID) else { exit(0) }
if agentSessionID == nil {
    if let socket = env[ArtelEnv.socket], let prompt = event.terminalPrompt,
       let title = NoTaskStore.title(from: prompt),
       let payload = try? JSONEncoder.artel.encode(HookEvent(artelSessionID: sessionID, name: event.name, prompt: title)) {
        HookSocket.send(payload, to: socket)
    }
    exit(0)
}
guard let payload = try? JSONEncoder.artel.encode(event) else { exit(0) }

let eventsDir = value(ArtelEnv.eventsDir, legacy: LegacyAide.eventsDirEnv)
    .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppPaths.eventsDir
try? EventLog.appendEncoded(payload, sessionID: event.artelSessionID, dir: eventsDir)

var candidates: [String] = []
for path in [value(ArtelEnv.socket, legacy: LegacyAide.socketEnv), AppPaths.socket.path].compactMap({ $0 }) {
    if !candidates.contains(path) { candidates.append(path) }
}
for path in candidates where HookSocket.send(payload, to: path) { break }
exit(0)
