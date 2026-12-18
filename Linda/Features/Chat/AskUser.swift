import SwiftUI

/// Questions a model or tool asks the person while a reply runs, as Open WebUI's AskUserCard shows them:
/// a socket `request:user_input` call, or an `ask_user` tool call the server saved as waiting.
struct AskUserPrompt: Hashable {
    struct Option: Hashable { var label: String; var description: String }
    struct Question: Identifiable, Hashable {
        var id: String
        var header: String
        var question: String
        var options: [Option]
        /// The question's own setting; nil takes the prompt's.
        var allowOther: Bool?
    }
    /// One answer as Open WebUI's AskUserCard sends it: an option picked, or text typed under Other.
    enum Answer: Hashable {
        case option(index: Int, label: String, description: String)
        case other(String)

        var json: JSONValue {
            switch self {
            case let .option(index, label, description):
                ["type": "option", "option_index": .number(Double(index)), "label": .string(label),
                 "description": .string(description)]
            case let .other(text):
                ["type": "other", "text": .string(text.trimmingCharacters(in: .whitespacesAndNewlines))]
            }
        }

        var isComplete: Bool {
            if case .other(let text) = self { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return true
        }
    }

    var questions: [Question]
    var allowOther: Bool
    /// After this long the card cancels itself, as the web app's does.
    var timeoutMs: Int?

    /// From a `request:user_input` call's data (`allow_other` defaults to true), or a saved `ask_user` call's
    /// arguments (where only an explicit false turns Other off).
    init(_ data: JSONValue, timeout: Bool = true) {
        questions = (data["questions"]?.array ?? []).enumerated().map { index, q in
            Question(id: q["id"]?.string ?? q["id"]?.int.map(String.init) ?? "q\(index)",
                     header: q["header"]?.string ?? "",
                     question: q["question"]?.string ?? "",
                     options: (q["options"]?.array ?? []).compactMap { option in
                         if let label = option.string { return Option(label: label, description: "") }
                         guard let label = option["label"]?.string else { return nil }
                         return Option(label: label, description: option["description"]?.string ?? "")
                     },
                     allowOther: q["allow_other"]?.bool)
        }
        allowOther = data["allow_other"]?.bool ?? true
        timeoutMs = timeout ? data["timeout_ms"]?.int.flatMap { $0 > 0 ? $0 : nil } : nil
    }

    /// The arguments of a saved `ask_user` call, which come as a JSON string or an object.
    static func arguments(of call: JSONValue) -> JSONValue {
        if let text = call["arguments"]?.string {
            return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .null
        }
        return call["arguments"] ?? .null
    }

    func allowsOther(_ question: Question) -> Bool { question.allowOther ?? allowOther }

    /// Whether every question has an answer (Other with some text).
    func isComplete(_ answers: [String: Answer]) -> Bool {
        !questions.isEmpty && questions.allSatisfy { answers[$0.id]?.isComplete == true }
    }

    /// The answers by question id, as the web sends them (Other's text trimmed); nil until complete.
    func answersObject(_ answers: [String: Answer]) -> JSONValue? {
        guard isComplete(answers) else { return nil }
        var object: [String: JSONValue] = [:]
        for question in questions { object[question.id] = answers[question.id]?.json }
        return .object(object)
    }

    /// The socket reply for answered questions: `{status: "answered", answers}`.
    func answeredReply(_ answers: [String: Answer]) -> JSONValue? {
        answersObject(answers).map { ["status": "answered", "answers": $0] }
    }

    /// The socket reply for Cancel, a timeout or a stopped reply.
    static let cancelledReply: JSONValue = ["status": "cancelled", "answers": [:]]
}

/// An MCP server asking for input (`request:elicitation`), as Open WebUI's ElicitationDialog shows it:
/// a form built from `requestedSchema`, or a link to open (`mode: url`).
struct ElicitationRequest: Hashable {
    struct Choice: Hashable { var value: String; var title: String }
    struct Field: Identifiable, Hashable {
        var id: String { name }
        var name: String
        var title: String
        var description: String?
        /// string, number, integer, boolean or array.
        var type: String
        var format: String?
        /// For an enum (or oneOf / anyOf), or an array's items.
        var choices: [Choice]
        var required: Bool
        var defaultValue: JSONValue?
        var minItems: Int?
        var maxItems: Int?
        var minimum: Double?
        var maximum: Double?
    }

