import Foundation
import Testing
@testable import Linda

/// The chat's machine: what the server's list says about each one, the pick remembered for new chats,
/// and a pick made elsewhere (the web app) taking over when the chat loads.
@MainActor
@Suite(.serialized)
struct MachinePickerTests {
    /// The tests run inside the app, so the person's own last pick is put back afterwards.
    private func keepingLastPick(_ body: () throws -> Void) rethrows {
        let saved = UserDefaults.standard.string(forKey: ChatController.lastMachineKey)
        defer { UserDefaults.standard.set(saved, forKey: ChatController.lastMachineKey) }
        try body()
    }

    @Test func machineListReadsTemplatesAndDevices() throws {
        let text = #"[{"id":"m1","name":"Build box","url":"","template_id":null,"scope":null},"#
            + #"{"id":"template:c:t","name":"Sandbox","template_id":"t","scope":"chat"},"#
            + #"{"id":"tether:abc","name":""}]"#
        let machines = try JSONDecoder().decode([Machine].self, from: Data(text.utf8))
        #expect(machines.map(\.startsOnDemand) == [false, true, false])
        #expect(machines.map(\.isDevice) == [false, false, true])
        #expect(machines[1].scope == "chat")
        // A nameless machine shows its id.
        #expect(machines[2].displayName == "tether:abc")
    }

    /// Terminals added in Tether are devices too (`tether:<connection>:<service>`), and a device id is
    /// known as one while it's offline and off the server's list.
    @Test func tetherIdsAreDevices() {
        #expect(Machine.isDevice("tether:abc"))
        #expect(Machine.isDevice("tether:abc:docker"))
        #expect(!Machine.isDevice("template:c:t"))
        #expect(!Machine.isDevice("m1"))
    }

    @Test func newChatStartsOnTheLastPick() { keepingLastPick {
        let app = AppModel()
        let first = ChatController(app: app)
        first.selectMachine("m1")
        #expect(first.machineId == "m1")
        #expect(ChatController(app: app).machineId == "m1")

        // Choosing No machine is remembered too.
        first.selectMachine(nil)
        #expect(ChatController(app: app).machineId == nil)
    } }

    @Test func savedChatKeepsItsOwnMachine() { keepingLastPick {
        defer { UserDefaults.standard.removeObject(forKey: "chat.tools.machine-test-chat") }
        let app = AppModel()
        let chat = ChatController(app: app, chatId: "machine-test-chat")
        chat.selectMachine("m2")
        UserDefaults.standard.set("m3", forKey: ChatController.lastMachineKey)
        // Reopened, the chat has its own machine, not the last one picked elsewhere.
        #expect(ChatController(app: app, chatId: "machine-test-chat").machineId == "m2")
    } }

    @Test func machinePickedInTheWebAppTakesOver() throws {
        let app = AppModel()
        let chat = ChatController(app: app)
        chat.seed([], chatId: "c")
        chat.machineId = nil
        chat.applyForTesting(try ChatRecord(json: ["id": "c", "title": "T", "archived": false,
                                                   "chat": ["machine_id": "m9", "history": ["messages": [:]]]]))
        #expect(chat.machineId == "m9")
        // Older chats name it terminal_id.
        chat.applyForTesting(try ChatRecord(json: ["id": "c", "title": "T", "archived": false,
                                                   "chat": ["terminal_id": "m8", "history": ["messages": [:]]]]))
        #expect(chat.machineId == "m8")
        // A chat that names none keeps the one picked here.
        chat.applyForTesting(try ChatRecord(json: ["id": "c", "title": "T", "archived": false,
                                                   "chat": ["history": ["messages": [:]]]]))
        #expect(chat.machineId == "m8")
    }
}
