import SwiftUI

/// One step of a reply's reasoning chain (a thought, a tool call or a code run), described in plain words:
/// a gray verb ("Searched the web", "Read crusoe.ai") and its target.
struct ChainStep: Identifiable {
    enum Detail {
        case text(String)
        case links([(title: String, url: URL)])
        case code(code: String, language: String?, output: String?)
    }

    let id: Int
    var verb: String
    var target: String = ""
    var link: URL?
    var detail: Detail?
    var running = false
    /// The present tense, for the summary line while the step runs ("Searching the web").
    var activeVerb: String
    /// The phrase this step adds to the collapsed summary ("searched the web", "read a page").
    var phrase: Phrase

    struct Phrase: Hashable {
        var singular: String
        var plural: String
        func text(_ count: Int) -> String { count == 1 ? singular : plural.replacingOccurrences(of: "#", with: "\(count)") }
    }

    /// Steps for a reply's output items; tool outputs are folded into their calls, and thinking that
    /// comes in several blocks in a row reads as one thought.
    static func steps(_ items: [JSONValue]) -> [ChainStep] {
        var steps: [ChainStep] = []
        var lastWasThought = false
        for (index, item) in items.enumerated() {
            switch item["type"]?.string {
            case "reasoning":
                guard let step = thought(item, id: index) else { continue }
                if lastWasThought, let previous = steps.last {
                    steps[steps.count - 1] = previous.joined(with: step)
                } else {
                    steps.append(step)
                }
                lastWasThought = true
            case "function_call", "tool":
                steps.append(tool(item, id: index, outputs: items))
                lastWasThought = false
            case "open_webui:code_interpreter":
                steps.append(code(item, id: index))
                lastWasThought = false
            case "message":
                // Text written between steps, in a folded reply's chain.
                if let step = said(item, id: index) { steps.append(step) }
                lastWasThought = false
            default:
                // A tool's output belongs to its call, so it doesn't break a run of thinking.
                if item["type"]?.string != "function_call_output" { lastWasThought = false }
            }
        }
        return steps
    }

    /// Two thoughts in a row as one: the texts one after the other, running while the later one is.
    private func joined(with next: ChainStep) -> ChainStep {
        var step = self
        let texts = [self, next].compactMap { s -> String? in
            if case .text(let text) = s.detail { return text }
            return nil
        }
        step.detail = texts.isEmpty ? nil : .text(texts.joined(separator: "\n\n"))
        step.running = next.running
        step.verb = next.running ? "Thinking" : "Thought"
        if step.target.isEmpty { step.target = next.target }
        return step
    }

    private static func thought(_ item: JSONValue, id: Int) -> ChainStep? {
        let text = ((item["content"]?.array ?? []) + (item["summary"]?.array ?? []))
            .compactMap { $0["text"]?.string }.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let running = item["status"]?.string == "in_progress"
        guard !text.isEmpty || running else { return nil }
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return ChainStep(id: id, verb: running ? "Thinking" : "Thought", target: first.trimmingCharacters(in: CharacterSet(charactersIn: "*# ")),
                         detail: text.isEmpty ? nil : .text(text), running: running, activeVerb: "Thinking",
                         phrase: Phrase(singular: "thought", plural: "thought"))
    }

