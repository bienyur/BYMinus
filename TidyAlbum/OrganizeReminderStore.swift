import Combine
import Foundation
import UserNotifications

enum OrganizeReminderFrequency: String, CaseIterable {
    case weekly
    case halfMonth
    case monthly

    var titleKey: String {
        switch self {
        case .weekly: "每周"
        case .halfMonth: "每半个月"
        case .monthly: "每月"
        }
    }

    func trigger(from date: Date = Date(), calendar: Calendar = .current) -> UNNotificationTrigger {
        switch self {
        case .weekly:
            var components = calendar.dateComponents([.weekday, .hour, .minute], from: date)
            components.second = 0
            return UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        case .halfMonth:
            return UNTimeIntervalNotificationTrigger(timeInterval: 15 * 24 * 60 * 60, repeats: true)
        case .monthly:
            var components = calendar.dateComponents([.hour, .minute], from: date)
            // 每个月都有 28 日，月底开启的提醒也能在每个月送达。
            components.day = min(calendar.component(.day, from: date), 28)
            components.second = 0
            return UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        }
    }
}

@MainActor
final class OrganizeReminderStore: ObservableObject {
    enum Status {
        case ready
        case permissionRequired
        case systemDisabled
        case failed
        case previewScheduled
        case previewFailed
    }

    private static let enabledKey = "minus.notificationsEnabled"
    private static let frequencyKey = "minus.organizeReminderFrequency"
    private static let reminderID = "minus.organizeReminder"
    private static let previewIDs = (1...6).map { "\(reminderID).preview.\($0)" }

    static var showsPreview: Bool {
#if DEBUG
        true
#else
        ProcessInfo.processInfo.arguments.contains("--preview-organize-reminders")
#endif
    }

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private var needsRefresh = false

    @Published private(set) var isEnabled: Bool
    @Published private(set) var frequency: OrganizeReminderFrequency
    @Published private(set) var status: Status = .ready
    @Published private(set) var isUpdating = false

    init() {
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        let savedFrequency = defaults.string(forKey: Self.frequencyKey) ?? ""
        frequency = OrganizeReminderFrequency(rawValue: savedFrequency) ?? .weekly
    }

    func setEnabled(_ enabled: Bool) {
        guard !isUpdating, enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)

        if enabled {
            refresh(requestPermission: true)
        } else {
            cancelReminders()
            status = .ready
        }
    }

    func setFrequency(_ frequency: OrganizeReminderFrequency) {
        guard !isUpdating, frequency != self.frequency else { return }
        self.frequency = frequency
        defaults.set(frequency.rawValue, forKey: Self.frequencyKey)
        refresh()
    }

    func refresh(requestPermission: Bool = false) {
        refresh(requestPermission: requestPermission, preview: false)
    }

    func startPreview() {
        guard Self.showsPreview, !isUpdating else { return }
        refresh(requestPermission: true, preview: true)
    }

    private func refresh(requestPermission: Bool, preview: Bool) {
        guard isEnabled else { return }
        guard !isUpdating else {
            needsRefresh = true
            return
        }

        isUpdating = true
        Task {
            await syncReminder(requestPermission: requestPermission, preview: preview)
            while needsRefresh {
                needsRefresh = false
                await syncReminder(requestPermission: false, preview: false)
            }
            isUpdating = false
        }
    }

    private func syncReminder(requestPermission: Bool, preview: Bool) async {
        do {
            var authorization = await center.notificationSettings().authorizationStatus
            if authorization == .notDetermined, requestPermission {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
                authorization = await center.notificationSettings().authorizationStatus
            }

            switch authorization {
            case .authorized, .provisional, .ephemeral:
                if preview {
                    for request in Self.previewRequests(content: reminderContent()) {
                        try await center.add(request)
                    }
                    status = .previewScheduled
                } else {
                    try await scheduleReminder()
                    status = .ready
                }
            case .notDetermined:
                status = .permissionRequired
            default:
                cancelReminders()
                status = .systemDisabled
            }
        } catch {
            let identifiers = preview ? Self.previewIDs : [Self.reminderID]
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            status = preview ? .previewFailed : .failed
        }
    }

    private func scheduleReminder() async throws {
        let existing = await center.pendingNotificationRequests().first { $0.identifier == Self.reminderID }
        let content = reminderContent()
        let sameFrequency = existing?.content.userInfo["frequency"] as? String == frequency.rawValue
        if sameFrequency, existing?.content.title == content.title, existing?.content.body == content.body {
            return
        }

        let trigger = (sameFrequency ? existing?.trigger : nil) ?? frequency.trigger()
        let request = UNNotificationRequest(identifier: Self.reminderID, content: content, trigger: trigger)
        try await center.add(request)
    }

    private func reminderContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = L10n.text("整理提醒")
        content.body = L10n.text("抽一点时间，整理一下相册吧。")
        content.sound = .default
        content.userInfo = ["frequency": frequency.rawValue]
        return content
    }

    private static func previewRequests(content: UNNotificationContent) -> [UNNotificationRequest] {
        // iOS 的重复计时触发器至少间隔 60 秒，试发使用一组单次触发器。
        previewIDs.enumerated().map { index, identifier in
            let interval = TimeInterval((index + 1) * 10)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        }
    }

    private func cancelReminders() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.reminderID] + Self.previewIDs)
    }
}
