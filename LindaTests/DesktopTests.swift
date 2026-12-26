import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Linda

/// A machine's screen: the stream's messages and how they paint the picture, what a viewer sends back,
/// telling this Mac from another one, and what a reply shows of the model's `manage_desktop` calls.
@MainActor
struct DesktopTests {
    // MARK: Messages of the stream

    @Test func headerIsSixBigEndianNumbersThenThePicture() throws {
        let body = Data([0xFF, 0xD8, 0xFF])
        let data = DesktopFramePacket.header(width: 2560, height: 1440, x: 300, y: 20, w: 640, h: 480) + body
        #expect([UInt8](data.prefix(4)) == [0x0A, 0x00, 0x05, 0xA0])
        let packet = try DesktopFramePacket(data)
        #expect(packet == DesktopFramePacket(width: 2560, height: 1440, x: 300, y: 20, w: 640, h: 480, image: body))
        #expect(!packet.isVideo)
        // The picture's bytes read the same when the message is a slice of a larger buffer.
        let slice = (Data([1, 2, 3]) + data).dropFirst(3)
        #expect(try DesktopFramePacket(slice).image.elementsEqual(body))
    }

    @Test func messagesThatCannotBeAPictureAreRefused() {
        func parse(_ width: Int, _ height: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int, body: Int = 1) -> DesktopFramePacket.ParseError? {
            do {
                _ = try DesktopFramePacket(DesktopFramePacket.header(width: width, height: height, x: x, y: y, w: w, h: h) + Data(count: body))
                return nil
            } catch { return error as? DesktopFramePacket.ParseError }
        }
        #expect(parse(100, 100, 0, 0, 100, 100) == nil)
        #expect(parse(100, 100, 0, 0, 100, 100, body: 0) == .tooShort)
        #expect((try? DesktopFramePacket(Data([1, 2, 3]))) == nil)
        #expect(parse(0, 100, 0, 0, 0, 0) == .badSize)
        #expect(parse(100, 9000, 0, 0, 10, 10) == .badSize)
        #expect(parse(100, 100, 60, 0, 50, 10) == .outOfBounds)
        #expect(parse(100, 100, 0, 95, 10, 10) == .outOfBounds)
        // A part of no size is video, which Linda doesn't ask for and doesn't draw.
        let video = try? DesktopFramePacket(DesktopFramePacket.header(width: 100, height: 100, x: 0, y: 0, w: 0, h: 0) + Data(count: 4))
        #expect(video?.isVideo == true)
        #expect(video.map { DesktopCanvas().draw($0) } == false)
    }

