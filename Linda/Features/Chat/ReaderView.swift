//
//  ReaderView.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import SwiftUI

/// A reply as an article, like Safari Reader: a page on a dimmed backdrop with a large
/// bold title, a Summarize box, the question as the lede, a date line, then the answers in larger type
/// at about 70 characters a line. Reasoning, tool calls, citations and message chrome are left out.
/// Theme, font and zoom are set from the Aa popover or Settings, with a theme for light and one for dark mode.
struct ReaderView: View {
    @Environment(Look.self) private var appLook
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let title: String
    /// The question, set large under the title like an article's standfirst.
    let lede: String?
    let date: Date?
    /// The model that answered, after the date.
    let byline: String?
    /// The article: answers, with any later questions as section headings.
    let messages: [ChatMessage]
    /// The model asked for a summary.
    let model: String?
    /// The app's light or dark mode, which picks the theme; the page itself may be set otherwise.
    let scheme: ColorScheme

    @AppStorage("reader.theme.light") private var lightTheme = ReaderTheme.white
    @AppStorage("reader.theme.dark") private var darkTheme = ReaderTheme.gray
    @AppStorage("reader.font") private var font = ReaderFont.sanFrancisco
    @AppStorage(ReaderZoom.key) private var zoom = 1.0
    @State private var look: Look?
    @State private var summary = Summary.none
    @State private var showingOptions = false

    private var theme: ReaderTheme { scheme == .dark ? darkTheme : lightTheme }
    private var size: Size { Size(body: (ReaderZoom.baseSize * zoom).rounded()) }
    struct Size { var body: CGFloat }

    enum Summary: Equatable { case none, loading, done(String), failed(String) }

    // MARK: Init

    /// One reply, with the question that asked for it as the lede.
    init(reply: ChatMessage, in chat: ChatController, scheme: ColorScheme, modelName: (String) -> String) {
        self.scheme = scheme
        let asked = reply.parentId.flatMap { chat.messages[$0] }
        title = chat.title.isEmpty ? "Reply" : chat.title
        lede = asked?.content
        messages = Self.readable([reply])
        date = reply.timestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        model = reply.model
        byline = reply.model.map(modelName)
    }

    /// Questions and answers that have text; nothing the server adds itself.
    private static func readable(_ messages: [ChatMessage]) -> [ChatMessage] {
        messages.filter { message in
            guard !message.isInternal else { return false }
            let text = message.isUser ? message.content : message.text
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    // MARK: Layout

    /// Safari Reader's column: about 70 characters of body text.
    private var measure: CGFloat { (size.body * 36).rounded() }

    var body: some View {
        ZStack(alignment: .top) {
            backdrop.ignoresSafeArea()
            ScrollView {
                page
                    .environment(look ?? appLook)
                    // A new font or size lays the page out afresh; AppKit text kept its old height otherwise.
                    .id("\(font.rawValue)-\(zoom)-\(look?.family ?? "")-\(look?.textScale ?? 0)")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 52)
            }
            .defaultScrollAnchor(.top)
            .defaultScrollAnchor(.top, for: .sizeChanges)
            controls
        }
        .onAppear(perform: updateLook)
        .onChange(of: zoom) { updateLook() }
        .onChange(of: font) { updateLook() }
        // The page's theme sets light or dark text for everything in the sheet.
        .environment(\.colorScheme, pageScheme)
        #if os(macOS)
        .background(WindowAppearance(scheme: pageScheme))
        .frame(width: sheetSize.width, height: sheetSize.height)
        #else
        .preferredColorScheme(pageScheme)
        #endif
    }

    #if os(macOS)
    /// Nearly the whole window, as Reader takes over the page. Measured once from the window the
    /// sheet belongs to, so changing the font or zoom never resizes it.
    @State private var sheetSize = Self.windowSize()

    private static func windowSize() -> CGSize {
        // The app's largest ordinary window: never a sheet or the Aa popover, which would make it shrink.
        let window = NSApp.windows
            .filter { $0.isVisible && $0.sheetParent == nil && !($0 is NSPanel) && $0.styleMask.contains(.titled) }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        let size = window?.contentLayoutRect.size ?? CGSize(width: 1200, height: 860)
        return CGSize(width: max(720, size.width - 48), height: max(560, size.height - 24))
    }
    #endif

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(font.font((size.body * 2.1).rounded(), weight: 700))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 24)

            summaryBox
                .padding(.bottom, 22)

            if let lede, !lede.isEmpty {
                Text(lede)
                    .font(font.font((size.body * 1.3).rounded(), weight: 330))
                    .foregroundStyle(Palette.secondaryText)
                    .lineSpacing(size.body * 0.3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
            }

            if let dateLine {
                Text(dateLine)
                    .font(font.font((size.body * 0.84).rounded(), weight: 400))
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.bottom, 36)
            }

