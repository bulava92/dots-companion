import AppKit
import ApplicationServices
import Foundation

public enum MusicOperation: String, Codable { case status, play, pause, next, previous }
public enum MusicNativeError: Error, Equatable { case notRunning, permissionRequired, nativeUnavailable, unrecognisedResponse }
public struct MusicSnapshot: Codable, Equatable {
    public enum State: String, Codable { case stopped, paused, playing, unknown }
    public let state: State
    public let trackID: String?
    public let title: String?
    public let artist: String?
    public init(state: State, trackID: String? = nil, title: String? = nil, artist: String? = nil) {
        self.state = state; self.trackID = trackID; self.title = title; self.artist = artist
    }
}

public protocol MusicEventEndpoint {
    func state() throws -> MusicSnapshot.State
    func track() throws -> (id: String?, title: String?, artist: String?)
    func send(_ operation: MusicOperation) throws
}

public struct MusicNative {
    public typealias Connect = () throws -> (any MusicEventEndpoint)?
    private let connect: Connect
    public init(connect: @escaping Connect = { try MusicProcess.connect() }) { self.connect = connect }

    public func snapshot() throws -> MusicSnapshot {
        guard let endpoint = try connect() else { throw MusicNativeError.notRunning }
        let state = try endpoint.state()
        // A stopped Music player need not have a current track.
        guard state == .paused || state == .playing else { return MusicSnapshot(state:state) }
        let track = try endpoint.track()
        func clipped(_ s: String?) -> String? { s.map { String($0.prefix(128)) } }
        return MusicSnapshot(state:state, trackID:clipped(track.id), title:clipped(track.title), artist:clipped(track.artist))
    }
    public func perform(_ operation: MusicOperation) throws {
        guard operation != .status else { throw MusicNativeError.nativeUnavailable }
        guard let endpoint = try connect() else { throw MusicNativeError.notRunning }
        try endpoint.send(operation)
    }
}

public final class MusicProcess: MusicEventEndpoint {
    private let app: NSRunningApplication
    private let target: NSAppleEventDescriptor
    private static let musicID = "com.apple.Music"
    private init(_ app: NSRunningApplication) {
        self.app = app
        // Target the already-running process, never a bundle-ID event that can launch it.
        self.target = NSAppleEventDescriptor(processIdentifier: app.processIdentifier)
    }

    public static func connect() throws -> MusicProcess? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: musicID)
            .first(where: { !$0.isTerminated && $0.bundleURL?.path == "/System/Applications/Music.app" })
        else { return nil }
        return MusicProcess(app)
    }
    public func requestReadAutomationPermission() throws {
        guard !app.isTerminated,
              NSRunningApplication(processIdentifier: app.processIdentifier)?.bundleIdentifier == Self.musicID,
              let address=target.aeDesc else { throw MusicNativeError.notRunning }
        let auth=AEDeterminePermissionToAutomateTarget(address, Self.four("core"), Self.four("getd"), true)
        guard auth==noErr else {
            if auth == -1743 || auth == -1744 { throw MusicNativeError.permissionRequired }
            throw MusicNativeError.nativeUnavailable
        }
    }
    private static func four(_ s: String) -> OSType {
        s.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }
    private func event(_ group: String, _ operation: String, parameter: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor? {
        guard !app.isTerminated,
              NSRunningApplication(processIdentifier: app.processIdentifier)?.bundleIdentifier == Self.musicID,
              let address = target.aeDesc else { throw MusicNativeError.notRunning }
        let eventClass = Self.four(group), eventID = Self.four(operation)
        let auth = AEDeterminePermissionToAutomateTarget(address, eventClass, eventID, false)
        guard auth == noErr else {
            if auth == -1743 || auth == -1744 { throw MusicNativeError.permissionRequired }
            throw MusicNativeError.nativeUnavailable
        }
        let event = NSAppleEventDescriptor(eventClass:eventClass, eventID:eventID, targetDescriptor:target,
                                           returnID:AEReturnID(kAutoGenerateReturnID), transactionID:AETransactionID(kAnyTransactionID))
        if let parameter { event.setParam(parameter, forKeyword: AEKeyword(keyDirectObject)) }
        let result = try event.sendEvent(options:[.waitForReply,.neverInteract],timeout:1.5)
        if let code = result.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)), code.int32Value != 0 {
            throw MusicNativeError.nativeUnavailable
        }
        return result.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }

    static func property(_ name: String, containing container: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode:DescType(typeProperty)), forKeyword:AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode:DescType(formPropertyID)), forKeyword:AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(typeCode:Self.four(name)), forKeyword:AEKeyword(keyAEKeyData))
        record.setDescriptor(container ?? NSAppleEventDescriptor.null(), forKeyword:AEKeyword(keyAEContainer))
        guard let d = record.coerce(toDescriptorType:DescType(typeObjectSpecifier)) else {
            throw MusicNativeError.unrecognisedResponse
        }
        return d
    }

    public func state() throws -> MusicSnapshot.State {
        guard let value = try event("core","getd", parameter:Self.property("pPlS")) else { throw MusicNativeError.unrecognisedResponse }
        switch value.enumCodeValue {
        case Self.four("kPSS"): return .stopped
        case Self.four("kPSP"): return .playing
        case Self.four("kPSp"): return .paused
        default: return .unknown
        }
    }

    public func track() throws -> (id: String?, title: String?, artist: String?) {
        // Resolve current-track spec once; ask all fields of that item, not repeated
        // reads of the live "current track" property across a song boundary.
        guard let pinned = try event("core","getd",parameter:Self.property("pTrk")),
              pinned.descriptorType == DescType(typeObjectSpecifier) else { throw MusicNativeError.unrecognisedResponse }
        func field(_ key: String) throws -> String? { try event("core","getd",parameter:Self.property(key,containing:pinned))?.stringValue }
        return (try field("pPIS"),try field("pnam"),try field("pArt"))
    }

    public func send(_ operation: MusicOperation) throws {
        let code: String
        switch operation {
        case .status: throw MusicNativeError.nativeUnavailable
        case .play: code = "Play"
        case .pause: code = "Paus"
        case .next: code = "Next"
        case .previous: code = "Prev"
        }
        _ = try event("hook",code)
    }
}
