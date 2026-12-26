import Foundation
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
import BackgroundTasks
#endif

/// Tells about automation runs with a notification while Linda isn't in front: when the server says a run
/// ended (the socket's `automation:result`), and in the background — every 15 minutes on the Mac, and on
/// iPhone as a background refresh set for just after the next run. Each automation's last run told about is
/// remembered per account, so a run is told about once and the ones before Linda first looked never.
@MainActor
final class AutomationWatcher {
    static let shared = AutomationWatcher()

    /// Settings › Notifications › Automations; on unless turned off.
    static let enabledKey = "automations.notify"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var taskIdentifier: String { (Bundle.main.bundleIdentifier ?? "linda") + ".automations" }

    private weak var app: AppModel?
    private var checking = false
    /// A check was asked for while one ran: it runs again once that one is done, so a run that ended
    /// during it isn't missed.
    private var checkAgain = false
    #if os(macOS)
    private var activity: NSBackgroundActivityScheduler?
    #endif

    // MARK: Marks

    static func marksKey(account: String) -> String { "automations.seen.\(account)" }

    static func marks(account: String, in defaults: UserDefaults = .standard) -> AutomationAnnouncer.Marks {
        defaults.dictionary(forKey: marksKey(account: account)) as? AutomationAnnouncer.Marks ?? [:]
    }

    static func save(_ marks: AutomationAnnouncer.Marks, account: String, in defaults: UserDefaults = .standard) {
        defaults.set(marks, forKey: marksKey(account: account))
    }

    // MARK: Setup

    /// Called once at launch: the Mac's periodic check, and iPhone's background refresh handler (which iOS
    /// needs before launch ends). Neither asks for notification permission.
    #if !os(macOS)
    private var registered = false
    #endif

    func install(_ app: AppModel) {
        self.app = app
        #if os(macOS)
        guard activity == nil else { return }
        let scheduler = NSBackgroundActivityScheduler(identifier: Self.taskIdentifier)
        scheduler.repeats = true
        scheduler.interval = 15 * 60
        scheduler.tolerance = 5 * 60
        scheduler.qualityOfService = .utility
        scheduler.schedule { completion in
            Task { @MainActor in
                await AutomationWatcher.shared.check()
                completion(.finished)
            }
        }
        activity = scheduler
        #else
        // Once per launch: registering the same task again stops the app.
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { task in
            Task { @MainActor in AutomationWatcher.shared.handle(task) }
        }
        #endif
    }

    /// Asks for notification permission once there's something to tell about (an automation made or turned
    /// on, or the switch turned on); never at launch. False when the person said no.
    @discardableResult
    static func askPermission() async -> Bool {
        guard enabled, !underTest else { return false }
        return await ReplyNotifier.shared.requestPermission()
    }

    /// Under the UI test hook: no permission prompt and no notifications on the screen; the notices are kept
    /// for the test to read instead.
    static var underTest: Bool {
        #if DEBUG && os(macOS)
        Automation.isOn
        #else
        false
        #endif
    }
    private(set) var posted: [AutomationAnnouncer.Notice] = []
    /// What the last check did, for the test hook.
    private(set) var lastCheck: [String: String] = [:]

    private var account: String? {
        guard let app, let user = app.user else { return nil }
        return SpotlightStore.accountKey(server: app.serverURLString, userId: user.id)
    }

    /// A new automation: its first run is told about.
    func noteNew(_ id: String) {
        guard let account else { return }
        var marks = Self.marks(account: account)
        if marks[id] == nil { marks[id] = ""; Self.save(marks, account: account) }
    }

    // MARK: Checking

    /// Reads the automations, marks their latest runs, and tells about the new ones when it should.
    func check() async {
        guard !checking else { checkAgain = true; return }
        checking = true
        repeat {
            checkAgain = false
            await checkOnce()
        } while checkAgain
        checking = false
    }

    private func checkOnce() async {
        guard let app, app.api != nil, app.user != nil else { return }
        // A list read already under way may have started before the run ended: wait for it, then read afresh.
        for _ in 0..<100 where app.automations.refreshing { try? await Task.sleep(for: .milliseconds(100)) }
        await app.automations.refresh(api: app.api)
        guard !app.automations.unavailable else { return }
        guard let account else { return }
        let before = Self.marks(account: account)
        let (runs, marks) = AutomationAnnouncer.newRuns(in: app.automations.items, marks: before)
        let seenRuns = app.automations.items.map { "\($0.name)|\($0.lastRun?.id ?? "-")|\(before[$0.id] ?? "nil")" }.joined(separator: ";")
        Self.save(marks, account: account)
        lastCheck = ["new": runs.map(\.run.id).joined(separator: ","), "frontmost": "\(Self.isFrontmost)", "enabled": "\(Self.enabled)",
                     "items": "\(app.automations.items.count)", "runs": seenRuns]
        scheduleBackgroundCheck()
        let notificationsOn = Self.underTest ? true : !(await ReplyNotifier.shared.authorizationDenied())
        guard AutomationAnnouncer.shouldNotify(frontmost: Self.isFrontmost, notificationsOn: notificationsOn,
                                               automationsOn: Self.enabled) else { return }
        for (item, run) in runs {
            var content = run.output
            if run.succeeded, content == nil, item.lastRun?.id == run.id {
                content = (try? await app.api?.automationResult(item.id))?.content
            }
            let notice = AutomationAnnouncer.notice(name: item.name, succeeded: run.succeeded, content: content,
                                                    error: run.error, chatId: run.openableChatId)
            if Self.underTest { posted.append(notice) } else {
                ReplyNotifier.shared.post(notice, sound: app.userSettings.notificationSound)
            }
        }
    }

    /// iPhone: asks for a background refresh just after the next run (no sooner than 15 minutes), or none
    /// when nothing is scheduled or the notifications are off.
    func scheduleBackgroundCheck() {
        #if os(iOS)
        guard Self.enabled, let app, let date = AutomationAnnouncer.nextCheck(for: app.automations.items) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    #if os(iOS)
    private func handle(_ task: BGTask) {
        let work = Task { @MainActor in
            await check()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }
    #endif

    private static var isFrontmost: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }
}
