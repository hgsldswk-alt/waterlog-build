import Foundation

enum PremiumFeature: String {
    case history, report, csv, card, cupImport, cupShare, groupSwitch
    case widgetLogging, widgetLayouts, lockScreenWidget, extraReminder, appearance
}

enum WidgetUpgrade: String, CaseIterable, Identifiable {
    case logging, homeLayouts, lockScreen

    var id: Self { self }
    var url: URL { URL(string: "waterlog://widget-\(rawValue.lowercased())")! }
    var feature: PremiumFeature {
        switch self {
        case .logging: return .widgetLogging
        case .homeLayouts: return .widgetLayouts
        case .lockScreen: return .lockScreenWidget
        }
    }
}

enum FreeEdition {
    static let entriesPerDay = 5
    static let historyDays = 7

    static func firstVisibleDay(at now: Date, in zone: TimeZone) -> String {
        let calendar = Days.calendar(in: zone)
        let start = calendar.date(byAdding: .day, value: 1 - historyDays, to: now) ?? now
        return Days.key(start, in: zone)
    }
}
