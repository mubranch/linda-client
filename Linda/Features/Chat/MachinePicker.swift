//
//  MachinePicker.swift
//  Linda
//
//  The machine a chat's code and terminal tools run on, under the chat bar on the left.
//

import SwiftUI

/// Picks the chat's machine (an Open Terminal server, or one of the person's paired devices), with
/// whether each one answers. The choice is per chat, and a new chat starts on the last one picked.
struct MachinePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let chat: ChatController

    /// The widest the name gets, so the model picker on the right keeps its room on a phone.
    #if os(iOS)
    private static let labelWidth: CGFloat = 110
    #else
    private static let labelWidth: CGFloat = 160
    #endif

    private var selected: Machine? { chat.machineId.flatMap { id in app.machines.first { $0.id == id } } }

    private var label: String {
        if let selected { return selected.displayName }
        guard let id = chat.machineId else { return "No machine" }
        return Machine.isDevice(id) ? offlineDeviceName(id) : "Unavailable machine"
    }

    /// A Tether device is only on the server's list while it's connected: one that's gone is offline,
    /// under the name it had when last seen.
    private func offlineDeviceName(_ id: String) -> String { app.deviceNames[id] ?? "Your device" }

    var body: some View {
        PanelMenu(edge: .above, width: 290, debugName: "machine") {
            panel
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon(for: selected))
                    .font(.system(size: 12))
                    .overlay(alignment: .bottomTrailing) {
                        if chat.machineId != nil {
                            StatusDot(status: status(of: chat.machineId), size: 6)
                                .offset(x: 3, y: 2)
                        }
                    }
                Text(label)
                    .frame(maxWidth: Self.labelWidth, alignment: .leading)
            }
            .foregroundStyle(chat.machineId == nil ? Palette.secondaryText : Palette.text)
        }
        .buttonStyle(HoverButtonStyle(inset: 6))
        .font(look.labelFont)
        .lineLimit(1)
        .fixedSize()
        .hoverHighlight(padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .tip(chat.machineId == nil ? "Choose a machine for this chat" : "Machine: \(label)")
        .accessibilityLabel("Machine")
        .uiTestID("chat.machine")
        .accessibilityValue(label)
        .task(id: app.machines) { await app.checkMachines() }
    }

    @ViewBuilder private var panel: some View {
        let servers = app.machines.filter { !$0.isDevice }
        let devices = app.machines.filter(\.isDevice)

        row(id: nil, title: "No machine", detail: "Replies run no commands", icon: "nosign")

        if !servers.isEmpty {
            PanelDivider()
            PanelSectionLabel("Machines")
            ForEach(servers) { machine in machineRow(machine) }
        }
        if !devices.isEmpty {
            PanelDivider()
            PanelSectionLabel("Your devices")
            ForEach(devices) { machine in machineRow(machine) }
        }
        if let id = chat.machineId, selected == nil, Machine.isDevice(id) {
            PanelDivider()
            row(id: id, title: offlineDeviceName(id), detail: "Offline · Open Tether on it to reconnect",
                icon: "laptopcomputer", status: .offline)
        } else if let id = chat.machineId, selected == nil, !app.machines.isEmpty {
            PanelDivider()
            row(id: id, title: "Unavailable machine", detail: "No longer on the server", icon: "exclamationmark.triangle")
        }
        if app.machines.isEmpty {
            Text("No machines on this server. An admin adds them in Open WebUI under Settings › Integrations › Open Terminal, or connect a computer with Open WebUI Tether.")
                .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 6)
        }
        PanelDivider()
        Button("Check again", systemImage: "arrow.clockwise") {
            Task {
                await app.reloadTools()
                await app.checkMachines(force: true)
            }
        }
        .buttonStyle(PanelRowButtonStyle(keepsOpen: true))
        .labelStyle(PanelRowLabelStyle())
        .onAppear { Task { await app.checkMachines() } }
    }

    private func machineRow(_ machine: Machine) -> some View {
        row(id: machine.id, title: machine.displayName, detail: detail(machine), icon: icon(for: machine),
            status: status(of: machine.id))
    }

    private func row(id: String?, title: String, detail: String, icon: String, status: MachineStatus? = nil) -> some View {
        Button { chat.selectMachine(id) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .light)).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1)
                    HStack(spacing: 5) {
                        if let status { StatusDot(status: status, size: 6) }
                        Text(detail).lineLimit(1)
                    }
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 8)
                if chat.machineId == id {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(.tint)
                }
            }
        }
        .buttonStyle(PanelRowButtonStyle())
        .uiTestID("machine.row.\(id ?? "none")")
        .accessibilityAddTraits(chat.machineId == id ? .isSelected : [])
    }

    private func status(of id: String?) -> MachineStatus {
        guard let id else { return .offline }
        guard let machine = app.machines.first(where: { $0.id == id }) else { return .offline }
        return app.machineStatus[id] ?? (machine.startsOnDemand ? .onDemand : .checking)
    }

    private func detail(_ machine: Machine) -> String {
        switch status(of: machine.id) {
        case .checking: "Checking…"
        case .online: "Online"
        case .offline: "Not reachable"
        case .onDemand: machine.scope == "chat" ? "Starts for this chat when used" : "Starts when used"
        }
    }

    private func icon(for machine: Machine?) -> String {
        guard let machine else {
            guard let id = chat.machineId else { return "server.rack" }
            return Machine.isDevice(id) ? "laptopcomputer" : "exclamationmark.triangle"
        }
        return machine.isDevice ? "laptopcomputer" : "server.rack"
    }
}

/// A small colored dot for a machine's status: green online, gray offline, hollow while checking or on demand.
private struct StatusDot: View {
    let status: MachineStatus
    var size: CGFloat

    var body: some View {
        switch status {
        case .online: Circle().fill(Color.green).frame(width: size, height: size)
        case .offline: Circle().fill(Color.red.opacity(0.8)).frame(width: size, height: size)
        case .checking, .onDemand:
            Circle().strokeBorder(Palette.secondaryText, lineWidth: 1).frame(width: size, height: size)
        }
    }
}
