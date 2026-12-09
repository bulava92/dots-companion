import Foundation
import ReminderMapping

public struct RichCommand: Decodable {
    public enum Op: String, Decodable { case create, update, complete, resume, move, delete, read, search, list, catalog, inventory }
    public let requestID: UUID
    public let operation: Op
    public let listID: String
    public let destinationListID: String?
    public let reminderID: String?
    public let revision: String?
    public let acknowledgeUnverifiedRecovery: Bool?
    public let title: String?
    public let due: ReminderDate?
    public let start: ReminderDate?
    public let clearStart: Bool?
    public let notes: String?
    public let clearNotes: Bool?
    public let url: String?
    public let clearURL: Bool?
    public let priority: Int?
    public let clearDue: Bool?
    public let alarms: [ReminderAlarm]?
    public let recurrence: [ReminderRecurrence]?
    public let query: String?
    public let limit: Int?
    public let after: String?

    public var writes: Bool { operation == .create || operation == .update || operation == .complete || operation == .resume || operation == .move || operation == .delete }
    public static func parse(_ data: Data, readScope: Set<String>, writeScope: Set<String>) throws -> Self {
        guard data.count <= 8_192, let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = try? JSONDecoder().decode(Self.self, from: data),
              p.requestID.uuidString.split(separator:"-")[2].first == "4",
              bounded(p.listID, 256), p.reminderID.map({bounded($0, 256)}) ?? true,
              p.title.map({bounded($0, 256)}) ?? true, p.query.map({bounded($0, 256)}) ?? true,
              p.after.map({bounded($0, 256)}) ?? true, p.revision.map({bounded($0, 128)}) ?? true,
              p.limit.map({(1...100).contains($0)}) ?? true else { throw Failure.invalidCommand }
        let fixed = Set(["requestID", "operation", "listID"])
        let fields = Set(o.keys).subtracting(fixed)
        let item = Set(["reminderID", "revision"])
        let edit = Set(["title","due","clearDue","alarms","recurrence","start","clearStart","notes","clearNotes","url","clearURL","priority"])
        let page = Set(["after", "limit"])
        if p.writes { guard writeScope.contains(p.listID), readScope.contains(p.listID) else { throw Failure.forbiddenList } }
        else if p.operation != .catalog { guard readScope.contains(p.listID) else { throw Failure.forbiddenList } }
        switch p.operation {
        case .create:
            guard p.title != nil, fields.isSubset(of: edit), fields.isDisjoint(with:["clearDue","clearStart","clearNotes","clearURL"]) else { throw Failure.invalidCommand }
        case .update:
            guard p.reminderID != nil, p.revision != nil, fields.isSubset(of: item.union(edit)),
                  !fields.intersection(edit).isEmpty else { throw Failure.invalidCommand }
        case .delete:
            guard p.reminderID != nil, p.revision != nil, p.acknowledgeUnverifiedRecovery==true,
                  fields == item.union(["acknowledgeUnverifiedRecovery"]) else { throw Failure.invalidCommand }
        case .move:
            guard p.reminderID != nil, p.revision != nil, fields == item.union(["destinationListID"]),
                  let destination = p.destinationListID, bounded(destination, 256),
                  destination != p.listID, destination != "__catalog__", !destination.contains(",")
            else { throw Failure.invalidCommand }
            guard readScope.contains(destination), writeScope.contains(destination) else { throw Failure.forbiddenList }
        case .complete, .resume:
            guard p.reminderID != nil, p.revision != nil, fields == item else { throw Failure.invalidCommand }
        case .read:
            guard p.reminderID != nil, fields == ["reminderID"] else { throw Failure.invalidCommand }
        case .catalog:
            guard p.listID == "__catalog__", fields.isEmpty else { throw Failure.invalidCommand }
        case .inventory:
            guard fields.isEmpty else { throw Failure.invalidCommand }
        case .list:
            guard fields.isSubset(of: page) else { throw Failure.invalidCommand }
        case .search:
            guard p.query != nil, fields.isSubset(of: page.union(["query"])) else { throw Failure.invalidCommand }
        }
        guard !o.values.contains(where: { $0 is NSNull }),
              p.clearDue != false, p.clearDue != true || p.due == nil,
              p.clearStart != false, p.clearStart != true || p.start == nil,
              p.clearNotes != false, p.clearNotes != true || p.notes == nil,
              p.clearURL != false, p.clearURL != true || p.url == nil,
              p.notes.map({ !$0.isEmpty && $0.utf8.count <= 2000 && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" }) }) ?? true,
              p.priority.map({ (0...9).contains($0) }) ?? true,
              p.url.map({ s in
                  guard bounded(s,2048), let u=URLComponents(string:s), (u.scheme?.lowercased()=="https" || u.scheme?.lowercased()=="http"), u.host?.isEmpty==false,
                        u.user==nil, u.password==nil, u.url != nil else { return false }
                  return true
              }) ?? true,
              (p.alarms?.count ?? 0) <= 3, (p.recurrence?.count ?? 0) <= 1 else { throw Failure.invalidCommand }
        func exact(_ value: Any, _ keys: Set<String>) throws -> [String:Any] {
            guard let obj=value as? [String:Any], Set(obj.keys).isSubset(of:keys),
                  !obj.values.contains(where: { $0 is NSNull }) else { throw Failure.invalidCommand }
            return obj
        }
        let dateKeys=Set(["kind","date","time","tzid","fold"])
        for key in ["due","start"] { if let date=o[key] { _ = try exact(date,dateKeys) } }
        if let alarms=o["alarms"] as? [Any] {
            for a in alarms { _ = try exact(a,["kind","at","offsetSeconds","name","latitude","longitude","radiusM","transition"]) }
        }
        if let rules=o["recurrence"] as? [Any] {
            for r in rules {
                let rule=try exact(r,["frequency","interval","weekdays","monthDays","months","yearDays","yearWeeks","positions","end"])
                if let days=rule["weekdays"] as? [Any] { for d in days { _ = try exact(d,["day","ordinal"]) } }
                if let end=rule["end"] {
                    let e=try exact(end,["date","count"])
                    if let d=e["date"] { _ = try exact(d,dateKeys) }
                }
            }
        }
        _ = try p.due?.components()
        _ = try p.start?.components()
        try p.recurrence?.forEach { try $0.validate() }
        try p.alarms?.forEach { _ = try $0.validated() }
        return p
    }

    private static func bounded(_ value: String, _ max: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= max
            && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}
