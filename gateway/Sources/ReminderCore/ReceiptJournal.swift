import Darwin
import CryptoKit
import Foundation

/// The durable native journal is authoritative even if LaunchServices or MCP loses the response.
public struct ReceiptJournal {
    public enum Claim: Equatable { case armed, conflict, unknownNoRetry, replay(Data) }
    public enum JournalError: Error { case unsafeFile, io, missingClaim }
    private let root: URL
    public init(root: URL) throws {
        self.root = root
        var s = stat()
        guard lstat(root.path, &s) == 0, s.st_uid == getuid(),
              s.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), s.st_mode & 0o777 == 0o700
        else { throw JournalError.unsafeFile }
    }
    public func claim(id: UUID, canonical: Data) throws -> Claim {
        let key = Data(SHA256.hash(data: canonical))
        let claim = address(id, ".claim")
        if try writeNew(key, file: claim) { return .armed }
        guard try read(claim) == key else { return .conflict }
        if let result = try read(address(id, ".result")) { return .replay(result) }
        return .unknownNoRetry
    }
    public func finish(id: UUID, response: Data) throws {
        guard try read(address(id, ".claim")) != nil else { throw JournalError.missingClaim }
        guard !response.isEmpty, response.count <= 64 * 1024 else { throw JournalError.io }
        let tmp = root.appendingPathComponent(".receipt-" + UUID().uuidString)
        defer { _ = unlink(tmp.path) }
        guard try writeNew(response, file: tmp),
              renamex_np(tmp.path, address(id, ".result").path, UInt32(RENAME_EXCL)) == 0
        else { throw JournalError.io }
        try syncDirectory()
    }
    private func address(_ id: UUID, _ suffix: String) -> URL { root.appendingPathComponent(id.uuidString + suffix) }
    private func read(_ file: URL) throws -> Data? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw JournalError.io
        }
        let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_nlink == 1,
              s.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), s.st_mode & 0o777 == 0o600,
              s.st_size <= 64 * 1024 else { throw JournalError.unsafeFile }
        return try fh.readToEnd()
    }
    private func writeNew(_ data: Data, file: URL) throws -> Bool {
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        if fd < 0 {
            if errno == EEXIST { return false }
            throw JournalError.io
        }
        let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try fh.write(contentsOf: data)
        guard fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0 else { throw JournalError.io }
        try syncDirectory()
        return true
    }
    private func syncDirectory() throws {
        let dir = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard dir >= 0 else { throw JournalError.io }
        defer { close(dir) }
        guard fsync(dir) == 0 else { throw JournalError.io }
    }
}
