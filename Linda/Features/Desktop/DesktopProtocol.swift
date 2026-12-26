//
//  DesktopProtocol.swift
//  Linda
//
//  The wire format of a machine's screen (Open Terminal's `/desktop/stream`, reached through Open WebUI's
//  machine proxy), kept apart from the connection and the views so it can be tested on its own.
//

import Foundation
import CoreGraphics
import ImageIO

/// One binary message of the screen stream: a 12-byte big-endian header of six 16-bit numbers (the whole
/// picture's width and height, then the left, top, width and height of the part this message redraws),
/// followed by that part as a JPEG. A part of no size is H.264 video, which Open Terminal only sends to a
/// viewer that said it decodes it; Linda never says so.
nonisolated struct DesktopFramePacket: Equatable, Sendable {
    var width: Int
    var height: Int
    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var image: Data

    /// Video instead of a picture (the header's region is empty).
    var isVideo: Bool { w == 0 && h == 0 }

    static let headerLength = 12
    /// The largest picture taken, as in Open WebUI's own viewer.
    static let maxSide = 8192

    enum ParseError: Error, Equatable { case tooShort, badSize, outOfBounds }

    init(width: Int, height: Int, x: Int, y: Int, w: Int, h: Int, image: Data) {
        self.width = width; self.height = height; self.x = x; self.y = y; self.w = w; self.h = h; self.image = image
    }

    init(_ data: Data) throws {
        guard data.count > Self.headerLength else { throw ParseError.tooShort }
        let bytes = [UInt8](data.prefix(Self.headerLength))
        func number(_ index: Int) -> Int { Int(bytes[index * 2]) << 8 | Int(bytes[index * 2 + 1]) }
        width = number(0); height = number(1); x = number(2); y = number(3); w = number(4); h = number(5)
        guard width > 0, height > 0, width <= Self.maxSide, height <= Self.maxSide else { throw ParseError.badSize }
        guard x + w <= width, y + h <= height else { throw ParseError.outOfBounds }
        image = data.dropFirst(Self.headerLength)
    }

    /// The header for a part, as the machine writes it (tests build messages with it).
    static func header(width: Int, height: Int, x: Int, y: Int, w: Int, h: Int) -> Data {
        Data([width, height, x, y, w, h].flatMap { [UInt8(($0 >> 8) & 0xFF), UInt8($0 & 0xFF)] })
    }
}