    var serverName: String
    var message: String
    var url: String?
    var isURL: Bool
    var fields: [Field]

    init(_ data: JSONValue) {
        serverName = data["server_name"]?.string ?? "MCP server"
        message = data["message"]?.string ?? ""
        isURL = data["mode"]?.string == "url"
        url = data["url"]?.string
        let schema = data["requestedSchema"] ?? .null
        let required = Set((schema["required"]?.array ?? []).compactMap(\.string))
        fields = (schema["properties"]?.object ?? [:]).sorted { $0.key < $1.key }.map { name, field in
            let isArray = field["type"]?.string == "array"
            return Field(name: name, title: field["title"]?.string ?? name, description: field["description"]?.string,
                         type: field["type"]?.string ?? "string", format: field["format"]?.string,
                         choices: Self.choices(isArray ? field["items"] ?? .null : field),
                         required: required.contains(name), defaultValue: field["default"],
                         minItems: field["minItems"]?.int, maxItems: field["maxItems"]?.int,
                         minimum: field["minimum"]?.double, maximum: field["maximum"]?.double)
        }
    }

    /// The choices of an enum field (with `enumNames` as titles), or of `oneOf` / `anyOf` consts.
    static func choices(_ field: JSONValue) -> [Choice] {
        if let values = field["enum"]?.array {
            let names = field["enumNames"]?.array ?? []
            return values.enumerated().compactMap { index, value in
                guard let value = value.string else { return nil }
                return Choice(value: value, title: names.indices.contains(index) ? names[index].string ?? value : value)
            }
        }
        return (field["oneOf"]?.array ?? field["anyOf"]?.array ?? []).compactMap { option in
            guard let value = option["const"]?.string else { return nil }
            return Choice(value: value, title: option["title"]?.string ?? value)
        }
    }

    /// Whether Linda can show every field, as the web checks before drawing the form.
    var isSupported: Bool {
        fields.allSatisfy { field in
            field.type == "array" ? !field.choices.isEmpty : ["string", "number", "integer", "boolean"].contains(field.type)
        }
    }

    /// The fields' starting values: their defaults.
    var initialValues: [String: JSONValue] {
        var values: [String: JSONValue] = [:]
        for field in fields { if let value = field.defaultValue, !value.isNull { values[field.name] = value } }
        return values
    }

    /// What's wrong with the values, as the web checks before sending: an array outside its item counts,
    /// or a required field left empty. Nil when they can be sent.
    func problem(_ values: [String: JSONValue]) -> String? {
        for field in fields {
            let value = values[field.name]
            if field.required, value == nil || value?.string?.isEmpty == true { return "\(field.title): required" }
            if field.type == "array", let count = value?.array?.count,
               count < (field.minItems ?? 0) || count > (field.maxItems ?? .max) {
                return "\(field.title): Invalid value"
            }
        }
        return nil
    }

    /// The socket reply for Submit: `{action: "accept", content}` with the fields that have a value.
    func acceptReply(_ values: [String: JSONValue]) -> JSONValue {
        ["action": "accept", "content": .object(values.filter { !$0.value.isNull })]
    }

    /// Opening the link counts as accepting, as on the web.
    static let acceptURLReply: JSONValue = ["action": "accept"]
    static let declineReply: JSONValue = ["action": "decline"]
    static let cancelReply: JSONValue = ["action": "cancel"]

    /// A typed number as the field's JSON value (whole for an integer), nil when it isn't one.
    static func number(_ text: String, integer: Bool) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if integer { return Int(trimmed).map { .number(Double($0)) } }
        return Double(trimmed).map { .number($0) }
    }
}

// MARK: Views

