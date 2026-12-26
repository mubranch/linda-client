import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One composer's `/` and `$` picker: which row is highlighted, whether Escape closed it, and a picked
/// prompt waiting for its input variables. The list itself comes from the text, `AppModel.prompts` and
/// `AppModel.skills`.
@Observable
final class SlashCommandMenu {
    /// A picked prompt whose `{{variables}}` are being asked for.
    struct Pending: Identifiable {
        let id = UUID()
        var content: String
        var variables: [PromptVariable]
    }

    var highlighted = 0
    /// The `/word` or `$word` Escape closed the list for; it stays closed until the word changes.
    var dismissed: String?
    var pending: Pending?

    /// What the picker shows for `text`: rows, one muted line (loading, nothing matches), or nothing.
    func listing(_ text: String, app: AppModel) -> SlashCommands.Listing {
        SlashCommands.listing(text: text, prompts: app.prompts, skills: app.skills, ready: app.commandsReady,
                              dismissed: dismissed)
    }

    /// The rows to pick from; empty while the picker is hidden or shows only a message, so Return sends.
    func matches(_ text: String, app: AppModel) -> [SlashItem] { listing(text, app: app).items }

    /// A prompt goes in place of the word, its system variables filled in (one with input variables
    /// waits for the form first); a skill takes the word away and joins the mentions.
    func pick(_ item: SlashItem, text: Binding<String>, mentions: Binding<[SkillMention]>, app: AppModel) {
        highlighted = 0
        switch item {
        case .skill(let skill):
            text.wrappedValue = SlashCommands.replacingToken(in: text.wrappedValue, with: "")
            if !mentions.wrappedValue.contains(where: { $0.id == skill.id }) {
                mentions.wrappedValue.append(SkillMention(id: skill.id, name: skill.name))
            }
        case .prompt(let prompt):
            let content = PromptContext.current(app: app, content: prompt.content).apply(to: prompt.content)
            let variables = PromptVariable.parse(content)
            if variables.isEmpty {
                text.wrappedValue = SlashCommands.replacingToken(in: text.wrappedValue, with: content)
            } else {
                // The list stays out of the way behind the form.
                dismissed = SlashCommands.token(in: text.wrappedValue).map(String.init)
                pending = Pending(content: content, variables: variables)
            }
        }
    }

    /// The picker's keys: Up and Down move, Return and Tab pick, Escape closes it until the word changes.
    enum Key { case up, down, pick, escape }

    /// Acts on a key for the picker over `text`; false when the key isn't the picker's to take (the list
    /// is hidden, or shows only a message and the key isn't Escape), so it goes on to the text field.
    func handle(_ key: Key, text: Binding<String>, mentions: Binding<[SkillMention]>, app: AppModel) -> Bool {
        let matches = matches(text.wrappedValue, app: app)
        switch key {
        case .up, .down:
            guard !matches.isEmpty else { return false }
            highlighted = min(max(highlighted + (key == .up ? -1 : 1), 0), matches.count - 1)
        case .pick:
            guard !matches.isEmpty else { return false }
            pick(matches[min(highlighted, matches.count - 1)], text: text, mentions: mentions, app: app)
        case .escape:
            guard listing(text.wrappedValue, app: app) != .hidden else { return false }
            dismissed = SlashCommands.token(in: text.wrappedValue).map(String.init)
        }
        return true
    }

    /// Inserts a pending prompt with the form's values.
    func finish(_ pending: Pending, values: [String: String], text: Binding<String>) {
        let content = PromptVariable.substitute(pending.content, values: values)
        text.wrappedValue = SlashCommands.replacingToken(in: text.wrappedValue, with: content)
        self.pending = nil
    }
}

extension PromptContext {
    /// The signed-in person, today and the clipboard; the clipboard is read only when the prompt uses it.
    static func current(app: AppModel, content: String) -> PromptContext {
        var context = PromptContext()
        if content.contains("{{CLIPBOARD}}") {
            #if os(macOS)
            context.clipboard = NSPasteboard.general.string(forType: .string)
            #else
            context.clipboard = UIPasteboard.general.string
            #endif
        }
        context.userName = app.user?.name
        context.userEmail = app.user?.email
        context.userRole = app.user?.role
        context.userLanguage = Locale.preferredLanguages.first
        context.userBio = app.user?.bio
        context.userGender = app.user?.gender
        context.userBirthDate = app.user?.dateOfBirth
        return context
    }
}

