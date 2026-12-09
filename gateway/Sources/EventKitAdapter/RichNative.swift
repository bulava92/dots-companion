import CryptoKit
import Darwin
import EventKit
import Foundation
import ReminderCore
import ReminderMapping

enum RichNative {
    struct Unconfirmed: Error {
        enum Stage: String { case nativeSaveFailed, nativeIdentifierMissing, nativeReadbackMissing, nativeReadbackWrongList, nativeReadbackMismatch, nativeRemoveFailed, nativeRemovalStillVisible, nativeMoveSourceUnverified }
        let stage: Stage
        var candidateID: String? = nil
        var mismatches: [String] = []
    }
    @MainActor static func run() async {
        let env = ProcessInfo.processInfo.environment
        func scope(_ key: String) -> Set<String> { Set((env[key] ?? "").split(separator: ",").map(String.init)) }
        guard let raw = try? FileHandle.standardInput.read(upToCount: 8193), raw.count <= 8192 else {
            emit(errorValue(nil, .invalidCommand)); return
        }
        let runtime = Bundle.main.bundleURL.lastPathComponent == "DotsGateway.app"
            ? Bundle.main.bundleURL.deletingLastPathComponent()
            : FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/dots-companion/gateway")
        let result = await handle(raw: raw, readScope: scope("ALYA_REMINDER_READ_IDS"), writeScope: scope("ALYA_REMINDER_WRITE_IDS"), runtime: runtime)
        emit(result)
    }

