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
        let saved = MachineDefault.stored()
        let setting = UserDefaults.standard.string(forKey: MachineDefault.settingKey)
        defer {
            MachineDefault.store(saved)
            UserDefaults.standard.set(setting, forKey: MachineDefault.settingKey)
        }
        UserDefaults.standard.removeObject(forKey: MachineDefault.settingKey)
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

    // MARK: A new chat's machine with no pick

    private var own: Machine { Machine(id: "own", name: "My Machine", url: "local://own") }
    private var typed: Machine { Machine(id: "lan", name: "Server", url: "http://192.168.1.20:8892") }
    private var beside: Machine { Machine(id: "loop", name: "Terminal", url: "http://127.0.0.1:8892") }

    /// The server's own machine is the one it gave a local:// address; a typed address is another kind.
    @Test func serversOwnMachineIsReadFromItsAddress() throws {
        let text = #"[{"id":"own","name":"My Machine","url":"local://own"},{"id":"lan","name":"S","url":"http://localhost:8000"},"#
            + #"{"id":"ssh","name":"S","url":"ssh://ssh"},{"id":"mine","name":"S","url":""},{"id":"old","name":"S"}]"#
        let machines = try JSONDecoder().decode([Machine].self, from: Data(text.utf8))
        #expect(machines.map(\.isServersOwn) == [true, false, false, false, false])
        #expect(MachineDefault.serversOwn(in: machines) == "own")
    }

    @Test func neverPickedStartsOnTheServersOwnMachine() {
        #expect(MachineDefault.forNewChat(pick: .never, machines: [typed, own], available: true) == "own")
        // None on the list (as an ordinary user sees it too): the chat starts on no machine, as before.
        #expect(MachineDefault.forNewChat(pick: .never, machines: [typed], available: true) == nil)
        #expect(MachineDefault.forNewChat(pick: .never, machines: [], available: true) == nil)
        // The server's switch for machines is off.
        #expect(MachineDefault.forNewChat(pick: .never, machines: [own], available: false) == nil)
    }

    /// Never a device or a machine started from a template, whatever its address, and never one of two.
    @Test func defaultIsOnlyACertainServerMachine() {
        let device = Machine(id: "tether:abc", name: "Laptop", url: "local://x")
        let template = Machine(id: "template:c:t", name: "Sandbox", templateId: "t", url: "local://t")
        #expect(MachineDefault.forNewChat(pick: .never, machines: [device, template], available: true) == nil)
        let second = Machine(id: "own2", name: "Other", url: "local://own2")
        #expect(MachineDefault.forNewChat(pick: .never, machines: [own, second], available: true) == nil)
    }

    /// With no local:// machine, the one at a loopback address is the server's own.
    @Test func loopbackAddressCountsAsTheServersOwn() {
        func loop(_ url: String?) -> Bool { Machine(id: "m", name: "M", url: url).isLoopback }
        #expect(loop("http://127.0.0.1:8892") && loop("http://localhost:8000") && loop("https://LOCALHOST") && loop("http://[::1]:8000"))
        #expect(loop("http://127.8.0.1") && loop("http://127.0.0.1/path"))
        #expect(!loop("http://192.168.1.112:8892") && !loop("http://terminal:8000") && !loop("http://127.0.0.1.example.com"))
        #expect(!loop("http://localhost.example.com") && !loop("http://1270.0.0.1") && !loop("local://x") && !loop("") && !loop(nil))

        #expect(MachineDefault.forNewChat(pick: .never, machines: [typed, beside], available: true) == "loop")
        // The machine Open WebUI installed itself outranks it.
        #expect(MachineDefault.forNewChat(pick: .never, machines: [beside, own], available: true) == "own")
        // Two at loopback addresses: no telling which, so none.
        let second = Machine(id: "loop2", name: "Other", url: "http://localhost:9000")
        #expect(MachineDefault.forNewChat(pick: .never, machines: [beside, second], available: true) == nil)
        // Two local:// machines are not settled by a loopback one.
        let own2 = Machine(id: "own2", name: "Other", url: "local://own2")
        #expect(MachineDefault.forNewChat(pick: .never, machines: [own, own2, beside], available: true) == nil)
        // Never a device or a template machine, and nothing while machines are switched off.
        let device = Machine(id: "tether:abc", name: "Laptop", url: "http://127.0.0.1:1")
        let template = Machine(id: "template:c:t", name: "Sandbox", templateId: "t", url: "http://localhost:1")
        #expect(MachineDefault.forNewChat(pick: .never, machines: [device, template], available: true) == nil)
        #expect(MachineDefault.forNewChat(pick: .never, machines: [beside], available: false) == nil)
    }

    // MARK: Settings › General › Default machine

    @Test func settingWinsOverAutomatic() {
        let list = [typed, beside]
        #expect(MachineDefault.forNewChat(pick: .never, setting: .automatic, machines: list, available: true) == "loop")
        #expect(MachineDefault.forNewChat(pick: .never, setting: .machine("lan"), machines: list, available: true) == "lan")
        #expect(MachineDefault.forNewChat(pick: .never, setting: .none, machines: list, available: true) == nil)
        // The server's switch for machines is off.
        #expect(MachineDefault.forNewChat(pick: .never, setting: .machine("lan"), machines: list, available: false) == nil)
    }

    /// A machine or No Machine in the setting comes before the last pick in a chat; Automatic follows the pick.
    @Test func settingWinsOverTheLastPick() {
        let list = [typed, beside]
        #expect(MachineDefault.forNewChat(pick: .machine("loop"), setting: .machine("lan"), machines: list, available: true) == "lan")
        #expect(MachineDefault.forNewChat(pick: .none, setting: .machine("lan"), machines: list, available: true) == "lan")
        #expect(MachineDefault.forNewChat(pick: .machine("lan"), setting: .none, machines: list, available: true) == nil)
        #expect(MachineDefault.forNewChat(pick: .machine("lan"), setting: .automatic, machines: list, available: true) == "lan")
        #expect(MachineDefault.forNewChat(pick: .none, setting: .automatic, machines: list, available: true) == nil)
    }

    /// A chosen machine that left the list, or a device, gives way to the last pick and then to Automatic.
    @Test func settingGoneFromTheListFallsBack() {
        #expect(MachineDefault.forNewChat(pick: .never, setting: .machine("gone"), machines: [typed, beside], available: true) == "loop")
        #expect(MachineDefault.forNewChat(pick: .never, setting: .machine("gone"), machines: [typed], available: true) == nil)
        #expect(MachineDefault.forNewChat(pick: .machine("lan"), setting: .machine("gone"), machines: [typed, beside], available: true) == "lan")
        #expect(MachineDefault.forNewChat(pick: .none, setting: .machine("gone"), machines: [typed, beside], available: true) == nil)
        let device = Machine(id: "tether:abc", name: "Laptop")
        #expect(MachineDefault.forNewChat(pick: .never, setting: .machine("tether:abc"), machines: [device, beside], available: true) == "loop")
        #expect(MachineDefault.offered([device, typed]).map(\.id) == ["lan"])
    }

    @Test func settingIsStoredAsText() {
        #expect(MachineDefault.Setting(raw: "") == .automatic && MachineDefault.Setting(raw: "none") == .none)
        #expect(MachineDefault.Setting(raw: "m1") == .machine("m1"))
        #expect([MachineDefault.Setting.automatic, .none, .machine("m1")].map(\.raw) == ["", "none", "m1"])
    }

    /// A change of the setting reaches a new chat that is already open, unless the person picked there.
    @Test func settingChangeReachesTheOpenNewChat() { keepingLastPick {
        MachineDefault.store(.never)
        let app = AppModel()
        app.setMachinesForTesting([typed, beside])
        let chat = ChatController(app: app)
        #expect(chat.machineId == "loop")
        UserDefaults.standard.set("lan", forKey: MachineDefault.settingKey)
        chat.takeDefaultMachine()
        #expect(chat.machineId == "lan")
        #expect(ChatController(app: app).machineId == "lan")
        UserDefaults.standard.set("none", forKey: MachineDefault.settingKey)
        chat.takeDefaultMachine()
        #expect(chat.machineId == nil)

        chat.selectMachine("loop")
        UserDefaults.standard.set("lan", forKey: MachineDefault.settingKey)
        chat.takeDefaultMachine()
        #expect(chat.machineId == "loop")
        // The next new chat starts on the setting's machine, and on the pick once the setting is Automatic.
        #expect(ChatController(app: app).machineId == "lan")
        UserDefaults.standard.removeObject(forKey: MachineDefault.settingKey)
        #expect(ChatController(app: app).machineId == "loop")
    } }

    @Test func ownPickComesBeforeTheDefault() {
        #expect(MachineDefault.forNewChat(pick: .machine("lan"), machines: [typed, own], available: true) == "lan")
        #expect(MachineDefault.forNewChat(pick: .none, machines: [typed, own], available: true) == nil)
    }

    @Test func noMachineIsRememberedAsAPick() { keepingLastPick {
        MachineDefault.store(.never)
        #expect(MachineDefault.stored() == .never)
        let app = AppModel()
        app.setMachinesForTesting([typed, own])
        let chat = ChatController(app: app)
        #expect(chat.machineId == "own")
        // The default is not a pick: nothing is stored until the person chooses.
        #expect(MachineDefault.stored() == .never)

        chat.selectMachine(nil)
        #expect(MachineDefault.stored() == .none)
        #expect(ChatController(app: app).machineId == nil)

        chat.selectMachine("lan")
        #expect(MachineDefault.stored() == .machine("lan"))
        #expect(ChatController(app: app).machineId == "lan")
    } }

    /// The list can load after the chat was made: the chat takes the default then, unless the person chose.
    @Test func defaultArrivesWithTheList() { keepingLastPick {
        MachineDefault.store(.never)
        let app = AppModel()
        let chat = ChatController(app: app)
        #expect(chat.machineId == nil)
        app.setMachinesForTesting([own])
        chat.takeDefaultMachine()
        #expect(chat.machineId == "own")

        let other = ChatController(app: AppModel())
        other.selectMachine(nil)
        MachineDefault.store(.never)
        app.setMachinesForTesting([own])
        other.takeDefaultMachine()
        #expect(other.machineId == nil)
    } }

    @Test func foldersMachineWinsOverTheDefault() { keepingLastPick {
        MachineDefault.store(.never)
        let app = AppModel()
        app.setMachinesForTesting([typed, own])
        var folder = ChatFolder(id: "f", name: "Work")
        folder.machineId = "lan"
        app.setFoldersForTesting([folder, ChatFolder(id: "g", name: "Plain")])
        let chat = ChatController(app: app)
        chat.newChatFolderId = "f"
        #expect(chat.machineId == "lan")
        chat.takeDefaultMachine()
        #expect(chat.machineId == "lan")
        // A folder with no machine of its own leaves the default.
        let plain = ChatController(app: app)
        plain.newChatFolderId = "g"
        #expect(plain.machineId == "own")
    } }

    /// A saved chat is never given the default.
    @Test func savedChatIsLeftAlone() { keepingLastPick {
        MachineDefault.store(.never)
        let app = AppModel()
        app.setMachinesForTesting([own])
        let chat = ChatController(app: app, chatId: "machine-default-saved")
        #expect(chat.machineId == nil)
        chat.takeDefaultMachine()
        #expect(chat.machineId == nil)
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
