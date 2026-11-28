import Foundation
import UserNotifications

enum ReminderPermission: Equatable {
    case undetermined, denied, allowed
}

protocol ReminderClient {
    func permission() async -> ReminderPermission
    func requestPermission() async throws -> Bool
    func remove(identifiers: [String]) async
    func schedule(identifier: String, hour: Int, minute: Int) async throws
    func scheduleOnce(identifier: String, date: Date, zone: TimeZone) async throws
}

struct SystemReminderClient: ReminderClient {
    func permission() async -> ReminderPermission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .undetermined
        case .authorized, .provisional, .ephemeral: return .allowed
        default: return .denied
        }
    }

    func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func remove(identifiers: [String]) async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func schedule(identifier: String, hour: Int, minute: Int) async throws {
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: hour, minute: minute), repeats: true)
        try await schedule(identifier: identifier, trigger: trigger)
    }

    func scheduleOnce(identifier: String, date: Date, zone: TimeZone) async throws {
        let parts = Days.calendar(in: zone).dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: date)
        try await schedule(identifier: identifier, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    private func schedule(identifier: String, trigger: UNCalendarNotificationTrigger) async throws {
        let content = UNMutableNotificationContent()
        content.title = L.t("该喝杯水了")
        content.body = L.t("喝完就点一下，记下这一杯。")
        content.sound = .default
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}

struct ReminderService {
    static let identifier = "waterlog.daily"
    static let extraID = "waterlog.extra"
    static let previewID = "waterlog.extra.preview"
    let client: any ReminderClient

    func reconcile(_ settings: ReminderSettings, ask: Bool) async throws -> ReminderPermission {
        var permission = await client.permission()
        if settings.enabled && ask && permission == .undetermined {
            permission = try await client.requestPermission() ? .allowed : .denied
        }
        if settings.enabled && permission == .allowed {
            try await client.schedule(identifier: Self.identifier, hour: settings.hour, minute: settings.minute)
        } else {
            await client.remove(identifiers: [Self.identifier])
        }
        return permission
    }

    func reconcileExtra(_ settings: ReminderSettings, allowed: Bool, entitlement: Entitlement,
                        free: Bool, now: Date, zone: TimeZone) async throws {
        let slots = (0..<Entitlement.legacyTrialDays).map { "\(Self.extraID).\($0)" }
        let minutes = settings.enabled && allowed && entitlement.hasPro(at: now, free: free) ? settings.extraMinutes : nil
        guard let minutes, minutes != settings.hour * 60 + settings.minute else {
            await client.remove(identifiers: [Self.extraID] + slots)
            if !settings.enabled || !allowed { await cancelPreview() }
            return
        }
        if entitlement.purchasedPro || free {
            try await client.schedule(identifier: Self.extraID, hour: minutes / 60, minute: minutes % 60)
            await client.remove(identifiers: slots)
            return
        }
        await client.remove(identifiers: [Self.extraID])
        var date = now
        for (index, identifier) in slots.enumerated() {
            guard let next = Self.nextOccurrence(minutes: minutes, after: date, zone: zone), next < entitlement.trialEnd else {
                await client.remove(identifiers: Array(slots[index...]))
                return
            }
            try await client.scheduleOnce(identifier: identifier, date: next, zone: zone)
            date = next
        }
    }

    func schedulePreview(minutes: Int, at now: Date, zone: TimeZone) async throws {
        guard let next = Self.nextOccurrence(minutes: minutes, after: now, zone: zone) else { throw StorageError.invalidInput }
        try await client.scheduleOnce(identifier: Self.previewID, date: next, zone: zone)
    }

    func cancelPreview() async { await client.remove(identifiers: [Self.previewID]) }

    static func nextOccurrence(minutes: Int, after date: Date, zone: TimeZone) -> Date? {
        Days.calendar(in: zone).nextDate(after: date, matching: DateComponents(hour: minutes / 60, minute: minutes % 60),
                                        matchingPolicy: .nextTime)
    }
}
