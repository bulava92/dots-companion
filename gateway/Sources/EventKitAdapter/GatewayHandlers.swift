import Darwin
import EventKit
import Foundation
import ReminderCore

enum GatewayFiles {
    static func runtimeDir() -> URL {
        if let raw = ProcessInfo.processInfo.environment["DOTS_GATEWAY_RUNTIME_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty
        {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        let bundle = Bundle.main.bundleURL
        if bundle.lastPathComponent == "DotsGateway.app" {
            return bundle.deletingLastPathComponent()
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dots-companion/gateway")
    }

    static func companionDir(from gatewayDir: URL) -> URL {
        if gatewayDir.lastPathComponent == "gateway" {
            return gatewayDir.deletingLastPathComponent()
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dots-companion")
    }

    static func readPrivateToken(at url: URL) -> String? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0,
              st.st_uid == getuid(),
              (st.st_mode & S_IFMT) == S_IFREG,
              (st.st_mode & 0o077) == 0,
              st.st_size > 0, st.st_size <= 128
        else { return nil }
        var buf = [UInt8](repeating: 0, count: Int(st.st_size))
        let n = Darwin.read(fd, &buf, buf.count)
        guard n == buf.count,
              let s = String(bytes: buf, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              s.count >= 32, s.count <= 128
        else { return nil }
        return s
    }

    static func readAllowlist(at url: URL) -> Set<String> {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0,
              st.st_uid == getuid(),
              (st.st_mode & S_IFMT) == S_IFREG,
              (st.st_mode & 0o077) == 0,
              st.st_size > 0, st.st_size <= 16_384
        else { return [] }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: 16_385),
              data.count == Int(st.st_size),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
              arr.count <= 50
        else { return [] }
        return Set(arr.filter { !$0.isEmpty && $0.utf8.count <= 256 && !$0.contains(",") })
    }

    static func ctEqual(_ a: String, _ b: String) -> Bool {
        let ba = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ba.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ba.count {
            diff |= ba[i] ^ bb[i]
        }
        return diff == 0
    }
}

final class ReminderTreeEngine {
    struct DeleteChallenge {
        let challengeID: String
        let sessionID: String
        let listID: String
        let rootID: String
        let revision: String
        let expectedTitle: String
        let scope: String // "standalone_only" | "entire_branch"
        let targetIDs: [String] // leaf-to-root order
        let targetTitles: [String]
        let expiresAt: TimeInterval
    }

    private let runtimeDir: URL
    private let lock = NSLock()
    private var challenges: [String: DeleteChallenge] = [:]

    init(runtimeDir: URL) {
        self.runtimeDir = runtimeDir
    }

    var helperURL: URL? {
        let embedded = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/reminderkit-tree")
        if FileManager.default.isExecutableFile(atPath: embedded.path) { return embedded }
        let local = runtimeDir.appendingPathComponent("reminderkit-tree")
        if FileManager.default.isExecutableFile(atPath: local.path) { return local }
        return nil
    }

    @MainActor
    func snapshot(listID: String, readScope: Set<String>, writeScope: Set<String>) async -> ([String: [String: Any]], String?) {
        guard readScope.contains(listID) else { return ([:], "list_not_allowed") }
        guard let helper = helperURL else { return ([:], "helper_missing") }

        // 1. Fetch authoritative EventKit inventory
        let invCmd: [String: Any] = [
            "requestID": UUID().uuidString.lowercased(),
            "operation": "inventory",
            "listID": listID
        ]
        guard let invRaw = try? JSONSerialization.data(withJSONObject: invCmd) else {
            return ([:], "list_tree_unverified")
        }
        let invRes = await RichNative.handle(raw: invRaw, readScope: readScope, writeScope: writeScope, runtime: runtimeDir)
        guard (invRes["status"] as? String) == "read",
              let invRows = invRes["items"] as? [[String: Any]]
        else {
            return ([:], (invRes["error"] as? String) ?? "apple_inventory_incomplete")
        }

        // 2. Run ReminderKit helper
        let proc = Process()
        proc.executableURL = helper
        proc.arguments = [listID]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return ([:], "helper_unavailable") }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let rkObj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
              let rkItems = rkObj["items"] as? [[String: Any]]
        else { return ([:], "apple_inventory_incomplete") }

        var rkByID: [String: [String: Any]] = [:]
        var rkByExt: [String: [String: Any]] = [:]
        for row in rkItems {
            if let id = row["id"] as? String { rkByID[id] = row }
            if let ext = row["externalID"] as? String { rkByExt[ext] = row }
        }

        var items: [String: [String: Any]] = [:]
        var idToEK: [String: String] = [:]
        for row in invRows {
            guard let id = row["id"] as? String else { return ([:], "apple_inventory_incomplete") }
            idToEK[id] = id
            if let ext = row["externalID"] as? String { idToEK[ext] = id }
        }

        for row in invRows {
            guard let id = row["id"] as? String,
                  let title = row["title"] as? String,
                  let isCompleted = row["isCompleted"] as? Bool,
                  let repeating = row["repeating"] as? Bool
            else { return ([:], "apple_inventory_incomplete") }
            let ext = row["externalID"] as? String
            guard let rk = rkByID[id] ?? (ext.flatMap { rkByExt[$0] }) else {
                return ([:], "apple_inventory_incomplete")
            }
            let rawParent = rk["parentID"] as? String
            let mappedParent: Any = rawParent.flatMap { idToEK[$0] } ?? NSNull()
            items[id] = [
                "id": id,
                "listID": listID,
                "title": title,
                "revision": row["revision"] ?? NSNull(),
                "isCompleted": isCompleted,
                "repeating": repeating,
                "parentID": mappedParent,
                "flagged": rk["flagged"] ?? NSNull(),
                "tags": rk["tags"] ?? NSNull(),
                "urlAttachments": rk["urlAttachments"] ?? NSNull(),
                "fileAttachments": rk["fileAttachments"] ?? NSNull()
            ]
        }
        return (items, nil)
    }

    func subtree(items: [String: [String: Any]], rootID: String) -> [[String: Any]]? {
        guard items[rootID] != nil else { return nil }
        var children: [String: [String]] = [:]
        for (id, row) in items {
            if let p = row["parentID"] as? String {
                children[p, default: []].append(id)
            }
        }
        var order: [String] = []
        var stack: [String] = [rootID]
        var seen: Set<String> = []
        while let cur = stack.popLast() {
            guard seen.insert(cur).inserted else { continue }
            order.append(cur)
            for child in (children[cur] ?? []).sorted().reversed() {
                stack.append(child)
            }
        }
        return order.compactMap { items[$0] }
    }

    @MainActor
    func isStandalone(listID: String, reminderID: String, revision: String, readScope: Set<String>, writeScope: Set<String>) async -> Bool {
        let (items, err) = await snapshot(listID: listID, readScope: readScope, writeScope: writeScope)
        guard err == nil,
              let row = items[reminderID],
              (row["revision"] as? String) == revision,
              (row["repeating"] as? Bool) == false,
              row["parentID"] is NSNull
        else { return false }
        let hasChild = items.values.contains { ($0["parentID"] as? String) == reminderID }
        return !hasChild
    }

    @MainActor
    func prepareDelete(
        sessionID: String,
        listID: String,
        reminderID: String,
        revision: String,
        expectedTitle: String,
        scope: String,
        readScope: Set<String>,
        writeScope: Set<String>,
        deleteScope: Set<String>
    ) async -> ([String: Any], Bool) {
        guard writeScope.contains(listID), deleteScope.contains(listID) else {
            return (["status": "rejected_before_effect", "error": "list_not_allowed"], true)
        }
        let (items, err) = await snapshot(listID: listID, readScope: readScope, writeScope: writeScope)
        guard err == nil else {
            return (["status": "rejected_before_effect", "error": err ?? "apple_inventory_incomplete"], true)
        }
        guard let root = items[reminderID],
              (root["revision"] as? String) == revision,
              (root["title"] as? String) == expectedTitle
        else {
            return (["status": "rejected_before_effect", "error": "target_mismatch"], true)
        }
        guard let branch = subtree(items: items, rootID: reminderID) else {
            return (["status": "rejected_before_effect", "error": "not_found"], true)
        }
        if scope == "standalone_only" {
            guard root["parentID"] is NSNull, branch.count == 1, (root["repeating"] as? Bool) == false else {
                return (["status": "rejected_before_effect", "error": "not_standalone"], true)
            }
        } else {
            if branch.contains(where: { ($0["repeating"] as? Bool) == true }) {
                return (["status": "rejected_before_effect", "error": "repeating_not_allowed"], true)
            }
        }

        // Leaf-to-root deletion order (reverse DFS pre-order)
        let leafToRoot = Array(branch.reversed())
        let targetIDs = leafToRoot.compactMap { $0["id"] as? String }
        let targetTitles = leafToRoot.compactMap { $0["title"] as? String }
        let challengeID = UUID().uuidString.lowercased()
        let expiresAt = Date().timeIntervalSince1970 + 300

        let ch = DeleteChallenge(
            challengeID: challengeID,
            sessionID: sessionID,
            listID: listID,
            rootID: reminderID,
            revision: revision,
            expectedTitle: expectedTitle,
            scope: scope,
            targetIDs: targetIDs,
            targetTitles: targetTitles,
            expiresAt: expiresAt
        )
        lock.withLock {
            let now = Date().timeIntervalSince1970
            challenges = challenges.filter { $0.value.expiresAt > now }
            challenges[challengeID] = ch
        }

        return ([
            "status": "awaiting_confirmation",
            "challengeID": challengeID,
            "listID": listID,
            "scope": scope,
            "count": targetIDs.count,
            "targets": leafToRoot.map { ["id": $0["id"] ?? "", "title": $0["title"] ?? ""] },
            "expiresInSeconds": 300,
            "recoverability": "unverified"
        ], false)
    }

    @MainActor
    func confirmDelete(
        sessionID: String,
        challengeID: String,
        readScope: Set<String>,
        writeScope: Set<String>,
        deleteScope: Set<String>
    ) async -> ([String: Any], Bool) {
        let challenge = lock.withLock { challenges.removeValue(forKey: challengeID) }

        guard let ch = challenge,
              ch.sessionID == sessionID,
              ch.expiresAt > Date().timeIntervalSince1970
        else {
            return (["status": "rejected_before_effect", "error": "challenge_invalid_or_expired"], true)
        }
        guard writeScope.contains(ch.listID), deleteScope.contains(ch.listID) else {
            return (["status": "rejected_before_effect", "error": "list_not_allowed"], true)
        }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            return (["status": "rejected_before_effect", "error": "permissionRequired"], true)
        }

        // Re-verify snapshot hasn't drifted before deleting
        let (items, err) = await snapshot(listID: ch.listID, readScope: readScope, writeScope: writeScope)
        guard err == nil,
              let root = items[ch.rootID],
              (root["revision"] as? String) == ch.revision,
              (root["title"] as? String) == ch.expectedTitle,
              let branch = subtree(items: items, rootID: ch.rootID),
              Set(branch.compactMap { $0["id"] as? String }) == Set(ch.targetIDs)
        else {
            return (["status": "rejected_before_effect", "error": "snapshot_changed"], true)
        }

        let store = EKEventStore()
        var deleted: [String] = []
        for id in ch.targetIDs {
            guard let item = store.calendarItem(withIdentifier: id) as? EKReminder,
                  item.calendar?.calendarIdentifier == ch.listID
            else {
                return ([
                    "status": deleted.isEmpty ? "rejected_before_effect" : "partial_no_retry",
                    "deletedIDs": deleted,
                    "error": "item_missing"
                ], true)
            }
            do {
                try store.remove(item, commit: true)
                deleted.append(id)
            } catch {
                return ([
                    "status": deleted.isEmpty ? "unknown_no_retry" : "partial_no_retry",
                    "deletedIDs": deleted,
                    "error": "native_remove_failed"
                ], true)
            }
        }

        let verifier = EKEventStore()
        let stillPresent = ch.targetIDs.filter { verifier.calendarItem(withIdentifier: $0) != nil }
        guard stillPresent.isEmpty else {
            return (["status": "unknown_no_retry", "deletedIDs": deleted, "stillPresent": stillPresent], true)
        }
        return ([
            "status": "deleted_local",
            "listID": ch.listID,
            "deletedIDs": deleted,
            "recoverability": "unverified"
        ], false)
    }
}

enum DiagnosticsEngine {
    private static let topics: [String: (proc: String, predicate: String, patterns: [(String, String)])] = [
        "music": (
            "Music",
            #"process == "Music" AND (eventMessage CONTAINS[c] "buffer" OR eventMessage CONTAINS[c] "stall" OR eventMessage CONTAINS[c] "playback" OR eventMessage CONTAINS[c] "underrun")"#,
            [("buffer_or_underrun", #"\b(buffer(?:ing)?|underrun)\b"#), ("playback_stall", #"\b(stall(?:ed|ing)?|playback (failed|error))\b"#)]
        ),
        "audio": (
            "coreaudiod",
            #"process == "coreaudiod" AND (eventMessage CONTAINS[c] "underrun" OR eventMessage CONTAINS[c] "overload" OR eventMessage CONTAINS[c] "device" OR eventMessage CONTAINS[c] "sample rate")"#,
            [("underrun_or_overload", #"\b(underrun|overload)\b"#), ("device_route", #"\b(device (changed|removed|disconnected|added)|route chang(?:e|ed))\b"#), ("sample_rate", #"\bsample rate\b"#)]
        ),
        "music_network": (
            "Music",
            #"process == "Music" AND (eventMessage CONTAINS[c] "timeout" OR eventMessage CONTAINS[c] "timed out" OR eventMessage CONTAINS[c] "dns" OR eventMessage CONTAINS[c] "connection lost" OR eventMessage CONTAINS[c] "not connected")"#,
            [("timeout", #"\b(timeout|timed out)\b"#), ("dns", #"\bdns\b"#), ("connection_loss", #"\b(connection lost|not connected)\b"#)]
        )
    ]

    static func recentEvents(topic: String, window: String) -> [String: Any]? {
        guard let spec = topics[topic], window == "5m" || window == "15m" else { return nil }
        let minutes = window == "5m" ? 5 : 15

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        proc.arguments = ["show", "--last", window, "--style", "compact", "--color", "none", "--predicate", spec.predicate]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        proc.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]

        guard (try? proc.run()) != nil else {
            return ["topic": topic, "windowMinutes": minutes, "status": "unavailable", "counts": NSNull()]
        }
        let deadline = DispatchTime.now() + .seconds(4)
        var data = Data()
        var partial = false
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let fh = pipe.fileHandleForReading
            while data.count <= 131_072 {
                let chunk = fh.availableData
                if chunk.isEmpty { break }
                data.append(chunk)
                if data.count > 131_072 { partial = true; break }
            }
            readGroup.leave()
        }
        if readGroup.wait(timeout: deadline) == .timedOut {
            partial = true
            proc.terminate()
        }
        proc.waitUntilExit()

        let text = String(data: data.prefix(131_072), encoding: .utf8) ?? ""
        let lines = text.components(separatedBy: "\n")
        if lines.count > 120 { partial = true }

        var counts: [String: Int] = [:]
        for (k, _) in spec.patterns { counts[k] = 0 }
        let rowPrefix = try? NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}\s+\S+\s+\S+\s+"# + spec.proc + #"(?:\[\d+(?::[0-9a-fA-F]+)?\])?:\s+(.*)$"#)
        let compiled = spec.patterns.compactMap { k, rx -> (String, NSRegularExpression)? in
            guard let r = try? NSRegularExpression(pattern: rx, options: .caseInsensitive) else { return nil }
            return (k, r)
        }

        for line in lines.prefix(120) {
            let ns = line as NSString
            guard let m = rowPrefix?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges > 1
            else { continue }
            let event = ns.substring(with: m.range(at: 1))
            let ens = event as NSString
            let range = NSRange(location: 0, length: ens.length)
            for (key, rx) in compiled where rx.firstMatch(in: event, range: range) != nil {
                counts[key, default: 0] += 1
            }
        }

        let failed = proc.terminationStatus != 0 && !partial
        return [
            "topic": topic,
            "windowMinutes": minutes,
            "status": failed ? "unavailable" : (partial ? "partial" : "observed"),
            "counts": failed ? NSNull() : counts
        ]
    }
}

final class CompanionEngine {
    private let companionDir: URL
    private let lock = NSLock()
    private var recent: [[String: Any]] = []
    private var sent: [String: TimeInterval] = [:]

    init(companionDir: URL) {
        self.companionDir = companionDir
        try? FileManager.default.createDirectory(at: companionDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func handle(name: String, args: [String: Any]) -> ([String: Any], Bool) {
        if name == "companion_status" {
            return (readStatus(), false)
        }
        if name == "companion_list_pets" {
            let pets = listPets()
            return (["count": pets.count, "pets": pets], false)
        }
        if name == "companion_save_pet" {
            return savePet(args)
        }

        let ident: String
        if let rawID = args["requestID"] as? String, UUID(uuidString: rawID) != nil {
            ident = rawID.lowercased()
        } else {
            ident = UUID().uuidString.lowercased()
        }

        guard let cmd = buildCommand(name: name, id: ident, args: args) else {
            return (["error": "Invalid arguments for \(name)"], true)
        }
        let queued = enqueue(cmd)
        let ok = (queued["status"] as? String) == "queued"
        return (queued, !ok)
    }

    private func buildCommand(name: String, id: String, args: [String: Any]) -> [String: Any]? {
        switch name {
        case "companion_show_card":
            guard let text = args["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 240 else { return nil }
            let style = (args["style"] as? String) ?? "note"
            guard ["note", "praise", "reminder", "important", "result"].contains(style) else { return nil }
            var out: [String: Any] = ["id": id, "kind": "card", "text": text, "style": style]
            if let fn = args["filename"] as? String {
                guard style == "result", !fn.isEmpty, !fn.hasPrefix("."), !fn.contains("/"), !fn.contains("\\"), !fn.contains(":") else { return nil }
                out["filename"] = fn
            }
            if let speak = args["speak"] as? Bool { out["speak"] = speak }
            return out

        case "companion_wink": return ["id": id, "kind": "wink"]
        case "companion_confetti": return ["id": id, "kind": "confetti"]
        case "companion_show": return ["id": id, "kind": "show"]
        case "companion_hide": return ["id": id, "kind": "hide"]

        case "companion_animate":
            guard let effect = args["effect"] as? String else { return nil }
            return ["id": id, "kind": effect]

        case "companion_emotion":
            guard Set(args.keys).isSubset(of: ["requestID", "emotion"]),
                  let emotion = args["emotion"] as? String,
                  GatewayToolSchemas.portraitEmotions.contains(emotion) else { return nil }
            return ["id": id, "kind": "portrait", "portrait": ["action": "emotion", "emotion": emotion]]

        case "companion_speak":
            guard let text = args["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 400 else { return nil }
            var out: [String: Any] = ["id": id, "kind": "speak", "text": text]
            if let instr = args["instructions"] as? String, !instr.isEmpty, instr.count <= 240 { out["instructions"] = instr }
            return out

        case "companion_pomodoro":
            var pom: [String: Any] = [:]
            for k in ["action", "workMinutes", "breakMinutes", "longBreakMinutes", "periods", "showTimer"] {
                if let v = args[k] { pom[k] = v }
            }
            guard !pom.isEmpty else { return nil }
            return ["id": id, "kind": "pomodoro", "pomodoro": pom]

        case "companion_timer":
            guard let action = args["action"] as? String else { return nil }
            var payload: [String: Any] = ["action": action]
            if action == "start" {
                guard let secs = args["seconds"] as? Int, (5...43200).contains(secs) else { return nil }
                payload["seconds"] = secs
                if let label = args["label"] as? String, !label.isEmpty, label.count <= 60 { payload["label"] = label }
            }
            return ["id": id, "kind": "timer", "timer": payload]

        case "companion_dnd":
            guard let action = args["action"] as? String else { return nil }
            var payload: [String: Any] = ["action": action]
            if let mins = args["minutes"] as? Int, action == "on", (1...1440).contains(mins) { payload["minutes"] = mins }
            return ["id": id, "kind": "dnd", "dnd": payload]

        case "companion_magsafe":
            guard let mode = args["mode"] as? String else { return nil }
            var payload: [String: Any] = ["mode": mode]
            if let mins = args["minutes"] as? Int, (1...1440).contains(mins) { payload["minutes"] = mins }
            return ["id": id, "kind": "magsafe", "magsafe": payload]

        case "companion_select_pet":
            var payload: [String: Any] = [:]
            for k in ["id", "accessory", "skin", "eyeColor"] {
                if let v = args[k] { payload[k] = v }
            }
            guard !payload.isEmpty else { return nil }
            return ["id": id, "kind": "pet_select", "pet": payload]

        case "companion_shelf":
            let action = (args["action"] as? String) ?? "add"
            var payload: [String: Any] = ["action": action]
            if let paths = args["paths"] as? [String] { payload["paths"] = paths }
            if let text = args["text"] as? String { payload["text"] = text }
            if let title = args["title"] as? String { payload["title"] = title }
            return ["id": id, "kind": "shelf_add", "shelf": payload]

        case "companion_petlink":
            guard let action = args["action"] as? String else { return nil }
            var payload: [String: Any] = ["action": action]
            for k in ["reaction", "text", "target", "filePath", "caption"] {
                if let v = args[k] { payload[k] = v }
            }
            return ["id": id, "kind": "petlink", "petlink": payload]

        case "companion_clean_mode":
            guard let action = args["action"] as? String else { return nil }
            var payload: [String: Any] = ["action": action]
            if let secs = args["seconds"] as? Int { payload["seconds"] = secs }
            return ["id": id, "kind": "clean_mode", "cleanMode": payload]

        default:
            return nil
        }
    }

    private func enqueue(_ cmd: [String: Any]) -> [String: Any] {
        guard let id = cmd["id"] as? String else {
            return ["status": "unavailable", "error": "invalid_command"]
        }
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSince1970
        sent = sent.filter { now - $0.value <= 7200 }
        if sent[id] != nil {
            return ["status": "queued", "duplicate": true, "id": id]
        }
        recent = recent.filter { ($0["expiresAt"] as? TimeInterval ?? 0) > now }
        if recent.count >= 4 {
            return ["status": "unavailable", "error": "inbox_busy"]
        }
        var fresh = cmd
        fresh["expiresAt"] = now + 15
        let envelope: [String: Any] = ["commands": recent + [fresh]]
        guard let data = try? JSONSerialization.data(withJSONObject: envelope, options: []),
              data.count <= 4096
        else {
            return ["status": "unavailable", "error": "inbox_payload_too_large"]
        }
        let target = companionDir.appendingPathComponent("companion-inbox.json")
        let tmp = companionDir.appendingPathComponent(".companion-\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            _ = try FileManager.default.replaceItemAt(target, withItemAt: tmp)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return ["status": "unavailable", "error": "inbox_not_writable"]
        }
        recent.append(fresh)
        sent[id] = now
        return ["status": "queued", "duplicate": false, "id": id]
    }

    private func readJSON(_ url: URL) -> Any {
        guard let data = try? Data(contentsOf: url),
              data.count <= 65_536,
              let obj = try? JSONSerialization.jsonObject(with: data)
        else { return NSNull() }
        return obj
    }

    private func listPets() -> [[String: Any]] {
        let dir = companionDir.appendingPathComponent("pets")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [[String: Any]] = []
        for url in files where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = obj["id"] as? String
            {
                out.append([
                    "id": id,
                    "name": (obj["name"] as? String) ?? id,
                    "accessory": (obj["accessory"] as? String) ?? "none",
                    "path": url.path
                ])
            }
        }
        return out.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
    }

    private func readStatus() -> [String: Any] {
        let pets = listPets()
        return [
            "runtimeDir": companionDir.path,
            "lastDisplayed": readJSON(companionDir.appendingPathComponent("companion-displayed.json")),
            "pomodoro": readJSON(companionDir.appendingPathComponent("companion-pomodoro.json")),
            "petsCount": pets.count,
            "pets": pets
        ]
    }

    private func savePet(_ args: [String: Any]) -> ([String: Any], Bool) {
        guard let rawID = args["id"] as? String else { return (["error": "Invalid pet id"], true) }
        let cleanID = String(rawID.lowercased().map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "-" }).trimmingCharacters(in: CharacterSet(charactersIn: "-_")).prefix(36)
        guard !cleanID.isEmpty else { return (["error": "Invalid pet id"], true) }
        let petsDir = companionDir.appendingPathComponent("pets")
        try? FileManager.default.createDirectory(at: petsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let petPath = petsDir.appendingPathComponent("\(cleanID).json")
        var doc: [String: Any] = [
            "id": String(cleanID),
            "name": String(((args["name"] as? String) ?? String(cleanID)).prefix(40)),
            "accessory": (args["accessory"] as? String) ?? "none",
            "body": (args["body"] as? [String: Any]) ?? [:],
            "ears": (args["ears"] as? [String: Any]) ?? [:],
            "visor": (args["visor"] as? [String: Any]) ?? [:]
        ]
        for opt in ["accessories", "forehead", "outfit", "arms", "parts"] {
            if let v = args[opt] { doc[opt] = v }
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted]) else {
            return (["error": "Failed to encode pet"], true)
        }
        do {
            try encoded.write(to: petPath, options: .atomic)
        } catch {
            return (["error": "Failed to write pet file"], true)
        }
        let activate = (args["activate"] as? Bool) ?? true
        var queued: Any = NSNull()
        if activate {
            queued = enqueue(["id": UUID().uuidString.lowercased(), "kind": "pet_select", "pet": ["id": String(cleanID)]])
        }
        return (["status": "saved", "id": String(cleanID), "path": petPath.path, "activated": activate, "queue": queued], false)
    }
}
