import Darwin
import Foundation

public struct DeletePermit: Codable {
    public let requestID: UUID
    public let listID: String
    public let reminderID: String
    public let revision: String
    public let expectedTitle: String
    public let allowsRepeatingEntry: Bool
    public let expires: Int64
    public let effect: String

    public func matches(_ c: RichCommand, now: Int64) -> Bool {
        c.operation == .delete && c.acknowledgeUnverifiedRecovery == true &&
            effect == "eventkit_remove_recovery_unverified" &&
            expires > now && expires-now <= 3600 &&
            !expectedTitle.isEmpty && expectedTitle.utf8.count <= 256 &&
            listID == c.listID && reminderID == c.reminderID && revision == c.revision &&
            requestID == c.requestID
    }

    public static func load(_ p: URL, command: RichCommand, now: Int64) throws -> Self {
        let fd=open(p.path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK)
        guard fd>=0 else { throw Failure.deletionPermissionRequired }
        let f=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var st=stat()
        guard fstat(fd,&st)==0, st.st_uid==getuid(), st.st_nlink==1,
              st.st_mode & mode_t(S_IFMT)==mode_t(S_IFREG), st.st_mode & 0o777==0o600,
              st.st_size<=16384, let raw=try f.read(upToCount:16385), raw.count<=16384,
              let data=try? JSONDecoder().decode([Self].self,from:raw),
              (1...6).contains(data.count),
              Set(data.map(\.requestID)).count==data.count,
              Set(data.map(\.reminderID)).count==data.count
        else { throw Failure.deletionPermissionRequired }
        let matching=data.filter{$0.matches(command,now:now)}
        guard matching.count==1 else { throw Failure.deletionPermissionRequired }
        return matching[0]
    }
}
