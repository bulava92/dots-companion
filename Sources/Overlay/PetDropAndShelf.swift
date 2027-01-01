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
    case image(NSImage, title: String, sourceURL: URL? = nil)
    case url(URL)
    case file(URL)
    case files([URL])
    case text(String)

    static func extract(from pb: NSPasteboard) -> PetPastePayload? {
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "bmp", "gif"]
        if let rawUrls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !rawUrls.isEmpty {
            var unique: [URL] = []
            var seen = Set<String>()
            for u in rawUrls {
                let key = u.standardizedFileURL.path
                if seen.insert(key).inserted { unique.append(u) }
            }
            if unique.count > 1 {
                return .files(unique)
            }
            if let first = unique.first {
                let ext = first.pathExtension.lowercased()
                if imageExts.contains(ext), let img = NSImage(contentsOf: first) {
                    return .image(img, title: first.lastPathComponent, sourceURL: first)
                }
                return .file(first)
            }
        }
        if let img = NSImage(pasteboard: pb), img.size.width > 1, img.size.height > 1 {
            return .image(img, title: LT("Скриншот из буфера"), sourceURL: nil)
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

extension CompanionDelegate {
    func sendMultipleFilesToPetLink(_ urls: [URL], targetDesc: String) {
        let total = urls.count
        guard total > 0 else { return }
        func step(index: Int, sent: Int, firstError: String?) {
            guard index < total else {
                let text: String
                let style: CardStyle
                if sent == total {
                    text = L("Отправила файлы (\(sent) шт.) \(targetDesc)", "Sent \(sent) files \(targetDesc)")
                    style = .praise
                } else if sent > 0 {
                    text = L("Отправила \(sent) из \(total) файлов \(targetDesc)", "Sent \(sent) of \(total) files \(targetDesc)")
                    style = .note
                } else {
                    text = L("Не удалось отправить файлы: \(firstError ?? "ошибка")", "Failed to send files: \(firstError ?? "error")")
                    style = .important
                }
                figure.act(Command(id: UUID(), kind: .card, text: text, expiresAt: Date().timeIntervalSince1970 + 22, style: style), cardTarget: .miniChat)
                return
            }
            PetLinkManager.shared.sendFile(url: urls[index]) { [weak self] result in
                guard self != nil else { return }
                switch result {
                case .success:
                    step(index: index + 1, sent: sent + 1, firstError: firstError)
                case .failure(let err):
                    step(index: index + 1, sent: sent, firstError: firstError ?? err.localizedDescription)
                }
            }
        }
        step(index: 0, sent: 0, firstError: nil)
    }

    func saveMultipleFilesToShelf(_ urls: [URL]) {
        for url in urls {
            PetShelfStore.shared.addFile(url)
        }
        figure.act(
            Command(
                id: UUID(),
                kind: .card,
                text: L("Положила в кармашек: \(urls.count) файлов", "Saved \(urls.count) files to Pocket"),
                expiresAt: Date().timeIntervalSince1970 + 20,
                style: .praise
            ),
            cardTarget: .shelf
        )
    }
}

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
        DotsIconButton(
            symbol: systemName,
            tint: tint,
            active: active,
            size: size,
            iconSize: iconSize,
            styleDark: styleDark,
            helpText: helpText,
            action: action
        )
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
    var onAnalyzeWithAI: ((PetShelfItem) -> Void)?

    func setPinned(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
    }

    func show() {
        if window == nil {
            let root = PetShelfWindowView(
                onTogglePin: { [weak self] pinned in
                    self?.setPinned(pinned)
                },
                onAnalyzeWithAI: { [weak self] item in
                    self?.onAnalyzeWithAI?(item)
                }
            )
            let hosting = NSHostingController(rootView: root)
            hosting.sizingOptions = []
            let win = SmoothScrollWindow(
                contentRect: NSRect(x: 0, y: 0, width: 430, height: 500),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            configureNativeTranslucentWindow(
                win,
                title: LT("Кармашек"),
                minSize: NSSize(width: 390, height: 380),
                maxSize: NSSize(width: 640, height: 840),
                pinKey: Self.pinKey
            )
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
    var onAnalyzeWithAI: ((PetShelfItem) -> Void)? = nil
    @ObservedObject private var store = PetShelfStore.shared
    @ObservedObject private var clipHistory = ClipboardHistoryStore.shared
    @ObservedObject private var link = PetLinkManager.shared
    @ObservedObject private var loc = AppLocalization.shared
    @State private var activeTab: Int = 0 // 0 = Pinned shelf, 1 = Clipboard history
    @State private var justPinnedClip = false
    @State private var copiedId: String?
    @State private var sentId: String?
    @State private var ocrBusyId: String?
    @Environment(\.colorScheme) private var colorScheme

    private var accent: Color { CustomPetStore.effectiveUIAccent(for: colorScheme) }
    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        ZStack {
            NativeWindowBackground(
                material: .underWindowBackground,
                tintOpacity: 0.42,
                accent: BotEyeColor.selected().swiftUIColor
            )

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Spacer().frame(width: 68)
                    HStack(spacing: 3) {
                        shelfTabButton(title: "\(LT("Кармашек")) (\(store.items.count))", selected: activeTab == 0) {
                            activeTab = 0
                        }
                        shelfTabButton(title: "\(LT("Буфер")) (\(clipHistory.entries.count))", selected: activeTab == 1) {
                            activeTab = 1
                        }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        WindowHeaderIconButton(
                            systemName: justPinnedClip ? "checkmark" : "doc.on.clipboard",
                            tint: justPinnedClip ? .green : accent,
                            active: justPinnedClip,
                            styleDark: false,
                            helpText: LT("Закрепить текущий буфер в Кармашек")
                        ) {
                            if clipHistory.pinCurrentPasteboardToShelf() != nil {
                                activeTab = 0
                                justPinnedClip = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                                    justPinnedClip = false
                                }
                            }
                        }
                        if (activeTab == 0 && !store.items.isEmpty) || (activeTab == 1 && !clipHistory.entries.isEmpty) {
                            WindowHeaderIconButton(
                                systemName: "trash",
                                tint: Color(red: 0.92, green: 0.34, blue: 0.34),
                                styleDark: false,
                                helpText: activeTab == 0 ? LT("Очистить кармашек") : LT("Очистить историю буфера")
                            ) {
                                if activeTab == 0 { store.clear() } else { clipHistory.clear() }
                            }
                        }
                        WindowPinButton(
                            storageKey: PetShelfWindowController.pinKey,
                            accent: accent,
                            styleDark: false,
                            onToggle: onTogglePin
                        )
                    }
                }
                .help(LT("Дроп на питомца или ⌘V при наведении"))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.55)).frame(height: 1)
                }

                if activeTab == 1 {
                    ClipboardHistoryTabView(accent: accent)
                } else if store.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "hand.draw.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(accent.opacity(0.78))
                        Text(LT("Кармашек пуст"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(LT("Перетащи картинку, файл, ссылку или текст прямо на питомца — или наведи курсор на него и нажми ⌘V."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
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
        .tint(accent)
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
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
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
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(Self.timeFmt.string(from: Date(timeIntervalSince1970: item.createdAt)))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }
                    if let ocr = item.ocrText, !ocr.isEmpty {
                        Text(ocr)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else if let text = item.text, !text.isEmpty {
                        Text(text)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else if item.kind == .image {
                        Text(LT("Изображение · нажми OCR, чтобы вытащить текст"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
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

                if CompanionModulePrefs.aiBrainEnabled, let onAnalyzeWithAI {
                    shelfChip(title: LT("ИИ"), symbol: "sparkles", tint: .purple) {
                        onAnalyzeWithAI(item)
                    }
                }

                Spacer(minLength: 4)

                if item.kind == .url || item.kind == .file || item.kind == .image {
                    ShelfIconButton(
                        symbol: "arrow.up.right.square",
                        tint: .secondary,
                        size: 24,
                        iconSize: 11,
                        help: LT("Открыть")
                    ) {
                        store.openItem(item)
                    }
                }

                ShelfIconButton(
                    symbol: "xmark",
                    tint: Color(red: 0.92, green: 0.36, blue: 0.36),
                    size: 24,
                    iconSize: 10,
                    help: LT("Удалить")
                ) {
                    store.remove(id: item.id)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.62 : 0.78))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 1)
        )
    }

    private func shelfChip(title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        ShelfActionChip(title: title, symbol: symbol, tint: tint, action: action)
    }

    private func shelfTabButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? accent : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? accent.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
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
    @Environment(\.colorScheme) private var colorScheme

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
            .foregroundStyle(hovered ? tint : .primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .fill(hovered ? tint.opacity(0.18) : Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .strokeBorder(hovered ? tint.opacity(0.58) : Color.primary.opacity(0.10), lineWidth: 1)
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

private struct ShelfIconButton: View {
    let symbol: String
    let tint: Color
    let size: CGFloat
    let iconSize: CGFloat
    let help: String
    let action: () -> Void

    var body: some View {
        DotsIconButton(
            symbol: symbol,
            tint: tint == .secondary ? nil : tint,
            size: size,
            iconSize: iconSize,
            helpText: help,
            action: action
        )
    }
}
