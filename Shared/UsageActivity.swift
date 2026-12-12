import Foundation

/// Rolling local calendar days. No paths, event timestamps or per-action logs.
struct UsageActivity {
    static let length = 365
    private let calendar = Calendar(identifier: .gregorian)
    let today: Date
    let start: Date

    init(endingAt date: Date = Date()) {
        today = calendar.startOfDay(for: date)
        start = calendar.date(byAdding: .day, value: 1 - Self.length, to: today)!
    }

    var firstWeekdayOffset: Int { (calendar.component(.weekday, from: start) + 5) % 7 }

    func key(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10000 + parts.month! * 100 + parts.day!
    }

    func recent(_ counts: [Int: Int]) -> [Int: Int] {
        let range = key(start)...key(today)
        return counts.filter { range.contains($0.key) && $0.value > 0 }
    }

    func days(_ counts: [Int: Int]) -> [(date: Date, count: Int)] {
        (0..<Self.length).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            return (date, counts[key(date)] ?? 0)
        }
    }
}

struct FinderUsage: Codable {
    var copyPathCount = 0
    var daily: [Int: Int]?

    mutating func recordCopy(at date: Date = Date()) {
        let window = UsageActivity(endingAt: date)
        copyPathCount = max(0, copyPathCount) + 1
        var counts = window.recent(daily ?? [:])
        counts[window.key(date), default: 0] += 1
        daily = counts
    }
}
