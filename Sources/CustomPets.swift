import AppKit
import SwiftUI

enum CustomBodyShape: String, Codable, CaseIterable, Identifiable {
    case classic
    case round
    case tall
    case chibi

    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return LT("Обычный")
        case .round: return LT("Шар")
        case .tall: return LT("Вытянутый")
        case .chibi: return LT("Чиби")
        }
    }
}

enum CustomEarStyle: String, Codable, CaseIterable, Identifiable {
    case classic
    case cat
    case bunny
    case fox
    case bear
    case antenna
    case headphones
    case horns
    case none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return LT("Обычные")
        case .cat: return LT("Кошачьи")
        case .bunny: return LT("Кроличьи")
        case .fox: return LT("Лисьи")
        case .bear: return LT("Мишка")
        case .antenna: return LT("Антенны")
        case .headphones: return LT("Наушники")
        case .horns: return LT("Рожки")
        case .none: return LT("Без ушек")
        }
    }
}

enum CustomAccessoryStyle: String, Codable, CaseIterable, Identifiable {
    case none
    case halo
    case crown
    case bow
    case glasses
    case sprout

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return LT("Нет")
        case .halo: return LT("Нимб")
        case .crown: return LT("Корона")
        case .bow: return LT("Бантик")
        case .glasses: return LT("Очки")
        case .sprout: return LT("Росток")
        }
    }
}

enum CustomEyeStyle: String, Codable, CaseIterable, Identifiable {
    case led
    case cat
    case dots
    case star

    var id: String { rawValue }
    var title: String {
        switch self {
        case .led: return "LED"
        case .cat: return LT("Кошачьи")
        case .dots: return LT("Точки")
        case .star: return LT("Звёзды")
        }
    }
}

struct CustomPetBody: Codable, Equatable {
    var shape: CustomBodyShape = .classic
    var color: String = "#1a1826"
    var trimColor: String = "#ff4fd8"
    var metalness: Double = 0.25
    var roughness: Double = 0.35
    var opacity: Double = 1.0
}

struct CustomPetEars: Codable, Equatable {
    var style: CustomEarStyle = .cat
    var scale: Double = 1.05
}

struct CustomPetVisor: Codable, Equatable {
    var eyeColor: String = "#ff7be5"
    var eyeGlow: String = "#ff2ec4"
    var eyeStyle: CustomEyeStyle = .led
    var blush: Bool = true

    init(eyeColor: String = "#ff7be5", eyeGlow: String = "#ff2ec4", eyeStyle: CustomEyeStyle = .led, blush: Bool = true) {
        self.eyeColor = eyeColor
        self.eyeGlow = eyeGlow
        self.eyeStyle = eyeStyle
        self.blush = blush
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eyeColor = (try? c.decode(String.self, forKey: .eyeColor)) ?? "#ff7be5"
        eyeGlow = (try? c.decode(String.self, forKey: .eyeGlow)) ?? eyeColor
        eyeStyle = (try? c.decode(CustomEyeStyle.self, forKey: .eyeStyle)) ?? .led
        blush = (try? c.decode(Bool.self, forKey: .blush)) ?? false
    }
}

