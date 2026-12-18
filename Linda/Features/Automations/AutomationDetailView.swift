import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One automation: what it does (prompt, model, where it answers, its schedule and next runs, when it
/// expires), Run Now and Pause or Resume, and its run history, each run opening the chat it answered in.
struct AutomationDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let item: AutomationItem
    let back: () -> Void
    @State private var openRun: String?

    private var store: AutomationStore { app.automations }
    /// Every run, newest first.
    private var runs: [AutomationRun] {
        (store.runs[item.id] ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                overview
                history
            }
            .frame(maxWidth: PageMetrics.maxWidth, alignment: .leading)
            #if os(iOS)
            .padding(.horizontal, 16)
            #else
            .padding(.horizontal, PageMetrics.horizontalInset)
            #endif
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .toolbar { toolbar }
        .task { await store.load(item.id, api: app.api) }
        .refreshable { await store.load(item.id, api: app.api) }
        .uiTestContainer("automation.detail")
    }

    // MARK: Header

    private var running: Bool { store.running.contains(item.id) }

    /// The name with whether it's on; the actions are in the toolbar.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(item.name).font(look.display(26)).lineLimit(2)
            Text(item.isActive ? "Active" : "Paused")
                .font(look.captionFont)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background((item.isActive ? Color.green : Palette.secondaryText).opacity(0.15), in: Capsule())
                .foregroundStyle(item.isActive ? Color.green : Palette.secondaryText)
                .uiTestID(item.isActive ? "automation.status.active" : "automation.status.paused")
            Spacer()
        }
    }

    /// Back to the list; Run Now, Pause or Resume and Edit; Open Last Chat and Delete in the ⋯ menu.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(action: back) { Label("Automations", systemImage: "chevron.left") }
                .help("All automations")
                .uiTestID("automation.back")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { Task { await store.run(item.id, api: app.api) } } label: {
                if running {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Run Now", systemImage: "play")
                }
            }
            .disabled(!item.canEdit || running)
            .help(running ? "Running…" : "Run Now")
            .uiTestID("automation.run")
            Button { Task { await store.toggle(item.id, api: app.api) } } label: {
                Label(item.isActive ? "Pause" : "Resume", systemImage: item.isActive ? "pause" : "arrow.clockwise")
            }
            .disabled(!item.canEdit)
            .help(item.isActive ? "Pause" : "Resume")
            .uiTestID("automation.toggle")
            if item.editableHere {
                Button { store.editing = .edit(item) } label: { Label("Edit", systemImage: "pencil") }
                    .help("Edit")
                    .uiTestID("automation.edit")
            }
            Menu {
                if let chat = item.lastRun?.openableChatId {
                    Button("Open Last Chat", systemImage: "bubble.left") { app.selection = .chat(chat) }
                }
                if item.userId == app.user?.id {
                    Divider()
                    Button("Delete…", systemImage: "trash", role: .destructive) { store.pendingDelete = item.id }
                        .uiTestID("automation.delete")
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .help("More")
            .uiTestID("automation.more")
        }
    }

    // MARK: Overview

    /// What it does and when, as flat rows split by dividers (the sheets' and Settings' rows), not a card.
    @ViewBuilder private var overview: some View {
        VStack(alignment: .leading, spacing: SheetMetrics.sectionGap) {
            SheetSection {
                switch item.action {
                case .prompt(let prompt, let model, let target):
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Prompt").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                        Text(prompt).font(look.uiFont).foregroundStyle(Palette.text).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, SheetMetrics.rowPadding)
                    SheetField("Model") { value(app.modelName(model)) }
                    SheetField("Answers in") {
                        value(target.isChannel ? "A channel (set on the web)" : target.newChat ? "A new chat each run" : "One ongoing chat")
                    }
                case .code(let model):
                    SheetField("Action", detail: "Runs without a model; its prompts go to \(app.modelName(model)). Edit it on the web.") {
                        value("Code")
                    }
                case .other:
                    SheetField("Action") { value("Set on the web") }
                }
            }
            SheetSection("Schedule") {
                SheetField("Repeats") { value(AutomationText.schedule(item)) }
                if item.isActive {
                    let upcoming = item.nextRuns.isEmpty ? item.nextRunAt.map { [$0] } ?? [] : Array(item.nextRuns.prefix(3))
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { index, date in
                        SheetField(index == 0 ? "Next run" : "Then") { value(AutomationText.full(date)) }
                    }
                }
                if let expires = item.expiresAt { SheetField("Expires") { value(AutomationText.full(expires)) } }
                if let url = webhookURL {
                    SheetField("Webhook", detail: url) {
                        Button("Copy") { copy(url) }.buttonStyle(SettingButtonStyle())
                    }
                }
            }
        }
        .uiTestID("automation.overview")
    }

    private func value(_ text: String) -> some View {
        Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.trailing)
    }

    private var webhookURL: String? {
        for trigger in item.triggers {
            if case .webhook(let token?, _) = trigger, let base = app.api?.baseURL {
                return base.appending(path: "/api/v1/automations/hooks/\(item.id)/\(token)").absoluteString
            }
        }
        return nil
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    // MARK: Runs

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Run history").font(look.sectionFont).foregroundStyle(Palette.secondaryText)
            if store.runs[item.id] == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else if runs.isEmpty {
                Text("No runs yet")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .uiTestID("automation.noRuns")
            } else {
                VStack(spacing: 0) {
                    ForEach(runs) { run in
                        Divider()
                        runRow(run)
                    }
                }
            }
        }
    }

    private func runRow(_ run: AutomationRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: run.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(run.succeeded ? Color.green : Color.red)
                Text(AutomationText.full(run.createdAt)).font(look.uiFont)
                Text(run.succeeded ? "Succeeded" : "Failed").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                Spacer()
                if run.error != nil || run.output != nil {
                    Button(openRun == run.id ? "Hide" : "Details") { openRun = openRun == run.id ? nil : run.id }
                        .buttonStyle(SettingButtonStyle())
                }
                if let chat = run.openableChatId {
                    Button("View Chat") { app.selection = .chat(chat) }
                        .buttonStyle(SettingButtonStyle())
                        .uiTestID("automation.run.viewChat")
                }
            }
            if let error = run.error, openRun == run.id || run.output == nil {
                Text(error).font(look.captionFont).foregroundStyle(Color.red).lineLimit(openRun == run.id ? nil : 2)
                    .textSelection(.enabled)
            }
            if openRun == run.id, let output = run.output {
                Text(output).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
        .padding(.vertical, SheetMetrics.rowPadding)
        .frame(minHeight: SheetMetrics.rowMinHeight)
        .uiTestID("automation.run.\(run.id)")
    }
}