extension View {
    /// Keys for the `/` and `$` picker on its text field: Up and Down move, Return and Tab pick, Escape
    /// closes it until the word changes. While it shows only a message (loading, nothing matches) just
    /// Escape is taken, so Return still sends; while it's hidden every key is left alone.
    func slashCommandKeys(_ menu: SlashCommandMenu, text: Binding<String>, mentions: Binding<[SkillMention]>) -> some View {
        modifier(SlashCommandKeys(menu: menu, text: text, mentions: mentions))
    }

    /// The picker above this view (the composer box), the input variables form, and loading the prompts
    /// and skills when the picker opens. `showsList: false` leaves the list for the caller to place.
    func slashCommandMenu(_ menu: SlashCommandMenu, text: Binding<String>, mentions: Binding<[SkillMention]>,
                          focus: Binding<Bool>, showsList: Bool = true) -> some View {
        modifier(SlashCommandPopup(menu: menu, text: text, mentions: mentions, focus: focus, showsList: showsList))
    }
}

private struct SlashCommandKeys: ViewModifier {
    @Environment(AppModel.self) private var app
    let menu: SlashCommandMenu
    @Binding var text: String
    @Binding var mentions: [SkillMention]

    func body(content: Content) -> some View {
        content
            .onKeyPress(.upArrow) { handle(.up) }
            .onKeyPress(.downArrow) { handle(.down) }
            .onKeyPress(.return, phases: .down) { press in press.modifiers.isEmpty ? pick() : .ignored }
            .onKeyPress(.tab, phases: .down) { press in press.modifiers.isEmpty ? pick() : .ignored }
            .onKeyPress(.escape) { handle(.escape) }
    }

    private func handle(_ key: SlashCommandMenu.Key) -> KeyPress.Result {
        menu.handle(key, text: $text, mentions: $mentions, app: app) ? .handled : .ignored
    }

    private func pick() -> KeyPress.Result {
        #if os(macOS)
        // Return that confirms an input method's marked text (Japanese, Chinese, Korean) is left to it.
        if !menu.matches(text, app: app).isEmpty, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
           editor.hasMarkedText() { return .ignored }
        #endif
        return handle(.pick)
    }
}

private struct SlashCommandPopup: ViewModifier {
    @Environment(AppModel.self) private var app
    @Bindable var menu: SlashCommandMenu
    @Binding var text: String
    @Binding var mentions: [SkillMention]
    @Binding var focus: Bool
    var showsList: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if showsList {
                    SlashCommandList(menu: menu, text: $text, mentions: $mentions)
                        // Its bottom 6 pt above the box; the composer's own layout doesn't change.
                        .alignmentGuide(.top) { $0[.bottom] + 6 }
                }
            }
            .onChange(of: SlashCommands.token(in: text).map(String.init)) { old, new in
                menu.highlighted = 0
                if new != menu.dismissed { menu.dismissed = nil }
                // Loaded on opening (at most once a minute), so new prompts and skills show up without a refresh.
                if old == nil, new != nil { Task { await app.loadCommandsIfStale() } }
            }
            .sheet(item: $menu.pending) { pending in
                PromptVariablesForm(pending: pending) { values in
                    menu.finish(pending, values: values, text: $text)
                    focus = true
                } cancel: {
                    menu.pending = nil
                    focus = true
                }
            }
    }
}

/// The prompts and skills matching the `/word` (skills alone for `$word`) being typed. Tapping a row
/// picks it; at most six rows show, the rest scroll. With nothing to pick, one muted line says why.
struct SlashCommandList: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let menu: SlashCommandMenu
    @Binding var text: String
    @Binding var mentions: [SkillMention]

    private static let rowHeight: CGFloat = 46
    private static let visibleRows = 6

    var body: some View {
        switch menu.listing(text, app: app) {
        case .hidden:
            EmptyView()
        case .message(let message):
            HStack(spacing: 12) {
                Text(message)
                    .font(look.captionFont)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(message)
                // Nothing saved at all: a way to the page that adds them.
                if let place = emptyPlace {
                    Button(place == .skills ? "Add Skills…" : "Add Prompts…") {
                        text = SlashCommands.replacingToken(in: text, with: "")
                        app.openWorkspace(place)
                    }
                    .font(look.captionFont)
                    .buttonStyle(HoverButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
            .padding(.vertical, 6)
            .modifier(SlashListChrome())
        case .items(let matches):
            let highlighted = min(menu.highlighted, matches.count - 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.offset) { index, item in
                            SlashCommandRow(item: item, highlighted: index == highlighted) {
                                menu.pick(item, text: $text, mentions: $mentions, app: app)
                            }
                            .frame(height: Self.rowHeight)
                            .id(index)
                        }
                    }
                    .padding(6)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(matches.count, Self.visibleRows)) * Self.rowHeight + 12)
                .onChange(of: highlighted) { _, index in proxy.scrollTo(index) }
            }
            .modifier(SlashListChrome())
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Prompts and skills")
        }
    }
}

