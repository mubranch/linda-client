//
//  MachineDefault.swift
//  Linda
//
//  The machine a new chat starts on.
//

import Foundation

/// The machine of a new chat. The person's last pick comes first, and "No Machine" is a pick too. With no
/// pick, the chat starts on what Settings › General › Default machine says: a machine, none, or (Automatic) the
/// machine on Open WebUI's own computer, when the server's list says which one that is.
/// Open WebUI (0.14.1) has no default machine of its own: its web app keeps the last pick in the browser.
nonisolated enum MachineDefault {
    enum Pick: Equatable, Sendable {
        /// Nothing was ever picked on this server.
        case never
        /// "No Machine" was picked.
        case none
        case machine(String)
    }

    /// Set while the last pick is "No Machine"; `ChatController.lastMachineKey` holds a picked machine.
    static let pickedNoneKey = "machines.pickedNone"

    static func stored(in defaults: UserDefaults = .standard) -> Pick {
        if let id = defaults.string(forKey: ChatController.lastMachineKey) { return .machine(id) }
        return defaults.bool(forKey: pickedNoneKey) ? .none : .never
    }

    static func store(_ pick: Pick, in defaults: UserDefaults = .standard) {
        switch pick {
        case .never:
            defaults.removeObject(forKey: ChatController.lastMachineKey)
            defaults.removeObject(forKey: pickedNoneKey)
        case .none:
            defaults.removeObject(forKey: ChatController.lastMachineKey)
            defaults.set(true, forKey: pickedNoneKey)
        case .machine(let id):
            defaults.set(id, forKey: ChatController.lastMachineKey)
            defaults.removeObject(forKey: pickedNoneKey)
        }
    }

    /// Settings › General › Default machine: what a new chat starts on.
    enum Setting: Equatable, Sendable {
        /// The last pick in a chat, then the server's own machine, when the list says which one that is.
        case automatic
        case none
        case machine(String)

        init(raw: String) { self = raw.isEmpty ? .automatic : raw == Self.noneRaw ? .none : .machine(raw) }
        var raw: String {
            switch self { case .automatic: ""; case .none: Self.noneRaw; case .machine(let id): id }
        }
        static let noneRaw = "none"
    }

    /// UserDefaults key of the setting, as `Setting.raw`.
    static let settingKey = "machines.default"

    static func setting(in defaults: UserDefaults = .standard) -> Setting {
        Setting(raw: defaults.string(forKey: settingKey) ?? "")
    }

    /// The machine a new chat starts on, or nil for none: what the setting names, a machine or No Machine;
    /// while the setting is Automatic, the person's last pick in a chat ("No Machine" included), then the
    /// server's own machine. A chosen machine that left the server's list, or is one of the person's devices,
    /// gives way to Automatic. `available` is the server's switch for machines.
    static func forNewChat(pick: Pick, setting: Setting = .automatic, machines: [Machine], available: Bool) -> String? {
        switch setting {
        case .none: return nil
        case .machine(let id) where available && offered(machines).contains { $0.id == id }: return id
        case .machine, .automatic:
            switch pick {
            case .machine(let id): return id
            case .none: return nil
            case .never: return available ? serversOwn(in: machines) : nil
            }
        }
    }

    /// The machines the setting offers: the servers. A device is on the list only while it's connected.
    static func offered(_ machines: [Machine]) -> [Machine] { machines.filter { !$0.isDevice } }

    /// The one machine on the list that runs on Open WebUI's own computer, or nil when there is none, more
    /// than one, or the list doesn't say: the one Open WebUI installed itself (local://), else the one it
    /// reaches at a loopback address. Never one of the person's devices or a machine started from a template.
    static func serversOwn(in machines: [Machine]) -> String? {
        let servers = machines.filter { !$0.isDevice && !$0.startsOnDemand }
        let own = servers.filter(\.isServersOwn)
        if !own.isEmpty { return own.count == 1 ? own[0].id : nil }
        let loopback = servers.filter(\.isLoopback)
        return loopback.count == 1 ? loopback[0].id : nil
    }
}
