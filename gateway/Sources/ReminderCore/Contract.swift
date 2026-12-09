import Foundation

public enum Operation: String, Decodable {
    case list, read, create, edit, complete
    public var mutates: Bool { self == .create || self == .edit || self == .complete }
}

public enum Failure: String, Error {
    case invalidCommand, deletionPermissionRequired, deletionTargetChanged, unsupportedExistingFields, unsupportedDatePersistence, mutationBusy, forbiddenList, notFound, staleItem, permissionRequired, accessDenied, readFailed, inventoryTooLarge, writeUnconfirmed
}

public struct Command: Decodable {
    public let requestID: UUID
    public let operation: Operation
    public let listID: String
    public let reminderID: String?
    public let title: String?
    public let expectedRevision: String?
    public let limit: Int?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case requestID, operation, listID, reminderID, title, expectedRevision, limit
    }

    public static func parse(_ bytes: Data, allowedLists: Set<String>) throws -> Self {
        guard bytes.count <= 8192,
              let pairs = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(pairs.keys).isSubset(of: Set(CodingKeys.allCases.map(\.rawValue))),
              let cmd = try? JSONDecoder().decode(Self.self, from: bytes),
              validID(cmd.listID),
              cmd.reminderID.map(validID) ?? true,
              cmd.expectedRevision.map(validID) ?? true,
              cmd.limit.map({ (1...100).contains($0) }) ?? true else { throw Failure.invalidCommand }
        let titleValid = cmd.title.map { $0.count <= 256 && !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.contains(where: { $0.isNewline }) } ?? false
        switch cmd.operation {
        case .list:
            guard cmd.reminderID == nil, cmd.title == nil, cmd.expectedRevision == nil else { throw Failure.invalidCommand }
        case .read:
            guard cmd.reminderID != nil, cmd.title == nil, cmd.expectedRevision == nil, cmd.limit == nil else { throw Failure.invalidCommand }
        case .create:
            guard titleValid, cmd.reminderID == nil, cmd.expectedRevision == nil, cmd.limit == nil else { throw Failure.invalidCommand }
        case .edit:
            guard titleValid, cmd.reminderID != nil, cmd.expectedRevision != nil, cmd.limit == nil else { throw Failure.invalidCommand }
        case .complete:
            guard cmd.reminderID != nil, cmd.title == nil, cmd.expectedRevision != nil, cmd.limit == nil else { throw Failure.invalidCommand }
        }
        guard allowedLists.contains(cmd.listID) else { throw Failure.forbiddenList }
        return cmd
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

public struct ReminderValue: Codable, Equatable {
    public let id: String
    public let listID: String
    public let title: String
    public let isCompleted: Bool
    public let revision: String?
    public init(id: String, listID: String, title: String, isCompleted: Bool, revision: String?) {
        self.id = id
        self.listID = listID
        self.title = title
        self.isCompleted = isCompleted
        self.revision = revision
    }
}

public struct Outcome: Encodable {
    public let requestID: UUID?
    public let status: String
    public let error: String?
    public let items: [ReminderValue]?

    public static func success(_ cmd: Command, _ items: [ReminderValue]) -> Self {
        Self(requestID: cmd.requestID, status: cmd.operation.mutates ? "confirmed_local" : "read", error: nil, items: items)
    }
    public static func failed(_ id: UUID?, _ failure: Failure) -> Self {
        Self(requestID: id, status: failure == .writeUnconfirmed ? "unknown_no_retry" : "rejected", error: failure.rawValue, items: nil)
    }
}