/// The screen as last drawn: each message's part is painted over the picture kept from the ones before.
/// Not safe to share between threads; the stream keeps one and uses it from one place at a time.
nonisolated final class DesktopCanvas {
    private var context: CGContext?
    private(set) var width = 0
    private(set) var height = 0

    /// Paints a message's part. Returns false when its picture can't be read (the canvas is left as it was).
    @discardableResult
    func draw(_ packet: DesktopFramePacket) -> Bool {
        guard !packet.isVideo,
              let source = CGImageSourceCreateWithData(packet.image as CFData, nil),
              let part = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
        return draw(part, packet: packet)
    }

    @discardableResult
    func draw(_ part: CGImage, packet: DesktopFramePacket) -> Bool {
        if context == nil || width != packet.width || height != packet.height {
            // A screen of another size starts from black, as a new canvas does in the web viewer.
            context = CGContext(data: nil, width: packet.width, height: packet.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            width = packet.width
            height = packet.height
            context?.setFillColor(CGColor(gray: 0, alpha: 1))
            context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context?.interpolationQuality = .none
        }
        guard let context else { return false }
        // The header counts from the top; Core Graphics from the bottom.
        context.draw(part, in: Self.rect(of: packet))
        return true
    }

    /// Where a message's part goes in a bottom-up picture.
    static func rect(of packet: DesktopFramePacket) -> CGRect {
        CGRect(x: packet.x, y: packet.height - packet.y - packet.h, width: packet.w, height: packet.h)
    }

    /// The picture so far.
    func image() -> CGImage? { context?.makeImage() }
}

/// What a viewer sends on the stream, as JSON text. `auth` goes first; `frameAck` answers each binary
/// message (Open Terminal holds the next ones back until then); the rest is the person's own input.
nonisolated enum DesktopInput: Equatable, Sendable {
    /// The session, and the chat the machine is used from.
    case auth(token: String, chatId: String?)
    /// One message was drawn. `window` is how many the machine may send ahead (1 to 3).
    case frameAck(window: Int)
    /// The pointer, in the picture's own pixels, with the buttons held (1 left, 2 right, 4 middle) and a
    /// scroll in picture pixels (positive is down and right, as a web page's wheel event).
    case mouse(x: Int, y: Int, buttons: Int, scrollX: Double = 0, scrollY: Double = 0)
    /// A key by its place on the keyboard (`KeyA`, `Enter`, `ShiftLeft`), going down or up.
    case key(code: String, down: Bool)
    /// Text put on the machine's clipboard and pasted there.
    case paste(String)
    /// Lets go of every key and button this viewer holds down.
    case release

    var object: [String: Any] {
        switch self {
        case .auth(let token, let chatId):
            return ["type": "auth", "token": token, "chat_id": chatId ?? ""]
        case .frameAck(let window):
            return ["type": "frameAck", "window": min(3, max(1, window)), "h264": false]
        case .mouse(let x, let y, let buttons, let scrollX, let scrollY):
            var object: [String: Any] = ["type": "mouse", "x": x, "y": y, "buttons": buttons & 7]
            if scrollX != 0 || scrollY != 0 {
                object["scrollX"] = scrollX
                object["scrollY"] = scrollY
                // Older machines scroll by notches instead.
                object["deltaX"] = Self.notches(scrollX)
                object["deltaY"] = Self.notches(scrollY)
            }
            return object
        case .key(let code, let down):
            return ["type": "key", "code": code, "down": down]
        case .paste(let text):
            return ["type": "paste", "text": String(text.prefix(20000))]
        case .release:
            return ["type": "release"]
        }
    }

    var json: String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func notches(_ pixels: Double) -> Int {
        pixels == 0 ? 0 : (pixels < 0 ? -1 : 1) * Int((abs(pixels) / 100).rounded(.up))
    }

    /// A point of the view (counted from its top left) as a pixel of the picture shown in it. A point outside the
    /// picture is nothing, so a click on the bars beside it isn't one on the machine's edge; `clamped` keeps it
    /// inside instead, for a drag that leaves the picture.
    static func point(_ location: CGPoint, in view: CGSize, picture: CGSize, clamped: Bool = false) -> (x: Int, y: Int)? {
        guard view.width > 0, view.height > 0, picture.width >= 1, picture.height >= 1 else { return nil }
        if !clamped, !CGRect(origin: .zero, size: view).contains(location) { return nil }
        let x = Int((location.x * picture.width / view.width).rounded(.down))
        let y = Int((location.y * picture.height / view.height).rounded(.down))
        return (min(Int(picture.width) - 1, max(0, x)), min(Int(picture.height) - 1, max(0, y)))
    }

    /// Whether an answer to asking for the screen means it won't come by asking again: the machine or the server
    /// said no (no permission on it, no such machine, not set up). A busy or restarting one (408, 425, 429, 502,
    /// 504 and the like) is asked again.
    static func refuses(status: Int) -> Bool {
        switch status {
        case 408, 425, 429: false
        case 400..<500, 501, 503: true
        default: false
        }
    }

    /// A key the person presses while in control that stays on this Mac instead of going to the machine.
    enum LocalShortcut: Equatable { case handBack, stopReply }

    /// Every key goes to the machine while the person is in control (⌘W closes its window, ⌘Q quits its app, as
    /// in Screen Sharing), but for the way out: ⌃⌘Esc hands control back, and ⌘. stops a reply that is running
    /// (with none running it is the machine's Cancel). ⌘Tab, ⌘Space and Mission Control never reach an app, so
    /// they act on this Mac as always.
    static func localShortcut(keyCode: UInt16, command: Bool, control: Bool, option: Bool, shift: Bool,
                              replyRunning: Bool) -> LocalShortcut? {
        if keyCode == 53, command, control, !option, !shift { return .handBack }
        if keyCode == 47, command, !control, !option, !shift, replyRunning { return .stopReply }
        return nil
    }

    /// A Mac key (`NSEvent.keyCode`) by the name Open Terminal knows it by, a web page's `KeyboardEvent.code`.
    static func keyCode(_ virtualKey: UInt16) -> String? { keyCodes[virtualKey] }

    private static let keyCodes: [UInt16: String] = [
        0: "KeyA", 1: "KeyS", 2: "KeyD", 3: "KeyF", 4: "KeyH", 5: "KeyG", 6: "KeyZ", 7: "KeyX", 8: "KeyC", 9: "KeyV",
        11: "KeyB", 12: "KeyQ", 13: "KeyW", 14: "KeyE", 15: "KeyR", 16: "KeyY", 17: "KeyT",
        18: "Digit1", 19: "Digit2", 20: "Digit3", 21: "Digit4", 22: "Digit6", 23: "Digit5", 24: "Equal", 25: "Digit9",
        26: "Digit7", 27: "Minus", 28: "Digit8", 29: "Digit0", 30: "BracketRight", 31: "KeyO", 32: "KeyU",
        33: "BracketLeft", 34: "KeyI", 35: "KeyP", 36: "Enter", 37: "KeyL", 38: "KeyJ", 39: "Quote", 40: "KeyK",
        41: "Semicolon", 42: "Backslash", 43: "Comma", 44: "Slash", 45: "KeyN", 46: "KeyM", 47: "Period",
        48: "Tab", 49: "Space", 50: "Backquote", 51: "Backspace", 53: "Escape",
        54: "MetaRight", 55: "MetaLeft", 56: "ShiftLeft", 57: "CapsLock", 58: "AltLeft", 59: "ControlLeft",
        60: "ShiftRight", 61: "AltRight", 62: "ControlRight", 76: "NumpadEnter",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13", 107: "F14",
        109: "F10", 111: "F12", 113: "F15", 114: "Insert", 115: "Home", 116: "PageUp", 117: "Delete", 118: "F4",
        119: "End", 120: "F2", 121: "PageDown", 122: "F1", 123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown",
        126: "ArrowUp",
    ]
}

/// Whether a paired device is the Mac Linda itself runs on. Linda is sandboxed and can't read Tether's
/// settings, so it goes by what it can see: Tether is running here, and the device has this Mac's name.
nonisolated enum DesktopHost {
    static let tetherBundleId = "com.openwebui.tether"

    static func isThisMac(deviceName: String, localNames: [String], tetherRunning: Bool, forceRemote: Bool = false) -> Bool {
        guard tetherRunning, !forceRemote else { return false }
        let device = normalized(deviceName)
        guard !device.isEmpty else { return false }
        return localNames.contains { normalized($0) == device }
    }

    /// A name without case, outer spaces or a `.local` ending, read the same whether it is the Mac's name
    /// ("Ada’s Mac mini") or its name on the network ("Adas-Mac-mini.local"): apostrophes dropped, hyphens as spaces.
    static func normalized(_ name: String) -> String {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasSuffix(".local") { text.removeLast(6) }
        return text.replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "-", with: " ")
    }
}
