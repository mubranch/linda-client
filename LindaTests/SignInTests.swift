import Foundation
import Testing
@testable import Linda

/// Signing in the ways Open WebUI 0.14 offers: a password or LDAP, an authenticator step, single sign-on.
// The requests, against the stub server (in its suite, so they run one at a time with its other tests).
extension StubServerTests {
    fileprivate func signInClient() -> APIClient {
        URLProtocol.registerClass(StubServer.self)
        return APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: nil)
    }

    fileprivate func signInBody(_ route: String) throws -> JSONValue {
        try JSONValue.parse(try #require(StubServer.bodies[route]))
    }

    fileprivate static let session = #"{"id":"u","email":"a@b.c","name":"A","role":"user","token":"t.t.t"}"#

    @Test func aPasswordSignInAnswersWithASession() async throws {
        StubServer.routes = ["POST /api/v1/auths/signin": (200, Self.session)]
        let step = try await signInClient().signIn(email: "a@b.c", password: "pw")
        guard case .session(let user) = step else { Issue.record("\(step)"); return }
        #expect(user.token == "t.t.t")
        #expect(try signInBody("POST /api/v1/auths/signin")["email"]?.string == "a@b.c")
    }

    @Test func ldapSignsInAtItsOwnRouteWithTheUserName() async throws {
        StubServer.routes = ["POST /api/v1/auths/ldap": (200, Self.session)]
        let step = try await signInClient().signIn(email: "jdoe", password: "pw", ldap: true)
        guard case .session = step else { Issue.record("\(step)"); return }
        let sent = try signInBody("POST /api/v1/auths/ldap")
        #expect(sent["user"]?.string == "jdoe")
        #expect(sent["password"]?.string == "pw")
        #expect(sent["email"] == nil)
    }

    @Test func aSignInThatNeedsAnAuthenticatorAnswersWithItsChallenge() async throws {
        StubServer.routes = ["POST /api/v1/auths/signin": (200, #"{"next_step":"verify","challenge_token":"u.abcdefghijklmnopqrstuv","expires_in":300}"#)]
        let step = try await signInClient().signIn(email: "a@b.c", password: "pw")
        #expect(step == .challenge(MFAChallenge(kind: .verify, token: "u.abcdefghijklmnopqrstuv")))
    }

    @Test func aPendingAccountIsNotASession() async throws {
        StubServer.routes = ["POST /api/v1/auths/signin": (200, #"{"next_step":"pending"}"#)]
        #expect(try await signInClient().signIn(email: "a@b.c", password: "pw") == .pending)
    }

    @Test func verifyingSendsTheCodeAndSaysWhetherItIsARecoveryCode() async throws {
        StubServer.routes = ["POST /api/v1/auths/mfa/verify": (200, Self.session)]
        let challenge = MFAChallenge(kind: .verify, token: "u.tok")
        let answer = try await signInClient().mfaAnswer(challenge, code: "123456", recovery: true)
        guard case .session = answer.step else { Issue.record("\(answer.step)"); return }
        #expect(answer.recoveryCodes.isEmpty)
        let sent = try signInBody("POST /api/v1/auths/mfa/verify")
        #expect(sent["challenge_token"]?.string == "u.tok")
        #expect(sent["code"]?.string == "123456")
        #expect(sent["recovery"]?.bool == true)
    }

    @Test func enrollingReadsTheKeyThenAnswersWithTheSessionAndRecoveryCodes() async throws {
        StubServer.routes = [
            "POST /api/v1/auths/mfa/enroll/start": (200, #"{"manual_key":"JBSWY3DPEHPK3PXP","qr_code":"data:image/svg+xml;base64,AA=="}"#),
            "POST /api/v1/auths/mfa/enroll/confirm": (200, #"{"id":"u","email":"a@b.c","name":"A","role":"user","token":"t.t.t","recovery_codes":["aaaa-bbbb","cccc-dddd"]}"#),
        ]
        let challenge = MFAChallenge(kind: .enroll, token: "u.tok")
        #expect(try await signInClient().mfaSetup(challenge) == "JBSWY3DPEHPK3PXP")
        let answer = try await signInClient().mfaAnswer(challenge, code: "123456")
        guard case .session(let user) = answer.step else { Issue.record("\(answer.step)"); return }
        #expect(user.token == "t.t.t")
        #expect(answer.recoveryCodes == ["aaaa-bbbb", "cccc-dddd"])
        #expect(try signInBody("POST /api/v1/auths/mfa/enroll/confirm")["recovery"]?.bool == false)
    }

    @Test func anOperatorsRecoveryTokenAnswersWithTheNextChallenge() async throws {
        StubServer.routes = ["POST /api/v1/auths/mfa/recover": (200, #"{"next_step":"enroll","challenge_token":"u.next","expires_in":300}"#)]
        let answer = try await signInClient().mfaAnswer(MFAChallenge(kind: .recover, token: "u.tok"), code: "reset-token-from-operator")
        #expect(answer.step == .challenge(MFAChallenge(kind: .enroll, token: "u.next")))
        let sent = try signInBody("POST /api/v1/auths/mfa/recover")
        #expect(sent["reset_token"]?.string == "reset-token-from-operator")
        #expect(sent["code"] == nil)
    }
}

@Suite struct SignInTests {
    @Test func anUnknownStepIsAnErrorNotACrash() {
        #expect(throws: APIError.self) {
            try SignInStep(.object(["next_step": "passkey", "challenge_token": "x"]))
        }
    }

    @Test func theServersConfigListsItsSingleSignOnProvidersAndLDAP() throws {
        let json = #"{"name":"Open WebUI","version":"0.14.1","oauth":{"providers":{"oidc":"Okta","google":"google","saml":"saml"}},"features":{"enable_ldap":true,"enable_login_form":false}}"#
        let config = try JSONDecoder().decode(ServerConfig.self, from: Data(json.utf8))
        #expect(config.ssoProviders.map(\.id) == ["google", "oidc", "saml"])
        #expect(config.ssoProviders.map(\.name) == ["Google", "Okta", "SSO"])
        #expect(config.feature("enable_ldap"))
        #expect(!config.loginFormEnabled)
        // An older server says nothing: the form shows, with no providers.
        let old = try JSONDecoder().decode(ServerConfig.self, from: Data(#"{"name":"Open WebUI"}"#.utf8))
        #expect(old.loginFormEnabled)
        #expect(old.ssoProviders.isEmpty)
    }

    @Test func singleSignOnStartsAtTheServersProviderRoute() {
        let provider = SSOProvider(id: "oidc", name: "Okta", server: URL(string: "https://chat.example.test")!)
        #expect(provider.loginURL.absoluteString == "https://chat.example.test/oauth/oidc/login")
    }

    @Test func onlyTheServersSessionCookieIsTriedAndOnlyOnce() {
        var watch = SSOCookieWatch()
        let host = "chat.example.test"
        // A provider's own cookies: one named token but not a JWT, one a JWT but the provider's.
        #expect(watch.candidate(in: [(name: "sid", value: "a.b.c", domain: host), (name: "token", value: "opaque", domain: host)], host: host) == nil)
        #expect(watch.candidate(in: [(name: "token", value: "i.d.p", domain: "login.idp.test")], host: host) == nil)
        #expect(watch.candidate(in: [(name: "token", value: "i.d.p", domain: "evil-chat.example.test")], host: host) == nil)
        #expect(watch.candidate(in: [(name: "token", value: "h.p.s", domain: host), (name: "oauth_session_id", value: "x", domain: host)], host: host) == "h.p.s")
        #expect(watch.candidate(in: [(name: "token", value: "h.p.s", domain: host)], host: host) == nil)
        // A cookie for the parent domain covers the server.
        #expect(watch.candidate(in: [(name: "token", value: "h.p.s2", domain: ".example.test")], host: host) == "h.p.s2")
    }

    @Test func theAuthenticatorAndPendingPagesAreToldApart() {
        let server = URL(string: "https://chat.example.test")!
        func page(_ s: String) -> SSOPage { SSOPage(URL(string: s), server: server) }
        guard case .authenticator = page("https://chat.example.test/auth?mfa=1") else { Issue.record("mfa"); return }
        guard case .pending = page("https://chat.example.test/auth?pending=1") else { Issue.record("pending"); return }
        guard case .other = page("https://chat.example.test/") else { Issue.record("home"); return }
        // A provider's page with the same query is not Open WebUI's.
        guard case .other = page("https://login.idp.test/auth?mfa=1") else { Issue.record("idp"); return }
        guard case .other = SSOPage(nil, server: server) else { Issue.record("nil"); return }
    }

    @Test func theAuthenticatorAddressIsOpenWebUIsOwn() {
        #expect(MFASetup.uri(key: "JBSWY3DPEHPK3PXP", account: "a@b.c", issuer: "Open WebUI")
                == "otpauth://totp/Open%20WebUI:a%40b.c?secret=JBSWY3DPEHPK3PXP&issuer=Open%20WebUI")
    }

    @Test func aRefusedAPIKeySaysWhy() {
        #expect(AppModel.apiKeyRefusal(status: 403, message: "A human session is required.")?.contains("API key") == true)
        // A proxy's 403, a bad key and no network are other failures.
        #expect(AppModel.apiKeyRefusal(status: 403, message: "Forbidden") == nil)
        #expect(AppModel.apiKeyRefusal(status: 401, message: "Invalid token") == nil)
        #expect(AppModel.apiKeyRefusal(status: nil, message: nil) == nil)
    }

    @Test func aLocalKeychainItemIsNotAShared() {
        let account = "linda-tests-signin-\(UUID().uuidString)"
        defer { Keychain.delete(account: account) }
        #expect(Keychain.save("t", account: account, sync: false))
        #expect(!Keychain.isSynced(account: account))
        #expect(!Keychain.isSynced(account: account + "-missing"))
    }

    @Test func loggingOutKeepsASessionTheOtherDevicesShare() {
        #expect(AppModel.signOutKeepsSession(shared: true, everywhere: false))
        #expect(!AppModel.signOutKeepsSession(shared: true, everywhere: true))
        #expect(!AppModel.signOutKeepsSession(shared: false, everywhere: false))
        #expect(AppModel.signedOutKey(URL(string: "https://chat.example.test")!) == "signedOut.https://chat.example.test")
    }
}
