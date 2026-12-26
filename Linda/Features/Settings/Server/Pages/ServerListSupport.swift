import SwiftUI

/// Shared by the panes that list things the server runs (machines, runtimes, notification targets, router
/// models): a log sheet, picker choices, and how an action's failure is worded.

extension APIClient {
    /// Reads an answer that keeps coming, one line at a time, until it ends or the task is cancelled.
    func serverFollowLines(_ request: URLRequest, line: (String) -> Void) async throws {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // A refusal is a short JSON answer.
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 65_536 { break }
            }
            throw Self.adminFailure(status: status, body: body)
        }
        for try await text in bytes.lines { line(text) }
    }
}

nonisolated enum ServerListText {
    /// What a failed action says: what was being done, then why it didn't happen.
    nonisolated static func failure(_ doing: String, _ error: Error) -> String {
        "Couldn't \(doing). " + ServerConfigStore.message(for: error, saving: false)
    }

    /// A text with every occurrence of a secret taken out, for an answer that repeats what was sent.
    nonisolated static func hiding(_ secret: String, in text: String) -> String {
        secret.count >= 4 ? text.replacingOccurrences(of: secret, with: "(hidden)") : text
    }

    /// The end of a log, so a long one doesn't grow without limit.
    nonisolated static func tail(_ text: String, limit: Int = 200_000) -> String {
        text.count > limit ? String(text.suffix(limit)) : text
    }

}

/// The choices of a picker, with a value the server holds that isn't among them kept choosable.
struct ServerChoices: View {
    let list: [(String, String)]
    let current: String

    var body: some View {
        if !list.contains(where: { $0.0 == current }) {
            Text(current.isEmpty ? "Not set" : current).tag(current)
        }
        ForEach(list, id: \.0) { Text($0.1).tag($0.0) }
    }
}

/// A log, read-only. `source` hands over text as it comes: once for a log that is fetched whole, line by
/// line for one that is followed until the sheet closes.
struct ServerLogSheet: View {
    @Environment(Look.self) private var look
    let title: String
    let source: (_ add: @escaping (String) -> Void) async throws -> Void

    @State private var text = ""
    @State private var loading = true
    @State private var error: String?
    @State private var round = 0

    var body: some View {
        SheetContainer(title, width: .code, id: "server.logs") {
            SheetSection {
                if let error { SheetNote(text: error, kind: .error) }
                if text.isEmpty {
                    if loading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading…").font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                        }
                        .padding(.vertical, SheetMetrics.rowPadding)
                    } else if error == nil {
                        SheetNote(text: "The log is empty.")
                    }
                } else {
                    Text(text)
                        .font(look.codeFont)
                        .foregroundStyle(Palette.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, SheetMetrics.rowPadding)
                }
                SheetField("Read again") {
                    Button("Reload") { round += 1 }.buttonStyle(SettingButtonStyle())
                }
            }
        }
        .task(id: round) {
            text = ""
            error = nil
            loading = true
            do {
                try await source { text = ServerListText.tail(text + $0 + "\n") }
            } catch is CancellationError {
            } catch let failure as URLError where failure.code == .cancelled {
            } catch {
                self.error = ServerListText.failure("read the log", error)
            }
            loading = false
        }
    }
}

extension View {
    /// A field for an address, an ID or a host name: nothing corrected or capitalized on iPhone.
    @ViewBuilder
    func serverEntry(url: Bool = false) -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(url ? .URL : .default)
        #else
        self.autocorrectionDisabled()
        #endif
    }
}