/// The card for an ask-the-user prompt: one question at a time with its options (the first marked
/// Recommended), an Other field when allowed, and Cancel, Previous and Next or Submit, as the web shows it.
struct AskUserCard: View {
    @Environment(Look.self) private var look
    let prompt: AskUserPrompt
    let submit: ([String: AskUserPrompt.Answer]) -> Void
    let cancel: () -> Void
    @State private var answers: [String: AskUserPrompt.Answer] = [:]
    @State private var index = 0
    @State private var sent = false
    @FocusState private var otherFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if prompt.questions.indices.contains(index) {
                let question = prompt.questions[index]
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Image(systemName: "questionmark.bubble").foregroundStyle(Palette.secondaryText)
                        Text(question.header.isEmpty ? "Question" : question.header).font(look.uiFont.weight(.medium))
                            .foregroundStyle(Palette.text)
                        Spacer()
                        if prompt.questions.count > 1 {
                            Text("\(index + 1) of \(prompt.questions.count)").font(look.captionFont)
                                .foregroundStyle(Palette.secondaryText).monospacedDigit()
                        }
                    }
                    if !question.question.isEmpty {
                        Text(LocalizedStringKey(question.question)).font(look.captionFont)
                            .foregroundStyle(Palette.secondaryText).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { optionIndex, option in
                        optionRow(question, option, optionIndex)
                    }
                    if prompt.allowsOther(question) { otherRow(question) }
                }
                .id(question.id)
                .padding(.horizontal, 8).padding(.bottom, 10)
            }
            Divider()
            footer
        }
        .frame(maxWidth: 560, alignment: .leading)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .background {
            // esc cancels and ⌘↩ goes on from anywhere in the window while the question waits, as the hints say.
            if !sent {
                Button("Cancel", action: cancelNow).keyboardShortcut(.cancelAction).hidden()
                Button("Go On", action: goOn).keyboardShortcut(.return, modifiers: .command).disabled(!canGoOn).hidden()
            }
        }
        .uiTestContainer("askUser.card")
    }

    /// Cancel and Previous on the left, the main action (Next, or Submit on the last question) on the right,
    /// with their keys on the Mac, as in the editors' palettes.
    private var footer: some View {
        HStack(spacing: 16) {
            #if os(macOS)
            KeyHint("Cancel", ["esc"], action: cancelNow).uiTestID("askUser.cancel")
            #else
            Button("Cancel", action: cancelNow).buttonStyle(HoverButtonStyle()).font(look.captionFont)
                .foregroundStyle(Palette.secondaryText).uiTestID("askUser.cancel")
            #endif
            if prompt.questions.count > 1 {
                Button("Previous") { index -= 1 }
                    .buttonStyle(HoverButtonStyle()).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .disabled(index == 0).opacity(index == 0 ? 0.4 : 1)
                    .uiTestID("askUser.previous")
            }
            Spacer()
            #if os(macOS)
            HStack(spacing: 3) {
                ForEach(["⌘", "↩"], id: \.self) { key in
                    Text(key).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.composerBorder))
                }
            }
            #endif
            Button(isLast ? "Submit" : "Next", action: goOn)
                .buttonStyle(PrimaryPillStyle())
                .disabled(!canGoOn)
                .uiTestID(isLast ? "askUser.submit" : "askUser.next")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .disabled(sent)
    }

    private var isLast: Bool { index >= prompt.questions.count - 1 }
    private var canGoOn: Bool { !sent && (isLast ? prompt.isComplete(answers) : true) }

    private func goOn() {
        guard canGoOn else { return }
        if isLast { finish(answers) } else { index += 1 }
    }

    private func cancelNow() {
        guard !sent else { return }
        sent = true
        cancel()
    }

    /// An option as a palette row: its label, its description in gray, and a check when picked.
    private func optionRow(_ question: AskUserPrompt.Question, _ option: AskUserPrompt.Option, _ optionIndex: Int) -> some View {
        let picked: Bool = {
            if case .option(let i, _, _) = answers[question.id] { return i == optionIndex }
            return false
        }()
        return Button {
            var next = answers
            next[question.id] = .option(index: optionIndex, label: option.label, description: option.description)
            answers = next
            advance(next)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14)).foregroundStyle(picked ? Palette.text : Palette.secondaryText)
                    .frame(width: 18)
                Text(option.label).foregroundStyle(Palette.text).fontWeight(picked ? .medium : .regular)
                if !option.description.isEmpty {
                    Text(option.description).foregroundStyle(Palette.secondaryText).lineLimit(1).truncationMode(.tail)
                        .help(option.description)
                }
                Spacer(minLength: 6)
                if optionIndex == 0 {
                    Text("Recommended").font(.system(size: 10)).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Palette.text.opacity(0.06), in: Capsule())
                }
            }
            .font(look.labelFont)
            .padding(.horizontal, 8)
            .frame(minHeight: 34)
            .background(picked ? Palette.text.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHoverButtonStyle())
        .disabled(sent)
    }

    private func otherRow(_ question: AskUserPrompt.Question) -> some View {
        let text = Binding<String>(
            get: { if case .other(let t) = answers[question.id] { return t }; return "" },
            set: { answers[question.id] = .other($0) })
        let picked: Bool = { if case .other = answers[question.id] { return true }; return false }()
        return HStack(spacing: 10) {
            Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 14)).foregroundStyle(picked ? Palette.text : Palette.secondaryText)
                .frame(width: 18)
            Text("Other").foregroundStyle(Palette.text).fontWeight(picked ? .medium : .regular)
            TextField("Type your answer", text: text)
                .textFieldStyle(.plain)
                .focused($otherFocused)
                .onSubmit { advance(answers) }
        }
        .font(look.labelFont)
        .padding(.horizontal, 8)
        .frame(minHeight: 32)
        .background(picked ? Palette.text.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onChange(of: otherFocused) { _, focused in
            if focused, !picked { answers[question.id] = .other("") }
        }
        .disabled(sent)
    }

    /// The next question, or Submit once the last is answered, as picking an option does on the web.
    private func advance(_ selected: [String: AskUserPrompt.Answer]) {
        if index < prompt.questions.count - 1 { index += 1 }
        else if prompt.isComplete(selected) { finish(selected) }
    }

    private func finish(_ selected: [String: AskUserPrompt.Answer]) {
        guard prompt.isComplete(selected), !sent else { return }
        sent = true
        submit(selected)
    }
}