    private func jpeg(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The color at a pixel counted from the picture's top left, as red, green, blue.
    private func color(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel.prefix(3).map(Int.init)
    }

    private func near(_ color: [Int], _ expected: [Int]) -> Bool {
        zip(color, expected).allSatisfy { abs($0 - $1) <= 12 }
    }

    @Test func partsArePaintedOverThePictureKeptFromBefore() throws {
        let canvas = DesktopCanvas()
        // The whole screen in red, then a 16 by 8 part in blue near the top right.
        let whole = DesktopFramePacket.header(width: 64, height: 32, x: 0, y: 0, w: 64, h: 32)
            + (try jpeg(width: 64, height: 32, red: 1, green: 0, blue: 0))
        #expect(canvas.draw(try DesktopFramePacket(whole)))
        let part = DesktopFramePacket.header(width: 64, height: 32, x: 40, y: 4, w: 16, h: 8)
            + (try jpeg(width: 16, height: 8, red: 0, green: 0, blue: 1))
        #expect(canvas.draw(try DesktopFramePacket(part)))
        let image = try #require(canvas.image())
        #expect(image.width == 64 && image.height == 32)
        #expect(near(try color(image, 48, 8), [0, 0, 255]))
        #expect(near(try color(image, 42, 5), [0, 0, 255]))
        // Just outside the part, and where it would be if top and bottom were mixed up: still red.
        #expect(near(try color(image, 36, 8), [255, 0, 0]))
        #expect(near(try color(image, 48, 14), [255, 0, 0]))
        #expect(near(try color(image, 48, 24), [255, 0, 0]))
        // A picture that can't be read leaves the canvas as it was.
        let broken = DesktopFramePacket.header(width: 64, height: 32, x: 0, y: 0, w: 64, h: 32) + Data([1, 2, 3, 4])
        #expect(!canvas.draw(try DesktopFramePacket(broken)))
        #expect(near(try color(try #require(canvas.image()), 48, 8), [0, 0, 255]))
        // A screen of another size starts over.
        let resized = DesktopFramePacket.header(width: 32, height: 32, x: 0, y: 0, w: 8, h: 8)
            + (try jpeg(width: 8, height: 8, red: 0, green: 1, blue: 0))
        #expect(canvas.draw(try DesktopFramePacket(resized)))
        let smaller = try #require(canvas.image())
        #expect(smaller.width == 32)
        #expect(near(try color(smaller, 4, 4), [0, 255, 0]))
        #expect(near(try color(smaller, 20, 20), [0, 0, 0]))
    }

    @Test func aPartsPlaceIsCountedFromTheBottom() {
        let packet = DesktopFramePacket(width: 100, height: 80, x: 10, y: 5, w: 30, h: 20, image: Data())
        #expect(DesktopCanvas.rect(of: packet) == CGRect(x: 10, y: 55, width: 30, height: 20))
    }

    // MARK: What the viewer sends

    private func sent(_ input: DesktopInput) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(input.json.utf8))
    }

    @Test func theSessionGoesFirstAndEachPictureIsAnswered() throws {
        let auth = try sent(.auth(token: "jwt", chatId: "chat-1"))
        #expect(auth["type"]?.string == "auth" && auth["token"]?.string == "jwt" && auth["chat_id"]?.string == "chat-1")
        #expect(try sent(.auth(token: "jwt", chatId: nil))["chat_id"]?.string == "")
        #expect(DesktopInput.frameAck(window: 3).json == #"{"h264":false,"type":"frameAck","window":3}"#)
        // The machine takes 1 to 3 pictures ahead.
        #expect(try sent(.frameAck(window: 9))["window"]?.int == 3)
        #expect(try sent(.frameAck(window: 0))["window"]?.int == 1)
    }

    @Test func pointerKeysAndPasteAreWrittenAsOpenTerminalReadsThem() throws {
        #expect(DesktopInput.mouse(x: 400, y: 300, buttons: 1).json == #"{"buttons":1,"type":"mouse","x":400,"y":300}"#)
        let scroll = try sent(.mouse(x: 10, y: 20, buttons: 0, scrollX: 0, scrollY: 250))
        #expect(scroll["scrollY"]?.double == 250 && scroll["scrollX"]?.double == 0)
        #expect(scroll["deltaY"]?.int == 3 && scroll["deltaX"]?.int == 0)
        // Only the three buttons the machine knows.
        #expect(try sent(.mouse(x: 0, y: 0, buttons: 15))["buttons"]?.int == 7)
        #expect(DesktopInput.key(code: "KeyA", down: true).json == #"{"code":"KeyA","down":true,"type":"key"}"#)
        #expect(DesktopInput.key(code: "Enter", down: false).json == #"{"code":"Enter","down":false,"type":"key"}"#)
        #expect(DesktopInput.paste("a \"b\"\n").json == #"{"text":"a \"b\"\n","type":"paste"}"#)
        #expect(try sent(.paste(String(repeating: "x", count: 30000)))["text"]?.string?.count == 20000)
        #expect(DesktopInput.release.json == #"{"type":"release"}"#)
    }

    @Test func scrollNotchesRoundAwayFromZero() {
        #expect(DesktopInput.notches(0) == 0)
        #expect(DesktopInput.notches(1) == 1)
        #expect(DesktopInput.notches(100) == 1)
        #expect(DesktopInput.notches(101) == 2)
        #expect(DesktopInput.notches(-30) == -1)
        #expect(DesktopInput.notches(-250) == -3)
    }

    @Test func aPointOfTheViewIsAPixelOfThePicture() {
        let view = CGSize(width: 640, height: 400), picture = CGSize(width: 2560, height: 1600)
        func at(_ x: CGFloat, _ y: CGFloat) -> [Int]? {
            DesktopInput.point(CGPoint(x: x, y: y), in: view, picture: picture).map { [$0.x, $0.y] }
        }
        #expect(at(0, 0) == [0, 0])
        #expect(at(320, 200) == [1280, 800])
        #expect(at(100.4, 50.2) == [401, 200])
        #expect(at(639.9, 399.9) == [2559, 1599])
        // Outside the picture (the bars beside it) is nowhere on the machine: a click there isn't one on its edge.
        #expect(at(700, -20) == nil)
        #expect(at(-5, 200) == nil)
        #expect(at(320, 400) == nil)
        // A drag that leaves the picture stays on its edge.
        func dragged(_ x: CGFloat, _ y: CGFloat) -> [Int]? {
            DesktopInput.point(CGPoint(x: x, y: y), in: view, picture: picture, clamped: true).map { [$0.x, $0.y] }
        }
        #expect(dragged(700, -20) == [2559, 0])
        #expect(dragged(-5, 400) == [0, 1599])
        #expect(dragged(320, 200) == [1280, 800])
        #expect(DesktopInput.point(.zero, in: .zero, picture: picture) == nil)
        #expect(DesktopInput.point(.zero, in: view, picture: .zero) == nil)
    }

    @Test func aRefusalIsNotAskedAgainButABusyMachineIs() {
        // No permission, no such machine, no desktop, not set up: asking again changes nothing.
        for status in [400, 401, 403, 404, 405, 409, 422, 501, 503] { #expect(DesktopInput.refuses(status: status)) }
        // Timed out, too early, too many, the proxy can't reach it, or no answer at all: ask again.
        for status in [0, 408, 425, 429, 500, 502, 504] { #expect(!DesktopInput.refuses(status: status)) }
    }

    @Test func macKeysGoByTheirPlaceOnTheKeyboard() {
        #expect(DesktopInput.keyCode(0) == "KeyA")
        #expect(DesktopInput.keyCode(9) == "KeyV")
        #expect(DesktopInput.keyCode(18) == "Digit1")
        #expect(DesktopInput.keyCode(36) == "Enter")
        #expect(DesktopInput.keyCode(49) == "Space")
        #expect(DesktopInput.keyCode(51) == "Backspace")
        #expect(DesktopInput.keyCode(53) == "Escape")
        #expect(DesktopInput.keyCode(55) == "MetaLeft")
        #expect(DesktopInput.keyCode(56) == "ShiftLeft")
        #expect(DesktopInput.keyCode(58) == "AltLeft")
        #expect(DesktopInput.keyCode(59) == "ControlLeft")
        #expect(DesktopInput.keyCode(117) == "Delete")
        #expect(DesktopInput.keyCode(123) == "ArrowLeft")
        #expect(DesktopInput.keyCode(126) == "ArrowUp")
        // A key the machine has no name for is not sent.
        #expect(DesktopInput.keyCode(63) == nil)
    }

    // MARK: This Mac or another

    @Test func aDeviceIsThisMacWhenTetherRunsHereUnderThisMacsName() {
        let names = ["Ada’s Mac mini", "adas-mac-mini.local"]
        func same(_ device: String, tether: Bool = true, force: Bool = false) -> Bool {
            DesktopHost.isThisMac(deviceName: device, localNames: names, tetherRunning: tether, forceRemote: force)
        }
        #expect(same("Ada’s Mac mini"))
        // Case, outer spaces and the kind of apostrophe don't matter; nor does `.local`.
        #expect(same("  ada's mac MINI "))
        #expect(same("Adas-Mac-mini"))
        #expect(same("adas mac mini.local"))
        // Another Mac, or this name without Tether running here (another Mac of the same name).
        #expect(!same("Studio"))
        #expect(!same("Ada’s Mac mini", tether: false))
        #expect(!same(""))
        #expect(!DesktopHost.isThisMac(deviceName: "", localNames: [""], tetherRunning: true))
        // The debug switch shows every device live.
        #expect(!same("Ada’s Mac mini", force: true))
    }

    // MARK: The model's calls in a reply

    private func call(_ arguments: String, id: String = "c1", status: String = "completed", name: String = "manage_desktop") -> JSONValue {
        .object(["type": .string("function_call"), "call_id": .string(id), "name": .string(name),
                 "arguments": .string(arguments), "status": .string(status)])
    }

    @Test func callsAreToldInPlainWords() {
        func texts(_ arguments: String) -> [String] { DesktopTool.actions(of: call(arguments)).map(\.text) }
        #expect(texts(#"{"method":"screenshot"}"#) == ["Took a screenshot"])
        #expect(texts(#"{"method":"update","actions":[]}"#) == ["Took a screenshot"])
        #expect(texts(#"{"method":"update","actions":[{"action":"click","x":400,"y":300}]}"#) == ["Clicked at 400, 300"])
        #expect(texts(#"{"method":"update","actions":[{"action":"click","x":1,"y":2,"button":"right"},"#
                      + #"{"action":"double_click","x":3,"y":4},{"action":"move","x":5,"y":6},"#
                      + #"{"action":"drag","x":1,"y":2,"to_x":30,"to_y":40},{"action":"scroll","x":7,"y":8,"direction":"up","amount":3},"#
                      + #"{"action":"type","text":"hello"},{"action":"key","key":"cmd+c"}]}"#)
                == ["Right-clicked at 1, 2", "Double-clicked at 3, 4", "Moved the pointer to 5, 6", "Dragged from 1, 2 to 30, 40",
                    "Scrolled up at 7, 8", "Typed “hello”", "Pressed cmd+c"])
        // Long or many-line text is cut to one short line.
        let long = DesktopTool.actions(arguments: .object(["method": .string("update"), "actions": .array([
            .object(["action": .string("type"), "text": .string("one\ntwo " + String(repeating: "x", count: 100))])])]))
        #expect(long.first?.target.hasPrefix("“one two xxx") == true)
        #expect(long.first?.target.hasSuffix("…”") == true)
        // Arguments still being written say nothing yet.
        #expect(texts(#"{"method":"upd"#) == ["Used the desktop"])
        #expect(DesktopTool.actions(of: call(#"{"method":"update","actions":[{"action":"type","text":"hi"}]}"#)).first?.activeText == "Typing “hi”")
    }

    @Test func onlyTheDesktopToolCounts() {
        #expect(DesktopTool.isCall(call("{}")))
        #expect(DesktopTool.isCall(call("{}", name: "server_manage_desktop")))
        #expect(!DesktopTool.isCall(call("{}", name: "run_command")))
        #expect(!DesktopTool.isCall(.object(["type": .string("function_call_output"), "name": .string("manage_desktop")])))
        #expect(DesktopTool.used(in: [call("{}", name: "run_command"), call("{}")]))
        #expect(!DesktopTool.used(in: [call("{}", name: "run_command")]))
    }

    /// A call's answer as Open WebUI keeps it: the text it tells the model, and the screenshot as a file on the server.
    private func output(id: String = "c1", text: String = "manage_desktop: Image file read successfully.", images: [String]) -> JSONValue {
        .object(["type": .string("function_call_output"), "call_id": .string(id), "status": .string("completed"),
                 "output": .array([.object(["type": .string("input_text"), "text": .string(text)])]
                                  + images.map { .object(["type": .string("input_image"), "image_url": .string($0)]) })])
    }

    @Test func screenshotsComeFromTheCallsOwnAnswer() {
        let first = call(#"{"method":"screenshot"}"#, id: "c1"), second = call(#"{"method":"screenshot"}"#, id: "c2")
        let items = [first, output(id: "c1", images: ["/api/v1/files/f1/content"]), second,
                     output(id: "c2", images: ["data:image/png;base64,AAAA"])]
        #expect(DesktopTool.screenshots(of: first, in: items) == ["/api/v1/files/f1/content"])
        #expect(DesktopTool.screenshots(of: second, in: items) == ["data:image/png;base64,AAAA"])
        #expect(DesktopTool.screenshots(of: call("{}", id: "c3"), in: items).isEmpty)
        // The server's stand-in for the picture isn't shown as what the call said; an error is.
        #expect(DesktopTool.note(of: first, in: items) == nil)
        let failed = [first, output(id: "c1", text: "Allow Screen Recording for Tether.", images: [])]
        #expect(DesktopTool.note(of: first, in: failed) == "Allow Screen Recording for Tether.")
        #expect(DesktopTool.screenshots(of: first, in: failed).isEmpty)
    }

    @Test func aReplysStepsCarryWhatWasDoneAndTheScreenshots() {
        let click = call(#"{"method":"update","actions":[{"action":"click","x":400,"y":300}]}"#, id: "c1")
        let both = call(#"{"method":"update","actions":[{"action":"type","text":"hi"},{"action":"key","key":"enter"}]}"#, id: "c2", status: "in_progress")
        let steps = ChainStep.steps([click, output(id: "c1", images: ["/api/v1/files/f1/content"]), both])
        #expect(steps.count == 2)
        #expect(steps[0].verb == "Clicked" && steps[0].target == "at 400, 300")
        #expect(steps[0].screenshots == ["/api/v1/files/f1/content"])
        #expect(steps[0].detail == nil)
        #expect(steps[1].verb == "Used the desktop" && steps[1].target == "Typed “hi”, Pressed enter")
        #expect(steps[1].running && steps[1].screenshots.isEmpty)
        #expect(steps[0].phrase.text(2) == "used the desktop")
    }

    @Test func theStopBarSaysWhatIsGoingOnNow() {
        let done = call(#"{"method":"update","actions":[{"action":"click","x":4,"y":3}]}"#, id: "c1")
        let running = call(#"{"method":"update","actions":[{"action":"type","text":"hi"}]}"#, id: "c2", status: "in_progress")
        #expect(DesktopTool.currentAction(in: [done]) == "Clicked at 4, 3")
        #expect(DesktopTool.currentAction(in: [done, running]) == "Typing “hi”")
        #expect(DesktopTool.currentAction(in: []) == nil)
    }

    // MARK: Steering

    @Test func aUseOfTheDesktopRunsUntilItsAnswerIsThere() {
        let done = call(#"{"method":"screenshot"}"#, id: "c1")
        let running = call(#"{"method":"update","actions":[{"action":"type","text":"hi"}]}"#, id: "c2", status: "in_progress")
        #expect(!DesktopTool.actionRunning(in: []))
        #expect(!DesktopTool.actionRunning(in: [done, output(id: "c1", images: ["/api/v1/files/f1/content"])]))
        #expect(DesktopTool.actionRunning(in: [done, running]))
        // Its answer arrived before its status changed: it is over.
        #expect(!DesktopTool.actionRunning(in: [running, output(id: "c2", images: [])]))
        // Another tool running is no use of the desktop.
        let other = call("{}", id: "c3", status: "in_progress", name: "run_command")
        #expect(!DesktopTool.actionRunning(in: [done, other]))
    }

    @Test func aNoteWaitsForTheRunningActionButNotForever() {
        // No reply runs: the note is just sent.
        #expect(DesktopSteer.step(streaming: false, actionRunning: false, waited: 0) == .send)
        #expect(DesktopSteer.step(streaming: false, actionRunning: true, waited: 0) == .send)
        // Between two uses of the desktop the reply is stopped at once.
        #expect(DesktopSteer.step(streaming: true, actionRunning: false, waited: 0) == .stop)
        // An action isn't cut in half, until the wait has been too long.
        #expect(DesktopSteer.step(streaming: true, actionRunning: true, waited: 0) == .wait)
        #expect(DesktopSteer.step(streaming: true, actionRunning: true, waited: DesktopSteer.longestWait - 0.1) == .wait)
        #expect(DesktopSteer.step(streaming: true, actionRunning: true, waited: DesktopSteer.longestWait) == .stop)
        #expect(DesktopSteer.step(streaming: true, actionRunning: true, waited: 3, longestWait: 2) == .stop)
    }

    @Test func aNoteIsThePersonsOwnWords() {
        #expect(DesktopSteer.note("  use the other window\n") == "use the other window")
        #expect(DesktopSteer.note(" \n ") == nil)
        #expect(DesktopSteer.note("") == nil)
    }

    @Test func theBarStaysUpWhileANoteIsTaken() {
        #expect(!DesktopSteer.holdsBar(.working))
        for mode in [DesktopSteer.Mode.pausing, .typing, .listening, .transcribing, .sending("go on"), .resuming] {
            #expect(DesktopSteer.holdsBar(mode))
        }
        #expect(DesktopSteer.title(.working) == "Linda is using this Mac")
        #expect(DesktopSteer.title(.typing) == "Paused")
        #expect(DesktopSteer.title(.listening) == "Listening")
        // Esc asks the model to go on only when opening the field stopped it.
        #expect(DesktopSteer.resumesOnCancel(stoppedReply: true))
        #expect(!DesktopSteer.resumesOnCancel(stoppedReply: false))
    }

    // MARK: What the card and the window say

    @Test func theStatusSaysWhoHasTheScreenAndWhatTheModelIsDoing() {
        #expect(DesktopStatus.text(controlling: false, screen: .live, working: true, action: "Dragging from 2, 3 to 9, 5")
                == "Linda is working · Dragging from 2, 3 to 9, 5")
        #expect(DesktopStatus.text(controlling: false, screen: .live, working: true) == "Linda is working")
        #expect(DesktopStatus.text(controlling: false, screen: .live, working: true, action: "") == "Linda is working")
        // Nobody is using it: the live picture, not "Idle".
        #expect(DesktopStatus.text(controlling: false, screen: .live, working: false, action: "Clicked at 4, 3") == "Live")
        // In control wins over everything; a screen that isn't there over what the model does.
        #expect(DesktopStatus.text(controlling: true, screen: .reconnecting, working: true, action: "Typing “hi”") == "You're in control")
        #expect(DesktopStatus.text(controlling: false, screen: .connecting, working: true, action: "Typing “hi”") == "Connecting…")
        #expect(DesktopStatus.text(controlling: false, screen: .reconnecting, working: false) == "Reconnecting…")
        #expect(DesktopStatus.text(controlling: false, screen: .failed, working: true) == "Can't show the screen")
    }

    @Test func takingOverIsSaidToStopTheReplyNotPauseIt() {
        let plain = DesktopStatus.controlNote(device: "Mac mini", stoppedReply: false)
        #expect(plain == "Your clicks, scrolling and typing go to Mac mini.")
        let stopped = DesktopStatus.controlNote(device: "Mac mini", stoppedReply: true)
        #expect(stopped.hasPrefix(plain))
        #expect(stopped.contains("was stopped") && stopped.contains("asks Linda to look at the screen again and continue"))
        #expect(!stopped.lowercased().contains("pause"))
        // The window has no room for the note: its subtitle carries the way out.
        #expect(DesktopStatus.windowSubtitle(controlling: false, stoppedReply: false, status: "Live") == "Live")
        #expect(DesktopStatus.windowSubtitle(controlling: true, stoppedReply: false, status: "You're in control")
                == "You're in control · ⌃⌘Esc hands back")
        #expect(DesktopStatus.windowSubtitle(controlling: true, stoppedReply: true, status: "You're in control")
                == "You're in control · Reply stopped · ⌃⌘Esc hands back")
    }

    @Test func onlyTheWayOutStaysOnThisMacWhileInControl() {
        func local(_ key: UInt16, command: Bool = false, control: Bool = false, option: Bool = false, shift: Bool = false,
                   running: Bool = false) -> DesktopInput.LocalShortcut? {
            DesktopInput.localShortcut(keyCode: key, command: command, control: control, option: option, shift: shift, replyRunning: running)
        }
        // ⌃⌘Esc hands back; Esc alone and the other chords with it are the machine's.
        #expect(local(53, command: true, control: true) == .handBack)
        #expect(local(53) == nil)
        #expect(local(53, command: true) == nil)
        #expect(local(53, control: true) == nil)
        #expect(local(53, command: true, control: true, option: true) == nil)
        #expect(local(53, command: true, control: true, shift: true) == nil)
        // ⌘. stops a running reply; with none it is the machine's Cancel.
        #expect(local(47, command: true, running: true) == .stopReply)
        #expect(local(47, command: true) == nil)
        #expect(local(47, running: true) == nil)
        #expect(local(47, command: true, shift: true, running: true) == nil)
        // ⌘W, ⌘Q and ⌘H go to the machine, as in Screen Sharing.
        for key: UInt16 in [13, 12, 4] { #expect(local(key, command: true, running: true) == nil) }
    }

    // MARK: Sizes

    @Test func theRowsAreAsWideAsTheCardTheyStandInFor() {
        #expect(abs(DesktopLayout.aspect(CGSize(width: 2560, height: 1440)) - 16.0 / 9.0) < 0.000001)
        #expect(DesktopLayout.aspect(.zero) == 1.6)
        #expect(DesktopLayout.aspect(CGSize(width: 100, height: 0)) == 1.6)
        #expect(DesktopLayout.cardWidth(picture: CGSize(width: 1280, height: 800)) == 576)
        #expect(DesktopLayout.cardWidth(picture: CGSize(width: 1920, height: 1080)) == 640)
        // Before the picture's size is known the row is as wide as a 16:10 card.
        #expect(DesktopLayout.cardWidth(picture: .zero) == 576)
    }

    @Test func theWindowKeepsThePicturesShape() {
        let room = CGSize(width: 1512, height: 900)
        // As wide as it was, in the picture's shape.
        #expect(DesktopLayout.windowContent(picture: CGSize(width: 1280, height: 800), width: 960, fitting: room) == CGSize(width: 960, height: 600))
        #expect(DesktopLayout.windowContent(picture: CGSize(width: 1920, height: 1080), width: 960, fitting: room) == CGSize(width: 960, height: 540))
        // Never under the minimum, never larger than the screen leaves room for.
        #expect(DesktopLayout.windowContent(picture: CGSize(width: 1280, height: 800), width: 100, fitting: room) == CGSize(width: 480, height: 300))
        #expect(DesktopLayout.windowContent(picture: CGSize(width: 1280, height: 800), width: 3000, fitting: room) == CGSize(width: 1440, height: 900))
        // A tall screen (a display turned on its side) is held by the room's height.
        #expect(DesktopLayout.windowContent(picture: CGSize(width: 1080, height: 1920), width: 960, fitting: room) == CGSize(width: 506, height: 900))
        // No screen to measure: the width as it was.
        #expect(DesktopLayout.windowContent(picture: .zero, width: 800, fitting: .zero) == CGSize(width: 800, height: 500))
    }

    // MARK: Screenshots in Quick Look

    @Test func aScreenshotsFileIsNamedByWhatItIs() {
        #expect(DesktopShotCache.fileExtension(of: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])) == "png")
        #expect(DesktopShotCache.fileExtension(of: Data([0xFF, 0xD8, 0xFF, 0xE0])) == "jpg")
        #expect(DesktopShotCache.fileExtension(of: Data("GIF89a".utf8)) == "gif")
        #expect(DesktopShotCache.fileExtension(of: Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WEBP".utf8)) == "webp")
        #expect(DesktopShotCache.fileExtension(of: Data()) == "jpg")
        // The same address gives the same name; the address itself (which can be the whole picture) is not in it.
        let link = "data:image/png;base64,AAAA"
        let name = DesktopShotCache.fileName(for: link, data: Data([0x89, 0x50, 0x4E, 0x47]))
        #expect(name == DesktopShotCache.fileName(for: link, data: Data([0x89, 0x50, 0x4E, 0x47])))
        #expect(name != DesktopShotCache.fileName(for: "/api/v1/files/f1/content", data: Data([0x89, 0x50, 0x4E, 0x47])))
        #expect(name.hasPrefix("Screenshot ") && name.hasSuffix(".png") && !name.contains("base64") && name.count == 31)
    }
}
