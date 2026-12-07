import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI
import Vision

// MARK: - Apple Vision Offline OCR

enum PetVisionOCR {
    static func recognizeText(from image: NSImage, completion: @escaping @MainActor (String?) -> Void) {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let cgImage = rep.cgImage else {
            Task { @MainActor in completion(nil) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ru-RU", "en-US"]
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            var recognized: String? = nil
            do {
                try handler.perform([request])
                if let obs = request.results, !obs.isEmpty {
                    let lines = obs.compactMap { $0.topCandidates(1).first?.string }
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if !lines.isEmpty {
                        recognized = lines.joined(separator: "\n")
                    }
                }
            } catch {
                recognized = nil
            }
            Task { @MainActor in completion(recognized) }
        }
    }
}

// MARK: - Drop Shelf Model & Store (up to 10 items)

enum PetShelfItemKind: String, Codable {
    case image
    case text
    case url
    case file
}

struct PetShelfItem: Codable, Equatable, Identifiable {
    let id: String
    let kind: PetShelfItemKind
    var title: String
    var text: String?
    var ocrText: String?
    var filePath: String?
    var imageFileName: String?
    let createdAt: TimeInterval
}

@MainActor
final class PetShelfStore: ObservableObject {
    static let shared = PetShelfStore()
    static let maxItems = 10

    @Published private(set) var items: [PetShelfItem] = []
    @Published var isWindowVisible = false

    private let baseDir: URL
    private let indexURL: URL
    private var imageCache: [String: NSImage] = [:]

    private init() {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        baseDir = appSup.appendingPathComponent("DotsCompanion/shelf", isDirectory: true)
        indexURL = baseDir.appendingPathComponent("items.json")
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        load()
    }

    func image(for item: PetShelfItem) -> NSImage? {
        guard let name = item.imageFileName else { return nil }
        if let cached = imageCache[name] { return cached }
        let url = baseDir.appendingPathComponent(name)
        guard let img = NSImage(contentsOf: url) else { return nil }
        imageCache[name] = img
        return img
    }

    @discardableResult
    func addImage(_ image: NSImage, title: String = "", runOCR: Bool = true, onOCRReady: ((String?, PetShelfItem) -> Void)? = nil) -> PetShelfItem {
        let title = title.isEmpty ? LT("Картинка") : title
        let id = UUID().uuidString.lowercased()
        let fileName = "\(id).jpg"
        let fileURL = baseDir.appendingPathComponent(fileName)
        if let data = PetLinkManager.compressImageForTransfer(image, maxSide: 1600, maxBytes: 1_500_000) {
            try? data.write(to: fileURL, options: .atomic)
        } else if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: fileURL, options: .atomic)
        }
        imageCache[fileName] = image

        let item = PetShelfItem(
            id: id,
            kind: .image,
            title: title,
            text: nil,
            ocrText: nil,
            filePath: nil,
            imageFileName: fileName,
            createdAt: Date().timeIntervalSince1970
        )
        insert(item)