struct CustomPetSpec: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var body: CustomPetBody = CustomPetBody()
    var ears: CustomPetEars = CustomPetEars()
    var visor: CustomPetVisor = CustomPetVisor()
    var accessory: CustomAccessoryStyle = .none

    init(
        id: String,
        name: String,
        body: CustomPetBody = CustomPetBody(),
        ears: CustomPetEars = CustomPetEars(),
        visor: CustomPetVisor = CustomPetVisor(),
        accessory: CustomAccessoryStyle = .none
    ) {
        self.id = id
        self.name = name
        self.body = body
        self.ears = ears
        self.visor = visor
        self.accessory = accessory
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "pet-\(Int(Date().timeIntervalSince1970))"
        name = (try? c.decode(String.self, forKey: .name)) ?? LT("Мой питомец")
        body = (try? c.decode(CustomPetBody.self, forKey: .body)) ?? CustomPetBody()
        ears = (try? c.decode(CustomPetEars.self, forKey: .ears)) ?? CustomPetEars()
        visor = (try? c.decode(CustomPetVisor.self, forKey: .visor)) ?? CustomPetVisor()
        accessory = (try? c.decode(CustomAccessoryStyle.self, forKey: .accessory)) ?? .none
    }

    var signature: String {
        "\(id)|\(body.shape.rawValue)|\(body.color)|\(body.trimColor)|\(Int(body.metalness*100))|\(Int(body.roughness*100))|\(Int(body.opacity*100))|\(ears.style.rawValue)|\(Int(ears.scale*100))|\(visor.eyeColor)|\(visor.eyeGlow)|\(visor.eyeStyle.rawValue)|\(visor.blush)|\(accessory.rawValue)"
    }

    static var presets: [CustomPetSpec] {
        [
        CustomPetSpec(
            id: "cyber-cat",
            name: LT("Кибер-котик"),
            body: CustomPetBody(shape: .round, color: "#191726", trimColor: "#ff4fd8", metalness: 0.35, roughness: 0.28, opacity: 1.0),
            ears: CustomPetEars(style: .cat, scale: 1.15),
            visor: CustomPetVisor(eyeColor: "#ff85eb", eyeGlow: "#ff2ec4", eyeStyle: .cat, blush: true),
            accessory: .none
        ),
        CustomPetSpec(
            id: "sakura-bunny",
            name: LT("Сакура-кролик"),
            body: CustomPetBody(shape: .chibi, color: "#f2dfe8", trimColor: "#ff8ab8", metalness: 0.08, roughness: 0.42, opacity: 1.0),
            ears: CustomPetEars(style: .bunny, scale: 1.2),
            visor: CustomPetVisor(eyeColor: "#ff9ed0", eyeGlow: "#ff5ca8", eyeStyle: .dots, blush: true),
            accessory: .bow
        ),
        CustomPetSpec(
            id: "ice-fox",
            name: LT("Ледяной лис"),
            body: CustomPetBody(shape: .classic, color: "#121b2b", trimColor: "#6be5ff", metalness: 0.30, roughness: 0.26, opacity: 1.0),
            ears: CustomPetEars(style: .fox, scale: 1.22),
            visor: CustomPetVisor(eyeColor: "#9ef6ff", eyeGlow: "#38d9ff", eyeStyle: .cat, blush: false),
            accessory: .halo
        ),
        CustomPetSpec(
            id: "neon-dj",
            name: LT("Неон-DJ"),
            body: CustomPetBody(shape: .classic, color: "#111622", trimColor: "#42f5c5", metalness: 0.55, roughness: 0.22, opacity: 1.0),
            ears: CustomPetEars(style: .headphones, scale: 1.05),
            visor: CustomPetVisor(eyeColor: "#75ffe0", eyeGlow: "#1be8b8", eyeStyle: .led, blush: false),
            accessory: .none
        ),
        CustomPetSpec(
            id: "royal-bot",
            name: LT("Золотой король"),
            body: CustomPetBody(shape: .tall, color: "#221b16", trimColor: "#f7c459", metalness: 0.72, roughness: 0.24, opacity: 1.0),
            ears: CustomPetEars(style: .antenna, scale: 1.05),
            visor: CustomPetVisor(eyeColor: "#ffe08a", eyeGlow: "#ffaa22", eyeStyle: .star, blush: false),
            accessory: .crown
        ),
        CustomPetSpec(
            id: "imp-glass",
            name: LT("Дымчатый бесёнок"),
            body: CustomPetBody(shape: .round, color: "#1d1424", trimColor: "#ff5c7c", metalness: 0.18, roughness: 0.16, opacity: 0.58),
            ears: CustomPetEars(style: .horns, scale: 1.15),
            visor: CustomPetVisor(eyeColor: "#ff829b", eyeGlow: "#ff3366", eyeStyle: .cat, blush: true),
            accessory: .none
        ),
        CustomPetSpec(
            id: "matcha-bear",
            name: LT("Матча-мишка"),
            body: CustomPetBody(shape: .chibi, color: "#e8efe6", trimColor: "#54c98b", metalness: 0.06, roughness: 0.44, opacity: 1.0),
            ears: CustomPetEars(style: .bear, scale: 1.10),
            visor: CustomPetVisor(eyeColor: "#7ef5b8", eyeGlow: "#2ed687", eyeStyle: .dots, blush: true),
            accessory: .sprout
        ),
        CustomPetSpec(
            id: "cyber-nerd",
            name: LT("Индиго-хакер"),
            body: CustomPetBody(shape: .classic, color: "#141422", trimColor: "#9d7aff", metalness: 0.45, roughness: 0.24, opacity: 1.0),
            ears: CustomPetEars(style: .headphones, scale: 1.05),
            visor: CustomPetVisor(eyeColor: "#cbb8ff", eyeGlow: "#8c5eff", eyeStyle: .led, blush: false),
            accessory: .glasses
        )
        ]
    }

    static func random() -> CustomPetSpec {
        let palettes: [(String, String, String, String)] = [
            ("#171926", "#66f2cc", "#9efae6", "#3de0c2"),
            ("#1d1629", "#c77dff", "#e0b3ff", "#9d4edd"),
            ("#f0e6ef", "#ff758f", "#ff8fab", "#ff4d6d"),
            ("#141b24", "#ffb703", "#ffd166", "#fb8500"),
            ("#18221e", "#80ed99", "#c7f9cc", "#57cc99"),
            ("#211a1e", "#f72585", "#ff70a6", "#b5179e"),
        ]
        let pal = palettes.randomElement()!
        let names = AppLocalization.isEnglishNow
            ? ["Neo Cat", "Star Bot", "Moon Fox", "Pixel", "Misty", "Sparky", "Cyber Chibi", "Aurora"]
            : ["Нео-кот", "Звёздный бот", "Лунный лис", "Пиксель", "Мисти", "Спарки", "Кибер-чиби", "Аврора"]
        return CustomPetSpec(
            id: "custom-\(Int.random(in: 1000...9999))",
            name: names.randomElement()!,
            body: CustomPetBody(
                shape: CustomBodyShape.allCases.randomElement()!,
                color: pal.0,
                trimColor: pal.1,
                metalness: Double.random(in: 0.1...0.75),
                roughness: Double.random(in: 0.16...0.55),
                opacity: Int.random(in: 0..<4) == 0 ? Double.random(in: 0.55...0.82) : 1.0
            ),
            ears: CustomPetEars(
                style: CustomEarStyle.allCases.filter { $0 != .none }.randomElement()!,
                scale: Double.random(in: 0.9...1.3)
            ),
            visor: CustomPetVisor(
                eyeColor: pal.2,
                eyeGlow: pal.3,
                eyeStyle: CustomEyeStyle.allCases.randomElement()!,
                blush: Bool.random()
            ),
            accessory: CustomAccessoryStyle.allCases.randomElement()!
        )
    }
}

