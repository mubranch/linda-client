import Foundation

/// Admin › Settings › General: the `auths/admin/config` group, shown as two pages working on the same group
/// (accounts and sign-in, then the features people get), and the sign-in services beside it: single sign-on
/// (OAuth/OIDC) and LDAP. The default interface settings and the translations of that group are not here.
extension ConfigPage {
    /// Who can get an account and how people sign in.
    static let serverAccounts: ConfigPage = {
        typealias F = ConfigField
        let apiKeys = F.whenOn("ENABLE_API_KEYS")
        let mfa = F.whenOn("ENABLE_MFA")
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/auths/admin/config", post: "/api/v1/auths/admin/config",
                                                           onlyIfEdited: ["ENABLE_MFA", "MFA_ALLOW_OAUTH_BYPASS", "MFA_ALLOW_TRUSTED_HEADER_BYPASS"]), sections: [
            ConfigSection("Sign-up", [
                F("ENABLE_SIGNUP", title: "Allow sign-up", detail: "People can create their own account on the sign-in page.", kind: .toggle),
                F("ENABLE_LOGIN_FORM", title: "Email and password sign-in",
                  detail: "Shows the email and password form. Turn off only when single sign-on works, or nobody can sign in.", kind: .toggle),
                F("DEFAULT_USER_ROLE", title: "Role for new accounts", detail: "A pending account waits for an admin's approval.",
                  kind: .choice([.init("pending", "Pending"), .init("user", "User"), .init("admin", "Admin")])),
                F("DEFAULT_GROUP_ID", title: "Group for new accounts", detail: "The ID of a group every new account joins.",
                  kind: .text(placeholder: "None"), empty: .string("")),
            ]),
            ConfigSection("Waiting for approval", [
                F("PENDING_USER_OVERLAY_TITLE", title: "Title", detail: "What a pending account sees instead of the app.",
                  kind: .text(placeholder: "Default"), empty: .string("")),
                F("PENDING_USER_OVERLAY_CONTENT", title: "Message", kind: .multiline(placeholder: "Default"), empty: .string("")),
                F("SHOW_ADMIN_DETAILS", title: "Show the admin's contact", detail: "Pending accounts see who to ask for approval.", kind: .toggle),
                F("ADMIN_EMAIL", title: "Admin email", detail: "Shown instead of the first admin's own address.",
                  kind: .text(placeholder: "First admin's email"), when: F.whenOn("SHOW_ADMIN_DETAILS")),
            ]),
            ConfigSection("Sessions", [
                F("WEBUI_URL", title: "Server address", detail: "The address people reach this server at, used in links and sign-in redirects.",
                  kind: .text(placeholder: "https://chat.example.com"), empty: .string("")),
                F("JWT_EXPIRES_IN", title: "Stay signed in for",
                  detail: "A number and a unit: s, m, h, d or w, such as 4w. -1 never signs anybody out. Anything else is not saved.",
                  kind: .text(placeholder: "4w"), empty: .string("")),
            ]),
            ConfigSection("Two-factor authentication", [
                F("ENABLE_MFA", title: "Require two-factor authentication",
                  detail: "People confirm each sign-in with a code from an authenticator app. Saving a change to this or the two below signs everybody out, you included.", kind: .toggle),
                F("MFA_ALLOW_OAUTH_BYPASS", title: "Skip for single sign-on",
                  detail: "People who sign in through single sign-on are not asked for a code.", kind: .toggle, when: mfa),
                F("MFA_ALLOW_TRUSTED_HEADER_BYPASS", title: "Skip for trusted-header sign-in",
                  detail: "People a proxy in front of the server signs in are not asked for a code.", kind: .toggle, when: mfa),
            ]),
            ConfigSection("API keys", [
                F("ENABLE_API_KEYS", title: "API keys", detail: "People can make a key that lets other programs use their account.", kind: .toggle),
                F("ENABLE_API_KEYS_ENDPOINT_RESTRICTIONS", title: "Limit what keys can reach", kind: .toggle, when: apiKeys),
                F("API_KEYS_ALLOWED_ENDPOINTS", title: "Allowed endpoints", detail: "The paths a key may call, separated by commas.",
                  kind: .text(placeholder: "/api/v1/messages, /api/v1/channels"), empty: .string(""),
                  when: { apiKeys($0) && F.whenOn("ENABLE_API_KEYS_ENDPOINT_RESTRICTIONS")($0) }),
            ]),
            ConfigSection("People", [
                F("ENABLE_USER_WEBHOOKS", title: "Personal webhooks",
                  detail: "People can give an address that gets their notifications while they're away.", kind: .toggle),
                F("ENABLE_USER_STATUS", title: "Status", detail: "People can set a status that others see.", kind: .toggle),
            ]),
        ])
    }()

    /// What the server offers the people using it.
    static let serverFeatures: ConfigPage = {
        typealias F = ConfigField
        let folders = F.whenOn("ENABLE_FOLDERS")
        let channels = F.whenOn("ENABLE_CHANNELS")
        let calendar = F.whenOn("ENABLE_CALENDAR")
        let automations = F.whenOn("ENABLE_AUTOMATIONS")
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/auths/admin/config", post: "/api/v1/auths/admin/config",
                                                           onlyIfEdited: ["ENABLE_MFA", "MFA_ALLOW_OAUTH_BYPASS", "MFA_ALLOW_TRUSTED_HEADER_BYPASS"]), sections: [
            ConfigSection("Chats", [
                F("ENABLE_MESSAGE_RATING", title: "Rate replies", detail: "Thumbs up and down under a reply.", kind: .toggle),
                F("ENABLE_COMMUNITY_SHARING", title: "Share to the community", detail: "People can post a chat to the Open WebUI community site.",
                  kind: .toggle),
                F("ENABLE_ARTIFACTS", title: "Artifacts", kind: .toggle),
                F("ENABLE_CANVAS", title: "Canvas", kind: .toggle),
                F("ENABLE_COMMENTS", title: "Comments", kind: .toggle),
                F("RESPONSE_WATERMARK", title: "Watermark", detail: "Text added to a reply when somebody copies it.",
                  kind: .text(placeholder: "None"), empty: .string("")),
                F("VIEW_CHAT_MAX_CHARS", title: "Chat reading limit", detail: "Characters of an earlier chat a model gets when it looks one up.",
                  kind: .integer(placeholder: "Default")),
            ]),
            ConfigSection("Folders", [
                F("ENABLE_FOLDERS", title: "Folders", kind: .toggle),
                F("FOLDER_MAX_FILE_COUNT", title: "Files per folder", kind: .integer(placeholder: "No limit"), empty: .string(""), when: folders),
            ]),
            ConfigSection("Workspace", [
                F("ENABLE_NOTES", title: "Notes", kind: .toggle),
                F("ENABLE_TASKS", title: "Tasks", kind: .toggle),
                F("ENABLE_TEAMS", title: "Teams", kind: .toggle),
                F("ENABLE_APPS", title: "Apps", kind: .toggle),
                F("ENABLE_TETHER", title: "Tether", detail: "Models can work on a person's own computer through the Tether app.", kind: .toggle),
                F("ENABLE_NOTIFICATIONS", title: "Notifications", kind: .toggle),
            ]),
            ConfigSection("Channels", [
                F("ENABLE_CHANNELS", title: "Channels", kind: .toggle),
                F("CHANNEL_MODEL_RESPONSE_MODE", title: "Models reply",
                  kind: .choice([.init("thread", "In a thread"), .init("channel", "In the channel")]), when: channels),
                F("ENABLE_ENCRYPTED_CHANNELS", title: "Encrypted channels", kind: .toggle, when: channels),
            ]),
            ConfigSection("Calendar", [
                F("ENABLE_CALENDAR", title: "Calendar", kind: .toggle),
                F("ENABLE_CALENDAR_SUBSCRIPTIONS", title: "Subscribe to calendars", detail: "People can add a calendar from an address.",
                  kind: .toggle, when: calendar),
                F("ENABLE_CALENDAR_PUBLISHING", title: "Publish calendars", detail: "People can give out a link to a calendar of theirs.",
                  kind: .toggle, when: calendar),
                F("ENABLE_CALENDAR_CALDAV", title: "CalDAV", detail: "Calendar apps can sync with the server.", kind: .toggle, when: calendar),
            ]),
            ConfigSection("Memories", [
                F("ENABLE_MEMORIES", title: "Memories", detail: "Models can remember things about a person between chats.", kind: .toggle),
                F("ENABLE_MEMORY_SYSTEM_CONTEXT", title: "Give memories to every chat",
                  detail: "A person's memories go into the system prompt of their chats.", kind: .toggle, when: F.whenOn("ENABLE_MEMORIES")),
            ]),
            ConfigSection("Automations", [
                F("ENABLE_AUTOMATIONS", title: "Automations", detail: "Chats that run on a schedule.", kind: .toggle),
                F("ENABLE_AUTOMATION_WEBHOOKS", title: "Start by webhook", detail: "An automation can be started by a call to its address.",
                  kind: .toggle, when: automations),
                F("AUTOMATION_MAX_COUNT", title: "Automations per person", kind: .integer(placeholder: "No limit"), empty: .string(""),
                  when: automations),
                F("AUTOMATION_MIN_INTERVAL", title: "Shortest interval", detail: "Seconds between two runs of one automation, at least.",
                  kind: .integer(placeholder: "No limit"), empty: .string(""), when: automations),
                F("AUTOMATION_MAX_CONCURRENT", title: "Runs at once", kind: .integer(placeholder: "No limit"), when: automations),
                F("AUTOMATION_CODE_TIMEOUT", title: "Code time limit",
                  detail: "Seconds a run's code may take. Emptying this keeps the current limit.", kind: .integer(placeholder: "30"),
                  when: automations),
            ]),
            ConfigSection("Skills", [
                F("ENABLE_SKILL_LAZY_LOADING", title: "Load skills when needed",
                  detail: "A model gets a short preview of each skill and reads the whole skill only when it uses it.", kind: .toggle),
                F("SKILL_PREVIEW_MAX_CHARS", title: "Preview length", detail: "Characters of a skill's preview.", kind: .integer(placeholder: "Default"),
                  when: F.whenOn("ENABLE_SKILL_LAZY_LOADING")),
                F("SKILL_CONTENT_MAX_CHARS", title: "Skill length limit", detail: "Characters of a skill a model gets.",
                  kind: .integer(placeholder: "Default")),
            ]),
            ConfigSection("Tools", [
                F("TOOL_OUTPUT_MAX_CHARS", title: "Tool answer limit", detail: "Characters of a tool's answer a model gets.",
                  kind: .integer(placeholder: "No limit")),
                F("ENABLE_TOOL_SANDBOX", title: "Run tools in a sandbox", detail: "A tool's code runs closed off from the server.", kind: .toggle),
                F("TOOL_SANDBOX_ENGINE", title: "Sandbox", kind: .choice([.init("monty", "Monty")]), when: F.whenOn("ENABLE_TOOL_SANDBOX")),
            ]),
        ])
    }()

    /// Single sign-on through an OpenID Connect provider.
    static let oauth: ConfigPage = {
        typealias F = ConfigField
        let on = F.whenOn("ENABLE_OAUTH")
        let roles = F.whenOn("ENABLE_OAUTH_ROLE_MANAGEMENT")
        let groups = F.whenOn("ENABLE_OAUTH_GROUP_MANAGEMENT")
        // Nothing is cleared by null here (the server skips nulls), so emptied fields save "".
        let none = JSONValue.string("")
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/auths/admin/config/oauth", post: "/api/v1/auths/admin/config/oauth",
                                                         answerOnly: ["status", "ENABLE_OAUTH_PERSISTENT_CONFIG"]), sections: [
            ConfigSection("Single sign-on", [
                F("ENABLE_OAUTH", title: "Single sign-on", detail: "People sign in with an account from your identity provider.", kind: .toggle),
            ]),
            ConfigSection("Provider", when: on, [
                F("OAUTH_PROVIDER_NAME", title: "Name", detail: "What the sign-in button calls it.", kind: .text(placeholder: "SSO"), empty: none),
                F("OPENID_PROVIDER_URL", title: "Discovery URL", detail: "The provider's OpenID configuration address.",
                  kind: .text(placeholder: "https://…/.well-known/openid-configuration"), empty: none),
                F("OAUTH_CLIENT_ID", title: "Client ID", kind: .text(), empty: none),
                F("OAUTH_CLIENT_SECRET", title: "Client secret", kind: .secret, empty: none),
                F("OPENID_REDIRECT_URI", title: "Redirect URL", detail: "Where the provider sends people back. Empty uses the server's own address.",
                  kind: .text(placeholder: "Automatic"), empty: none),
                F("OAUTH_SCOPES", title: "Scopes", detail: "Separated by spaces.", kind: .text(placeholder: "openid email profile"), empty: none),
            ]),
            ConfigSection("Sign-up and accounts", when: on, [
                F("ENABLE_OAUTH_SIGNUP", title: "Create accounts at first sign-in",
                  detail: "Somebody new to this server gets an account when they sign in through the provider.", kind: .toggle),
                F("OAUTH_MERGE_ACCOUNTS_BY_EMAIL", title: "Match accounts by email",
                  detail: "A sign-in joins the account here that has the same email. Use only with a provider that checks email addresses.",
                  kind: .toggle),
                F("OAUTH_AUTO_REDIRECT", title: "Go straight to the provider", detail: "Skips this server's sign-in page.", kind: .toggle),
                F("OAUTH_ALLOWED_DOMAINS", title: "Allowed email domains", detail: "Separated by commas. * allows any.",
                  kind: .text(placeholder: "*"), empty: none).keepingWhenEmptied(),
                F("OAUTH_UPDATE_NAME_ON_LOGIN", title: "Update the name at sign-in", kind: .toggle),
                F("OAUTH_UPDATE_EMAIL_ON_LOGIN", title: "Update the email at sign-in", kind: .toggle),
                F("OAUTH_UPDATE_PICTURE_ON_LOGIN", title: "Update the picture at sign-in", kind: .toggle),
            ]),
            ConfigSection("Roles", when: on, [
                F("ENABLE_OAUTH_ROLE_MANAGEMENT", title: "Take roles from the provider",
                  detail: "At each sign-in a person's role here follows the roles the provider gives them.", kind: .toggle),
                F("OAUTH_ROLES_CLAIM", title: "Roles claim", kind: .text(placeholder: "roles"), empty: none, when: roles),
                F("OAUTH_ALLOWED_ROLES", title: "Roles that may sign in", detail: "Separated by commas.", kind: .text(placeholder: "user, admin"),
                  empty: none, when: roles).keepingWhenEmptied(),
                F("OAUTH_ADMIN_ROLES", title: "Roles that are admins", detail: "Separated by commas.", kind: .text(placeholder: "admin"),
                  empty: none, when: roles),
            ]),
            ConfigSection("Groups", when: on, [
                F("ENABLE_OAUTH_GROUP_MANAGEMENT", title: "Take groups from the provider",
                  detail: "At each sign-in a person's groups here follow the groups the provider gives them.", kind: .toggle),
                F("OAUTH_GROUP_CLAIM", title: "Groups claim", kind: .text(placeholder: "groups"), empty: none, when: groups),
                F("ENABLE_OAUTH_GROUP_CREATION", title: "Create missing groups",
                  detail: "A group the provider names that isn't here yet is made.", kind: .toggle, when: groups),
                // The server also takes the text "members" here; then this switch stays out of the way.
                F("OAUTH_GROUP_DEFAULT_SHARE", title: "Allow sharing with new groups",
                  detail: "People can share things with a group made this way.", kind: .toggle,
                  when: { groups($0) && F.whenOn("ENABLE_OAUTH_GROUP_CREATION")($0) && $0.value(at: ["OAUTH_GROUP_DEFAULT_SHARE"])?.string == nil }),
                F("OAUTH_BLOCKED_GROUPS", title: "Blocked groups",
                  detail: "A JSON list of group names or patterns. Their members can't sign in.", kind: .text(placeholder: "[]"), empty: none),
            ]),
            ConfigSection("Claims", when: on, [
                F("OAUTH_EMAIL_CLAIM", title: "Email claim", kind: .text(placeholder: "email"), empty: none),
                F("OAUTH_USERNAME_CLAIM", title: "Name claim", kind: .text(placeholder: "name"), empty: none),
                F("OAUTH_PICTURE_CLAIM", title: "Picture claim", kind: .text(placeholder: "picture"), empty: none),
                F("OAUTH_SUB_CLAIM", title: "Subject claim", detail: "The claim that tells one person from another.",
                  kind: .text(placeholder: "sub"), empty: none),
                F("OAUTH_AUDIENCE", title: "Audience", detail: "Sent to the provider when asking for sign-in.", kind: .text(), empty: none),
            ]),
            ConfigSection("Advanced", when: on, [
                F("OAUTH_CODE_CHALLENGE_METHOD", title: "PKCE", detail: "Needed by providers that give no client secret.",
                  kind: .choice([.init("", "Off"), .init("S256", "S256")])),
                F("OAUTH_TOKEN_ENDPOINT_AUTH_METHOD", title: "Token endpoint sign-in",
                  detail: "How the server proves itself to the provider, if the provider needs one way.",
                  kind: .text(placeholder: "client_secret_basic"), empty: none),
                F("OPENID_END_SESSION_ENDPOINT", title: "Sign-out URL", detail: "For a provider whose discovery doesn't name one.",
                  kind: .text(placeholder: "From discovery"), empty: none),
                F("OAUTH_TIMEOUT", title: "Sign-in timeout", detail: "Seconds to wait for the provider.", kind: .integer(placeholder: "Default"),
                  empty: none),
                F("OAUTH_CLIENT_TIMEOUT", title: "Connection timeout", detail: "Seconds to wait when a tool connection signs in with OAuth.",
                  kind: .integer(placeholder: "Default"), empty: none),
                F("OAUTH_REFRESH_TOKEN_INCLUDE_SCOPE", title: "Send scopes when refreshing", detail: "Some providers need the scopes again.",
                  kind: .toggle),
            ]),
        ])
    }()

    /// LDAP on or off. The server reads this as `ENABLE_LDAP` but takes it back as `enable_ldap`.
    static let ldap: ConfigPage = {
        typealias F = ConfigField
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/auths/admin/config/ldap", post: "/api/v1/auths/admin/config/ldap",
                                                           postNames: ["ENABLE_LDAP": "enable_ldap"]), sections: [
            ConfigSection("LDAP", [
                F("ENABLE_LDAP", title: "LDAP sign-in", detail: "People sign in with their account from your directory.", kind: .toggle),
            ]),
        ])
    }()

    /// The directory LDAP sign-in asks.
    static let ldapServer: ConfigPage = {
        typealias F = ConfigField
        let tls = F.whenOn("use_tls")
        let groups = F.whenOn("enable_group_management")
        return ConfigPage(endpoint: ServerConfigEndpoint("/api/v1/auths/admin/config/ldap/server"), sections: [
            ConfigSection("Directory", [
                F("label", title: "Name", kind: .text(placeholder: "LDAP Server"), empty: .string("")),
                F("host", title: "Host", kind: .text(placeholder: "ldap.example.com"), empty: .string("")),
                F("port", title: "Port", kind: .integer(placeholder: "389")),
                F("app_dn", title: "Bind DN", detail: "The account the server looks people up with.",
                  kind: .text(placeholder: "cn=admin,dc=example,dc=com"), empty: .string("")),
                F("app_dn_password", title: "Bind password", kind: .secret, empty: .string("")),
            ]),
            ConfigSection("Finding people", [
                F("search_base", title: "Search base", kind: .text(placeholder: "ou=users,dc=example,dc=com"), empty: .string("")),
                F("search_filters", title: "Search filter", detail: "An LDAP filter that narrows who can sign in.",
                  kind: .text(placeholder: "None"), empty: .string("")),
                F("attribute_for_username", title: "User name attribute", kind: .text(placeholder: "uid"), empty: .string("")),
                F("attribute_for_mail", title: "Email attribute", kind: .text(placeholder: "mail"), empty: .string("")),
                F("default_email_domain", title: "Email domain", detail: "Makes an address for people whose entry has none.",
                  kind: .text(placeholder: "example.com"), empty: .string("")),
            ]),
            ConfigSection("Security", [
                F("use_tls", title: "Use TLS", kind: .toggle),
                F("validate_cert", title: "Check the certificate", kind: .toggle, when: tls),
                F("certificate_path", title: "CA certificate file", detail: "A path on the server.", kind: .text(placeholder: "System certificates"),
                  when: tls),
                F("ciphers", title: "Ciphers", kind: .text(placeholder: "ALL"), when: tls),
            ]),
            ConfigSection("Groups", [
                F("enable_group_management", title: "Take groups from the directory",
                  detail: "At each sign-in a person's groups here follow their groups in the directory.", kind: .toggle),
                F("attribute_for_groups", title: "Groups attribute", kind: .text(placeholder: "memberOf"), empty: .string(""), when: groups),
                F("enable_group_creation", title: "Create missing groups", kind: .toggle, when: groups),
            ]),
        ])
    }()
}
