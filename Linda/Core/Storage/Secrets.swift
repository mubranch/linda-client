import Foundation

/// Secrets from a 1Password vault shared with Linda, read through a service account.
/// Settings hold `op://Vault/Item/field` references; values are looked up when needed and kept in memory.
/// On the Mac the `op` command-line tool does the lookup. iPhone has no `op`, so the Mac copies looked-up
/// values into iCloud Keychain for it.
@MainActor @Observable
final class Secrets {
    struct Item: Identifiable, Hashable {
        var id: String
        var title: String
        var category: String
        var fields: [Field]? = nil
    }
    struct Field: Hashable {
        var label: String
        var reference: String
    }

    enum Status: Equatable { case notSetUp, checking, connected(String), failed(String) }

    static let tokenAccount = "1password.service-account"
    private static let cachePrefix = "secret:"

    var status: Status = .notSetUp
    var items: [Item] = []
    var vault: String = UserDefaults.standard.string(forKey: "secrets.vault")
        ?? Bundle.main.object(forInfoDictionaryKey: "LindaDefaultVault") as? String ?? "" {
        didSet { UserDefaults.standard.set(vault, forKey: "secrets.vault") }
    }
    /// The reference for the Open WebUI API key Linda signs in with when it has no session.
    var openWebUIKeyRef: String = UserDefaults.standard.string(forKey: "secrets.openwebui") ?? "" {
        didSet { UserDefaults.standard.set(openWebUIKeyRef, forKey: "secrets.openwebui") }
    }
    private var cache: [String: String] = [:]

    var hasToken: Bool { Keychain.load(account: Self.tokenAccount) != nil }

    #if os(macOS)
    static var opPath: String? {
        ["/opt/homebrew/bin/op", "/usr/local/bin/op", "/usr/bin/op"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    #endif

    /// Saves the service-account token (this Mac only) and checks it.
    func connect(token: String) async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        Keychain.save(token, account: Self.tokenAccount, sync: false)
        await refresh()
    }

    /// Forgets the vault: the token, and every secret looked up from it, here and in iCloud Keychain
    /// (the iPhone's copies too).
    func disconnect() {
        Keychain.delete(account: Self.tokenAccount)
        Keychain.deleteAll(prefix: Self.cachePrefix)
        cache = [:]
        items = []
        status = .notSetUp
    }

    /// Checks the connection and lists the vault's items (names only, no values).
    func refresh() async {
        #if os(macOS)
        guard hasToken else { status = .notSetUp; return }
        status = .checking
        do {
            let out = try await run(["item", "list", "--vault", vault, "--format", "json"])
            let list = (try? JSONDecoder().decode(JSONValue.self, from: Data(out.utf8)))?.array ?? []
            items = list.compactMap { item in
                guard let id = item["id"]?.string else { return nil }
                return Item(id: id, title: item["title"]?.string ?? "Untitled", category: item["category"]?.string ?? "")
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            status = .connected("\(items.count) item\(items.count == 1 ? "" : "s") in \(vault)")
        } catch {
            status = .failed(error.localizedDescription)
        }
        #else
        status = .failed("Connect the vault on your Mac. Values it looks up sync here through iCloud Keychain.")
        #endif
    }

    /// The field references of one item, for copying into settings (labels only, no values).
    func loadFields(_ item: Item) async {
        #if os(macOS)
        guard let out = try? await run(["item", "get", item.id, "--vault", vault, "--format", "json"]),
              let json = try? JSONDecoder().decode(JSONValue.self, from: Data(out.utf8)) else { return }
        let fields = (json["fields"]?.array ?? []).compactMap { f -> Field? in
            guard let ref = f["reference"]?.string, !ref.isEmpty else { return nil }
            return Field(label: f["label"]?.string ?? f["id"]?.string ?? "field", reference: ref)
        }
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].fields = fields }
        #endif
    }

    /// Looks up an `op://` reference. Anything else is returned as is, so a field can hold a plain value too.
    func resolve(_ value: String) async throws -> String {
        let ref = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ref.hasPrefix("op://") else { return ref }
        if let hit = cache[ref] { return hit }
        #if os(macOS)
        let secret = try await run(["read", ref, "--no-newline"])
        cache[ref] = secret
        Keychain.save(secret, account: Self.cachePrefix + ref)   // for the iPhone app
        return secret
        #else
        if let synced = Keychain.load(account: Self.cachePrefix + ref) { cache[ref] = synced; return synced }
        throw APIError(status: 0, message: "Open Linda on your Mac once so it can look up \(ref).")
        #endif
    }

