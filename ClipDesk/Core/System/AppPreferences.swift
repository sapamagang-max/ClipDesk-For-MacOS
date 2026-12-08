import Foundation

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
}

enum ManualPause: Equatable {
    case none
    case untilResumed
    case until(Date)

    func isPaused(now: Date) -> Bool {
        switch self {
        case .none: false
        case .untilResumed: true
        case .until(let date): date > now
        }
    }
}

struct HistoryPreferences: Equatable, Sendable {
    static let dayOptions = [1, 7, 30, 90]
    static let countOptions = [100, 500, 1_000, 2_000]
    static let quotaOptions = [100, 250, 500, 1_024]

    var days = 7
    var count = 2_000
    var quotaMiB = 500

    var validated: HistoryPreferences {
        HistoryPreferences(days: Self.dayOptions.contains(days) ? days : 7,
                           count: Self.countOptions.contains(count) ? count : 2_000,
                           quotaMiB: Self.quotaOptions.contains(quotaMiB) ? quotaMiB : 500)
    }
    var limits: HistoryLimits {
        let safe = validated
        return HistoryLimits(count: safe.count, bytes: safe.quotaMiB * 1024 * 1024,
                             lifetime: Double(safe.days) * 86_400)
    }
}