        if runOCR {
            PetVisionOCR.recognizeText(from: image) { [weak self] recognized in
                guard let self else { return }
                var updated = item
                if let recognized, !recognized.isEmpty {
                    updated.ocrText = recognized
                    if let idx = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[idx].ocrText = recognized
                        self.save()
                    }
                }
                onOCRReady?(recognized, updated)
            }
        }
        return item
    }

    @discardableResult
    func addText(_ rawText: String) -> PetShelfItem {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? trimmed
        let title = String(firstLine.prefix(48))
        let item = PetShelfItem(
            id: UUID().uuidString.lowercased(),
            kind: .text,
            title: title.isEmpty ? LT("Текст") : title,
            text: String(trimmed.prefix(8000)),
            ocrText: nil,
            filePath: nil,
            imageFileName: nil,
            createdAt: Date().timeIntervalSince1970
        )
        insert(item)
        return item
    }

    @discardableResult
    func addURL(_ url: URL) -> PetShelfItem {
        let host = url.host ?? url.absoluteString
        let item = PetShelfItem(
            id: UUID().uuidString.lowercased(),
            kind: .url,
            title: String(host.prefix(48)),
            text: url.absoluteString,
            ocrText: nil,
            filePath: nil,
            imageFileName: nil,
            createdAt: Date().timeIntervalSince1970
        )
        insert(item)
        return item
    }

    @discardableResult
    func addFile(_ url: URL) -> PetShelfItem {
        let item = PetShelfItem(
            id: UUID().uuidString.lowercased(),
            kind: .file,
            title: url.lastPathComponent,
            text: url.path,
            ocrText: nil,
            filePath: url.path,
            imageFileName: nil,
            createdAt: Date().timeIntervalSince1970
        )
        insert(item)
        return item
    }

    func remove(id: String) {
        if let existing = items.first(where: { $0.id == id }), let file = existing.imageFileName {
            imageCache.removeValue(forKey: file)
            try? FileManager.default.removeItem(at: baseDir.appendingPathComponent(file))
        }
        items.removeAll { $0.id == id }
        save()
    }

    func clear() {
        for item in items {
            if let file = item.imageFileName {
                try? FileManager.default.removeItem(at: baseDir.appendingPathComponent(file))
            }
        }
        imageCache.removeAll()
        items.removeAll()
        save()
    }

    func copyToPasteboard(_ item: PetShelfItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch item.kind {
        case .image:
            if let img = image(for: item) {
                pb.writeObjects([img])
            }
        case .text, .url:
            if let text = item.text {
                pb.setString(text, forType: .string)
            }
        case .file:
            if let path = item.filePath {
                pb.writeObjects([URL(fileURLWithPath: path) as NSURL])
            }
        }
    }

    func copyOCRText(_ item: PetShelfItem) {
        guard let ocr = item.ocrText, !ocr.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(ocr, forType: .string)
    }

    func runOCR(for item: PetShelfItem, onDone: ((String?) -> Void)? = nil) {
        guard let img = image(for: item) else { onDone?(nil); return }
        PetVisionOCR.recognizeText(from: img) { [weak self] recognized in
            guard let self else { return }
            if let recognized, !recognized.isEmpty, let idx = self.items.firstIndex(where: { $0.id == item.id }) {
                self.items[idx].ocrText = recognized
                self.save()
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(recognized, forType: .string)
            }
            onDone?(recognized)
        }
    }

    @discardableResult
    func sendToPetLink(_ item: PetShelfItem, onFileError: ((String) -> Void)? = nil) -> Bool {
        let link = PetLinkManager.shared
        guard link.enabled, link.canSendNow else { return false }
        switch item.kind {
        case .image:
            guard let img = image(for: item) else { return false }
            let caption = item.ocrText.map { String($0.prefix(120)) }
            return link.sendImage(image: img, caption: caption)
        case .text, .url:
            guard let text = item.text, !text.isEmpty else { return false }
            link.sendChat(text: text)
            return true
        case .file:
            guard let path = item.filePath else { return false }
            link.sendFile(url: URL(fileURLWithPath: path)) { result in
                if case .failure(let err) = result {
                    onFileError?(err.localizedDescription)
                }
            }
            return true
        }
    }

    func openItem(_ item: PetShelfItem) {
        switch item.kind {
        case .url:
            if let str = item.text, let url = URL(string: str) {
                NSWorkspace.shared.open(url)
            }
        case .file:
            if let path = item.filePath {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        case .image:
            if let name = item.imageFileName {
                NSWorkspace.shared.open(baseDir.appendingPathComponent(name))
            }
        case .text:
            copyToPasteboard(item)
        }
    }

    private func insert(_ item: PetShelfItem) {
        items.insert(item, at: 0)
        if items.count > Self.maxItems {
            let overflow = items.suffix(from: Self.maxItems)
            for old in overflow {
                if let file = old.imageFileName {
                    imageCache.removeValue(forKey: file)
                    try? FileManager.default.removeItem(at: baseDir.appendingPathComponent(file))
                }
            }
            items = Array(items.prefix(Self.maxItems))
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([PetShelfItem].self, from: data) else { return }
        items = Array(saved.prefix(Self.maxItems))
    }
}

// MARK: - Hover Cmd+V HotKey (registered ONLY while cursor hovers the pet)

@MainActor
final class HoverPasteHotKey {
    private let signature: OSType = 0x48505354 // 'HPST'
    private let hotKeyId: UInt32 = 1
    private var handlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private let onPaste: @MainActor () -> Void
    private(set) var isArmed = false

    init(onPaste: @escaping @MainActor () -> Void) {
        self.onPaste = onPaste
    }

    func setArmed(_ armed: Bool) {
        if armed == isArmed { return }
        if armed { arm() } else { disarm() }
    }

    private func arm() {
        disarm()
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr, hkID.signature == 0x48505354, hkID.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let mgr = Unmanaged<HoverPasteHotKey>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in mgr.onPaste() }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        guard status == noErr else { return }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: hotKeyId)
        if RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &ref) == noErr,
           let ref {
            hotKeyRef = ref
            isArmed = true
        } else {
            if let handlerRef {
                RemoveEventHandler(handlerRef)
                self.handlerRef = nil
            }
        }
    }

    func disarm() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        isArmed = false
    }
}

