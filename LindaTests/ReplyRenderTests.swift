#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Linda

/// Pictures of replies as the chat draws them, for looking at type and spacing without opening the app.
/// Off unless LINDA_REPLY_RENDERS is set (`TEST_RUNNER_LINDA_REPLY_RENDERS=1 xcodebuild test …`); the PNGs are
/// attachments of the test run.
@MainActor
struct ReplyRenderTests {
    /// A reply's Markdown in the chat column, as a PNG at 2x.
    static func png(_ markdown: String, dark: Bool, width: CGFloat = 720) -> Data? {
        png(dark: dark, width: width) { _ in MarkdownText(markdown) }
    }

    /// Any view in the chat column, as a PNG at 2x.
    static func png<Content: View>(dark: Bool, width: CGFloat = 720, @ViewBuilder content: (Look) -> Content) -> Data? {
        let look = Look().transient()
        look.replyFont = .legible
        look.lightReplies = dark
        let content = content(look)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        var data: Data?
        appearance.performAsCurrentDrawingAppearance {
            let view = content
                .padding(24)
                .frame(width: width)
                .background(Palette.canvas)
                .environment(look)
                .environment(AppModel())
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            host.appearance = appearance
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let size = CGSize(width: width, height: max(40, host.fittingSize.height))
            window.setContentSize(size)
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            data = rep.representation(using: .png, properties: [:])
        }
        return data
    }

    /// Source pills with the pointer on each: one shape, the pill's own, in the hover gray.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_REPLY_RENDERS"] != nil))
    func renderHoveredPills() throws {
        PillAttachment.hoverAll = true
        defer { PillAttachment.hoverAll = false }
        let pill = { (page: String) in
            "[\u{200A}source](\(Markdown.sourceLinkScheme):\(page.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? page))"
        }
        let wiki = pill("https://en.wikipedia.org/wiki/K2"), brit = pill("https://www.britannica.com/place/K2")
        let text = "Located in the Karakoram Range. Confirmed by \(wiki) and \(brit).\n\n## A heading \(wiki)\n\n\(wiki) \(brit)"
        for dark in [true, false] {
            let data = try #require(Self.png(text, dark: dark, width: 520))
            Attachment.record(data, named: "pillhover-\(dark ? "dark" : "light").png")
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_REPLY_RENDERS"] != nil))
    func renderSamples() throws {
        for (name, text) in ReplySamples.all {
            for dark in [true, false] {
                let data = try #require(Self.png(text, dark: dark))
                Attachment.record(data, named: "\(name)-\(dark ? "dark" : "light").png")
            }
        }
    }

    /// The app's text beside reply text: a sidebar row, a section label, a caption, what the person types, and a
    /// reply paragraph, which share one typeface, size and weight.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_REPLY_RENDERS"] != nil))
    func renderAppText() throws {
        for dark in [true, false] {
            let data = try #require(Self.png(dark: dark) { look in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recents").font(look.sectionFont).foregroundStyle(Palette.secondaryText)
                    Text("Illinois heat pump vs gas furnace, 2026").font(look.sidebarFont)
                    Text("Illinois row in the app's text font, 10").font(look.uiFont)
                    TextField("Reply", text: .constant("Illinois: what I type in the message box, 10-15")).textFieldStyle(.plain).font(look.plainFont)
                    MarkdownText("Illinois 10: a reply paragraph from the model, with **bold** words, for comparing with the rows above.")
                    Text("2 minutes ago · NemoChonk (local)").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
                .foregroundStyle(Palette.text)
            })
            Attachment.record(data, named: "apptext-\(dark ? "dark" : "light").png")
        }
    }
}
#endif
