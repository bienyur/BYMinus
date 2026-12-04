import Foundation

struct DailyBlindBoxWidgetSnapshot: Codable, Equatable {
    enum Status: Equatable {
        case ready
        case needsAccess
        case remaining(Int)
    }

    static let kind = "com.bieny.minus.daily-blind-box"
    static let openURL = URL(string: "com.bieny.minus://organize/daily-blind-box")!
    private static let appGroup = "group.com.bieny.minus"
    private static let storageKey = "dailyBlindBoxWidget.snapshot"

    let day: Date
    let remainingCount: Int?
    let language: String

    init(date: Date, remainingCount: Int?, language: String, calendar: Calendar = .autoupdatingCurrent) {
        day = calendar.startOfDay(for: date)
        self.remainingCount = remainingCount
        self.language = language
    }

    func status(on date: Date, calendar: Calendar = .autoupdatingCurrent) -> Status {
        guard let remainingCount else { return .needsAccess }
        guard calendar.isDate(day, inSameDayAs: date) else { return .ready }
        return .remaining(remainingCount)
    }

    static func read(from defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> Self? {
        guard let data = defaults?.data(forKey: storageKey) else { return nil }
        return try? PropertyListDecoder().decode(Self.self, from: data)
    }

    func writeIfChanged(to defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> Bool {
        guard let defaults, Self.read(from: defaults) != self,
              let data = try? PropertyListEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.storageKey)
        return true
    }
}