extension SlashCommandList {
    /// Where to add some when the list is empty because nothing is saved: Prompts for `/`, Skills for `$`.
    fileprivate var emptyPlace: PluginsView.Filter? {
        guard app.commandsReady, let trigger = SlashCommands.trigger(in: text) else { return nil }
        switch trigger {
        case .slash: return app.prompts.isEmpty && app.skills.isEmpty ? .prompts : nil
        case .dollar: return app.skills.isEmpty ? .skills : nil
        }
    }
}

/// The picker's card: the canvas colour, a hairline edge and a soft shadow.
private struct SlashListChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }
}

/// A row in the picker, with an icon for its kind. A prompt: `/command` and its name, then the first line
/// of its text. A skill: its name and `$id`, then its description. The keyboard's row is filled; hovering
/// shows a lighter fill (it doesn't move the keyboard's row, which would fight scrolling to it).
private struct SlashCommandRow: View {
    @Environment(Look.self) private var look
    let item: SlashItem
    let highlighted: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(Palette.secondaryText)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(look.uiFont).foregroundStyle(Palette.text)
                    if let subtitle {
                        Text(subtitle).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    }
                }
                .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(kind)
                .font(look.captionFont)
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Palette.hover, in: Capsule())
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(highlighted || hovering ? Palette.hover : .clear,
                    in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: pick)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { pick() }
    }

    private var icon: String {
        switch item {
        case .prompt: "text.bubble"
        case .skill: "wand.and.stars"
        }
    }

    private var kind: String {
        switch item {
        case .prompt: "Prompt"
        case .skill: "Skill"
        }
    }

    private var title: String {
        switch item {
        case .prompt(let prompt): "/" + prompt.command
        case .skill(let skill): skill.name
        }
    }

    private var subtitle: String? {
        switch item {
        case .prompt(let prompt): prompt.name != prompt.command ? prompt.name : nil
        case .skill(let skill): skill.name != skill.id ? "$" + skill.id : nil
        }
    }

    private var detail: String {
        switch item {
        case .prompt(let prompt): prompt.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        case .skill(let skill): skill.description.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        }
    }
}

/// The skills mentioned in a composer, as chips above the text, each with a way to drop it.
struct SkillMentionChips: View {
    @Environment(Look.self) private var look
    @Binding var mentions: [SkillMention]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(mentions) { mention in
                    HStack(spacing: 6) {
                        Image(systemName: "wand.and.stars").font(.caption).foregroundStyle(Palette.secondaryText)
                        Text(mention.name).lineLimit(1).textRole(.small)
                        Button {
                            mentions.removeAll { $0.id == mention.id }
                        } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(HoverButtonStyle(inset: 2))
                            .foregroundStyle(Palette.secondaryStyle)
                            .accessibilityLabel("Remove \(mention.name)")
                            .tip("Remove skill")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Palette.softFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
            }
        }
    }
}

/// Asks for a prompt's input variables, one field per variable in order, then inserts it.
/// Insert stays off until every required field is filled.
struct PromptVariablesForm: View {
    let pending: SlashCommandMenu.Pending
    /// What the sheet's button does with them: Insert for a prompt, Run for an automation.
    var action = "Insert"
    let insert: ([String: String]) -> Void
    let cancel: () -> Void
    @State private var values: [String: String] = [:]

    init(pending: SlashCommandMenu.Pending, action: String = "Insert", insert: @escaping ([String: String]) -> Void,
         cancel: @escaping () -> Void) {
        self.pending = pending
        self.action = action
        self.insert = insert
        self.cancel = cancel
        let now = Date()
        _values = State(initialValue: Dictionary(pending.variables.map { ($0.name, $0.initialValue(now: now)) },
                                                 uniquingKeysWith: { first, _ in first }))
    }

