import Foundation
import MusicNative
import XCTest
@testable import EventKitAdapter

final class MusicEntryTests: XCTestCase {
    final class Player: MusicEventEndpoint {
        var stateValue:MusicSnapshot.State = .paused
        var currentTrack="test-a"
        var sends:[MusicOperation]=[]
        var stale=false
        func state() throws -> MusicSnapshot.State { stateValue }
        func track() throws -> (id:String?,title:String?,artist:String?) { (currentTrack,"Synthetic",nil) }
        func send(_ op:MusicOperation) throws {
            sends.append(op)
            guard !stale else { return }
            switch op {
            case .play: stateValue = .playing
            case .pause: stateValue = .paused
            case .next: currentTrack="test-b"
            default: break
            }
        }
    }
    func testPauseAlreadyPausedNoEventAndNextExactlyOnce() {
        let fake=Player(), driver=MusicNative(connect:{fake})
        let pause=MusicNativeEntry.execute(.init(requestID:UUID(),operation:.pause),player:driver)
        XCTAssertEqual(pause["status"] as? String,"confirmed_local")
        XCTAssertEqual(fake.sends,[])
        let next=MusicNativeEntry.execute(.init(requestID:UUID(),operation:.next),player:driver)
        XCTAssertEqual(next["status"] as? String,"confirmed_local")
        XCTAssertEqual(fake.sends,[.next])
    }
    func testAmbiguousNextMarkedAndNeverRetried() {
        let fake=Player(), driver=MusicNative(connect:{fake})
        fake.stale=true
        let next=MusicNativeEntry.execute(.init(requestID:UUID(),operation:.next),player:driver)
        XCTAssertEqual(next["status"] as? String,"unknown_no_retry")
        XCTAssertEqual(fake.sends,[.next])
    }
    func testMusicClosedOrAutomationDeniedSendsNothing() {
        let absent=MusicNative(connect:{nil})
        let denied=MusicNative(connect:{throw MusicNativeError.permissionRequired})
        for (driver,reason) in [(absent,"music_not_running"),(denied,"automation_permission_required")] {
            let next=MusicNativeEntry.execute(.init(requestID:UUID(),operation:.next),player:driver)
            XCTAssertEqual(next["status"] as? String,"unavailable")
            XCTAssertEqual(next["error"] as? String,reason)
        }
    }
}
