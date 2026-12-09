import Foundation

public enum MappingError: Error, Equatable {
    case invalidDate, invalidTime, invalidTimeZone, nonexistentTime, ambiguousTime
    case conflictingFields, invalidRecurrence, invalidAlarm, unsupported
}

public struct ReminderDate: Codable {
    public enum Kind: String, Codable { case date, local, floating }
    public enum Fold: String, Codable { case earlier, later }
    public let kind: Kind
    public let date: String
    public let time: String?
    public let tzid: String?
    public let fold: Fold?

    public init(kind: Kind, date: String, time: String? = nil, tzid: String? = nil, fold: Fold? = nil) {
        self.kind = kind; self.date = date; self.time = time; self.tzid = tzid; self.fold = fold
    }

    public func components() throws -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        calendar.timeZone = utc
        let dateFields = date.split(separator: "-", omittingEmptySubsequences: false)
        guard dateFields.count == 3, dateFields[0].count == 4, dateFields[1].count == 2, dateFields[2].count == 2,
              let y = Self.decimal(dateFields[0]), let m = Self.decimal(dateFields[1]), let d = Self.decimal(dateFields[2]),
              (1...9999).contains(y), (1...12).contains(m), (1...31).contains(d)
        else { throw MappingError.invalidDate }
        var result = DateComponents(calendar: calendar, year: y, month: m, day: d)
        let units: Set<Calendar.Component> = [.year, .month, .day]
        guard let midnight = calendar.date(from: result), calendar.dateComponents(units, from: midnight).year == y,
              calendar.dateComponents(units, from: midnight).month == m, calendar.dateComponents(units, from: midnight).day == d
        else { throw MappingError.invalidDate }
        if kind == .date {
            guard time == nil, tzid == nil, fold == nil else { throw MappingError.conflictingFields }
            result.calendar = Calendar(identifier: .gregorian)
            return result
        }
        let parts = time?.split(separator: ":", omittingEmptySubsequences: false) ?? []
        guard parts.count == 2 || parts.count == 3, parts.allSatisfy({ $0.count == 2 }),
              let hour = Self.decimal(parts[0]), let minute = Self.decimal(parts[1]), hour < 24, minute < 60,
              let second = (parts.count == 3 ? Self.decimal(parts[2]) : 0), second < 60
        else { throw MappingError.invalidTime }
        result.hour = hour; result.minute = minute; result.second = second
        if kind == .floating {
            guard tzid == nil, fold == nil else { throw MappingError.conflictingFields }
            result.calendar = Calendar(identifier: .gregorian)
            return result
        }
        guard let tzid, TimeZone.knownTimeZoneIdentifiers.contains(tzid) || tzid == "UTC",
              let zone = TimeZone(identifier: tzid) else { throw MappingError.invalidTimeZone }
        calendar.timeZone = zone
        result.calendar = calendar; result.timeZone = zone
        let nominal = midnight.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60 + second))
        let offsets = Set((-8...8).map { zone.secondsFromGMT(for: nominal.addingTimeInterval(TimeInterval($0 * 21_600))) })
        let matches = offsets.map { nominal.addingTimeInterval(TimeInterval(-$0)) }.filter {
            let x = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0)
            return x.year == y && x.month == m && x.day == d && x.hour == hour && x.minute == minute && x.second == second
        }
        guard !matches.isEmpty else { throw MappingError.nonexistentTime }
        guard matches.count == 1 || fold != nil else { throw MappingError.ambiguousTime }
        guard matches.count != 1 || fold == nil else { throw MappingError.conflictingFields }
        // EventKit DateComponents cannot carry a fold selector. Never save an
        // explicitly resolved fold as ambiguous wall-clock components.
        if matches.count > 1 { throw MappingError.unsupported }
        return result
    }

    private static func decimal(_ value: Substring) -> Int? {
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(value)
    }
}

public struct ReminderRecurrence: Codable {
    public enum Frequency: String, Codable { case daily, weekly, monthly, yearly }
    public enum Day: String, Codable { case sun, mon, tue, wed, thu, fri, sat }
    public struct Weekday: Codable {
        public let day: Day
        public let ordinal: Int?
        public init(_ day: Day, ordinal: Int? = nil) { self.day = day; self.ordinal = ordinal }
    }
    public struct End: Codable {
        public let count: Int?
        public let date: ReminderDate?
        public init(count: Int) { self.count = count; self.date = nil }
        public init(date: ReminderDate) { self.count = nil; self.date = date }
    }
    public let frequency: Frequency
    public let interval: Int
    public let weekdays: [Weekday]?
    public let monthDays, months, yearDays, yearWeeks, positions: [Int]?
    public let end: End?

