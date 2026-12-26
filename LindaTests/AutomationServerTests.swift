import Foundation
import SwiftUI
import Testing
@testable import Linda

/// What Linda sends Open WebUI 0.14.1 for an automation and what it makes of the answers, against a stub of
/// the server; and pictures of the editor and the automation's page.
@Suite(.serialized) @MainActor struct AutomationServerTests {
    private let api = APIClient(baseURL: URL(string: "https://automations.linda.test")!, token: "t")
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    static let stored = #"""
    {"id":"a1","user_id":"u","name":"Morning brief","is_active":false,"expires_at":1798115400000000000,
     "created_at":1797465600000000000,"updated_at":1797552000000000000,"write_access":true,"folder_id":"f1",
     "last_run_at":1797580800000000000,
     "data":{"triggers":[{"type":"schedule","rrule":"DTSTART:20261217T080000\nRRULE:FREQ=DAILY;INTERVAL=1;BYHOUR=8;BYMINUTE=0"},
                         {"type":"webhook","token":"tok-1","allow_get":false},
                         {"type":"schedule","rrule":"DTSTART:20261217T180000\nRRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;BYHOUR=18;BYMINUTE=0"}],
             "action":{"type":"prompt","prompt":"Summarize what changed overnight and list what needs me today.","model_id":"gpt-5",
                       "machine":{"server_id":"m1","cwd":"/srv/notes"},"target":{"type":"chat","new_chat":true}}}}
    """#

    private func stub() {
        URLProtocol.registerClass(AutomationStubServer.self)
        AutomationStubServer.requests = []
        AutomationStubServer.runCount = 0
        AutomationStubServer.status = 200
        AutomationStubServer.detail = ""
    }

    @Test func createAndUpdatePostTheFormAndReadTheAnswer() async throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        let item = try #require(AutomationItem(json: try JSONValue.parse(Data(Self.stored.utf8))))
        var draft = AutomationDraft(item, modelId: "x", calendar: utc, userId: "u")
        draft.form.name = "Evening brief"
        draft.triggers[1].allowGet = true
        let form = draft.finished(calendar: utc)
        let saved = try await api.updateAutomation("a1", form)
        #expect(saved?.id == "a1")
        let update = try #require(AutomationStubServer.requests.last)
        #expect(update.method == "POST" && update.path == "/api/v1/automations/a1/update")
        #expect(update.body?["name"]?.string == "Evening brief" && update.body?["folder_id"]?.string == "f1")
        #expect(update.body?["expires_at"]?.double == 1_798_115_400_000_000_000)
        // Both schedules as stored, the webhook without its token, the machine and its directory.
        let triggers = update.body?["data"]?["triggers"]?.array ?? []
        #expect(triggers.compactMap { $0["rrule"]?.string } == item.schedules)
        #expect(triggers[1] == ["type": "webhook", "allow_get": true])
        #expect(update.body?["data"]?["action"] == item.data["action"])

        _ = try await api.createAutomation(AutomationDraft(item, modelId: "x", calendar: utc, copy: true).finished(calendar: utc))
        let create = try #require(AutomationStubServer.requests.last)
        #expect(create.path == "/api/v1/automations/create" && create.body?["name"]?.string == "Morning brief (Copy)")
    }

    @Test func aRefusalComesBackInTheServersWordsForItsSetting() async throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        var form = AutomationForm()
        form.name = "Often"; form.prompt = "Hi"; form.modelId = "m"
        form.triggers = [.schedule("RRULE:FREQ=MINUTELY")]
        for (status, detail, field) in [(400, "Schedule too frequent. Minimum interval is 900 seconds.", AutomationProblem.Field.triggers),
                                        (400, "The expiry time is in the past.", .expires),
                                        (403, "Automation limit reached (3)", .general)] {
            AutomationStubServer.status = status
            AutomationStubServer.detail = detail
            do {
                _ = try await api.createAutomation(form)
                Issue.record("saved")
            } catch let failure as APIError {
                #expect(failure.status == status && failure.message == detail)
                let problem = AutomationProblem(status: failure.status, message: failure.message, form: form)
                #expect(problem.field == field)
                if status == 400, field == .triggers { #expect(problem.text.contains("15 minutes")) }
            }
        }
    }

    @Test func aNewWebhookURLAgentModelsAndChannelsAreAskedFor() async throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        let store = AutomationStore()
        store.replace(try #require(AutomationItem(json: try JSONValue.parse(Data(Self.stored.utf8)))))
        await store.regenerateToken("a1", api: api)
        #expect(AutomationStubServer.requests.last?.path == "/api/v1/automations/a1/token/regenerate")
        #expect(store.item("a1")?.webhookToken == "tok-2" && store.error == nil)
        #expect(store.item("a1")?.webhookURL(base: api.baseURL) == "https://automations.linda.test/api/v1/automations/hooks/a1/tok-2")

        let models = try await api.automationModels(machine: "m1", directory: "/srv/notes", automation: "a1")
        #expect(models == [AutomationAgentModel(id: "agent:claude", name: "Claude on m1")])
        let asked = try #require(AutomationStubServer.requests.last)
        #expect(asked.path == "/api/v1/automations/models" && asked.query["machine_id"] == "m1" && asked.query["cwd"] == "/srv/notes"
                && asked.query["automation_id"] == "a1")

        // Direct messages aren't a place to post.
        #expect(try await api.automationChannels() == [AutomationChannel(id: "ch1", name: "general")])
    }

    @Test func runNowSendsTheOwnersVariablesAndOnlyTheFilledOnes() async throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        let json = try JSONValue.parse(Data(#"""
        {"id":"v1","user_id":"u","name":"Report","is_active":true,
         "data":{"triggers":[],"action":{"type":"prompt","model_id":"m",
           "prompt":"Report on {{topic | text:required}} for {{days | number:default=7}} days, in {{tone | select:options=[\"short\",\"long\"]}}. Today is {{CURRENT_DATE}}."}}}
        """#.utf8))
        let item = try #require(AutomationItem(json: json))
        #expect(item.variables.map(\.name) == ["topic", "days", "tone"] && item.variables[0].isRequired)
        let store = AutomationStore()
        // Its owner is asked first; someone it's shared with runs it with the prompt's defaults.
        await store.requestRun(item, userId: "u", api: api)
        #expect(store.pendingRun?.id == "v1" && AutomationStubServer.requests.isEmpty)
        store.pendingRun = nil
        await store.run("v1", variables: AutomationItem.runVariables(["topic": "sales", "days": " ", "tone": "short"]), api: api)
        let asked = try #require(AutomationStubServer.requests.last)
        #expect(asked.path == "/api/v1/automations/v1/run" && asked.body == ["variables": ["topic": "sales", "tone": "short"]])
        #expect(store.running.contains("v1"))
        await store.requestRun(item, userId: "someone else", api: api)
        #expect(store.pendingRun == nil && AutomationStubServer.requests.last?.path == "/api/v1/automations/v1/run")
        #expect(AutomationStubServer.requests.last?.body == nil)
        // A refusal (a value of the wrong kind) is told.
        AutomationStubServer.status = 400
        AutomationStubServer.detail = #"Variable \"days\" must be a number"#
        await store.run("v1", variables: ["days": "x"], api: api)
        #expect(store.error == #"Variable "days" must be a number"#)
    }

    @Test func sharingReplacesTheGrantsAndKeepsThoseItCantName() async throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        let json = try JSONValue.parse(Data(#"""
        {"id":"a1","user_id":"u","name":"Morning brief","is_active":true,"data":{"triggers":[],"action":{"type":"prompt","prompt":"P","model_id":"m"}},
         "access_grants":[{"id":"g1","principal_type":"user","principal_id":"u2","permission":"read"},
                          {"id":"g2","principal_type":"user","principal_id":"u2","permission":"write"},
                          {"id":"g3","principal_type":"group","principal_id":"grp","permission":"read"},
                          {"id":"g4","principal_type":"team","principal_id":"t1","permission":"read"}]}
        """#.utf8))
        let item = try #require(AutomationItem(json: json))
        #expect(item.canShare(userId: "u", role: "user") && !item.canShare(userId: "x", role: "user") && item.canShare(userId: "x", role: "admin"))
        var share = AutomationShare(item.accessGrants ?? [])
        #expect(share.entries.map(\.id) == ["user:u2", "group:grp", "team:t1"] && share.entries.map(\.canEdit) == [true, false, false])
        share.add(AutomationShare.Principal(type: "user", id: "u3", name: "Dana"))
        share.add(AutomationShare.Principal(type: "user", id: "u3", name: "Dana"))
        share.entries[1].canEdit = true
        share.entries.removeAll { $0.id == "user:u2" }
        let store = AutomationStore()
        store.replace(item)
        try await store.share("a1", share, api: api)
        let asked = try #require(AutomationStubServer.requests.last)
        #expect(asked.path == "/api/v1/automations/a1/access/update")
        #expect(asked.body == ["access_grants": [
            ["principal_type": "group", "principal_id": "grp", "permission": "read"],
            ["principal_type": "group", "principal_id": "grp", "permission": "write"],
            ["principal_type": "team", "principal_id": "t1", "permission": "read"],
            ["principal_type": "user", "principal_id": "u3", "permission": "read"],
        ]])
        // An automation nobody is told the grants of has none to show.
        #expect(try #require(AutomationItem(json: try JSONValue.parse(Data(Self.stored.utf8)))).accessGrants == nil)

        #expect(try await api.shareGroups() == [AutomationShare.Principal(type: "group", id: "grp", name: "Family")])
        #expect(AutomationStubServer.requests.last?.query["share"] == "true")
        #expect(try await api.shareUsers(matching: "da") == [AutomationShare.Principal(type: "user", id: "u3", name: "Dana", detail: "dana@example.com")])
        #expect(AutomationStubServer.requests.last?.query["query"] == "da")
        #expect(try await api.shareUserName("u3") == "Dana")

        AutomationStubServer.status = 403
        AutomationStubServer.detail = "You do not have permission to share with the requested audience"
        do {
            try await store.share("a1", share, api: api)
            Issue.record("shared")
        } catch let failure as APIError {
            #expect(AutomationShareSheet.problem(status: failure.status, message: failure.message).contains("doesn't let you share"))
        }
    }

    @Test func everyRunCanBeReachedAPageAtATime() async throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        AutomationStubServer.runCount = 120
        defer { AutomationStubServer.runCount = 0 }
        let store = AutomationStore()
        await store.load("a1", api: api)
        #expect(store.runs["a1"]?.count == 50 && store.hasEarlierRuns.contains("a1"))
        await store.loadEarlierRuns("a1", api: api)
        #expect(store.runs["a1"]?.count == 100 && store.hasEarlierRuns.contains("a1"))
        #expect(AutomationStubServer.requests.last?.query["skip"] == "50")
        // Reading it again (a run ended) keeps the earlier ones on the page.
        await store.load("a1", api: api)
        #expect(store.runs["a1"]?.count == 100)
        await store.loadEarlierRuns("a1", api: api)
        #expect(store.runs["a1"]?.count == 120 && !store.hasEarlierRuns.contains("a1"))
        #expect(Set(store.runs["a1"]?.map(\.id) ?? []).count == 120 && store.runs["a1"]?.last?.id == "r119")
    }

    #if os(macOS)
    /// Pictures of the editor and the page, light and dark, when LINDA_AUTOMATION_RENDERS is set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_AUTOMATION_RENDERS"] != nil))
    func renderTheEditorAndThePage() throws {
        stub()
        defer { URLProtocol.unregisterClass(AutomationStubServer.self) }
        // The test's host is sandboxed: the pictures go in its own temporary folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("automation-renders")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let item = try #require(AutomationItem(json: try JSONValue.parse(Data(Self.stored.utf8))))
        let code = try #require(AutomationItem(json: try JSONValue.parse(Data(#"""
        {"id":"a2","user_id":"u","name":"Disk check","is_active":true,"created_at":1797465600000000000,"updated_at":1797552000000000000,
         "state":{"last_free_gb":212},
         "data":{"triggers":[{"type":"schedule","rrule":"DTSTART:20261217T001500\nRRULE:FREQ=HOURLY;INTERVAL=6;BYMINUTE=15"},
                             {"type":"schedule","rrule":"RRULE:FREQ=DAILY;BYHOUR=9,17;BYMINUTE=0"}],
                 "action":{"type":"code","code":"free = await call_tool(\"system.disk_free\")\nif free[\"gb\"] < 50:\n    return f\"Only {free['gb']} GB left. What can go?\"\nreturn None",
                           "tools":[{"namespace":"system","name":"disk_free"}],"model_id":"gpt-5",
                           "target":{"type":"channel","channel_id":"ch1","new_thread":true,"reply_in_thread":false}}}}
        """#.utf8))))
        var sharedJSON = try JSONValue.parse(Data(Self.stored.utf8)).object ?? [:]
        sharedJSON["access_grants"] = [["principal_type": "user", "principal_id": "u3", "permission": "read"],
                                       ["principal_type": "group", "principal_id": "grp", "permission": "read"],
                                       ["principal_type": "group", "principal_id": "grp", "permission": "write"]]
        let shared = try #require(AutomationItem(json: .object(sharedJSON)))
        for dark in [false, true] {
            let name = dark ? "dark" : "light"
            let shots: [(String, CGFloat, CGFloat, AnyView)] = [
                ("editor-prompt", 500, 1500, AnyView(AutomationEditor(editing: .edit(item), modelId: "gpt-5", userId: "u"))),
                ("editor-code", 500, 1400, AnyView(AutomationEditor(editing: .edit(code), modelId: "gpt-5", userId: "u"))),
                ("editor-new", 500, 900, AnyView(AutomationEditor(editing: .new, modelId: "gpt-5", userId: "u"))),
                ("share", 460, 520, AnyView(AutomationShareSheet(item: shared))),
                ("run-variables", 520, 360, AnyView(PromptVariablesForm(pending: .init(content: "", variables: PromptVariable.parse(
                    #"{{topic | text:required:placeholder="What about?"}} {{days | number:default=7}} {{tone | select:options=["short","long"]:default="short"}}"#)),
                    action: "Run", insert: { _ in }, cancel: {}))),
                ("page-prompt", 820, 900, AnyView(AutomationDetailView(item: item, back: {}))),
                ("page-code", 820, 900, AnyView(AutomationDetailView(item: code, back: {}))),
            ]
            for (shot, width, height, view) in shots {
                let png = try #require(render(view, width: width, height: height, dark: dark))
                try png.write(to: folder.appendingPathComponent("\(shot)-\(name).png"))
                Attachment.record(Attachment(png, named: "\(shot)-\(name).png"))
            }
        }
    }

    private func render(_ content: AnyView, width: CGFloat, height: CGFloat, dark: Bool) -> Data? {
        let look = Look().transient()
        let app = AppModel()
        app.useForTesting(api: api)
        app.setModelsForTesting([AIModel(id: "gpt-5", name: "GPT-5"), AIModel(id: "local", name: "NemoChonk (local)")])
        app.setFoldersForTesting([ChatFolder(id: "f1", name: "Work"), ChatFolder(id: "f2", name: "Clients", parentId: "f1")])
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        var data: Data?
        appearance.performAsCurrentDrawingAppearance {
            let view = content
                .frame(width: width, height: height)
                .background(Palette.canvas)
                .environment(look)
                .environment(app)
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            host.appearance = appearance
            let size = CGSize(width: width, height: height)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = appearance
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            host.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(height * 2),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            data = rep.representation(using: .png, properties: [:])
        }
        return data
    }
    #endif
}

/// Answers `automations.linda.test` as Open WebUI would, and keeps what was asked.
final class AutomationStubServer: URLProtocol {
    struct Asked { var method: String; var path: String; var query: [String: String]; var body: JSONValue? }
    nonisolated(unsafe) static var requests: [Asked] = []
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var detail = ""
    nonisolated(unsafe) static var runCount = 0

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "automations.linda.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
        }
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                               uniquingKeysWith: { a, _ in a })
        Self.requests.append(Asked(method: request.httpMethod ?? "GET", path: url.path, query: query, body: try? JSONValue.parse(data)))

        var status = 200
        var body = "[]"
        let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        if request.httpMethod == "POST", Self.status != 200 {
            status = Self.status
            body = #"{"detail":"\#(Self.detail)"}"#
        } else if path.hasSuffix("/token/regenerate") {
            body = AutomationServerTests.stored.replacingOccurrences(of: "tok-1", with: "tok-2")
        } else if path == "/api/v1/automations/models" {
            body = #"[{"id":"agent:claude","name":"Claude on m1"}]"#
        } else if path == "/api/v1/channels" {
            body = #"[{"id":"dm1","name":"","type":"dm"},{"id":"ch1","name":"general","type":null}]"#
        } else if path.hasSuffix("/runs") {
            let skip = Int(query["skip"] ?? "") ?? 0, limit = Int(query["limit"] ?? "") ?? 50
            let runs = (skip..<min(Self.runCount, skip + limit)).map { index in
                #"{"id":"r\#(index)","automation_id":"a1","status":"success","created_at":\#(1_797_580_800 - index * 3600)000000000}"#
            }
            body = "[" + runs.joined(separator: ",") + "]"
        } else if path == "/api/v1/groups" {
            body = #"[{"id":"grp","name":"Family"}]"#
        } else if path == "/api/v1/users/search" {
            body = #"{"users":[{"id":"u3","name":"Dana","email":"dana@example.com","role":"user"}],"total":1}"#
        } else if path.hasPrefix("/api/v1/users/"), path.hasSuffix("/info") {
            body = #"{"id":"u3","name":"Dana","email":"dana@example.com","role":"user"}"#
        } else if path.hasSuffix("/run") {
            body = "{}"
        } else if path.hasSuffix("/access/update") {
            body = AutomationServerTests.stored
        } else if path.hasPrefix("/api/v1/automations/") {
            body = AutomationServerTests.stored
        } else if request.httpMethod == "GET" {
            status = 404
            body = #"{"detail":"Not found"}"#
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
