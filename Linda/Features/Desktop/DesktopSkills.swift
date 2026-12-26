import Foundation

/// A short note on doing one kind of thing on the Mac: what his timed runs showed works in an app, in the
/// steps of the Linda Computer Use tool. A skill is advice. What must not happen (a file picked by hand, a save
/// over a file that is there) is refused by Linda itself, whatever a note says.
///
/// They live in Linda and not on the server: they are written in this build's steps, so they change with it,
/// and Linda can hand the model the one a task needs with the request, where a skill of Open WebUI's that
/// the model loads by itself costs a request of its own, about seven seconds with his model.
nonisolated struct DesktopSkill: Equatable, Sendable {
    let id: String
    let title: String
    /// The apps it is about, by name and by bundle id, in small letters.
    let apps: [String]
    /// Words of a task that call for it.
    let words: [String]
    let text: String

    static let mac: [DesktopSkill] = [files, mail, word, safari, calculator]

    static let files = DesktopSkill(id: "files", title: "Files", apps: [], words: ["save", "saved", "attach", "attachment", "file", "files", "folder", "document", "export", "upload"], text: """
        - Save: {"keys": ["cmd", "s"]}, then {"file": "~/Documents/Name.ext"}, in the same call. The answer gives the whole path it saved to: use exactly that path when you need the file again.
        - An existing file opens in an app with no dialog: {"app": "TextEdit", "open": "~/Documents/Notes.txt"}.
        - In an open dialog only the {"file"} step chooses a file. The person's folders are ~/Documents, ~/Desktop and ~/Downloads. If you don't know where a file is, ask the person; never guess a path.
        """)

    static let mail = DesktopSkill(id: "mail", title: "Mail", apps: ["mail", "com.apple.mail"], words: ["mail", "email", "emails", "e-mail", "inbox"], text: """
        - A new message with a file attached, all in one call: {"app": "Mail"}, {"keys": ["cmd", "n"]}, {"menu": ["File", "Attach Files…"]}, {"file": "~/Documents/Report.docx"}, {"type": {"name": "To:", "value": "name@example.com"}}, {"key": "enter"}, {"type": {"name": "Subject:", "value": "..."}}. Without a file, leave out the menu and file steps.
        - For the message's text: {"click": {"name": "message body"}}, {"type": "..."}.
        - Before sending, read the answer's view: under "To:" only the addresses the person gave, and in the message body a button named after the file, like (Report.docx, 14 KB). Send only then, once, with {"click": {"name": "Send"}}. If either is missing, do not send; say what is missing.
        """)

    static let word = DesktopSkill(id: "word", title: "Microsoft Word", apps: ["microsoft word", "word", "com.microsoft.word"], words: ["word", "docx"], text: """
        - A new document: {"app": "Microsoft Word"}, {"keys": ["cmd", "n"]}, {"type": "the whole text, with \\n between paragraphs"}. Type all of it in one step.
        - Save it in the same call: {"keys": ["cmd", "shift", "s"]}, then {"file": "~/Documents/Name.docx"}. If Word shows its own sheet with a button "On My Mac" instead, click that button and give the {"file"} step again.
        - An existing document: {"app": "Microsoft Word", "open": "~/Documents/Report.docx"}.
        """)

    static let safari = DesktopSkill(id: "safari", title: "Safari", apps: ["safari", "com.apple.safari"], words: ["safari", "website", "webpage", "browser", "web", "online", "url", "link"], text: """
        - A page in a window of its own: {"app": "Safari"}, {"keys": ["cmd", "n"]}, {"open": "https://example.com/page"}. Don't use the person's open tabs.
        - To read something off a page ask for it by its words: cua_computer(query="price|total"). A whole page is long; a screenshot is only for pictures.
        - To look something up, open the address of a search directly: {"open": "https://duckduckgo.com/?q=your+words"}.
        """)

    static let calculator = DesktopSkill(id: "calculator", title: "Calculator", apps: ["calculator", "com.apple.calculator"], words: ["calculator", "calculate"], text: """
        - Type the whole sum and end with "=": {"app": "Calculator"}, {"type": "1234*56="}. Use * and / for times and divided by.
        - Take the result with {"menu": ["Edit", "Copy"]} and paste it where it goes with {"keys": ["cmd", "v"]}, in the same call. The display writes 69104 as 69,104, and {"expect": ...} takes either.
        """)

    /// The skills a task's words call for, in the order of the list, at most four.
    static func matching(_ task: String) -> [DesktopSkill] {
        let said = Set(task.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init))
        let lowered = task.lowercased()
        return Array(mac.filter { skill in
            skill.words.contains { said.contains($0) } || skill.apps.contains { $0.contains(" ") && lowered.contains($0) }
        }.prefix(4))
    }

    /// The skill for an app a step chooses, by the name or bundle id the model gave.
    static func about(app name: String) -> DesktopSkill? {
        let wanted = name.lowercased().trimmingCharacters(in: .whitespaces)
        return mac.first { $0.apps.contains(wanted) }
    }

    /// What the guide says of skills for one task: the notes its words call for, and that the others come
    /// with the answer of the call that first chooses their app.
    static func guide(for task: String) -> String {
        let chosen = matching(task)
        var text = chosen.isEmpty ? "" : "Notes for this task, from what worked on this Mac before. Follow them where they apply:\n"
            + chosen.map { "\($0.title):\n\($0.text)" }.joined(separator: "\n")
        let rest = mac.filter { skill in !skill.apps.isEmpty && !chosen.contains(skill) }.map(\.title)
        if !rest.isEmpty {
            text += (text.isEmpty ? "" : "\n") + "Linda has such notes for \(rest.joined(separator: ", ")) too: they come with the answer of the call that first chooses that app."
        }
        return text
    }

    /// As a call's answer carries it, once in a reply.
    var note: String { "Notes for \(title), from what worked on this Mac before (given once):\n\(text)" }

    // MARK: What the guide already gave

    private static let lock = NSLock()
    nonisolated(unsafe) private static var given: Set<String> = []

    /// The skills the guide of the request under way carries, so that no answer repeats them.
    static var told: Set<String> {
        get { lock.withLock { given } }
        set { lock.withLock { given = newValue } }
    }
}
