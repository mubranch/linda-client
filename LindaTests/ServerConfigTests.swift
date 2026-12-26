import Foundation
import Testing
@testable import Linda

/// An admin's server settings: a group is saved whole, with only the edited places replaced.
@Suite(.serialized) struct ServerConfigTests {
    private let api = APIClient(baseURL: URL(string: "https://config.linda.test")!, token: "t")
    private let endpoint = ServerConfigEndpoint(get: "/api/v1/retrieval/config", post: "/api/v1/retrieval/config/update")

    private func stub(_ group: String) {
        URLProtocol.registerClass(ConfigStubServer.self)
        ConfigStubServer.group = group
        ConfigStubServer.posted = []
        ConfigStubServer.postStatus = 200
        ConfigStubServer.postDetail = ""
        ConfigStubServer.onGet = nil
        ConfigStubServer.gets = 0
    }

    // MARK: Paths and merging

    @Test func aPathReadsAndSetsNestedValues() {
        let group: JSONValue = ["web": ["WEB_SEARCH_ENGINE": "searxng", "WEB_SEARCH_RESULT_COUNT": 3], "TOP_K": 5]
        #expect(group.value(at: ["web", "WEB_SEARCH_ENGINE"])?.string == "searxng")
        #expect(group.value(at: ["web", "missing"]) == nil)
        let changed = group.setting(["web", "WEB_SEARCH_RESULT_COUNT"], to: 8)
        #expect(changed.value(at: ["web", "WEB_SEARCH_RESULT_COUNT"])?.int == 8)
        #expect(changed.value(at: ["web", "WEB_SEARCH_ENGINE"])?.string == "searxng" && changed["TOP_K"]?.int == 5)
        #expect(JSONValue.null.setting(["a", "b"], to: true).value(at: ["a", "b"])?.bool == true)
    }

    @Test func aMergeKeepsWhatTheServerChangedAndWhatLindaDoesNotShow() {
        let base: JSONValue = ["A": 1, "B": "x", "SECRET_FROM_A_NEWER_VERSION": "keep"]
        let mine = base.setting(["A"], to: 2)
        let theirs: JSONValue = ["A": 1, "B": "changed by someone", "SECRET_FROM_A_NEWER_VERSION": "keep", "NEW": true]
        let result = ServerConfigMerge.merge(base: base, mine: mine, theirs: theirs, paths: [["A"]])
        #expect(result.conflicts.isEmpty)
        #expect(result.merged == ["A": 2, "B": "changed by someone", "SECRET_FROM_A_NEWER_VERSION": "keep", "NEW": true])
    }

    @Test func aMergeReportsAnEditedValueSomeoneElseChanged() {
        let base: JSONValue = ["A": 1, "B": 1]
        let mine: JSONValue = ["A": 2, "B": 5]
        // A was changed to something else; B was changed to the same value as the edit, which is no conflict.
        let result = ServerConfigMerge.merge(base: base, mine: mine, theirs: ["A": 3, "B": 5], paths: [["A"], ["B"]])
        #expect(result.conflicts == [["A"]])
        #expect(result.merged == ["A": 2, "B": 5])
    }

    @Test func aTouchedValuePutBackIsNotSent() {
        let base: JSONValue = ["A": 1]
        let result = ServerConfigMerge.merge(base: base, mine: base, theirs: ["A": 9], paths: [["A"]])
        #expect(result.merged == ["A": 9] && result.conflicts.isEmpty)
    }

    @Test func theAnswersStatusDoesNotGoBack() {
        #expect(ServerConfigMerge.body(["status": true, "A": 1], dropping: ["status"]) == ["A": 1])
    }

    // MARK: The store against a stub of the server

