import AppKit
import Observation
import Sparkle
import UserNotifications

/// In-app updates from GitHub Releases via Sparkle.
///
/// The feed (`SUFeedURL` in Info.plist) is `…/releases/latest/download/appcast.xml`, so publishing a GitHub
/// release that includes `appcast.xml` is all it takes to ship an update. Every update archive is verified
/// with the EdDSA public key (`SUPublicEDKey`) *and* must be code-signed by the same team, so nobody else
/// can push an update to users.
///
/// LocalFlow is a menu-bar app, so scheduled updates use Sparkle's "gentle reminders": instead of a window
/// popping up over whatever you're doing, you get a notification and an "Update Available" menu item.
@MainActor
@Observable
final class UpdateController: NSObject {
    /// Version string of an update that was found by a background check but not yet acted on.
    private(set) var availableVersion: String?
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    @ObservationIgnored private let notificationID = "LocalFlow.updateAvailable"

    /// Developer override for testing updates against a local feed; normal users never set this.
    /// (Safe: updates must still pass EdDSA + code-signature checks.)
    static let feedOverrideKey = "LocalFlowUpdateFeedURL"

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        // SPUUpdater is main-actor bound, so its KVO notifications arrive on the main thread.
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
        }
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        controller.startUpdater()
    }

    /// User-initiated check (menu / Settings / notification click). Brings a found update into focus.
    func checkForUpdates() {
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var lastCheckDate: Date? { controller.updater.lastUpdateCheckDate }

    static var currentVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    // MARK: - Reminder UI

    private func showReminder(for version: String) {
        availableVersion = version
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "LocalFlow \(version) is available"
            content.body = "Click to see what's new and install. Your settings and permissions are kept."
            try? await center.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: nil))
        }
    }

    private func clearReminder() {
        availableVersion = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationID])
    }
}

// MARK: - SPUUpdaterDelegate

extension UpdateController: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: Self.feedOverrideKey)
    }
}

// MARK: - Gentle reminders (SPUStandardUserDriverDelegate)

extension UpdateController: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Let Sparkle show its window only when it would be in immediate focus (e.g. right after launch);
    /// otherwise we show a notification + menu item and the user opens it when convenient.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !state.userInitiated else { return }
        showReminder(for: update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        clearReminder()
    }

    func standardUserDriverWillFinishUpdateSession() {
        clearReminder()
    }
}

// MARK: - Notification clicks

extension UpdateController: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == "LocalFlow.updateAvailable" else { return }
        await MainActor.run { self.checkForUpdates() }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