// MARK: - Pasteboard Ingestion Helpers

enum PetPastePayload {
    case image(NSImage, title: String)
    case url(URL)
    case file(URL)
    case text(String)

    static func extract(from pb: NSPasteboard) -> PetPastePayload? {
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "bmp", "gif"]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            let ext = first.pathExtension.lowercased()
            if imageExts.contains(ext), let img = NSImage(contentsOf: first) {
                return .image(img, title: first.lastPathComponent)
            }
            return .file(first)
        }
        if let img = NSImage(pasteboard: pb), img.size.width > 1, img.size.height > 1 {
            return .image(img, title: LT("Скриншот из буфера"))
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let first = urls.first,
           let scheme = first.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return .url(first)
        }
        if let raw = pb.string(forType: .string) {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                if let url = URL(string: clean),
                   let scheme = url.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   url.host != nil {
                    return .url(url)
                }
                return .text(clean)
            }
        }
        return nil
    }
}

// MARK: - Long Paste as .txt File

extension PetLinkManager {
    static let longPasteFileThreshold = 1000

    private static let longTextFileDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    func sendTextAsFile(_ text: String, toPeerId: String? = nil, completion: (@MainActor (Result<String, Error>) -> Void)? = nil) {
        guard canSendNow else {
            completion?(.failure(NSError(domain: "PetLink", code: 1, userInfo: [NSLocalizedDescriptionKey: LT("Нет подключения к Pet Link")])))
            return
        }
        let stamp = Self.longTextFileDateFormatter.string(from: Date())
        let tempDir = FileManager.default.temporaryDirectory
        var tempURL = tempDir.appendingPathComponent("text-\(stamp).txt")
        if FileManager.default.fileExists(atPath: tempURL.path) {
            tempURL = tempDir.appendingPathComponent("text-\(stamp)-\(UUID().uuidString.prefix(4)).txt")
        }
        do {
            try Data(text.utf8).write(to: tempURL, options: .atomic)
        } catch {
            completion?(.failure(error))
            return
        }
        sendFile(url: tempURL, toPeerId: toPeerId) { result in
            try? FileManager.default.removeItem(at: tempURL)
            completion?(result)
        }
    }
}

// MARK: - Shelf Window Controller & View

@MainActor
struct WindowHeaderIconButton: View {
    let systemName: String
    let tint: Color
    var active: Bool = false
    var styleDark: Bool = true
    var size: CGFloat = 22
    var iconSize: CGFloat = 10.5
    let helpText: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(
                    active
                        ? tint
                        : (hovered
                            ? (styleDark ? Color.white.opacity(0.92) : Color.primary)
                            : (styleDark ? Color.white.opacity(0.54) : Color.secondary))
                )
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(
                        active
                            ? tint.opacity(0.18)
                            : (hovered
                                ? (styleDark ? Color.white.opacity(0.11) : Color.primary.opacity(0.08))
                                : Color.clear)
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(
                        active ? tint.opacity(0.45) : Color.clear,
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { inside in
            hovered = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hovered { hovered = false; NSCursor.pop() } }
        .help(helpText)
    }
}

@MainActor
struct WindowPinButton: View {
    let storageKey: String
    let accent: Color
    var styleDark: Bool = true
    var size: CGFloat = 22
    let onToggle: (Bool) -> Void
    @State private var pinned: Bool

