import Foundation
import XCTest
@testable import ReminderMapping

final class MappingTests: XCTestCase {
    func testDateOnlyGregorianAndLeapDay() throws {
        let c = try ReminderDate(kind: .date, date: "2028-02-29").components()
        XCTAssertEqual(c.day, 29)
        XCTAssertEqual(c.calendar?.identifier, .gregorian)
        XCTAssertNil(c.hour)
        XCTAssertNil(c.timeZone)
        XCTAssertThrowsError(try ReminderDate(kind: .date, date: "2027-02-29").components())
        XCTAssertThrowsError(try ReminderDate(kind: .date, date: "2028-2-29").components())
        XCTAssertThrowsError(try ReminderDate(kind: .date, date: "2028-02-29", time: "09:00").components())
    }

    func testFloatingAndZonedDates() throws {
        XCTAssertNil(try ReminderDate(kind: .floating, date: "2027-02-28", time: "09:05").components().timeZone)
        let zoned = try ReminderDate(kind: .local, date: "2027-02-28", time: "09:05", tzid: "Europe/Moscow").components()
        XCTAssertEqual(zoned.timeZone?.identifier, "Europe/Moscow")
        XCTAssertEqual(zoned.hour, 9)
        XCTAssertThrowsError(try ReminderDate(kind: .local, date: "2027-02-28", time: "09:05", tzid: "X/False").components())
    }

    func testDSTGapAndFoldAreNotSilentlyAdjusted() {
        let ny = "America/New_York"
        XCTAssertThrowsError(try ReminderDate(kind: .local, date: "2027-03-14", time: "02:15", tzid: ny).components()) {
            XCTAssertEqual($0 as? MappingError, .nonexistentTime)
        }
        XCTAssertThrowsError(try ReminderDate(kind: .local, date: "2027-11-07", time: "01:15", tzid: ny).components()) {
            XCTAssertEqual($0 as? MappingError, .ambiguousTime)
        }
        XCTAssertThrowsError(try ReminderDate(kind: .local, date: "2027-11-07", time: "01:15", tzid: ny, fold: .later).components()) {
            XCTAssertEqual($0 as? MappingError, .unsupported)
        }
    }

    func testRecurrenceUnderstandsOrdinalDaysAndRejectsBadRules() throws {
        XCTAssertNoThrow(try ReminderRecurrence(frequency: .monthly, interval: 1, weekdays: [.init(.fri, ordinal: -1)], end: .init(count: 5)).validate())
        XCTAssertThrowsError(try ReminderRecurrence(frequency: .weekly, interval: 1, weekdays: [.init(.fri, ordinal: -1)]).validate())
        XCTAssertThrowsError(try ReminderRecurrence(frequency: .daily, interval: 0).validate())
        XCTAssertThrowsError(try ReminderRecurrence(frequency: .monthly, interval: 1, monthDays: [0]).validate())
        XCTAssertThrowsError(try ReminderRecurrence(frequency: .monthly, interval: 1, weekdays: [.init(.fri), .init(.fri)]).validate())
    }

    func testAlarmsRejectMalformedAndKeepExactInstant() throws {
        let alarm = try ReminderAlarm(at: "2027-01-02T09:00:00+03:00").validated()
        guard case let .absolute(instant) = alarm else { return XCTFail("expected absolute") }
        XCTAssertEqual(ISO8601DateFormatter().string(from: instant), "2027-01-02T06:00:00Z")
        XCTAssertThrowsError(try ReminderAlarm(at: "2027-02-30T00:00:00Z").validated())
        XCTAssertThrowsError(try ReminderAlarm(at: "2027-01-02T09:00:00").validated())
        XCTAssertThrowsError(try ReminderAlarm(offsetSeconds: 1).validated())
        XCTAssertNoThrow(try ReminderAlarm(offsetSeconds: -900).validated())
        XCTAssertThrowsError(try ReminderAlarm(name: "Test", latitude: 91, longitude: 0, radiusM: 200, transition: .exit).validated())
        XCTAssertThrowsError(try ReminderAlarm(name: "Test", latitude: .nan, longitude: 0, radiusM: 200, transition: .exit).validated())
    }
}

#if canImport(EventKit)
import EventKit

final class NativeMappingTests: XCTestCase {
    func testObjectsWithoutSavingToEventStore() throws {
        let recurrence = try ReminderRecurrence(frequency: .monthly, interval: 2, weekdays: [.init(.fri, ordinal: -1)], end: .init(count: 5)).eventKitRule()
        XCTAssertEqual(recurrence.frequency, .monthly)
        XCTAssertEqual(recurrence.interval, 2)
        XCTAssertEqual(recurrence.daysOfTheWeek?.first?.weekNumber, -1)
        XCTAssertEqual(recurrence.recurrenceEnd?.occurrenceCount, 5)
        let geo = try ReminderAlarm(name: "Test", latitude: 1, longitude: 2, radiusM: 200, transition: .exit).eventKitAlarm()
        XCTAssertEqual(geo.structuredLocation?.title, "Test")
        XCTAssertEqual(geo.structuredLocation?.geoLocation?.coordinate.longitude, 2)
        XCTAssertEqual(geo.structuredLocation?.radius, 200)
        XCTAssertEqual(geo.proximity, .leave)
        let timed = try ReminderAlarm(at: "2027-01-02T06:00:00Z").eventKitAlarm()
        XCTAssertNotNil(timed.absoluteDate)
    }
}
#endif
