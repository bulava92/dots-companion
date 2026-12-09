#if canImport(EventKit)
import CoreLocation
import EventKit
import Foundation

public extension ReminderRecurrence {
    func eventKitRule() throws -> EKRecurrenceRule {
        try validate()
        let f: EKRecurrenceFrequency
        switch frequency {
        case .daily: f = .daily
        case .weekly: f = .weekly
        case .monthly: f = .monthly
        case .yearly: f = .yearly
        }
        let days = weekdays?.map { entry -> EKRecurrenceDayOfWeek in
            let day: EKWeekday
            switch entry.day {
            case .sun: day = .sunday
            case .mon: day = .monday
            case .tue: day = .tuesday
            case .wed: day = .wednesday
            case .thu: day = .thursday
            case .fri: day = .friday
            case .sat: day = .saturday
            }
            if let ordinal = entry.ordinal { return EKRecurrenceDayOfWeek(day, weekNumber: ordinal) }
            return EKRecurrenceDayOfWeek(day)
        }
        let endRule: EKRecurrenceEnd?
        if let count = end?.count {
            endRule = EKRecurrenceEnd(occurrenceCount: count)
        } else if let ruleDate = end?.date {
            let components = try ruleDate.components()
            guard let instant = components.date else { throw MappingError.invalidRecurrence }
            endRule = EKRecurrenceEnd(end: instant)
        } else { endRule = nil }
        func boxed(_ a: [Int]?) -> [NSNumber]? { a?.map { NSNumber(value: $0) } }
        return EKRecurrenceRule(recurrenceWith: f, interval: interval, daysOfTheWeek: days,
                                daysOfTheMonth: boxed(monthDays), monthsOfTheYear: boxed(months),
                                weeksOfTheYear: boxed(yearWeeks), daysOfTheYear: boxed(yearDays),
                                setPositions: boxed(positions), end: endRule)
    }
}

public extension ReminderAlarm {
    func eventKitAlarm() throws -> EKAlarm {
        switch try validated() {
        case let .absolute(instant): return EKAlarm(absoluteDate: instant)
        case let .relative(offset): return EKAlarm(relativeOffset: offset)
        case let .geofence(name, latitude, longitude, radius, transition):
            let location = EKStructuredLocation(title: name)
            location.geoLocation = CLLocation(latitude: latitude, longitude: longitude)
            location.radius = radius
            let alarm = EKAlarm(relativeOffset: 0)
            alarm.structuredLocation = location
            alarm.proximity = transition == .enter ? .enter : .leave
            return alarm
        }
    }
}
#endif
