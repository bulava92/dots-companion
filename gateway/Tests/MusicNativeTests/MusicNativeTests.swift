import ApplicationServices
import XCTest
@testable import MusicNative
final class Fake: MusicEventEndpoint {
    var status = MusicSnapshot.State.paused
    var operations: [MusicOperation] = []
    var reads = 0
    func state() throws -> MusicSnapshot.State { status }
    func track() throws -> (id:String?,title:String?,artist:String?) { reads += 1; return ("hex","Title","Artist") }
    func send(_ op: MusicOperation) throws { operations.append(op) }
}
final class MusicNativeTests: XCTestCase {
    func testAppleEventPropertyDescriptorIsObjectSpecifier() throws {
        let current = try MusicProcess.property("pTrk")
        XCTAssertEqual(current.descriptorType, DescType(typeObjectSpecifier))
        let property = try MusicProcess.property("pnam", containing:current)
        XCTAssertEqual(property.descriptorType,DescType(typeObjectSpecifier))
    }
    func testMissingPlayerDoesNotResolveToAnyApplication() {
        let service = MusicNative(connect:{ nil })
        XCTAssertThrowsError(try service.snapshot()) { XCTAssertEqual($0 as? MusicNativeError,.notRunning) }
        XCTAssertThrowsError(try service.perform(.play)) { XCTAssertEqual($0 as? MusicNativeError,.notRunning) }
    }
    func testStatusReadsOnlyAndStoppedDoesNotReadTrack() throws {
        let fake = Fake(), service = MusicNative(connect:{ fake })
        XCTAssertEqual(try service.snapshot(), MusicSnapshot(state:.paused,trackID:"hex",title:"Title",artist:"Artist"))
        fake.status = .stopped
        XCTAssertEqual(try service.snapshot(),MusicSnapshot(state:.stopped))
        XCTAssertEqual(fake.reads,1)
        XCTAssertEqual(fake.operations,[])
    }
    func testAllowedTransportCallsUseExactOperations() throws {
        let fake = Fake(), service = MusicNative(connect:{ fake })
        for op in [MusicOperation.play,.pause,.next,.previous] { try service.perform(op) }
        XCTAssertThrowsError(try service.perform(.status))
        XCTAssertEqual(fake.operations,[.play,.pause,.next,.previous])
    }
    func testNotAuthorizedNeverPerformsOrReadsState() throws {
        let service = MusicNative(connect:{ throw MusicNativeError.permissionRequired })
        XCTAssertThrowsError(try service.snapshot()) { XCTAssertEqual($0 as? MusicNativeError,.permissionRequired) }
        XCTAssertThrowsError(try service.perform(.next)) { XCTAssertEqual($0 as? MusicNativeError,.permissionRequired) }
    }
}
