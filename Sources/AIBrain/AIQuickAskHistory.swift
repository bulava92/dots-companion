import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared AI Quick Ask Buttons

struct AIHoverPillButton: View {
    let title: String
    var symbol: String? = nil
    var tint: Color = .secondary
    var active: Bool = false
    var dotColor: Color? = nil
    var compact: Bool = true
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let dotColor {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                }
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 10 : 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(active || hovered ? (tint == .secondary ? .primary : tint) : .primary)
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: compact ? 26 : 28)
            .background(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).fill(
                    active
                        ? tint.opacity(hovered ? 0.28 : 0.20)
                        : (hovered ? tint.opacity(0.14) : Color.white.opacity(0.07))
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).strokeBorder(
                    active
                        ? tint.opacity(hovered ? 0.85 : 0.65)
                        : (hovered ? tint.opacity(0.55) : Color.white.opacity(0.11)),
                    lineWidth: 1
                )
            )
            .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hovered = inside
            DotsScrollCoordinator.setPointer(inside)
        }
        .onDisappear {
            if hovered { hovered = false; DotsScrollCoordinator.setPointer(false) }
        }
    }
}

struct AIHoverIconButton: View {
    let symbol: String
    var tint: Color = .secondary
    var active: Bool = false
    var size: CGFloat = 24
    var iconSize: CGFloat = 11.5
    var helpText: String = ""
    let action: () -> Void

    var body: some View {
        DotsIconButton(
            symbol: symbol,
            tint: tint == .secondary ? nil : tint,
            active: active,
            size: size,
            iconSize: iconSize,
            styleDark: true,
            helpText: helpText,
            action: action
        )
    }
}

// MARK: - Attached Images & Area Screenshot Helper

struct AIQuickAttachedImage: Identifiable, Equatable {
    let id: UUID
    let filename: String
    let jpegData: Data
    let previewData: Data // smaller thumbnail JPEG for history persistence

    init(id: UUID = UUID(), filename: String, jpegData: Data, previewData: Data? = nil) {
        self.id = id
        self.filename = filename
        self.jpegData = jpegData
        self.previewData = previewData ?? jpegData
    }

    var nsImage: NSImage? {
        NSImage(data: previewData) ?? NSImage(data: jpegData)
    }

    func toFileAttachment() -> AIFileAttachment {
        AIFileAttachment(filename: filename, mimeType: "image/jpeg", data: jpegData, extractedText: nil)
    }
}

enum AIQuickImageHelper {
    private static let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "gif", "bmp", "tiff"]

    static func build(from image: NSImage, filename: String) -> AIQuickAttachedImage? {
        guard let full = AIBrainAttachments.resizedJPEGData(from: image, maxDimension: 1280, quality: 0.82) else {
            return nil
        }
        let thumb = AIBrainAttachments.resizedJPEGData(from: image, maxDimension: 260, quality: 0.72) ?? full
        return AIQuickAttachedImage(filename: filename, jpegData: full, previewData: thumb)
    }

    /// Reads an image from pasteboard if one is present (returns nil when pasteboard only contains plain text).
    static func fromPasteboard(_ pb: NSPasteboard = .general) -> AIQuickAttachedImage? {
        let types = pb.types ?? []
        let hasRawImage = types.contains(.png) || types.contains(.tiff) || types.contains(NSPasteboard.PasteboardType("public.jpeg"))
        if hasRawImage, let img = NSImage(pasteboard: pb) {
            return build(from: img, filename: "clipboard-\(shortStamp()).jpg")
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls where imageExts.contains(url.pathExtension.lowercased()) {
                if let img = NSImage(contentsOf: url) {
                    return build(from: img, filename: url.lastPathComponent)
                }
            }
        }
        return nil
    }

    /// Runs interactive macOS area screenshot (`screencapture -i -x`) and returns the captured image.
    static func captureAreaScreenshot() async -> AIQuickAttachedImage? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("dots-ask-shot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let exitCode: Int32 = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-i", "-x", tmp.path]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    cont.resume(returning: proc.terminationStatus)
                } catch {
                    cont.resume(returning: -1)
                }
            }
        }
        guard exitCode == 0,
              FileManager.default.fileExists(atPath: tmp.path),
              let img = NSImage(contentsOf: tmp) else { return nil }
        return build(from: img, filename: "screenshot-\(shortStamp()).jpg")
    }

    @MainActor
    static func pickImageFromDisk() -> AIQuickAttachedImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) else {
            return nil
        }
        return build(from: img, filename: url.lastPathComponent)
    }

    private static func shortStamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "HHmmss"
        return f.string(from: Date())
    }
}

// MARK: - Persistent Local Chat Threads (~/.config/dots-companion/ai-chats.json, 0600)

struct AIStoredChatMessage: Codable, Equatable {
    let id: UUID
    let isUser: Bool
    let text: String
    let routeLabel: String
    let toolSummaries: [String]
    let contextTag: String?
    let imageThumbnailsB64: [String]
}

struct AIStoredChatThread: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    let createdAt: TimeInterval
    var updatedAt: TimeInterval
    var messages: [AIStoredChatMessage]
}

