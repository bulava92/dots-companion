import AppKit
import Darwin
import Foundation
import MusicNative
import ReminderCore

enum MusicNativeEntry {
    struct Command: Decodable {
        let requestID: UUID
        let operation: MusicOperation
    }
    @MainActor static func requestAutomation() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        do {
            guard let endpoint=try MusicProcess.connect() else { print("music_not_running"); return }
            try endpoint.requestReadAutomationPermission()
            print("music_automation_granted")
        } catch MusicNativeError.permissionRequired { print("music_automation_not_granted") }
        catch { print("music_automation_unavailable") }
    }
    @MainActor static func run() {
        guard let raw = try? FileHandle.standardInput.read(upToCount: 1025) else { return }
        let runtime = Bundle.main.bundleURL.lastPathComponent == "DotsGateway.app"
            ? Bundle.main.bundleURL.deletingLastPathComponent()
            : FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/dots-companion/gateway")
        if let out = handle(raw: raw, runtime: runtime) {
            emit(out)
        }
    }

    @MainActor static func handle(raw: Data, runtime: URL) -> [String: Any]? {
        var id: UUID?
        do {
            guard raw.count<=1024, let dict=try JSONSerialization.jsonObject(with:raw) as? [String:Any],
                  Set(dict.keys)==["requestID","operation"], let c=try? JSONDecoder().decode(Command.self,from:raw),
                  c.operation != .previous, c.requestID.uuidString.split(separator:"-")[2].first=="4"
            else { return nil }
            id=c.requestID
            let player=MusicNative()
            if c.operation == .status {
                do { return response(c.requestID,status:"read",snapshot:try player.snapshot()) }
                catch { return response(c.requestID,status:"unavailable",error:errorTag(error)) }
            }
            let root = runtime.appendingPathComponent("native-music-receipts")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let journal=try ReceiptJournal(root:root)
            let lock=open(root.appendingPathComponent(".music-lock").path,O_CREAT|O_RDWR|O_NOFOLLOW,0o600)
            guard lock>=0 else { return response(c.requestID,status:"rejected",error:"journal_unavailable") }
            defer { close(lock) }
            var st=stat()
            guard fstat(lock,&st)==0, st.st_uid==getuid(), st.st_nlink==1,
                  st.st_mode & mode_t(S_IFMT)==mode_t(S_IFREG), st.st_mode & 0o777==0o600,
                  flock(lock,LOCK_EX|LOCK_NB)==0 else { return response(c.requestID,status:"rejected",error:"busy") }
            switch try journal.claim(id:c.requestID,canonical:raw) {
            case .replay(let saved):
                return (try? JSONSerialization.jsonObject(with: saved) as? [String: Any])
                    ?? response(c.requestID, status: "unknown_no_retry", error: "journal_result_unavailable")
            case .conflict: return response(c.requestID,status:"idempotency_conflict")
            case .unknownNoRetry: return response(c.requestID,status:"unknown_no_retry")
            case .armed: break
            }
            let outcome=execute(c,player:player)
            let encoded=try JSONSerialization.data(withJSONObject:outcome)
            do { try journal.finish(id:c.requestID,response:encoded) }
            catch { return response(c.requestID,status:"unknown_no_retry",error:"journal_result_unavailable") }
            return outcome
        } catch {
            if let id { return response(id,status:"rejected",error:"journal_unavailable") }
            return nil
        }
    }
    static func execute(_ c: Command, player: MusicNative) -> [String:Any] {
        let before: MusicSnapshot
        do { before=try player.snapshot() }
        catch { return response(c.requestID,status:"unavailable",error:errorTag(error)) }
        if c.operation == .play && before.state == .playing || c.operation == .pause && before.state == .paused {
            return response(c.requestID,status:"confirmed_local",snapshot:before)
        }
        guard before.state == .paused || before.state == .playing,
              c.operation != .next || !(before.trackID ?? "").isEmpty
        else { return response(c.requestID,status:"rejected",error:"no_active_playback") }
        do {
            try player.perform(c.operation)
            for _ in 0..<3 {
                if let after=try? player.snapshot(), matches(c.operation,before:before,after:after) {
                    return response(c.requestID,status:"confirmed_local",snapshot:after)
                }
                Thread.sleep(forTimeInterval:0.15)
            }
        } catch {}
        // Do not retry a potentially delivered action, particularly Next.
        return response(c.requestID,status:"unknown_no_retry",error:"native_readback_unconfirmed")
    }
    static func matches(_ op: MusicOperation, before: MusicSnapshot, after: MusicSnapshot) -> Bool {
        switch op {
        case .play: return after.state == .playing
        case .pause: return after.state == .paused
        case .next: return before.trackID != nil && after.trackID != nil && before.trackID != after.trackID
        default: return false
        }
    }
    static func errorTag(_ error: Error) -> String {
        switch error {
        case MusicNativeError.notRunning: return "music_not_running"
        case MusicNativeError.permissionRequired: return "automation_permission_required"
        case MusicNativeError.unrecognisedResponse: return "native_readback_unconfirmed"
        default: return "music_unavailable"
        }
    }
    static func response(_ id: UUID,status: String,error: String?=nil,snapshot: MusicSnapshot?=nil) -> [String:Any] {
        var v:[String:Any]=["requestID":id.uuidString,"status":status]
        v["error"]=error
        if let s=snapshot {
            v["playerState"]=s.state.rawValue
            if s.title != nil || s.artist != nil {
                var t:[String:Any]=[:]
                t["name"]=s.title;t["artist"]=s.artist
                v["track"]=t
            }
        }
        return v
    }
    static func emit(_ result: [String:Any]) {
        if let data=try? JSONSerialization.data(withJSONObject:result) { FileHandle.standardOutput.write(data) }
    }
}