    private static func said(_ item: JSONValue, id: Int) -> ChainStep? {
        let text = (item["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return ChainStep(id: id, verb: "Wrote", target: first.trimmingCharacters(in: CharacterSet(charactersIn: "*# ")),
                         detail: .text(text), activeVerb: "Writing", phrase: Phrase(singular: "wrote", plural: "wrote"))
    }

    private static func code(_ item: JSONValue, id: Int) -> ChainStep {
        let output = item["output"]
        let text = output?.string ?? [output?["stdout"]?.string, output?["result"]?.string, output?["stderr"]?.string]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        let language = item["lang"]?.string ?? "python"
        let running = item["status"]?.string == "in_progress"
        return ChainStep(id: id, verb: running ? "Running code" : "Ran code", target: language,
                         detail: .code(code: item["code"]?.string ?? "", language: language, output: text.isEmpty ? nil : text),
                         running: running, activeVerb: "Running code", phrase: Phrase(singular: "ran code", plural: "ran code # times"))
    }

    private static func tool(_ item: JSONValue, id: Int, outputs: [JSONValue]) -> ChainStep {
        let name = item["name"]?.string ?? "tool"
        let args = SubAgent.json(item["arguments"])
        let output = SubAgent.output(for: item, in: outputs)
        let running = item["status"]?.string == "in_progress"
        // An id says nothing to a reader: use the title the tool returned instead, when there is one.
        var target = Self.target(args)
        if UUID(uuidString: target) != nil || target.range(of: #"^[0-9a-f-]{20,}$"#, options: .regularExpression) != nil {
            target = output.flatMap { SubAgent.json(.string($0))?["title"]?.string } ?? ""
        }
        let key = name.lowercased()

        func step(_ verb: String, _ active: String, _ phrase: Phrase, target: String = target, link: URL? = nil, detail: Detail? = nil) -> ChainStep {
            ChainStep(id: id, verb: verb, target: target, link: link, detail: detail ?? output.map { .text($0) },
                      running: running, activeVerb: active, phrase: phrase)
        }

        switch true {
        case key.contains("search_web") || key.contains("web_search"):
            return step("Searched the web", "Searching the web", Phrase(singular: "searched the web", plural: "searched the web"),
                        detail: output.flatMap(Self.links).map { .links($0) } ?? output.map { .text($0) })
        case key.contains("fetch_url") || key.contains("read_url") || key.contains("open_url") || key.contains("web_fetch"):
            let url = args?["url"]?.string.flatMap(URL.init(string:))
            let host = url?.host()?.replacingOccurrences(of: "www.", with: "")
            return step(host.map { "Read \($0)" } ?? "Read a page", "Reading \(host ?? "a page")",
                        Phrase(singular: "read a page", plural: "read # pages"), target: url?.absoluteString ?? target, link: url, detail: .none)
        case key.contains("knowledge"):
            let reading = key.hasPrefix("view") || key.hasPrefix("get")
            return reading
                ? step("Read a file", "Reading a file", Phrase(singular: "read a file", plural: "read # files"))
                : step("Searched knowledge", "Searching knowledge", Phrase(singular: "searched knowledge", plural: "searched knowledge"))
        case key.contains("chat"):
            return key.hasPrefix("view") || key.hasPrefix("get")
                ? step("Read a past chat", "Reading a past chat", Phrase(singular: "read a past chat", plural: "read # past chats"))
                : step("Searched past chats", "Searching past chats", Phrase(singular: "searched past chats", plural: "searched past chats"))
        case key.contains("note"):
            if key.hasPrefix("search") || key.hasPrefix("list") {
                return step("Searched notes", "Searching notes", Phrase(singular: "searched notes", plural: "searched notes"))
            }
            if key.hasPrefix("view") || key.hasPrefix("get") || key.hasPrefix("read") {
                return step("Read a note", "Reading a note", Phrase(singular: "read a note", plural: "read # notes"))
            }
            return step("Edited a note", "Editing a note", Phrase(singular: "edited a note", plural: "edited # notes"))
        case key.contains("memor"):
            if key.hasPrefix("add") || key.hasPrefix("save") || key.hasPrefix("create") {
                return step("Saved to memory", "Saving to memory", Phrase(singular: "saved to memory", plural: "saved to memory"))
            }
            if key.hasPrefix("replace") || key.hasPrefix("update") || key.hasPrefix("delete") {
                return step("Updated memory", "Updating memory", Phrase(singular: "updated memory", plural: "updated memory"))
            }
            return step("Read memory", "Reading memory", Phrase(singular: "read memory", plural: "read memory"))
        case key.contains("image"):
            return key.hasPrefix("edit")
                ? step("Edited an image", "Editing an image", Phrase(singular: "edited an image", plural: "edited # images"))
                : step("Made an image", "Making an image", Phrase(singular: "made an image", plural: "made # images"))
        default:
            let title = PendingQuestion.toolTitle(name)
            return step("Used \(title)", "Using \(title)", Phrase(singular: "used a tool", plural: "used # tools"),
                        detail: [args.flatMap(PendingQuestion.pretty), output].compactMap { $0 }.joined(separator: "\n\n").nilIfEmpty.map { .text($0) })
        }
    }

    /// The argument that says what a tool acted on: a query, a URL, a title.
    private static func target(_ args: JSONValue?) -> String {
        guard let object = args?.object else { return args?.string ?? "" }
        for key in ["query", "queries", "q", "search", "url", "title", "name", "content", "prompt", "chat_id", "id"] {
            if let text = object[key]?.string, !text.isEmpty { return text }
            if let list = object[key]?.array?.compactMap(\.string), !list.isEmpty { return list.joined(separator: ", ") }
        }
        return object.values.compactMap(\.string).first ?? ""
    }

    /// Search results as links, when the output is a JSON list of them.
    private static func links(_ output: String) -> [(title: String, url: URL)]? {
        guard let list = SubAgent.json(.string(output))?.array else { return nil }
        let links = list.compactMap { item -> (String, URL)? in
            guard let url = (item["link"]?.string ?? item["url"]?.string).flatMap(URL.init(string:)) else { return nil }
            return (item["title"]?.string ?? url.host() ?? url.absoluteString, url)
        }
        return links.isEmpty ? nil : links
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// The reasoning chain: one quiet line ("Searched the web ›") that opens
/// into a single bordered card with one row per step.
struct ReasoningChainView: View {
    @Environment(Look.self) private var look
    let items: [JSONValue]
    /// Set while the reply works: its current status ("Reading 10 pages…"), or empty when it has none.
    var live: String?
    /// The reply is paused on a question or an approval for the person: it reads as waiting, not working.
    var waiting = false
    @State private var expanded: Bool

    init(items: [JSONValue], live: String? = nil, waiting: Bool = false) {
        self.items = items
        self.live = live
        self.waiting = waiting
        let defaults = UserDefaults.standard
        _expanded = State(initialValue: defaults.bool(forKey: "look.expandDetails")
                          || (defaults.object(forKey: "look.collapseSteps") as? Bool == false))
        #if DEBUG
        // Screenshot hook: LINDA_CHAIN_OPEN opens every chain.
        if ProcessInfo.processInfo.environment["LINDA_CHAIN_OPEN"] != nil { _expanded = State(initialValue: true) }
        #endif
    }

    private var steps: [ChainStep] { ChainStep.steps(items) }

    private var summary: String {
        let steps = steps
        if waiting { return "Waiting for your answer" }
        if let live, !live.isEmpty { return live.hasSuffix("…") || live.hasSuffix("...") ? live : live + "…" }
        if let running = steps.last(where: \.running) { return running.activeVerb + "…" }
        if live != nil { return steps.isEmpty ? "Thinking…" : "Working…" }
        // Done: one short phrase, like "Searched the web": the last thing it did besides thinking.
        let actions = steps.filter { !["thought", "wrote"].contains($0.phrase.singular) }
        guard let last = actions.last else { return "Thought process" }
        let text = last.phrase.text(actions.filter { $0.phrase == last.phrase }.count)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    var body: some View {
        let steps = steps
        let working = !waiting && (live != nil || steps.contains(where: \.running))
        if !steps.isEmpty || live != nil || waiting {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        if working {
                            ProgressView().controlSize(.mini)
                                .frame(width: 12, height: 12)
                        } else if waiting {
                            Image(systemName: "hourglass").font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                                .frame(width: 12, height: 12)
                        }
                        Text(summary)
                            .lineLimit(1).truncationMode(.tail)
                            .modifier(Shimmer(active: working))
                        if !steps.isEmpty {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .medium))
                                .rotationEffect(.degrees(expanded ? 0 : -90))
                        }
                    }
                    // Body size, like the reply text under it.
                    .font(Look.font(look.bodySize, weight: Look.textWeight))
                }
                .buttonStyle(SummaryButtonStyle())
                .disabled(steps.isEmpty)

                if expanded && !steps.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                            if index > 0 { Divider().overlay(Palette.hairline) }
                            if SubAgent.isCall(items[step.id]) {
                                SubAgentCallView(item: items[step.id], result: SubAgent.output(for: items[step.id], in: items), replyModel: nil)
                                    .padding(10)
                            } else {
                                ChainRow(step: step)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The summary line: secondary text that turns primary on hover.
private struct SummaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HoverText(configuration: configuration) }

    private struct HoverText: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(hovering || configuration.isPressed ? Palette.text : Palette.secondaryText)
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// One row of the card: gray verb, then the target; rows with more to show open in place.
private struct ChainRow: View {
    @Environment(Look.self) private var look
    let step: ChainStep
    @State private var open = UserDefaults.standard.bool(forKey: "look.expandDetails")
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if step.detail != nil {
                Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: { line }
                    .buttonStyle(.plain)
                    .background(Palette.text.opacity(hovering ? 0.05 : 0))
                    .onHover { hovering = $0 }
                    .animation(.easeOut(duration: 0.12), value: hovering)
            } else {
                line
            }
            if open, let detail = step.detail {
                DetailView(detail: detail)
                    .padding(.horizontal, 16).padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
    }

    private var line: some View {
        HStack(spacing: 10) {
            Text(step.verb)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize()
                .modifier(Shimmer(active: step.running))
            if let link = step.link {
                ChainLink(title: step.target, url: link)
            } else if !step.target.isEmpty {
                Text(step.target)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if step.detail != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
        }
        .font(look.labelFont)
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

/// An underlined link that brightens on hover.
private struct ChainLink: View {
    let title: String
    let url: URL
    @State private var hovering = false

    var body: some View {
        Link(destination: url) {
            Text(title)
                .underline()
                .foregroundStyle(hovering ? Palette.text : Palette.text.opacity(0.85))
                .lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        #if os(macOS)
        .pointerStyle(.link)
        #endif
        .help(url.absoluteString)
    }
}

private struct DetailView: View {
    @Environment(Look.self) private var look
    let detail: ChainStep.Detail

    var body: some View {
        switch detail {
        case .text(let text):
            ScrollView {
                Text(String(text.prefix(6000)))
                    .font(look.labelFont)
                    .foregroundStyle(Palette.secondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
            .fixedSize(horizontal: false, vertical: true)
        case .links(let links):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(links.prefix(12).enumerated()), id: \.offset) { _, link in
                    HStack(spacing: 8) {
                        ChainLink(title: link.title, url: link.url)
                        Spacer(minLength: 8)
                        Text(link.url.host()?.replacingOccurrences(of: "www.", with: "") ?? "")
                            .foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                    }
                    .font(look.labelFont)
                }
            }
        case .code(let code, let language, let output):
            VStack(alignment: .leading, spacing: 8) {
                if !code.isEmpty { CodeBlock(code: code, language: language) }
                if let output {
                    Text(output)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(Palette.secondaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// A soft highlight that sweeps across text while a step runs.
private struct Shimmer: ViewModifier {
    let active: Bool
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if active {
            content
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Palette.text.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: phase * geo.size.width * 1.6)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
                .onAppear {
                    phase = -0.6
                    withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
                }
        } else {
            content
        }
    }
}