    private var canInsert: Bool { pending.variables.allSatisfy { $0.isFilled(values[$0.name]) } }

    var body: some View {
        SheetContainer("Input Variables", width: .form, compact: pending.variables.count <= 4,
                       primary: SheetAction(title: action, isEnabled: canInsert) { insert(values) },
                       onCancel: cancel, id: "promptVariables") {
            SheetSection {
                ForEach(pending.variables, id: \.name) { variable in
                    PromptVariableField(variable: variable, value: binding(variable.name))
                }
            }
        }
    }

    private func binding(_ name: String) -> Binding<String> {
        Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
    }
}

/// One input variable's control, chosen by its type; unknown types (map included) are a text field.
private struct PromptVariableField: View {
    let variable: PromptVariable
    @Binding var value: String

    private var title: String { variable.label + (variable.isRequired ? " *" : "") }
    private var prompt: Text? { variable.placeholder.map { Text($0) } }

    var body: some View {
        switch variable.type {
        case "textarea":
            SheetTextArea(label: title, text: $value, placeholder: variable.placeholder ?? "", lines: 3...8)
        case "select":
            SheetField(title) {
                Picker(title, selection: $value) {
                    if !variable.options.contains(value) { Text(variable.placeholder ?? "Choose").tag(value) }
                    ForEach(variable.options, id: \.self) { Text($0).tag($0) }
                }
                .fixedSize()
            }
        case "checkbox":
            SheetField(title) {
                Toggle(title, isOn: Binding(get: { value == "true" }, set: { value = $0 ? "true" : "false" }))
                    .toggleStyle(.switch)
            }
        case "number":
            SheetField(title) {
                HStack {
                    TextField(title, text: $value, prompt: prompt)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Stepper(title, onIncrement: { stepNumber(1) }, onDecrement: { stepNumber(-1) })
                }
            }
        case "range":
            let low = variable.min ?? 0, high = Swift.max(variable.max ?? 100, low)
            SheetField(title) {
                HStack {
                    Slider(value: Binding(get: { Double(value) ?? low },
                                          set: { value = PromptVariable.numberText($0) }),
                           in: low...high, step: variable.step ?? 1)
                        .frame(maxWidth: 200)
                    Text(value).monospacedDigit().frame(minWidth: 36, alignment: .trailing)
                }
            }
        case "color":
            SheetField(title) {
                ColorPicker(title, selection: Binding(get: { Self.color(hex: value) }, set: { value = Self.hex($0) }),
                            supportsOpacity: false)
            }
        default:
            SheetField(title) {
                if let format = variable.dateFormat {
                    DatePicker(title, selection: dateBinding(format), displayedComponents: dateComponents)
                } else {
                    TextField(title, text: $value, prompt: prompt)
                        #if os(iOS)
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(["email", "url"].contains(variable.type) ? .never : nil)
                        #endif
                }
            }
        }
    }

    private var dateComponents: DatePickerComponents {
        switch variable.type {
        case "time": [.hourAndMinute]
        case "datetime-local", "datetime": [.date, .hourAndMinute]
        default: [.date]
        }
    }

    private func dateBinding(_ format: String) -> Binding<Date> {
        let formatter = PromptContext.formatter(format)
        return Binding(get: { formatter.date(from: value) ?? Date() }, set: { value = formatter.string(from: $0) })
    }

    /// Up or down by the step (1 unless given), kept within min and max.
    private func stepNumber(_ direction: Double) {
        var number = (Double(value) ?? variable.min ?? 0) + direction * (variable.step ?? 1)
        if let low = variable.min { number = Swift.max(number, low) }
        if let high = variable.max { number = Swift.min(number, high) }
        value = PromptVariable.numberText(number)
    }

    #if os(iOS)
    private var keyboard: UIKeyboardType {
        switch variable.type {
        case "email": .emailAddress
        case "url": .URL
        case "tel": .phonePad
        default: .default
        }
    }
    #endif

    /// `#rrggbb` to a color; black when it doesn't read.
    static func color(hex: String) -> Color {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let rgb = UInt32(digits, radix: 16) else { return .black }
        return Color(.sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255,
                     blue: Double(rgb & 0xFF) / 255)
    }

    /// A color as `#rrggbb`, as an HTML color input gives it.
    static func hex(_ color: Color) -> String {
        let resolved = color.resolve(in: EnvironmentValues())
        func byte(_ component: Float) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(resolved.red), byte(resolved.green), byte(resolved.blue))
    }
}