/// The card for an MCP server's request: its message, then a form (or a link), with Cancel, Decline
/// and Submit, as Open WebUI's ElicitationDialog offers them.
struct ElicitationCard: View {
    @Environment(Look.self) private var look
    @Environment(\.openURL) private var openURL
    let request: ElicitationRequest
    let reply: (JSONValue) -> Void
    @State private var values: [String: JSONValue] = [:]
    @State private var texts: [String: String] = [:]
    @State private var problem: String?
    @State private var sent = false

    /// Drawn as the ask-the-user card is: a medium-weight title beside a gray icon with the server's message in
    /// small gray type, the form or link, and a hairline footer with Cancel (esc) and Decline on the left and the
    /// ⌘↩ keys beside a black pill Submit (or Open Link) on the right.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: request.isURL ? "link" : "server.rack").foregroundStyle(Palette.secondaryText)
                    Text(request.serverName).font(look.uiFont.weight(.medium)).foregroundStyle(Palette.text)
                    Spacer()
                }
                if !request.message.isEmpty {
                    Text(request.message).font(look.captionFont).foregroundStyle(Palette.secondaryText).textSelection(.enabled)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            VStack(alignment: .leading, spacing: 12) {
                if request.isURL {
                    if let link {
                        Text(link.absoluteString).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                            .lineLimit(2).textSelection(.enabled)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.text.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                } else if request.isSupported {
                    ForEach(request.fields) { field in fieldView(field) }
                } else {
                    Text("Linda can't show this form.").font(look.captionFont).foregroundStyle(.red)
                }
                if let problem {
                    Text(problem).font(look.captionFont).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            footer
        }
        .frame(maxWidth: 560, alignment: .leading)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .background {
            // esc cancels and ⌘↩ submits from anywhere in the window while the form waits, as the hints say.
            if !sent {
                Button("Cancel") { send(ElicitationRequest.cancelReply) }.keyboardShortcut(.cancelAction).hidden()
                Button("Submit", action: primary).keyboardShortcut(.return, modifiers: .command).disabled(!canSubmit).hidden()
            }
        }
        .onAppear {
            values = request.initialValues
            for (name, value) in values {
                texts[name] = value.string ?? value.double.map { $0.rounded() == $0 ? String(Int($0)) : String($0) }
            }
        }
        .uiTestContainer("elicitation.card")
    }

    /// The link a URL request opens, when it's one Linda opens outside.
    private var link: URL? {
        guard let text = request.url, let url = URL(string: text), MessageRow.opensExternally(url) else { return nil }
        return url
    }

    private var canSubmit: Bool { !sent && (request.isURL ? link != nil : request.isSupported) }

    /// Submit the form, or open the link and say it was accepted.
    private func primary() {
        if request.isURL {
            guard let link else { return }
            openURL(link)
            send(ElicitationRequest.acceptURLReply)
        } else {
            submit()
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            #if os(macOS)
            KeyHint("Cancel", ["esc"]) { send(ElicitationRequest.cancelReply) }.uiTestID("elicitation.cancel")
            #else
            Button("Cancel") { send(ElicitationRequest.cancelReply) }.buttonStyle(HoverButtonStyle()).font(look.captionFont)
                .foregroundStyle(Palette.secondaryText).uiTestID("elicitation.cancel")
            #endif
            Button("Decline") { send(ElicitationRequest.declineReply) }
                .buttonStyle(HoverButtonStyle()).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                .uiTestID("elicitation.decline")
            Spacer()
            if canSubmit || !sent {
                #if os(macOS)
                HStack(spacing: 3) {
                    ForEach(["⌘", "↩"], id: \.self) { key in
                        Text(key).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondaryText)
                            .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.composerBorder))
                    }
                }
                #endif
                Button(request.isURL ? "Open Link" : "Submit", action: primary)
                    .buttonStyle(PrimaryPillStyle())
                    .disabled(!canSubmit)
                    .uiTestID("elicitation.submit")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .disabled(sent)
    }

    @ViewBuilder private func fieldView(_ field: ElicitationRequest.Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(field.title).font(look.captionFont.weight(.medium)).foregroundStyle(Palette.text)
                if field.required { Text("· required").font(look.captionFont).foregroundStyle(Palette.secondaryText) }
            }
            if let description = field.description, !description.isEmpty {
                Text(description).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            }
            switch field.type {
            case "array":
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(field.choices, id: \.value) { choice in
                        let picked = values[field.name]?.array?.contains(.string(choice.value)) == true
                        Toggle(choice.title, isOn: Binding(get: { picked }, set: { on in
                            var list = values[field.name]?.array ?? []
                            list.removeAll { $0 == .string(choice.value) }
                            if on { list.append(.string(choice.value)) }
                            values[field.name] = .array(list)
                        }))
                        .toggleStyle(.checkbox)
                        .font(look.labelFont)
                    }
                }
            case "boolean":
                Picker(field.title, selection: Binding(get: { values[field.name]?.bool }, set: { values[field.name] = $0.map(JSONValue.bool) })) {
                    Text("Select an option").tag(Bool?.none)
                    Text("Yes").tag(Bool?.some(true))
                    Text("No").tag(Bool?.some(false))
                }
                .labelsHidden()
            case _ where !field.choices.isEmpty:
                Picker(field.title, selection: Binding(get: { values[field.name]?.string }, set: { values[field.name] = $0.map(JSONValue.string) })) {
                    Text("Select an option").tag(String?.none)
                    ForEach(field.choices, id: \.value) { Text($0.title).tag(String?.some($0.value)) }
                }
                .labelsHidden()
            default:
                TextField(field.format == "date-time" ? "YYYY-MM-DDTHH:mm:ssZ" : "", text: Binding(
                    get: { texts[field.name] ?? "" },
                    set: { text in
                        texts[field.name] = text
                        if field.type == "number" || field.type == "integer" {
                            values[field.name] = text.isEmpty ? nil : ElicitationRequest.number(text, integer: field.type == "integer")
                        } else {
                            values[field.name] = text.isEmpty ? nil : .string(text)
                        }
                    }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
            }
        }
    }

    private func submit() {
        if let problem = request.problem(values) { self.problem = problem; return }
        send(request.acceptReply(values))
    }

    private func send(_ value: JSONValue) {
        guard !sent else { return }
        sent = true
        reply(value)
    }
}

#if os(iOS)
private extension ToggleStyle where Self == DefaultToggleStyle {
    /// iOS has no checkbox; a switch stands in.
    static var checkbox: DefaultToggleStyle { .automatic }
}
#endif
