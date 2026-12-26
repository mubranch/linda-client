import SwiftUI
import UniformTypeIdentifiers

/// Requests the server's admin panes need that `APIClient`'s own get/post/delete don't make: answers kept
/// as the bytes the server sent (an export goes to a file unread), a download straight to a file, a body on
/// DELETE, a query on POST and a file with form fields.
extension APIClient {
    func adminRequest(_ method: String, _ path: String, query: [String: String] = [:], json: JSONValue? = nil,
                      timeout: TimeInterval? = nil) throws -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(json)
        }
        if let timeout { request.timeoutInterval = timeout }
        return request
    }

    /// The answer's bytes, or the server's refusal as an `APIError`.
    @discardableResult
    func adminSend(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.adminFailure(status: status, body: data) }
        return data
    }

    /// The answer as JSON.
    func adminJSON(_ request: URLRequest) async throws -> JSONValue {
        try await Self.parseJSON(try await adminSend(request))
    }

    /// Saves the answer to a file of its own in the temporary folder, without holding it in memory.
    /// The caller removes the file's folder when done with it.
    func adminDownload(_ request: URLRequest, named name: String) async throws -> URL {
        let (temporary, response) = try await URLSession.shared.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // A refusal is a short JSON answer.
            let size = (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let body = size < 65_536 ? (try? Data(contentsOf: temporary)) ?? Data() : Data()
            try? FileManager.default.removeItem(at: temporary)
            throw Self.adminFailure(status: status, body: body)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "linda-download-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try FileManager.default.moveItem(at: temporary, to: file)
        return file
    }

    /// Posts a file as a form's `file` part, with the form's other fields.
    func adminUpload(_ path: String, fileURL: URL, fields: [String: String]) async throws -> Data {
        var request = try adminRequest("POST", path, timeout: 600)
        let boundary = "linda-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = try await Self.multipartBody(fileURL: fileURL, mimeType: "text/x-python", fields: fields, boundary: boundary)
        return try await adminSend(request)
    }

    static func adminFailure(status: Int, body: Data) -> APIError {
        var message = HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        if let json = try? JSONValue.parse(body) {
            message = json["detail"]?.string ?? json["detail"]?[0]?["msg"]?.string ?? json["message"]?.string
                ?? json["error"]?.string ?? message
        }
        return APIError(status: status, message: message)
    }
}

/// What a save panel writes for an admin's export: bytes as the server sent them, or a downloaded file.
/// Its contents are never read or shown by Linda.
struct ServerExportFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .data]
    var data = Data()
    var fileURL: URL?
    var type: UTType = .json
    var name: String

    init(data: Data, name: String) {
        self.data = data
        self.name = name
    }

    init(fileURL: URL, name: String) {
        self.fileURL = fileURL
        self.type = .data
        self.name = name
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        type = configuration.contentType
        name = configuration.file.filename ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        if let fileURL { return try FileWrapper(url: fileURL) }
        return FileWrapper(regularFileWithContents: data)
    }

    /// Removes a downloaded file once it has been saved or the panel was closed.
    func discard() {
        if let fileURL { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
    }
}

/// What a pane says about the last thing it did: a failure as a notice, a success as one gray line.
struct ServerPaneMessages: View {
    @Environment(Look.self) private var look
    @Binding var error: String?
    var done: String?

    var body: some View {
        if let error {
            SettingsNotice(text: error) { self.error = nil }
        }
        if let done {
            Text(done).font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row's button that shows a spinner while its work runs.
struct ServerActionButton: View {
    let title: String
    var role: ButtonRole?
    var busy = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            if busy { ProgressView().controlSize(.small) } else { Text(title) }
        }
        .buttonStyle(SettingButtonStyle())
        .disabled(busy || disabled)
    }
}
