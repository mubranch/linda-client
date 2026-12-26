//
//  ChatComputerUse.swift
//  Linda
//
//  What a chat's settings say about screens: the Screen row under Runs On, on the Mac.
//

import Foundation

/// The Screen row of a chat's settings, or nil where the chat can use no screen: the row is then absent, never
/// greyed out. There is no switch: picking a screen is what lets the model use one. The iPhone has no such row
/// ("Computer use stays on the computer").
nonisolated enum ChatComputerUse: Equatable, Sendable {
    /// Cua Driver is the choice and ready: a picker with None and this Mac.
    case thisMac
    /// Tether is the choice and the chat's terminal is one of the person's devices: that device's screen comes
    /// with the machine. The server adds Tether's desktop tool to every request that names the machine, and a
    /// request can't leave one of a machine's tools out, so there is nothing here to pick.
    case device(name: String)

    /// - Parameters:
    ///   - cuaActive: Cua Driver is the choice and its tool is on the server (`AppModel.cuaActive`).
    ///   - deviceName: the name of the device with that machine id, as last seen.
    static func row(driver: DesktopDriver, cuaActive: Bool, machineId: String?, deviceName: (String) -> String) -> ChatComputerUse? {
        switch driver {
        case .cua: cuaActive ? .thisMac : nil
        case .tether: machineId.flatMap { Machine.isDevice($0) ? .device(name: deviceName($0)) : nil }
        }
    }

    static let none = "None"
    static let noneDetail = "The model can't see or use a screen"
    static let thisMacDetail = "Through Cua Driver"
    static let deviceDetail = "Comes with the terminal's machine"

    /// Whether a chat has this Mac as its screen, from what is saved for it. A new chat has none. Before the
    /// picker the Linda Computer Use tool was on in every chat until switched off, so "on" was saved only for a
    /// chat where it was switched off and on again: a chat with nothing saved keeps this Mac only when one of
    /// its replies used it (`usedBefore`), and a chat where it was switched off stays off.
    static func usesThisMac(on: Bool, off: Bool, usedBefore: Bool) -> Bool { !off && (on || usedBefore) }

    /// The text under Runs On, for what is picked.
    /// - Parameters:
    ///   - terminal: the terminal's name, nil for none. `offline`: it doesn't answer.
    ///   - screen: the screen's name, nil for none. `withTerminal`: it is the terminal's own (Tether).
    static func footer(terminal: String?, offline: Bool = false, screen: String?, withTerminal: Bool = false) -> String {
        var parts: [String] = []
        if let terminal {
            parts.append(offline ? "\(terminal) is offline. Replies run no commands until it is back, or pick another machine."
                         : "Commands and files run on \(terminal).")
        } else if screen == nil {
            return "Nothing is picked: replies run no commands and the model uses no screen."
        }
        if let screen, !(offline && withTerminal) {
            parts.append(withTerminal ? "The model can see and operate its screen too: to leave the screen out, pick a server or None."
                         : "The model can see and operate \(screen). A green border shows while it does.")
        }
        if terminal == nil { parts.append("With no terminal, replies run no commands.") }
        return parts.joined(separator: " ")
    }
}