            ForEach(messages) { message in
                if message.isUser {
                    Text(message.content)
                        .font(font.font((size.body * 1.3).rounded(), weight: 680))
                        .foregroundStyle(Palette.text)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 40)
                        .padding(.bottom, 18)
                } else {
                    MarkdownText(message.text)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: measure, alignment: .leading)
        .padding(.horizontal, 64)
        .padding(.top, 64)
        .padding(.bottom, 96)
        .background(card)
        .frame(maxWidth: measure + 128)
    }

    private var dateLine: String? {
        let parts = [date?.formatted(date: .abbreviated, time: .shortened), byline].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The page: a lighter sheet of paper on the dimmed window, as in Safari.
    private var card: some View {
        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
            .fill(appTheme?.surface ?? theme.page)
            .shadow(color: .black.opacity(pageScheme == .dark ? 0.35 : 0.08), radius: 10, y: 2)
    }

    /// An app theme colors the reader too (its text is the theme's), in place of the reader's own page colors.
    private var appTheme: AppTheme? { ThemeStore.shared.theme }
    private var pageScheme: ColorScheme { appTheme?.scheme ?? theme.colorScheme }
    private var backdrop: Color { appTheme?.sidebar ?? theme.backdrop }

    // MARK: Summary

    @ViewBuilder private var summaryBox: some View {
        let labelFont = Look.font((size.body * 0.84).rounded(), weight: 600)
        switch summary {
        case .none, .failed:
            Button { Task { await summarize() } } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Summarize", systemImage: "text.line.first.and.arrowtriangle.forward")
                        .font(labelFont)
                    if case .failed(let reason) = summary {
                        Text(reason)
                            .font(Look.font((size.body * 0.74).rounded(), weight: 400))
                            .foregroundStyle(Palette.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(SummaryButtonStyle())
            .disabled(model == nil || app.api == nil)
        case .loading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Summarizing…")
            }
            .font(labelFont)
            .foregroundStyle(Palette.secondaryText)
            .modifier(SummaryBox())
        case .done(let text):
            VStack(alignment: .leading, spacing: 10) {
                Label("Summary", systemImage: "text.line.first.and.arrowtriangle.forward")
                    .font(labelFont)
                    .foregroundStyle(Palette.secondaryText)
                MarkdownText(text)
            }
            .modifier(SummaryBox())
        }
    }

    private func summarize() async {
        guard let api = app.api, let model else { return }
        summary = .loading
        let article = ([lede].compactMap { $0 } + messages.map { $0.isUser ? $0.content : $0.text })
            .joined(separator: "\n\n")
        let body: JSONValue = [
            "model": .string(model),
            "stream": .bool(false),
            "messages": .array([
                ["role": "system", "content": .string("Summarize the text in three to five short bullet points. Reply with the bullets only, in Markdown.")],
                ["role": "user", "content": .string(article)],
            ]),
        ]
        do {
            let json: JSONValue = try await api.post("/api/chat/completions", body: body)
            var text = json["choices"]?.array?.first?["message"]?["content"]?.string ?? ""
            // Reasoning models may put their thinking first.
            if let end = text.range(of: "</think>") { text = String(text[end.upperBound...]) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            summary = text.isEmpty ? .failed("The model returned no summary.") : .done(text)
        } catch {
            summary = .failed(error.localizedDescription)
        }
    }

    // MARK: Controls

    /// Aa, copy and close, floating over the backdrop's top-right corner.
    private var controls: some View {
        HStack(spacing: 8) {
            Button { showingOptions.toggle() } label: { Image(systemName: "textformat.size") }
                .help("Change theme, font and zoom")
                .popover(isPresented: $showingOptions, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            showingOptions = false
                            Task { await summarize() }
                        } label: {
                            Label("Summarize", systemImage: "text.line.first.and.arrowtriangle.forward")
                                .font(appLook.uiFont).foregroundStyle(Palette.text)
                                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowHoverButtonStyle())
                        .disabled(model == nil || app.api == nil || summary == .loading)
                        Divider().padding(.vertical, 10)
                        ReaderOptionsView(scheme: scheme)
                    }
                    .padding(14)
                    .frame(width: 280)
                    .environment(appLook)
                    .environment(\.colorScheme, scheme)
                }
            Button { copyMarkdown() } label: { Image(systemName: "square.on.square") }
                .help("Copy as Markdown")
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .keyboardShortcut(.cancelAction)
                .help("Close reader")
            // Safari's zoom shortcuts.
            Button("Bigger") { zoom = ReaderZoom.step(zoom, by: 1) }
                .keyboardShortcut("+", modifiers: .command).hidden().frame(width: 0)
            Button("Smaller") { zoom = ReaderZoom.step(zoom, by: -1) }
                .keyboardShortcut("-", modifiers: .command).hidden().frame(width: 0)
            Button("Actual Size") { zoom = 1 }
                .keyboardShortcut("0", modifiers: .command).hidden().frame(width: 0)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.extraLarge)
        .tint(Palette.primary)
        .foregroundStyle(Palette.text)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(14)
    }

    /// The app's look with the reader's type size and font, so Markdown renders larger without
    /// changing the chat's own settings.
    private func updateLook() {
        let copy = appLook.transient()
        #if os(macOS)
        copy.textScale = size.body / Look.baseUISize
        #else
        copy.textScale = size.body / 16
        #endif
        copy.replyFont = font.lookStyle
        copy.headingFont = font.lookStyle
        copy.family = font.family
        copy.density = .spacious
        look = copy
    }

    /// The article as Markdown: the title, the lede, each question as a heading and each answer as written.
    private func copyMarkdown() {
        var parts = ["# \(title)"]
        if let lede { parts.append("> \(lede)") }
        for message in messages {
            parts.append(message.isUser ? "## \(message.content)" : message.text)
        }
        let text = parts.joined(separator: "\n\n")
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

#if os(macOS)
/// Sets the sheet window's appearance, so AppKit text inside follows the reader's theme.
private struct WindowAppearance: NSViewRepresentable {
    let scheme: ColorScheme
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        DispatchQueue.main.async { view.window?.appearance = NSAppearance(named: name) }
    }
}
#endif

/// The rounded box Summarize sits in, a step lighter than the page.
private struct SummaryBox: ViewModifier {
    var hovering = false
    var pressed = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(pressed ? Palette.pressed : hovering ? Palette.hover : Palette.hover.opacity(0.6),
                        in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
    }
}

/// Summarize: the box brightens on hover.
private struct SummaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StyleBody(configuration: configuration) }
    private struct StyleBody: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(Palette.text)
                .modifier(SummaryBox(hovering: hovering, pressed: configuration.isPressed))
                .contentShape(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
