import Foundation
import XCTest
@testable import EventKitAdapter

final class CompanionEmotionTests: XCTestCase {
    func testCatalogAndExactPortraitPayload() throws {
        let entry = try XCTUnwrap(GatewayToolSchemas.companionTools().first {
            $0["name"] as? String == "companion_emotion"
        })
        let schema = try XCTUnwrap(entry["inputSchema"] as? [String: Any])
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let emotion = try XCTUnwrap(properties["emotion"] as? [String: Any])
        let choices = try XCTUnwrap(emotion["enum"] as? [String])
        XCTAssertEqual(choices.count, 31)
        XCTAssertTrue(choices.contains("kiss"))
        XCTAssertTrue(choices.contains("airKiss"))
        XCTAssertTrue(choices.contains("sneeze"))
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        XCTAssertEqual((entry["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, false)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = CompanionEngine(companionDir: dir)
        let file = dir.appendingPathComponent("companion-inbox.json")
        try Data(#"{"commands":[]}"#.utf8).write(to: file)
        let id = UUID().uuidString.lowercased()
        XCTAssertTrue(engine.handle(name: "companion_emotion", args: ["emotion": "not_an_emotion"]).1)
        XCTAssertTrue(engine.handle(name: "companion_emotion", args: ["emotion": "kiss", "id": "another-pet"]).1)
        let (response, failed) = engine.handle(name: "companion_emotion", args: ["emotion": "kiss", "requestID": id])
        XCTAssertFalse(failed)
        XCTAssertEqual(response["status"] as? String, "queued")
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        let envelope = try XCTUnwrap(raw as? [String: Any])
        let commands = try XCTUnwrap(envelope["commands"] as? [[String: Any]])
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands.first?["id"] as? String, id)
        XCTAssertEqual(commands.first?["kind"] as? String, "portrait")
        XCTAssertEqual(commands.first?["portrait"] as? [String: String], ["action": "emotion", "emotion": "kiss"])
        XCTAssertNil(commands.first?["text"])
    }
}
