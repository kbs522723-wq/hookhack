import Foundation

public struct LocalDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    // 暦日の加減算には、端末の夏時間や週の開始曜日を持ち込まない。
    fileprivate static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        return calendar
    }()

    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let parts = DateComponents(year: year, month: month, day: day)
        let calendar = Self.utcCalendar
        guard let date = calendar.date(from: parts),
              calendar.component(.day, from: date) == day else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(_ date: Date, calendar: Calendar) {
        var iso = Self.utcCalendar
        iso.timeZone = calendar.timeZone
        let parts = iso.dateComponents([.era, .year, .month, .day], from: date)
        guard parts.era == 1, let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public init?(_ string: String) {
        let bytes = Array(string.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        let digits = bytes[0..<4] + bytes[5..<7] + bytes[8..<10]
        guard digits.allSatisfy({ (48...57).contains($0) }),
              let year = Int(String(decoding: bytes[0..<4], as: UTF8.self)),
              let month = Int(String(decoding: bytes[5..<7], as: UTF8.self)),
              let day = Int(String(decoding: bytes[8..<10], as: UTF8.self)) else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public var description: String {
        func padded(_ value: Int, width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: width - digits.count) + digits
        }
        return "\(padded(year, width: 4))-\(padded(month, width: 2))-\(padded(day, width: 2))"
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public func adding(days: Int) -> Self? {
        guard let utcDate, let date = Self.utcCalendar.date(byAdding: .day, value: days, to: utcDate) else {
            return nil
        }
        return Self(date, calendar: Self.utcCalendar)
    }

    public init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        let string = try field.decode(String.self)
        guard let value = Self(string) else {
            throw DecodingError.dataCorruptedError(in: field, debugDescription: "Invalid YYYY-MM-DD")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode(description)
    }

    fileprivate var utcDate: Date? {
        Self.utcCalendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}

public struct WeekRange: Equatable, Sendable {
    public let start: LocalDay
    public let end: LocalDay
    public let days: [LocalDay]

    public init?(containing day: LocalDay) {
        let calendar = LocalDay.utcCalendar
        guard let date = day.utcDate else { return nil }
        let daysSinceMonday = (calendar.component(.weekday, from: date) + 5) % 7
        var days: [LocalDay] = []
        for index in 0..<7 {
            guard let dateInWeek = calendar.date(byAdding: .day, value: index - daysSinceMonday, to: date),
                  let dayInWeek = LocalDay(dateInWeek, calendar: calendar) else { return nil }
            days.append(dayInWeek)
        }
        self.days = days
        start = days[0]
        end = days[6]
    }

    public init?(containing date: Date, calendar: Calendar) {
        guard let day = LocalDay(date, calendar: calendar) else { return nil }
        self.init(containing: day)
    }

    public func contains(_ day: LocalDay) -> Bool { start <= day && day <= end }
}
