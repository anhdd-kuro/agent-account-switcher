import AppKit
import Foundation
import UserNotifications

extension AppDelegate {
    func configureNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([])
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            self?.refreshNotificationHealth(rebuildVisiblePanel: true)
        }
        refreshNotificationHealth()
    }

    func refreshNotificationHealth(rebuildVisiblePanel: Bool = false) {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self else { return }
                switch settings.authorizationStatus {
                case .authorized:
                    self.notificationHealthTitle = "Allowed"
                    self.notificationHealthTone = .green
                case .provisional:
                    self.notificationHealthTitle = "Quiet"
                    self.notificationHealthTone = .green
                case .notDetermined:
                    self.notificationHealthTitle = "Ask"
                    self.notificationHealthTone = .orange
                case .denied:
                    self.notificationHealthTitle = "Off"
                    self.notificationHealthTone = .red
                @unknown default:
                    self.notificationHealthTitle = "Unknown"
                    self.notificationHealthTone = .orange
                }

                if rebuildVisiblePanel, self.accountPanel?.isVisible == true {
                    self.refreshAccountPanelContentIfVisible()
                }
            }
        }
    }

    func sendNotification(
        title: String,
        subtitle: String,
        body: String,
        completion: ((String?) -> Void)? = nil
    ) {
        ensureNotificationAuthorization { [weak self] isAuthorized, message in
            guard let self else { return }
            guard isAuthorized else {
                if let completion {
                    DispatchQueue.main.async { completion(message ?? self.notificationSettingsMessage()) }
                }
                return
            }

            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = subtitle
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "codex-usage-\(UUID().uuidString)",
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
            )
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    NSLog("AI Account Switcher notification failed: \(error.localizedDescription)")
                }
                if let completion {
                    DispatchQueue.main.async { completion(error == nil ? nil : self.notificationSettingsMessage()) }
                }
            }
        }
    }

    func ensureNotificationAuthorization(_ completion: @escaping (Bool, String?) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                completion(true, nil)
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    if error != nil {
                        completion(false, self.notificationSettingsMessage())
                    } else if granted {
                        completion(true, nil)
                    } else {
                        completion(false, self.notificationSettingsMessage())
                    }
                }
            case .denied:
                completion(false, self.notificationSettingsMessage())
            @unknown default:
                completion(false, self.notificationSettingsMessage())
            }
        }
    }

    func notificationSettingsMessage() -> String {
        "Enable notifications for AI Account Switcher in System Settings > Notifications, then run Test Notification again. If it is not listed yet, quit and reopen the switcher once after this update."
    }

    func openNotificationSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.mohamedfuad.codexaccountswitcher",
            "x-apple.systempreferences:com.apple.preference.notifications?id=com.mohamedfuad.codexaccountswitcher",
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.notifications"
        ]

        for candidate in candidates {
            guard let url = URL(string: candidate) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }

        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/System Settings.app"),
            configuration: NSWorkspace.OpenConfiguration()
        )
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(macOS 11.0, *) {
            completionHandler([.banner, .sound])
        } else {
            completionHandler([.alert, .sound])
        }
    }

}