    init(storageKey: String, accent: Color, styleDark: Bool = true, size: CGFloat = 22, onToggle: @escaping (Bool) -> Void) {
        self.storageKey = storageKey
        self.accent = accent
        self.styleDark = styleDark
        self.size = size
        self.onToggle = onToggle
        self._pinned = State(initialValue: UserDefaults.standard.bool(forKey: storageKey))
    }

    var body: some View {
        WindowHeaderIconButton(
            systemName: pinned ? "pin.fill" : "pin",
            tint: accent,
            active: pinned,
            styleDark: styleDark,
            size: size,
            iconSize: size <= 20 ? 9.5 : 10.5,
            helpText: pinned ? LT("Открепить окно") : LT("Поверх всех окон")
        ) {
            pinned.toggle()
            UserDefaults.standard.set(pinned, forKey: storageKey)
            onToggle(pinned)
        }
    }
}

@MainActor
final class PetShelfWindowController: NSObject, NSWindowDelegate {
    static let pinKey = "window-pin-pet-shelf"
    private var window: NSWindow?

    func setPinned(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
    }

    func show() {
        if window == nil {
            let root = PetShelfWindowView(onTogglePin: { [weak self] pinned in
                self?.setPinned(pinned)
            })
            let hosting = NSHostingController(rootView: root)
            hosting.sizingOptions = []
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 430, height: 500),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = LT("Кармашек")
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 400, height: 380)
            win.level = UserDefaults.standard.bool(forKey: Self.pinKey) ? .floating : .normal
            win.contentViewController = hosting
            win.center()
            win.delegate = self
            window = win
        }
        PetShelfStore.shared.isWindowVisible = true
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() {
        window?.orderOut(nil)
        PetShelfStore.shared.isWindowVisible = false
    }

    func windowWillClose(_ notification: Notification) {
        PetShelfStore.shared.isWindowVisible = false
    }
}

struct PetShelfWindowView: View {
    var onTogglePin: (Bool) -> Void = { _ in }
    @ObservedObject private var store = PetShelfStore.shared
    @ObservedObject private var link = PetLinkManager.shared
    @ObservedObject private var loc = AppLocalization.shared
    @State private var copiedId: String?
    @State private var sentId: String?
    @State private var ocrBusyId: String?

