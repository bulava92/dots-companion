import EventKit
import Foundation

enum CalendarNative {
    private static let isoFormatterWithFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let localDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    private static let localShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()

    private static let dateOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func authStatusString() -> String {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return "fullAccess"
        case .notDetermined: return "notDetermined"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .writeOnly: return "writeOnly"
        @unknown default: return "unknown"
        }
    }

    static func parseDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let d = isoFormatterWithFrac.date(from: s) { return d }
        if let d = isoFormatter.date(from: s) { return d }
        if let d = localDateTimeFormatter.date(from: s) { return d }
        if let d = localShortFormatter.date(from: s) { return d }
        if let d = dateOnlyFormatter.date(from: s) { return d }
        return nil
    }

    static func formatDate(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func eventPayload(_ ev: EKEvent) -> [String: Any] {
        var obj: [String: Any] = [
            "id": ev.eventIdentifier ?? "",
            "title": ev.title ?? "",
            "calendar": ev.calendar?.title ?? "",
            "calendarID": ev.calendar?.calendarIdentifier ?? "",
            "startISO": formatDate(ev.startDate),
            "endISO": formatDate(ev.endDate),
            "startEpoch": ev.startDate.timeIntervalSince1970,
            "endEpoch": ev.endDate.timeIntervalSince1970,
            "isAllDay": ev.isAllDay
        ]
        if let loc = ev.location, !loc.isEmpty { obj["location"] = loc }
        if let notes = ev.notes, !notes.isEmpty { obj["notes"] = String(notes.prefix(800)) }
        if let url = ev.url?.absoluteString, !url.isEmpty { obj["url"] = url }
        return obj
    }

    @MainActor
    static func handle(name: String, args: [String: Any]) -> ([String: Any], Bool) {
        let rid = (args["requestID"] as? String) ?? UUID().uuidString.lowercased()
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess else {
            let err = status == .notDetermined ? "calendar_permission_required" : "calendar_access_denied"
            return (["requestID": rid, "status": "unavailable", "error": err, "calendarAccess": authStatusString()], true)
        }

        let store = EKEventStore()
        switch name {
        case "calendar_list":
            return listEvents(store: store, rid: rid, args: args)
        case "calendar_create":
            return createEvent(store: store, rid: rid, args: args)
        case "calendar_update":
            return updateEvent(store: store, rid: rid, args: args)
        default:
            return (["requestID": rid, "status": "rejected", "error": "unknown_calendar_tool"], true)
        }
    }

    private static func listEvents(store: EKEventStore, rid: String, args: [String: Any]) -> ([String: Any], Bool) {
        let now = Date()
        let defaultStart = Calendar.current.startOfDay(for: now)
        let start = parseDate(args["startISO"] as? String) ?? defaultStart
        let end = parseDate(args["endISO"] as? String) ?? start.addingTimeInterval(7 * 86400)
        guard end > start else {
            return (["requestID": rid, "status": "rejected", "error": "invalid_date_range"], true)
        }
        let maxSpan: TimeInterval = 90 * 86400
        let boundedEnd = min(end, start.addingTimeInterval(maxSpan))

        let allCals = store.calendars(for: .event)
        let calFilter = (args["calendarName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let selectedCals: [EKCalendar]
        if let calFilter, !calFilter.isEmpty {
            selectedCals = allCals.filter {
                $0.title.lowercased().contains(calFilter) || $0.calendarIdentifier.lowercased() == calFilter
            }
        } else {
            selectedCals = allCals
        }

        if selectedCals.isEmpty {
            return (["requestID": rid, "status": "read", "events": [], "calendars": allCals.map(\.title)], false)
        }

        let pred = store.predicateForEvents(withStart: start, end: boundedEnd, calendars: selectedCals)
        var events = store.events(matching: pred).sorted { $0.startDate < $1.startDate }

        if let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !query.isEmpty {
            events = events.filter { ev in
                let t = (ev.title ?? "").lowercased()
                let l = (ev.location ?? "").lowercased()
                let n = (ev.notes ?? "").lowercased()
                return t.contains(query) || l.contains(query) || n.contains(query)
            }
        }

        let limit = max(1, min(100, (args["limit"] as? Int) ?? 50))
        let rows = events.prefix(limit).map(eventPayload)
        let calInfos = allCals.map { cal -> [String: Any] in
            [
                "id": cal.calendarIdentifier,
                "title": cal.title,
                "source": cal.source.title,
                "writable": cal.allowsContentModifications
            ]
        }
        return ([
            "requestID": rid,
            "status": "read",
            "startISO": formatDate(start),
            "endISO": formatDate(boundedEnd),
            "count": rows.count,
            "events": rows,
            "calendars": calInfos
        ], false)
    }

    private static func resolveWritableCalendar(store: EKEventStore, name: String?) -> EKCalendar? {
        let writable = store.calendars(for: .event).filter(\.allowsContentModifications)
        if let needle = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !needle.isEmpty {
            if let exact = writable.first(where: { $0.title.lowercased() == needle || $0.calendarIdentifier.lowercased() == needle }) {
                return exact
            }
            if let partial = writable.first(where: { $0.title.lowercased().contains(needle) }) {
                return partial
            }
        }
        if let def = store.defaultCalendarForNewEvents, def.allowsContentModifications {
            return def
        }
        return writable.first
    }

    private static func createEvent(store: EKEventStore, rid: String, args: [String: Any]) -> ([String: Any], Bool) {
        guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty,
              let start = parseDate(args["startISO"] as? String) else {
            return (["requestID": rid, "status": "rejected", "error": "missing_title_or_startISO"], true)
        }
        let isAllDay = (args["isAllDay"] as? Bool) ?? false
        let end = parseDate(args["endISO"] as? String) ?? start.addingTimeInterval(isAllDay ? 86400 : 3600)
        guard end >= start else {
            return (["requestID": rid, "status": "rejected", "error": "end_before_start"], true)
        }
        guard let cal = resolveWritableCalendar(store: store, name: args["calendarName"] as? String) else {
            return (["requestID": rid, "status": "unavailable", "error": "no_writable_calendar"], true)
        }

        let ev = EKEvent(eventStore: store)
        ev.calendar = cal
        ev.title = title
        ev.startDate = start
        ev.endDate = end
        ev.isAllDay = isAllDay
        if let loc = args["location"] as? String, !loc.isEmpty { ev.location = loc }
        if let notes = args["notes"] as? String, !notes.isEmpty { ev.notes = notes }
        if let alarmMins = args["alarmMinutes"] as? Int, alarmMins >= 0, alarmMins <= 10080 {
            ev.addAlarm(EKAlarm(relativeOffset: -Double(alarmMins * 60)))
        }

        do {
            try store.save(ev, span: .thisEvent, commit: true)
            return ([
                "requestID": rid,
                "status": "confirmed_local",
                "event": eventPayload(ev)
            ], false)
        } catch {
            return (["requestID": rid, "status": "failed", "error": "save_failed: \(error.localizedDescription)"], true)
        }
    }

    private static func updateEvent(store: EKEventStore, rid: String, args: [String: Any]) -> ([String: Any], Bool) {
        var target: EKEvent? = nil
        if let eventID = (args["eventID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !eventID.isEmpty {
            target = store.event(withIdentifier: eventID)
        }
        if target == nil,
           let query = (args["titleQuery"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !query.isEmpty {
            let now = Date()
            let pred = store.predicateForEvents(
                withStart: now.addingTimeInterval(-86400),
                end: now.addingTimeInterval(45 * 86400),
                calendars: nil
            )
            let matches = store.events(matching: pred)
                .filter { ($0.title ?? "").lowercased().contains(query) }
                .sorted { $0.startDate < $1.startDate }
            target = matches.first
        }

        guard let ev = target else {
            return (["requestID": rid, "status": "rejected", "error": "event_not_found"], true)
        }
        guard ev.calendar?.allowsContentModifications == true else {
            return (["requestID": rid, "status": "rejected", "error": "calendar_read_only"], true)
        }

        if let newTitle = (args["newTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !newTitle.isEmpty {
            ev.title = newTitle
        }
        if let newStart = parseDate(args["startISO"] as? String) {
            let oldDuration = max(900, ev.endDate.timeIntervalSince(ev.startDate))
            ev.startDate = newStart
            if parseDate(args["endISO"] as? String) == nil {
                ev.endDate = newStart.addingTimeInterval(oldDuration)
            }
        }
        if let newEnd = parseDate(args["endISO"] as? String) {
            guard newEnd >= ev.startDate else {
                return (["requestID": rid, "status": "rejected", "error": "end_before_start"], true)
            }
            ev.endDate = newEnd
        }
        if let isAllDay = args["isAllDay"] as? Bool {
            ev.isAllDay = isAllDay
        }
        if (args["clearLocation"] as? Bool) == true {
            ev.location = nil
        } else if let loc = args["location"] as? String {
            ev.location = loc
        }
        if (args["clearNotes"] as? Bool) == true {
            ev.notes = nil
        } else if let notes = args["notes"] as? String {
            ev.notes = notes
        }

        do {
            try store.save(ev, span: .thisEvent, commit: true)
            return ([
                "requestID": rid,
                "status": "confirmed_local",
                "event": eventPayload(ev)
            ], false)
        } catch {
            return (["requestID": rid, "status": "failed", "error": "save_failed: \(error.localizedDescription)"], true)
        }
    }
}