    public init(frequency: Frequency, interval: Int, weekdays: [Weekday]? = nil, monthDays: [Int]? = nil,
                months: [Int]? = nil, yearDays: [Int]? = nil, yearWeeks: [Int]? = nil,
                positions: [Int]? = nil, end: End? = nil) {
        self.frequency = frequency; self.interval = interval; self.weekdays = weekdays
        self.monthDays = monthDays; self.months = months; self.yearDays = yearDays
        self.yearWeeks = yearWeeks; self.positions = positions; self.end = end
    }

    public func validate() throws {
        func valid(_ values: [Int]?, max: Int, signed: Bool = true) -> Bool {
            guard let values else { return true }
            return !values.isEmpty && Set(values).count == values.count &&
                values.allSatisfy { $0 != 0 && (signed ? -max : 1) <= $0 && $0 <= max }
        }
        guard (1...99).contains(interval), valid(monthDays, max: 31), valid(months, max: 12, signed: false),
              valid(yearDays, max: 366), valid(yearWeeks, max: 53), valid(positions, max: 366)
        else { throw MappingError.invalidRecurrence }
        if let weekdays {
            guard !weekdays.isEmpty, weekdays.count <= 77,
                  Set(weekdays.map { "\($0.day.rawValue):\($0.ordinal ?? 0)" }).count == weekdays.count,
                  weekdays.allSatisfy({ weekday in
                      guard let o = weekday.ordinal else { return true }
                      return (frequency == .monthly || frequency == .yearly) && (-5...5).contains(o) && o != 0
                  }) else { throw MappingError.invalidRecurrence }
        }
        if frequency == .daily && [weekdays != nil, monthDays != nil, months != nil, yearDays != nil, yearWeeks != nil, positions != nil].contains(true) {
            throw MappingError.invalidRecurrence
        }
        guard (frequency == .monthly || frequency == .yearly || monthDays == nil),
              (frequency == .yearly || (months == nil && yearDays == nil && yearWeeks == nil)),
              (positions == nil || weekdays != nil || monthDays != nil || months != nil || yearDays != nil || yearWeeks != nil)
        else { throw MappingError.invalidRecurrence }
        if let end {
            switch (end.count, end.date) {
            case let (count?, nil) where (1...10_000).contains(count): break
            case let (nil, date?) where date.kind == .local: _ = try date.components()
            default: throw MappingError.invalidRecurrence
            }
        }
    }
}

public struct ReminderAlarm: Codable {
    public enum Kind: String, Codable { case absolute, relative, geofence }
    public enum Transition: String, Codable { case enter, exit }
    public let kind: Kind
    public let at: String?
    public let offsetSeconds: Int?
    public let name: String?
    public let latitude, longitude, radiusM: Double?
    public let transition: Transition?

    public init(at: String) {
        self.kind = .absolute; self.at = at; self.offsetSeconds = nil; self.name = nil
        self.latitude = nil; self.longitude = nil; self.radiusM = nil; self.transition = nil
    }
    public init(offsetSeconds: Int) {
        self.kind = .relative; self.at = nil; self.offsetSeconds = offsetSeconds; self.name = nil
        self.latitude = nil; self.longitude = nil; self.radiusM = nil; self.transition = nil
    }
    public init(name: String, latitude: Double, longitude: Double, radiusM: Double, transition: Transition) {
        self.kind = .geofence; self.at = nil; self.offsetSeconds = nil; self.name = name
        self.latitude = latitude; self.longitude = longitude; self.radiusM = radiusM; self.transition = transition
    }

    public enum Validated {
        case absolute(Date), relative(TimeInterval)
        case geofence(String, Double, Double, Double, Transition)
    }
    public func validated() throws -> Validated {
        let hasGeo = name != nil || latitude != nil || longitude != nil || radiusM != nil || transition != nil
        switch kind {
        case .absolute:
            guard !hasGeo, offsetSeconds == nil, let at,
                  at.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})$"#, options: .regularExpression) != nil,
                  let instant = ISO8601DateFormatter().date(from: at) else { throw MappingError.invalidAlarm }
            _ = try ReminderDate(kind: .date, date: String(at.prefix(10))).components()
            return .absolute(instant)
        case .relative:
            guard !hasGeo, at == nil, let offsetSeconds, (-604_800...0).contains(offsetSeconds)
            else { throw MappingError.invalidAlarm }
            return .relative(TimeInterval(offsetSeconds))
        case .geofence:
            guard at == nil, offsetSeconds == nil, let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name.utf8.count <= 200, let latitude, (-90...90).contains(latitude), let longitude,
                  (-180...180).contains(longitude), let radiusM, (50...10_000).contains(radiusM), let transition
            else { throw MappingError.invalidAlarm }
            return .geofence(name, latitude, longitude, radiusM, transition)
        }
    }
}
