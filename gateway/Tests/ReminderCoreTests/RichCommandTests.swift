import Foundation
import XCTest
@testable import ReminderCore

final class RichCommandTests: XCTestCase {
    func testTypedCreateUpdateAndScopes() throws {
        let id = UUID().uuidString
        func parse(_ extra: String, _ writes: Set<String> = ["safe"]) throws -> RichCommand {
            try RichCommand.parse(Data(("{\"requestID\":\"\(id)\",\"listID\":\"safe\","+extra+"}").utf8),
                                  readScope: ["safe"], writeScope: writes)
        }
        let make = #""operation":"create","title":"date-only","due":{"kind":"date","date":"2027-05-01"}"#
        let c = try parse(make)
        XCTAssertNil(try c.due?.components().hour)
        XCTAssertThrowsError(try parse(make, []))
        XCTAssertThrowsError(try parse(#""operation":"update","reminderID":"id","title":"no revision""#))
        XCTAssertThrowsError(try parse(#""operation":"create","title":"bad","due":{"kind":"date","date":"2027-02-29"}"#))
        XCTAssertThrowsError(try parse(#""operation":"search","query":"a","title":"x""#))
        XCTAssertFalse(try parse(#""operation":"search","query":"a","limit":2"#, []).writes)
    }
    func testResumeRequiresRevisionAndWriteScopeWhileInventoryIsReadOnly() throws {
        func parse(_ operation: String, _ fields: [String: String] = [:], writes: Set<String> = []) throws -> RichCommand {
            var payload = fields
            payload["requestID"] = UUID().uuidString
            payload["operation"] = operation
            payload["listID"] = "safe"
            return try RichCommand.parse(JSONSerialization.data(withJSONObject: payload),
                                         readScope: ["safe"], writeScope: writes)
        }
        let item = ["reminderID": "item", "revision": "rev"]
        XCTAssertTrue(try parse("resume", item, writes: ["safe"]).writes)
        XCTAssertThrowsError(try parse("resume", item))
        XCTAssertThrowsError(try parse("resume", ["reminderID": "item"], writes: ["safe"]))
        XCTAssertFalse(try parse("inventory").writes)
        XCTAssertThrowsError(try parse("inventory", item))
    }

    func testMoveRequiresBothListsInEachScope() throws {
        func parse(_ destination: String, reads: Set<String>, writes: Set<String>) throws -> RichCommand {
            let payload = ["requestID": UUID().uuidString, "operation": "move", "listID": "source",
                           "reminderID": "item", "revision": "rev", "destinationListID": destination]
            return try RichCommand.parse(JSONSerialization.data(withJSONObject: payload),
                                         readScope: reads, writeScope: writes)
        }
        let allowed: Set<String> = ["source", "destination"]
        XCTAssertTrue(try parse("destination", reads: allowed, writes: allowed).writes)
        for list in allowed {
            XCTAssertThrowsError(try parse("destination", reads: allowed.subtracting([list]), writes: allowed))
            XCTAssertThrowsError(try parse("destination", reads: allowed, writes: allowed.subtracting([list])))
        }
        XCTAssertThrowsError(try parse("source", reads: allowed, writes: allowed))
    }

    func testDurableClaimReplayConflictAndLostResponse() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let input = Data("a".utf8), response = Data("{\"status\":\"ok\"}".utf8)
        XCTAssertEqual(try ReceiptJournal(root: root).claim(id: id, canonical: input), .armed)
        XCTAssertEqual(try ReceiptJournal(root: root).claim(id: id, canonical: input), .unknownNoRetry)
        XCTAssertEqual(try ReceiptJournal(root: root).claim(id: id, canonical: Data("b".utf8)), .conflict)
        try ReceiptJournal(root: root).finish(id: id, response: response)
        XCTAssertEqual(try ReceiptJournal(root: root).claim(id: id, canonical: input), .replay(response))
        XCTAssertThrowsError(try ReceiptJournal(root: root).finish(id: id, response: response))
    }
}
