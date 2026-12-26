import Foundation
import Testing
@testable import Linda

/// The Screen row of a chat's settings: when it is there, what the text under Runs On says, and that picking this
/// Mac is the Linda Computer Use tool's own per-chat state.
@MainActor
@Suite(.serialized)
struct ChatComputerUseTests {
    private func section(_ driver: DesktopDriver, cuaActive: Bool = false, machine: String?) -> ChatComputerUse? {
        ChatComputerUse.row(driver: driver, cuaActive: cuaActive, machineId: machine) { _ in "Studio" }
    }

    /// The driver choice is saved, so the person's own is put back.
    private func keepingDriver(_ body: () throws -> Void) rethrows {
        let saved = UserDefaults.standard.string(forKey: DesktopDriver.key)
        defer { UserDefaults.standard.set(saved, forKey: DesktopDriver.key) }
        try body()
    }

    // MARK: Presence

    @Test func cuaShowsThisMacWhateverTheMachine() {
        for machine in [nil, "m1", "tether:abc"] {
            #expect(section(.cua, cuaActive: true, machine: machine) == .thisMac)
        }
    }

    @Test func cuaWithoutItsToolHasNoRow() {
        #expect(section(.cua, machine: nil) == nil)
        #expect(section(.cua, machine: "tether:abc") == nil)
    }

    @Test func tetherShowsOnlyAPersonsDevice() {
        #expect(section(.tether, machine: "tether:abc") == .device(name: "Studio"))
        #expect(section(.tether, machine: "tether:abc:docker") == .device(name: "Studio"))
        #expect(section(.tether, machine: "m1") == nil)
        #expect(section(.tether, machine: "template:c:t") == nil)
        #expect(section(.tether, machine: nil) == nil)
    }

    // MARK: Wording

