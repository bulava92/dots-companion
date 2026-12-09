import Foundation
import XCTest
@testable import ReminderCore

final class DeletePermitTests: XCTestCase {
    let id="2eaec55e-af22-4e2a-9465-ce094ff6a132"
    func command(_ more:[String:Any]=[:],scope:Set<String>=["approved"]) throws -> RichCommand {
        let base:[String:Any]=["requestID":id,"listID":"approved","reminderID":"record","operation":"delete",
                               "revision":"revision-1","acknowledgeUnverifiedRecovery":true]
        let data=try JSONSerialization.data(withJSONObject:base.merging(more){_,new in new})
        return try RichCommand.parse(data,readScope:["approved"],writeScope:scope)
    }
    func testOneQualifiedRevisionAndExplicitUnknownRecovery() throws {
        XCTAssertTrue(try command().writes)
        XCTAssertThrowsError(try command(["reminderID":["one","two"]]))
        XCTAssertThrowsError(try command(["batch":true]))
        XCTAssertThrowsError(try command(["acknowledgeUnverifiedRecovery":false]))
        XCTAssertThrowsError(try command(scope:[]))
    }
    func testExactPrivateNonexpiredPermit() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{ try? FileManager.default.removeItem(at:root) }
        let path=root.appendingPathComponent("permit.json")
        let payload=DeletePermit(requestID:UUID(uuidString:id)!,listID:"approved",reminderID:"record",
                                 revision:"revision-1",expectedTitle:"Synthetic",allowsRepeatingEntry:false,
                                 expires:1300,effect:"eventkit_remove_recovery_unverified")
        func write(_ permits:[DeletePermit],mode:Int)throws{
            try JSONEncoder().encode(permits).write(to:path)
            try FileManager.default.setAttributes([.posixPermissions:mode],ofItemAtPath:path.path)
        }
        try write([payload],mode:0o600)
        let p=try DeletePermit.load(path,command:command(),now:1000)
        XCTAssertEqual(p.expectedTitle,"Synthetic")
        XCTAssertFalse(p.allowsRepeatingEntry)
        XCTAssertThrowsError(try DeletePermit.load(path,command:command(),now:1300))
        XCTAssertThrowsError(try DeletePermit.load(path,command:command(["revision":"edited"]),now:1000))
        XCTAssertThrowsError(try DeletePermit.load(path,command:command(["reminderID":"elsewhere"]),now:1000))
        try write([payload,payload],mode:0o600)
        XCTAssertThrowsError(try DeletePermit.load(path,command:command(),now:1000))
        try write([payload],mode:0o644)
        XCTAssertThrowsError(try DeletePermit.load(path,command:command(),now:1000))
    }
}