    #if os(macOS)
    /// Linda's own op configuration (~/Library/Application Support/Linda/op, owner-only),
    /// so it never touches the person's own op setup.
    static func configDirectory() throws -> URL {
        let url = AppPaths.support.appending(path: "op", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    /// Runs `op` with only the service-account token in its environment.
    #if DEBUG
    /// Runs op with a made-up token: shows whether op can start here at all (the error is then about the token).
    func probe() async -> String {
        do { return try await run(["whoami"], token: "ops_probe") } catch { return error.localizedDescription }
    }
    #endif

    private func run(_ args: [String], token probeToken: String? = nil) async throws -> String {
        guard let path = Self.opPath else {
            throw APIError(status: 0, message: "The 1Password command-line tool (op) isn't installed.")
        }
        guard let token = probeToken ?? Keychain.load(account: Self.tokenAccount) else {
            throw APIError(status: 0, message: "Add a service-account token first.")
        }
        let config = try Self.configDirectory()
        // The token goes only in the environment, never on the command line or to disk.
        let environment = [
            "OP_SERVICE_ACCOUNT_TOKEN": token,
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "OP_CONFIG_DIR": config.path,
            "OP_CACHE": "false",
            // op's daemon makes its socket folder in TMPDIR; under the App Sandbox only the container's is writable.
            "TMPDIR": NSTemporaryDirectory(),
            "OP_BIOMETRIC_UNLOCK_ENABLED": "false",
        ]
        let result = try await Self.execute(URL(fileURLWithPath: path), args, environment: environment)
        guard result.status == 0 else {
            // op notes the custom config folder on every run; keep only the error.
            let message = String(decoding: result.err, as: UTF8.self)
                .split(separator: "\n").filter { !$0.hasPrefix("Using configuration") }.joined(separator: "\n")
                .replacingOccurrences(of: #"^\[ERROR\] \S+ \S+ "#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw APIError(status: 0, message: message.isEmpty ? "op exited with status \(result.status)." : message)
        }
        return String(decoding: result.out, as: UTF8.self)
    }

    /// Runs a program and collects its output without blocking a thread of the cooperative pool. Both pipes are
    /// read at once (so a chatty stderr can't stall it), and a run past `timeout` seconds is terminated with an error.
    nonisolated static func execute(_ executable: URL, _ args: [String], environment: [String: String]? = nil,
                                    timeout: TimeInterval = 20) async throws -> (status: Int32, out: Data, err: Data) {
        nonisolated final class Run: @unchecked Sendable {
            let lock = NSLock()
            let process = Process()
            var out = Data(), err = Data()
            var continuation: CheckedContinuation<Int32, any Error>?
            /// Resumes the caller once; later calls do nothing.
            func resume(_ result: Result<Int32, any Error>) {
                lock.withLock {
                    let c = continuation
                    continuation = nil
                    return c
                }?.resume(with: result)
            }
        }
        let run = Run()
        run.process.executableURL = executable
        run.process.arguments = args
        if let environment { run.process.environment = environment }
        let outPipe = Pipe(), errPipe = Pipe()
        run.process.standardOutput = outPipe
        run.process.standardError = errPipe
        let readers = DispatchGroup()
        readers.enter()
        readers.enter()

        let status = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
                run.lock.withLock { run.continuation = continuation }
                if Task.isCancelled { run.resume(.failure(CancellationError())); return }
                run.process.terminationHandler = { process in
                    let status = process.terminationStatus
                    readers.notify(queue: .global()) { run.resume(.success(status)) }
                }
                do {
                    try run.process.run()
                } catch {
                    readers.leave()
                    readers.leave()
                    run.resume(.failure(error))
                    return
                }
                DispatchQueue.global().async {
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    run.lock.withLock { run.out = data }
                    readers.leave()
                }
                DispatchQueue.global().async {
                    let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    run.lock.withLock { run.err = data }
                    readers.leave()
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    guard run.process.isRunning else { return }
                    run.process.terminate()
                    run.resume(.failure(APIError(status: 0, message: "\(executable.lastPathComponent) didn't answer within \(Int(timeout)) seconds.")))
                }
            }
        } onCancel: {
            if run.process.isRunning { run.process.terminate() }
            run.resume(.failure(CancellationError()))
        }
        return run.lock.withLock { (status, run.out, run.err) }
    }
    #endif
}