    @Test func theFooterSaysWhatIsPicked() {
        #expect(ChatComputerUse.footer(terminal: "Terminal", screen: nil) == "Commands and files run on Terminal.")
        #expect(ChatComputerUse.footer(terminal: "Terminal", screen: "MacBook Pro")
                == "Commands and files run on Terminal. The model can see and operate MacBook Pro. A green border shows while it does.")
        #expect(ChatComputerUse.footer(terminal: nil, screen: "MacBook Pro")
                == "The model can see and operate MacBook Pro. A green border shows while it does. With no terminal, replies run no commands.")
        #expect(ChatComputerUse.footer(terminal: nil, screen: nil) == "Nothing is picked: replies run no commands and the model uses no screen.")
        let device = ChatComputerUse.footer(terminal: "Studio", screen: "Studio", withTerminal: true)
        #expect(device.hasPrefix("Commands and files run on Studio. The model can see and operate its screen too"))
    }

    @Test func anOfflineTerminalIsNamed() {
        let text = "Studio is offline. Replies run no commands until it is back, or pick another machine."
        #expect(ChatComputerUse.footer(terminal: "Studio", offline: true, screen: nil) == text)
        // Its own screen is as far away as it is.
        #expect(ChatComputerUse.footer(terminal: "Studio", offline: true, screen: "Studio", withTerminal: true) == text)
        #expect(ChatComputerUse.footer(terminal: "Studio", offline: true, screen: "MacBook Pro").hasPrefix(text + " The model can see and operate MacBook Pro."))
    }

    // MARK: The pick

    /// A chat from before the picker: this Mac stays its screen only when a reply used it or it was switched on.
    @Test func anEarlierChatKeepsTheScreenItUsed() {
        #expect(!ChatComputerUse.usesThisMac(on: false, off: false, usedBefore: false))
        #expect(ChatComputerUse.usesThisMac(on: false, off: false, usedBefore: true))
        #expect(ChatComputerUse.usesThisMac(on: true, off: false, usedBefore: false))
        #expect(!ChatComputerUse.usesThisMac(on: false, off: true, usedBefore: true))
    }

    #if os(macOS)
    private func cuaApp() -> AppModel {
        let app = AppModel()
        app.desktopDriver = .cua
        app.setToolsForTesting([ToolItem(id: CuaTool.id, name: CuaTool.name), ToolItem(id: "calc", name: "Calculator")])
        return app
    }

    @Test func aNewChatHasNoScreenUntilThisMacIsPicked() { keepingDriver {
        // The chat holds its app weakly.
        let app = cuaApp()
        let chat = ChatController(app: app)
        #expect(!chat.usesThisMacsScreen)
        #expect(!chat.activeToolIds(models: ["a"]).contains(CuaTool.id))
        chat.setTool(CuaTool.id, on: true)
        #expect(chat.usesThisMacsScreen && chat.activeToolIds(models: ["a"]).contains(CuaTool.id))
        chat.setTool(CuaTool.id, on: false)
        #expect(!chat.usesThisMacsScreen && !chat.activeToolIds(models: ["a"]).contains(CuaTool.id))
    } }

    @Test func aChatWhoseReplyUsedThisMacKeepsIt() { keepingDriver {
        func reply(_ id: String, tool: String) -> ChatMessage {
            var m = ChatMessage(id: id, parentId: "u", role: "assistant", content: "", done: true)
            m.output = [.object(["type": .string("function_call"), "name": .string(tool), "arguments": .string("{}")])]
            return m
        }
        let user = ChatMessage(id: "u", parentId: nil, role: "user", content: "hi")
        let app = cuaApp()
        let used = ChatController(app: app)
        used.seed([user, reply("r", tool: "cua_computer")], chatId: nil)
        #expect(used.usesThisMacsScreen && used.activeToolIds(models: ["a"]).contains(CuaTool.id))
        // None, picked there, is kept.
        used.setTool(CuaTool.id, on: false)
        #expect(!used.usesThisMacsScreen)

        // Another tool, or Tether's screen on some device, doesn't make this Mac the chat's screen.
        for tool in ["calc", DesktopTool.name] {
            let other = ChatController(app: app)
            other.seed([user, reply("r", tool: tool)], chatId: nil)
            #expect(!other.usesThisMacsScreen)
        }
    } }

    @Test func theToolIsNeverSentWithTether() { keepingDriver {
        let app = AppModel()
        app.desktopDriver = .tether
        app.setToolsForTesting([ToolItem(id: CuaTool.id, name: CuaTool.name)])
        let chat = ChatController(app: app)
        chat.setTool(CuaTool.id, on: true)
        #expect(!chat.activeToolIds(models: ["a"]).contains(CuaTool.id))
    } }

    @Test func theToolsListLeavesTheToolOut() { keepingDriver {
        let app = AppModel()
        app.setToolsForTesting([ToolItem(id: CuaTool.id, name: CuaTool.name), ToolItem(id: "calc", name: "Calculator")])
        for driver in DesktopDriver.allCases {
            app.desktopDriver = driver
            #expect(app.chatTools.map(\.id) == ["calc"])
        }
    } }
    #endif

    // MARK: The iPhone

    @Test func theGuideWithholdsTheScreenOnlyWhenAsked() {
        #expect(!AgentGuide.text(subAgents: false, machine: true).contains("manage_desktop"))
        let withheld = AgentGuide.text(subAgents: false, machine: true, noScreen: true)
        #expect(withheld.contains("Do not use manage_desktop"))
        // No machine, no screen to speak of.
        #expect(!AgentGuide.text(subAgents: false, machine: false, noScreen: true).contains("manage_desktop"))
    }

    @Test func onlyTheIPhoneWithholdsADevicesScreen() {
        #if os(iOS)
        #expect(AgentGuide.withholdsScreen(machineId: "tether:abc"))
        #else
        #expect(!AgentGuide.withholdsScreen(machineId: "tether:abc"))
        #endif
        #expect(!AgentGuide.withholdsScreen(machineId: "m1"))
        #expect(!AgentGuide.withholdsScreen(machineId: nil))
    }

    @Test func aChatWithAScreenIsToldToUseItLast() {
        // No screen, no such part.
        #expect(!AgentGuide.text(subAgents: false, machine: true).contains("The screen comes last"))
        // Cua Driver with the terminal on this Mac: the terminal first, and the tools are named.
        let same = AgentGuide.text(subAgents: false, machine: true, screen: false, terminal: .sameComputer)
        #expect(same.contains("# The screen comes last"))
        #expect(same.contains("cua_apps, cua_computer and cua_task"))
        #expect(same.contains("same computer as that screen"))
        #expect(same.contains("The user asks for it"))
        // The terminal on a server can't reach the Mac, and the model is told so.
        let server = AgentGuide.screenLast(tether: false, terminal: .elsewhere(name: "devbox"))
        #expect(server.contains("The terminal runs on devbox, which is not the user's Mac"))
        #expect(server.contains("does need the screen tools"))
        #expect(AgentGuide.screenLast(tether: false, terminal: .elsewhere(name: "")).contains("runs on another computer"))
        // Without a terminal the preference must not stop the work.
        let alone = AgentGuide.text(subAgents: false, machine: false, screen: false)
        #expect(alone.contains("This chat has no terminal"))
        #expect(alone.contains("use them for that without holding back"))
        // Tether: its own tool, on the machine.
        let tether = AgentGuide.text(subAgents: false, machine: true, screen: true, terminal: .sameComputer)
        #expect(tether.contains("(manage_desktop)"))
        #expect(!tether.contains("cua_apps"))
        // A phone's chat is told to leave the screen alone and nothing about using it last.
        #expect(!AgentGuide.text(subAgents: false, machine: true, noScreen: true).contains("The screen comes last"))
    }
}