    @Test func aSaveSendsTheWholeGroupWithOneValueChanged() async throws {
        stub(#"{"status":true,"TOP_K":3,"DOCLING_API_KEY":"sk-doc","web":{"WEB_SEARCH_ENGINE":"searxng","WEB_SEARCH_RESULT_COUNT":3,"BRAVE_SEARCH_API_KEY":"sk-brave","UNKNOWN_TO_LINDA":[1,2]}}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: endpoint)
        await store.load(api: api)
        #expect(store.phase == .ready && !store.isDirty)
        store.set(["web", "WEB_SEARCH_RESULT_COUNT"], 8)
        #expect(store.isDirty)
        #expect(await store.save(api: api))
        let sent = try #require(ConfigStubServer.posted.first)
        #expect(sent["status"] == nil)
        #expect(sent["TOP_K"]?.int == 3 && sent["DOCLING_API_KEY"]?.string == "sk-doc")
        #expect(sent.value(at: ["web", "WEB_SEARCH_RESULT_COUNT"])?.int == 8)
        #expect(sent.value(at: ["web", "BRAVE_SEARCH_API_KEY"])?.string == "sk-brave")
        #expect(sent.value(at: ["web", "UNKNOWN_TO_LINDA"]) == [1, 2])
        #expect(!store.isDirty && store.error == nil && store.value(["web", "WEB_SEARCH_RESULT_COUNT"])?.int == 8)
    }

    @Test func aSaveKeepsWhatSomeoneElseChangedMeanwhile() async throws {
        stub(#"{"TOP_K":3,"CHUNK_SIZE":1000}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: endpoint)
        await store.load(api: api)
        store.set(["TOP_K"], 5)
        ConfigStubServer.group = #"{"TOP_K":3,"CHUNK_SIZE":2000}"#   // another admin, another setting
        #expect(await store.save(api: api))
        #expect(ConfigStubServer.posted.first == ["TOP_K": 5, "CHUNK_SIZE": 2000])
        #expect(store.value(["CHUNK_SIZE"])?.int == 2000)
    }

    @Test func aSaveOverSomeoneElsesChangeAsksFirst() async throws {
        stub(#"{"TOP_K":3}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: endpoint)
        await store.load(api: api)
        store.set(["TOP_K"], 5)
        ConfigStubServer.group = #"{"TOP_K":4}"#
        #expect(await store.save(api: api) == false)
        #expect(store.conflicts == [["TOP_K"]] && ConfigStubServer.posted.isEmpty && store.isDirty)
        // Saving again replaces the server's value.
        #expect(await store.save(api: api))
        #expect(ConfigStubServer.posted.first == ["TOP_K": 5] && store.conflicts.isEmpty)
    }

    @Test func aRefusedSaveSaysSoAndKeepsTheEdit() async throws {
        stub(#"{"TOP_K":3}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: endpoint)
        await store.load(api: api)
        store.set(["TOP_K"], 5)
        ConfigStubServer.postStatus = 403
        ConfigStubServer.postDetail = "Action prohibited"
        #expect(await store.save(api: api) == false)
        #expect(store.error?.contains("isn't an admin") == true && store.error?.contains("Nothing was saved") == true)
        #expect(store.isDirty && store.value(["TOP_K"])?.int == 5)
        ConfigStubServer.postStatus = 422
        ConfigStubServer.postDetail = "Input should be a valid integer"
        #expect(await store.save(api: api) == false)
        #expect(store.error?.contains("Input should be a valid integer") == true)
    }

    @Test func aLostConnectionSaysSoAndKeepsTheEdit() async throws {
        stub(#"{"TOP_K":3}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: endpoint)
        await store.load(api: api)
        store.set(["TOP_K"], 5)
        // Nothing listens on port 9.
        #expect(await store.save(api: APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "t")) == false)
        #expect(store.error?.hasPrefix("Couldn't reach the server") == true && store.error?.hasSuffix("Nothing was saved.") == true)
        #expect(store.isDirty)
    }

    @Test func aNonAdminGetsARefusalInsteadOfSettings() async {
        let store = ServerConfigStore(endpoint: ServerConfigEndpoint("/api/v1/forbidden"))
        URLProtocol.registerClass(ConfigStubServer.self)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        await store.load(api: api)
        #expect(store.phase == .failed("The server refused: this account isn't an admin there."))
    }

    @Test func revertTakesTheServersValuesBack() async {
        stub(#"{"TOP_K":3}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: endpoint)
        await store.load(api: api)
        store.set(["TOP_K"], 5)
        store.revert()
        #expect(!store.isDirty && store.value(["TOP_K"])?.int == 3)
    }

    // MARK: Field text

    @Test func numbersAndListsReadFromTheirText() {
        #expect(ConfigFieldText.integer("12", empty: .null) == 12)
        #expect(ConfigFieldText.integer(" ", empty: "") == "")
        #expect(ConfigFieldText.integer("1x", empty: .null) == nil)
        #expect(ConfigFieldText.decimal("0,5", empty: .null) == .number(0.5))
        #expect(ConfigFieldText.list("a.com, !b.com\n c.org,") == ["a.com", "!b.com", "c.org"])
        #expect(ConfigFieldText.text(["en", "de"], list: true) == "en, de")
        #expect(ConfigFieldText.text(.number(3)) == "3" && ConfigFieldText.text(.number(0.25)) == "0.25" && ConfigFieldText.text(.null) == "")
        #expect(ConfigFieldText.json(#"{"a":1}"#, empty: .null) == ["a": 1])
        #expect(ConfigFieldText.json("{", empty: .null) == nil && ConfigFieldText.json("", empty: .object([:])) == .object([:]))
    }

    /// Turning Tool Permissions on sends the chat settings back as they were, without the server's own defaults
    /// and without the keys and prompts it keeps when they are left out.
    @Test func toolPermissionsSaveLeavesTheOtherChatSettingsAlone() async throws {
        stub(#"{"ENABLE_CONTEXT_COMPACTION":true,"CONTEXT_COMPACTION_PROMPT_TEMPLATE":"p","ENABLE_TOOL_PERMISSIONS":false,"ENABLE_TOOL_PERMISSIONS_AUTO":false,"TOOL_PERMISSIONS_AUTO_DECISIONS_API_KEY":"k","TOOL_SEARCH_DECISIONS_API_KEY":"s","ENABLE_TOOL_SEARCH":true,"DEFAULT_TOOL_PERMISSIONS_AUTO_PROMPT":"d","TOOL_SEARCH_EMBEDDING_MODEL":"e"}"#)
        defer { URLProtocol.unregisterClass(ConfigStubServer.self) }
        let store = ServerConfigStore(endpoint: ConfigPage.toolPermissions.endpoint)
        await store.load(api: api)
        store.set(["ENABLE_TOOL_PERMISSIONS"], true)
        #expect(await store.save(api: api))
        let body = try #require(ConfigStubServer.posted.first?.object)
        #expect(body["ENABLE_TOOL_PERMISSIONS"]?.bool == true && body["ENABLE_TOOL_PERMISSIONS_AUTO"]?.bool == false)
        #expect(body["ENABLE_CONTEXT_COMPACTION"]?.bool == true && body["CONTEXT_COMPACTION_PROMPT_TEMPLATE"]?.string == "p" && body["ENABLE_TOOL_SEARCH"]?.bool == true)
        #expect(Set(body.keys).isDisjoint(with: ["TOOL_PERMISSIONS_AUTO_DECISIONS_API_KEY", "TOOL_SEARCH_DECISIONS_API_KEY", "DEFAULT_TOOL_PERMISSIONS_AUTO_PROMPT", "TOOL_SEARCH_EMBEDDING_MODEL"]))
    }

    /// Every page: no setting listed twice, and none without a title.
    @Test func pagesListEachSettingOnce() {
        for pane in SettingsPane.serverAdmin {
            for page in pane.configPages {
                let ids = page.sections.flatMap(\.fields).map(\.id)
                let twice = Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
                #expect(twice.isEmpty, "\(pane.rawValue): \(twice)")
                #expect(page.sections.flatMap(\.fields).allSatisfy { !$0.title.isEmpty })
            }
        }
    }

    @Test func aGroupCanBePostedUnderTheNamesTheServerTakes() {
        let body = ServerConfigMerge.body(["ENABLE_LDAP": true, "status": true], dropping: ["status"], renaming: ["ENABLE_LDAP": "enable_ldap"])
        #expect(body == ["enable_ldap": true])
        #expect(ConfigPage.ldap.endpoint.postNames == ["ENABLE_LDAP": "enable_ldap"])
    }

    @Test func theTwoFactorKeysGoOnlyWhenEdited() async {
        // Their mere presence makes the server check the session, so an untouched save leaves them out.
        stub(#"{"ENABLE_MFA":false,"MFA_ALLOW_OAUTH_BYPASS":false,"ENABLE_SIGNUP":true}"#)
        let store = ServerConfigStore(endpoint: ConfigPage.serverAccounts.endpoint)
        await store.load(api: api)
        store.set(["ENABLE_SIGNUP"], false)
        #expect(await store.save(api: api))
        #expect(ConfigStubServer.posted.last == ["ENABLE_SIGNUP": false])

        stub(#"{"ENABLE_MFA":false,"MFA_ALLOW_OAUTH_BYPASS":false,"ENABLE_SIGNUP":true}"#)
        let other = ServerConfigStore(endpoint: ConfigPage.serverAccounts.endpoint)
        await other.load(api: api)
        other.set(["ENABLE_MFA"], true)
        #expect(await other.save(api: api))
        #expect(ConfigStubServer.posted.last == ["ENABLE_MFA": true, "ENABLE_SIGNUP": true])
    }

    @Test func fieldsTheServerNeedsFilledKeepTheirValueWhenEmptied() {
        let web = ConfigPage.webSearch.sections.flatMap(\.fields)
        for key in ["WEB_SEARCH_RESULT_COUNT", "WEB_SEARCH_CONCURRENT_REQUESTS", "WEB_LOADER_CONCURRENT_REQUESTS", "PLAYWRIGHT_TIMEOUT", "STAAN_MAX_SNIPPETS"] {
            #expect(web.first { $0.path == ["web", key] }?.emptyKeeps == true, "\(key)")
        }
        #expect(ConfigPage.embedding.sections.flatMap(\.fields).first { $0.path == ["RAG_EMBEDDING_MODEL"] }?.emptyKeeps == true)
    }

    // MARK: What an account may use

    @Test func aPermissionTheServerTurnedOffHidesWhatItCovers() {
        let permissions: JSONValue = ["chat": ["export": false, "tts": true], "workspace": ["prompts": false, "skills": false, "tools": true]]
        #expect(!UserPermission.allows("chat.export", role: "user", permissions: permissions))
        #expect(UserPermission.allows("chat.tts", role: "user", permissions: permissions))
        // An admin may use everything; a permission the server didn't send hides nothing.
        #expect(UserPermission.allows("chat.export", role: "admin", permissions: permissions))
        #expect(UserPermission.allows("chat.share", role: "user", permissions: permissions))
        #expect(UserPermission.allows("chat.export", role: "user", permissions: nil))

        let allows: (String) -> Bool = { UserPermission.allows($0, role: "user", permissions: permissions) }
        let visible = Set(SettingsPane.groups(isAdmin: false, allows: allows).flatMap { $0 })
        #expect(!visible.contains(.prompts) && !visible.contains(.skills) && visible.contains(.tools))
        // A pane about two permissions stays while either is allowed.
        #expect(visible.contains(.voice) && visible.contains(.personalization))
        let none: JSONValue = ["chat": ["tts": false, "stt": false, "system_prompt": false], "features": ["memories": false]]
        let hidden = Set(SettingsPane.groups(isAdmin: false, allows: { UserPermission.allows($0, role: "user", permissions: none) }).flatMap { $0 })
        // A pane whose server feature is off isn't offered, to an admin either.
        #expect(!SettingsPane.groups(isAdmin: true, feature: { _ in false }).flatMap { $0 }.contains(.serverRuntimes))
        #expect(!SettingsPane.groups(isAdmin: true, feature: { _ in false }).flatMap { $0 }.contains(.webhooks))
        #expect(!hidden.contains(.voice) && !hidden.contains(.personalization) && hidden.contains(.general))
    }

    @Test func theSessionCarriesTheAccountsPermissions() throws {
        let json = #"{"id":"u","name":"N","email":"e@linda.test","role":"user","permissions":{"chat":{"export":false}}}"#
        let user = try JSONDecoder().decode(SessionUser.self, from: Data(json.utf8))
        #expect(!UserPermission.allows("chat.export", role: user.role, permissions: user.permissions))
        let old = try JSONDecoder().decode(SessionUser.self, from: Data(#"{"id":"u","name":"N","email":"e@linda.test","role":"user"}"#.utf8))
        #expect(old.permissions == nil)
    }

    @Test func serverPanesAreForAdminsOnly() {
        let visible = Set(SettingsPane.groups(isAdmin: false).flatMap { $0 })
        #expect(visible.isDisjoint(with: SettingsPane.serverAdmin))
        #expect(Set(SettingsPane.groups(isAdmin: true).flatMap { $0 }).isSuperset(of: SettingsPane.serverAdmin.filter(\.onThisPlatform)))
    }
}

/// A settings group of Open WebUI on config.linda.test: any GET answers `group`, any POST is recorded and
/// becomes the group (or is refused with `postStatus`). `/api/v1/forbidden` answers 403, as an admin route
/// does for another account.
final class ConfigStubServer: URLProtocol {
    nonisolated(unsafe) static var group = "{}"
    nonisolated(unsafe) static var posted: [JSONValue] = []
    nonisolated(unsafe) static var postStatus = 200
    nonisolated(unsafe) static var postDetail = ""
    nonisolated(unsafe) static var onGet: (() -> Void)?
    nonisolated(unsafe) static var gets = 0

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "config.linda.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = Self.group
        var status = 200
        if request.url?.path == "/api/v1/forbidden" {
            status = 403
            body = #"{"detail":"Action prohibited"}"#
        } else if request.httpMethod == "POST" {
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
            status = Self.postStatus
            if status == 200 {
                if let json = try? JSONValue.parse(data) { Self.posted.append(json) }
                Self.group = String(decoding: data, as: UTF8.self)
            } else {
                body = #"{"detail":"\#(Self.postDetail)"}"#
            }
        } else {
            Self.gets += 1
            Self.onGet?()
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