    @MainActor static func handle(raw: Data, readScope: Set<String>, writeScope: Set<String>, runtime: URL) async -> [String: Any] {
        var requestID: UUID?
        do {
            guard raw.count <= 8192 else { throw Failure.invalidCommand }
            requestID = boundRequestID(raw)
            let cmd = try RichCommand.parse(raw, readScope: readScope, writeScope: writeScope)
            requestID = cmd.requestID
            guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { throw Failure.permissionRequired }
            if cmd.operation == .catalog {
                let store = EKEventStore()
                let lists = store.calendars(for: .reminder).filter { readScope.contains($0.calendarIdentifier) }.map {
                    ["id": $0.calendarIdentifier, "title": $0.title,
                     "writable": writeScope.contains($0.calendarIdentifier) && $0.allowsContentModifications] as [String: Any]
                }
                return ["requestID": cmd.requestID.uuidString, "status": "read", "lists": lists]
            }
            if !cmd.writes {
                return try await perform(cmd, runtime: runtime)
            }
            let root = runtime.appendingPathComponent("native-receipts")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let journal = try ReceiptJournal(root: root)
            let canonical = raw
            let lock = open(root.appendingPathComponent(".mutation-lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
            guard lock >= 0 else { throw Failure.accessDenied }
            defer { close(lock) }
            var st = stat()
            guard fstat(lock, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
                  st.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), st.st_mode & 0o777 == 0o600
            else { throw Failure.accessDenied }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Failure.mutationBusy }
            switch try journal.claim(id: cmd.requestID, canonical: canonical) {
            case .replay(let r):
                return (try? JSONSerialization.jsonObject(with: r) as? [String: Any])
                    ?? errorValue(requestID, .writeUnconfirmed)
            case .conflict: return ["requestID": cmd.requestID.uuidString, "status": "idempotency_conflict"]
            case .unknownNoRetry: return ["requestID": cmd.requestID.uuidString, "status": "unknown_no_retry"]
            case .armed:
                let outcome: [String: Any]
                do { outcome = try await perform(cmd, runtime: runtime) }
                catch let u as Unconfirmed {
                    var v = errorValue(requestID, .writeUnconfirmed)
                    v["stage"] = u.stage.rawValue
                    v["candidateID"] = u.candidateID
                    if !u.mismatches.isEmpty { v["mismatches"] = u.mismatches }
                    outcome = v
                }
                catch let f as Failure { outcome = errorValue(requestID, f) }
                catch { outcome = errorValue(requestID, .writeUnconfirmed) }
                guard let encoded = try? JSONSerialization.data(withJSONObject: outcome) else {
                    return errorValue(requestID, .writeUnconfirmed)
                }
                do { try journal.finish(id: cmd.requestID, response: encoded) }
                catch { return errorValue(requestID, .writeUnconfirmed) }
                return outcome
            }
        } catch let f as Failure { return errorValue(requestID, f) }
        catch { return errorValue(requestID, .invalidCommand) }
    }

    static func boundRequestID(_ raw: Data) -> UUID? {
        guard raw.count <= 8192,
              let input=(try? JSONSerialization.jsonObject(with:raw)) as? [String:Any],
              let rawID=input["requestID"] as? String, rawID.utf8.count==36,
              let id=UUID(uuidString:rawID), id.uuidString.lowercased()==rawID,
              id.uuidString.split(separator:"-")[2].first=="4" else { return nil }
        return id
    }

    static func errorValue(_ id: UUID?, _ f: Failure) -> [String: Any] {
        ["requestID": id?.uuidString as Any? ?? NSNull(), "status": f == .writeUnconfirmed ? "unknown_no_retry" : "rejected", "error": f.rawValue]
    }
    static func emit(_ v: [String: Any]) {
        if let encoded = try? JSONSerialization.data(withJSONObject:v) { FileHandle.standardOutput.write(encoded) }
    }

    @MainActor static func perform(_ c: RichCommand, runtime: URL) async throws -> [String: Any] {
        let store = EKEventStore()
        guard let list = store.calendar(withIdentifier:c.listID), list.allowedEntityTypes.contains(.reminder) else { throw Failure.forbiddenList }
        if c.operation == .list || c.operation == .search || c.operation == .inventory {
            let pred = store.predicateForReminders(in:[list])
            let rows: [EKReminder]? = await withCheckedContinuation { cont in
                _ = store.fetchReminders(matching:pred) { cont.resume(returning:$0) }
            }
            guard let rows else { throw Failure.readFailed }
            if c.operation == .inventory {
                guard rows.count <= 1000 else { throw Failure.inventoryTooLarge }
                let items = try rows.map { item -> [String: Any] in
                    guard item.calendar?.calendarIdentifier == c.listID else { throw Failure.readFailed }
                    return [
                        "id": item.calendarItemIdentifier,
                        "listID": c.listID,
                        "externalID": item.calendarItemExternalIdentifier as Any? ?? NSNull(),
                        "title": item.title ?? "",
                        "revision": revision(item) as Any? ?? NSNull(),
                        "isCompleted": item.isCompleted,
                        "repeating": !(item.recurrenceRules ?? []).isEmpty,
                    ]
                }
                let result: [String: Any] = ["requestID":c.requestID.uuidString, "status":"read", "items":items]
                guard try JSONSerialization.data(withJSONObject:result).count <= 262144 else { throw Failure.inventoryTooLarge }
                return result
            }
            let q = c.query
            let page = rows.filter { item in
                (q.map {(item.title ?? "").localizedCaseInsensitiveContains($0)} ?? true)
                && (c.after.map {item.calendarItemIdentifier > $0} ?? true)
            }.sorted {$0.calendarItemIdentifier < $1.calendarItemIdentifier}
            let limit = c.limit ?? 25
            return ["requestID":c.requestID.uuidString, "status":"read", "items":page.prefix(limit).map(snapshot),
                    "next":page.count > limit ? page[limit-1].calendarItemIdentifier as Any : NSNull()]
        }
        if c.writes && !list.allowsContentModifications { throw Failure.accessDenied }
        let item: EKReminder
        if c.operation == .create {
            item = EKReminder(eventStore:store)
            item.calendar = list
        } else {
            guard let id=c.reminderID, let found=store.calendarItem(withIdentifier:id) as? EKReminder,
                  found.calendar?.calendarIdentifier == c.listID else { throw Failure.notFound }
            item = found
            if c.operation == .read {
                return ["requestID":c.requestID.uuidString,"status":"read","items":[snapshot(item)]]
            }
            guard let revision = revision(item), revision == c.revision else { throw Failure.staleItem }
        }
        if c.operation == .delete {
            let p=try DeletePermit.load(runtime.appendingPathComponent("reminder-delete-permits.json"),command:c,
                                        now:Int64(Date().timeIntervalSince1970))
            let id=item.calendarItemIdentifier
            guard id==p.reminderID, item.title==p.expectedTitle,
                  (item.recurrenceRules ?? []).isEmpty || p.allowsRepeatingEntry
            else { throw Failure.deletionTargetChanged }
            // EventKit removes this exact reminder object. Apple documents
            // neither Recently Deleted availability nor occurrence-only scope.
            do { try store.remove(item,commit:true) }
            catch { throw Unconfirmed(stage:.nativeRemoveFailed,candidateID:id) }
            let verifier=EKEventStore()
            guard verifier.calendarItem(withIdentifier:id)==nil
            else { throw Unconfirmed(stage:.nativeRemovalStillVisible,candidateID:id) }
            return ["requestID":c.requestID.uuidString,"status":"deleted_local","listID":c.listID,
                    "reminderID":id,"recoverability":"unverified"]
        }
        if c.operation == .move {
            guard let destinationID = c.destinationListID,
                  let destination = store.calendar(withIdentifier: destinationID),
                  destination.allowedEntityTypes.contains(.reminder) else { throw Failure.forbiddenList }
            guard destination.allowsContentModifications else { throw Failure.accessDenied }

            let sourceID = item.calendarItemIdentifier
            let rawExternalID: String? = item.calendarItemExternalIdentifier
            let externalID = rawExternalID.flatMap { $0.isEmpty ? nil : $0 }
            let completionDate = item.completionDate
            let expected = verificationMaterial(item)
            item.calendar = destination
            do { try store.save(item, commit: true) }
            catch { throw Unconfirmed(stage: .nativeSaveFailed) }
            let candidateID = item.calendarItemIdentifier
            guard !candidateID.isEmpty else { throw Unconfirmed(stage: .nativeIdentifierMissing) }
            let verifier = EKEventStore()
            guard let verified = verifier.calendarItem(withIdentifier: candidateID) as? EKReminder
            else { throw Unconfirmed(stage: .nativeReadbackMissing, candidateID: candidateID) }
            guard verified.calendar?.calendarIdentifier == destinationID
            else { throw Unconfirmed(stage: .nativeReadbackWrongList) }
            var mismatches = writeMismatches(expected, verificationMaterial(verified), allowDerivedStart: false)
            if !sameInstant(completionDate, verified.completionDate) { mismatches.append("completedEpoch") }
            guard mismatches.isEmpty else {
                throw Unconfirmed(stage: .nativeReadbackMismatch, candidateID: candidateID, mismatches: mismatches)
            }
            guard let verifiedSource = verifier.calendar(withIdentifier: c.listID) else {
                throw Unconfirmed(stage: .nativeMoveSourceUnverified, candidateID: candidateID)
            }
            let predicate = verifier.predicateForReminders(in: [verifiedSource])
            let sourceItems: [EKReminder]? = await withCheckedContinuation { continuation in
                _ = verifier.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
            }
            guard let sourceItems, sourceItems.allSatisfy({ source in
                source.calendarItemIdentifier != sourceID &&
                    (externalID.map { source.calendarItemExternalIdentifier != $0 } ?? true)
            }) else { throw Unconfirmed(stage: .nativeMoveSourceUnverified, candidateID: candidateID) }
            return ["requestID": c.requestID.uuidString, "status": "confirmed_local",
                    "sourceListID": c.listID, "sourceReminderID": sourceID, "items": [snapshot(verified)]]
        }
        let requestedAlarms = try c.alarms?.map { try $0.eventKitAlarm() }
        let requestedRecurrence = try c.recurrence?.map { try $0.eventKitRule() }
        // Edit existing arrays only when each original native object maps
        // to our public wire shape and independently maps back losslessly.
        if requestedAlarms != nil, let existing=item.alarms {
            guard existing.allSatisfy(canReplaceAlarm) else { throw Failure.unsupportedExistingFields }
        }
        if requestedRecurrence != nil, let existing=item.recurrenceRules {
            guard existing.count <= 1, existing.allSatisfy(canReplaceRule) else { throw Failure.unsupportedExistingFields }
        }
        let priorExpectedDue=try c.due?.components()
        let priorExpectedStart=try c.start?.components()
        if let title=c.title { item.title=title }
        if let due=priorExpectedDue { item.dueDateComponents=due }
        if c.clearDue == true { item.dueDateComponents=nil }
        if let start=priorExpectedStart { item.startDateComponents=start }
        if c.clearStart==true { item.startDateComponents=nil }
        if let notes=c.notes { item.notes=notes }
        if c.clearNotes==true { item.notes=nil }
        if let url=c.url { item.url=URL(string:url) }
        if c.clearURL==true { item.url=nil }
        if let priority=c.priority { item.priority=priority }
        if let alarms=requestedAlarms { item.alarms=alarms }
        if let recurrence=requestedRecurrence { item.recurrenceRules=recurrence }
        if c.operation == .create || c.due != nil || c.clearDue == true || c.start != nil || c.clearStart == true || c.alarms != nil || c.recurrence != nil {
            if let start=item.startDateComponents, let due=item.dueDateComponents {
                if start.timeZone != nil && due.timeZone != nil {
                    guard let a=start.date, let b=due.date, a <= b else { throw Failure.invalidCommand }
                } else if start.timeZone == nil && due.timeZone == nil {
                    let a=[start.year ?? 0,start.month ?? 0,start.day ?? 0,start.hour ?? 0,start.minute ?? 0,start.second ?? 0]
                    let b=[due.year ?? 0,due.month ?? 0,due.day ?? 0,due.hour ?? 0,due.minute ?? 0,due.second ?? 0]
                    if b.lexicographicallyPrecedes(a) { throw Failure.invalidCommand }
                } else { throw Failure.invalidCommand }
            }
            let alarms=item.alarms ?? []
            let dependent = alarms.contains { $0.absoluteDate == nil && $0.structuredLocation == nil }
                || !(item.recurrenceRules ?? []).isEmpty
            if dependent && item.dueDateComponents == nil { throw Failure.invalidCommand }
            if alarms.contains(where:{ $0.absoluteDate == nil && $0.structuredLocation == nil }) &&
                item.dueDateComponents?.hour == nil { throw Failure.invalidCommand }
            let keys=try alarms.map { try JSONSerialization.data(withJSONObject:alarm($0),options:[.sortedKeys]) }
            if Set(keys).count != keys.count { throw Failure.invalidCommand }
        }
        if c.operation == .complete { item.isCompleted=true }
        if c.operation == .resume {
            item.isCompleted=false
            item.completionDate=nil
        }
        var expected=verificationMaterial(item)
        if c.operation == .resume { expected["isCompleted"]=false }
        // Verify the requested kind and zone independently of the getter; some
        // Apple stores can strip explicit IANA time zones on assignment/save.
        // In that case don't call a floating date a successful zoned write.
        if let due=priorExpectedDue {
            guard wireDateMatches(due,item.dueDateComponents) else { throw Failure.unsupportedDatePersistence }
            expected["due"]=dateValue(due)
        }
        if let start=priorExpectedStart {
            guard wireDateMatches(start,item.startDateComponents) else { throw Failure.unsupportedDatePersistence }
            expected["start"]=dateValue(start)
        }
        do { try store.save(item,commit:true) }
        catch { throw Unconfirmed(stage:.nativeSaveFailed) }
        let candidateID=item.calendarItemIdentifier
        guard !candidateID.isEmpty else { throw Unconfirmed(stage:.nativeIdentifierMissing) }
        let read=EKEventStore()
        guard let verified=read.calendarItem(withIdentifier:candidateID) as? EKReminder
        else { throw Unconfirmed(stage:.nativeReadbackMissing,candidateID:candidateID) }
        guard verified.calendar?.calendarIdentifier==c.listID
        else { throw Unconfirmed(stage:.nativeReadbackWrongList) }
        var mismatches = writeMismatches(expected,verificationMaterial(verified),
                                         allowDerivedStart:c.operation == .create && c.start == nil && c.due?.kind == .date)
        if c.operation == .resume && verified.completionDate != nil { mismatches.append("completedEpoch") }
        guard mismatches.isEmpty else {
            throw Unconfirmed(stage:.nativeReadbackMismatch,candidateID:candidateID,mismatches:mismatches)
        }
        return ["requestID":c.requestID.uuidString,"status":"confirmed_local","items":[snapshot(verified)]]
    }

    static func wireDateMatches(_ expected: DateComponents, _ actual: DateComponents?) -> Bool {
        guard let actual, let a=dateValue(expected) as? [String:String],
              let b=dateValue(actual) as? [String:String], a["kind"] != nil else { return false }
        return a==b
    }

    static func writeMismatches(_ expected: [String:Any], _ actual: [String:Any], allowDerivedStart: Bool) -> [String] {
        var actual=actual
        if allowDerivedStart, expected["start"]==nil,
           let due=expected["due"] as? [String:String], due["kind"]=="date", let day=due["date"],
           let start=actual["start"] as? [String:String],
           start==["kind":"floating","date":day,"time":"00:00:00"] {
            actual.removeValue(forKey:"start")
        }
        let keys=Set(expected.keys).union(actual.keys)
        return keys.sorted().filter { key in
            guard let lhs=try? JSONSerialization.data(withJSONObject:["value":expected[key] ?? NSNull()],options:[.sortedKeys]),
                  let rhs=try? JSONSerialization.data(withJSONObject:["value":actual[key] ?? NSNull()],options:[.sortedKeys])
            else { return true }
            return lhs != rhs
        }
    }

    static func revision(_ item: EKReminder) -> String? {
        guard let stamp=item.lastModifiedDate else { return nil }
        let fields:[String:Any]=["stamp":String(stamp.timeIntervalSinceReferenceDate.bitPattern,radix:16),
                                  "id":item.calendarItemIdentifier,"list":item.calendar?.calendarIdentifier ?? "",
                                  "material":verificationMaterial(item)]
        guard let data=try? JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys]) else { return nil }
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    static func snapshot(_ x: EKReminder) -> [String: Any] {
        var v=material(x)
        v["id"]=x.calendarItemIdentifier
        v["listID"]=x.calendar?.calendarIdentifier
        v["revision"]=revision(x)
        v["completedEpoch"]=x.completionDate?.timeIntervalSince1970
        return v
    }
    static func verificationMaterial(_ x: EKReminder) -> [String: Any] {
        var v=material(x)
        v["internalAlarmInstants"]=(x.alarms ?? []).map { a -> Any in
            a.absoluteDate.map { String($0.timeIntervalSinceReferenceDate.bitPattern,radix:16) } as Any? ?? NSNull()
        }
        v["internalRecurrenceDetails"]=(x.recurrenceRules ?? []).map { r -> [String:Any] in
            var detail:[String:Any]=["firstDayOfTheWeek":r.firstDayOfTheWeek]
            detail["calendarIdentifier"]=r.calendarIdentifier
            detail["endInstant"]=r.recurrenceEnd?.endDate.map { String($0.timeIntervalSinceReferenceDate.bitPattern,radix:16) }
            return detail
        }
        return v
    }
    static func material(_ x: EKReminder) -> [String: Any] {
        var v:[String:Any]=["title":x.title ?? "", "isCompleted":x.isCompleted,
                            "alarms":(x.alarms ?? []).map(alarm),
                            "recurrence":(x.recurrenceRules ?? []).map(rule)]
        v["due"]=x.dueDateComponents.map(dateValue)
        v["start"]=x.startDateComponents.map(dateValue)
        v["notes"]=x.notes
        v["url"]=x.url?.absoluteString
        v["priority"]=x.priority
        return v
    }
    static func canReplaceAlarm(_ existing: EKAlarm) -> Bool {
        guard existing.type == .display,
              let bits=try? JSONSerialization.data(withJSONObject:alarm(existing)),
              let typed=try? JSONDecoder().decode(ReminderAlarm.self,from:bits),
              let roundTrip=try? typed.eventKitAlarm(), sameInstant(existing.absoluteDate,roundTrip.absoluteDate) else { return false }
        return sameCollection([alarm(existing)],[alarm(roundTrip)])
    }
    static func canReplaceRule(_ existing: EKRecurrenceRule) -> Bool {
        guard let bits=try? JSONSerialization.data(withJSONObject:rule(existing)),
              let typed=try? JSONDecoder().decode(ReminderRecurrence.self,from:bits),
              let roundTrip=try? typed.eventKitRule(),
              sameInstant(existing.recurrenceEnd?.endDate,roundTrip.recurrenceEnd?.endDate),
              existing.firstDayOfTheWeek == roundTrip.firstDayOfTheWeek,
              existing.calendarIdentifier == roundTrip.calendarIdentifier else { return false }
        return sameCollection([rule(existing)],[rule(roundTrip)])
    }
    static func sameInstant(_ a: Date?, _ b: Date?) -> Bool { a == b }
    static func sameCollection(_ a: [[String:Any]], _ b: [[String:Any]]) -> Bool {
        guard let x=try? JSONSerialization.data(withJSONObject:a,options:[.sortedKeys]),
              let y=try? JSONSerialization.data(withJSONObject:b,options:[.sortedKeys]) else { return false }
        return x==y
    }
    static func dateValue(_ d: DateComponents) -> [String:Any] {
        guard d.calendar == nil || d.calendar?.identifier == .gregorian,
              let year=d.year, let month=d.month, let day=d.day, (1...9999).contains(year) else {
            return ["unsupported":true]
        }
        let date=String(format:"%04d-%02d-%02d",year,month,day)
        if d.hour == nil && d.minute == nil && d.second == nil { return ["kind":"date","date":date] }
        guard let hour=d.hour, let minute=d.minute else { return ["unsupported":true] }
        let time=String(format:"%02d:%02d:%02d",hour,minute,d.second ?? 0)
        if let tz=d.timeZone?.identifier { return ["kind":"local","date":date,"time":time,"tzid":tz] }
        return ["kind":"floating","date":date,"time":time]
    }
    static func alarm(_ x: EKAlarm) -> [String: Any] {
        // Include subtype-only metadata to detect normalization and preserve
        // native actions even though the editable types use display alarms.
        if x.type != .display {
            var v:[String:Any]=["kind":"unsupported","nativeType":x.type.rawValue]
            v["email"]=x.emailAddress; v["sound"]=x.soundName
            v["offsetSeconds"]=x.relativeOffset
            v["absoluteEpoch"]=x.absoluteDate?.timeIntervalSince1970
            return v
        }
        if let location=x.structuredLocation {
            guard x.proximity == .enter || x.proximity == .leave,
                  let geo=location.geoLocation, let name=location.title else { return ["kind":"unsupported"] }
            return ["kind":"geofence","radiusM":location.radius,
                    "transition":x.proximity == .enter ? "enter" : "exit",
                    "name":name,"latitude":geo.coordinate.latitude,"longitude":geo.coordinate.longitude]
        }
        if let absolute=x.absoluteDate { return ["kind":"absolute","at":ISO8601DateFormatter().string(from:absolute)] }
        return ["kind":"relative","offsetSeconds":x.relativeOffset]
    }
    static func rule(_ x: EKRecurrenceRule) -> [String: Any] {
        let frequencies:[EKRecurrenceFrequency:String]=[.daily:"daily",.weekly:"weekly",.monthly:"monthly",.yearly:"yearly"]
        let day:[EKWeekday:String]=[.sunday:"sun",.monday:"mon",.tuesday:"tue",.wednesday:"wed",.thursday:"thu",.friday:"fri",.saturday:"sat"]
        guard let freq=frequencies[x.frequency] else { return ["unsupported":true] }
        var v: [String: Any] = ["frequency":freq,"interval":x.interval]
        v["monthDays"]=x.daysOfTheMonth; v["yearDays"]=x.daysOfTheYear
        v["months"]=x.monthsOfTheYear; v["yearWeeks"]=x.weeksOfTheYear; v["positions"]=x.setPositions
        v["weekdays"]=x.daysOfTheWeek?.map { d -> [String:Any] in
            var y:[String:Any]=["day":day[d.dayOfTheWeek] ?? "unsupported"]
            if d.weekNumber != 0 { y["ordinal"]=d.weekNumber }
            return y
        }
        if let e=x.recurrenceEnd {
            if let end=e.endDate {
                var cal=Calendar(identifier:.gregorian)
                cal.timeZone=TimeZone(identifier:"UTC")!
                var c=cal.dateComponents([.year,.month,.day,.hour,.minute,.second],from:end)
                c.calendar=cal; c.timeZone=cal.timeZone
                v["end"]=["date":dateValue(c)]
            } else if e.occurrenceCount > 0 { v["end"]=["count":e.occurrenceCount] }
        }
        return v
    }
}
