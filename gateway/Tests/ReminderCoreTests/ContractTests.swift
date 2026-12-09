import Foundation
import ReminderCore
import XCTest

final class ContractTests: XCTestCase {
    let id = "F871D336-665A-4FC6-A538-3856FD15DB15"
    func parse(_ tail: String, _ list: String = "demo") throws -> Command {
        try Command.parse(Data("{\"requestID\":\"\(id)\",\"listID\":\"\(list)\",\(tail)}".utf8), allowedLists: ["demo"])
    }
    func testReadAndWriteContracts() throws {
        XCTAssertEqual(try parse("\"operation\":\"list\",\"limit\":100").operation, .list)
        XCTAssertEqual(try parse("\"operation\":\"read\",\"reminderID\":\"r\"").operation, .read)
        XCTAssertEqual(try parse("\"operation\":\"create\",\"title\":\"Milk\"").title, "Milk")
        XCTAssertEqual(try parse("\"operation\":\"edit\",\"reminderID\":\"r\",\"title\":\"Bread\",\"expectedRevision\":\"abcdef\"").operation, .edit)
        XCTAssertEqual(try parse("\"operation\":\"complete\",\"reminderID\":\"r\",\"expectedRevision\":\"abcdef\"").operation, .complete)
    }
    func testUnknownActionsAndFieldsRejected() {
        XCTAssertThrowsError(try parse("\"operation\":\"shell\""))
        XCTAssertThrowsError(try parse("\"operation\":\"list\",\"command\":\"id\""))
        XCTAssertThrowsError(try parse("\"operation\":\"list\",\"limit\":101"))
    }
    func testAllowlistAndOptimisticRevision() {
        XCTAssertThrowsError(try parse("\"operation\":\"list\"", "other")) { XCTAssertEqual($0 as? Failure, .forbiddenList) }
        XCTAssertThrowsError(try parse("\"operation\":\"complete\",\"reminderID\":\"r\""))
        XCTAssertThrowsError(try parse("\"operation\":\"create\",\"title\":\"   \""))
    }
    func testUnknownWriteCannotBeReportedAsConfirmed() {
        let result = Outcome.failed(UUID(uuidString: id), .writeUnconfirmed)
        XCTAssertEqual(result.status, "unknown_no_retry")
        XCTAssertNil(result.items)
    }
}