extension NSColor {
    convenience init?(hexString: String) {
        var clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#ffffff" }
        let r = Int(round(max(0, min(1, c.redComponent)) * 255))
        let g = Int(round(max(0, min(1, c.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, c.blueComponent)) * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}

extension Color {
    init(hexString: String, fallback: Color = .accentColor) {
        if let ns = NSColor(hexString: hexString) {
            self.init(nsColor: ns)
        } else {
            self = fallback
        }
    }
}

@MainActor
final class CustomPetStore: ObservableObject {
    static let shared = CustomPetStore()
    static let activeIdKey = "custom-pet-active-id"
    nonisolated(unsafe) static var currentOverride: CustomPetSpec? = nil

    @Published var pets: [CustomPetSpec] = []
    @Published var activePetId: String? = nil

    var activePet: CustomPetSpec? {
        guard let id = activePetId else { return nil }
        return pets.first(where: { $0.id == id })
    }

    static var petsDirectory: URL {
        let env = ProcessInfo.processInfo.environment["DOTS_COMPANION_RUNTIME_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: URL
        if let env, !env.isEmpty {
            base = URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("dots-companion", isDirectory: true)
        }
        return base.appendingPathComponent("pets", isDirectory: true)
    }

    private init() {
        reload()
    }

    func reload() {
        let dir = Self.petsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var loaded: [CustomPetSpec] = []
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: url),
                   let spec = try? JSONDecoder().decode(CustomPetSpec.self, from: data) {
                    loaded.append(spec)
                }
            }
        }
        pets = loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let saved = UserDefaults.standard.string(forKey: Self.activeIdKey)
        if let saved, pets.contains(where: { $0.id == saved }) {
            activePetId = saved
        } else {
            activePetId = nil
        }
        Self.currentOverride = activePet
    }

    func select(id: String?) {
        activePetId = id
        if let id {
            UserDefaults.standard.set(id, forKey: Self.activeIdKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.activeIdKey)
        }
        Self.currentOverride = activePet
        NotificationCenter.default.post(name: .customPetDidChange, object: nil)
    }

    func save(_ rawSpec: CustomPetSpec, activate: Bool = true) {
        var spec = rawSpec
        spec.id = Self.sanitizeId(spec.id.isEmpty ? spec.name : spec.id)
        spec.name = spec.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.name.isEmpty { spec.name = LT("Мой питомец") }
        spec.body.metalness = max(0, min(1, spec.body.metalness))
        spec.body.roughness = max(0.05, min(1, spec.body.roughness))
        spec.body.opacity = max(0.35, min(1, spec.body.opacity))
        spec.ears.scale = max(0.6, min(1.6, spec.ears.scale))

        let dir = Self.petsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("\(spec.id).json")
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(spec) {
            try? data.write(to: fileURL, options: .atomic)
        }

        if let idx = pets.firstIndex(where: { $0.id == spec.id }) {
            pets[idx] = spec
        } else {
            pets.append(spec)
            pets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if activate {
            select(id: spec.id)
        }
    }

    func delete(id: String) {
        let fileURL = Self.petsDirectory.appendingPathComponent("\(id).json")
        try? FileManager.default.removeItem(at: fileURL)
        pets.removeAll { $0.id == id }
        if activePetId == id {
            select(id: nil)
        }
    }

    func importFromJSONString(_ raw: String, activate: Bool = true) -> Result<CustomPetSpec, Error> {
        let cleaned = Self.extractJSONObject(from: raw)
        guard let data = cleaned.data(using: .utf8) else {
            return .failure(NSError(domain: "CustomPetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: LT("Пустой или некорректный текст")]))
        }
        do {
            let decoded = try JSONDecoder().decode(CustomPetSpec.self, from: data)
            save(decoded, activate: activate)
            return .success(decoded)
        } catch {
            return .failure(error)
        }
    }

    private static func extractJSONObject(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end {
            return String(trimmed[start...end])
        }
        return trimmed
    }

    private static func sanitizeId(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = lowered.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return collapsed.isEmpty ? "pet-\(Int(Date().timeIntervalSince1970))" : String(collapsed.prefix(36))
    }

    static var aiPromptTemplate: String {
        L("""
        Сгенерируй скин питомца для Dots Companion строго в формате JSON (без лишнего текста, только JSON-объект) по этой схеме:
        {
          "id": "latin-slug-id",
          "name": "Красивое название на русском",
          "accessory": "none | halo | crown | bow | glasses | sprout",
          "body": {
            "shape": "classic | round | tall | chibi",
            "color": "#RRGGBB",
            "trimColor": "#RRGGBB",
            "metalness": 0.0..1.0,
            "roughness": 0.1..0.9,
            "opacity": 0.45..1.0
          },
          "ears": {
            "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
            "scale": 0.7..1.5
          },
          "visor": {
            "eyeColor": "#RRGGBB",
            "eyeGlow": "#RRGGBB",
            "eyeStyle": "led | cat | dots | star",
            "blush": true | false
          }
        }
        Опиши образ питомца ниже:
        """, """
        Generate a pet skin for Dots Companion strictly as a JSON object (no extra text, JSON only) matching this schema:
        {
          "id": "latin-slug-id",
          "name": "Creative Pet Name",
          "accessory": "none | halo | crown | bow | glasses | sprout",
          "body": {
            "shape": "classic | round | tall | chibi",
            "color": "#RRGGBB",
            "trimColor": "#RRGGBB",
            "metalness": 0.0..1.0,
            "roughness": 0.1..0.9,
            "opacity": 0.45..1.0
          },
          "ears": {
            "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
            "scale": 0.7..1.5
          },
          "visor": {
            "eyeColor": "#RRGGBB",
            "eyeGlow": "#RRGGBB",
            "eyeStyle": "led | cat | dots | star",
            "blush": true | false
          }
        }
        Describe your pet concept below:
        """)
    }
}

extension Notification.Name {
    static let customPetDidChange = Notification.Name("DotsCompanionCustomPetDidChange")
}

// MARK: - Upgraded 2-Column 3D Pet Studio

private enum StudioTab: String, CaseIterable, Identifiable {
    case form
    case material
    case eyes

    var id: String { rawValue }
    var title: String {
        switch self {
        case .form: return LT("Силуэт")
        case .material: return LT("Материал")
        case .eyes: return LT("Глаза")
        }
    }
}

struct PetStudioSheetView: View {
    @ObservedObject var store = CustomPetStore.shared
    @ObservedObject private var loc = AppLocalization.shared
    let onClose: () -> Void

    @State private var draft: CustomPetSpec
    @State private var isEditingExisting: Bool
    @State private var originalName: String
    @State private var bodyColor: Color
    @State private var trimColor: Color
    @State private var eyeColor: Color
    @State private var glowColor: Color
    @State private var studioTab: StudioTab = .form
    @State private var yawAngle: Double = 16
    @State private var pitchAngle: Double = -5
    @State private var dragStartYaw: Double = 16
    @State private var dragStartPitch: Double = -5
    @State private var moodIdx: Int = 0
    @State private var copiedJSON = false

    private static var finishPresets: [(title: String, metal: Double, rough: Double, opacity: Double)] {
        [
            (LT("Керамика"), 0.06, 0.44, 1.0),
            (LT("Металл"), 0.78, 0.24, 1.0),
            (LT("Глянец"), 0.18, 0.14, 1.0),
            (LT("Стекло"), 0.14, 0.16, 0.56)
        ]
    }

    private static var colorSwatches: [(name: String, body: String, trim: String, eye: String, glow: String)] {
        [
            (LT("Кибер"), "#191726", "#ff4fd8", "#ff85eb", "#ff2ec4"),
            (LT("Сакура"), "#f2dfe8", "#ff8ab8", "#ff9ed0", "#ff5ca8"),
            (LT("Лёд"), "#121b2b", "#6be5ff", "#9ef6ff", "#38d9ff"),
            (LT("Мята"), "#11191d", "#42f5c5", "#75ffe0", "#1be8b8"),
            (LT("Золото"), "#221b16", "#f7c459", "#ffe08a", "#ffaa22"),
            (LT("Индиго"), "#181529", "#9d7aff", "#c8b3ff", "#7b4dff")
        ]
    }

    init(initial: CustomPetSpec? = nil, onClose: @escaping () -> Void) {
        let base = initial ?? CustomPetSpec.presets[0]
        let existing = CustomPetStore.shared.pets.contains(where: { $0.id == base.id })
        self._draft = State(initialValue: base)
        self._isEditingExisting = State(initialValue: existing)
        self._originalName = State(initialValue: base.name)
        self._bodyColor = State(initialValue: Color(hexString: base.body.color))
        self._trimColor = State(initialValue: Color(hexString: base.body.trimColor))
        self._eyeColor = State(initialValue: Color(hexString: base.visor.eyeColor))
        self._glowColor = State(initialValue: Color(hexString: base.visor.eyeGlow))
        self.onClose = onClose
    }

    private var previewMood: VisorMood {
        switch moodIdx {
        case 1: return .happy(0.9)
        case 2: return .wink(1.0)
        case 3: return .heart(1.0)
        case 4: return .neutral(blink: 0.95, lookX: 0, lookY: 0.2, sly: 0.1)
        default: return .neutral(blink: 0, lookX: 0.12, lookY: -0.04, sly: 0.3)
        }
    }

    private func syncColorsIntoDraft() {
        draft.body.color = NSColor(bodyColor).hexString
        draft.body.trimColor = NSColor(trimColor).hexString
        draft.visor.eyeColor = NSColor(eyeColor).hexString
        draft.visor.eyeGlow = NSColor(glowColor).hexString
    }

    private func applySpec(_ p: CustomPetSpec, asNewTemplate: Bool = true) {
        var next = p
        if asNewTemplate && !isEditingExisting {
            next.id = "\(p.id)-\(Int.random(in: 100...999))"
        } else if asNewTemplate {
            // Keep editing current pet's id unless user picks a fresh template when not editing
            next.id = draft.id
        }
        draft = next
        bodyColor = Color(hexString: p.body.color)
        trimColor = Color(hexString: p.body.trimColor)
        eyeColor = Color(hexString: p.visor.eyeColor)
        glowColor = Color(hexString: p.visor.eyeGlow)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(eyeColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(LT("Студия питомца"))
                            .font(.system(size: 15, weight: .bold))
                        Text(LT("Потяни 3D-модель, чтобы покрутить со всех сторон"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                PillButton(title: LT("Случайный"), symbol: "dice.fill", compact: true) {
                    applySpec(CustomPetSpec.random())
                }
                Button(LT("Закрыть")) {
                    onClose()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)

            Divider().opacity(0.35)

            // Main 2-column studio
            HStack(spacing: 0) {
                // LEFT: Interactive 360° Turntable Stage
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                RadialGradient(
                                    colors: [glowColor.opacity(0.24), Color(red: 0.07, green: 0.075, blue: 0.11)],
                                    center: .center,
                                    startRadius: 16,
                                    endRadius: 160
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(glowColor.opacity(0.28), lineWidth: 1)
                            )

                        VStack(spacing: 4) {
                            ZStack {
                                Ellipse()
                                    .fill(
                                        RadialGradient(
                                            colors: [glowColor.opacity(0.32), Color.clear],
                                            center: .center,
                                            startRadius: 4,
                                            endRadius: 68
                                        )
                                    )
                                    .frame(width: 126, height: 22)
                                    .offset(y: 78)

                                BotBodyFace(
                                    size: 192,
                                    mood: previewMood,
                                    skin: .obsidian,
                                    eyeColor: .ice,
                                    yaw: yawAngle,
                                    pitch: pitchAngle,
                                    customPet: draft
                                )
                                .frame(width: 196, height: 196)
                            }

                            HStack(spacing: 5) {
                                ForEach([(0.0, LT("Спереди")), (22.0, "¾"), (88.0, LT("Сбоку")), (180.0, LT("Сзади"))], id: \.0) { deg, lbl in
                                    Button {
                                        yawAngle = deg
                                        pitchAngle = deg == 22.0 ? -5 : 0
                                        dragStartYaw = yawAngle
                                        dragStartPitch = pitchAngle
                                    } label: {
                                        Text(lbl)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(abs(yawAngle.truncatingRemainder(dividingBy: 360) - deg) < 12 ? .white : .white.opacity(0.55))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(
                                                Capsule().fill(
                                                    abs(yawAngle.truncatingRemainder(dividingBy: 360) - deg) < 12
                                                        ? eyeColor.opacity(0.32)
                                                        : Color.white.opacity(0.08)
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }
                            }
                        }
                    }
                    .frame(height: 244)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture()
                            .onChanged { val in
                                yawAngle = dragStartYaw + Double(val.translation.width) * 0.9
                                pitchAngle = max(-25, min(25, dragStartPitch + Double(val.translation.height) * 0.25))
                            }
                            .onEnded { _ in
                                dragStartYaw = yawAngle
                                dragStartPitch = pitchAngle
                            }
                    )
                    .onTapGesture(count: 2) {
                        yawAngle = 16; pitchAngle = -5
                        dragStartYaw = 16; dragStartPitch = -5
                    }

                    // Emotion preview bar
                    HStack(spacing: 4) {
                        ForEach([(0, LT("Обычный")), (1, LT("Радость")), (2, LT("Подмиг")), (3, LT("Сердца")), (4, LT("Сон"))], id: \.0) { idx, label in
                            let active = moodIdx == idx
                            Button {
                                moodIdx = idx
                            } label: {
                                Text(label)
                                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .padding(.vertical, 5.5)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(active ? eyeColor.opacity(0.24) : Color.white.opacity(0.06))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(active ? eyeColor.opacity(0.75) : Color.white.opacity(0.09), lineWidth: 1)
                                    )
                                    .foregroundStyle(active ? eyeColor : .white.opacity(0.78))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }

                    TextField(LT("Название питомца"), text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .medium))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(LT("Готовые образы"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                            ForEach(CustomPetSpec.presets) { preset in
                                Button {
                                    applySpec(preset)
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(Color(hexString: preset.body.color))
                                            .overlay(Circle().strokeBorder(Color(hexString: preset.body.trimColor), lineWidth: 1.8))
                                            .frame(width: 15, height: 15)
                                        Text(preset.name)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.055)))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: 310)

                Divider().opacity(0.3)

                // RIGHT: Tabbed Studio Controls
                VStack(spacing: 0) {
                    HStack {
                        CompactSegmentedPicker(
                            options: StudioTab.allCases,
                            titleFor: { $0.title },
                            selection: $studioTab
                        )
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 8)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if studioTab == .form {
                                SectionCard(title: LT("Форма корпуса")) {
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                                        ForEach(CustomBodyShape.allCases) { sh in
                                            PillButton(title: sh.title, active: draft.body.shape == sh, tint: eyeColor, compact: true, fullWidth: true) {
                                                draft.body.shape = sh
                                                syncColorsIntoDraft()
                                            }
                                        }
                                    }
                                }

                                SectionCard(title: LT("Ушки и детали головы")) {
                                    VStack(alignment: .leading, spacing: 10) {
                                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                                            ForEach(CustomEarStyle.allCases) { st in
                                                PillButton(title: st.title, active: draft.ears.style == st, tint: eyeColor, compact: true, fullWidth: true) {
                                                    draft.ears.style = st
                                                    syncColorsIntoDraft()
                                                }
                                            }
                                        }
                                        if draft.ears.style != .none {
                                            HStack {
                                                Text(LT("Размер")).font(.system(size: 12)).foregroundStyle(.secondary)
                                                Slider(value: $draft.ears.scale, in: 0.7...1.5)
                                                Text(String(format: "%.2f×", draft.ears.scale))
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .frame(width: 38, alignment: .trailing)
                                            }
                                        }
                                    }
                                }

                                SectionCard(title: LT("Аксессуар на макушке")) {
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                                        ForEach(CustomAccessoryStyle.allCases) { acc in
                                            PillButton(title: acc.title, active: draft.accessory == acc, tint: eyeColor, compact: true, fullWidth: true) {
                                                draft.accessory = acc
                                                syncColorsIntoDraft()
                                            }
                                        }
                                    }
                                }
                            } else if studioTab == .material {
                                SectionCard(title: LT("Готовые палитры")) {
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                                        ForEach(Self.colorSwatches, id: \.name) { sw in
                                            Button {
                                                bodyColor = Color(hexString: sw.body)
                                                trimColor = Color(hexString: sw.trim)
                                                eyeColor = Color(hexString: sw.eye)
                                                glowColor = Color(hexString: sw.glow)
                                                syncColorsIntoDraft()
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Circle()
                                                        .fill(Color(hexString: sw.body))
                                                        .overlay(Circle().strokeBorder(Color(hexString: sw.trim), lineWidth: 2))
                                                        .frame(width: 16, height: 16)
                                                    Text(sw.name).font(.system(size: 11.5, weight: .medium))
                                                }
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 7)
                                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.055)))
                                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                            }
                                            .buttonStyle(.plain)
                                            .focusEffectDisabled()
                                        }
                                    }
                                }

                                SectionCard(title: LT("Точные цвета")) {
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                        ColorPicker(LT("Корпус"), selection: $bodyColor, supportsOpacity: false)
                                        ColorPicker(LT("Акцент / ободок"), selection: $trimColor, supportsOpacity: false)
                                        ColorPicker(LT("Глаза"), selection: $eyeColor, supportsOpacity: false)
                                        ColorPicker(LT("Свечение"), selection: $glowColor, supportsOpacity: false)
                                    }
                                    .font(.system(size: 12))
                                }

                                SectionCard(title: LT("Фактура PBR")) {
                                    VStack(alignment: .leading, spacing: 10) {
                                        HStack(spacing: 6) {
                                            ForEach(Self.finishPresets, id: \.title) { fin in
                                                PillButton(title: fin.title, compact: true, fullWidth: true) {
                                                    draft.body.metalness = fin.metal
                                                    draft.body.roughness = fin.rough
                                                    draft.body.opacity = fin.opacity
                                                    syncColorsIntoDraft()
                                                }
                                            }
                                        }
                                        HStack {
                                            Text(LT("Металл")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                                            Slider(value: $draft.body.metalness, in: 0...1)
                                            Text("\(Int(draft.body.metalness * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                                        }
                                        HStack {
                                            Text(LT("Матовость")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                                            Slider(value: $draft.body.roughness, in: 0.1...0.95)
                                            Text("\(Int(draft.body.roughness * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                                        }
                                        HStack {
                                            Text(LT("Плотность")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                                            Slider(value: $draft.body.opacity, in: 0.45...1.0)
                                            Text("\(Int(draft.body.opacity * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                                        }
                                    }
                                }
                            } else {
                                SectionCard(title: LT("Стиль глаз на визоре")) {
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                        ForEach(CustomEyeStyle.allCases) { st in
                                            PillButton(title: st.title, active: draft.visor.eyeStyle == st, tint: eyeColor, compact: false, fullWidth: true) {
                                                draft.visor.eyeStyle = st
                                                syncColorsIntoDraft()
                                            }
                                        }
                                    }
                                }

                                SectionCard(title: LT("Детали лица")) {
                                    SwitchRow(
                                        title: LT("Румянец на визоре"),
                                        subtitle: LT("Мягкие розовые щёчки под глазами"),
                                        isOn: $draft.visor.blush
                                    )
                                }
                            }
                        }
                        .padding(16)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            Divider().opacity(0.35)

            // Footer
            HStack(spacing: 10) {
                PillButton(title: copiedJSON ? LT("JSON скопирован!") : LT("Скопировать JSON"), symbol: "doc.on.doc", compact: true) {
                    syncColorsIntoDraft()
                    let enc = JSONEncoder()
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    if let data = try? enc.encode(draft), let txt = String(data: data, encoding: .utf8) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(txt, forType: .string)
                        copiedJSON = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedJSON = false }
                    }
                }
                Spacer()
                Button(LT("Сохранить и применить")) {
                    syncColorsIntoDraft()
                    var toSave = draft
                    // If user started from a preset template and changed its name (or another pet already has this preset id), don't clobber an existing pet
                    if !isEditingExisting && store.pets.contains(where: { $0.id == toSave.id }) {
                        toSave.id = "\(toSave.id)-\(Int.random(in: 100...999))"
                    } else if isEditingExisting && toSave.name != originalName && CustomPetSpec.presets.contains(where: { $0.id == toSave.id }) {
                        // Keep editing in-place when user explicitly clicked edit on their own saved pet
                    }
                    store.save(toSave, activate: true)
                    onClose()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 760, height: 640)
        .background(Color(red: 0.082, green: 0.088, blue: 0.118))
        .preferredColorScheme(.dark)
        .onChange(of: bodyColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: trimColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: eyeColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: glowColor) { _, _ in syncColorsIntoDraft() }
    }
}
