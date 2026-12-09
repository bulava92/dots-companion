import EventKit
import Foundation
import ReminderMapping
import ReminderCore
import XCTest
@testable import EventKitAdapter

final class NativeFieldsTests: XCTestCase {
    func testExactAlarmRuleReverseMapsAndFailClosed() throws {
        let display = try ReminderAlarm(at:"2026-11-24T15:00:00Z").eventKitAlarm()
        XCTAssertTrue(RichNative.canReplaceAlarm(display))
        // Some EventKit constructors normalize to integral seconds before an
        // object even enters the mapper. Verify the comparison on raw Dates,
        // and require round-trip rejection whenever EventKit retains fractions.
        let epoch=Date(timeIntervalSince1970:1_800_000_000)
        let fractional=epoch.addingTimeInterval(0.5)
        XCTAssertFalse(RichNative.sameInstant(epoch,fractional))
        let fractionalAlarm=EKAlarm(absoluteDate:fractional)
        if fractionalAlarm.absoluteDate==fractional {
            XCTAssertFalse(RichNative.canReplaceAlarm(fractionalAlarm))
        }
        let fractionalRule=EKRecurrenceRule(recurrenceWith:.daily,interval:1,end:.init(end:fractional))
        if fractionalRule.recurrenceEnd?.endDate==fractional {
            XCTAssertFalse(RichNative.canReplaceRule(fractionalRule))
        }
        let unrelated = EKAlarm()
        unrelated.structuredLocation = EKStructuredLocation(title:"Without coordinates")
        unrelated.proximity = .enter
        XCTAssertFalse(RichNative.canReplaceAlarm(unrelated))
        let rule = try ReminderRecurrence(frequency:.daily, interval:3, end:.init(count:6)).eventKitRule()
        XCTAssertTrue(RichNative.canReplaceRule(rule))
        XCTAssertEqual(RichNative.rule(rule)["interval"] as? Int,3)
    }
    func testDateOnlyDoesNotBecomeMidnight() throws {
        let due=try ReminderDate(kind:.date,date:"2028-02-29").components()
        let o=RichNative.dateValue(due)
        XCTAssertEqual(o["kind"] as? String,"date")
        XCTAssertEqual(o["date"] as? String,"2028-02-29")
        XCTAssertNil(o["time"])
        XCTAssertNil(o["tzid"])
    }
    func testDateOnlyCreateAcceptsOnlyExactAppleDerivedStart() {
        let expected:[String:Any]=["title":"synthetic","due":["kind":"date","date":"2026-11-24"],"alarms":[]]
        let derived=["kind":"floating","date":"2026-11-24","time":"00:00:00"]
        var actual=expected
        actual["start"]=derived
        XCTAssertEqual(RichNative.writeMismatches(expected,actual,allowDerivedStart:true),[])
        XCTAssertEqual(RichNative.writeMismatches(expected,actual,allowDerivedStart:false),["start"])
        actual["start"] = ["kind":"floating","date":"2026-11-25","time":"00:00:00"]
        XCTAssertEqual(RichNative.writeMismatches(expected,actual,allowDerivedStart:true),["start"])
        actual["start"] = ["kind":"local","date":"2026-11-24","time":"00:00:00","tzid":"Europe/Moscow"]
        XCTAssertEqual(RichNative.writeMismatches(expected,actual,allowDerivedStart:true),["start"])
        actual["start"]=derived
        actual["alarms"] = ["unexpected"]
        XCTAssertEqual(RichNative.writeMismatches(expected,actual,allowDerivedStart:true),["alarms"])
        actual=expected
        actual["start"]=["kind":"floating","date":"2026-11-24","time":"00:30:00"]
        XCTAssertEqual(RichNative.writeMismatches(expected,actual,allowDerivedStart:true),["start"])
    }

    func testExplicitZoneCannotBecomeFloatingAndStillConfirm() throws {
        let zoned=try ReminderDate(kind:.local,date:"2026-11-25",time:"18:30:00",tzid:"Europe/Moscow").components()
        let floating=try ReminderDate(kind:.floating,date:"2026-11-25",time:"18:30:00").components()
        XCTAssertTrue(RichNative.wireDateMatches(zoned,zoned))
        XCTAssertFalse(RichNative.wireDateMatches(zoned,floating))
        XCTAssertFalse(RichNative.wireDateMatches(zoned,nil))
        XCTAssertEqual(RichNative.writeMismatches(["due":RichNative.dateValue(zoned)],
                      ["due":RichNative.dateValue(floating)],allowDerivedStart:false),["due"])
    }

    func testMalformedDateBindsOriginalRequestBeforeValidation() throws {
        let id="12345678-1234-4234-8234-123456789abc"
        let bytes=Data(("{\"requestID\":\""+id+"\",\"operation\":\"create\",\"listID\":\"safe\",\"title\":\"test\",\"due\":{\"year\":2026,\"month\":11,\"day\":24,\"hour\":18,\"minute\":0}}").utf8)
        XCTAssertEqual(RichNative.boundRequestID(bytes)?.uuidString.lowercased(),id)
        XCTAssertThrowsError(try RichCommand.parse(bytes,readScope:["safe"],writeScope:["safe"]))
    }

}
