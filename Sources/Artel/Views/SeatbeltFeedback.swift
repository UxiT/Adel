import ArtelCore
import SwiftUI

struct SeatbeltResult {
    let server: SeatbeltServer
    let message: String
    var isError = false
    var details: [String] = []

    static func setup(_ report: TinyProxySetupResult, server: SeatbeltServer, log: [String]) -> Self {
        let action = switch report.action {
        case .alreadyRunning: "TinyProxy running"
        case .startedExisting: "TinyProxy started"
        case .installedAndConfigured: "TinyProxy installed"
        }
        return Self(server: server, message: "\(action) · Verified exit IP \(server.trimmedExitIP)", details: log)
    }
}

struct SeatbeltFeedback: View {
    let activity: String?
    let result: SeatbeltResult?
    let validationError: String?
    @State private var showingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let activity {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(activity).foregroundStyle(.secondary)
                }
            } else if let result {
                HStack(spacing: 7) {
                    Image(systemName: result.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(result.isError ? ArtelTheme.crimson : ArtelTheme.emerald)
                        .accessibilityLabel(result.isError ? "Error" : "Success")
                    Text(result.message)
                        .foregroundStyle(result.isError ? ArtelTheme.crimson : .primary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .help(result.message)
                    if result.isError || !result.details.isEmpty {
                        Button("Details…") { showingDetails = true }
                            .controlSize(.small)
                            .fixedSize()
                            .adelPopover(isPresented: $showingDetails, arrowEdge: .top) {
                                ScrollView {
                                    Text(([result.message] + result.details).joined(separator: "\n"))
                                        .font(.callout)
                                        .lineSpacing(4)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(14)
                                }
                                .frame(width: 380)
                                .frame(maxHeight: 240)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                    }
                }
            }
            if let validationError, activity == nil {
                Text(validationError).foregroundStyle(.secondary).lineLimit(2).help(validationError)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}