    private var accent: Color { BotEyeColor.selected().swiftUIColor }
    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.085, green: 0.082, blue: 0.092),
                    Color(red: 0.068, green: 0.066, blue: 0.075),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [accent.opacity(0.14), .clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 340
            )
            .allowsHitTesting(false)

            RadialGradient(
                colors: [accent.opacity(0.06), .clear],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 280
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Spacer().frame(width: 60)
                    Text(LT("Кармашек"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("\(store.items.count)/\(PetShelfStore.maxItems)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(accent.opacity(0.92))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(accent.opacity(0.14)))
                    Spacer(minLength: 6)
                    HStack(spacing: 3) {
                        if !store.items.isEmpty {
                            WindowHeaderIconButton(
                                systemName: "trash",
                                tint: Color(red: 1.0, green: 0.46, blue: 0.46),
                                styleDark: true,
                                helpText: LT("Очистить кармашек")
                            ) {
                                store.clear()
                            }
                        }
                        WindowPinButton(
                            storageKey: PetShelfWindowController.pinKey,
                            accent: accent,
                            styleDark: true,
                            onToggle: onTogglePin
                        )
                    }
                }
                .help(LT("Дроп на питомца или ⌘V при наведении"))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Color.white.opacity(0.02))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                }

                if store.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "hand.draw.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(accent.opacity(0.75))
                        Text(LT("Кармашек пуст"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(LT("Перетащи картинку, файл, ссылку или текст прямо на питомца — или наведи курсор на него и нажми ⌘V."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.58))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 270)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(store.items) { item in
                                shelfRow(item)
                            }
                        }
                        .padding(14)
                    }
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(.dark)
    }

    private func shelfRow(_ item: PetShelfItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                if item.kind == .image, let nsImg = store.image(for: item) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                } else {
                    let icon: String = {
                        switch item.kind {
                        case .image: return "photo.fill"
                        case .url: return "link"
                        case .file:
                            if let path = item.filePath {
                                var isDir: ObjCBool = false
                                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                                    return "folder.fill"
                                }
                                if path.lowercased().hasSuffix(".zip") { return "doc.zipper" }
                            }
                            return "doc.fill"
                        case .text: return "text.alignleft"
                        }
                    }()
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.14)))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(Self.timeFmt.string(from: Date(timeIntervalSince1970: item.createdAt)))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.42))
                            .fixedSize()
                    }
                    if let ocr = item.ocrText, !ocr.isEmpty {
                        Text(ocr)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(2)
                    } else if let text = item.text, !text.isEmpty {
                        Text(text)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(2)
                    } else if item.kind == .image {
                        Text(LT("Изображение · нажми OCR, чтобы вытащить текст"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.42))
                            .lineLimit(1)
                    }
                }
            }

            HStack(spacing: 6) {
                shelfChip(
                    title: copiedId == item.id ? LT("Готово") : LT("Копировать"),
                    symbol: copiedId == item.id ? "checkmark" : "doc.on.doc",
                    tint: accent
                ) {
                    store.copyToPasteboard(item)
                    flashCopied(item.id)
                }

                if item.kind == .image {
                    if let ocr = item.ocrText, !ocr.isEmpty {
                        shelfChip(title: LT("OCR текст"), symbol: "text.viewfinder", tint: .mint) {
                            store.copyOCRText(item)
                            flashCopied(item.id)
                        }
                    } else {
                        shelfChip(title: ocrBusyId == item.id ? LT("Читаю…") : "OCR", symbol: "text.viewfinder", tint: .mint) {
                            ocrBusyId = item.id
                            store.runOCR(for: item) { _ in ocrBusyId = nil }
                        }
                    }
                }

                if link.enabled && link.canSendNow {
                    shelfChip(
                        title: sentId == item.id ? LT("Ушло!") : (link.selectedTargetPeer.map { "→ \($0.name)" } ?? LT("В чат")),
                        symbol: sentId == item.id ? "checkmark.circle.fill" : "paperplane.fill",
                        tint: .green
                    ) {
                        if store.sendToPetLink(item) {
                            sentId = item.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                if sentId == item.id { sentId = nil }
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                if item.kind == .url || item.kind == .file || item.kind == .image {
                    ShelfIconButton(
                        symbol: "arrow.up.right.square",
                        tint: .white.opacity(0.82),
                        size: 24,
                        iconSize: 11,
                        help: LT("Открыть")
                    ) {
                        store.openItem(item)
                    }
                }

                ShelfIconButton(
                    symbol: "xmark",
                    tint: Color(red: 1.0, green: 0.52, blue: 0.52),
                    size: 24,
                    iconSize: 10,
                    help: LT("Удалить")
                ) {
                    store.remove(id: item.id)
                }
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
    }

    private func shelfChip(title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        ShelfActionChip(title: title, symbol: symbol, tint: tint, action: action)
    }

    private func flashCopied(_ id: String) {
        copiedId = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedId == id { copiedId = nil }
        }
    }
}

private struct ShelfActionChip: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: true)
            .foregroundStyle(hovered ? .white : tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(hovered ? 0.30 : 0.14)))
            .overlay(Capsule().strokeBorder(tint.opacity(hovered ? 0.80 : 0.30), lineWidth: 0.9))
            .shadow(color: hovered ? tint.opacity(0.40) : .clear, radius: 5)
            .scaleEffect(hovered && !reduceMotion ? 1.04 : 1.0)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                hovered = inside
            }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            if hovered { hovered = false; NSCursor.pop() }
        }
    }
}

private struct ShelfIconButton: View {
    let symbol: String
    let tint: Color
    let size: CGFloat
    let iconSize: CGFloat
    let help: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(hovered ? .white : tint)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(hovered ? tint.opacity(0.28) : Color.white.opacity(0.07))
                )
                .overlay(
                    Circle()
                        .strokeBorder(hovered ? tint.opacity(0.75) : Color.white.opacity(0.10), lineWidth: 0.9)
                )
                .shadow(color: hovered ? tint.opacity(0.38) : .clear, radius: 4)
                .scaleEffect(hovered && !reduceMotion ? 1.07 : 1.0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                hovered = inside
            }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            if hovered { hovered = false; NSCursor.pop() }
        }
    }
}