@MainActor
final class AIChatHistoryStore: ObservableObject {
    static let shared = AIChatHistoryStore()
    static let maxThreads = 10

    @Published private(set) var threads: [AIStoredChatThread] = []

    private let fileURL: URL

    private init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dots-companion", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("ai-chats.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([AIStoredChatThread].self, from: data) else {
            threads = []
            return
        }
        threads = Array(decoded.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(Self.maxThreads))
    }

    func saveThread(id: UUID, messages: [AIQuickChatMessage]) {
        let completed = messages.filter { !$0.isStreaming && (!$0.text.isEmpty || !$0.imageThumbnails.isEmpty) }
        guard !completed.isEmpty else { return }

        let firstUserText = completed.first(where: { $0.isUser })?.text
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? LT("Диалог")
        let firstLine = firstUserText.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? firstUserText
        let title = firstLine.count > 52 ? String(firstLine.prefix(51)) + "…" : firstLine
        let now = Date().timeIntervalSince1970

        let storedMessages: [AIStoredChatMessage] = completed.suffix(40).map { msg in
            AIStoredChatMessage(
                id: msg.id,
                isUser: msg.isUser,
                text: msg.text,
                routeLabel: msg.routeLabel,
                toolSummaries: msg.toolSummaries,
                contextTag: msg.contextTag,
                imageThumbnailsB64: msg.imageThumbnails.prefix(4).map { $0.base64EncodedString() }
            )
        }

        if let idx = threads.firstIndex(where: { $0.id == id }) {
            let created = threads[idx].createdAt
            threads[idx] = AIStoredChatThread(
                id: id,
                title: title.isEmpty ? threads[idx].title : title,
                createdAt: created,
                updatedAt: now,
                messages: storedMessages
            )
        } else {
            threads.insert(
                AIStoredChatThread(id: id, title: title.isEmpty ? LT("Диалог") : title, createdAt: now, updatedAt: now, messages: storedMessages),
                at: 0
            )
        }
        threads.sort(by: { $0.updatedAt > $1.updatedAt })
        if threads.count > Self.maxThreads {
            threads = Array(threads.prefix(Self.maxThreads))
        }
        persist()
    }

    func restoreMessages(from thread: AIStoredChatThread) -> [AIQuickChatMessage] {
        thread.messages.map { m in
            AIQuickChatMessage(
                id: m.id,
                isUser: m.isUser,
                text: m.text,
                routeLabel: m.routeLabel,
                toolSummaries: m.toolSummaries,
                contextTag: m.contextTag,
                imageThumbnails: m.imageThumbnailsB64.compactMap { Data(base64Encoded: $0) }
            )
        }
    }

    func deleteThread(id: UUID) {
        threads.removeAll { $0.id == id }
        persist()
    }

    func clearAll() {
        threads.removeAll()
        persist()
    }

    private func persist() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(threads) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

// MARK: - UI Helpers (Image Strip, Message Thumbnails, History Picker)

struct AIQuickImageAttachmentsBar: View {
    let images: [AIQuickAttachedImage]
    let accent: Color
    let onRemove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { item in
                    ZStack(alignment: .topTrailing) {
                        if let img = item.nsImage {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                                )
                        }
                        Button {
                            onRemove(item.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white, Color.black.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .offset(x: 4, y: -4)
                        .help(LT("Удалить"))
                    }
                    .padding(.top, 4)
                    .padding(.trailing, 4)
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

struct AIQuickMessageImagesRow: View {
    let imageDatas: [Data]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(imageDatas.enumerated()), id: \.offset) { _, data in
                if let img = NSImage(data: data) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 78, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                        )
                }
            }
        }
    }
}

struct AIQuickHistoryMenuButton: View {
    @ObservedObject private var history = AIChatHistoryStore.shared
    let activeThreadID: UUID
    let accent: Color
    let onSelectThread: (AIStoredChatThread) -> Void
    let onNewChat: () -> Void
    let onClearAll: () -> Void

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm"
        return f
    }()

    var body: some View {
        Menu {
            Button {
                onNewChat()
            } label: {
                Label(LT("Новый чат"), systemImage: "square.and.pencil")
            }

            if !history.threads.isEmpty {
                Divider()
                ForEach(history.threads) { thread in
                    let stamp = Self.timeFmt.string(from: Date(timeIntervalSince1970: thread.updatedAt))
                    Button {
                        onSelectThread(thread)
                    } label: {
                        HStack {
                            if thread.id == activeThreadID {
                                Image(systemName: "checkmark")
                            }
                            Text("\(thread.title) · \(stamp)")
                        }
                    }
                }
                Divider()
                Button(role: .destructive) {
                    onClearAll()
                } label: {
                    Label(LT("Очистить историю чатов"), systemImage: "trash")
                }
            } else {
                Divider()
                Text(LT("История диалогов пуста"))
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 10.5, weight: .semibold))
                if !history.threads.isEmpty {
                    Text("\(history.threads.count)")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                }
            }
            .foregroundStyle(history.threads.isEmpty ? Color.secondary : accent)
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(LT("История диалогов"))
    }
}
