import AppKit
import Foundation

let screenshotToClipboardEnabledKey = "screenshot-to-clipboard-enabled"
let screenshotDeleteOriginalKey = "screenshot-delete-original"

enum ScreenshotClipboardPrefs {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: screenshotToClipboardEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: screenshotToClipboardEnabledKey) }
    }

    static var deleteOriginal: Bool {
        get { UserDefaults.standard.bool(forKey: screenshotDeleteOriginalKey) }
        set { UserDefaults.standard.set(newValue, forKey: screenshotDeleteOriginalKey) }
    }
}

/// Watches for newly saved macOS screenshots (via Spotlight `kMDItemIsScreenCapture` + folder `DispatchSource`),
/// copies them straight into the system clipboard, and optionally removes the saved file from disk.
@MainActor
final class ScreenshotClipboardWatcher: NSObject {
    static let shared = ScreenshotClipboardWatcher()

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "tiff", "tif", "heic", "webp", "bmp"]

    private var metadataQuery: NSMetadataQuery?
    private var folderSource: DispatchSourceFileSystemObject?
    private var folderFD: Int32 = -1
    private var watchedFolderURL: URL?
    private var startedAt: Date = Date()
    private var knownFolderFiles: Set<String> = []
    private var processedKeys: Set<String> = []
    private var inFlightPaths: Set<String> = []

    private override init() {
        super.init()
    }

    func syncMonitoring() {
        if ScreenshotClipboardPrefs.enabled {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard metadataQuery == nil && folderSource == nil else { return }
        startedAt = Date()
        processedKeys.removeAll()
        inFlightPaths.removeAll()
        startFolderWatcher()
        startMetadataQuery()
    }

    func stop() {
        if let q = metadataQuery {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: q)
            q.stop()
            metadataQuery = nil
        }
        if let src = folderSource {
            src.cancel()
            folderSource = nil
        }
        if folderFD >= 0 {
            close(folderFD)
            folderFD = -1
        }
        watchedFolderURL = nil
        knownFolderFiles.removeAll()
        inFlightPaths.removeAll()
    }

    // MARK: - Screenshot Directory Detection

    private static func resolveScreenshotFolder() -> URL {
        if let raw = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return url
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private func startFolderWatcher() {
        let folder = Self.resolveScreenshotFolder()
        watchedFolderURL = folder
        knownFolderFiles = Self.snapshotImageNames(in: folder)

        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        folderFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scanWatchedFolder()
            }
        }
        src.setCancelHandler {
            close(fd)
        }
        folderFD = -1 // ownership transferred to cancel handler
        src.resume()
        folderSource = src
    }

    private static func snapshotImageNames(in folder: URL) -> Set<String> {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return Set(names.filter { isCandidateFileName($0) })
    }

    private static func isCandidateFileName(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return imageExtensions.contains(ext)
    }

    private func scanWatchedFolder() {
        guard let folder = watchedFolderURL else { return }
        let current = Self.snapshotImageNames(in: folder)
        let added = current.subtracting(knownFolderFiles)
        knownFolderFiles = current
        for name in added {
            let url = folder.appendingPathComponent(name)
            // Only pick up genuine macOS screenshots (Spotlight flag or very recent creation).
            if Self.looksLikeScreenshot(url: url, since: startedAt) {
                scheduleIngest(url: url)
            }
        }
    }

    private static func looksLikeScreenshot(url: URL, since: Date) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let created = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date) ?? .distantPast
        if created < since.addingTimeInterval(-2.0) { return false }
        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
           let flag = MDItemCopyAttribute(mdItem, "kMDItemIsScreenCapture" as CFString) as? NSNumber,
           flag.boolValue {
            return true
        }
        // Fallback when Spotlight hasn't indexed yet: macOS default prefixes (RU/EN)
        let lower = url.lastPathComponent.lowercased()
        return lower.contains("screenshot") || lower.contains("screen shot") || lower.contains("снимок экрана")
    }

    // MARK: - Spotlight Metadata Query

    private func startMetadataQuery() {
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1")
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        NotificationCenter.default.addObserver(self, selector: #selector(handleMetadataUpdate(_:)), name: .NSMetadataQueryDidUpdate, object: q)
        q.start()
        metadataQuery = q
    }

    @objc private func handleMetadataUpdate(_ note: Notification) {
        let added = (note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem]) ?? []
        let changed = (note.userInfo?[NSMetadataQueryUpdateChangedItemsKey] as? [NSMetadataItem]) ?? []
        for item in added + changed {
            guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let url = URL(fileURLWithPath: path)
            guard Self.isCandidateFileName(url.lastPathComponent) else { continue }
            let created = (item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date) ?? Date()
            guard created >= startedAt.addingTimeInterval(-2.0) else { continue }
            scheduleIngest(url: url)
        }
    }

    // MARK: - Copy to Clipboard (+ Optional Delete)

    private func scheduleIngest(url: URL) {
        let path = url.path
        guard !inFlightPaths.contains(path) else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let dedupKey = "\(path)|\(Int(mtime))"
        guard !processedKeys.contains(dedupKey) else { return }

        inFlightPaths.insert(path)
        Task { @MainActor [weak self] in
            defer { self?.inFlightPaths.remove(path) }
            guard let self, ScreenshotClipboardPrefs.enabled else { return }

            // Wait briefly for macOS screencapture to finish flushing the file.
            var lastSize: Int64 = -1
            var readyData: Data? = nil
            for attempt in 0..<8 {
                if attempt > 0 {
                    try? await Task.sleep(for: .milliseconds(90))
                } else {
                    try? await Task.sleep(for: .milliseconds(70))
                }
                guard FileManager.default.fileExists(atPath: path) else { return }
                let st = try? FileManager.default.attributesOfItem(atPath: path)
                let size = (st?[.size] as? NSNumber)?.int64Value ?? 0
                if size > 0 && size == lastSize {
                    if let data = try? Data(contentsOf: url), !data.isEmpty {
                        readyData = data
                        break
                    }
                }
                lastSize = size
            }
            guard let rawData = readyData ?? (try? Data(contentsOf: url)), !rawData.isEmpty else { return }
            guard let image = NSImage(data: rawData), image.size.width > 1, image.size.height > 1 else { return }

            let copied = Self.writeImageToClipboard(image: image, rawData: rawData, ext: url.pathExtension.lowercased())
            guard copied else { return }

            self.processedKeys.insert(dedupKey)
            if self.processedKeys.count > 200 {
                self.processedKeys.removeAll()
                self.processedKeys.insert(dedupKey)
            }

            if ScreenshotClipboardPrefs.deleteOriginal {
                try? FileManager.default.removeItem(at: url)
                self.knownFolderFiles.remove(url.lastPathComponent)
            }
        }
    }

    private static func writeImageToClipboard(image: NSImage, rawData: Data, ext: String) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        var wrote = false
        if ext == "png" {
            if pb.setData(rawData, forType: .png) { wrote = true }
        } else if let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) {
            if pb.setData(png, forType: .png) { wrote = true }
        }
        if let tiff = image.tiffRepresentation {
            if pb.setData(tiff, forType: .tiff) { wrote = true }
        }
        return wrote
    }
}
