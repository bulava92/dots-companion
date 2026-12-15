import AppKit
import EventKit
import Foundation
import ReminderCore

@main
struct Entry {
    @MainActor static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--serve" {
            var port: UInt16 = 18766
            if let idx = args.firstIndex(of: "--port"), idx + 1 < args.count, let parsed = UInt16(args[idx + 1]), parsed >= 1024 {
                port = parsed
            }
            let runtime = GatewayFiles.runtimeDir()
            let mcp = GatewayMCPServer(runtimeDir: runtime)
            let server = GatewayHTTPServer(port: port) { req in
                await mcp.handle(req)
            }
            do {
                try server.start()
                // Keep daemon alive cleanly until SIGTERM/SIGINT
                await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
            } catch {
                fputs("DotsGateway failed to bind 127.0.0.1:\(port): \(error)\n", stderr)
                exit(1)
            }
            return
        }
        if args == ["--typed-files"] { NativeFiles.run(); return }
        if CommandLine.arguments.dropFirst() == ["--request-access"] {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let store = EKEventStore()
            let remGranted = (try? await store.requestFullAccessToReminders()) ?? false
            let calGranted = (try? await store.requestFullAccessToEvents()) ?? false
            print(remGranted ? "reminders_access_granted" : "reminders_access_not_granted")
            print(calGranted ? "calendar_access_granted" : "calendar_access_not_granted")
            return
        }
        if CommandLine.arguments.dropFirst() == ["--request-calendar-access"] {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let granted = (try? await EKEventStore().requestFullAccessToEvents()) ?? false
            print(granted ? "calendar_access_granted" : "calendar_access_not_granted")
            return
        }
        if CommandLine.arguments.dropFirst() == ["--list-calendars"] {
            guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
                print("reminders_access_required"); return
            }
            struct Listed: Encodable {
                var id: String; var title: String; var source: String
            }
            let calendars = EKEventStore().calendars(for: .reminder).map {
                Listed(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title)
            }
            if let data = try? JSONEncoder().encode(calendars), let line = String(data: data, encoding: .utf8) { print(line) }
            return
        }
        if CommandLine.arguments.dropFirst() == ["--request-music-automation"] {
            MusicNativeEntry.requestAutomation()
            return
        }
        if CommandLine.arguments.dropFirst() == ["--audio-output-class"] {
            try? AudioOutputEntry.run()
            return
        }
        if CommandLine.arguments.dropFirst() == ["--typed-music"] {
            MusicNativeEntry.run()
            return
        }
        if CommandLine.arguments.dropFirst() == ["--typed-mcp"] {
            await RichNative.run()
            return
        }
        guard CommandLine.arguments.count == 1 else { return }
        let allowed = Set((ProcessInfo.processInfo.environment["REMINDER_LIST_IDS"] ?? "").split(separator: ",").map(String.init))
        let maximum = 8192
        var bytes = Data()
        while bytes.count <= maximum {
            guard let chunk = try? FileHandle.standardInput.read(upToCount: min(1024, maximum + 1 - bytes.count)),
                  !chunk.isEmpty else { break }
            bytes.append(chunk)
        }
        let result: Outcome
        var requestID: UUID?
        do {
            let cmd = try Command.parse(bytes, allowedLists: allowed)
            requestID = cmd.requestID
            guard !cmd.operation.mutates || ProcessInfo.processInfo.environment["REMINDERS_PROTOTYPE_ENABLE_WRITES"] == "1" else {
                throw Failure.accessDenied
            }
            result = .success(cmd, try await execute(cmd, store: EKEventStore()))
        } catch let error as Failure {
            result = .failed(requestID, error)
        } catch {
            result = .failed(requestID, .readFailed)
        }
        if let encoded = try? JSONEncoder().encode(result) {
            FileHandle.standardOutput.write(encoded + Data([0x0a]))
        }
    }

    @MainActor static func execute(_ cmd: Command, store: EKEventStore) async throws -> [ReminderValue] {
        // Never prompt from the transport. The owner grants TCC access separately in a signed host app.
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: break
        case .notDetermined: throw Failure.permissionRequired
        default: throw Failure.accessDenied
        }
        guard let list = store.calendar(withIdentifier: cmd.listID), list.allowedEntityTypes.contains(.reminder) else {
            throw Failure.forbiddenList
        }
        if cmd.operation == .list {
            let predicate = store.predicateForReminders(in: [list])
            let reminders: [EKReminder]? = await withCheckedContinuation { continuation in
                _ = store.fetchReminders(matching: predicate) { found in
                    continuation.resume(returning: found)
                }
            }
            guard let reminders else { throw Failure.readFailed }
            return reminders.prefix(cmd.limit ?? 50).map(snapshot)
        }
        if cmd.operation.mutates && !list.allowsContentModifications { throw Failure.accessDenied }
        let item: EKReminder
        if cmd.operation == .create {
            guard let title = cmd.title else { throw Failure.invalidCommand }
            item = EKReminder(eventStore: store)
            item.calendar = list
            item.title = title
        } else {
            guard let id = cmd.reminderID,
                  let existing = store.calendarItem(withIdentifier: id) as? EKReminder,
                  existing.calendar?.calendarIdentifier == list.calendarIdentifier else { throw Failure.notFound }
            item = existing
            let current = snapshot(item)
            if cmd.operation == .read || (cmd.operation == .complete && current.isCompleted) { return [current] }
            guard let revision = current.revision, revision == cmd.expectedRevision else { throw Failure.staleItem }
            if cmd.operation == .edit {
                guard let title = cmd.title else { throw Failure.invalidCommand }
                item.title = title
            } else {
                item.isCompleted = true
            }
        }
        do { try store.save(item, commit: true) }
        catch { throw Failure.writeUnconfirmed }
        let verifier = EKEventStore()
        guard let actual = verifier.calendarItem(withIdentifier: item.calendarItemIdentifier) as? EKReminder,
              actual.calendar?.calendarIdentifier == list.calendarIdentifier,
              cmd.title.map({ actual.title == $0 }) ?? true,
              cmd.operation != .complete || actual.isCompleted else { throw Failure.writeUnconfirmed }
        return [snapshot(actual)]
    }

    static func snapshot(_ item: EKReminder) -> ReminderValue {
        ReminderValue(
            id: item.calendarItemIdentifier,
            listID: item.calendar?.calendarIdentifier ?? "",
            title: item.title ?? "",
            isCompleted: item.isCompleted,
            revision: item.lastModifiedDate.map { String($0.timeIntervalSinceReferenceDate.bitPattern, radix: 16) }
        )
    }
}
