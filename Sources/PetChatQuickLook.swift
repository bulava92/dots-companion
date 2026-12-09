import AppKit
import QuickLookUI

/// Native macOS QuickLook & direct-open helper for PetChat attachments (files and images).
@MainActor
final class PetChatQuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = PetChatQuickLookController()

    struct Target {
        let id: String
        let path: String?
        let imageBase64: String?
    }

    private var previewURL: URL?
    private var tempImageCache: [String: URL] = [:]
    var hoveredTarget: Target?
    var selectedTarget: Target?

    func setHovered(id: String, path: String?, imageBase64: String?, inside: Bool) {
        if inside {
            let hasFile = (path.map { FileManager.default.fileExists(atPath: $0) } ?? false) || (imageBase64?.isEmpty == false)
            hoveredTarget = hasFile ? Target(id: id, path: path, imageBase64: imageBase64) : nil
        } else if hoveredTarget?.id == id {
            hoveredTarget = nil
        }
    }

    func resolveURL(id: String, path: String?, imageBase64: String?) -> URL? {
        if let path, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        if let cached = tempImageCache[id], FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        guard let b64 = imageBase64, !b64.isEmpty, let data = Data(base64Encoded: b64) else {
            return nil
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dots-chat-preview", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeId = id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        let url = dir.appendingPathComponent("img-\(safeId).jpg")
        do {
            try data.write(to: url, options: .atomic)
            if tempImageCache.count > 40 { tempImageCache.removeAll() }
            tempImageCache[id] = url
            return url
        } catch {
            return nil
        }
    }

    func openFile(id: String, path: String?, imageBase64: String?) {
        selectedTarget = Target(id: id, path: path, imageBase64: imageBase64)
        guard let url = resolveURL(id: id, path: path, imageBase64: imageBase64) else { return }
        NSWorkspace.shared.open(url)
    }

    func preview(id: String, path: String?, imageBase64: String?) {
        selectedTarget = Target(id: id, path: path, imageBase64: imageBase64)
        guard let url = resolveURL(id: id, path: path, imageBase64: imageBase64) else { return }
        togglePreview(url: url)
    }

    func togglePreview(url: URL) {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            if previewURL == url {
                panel.orderOut(nil)
                return
            }
        }
        previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.level = .petOverlay
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    func closeIfOpen() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        }
    }

    func handleSpacebar() -> Bool {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return true
        }
        guard let target = hoveredTarget ?? selectedTarget,
              let url = resolveURL(id: target.id, path: target.path, imageBase64: target.imageBase64) else {
            return false
        }
        togglePreview(url: url)
        return true
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURL == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { previewURL.map { $0 as NSURL } }
    }
}
