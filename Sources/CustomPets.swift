import AppKit
import SwiftUI

enum CustomBodyShape: String, Codable, CaseIterable, Identifiable {
    case classic
    case round
    case tall
    case chibi
    case pearl

    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return LT("Обычный")
        case .round: return LT("Шар")
        case .tall: return LT("Вытянутый")
        case .chibi: return LT("Чиби")
        case .pearl: return LT("Перламутр")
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
    case tiara
    case bow
    case glasses
    case sprout
    case wings

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return LT("Нет")
        case .halo: return LT("Нимб")
        case .crown: return LT("Корона")
        case .tiara: return LT("Тиара")
        case .bow: return LT("Бантик")
        case .glasses: return LT("Очки")
        case .sprout: return LT("Росток")
        case .wings: return LT("Крылья")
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

enum CustomForeheadStyle: String, Codable, CaseIterable, Identifiable {
    case none
    case crescent
    case star
    case gem
    case heart

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return LT("Нет")
        case .crescent: return LT("Полумесяц")
        case .star: return LT("Звезда")
        case .gem: return LT("Кристалл")
        case .heart: return LT("Сердце")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "none"
        self = CustomForeheadStyle(rawValue: raw) ?? .none
    }
}

struct CustomPetForehead: Codable, Equatable {
    var style: CustomForeheadStyle = .none
    var color: String = "#f0f3fa"
    var glow: Bool = false

    init(style: CustomForeheadStyle = .none, color: String = "#f0f3fa", glow: Bool = false) {
        self.style = style
        self.color = color
        self.glow = glow
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(CustomForeheadStyle.self, forKey: .style)) ?? .none
        color = (try? c.decode(String.self, forKey: .color)) ?? "#f0f3fa"
        glow = (try? c.decode(Bool.self, forKey: .glow)) ?? false
    }
}

enum CustomOutfitStyle: String, Codable, CaseIterable, Identifiable {
    case none
    case chiffon_scarf
    case bow_tie
    case collar
    case brooch

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return LT("Нет")
        case .chiffon_scarf: return LT("Шифоновый шарф")
        case .bow_tie: return LT("Бабочка")
        case .collar: return LT("Воротничок")
        case .brooch: return LT("Брошь")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "none"
        self = CustomOutfitStyle(rawValue: raw) ?? .none
    }
}

enum CustomPinStyle: String, Codable, CaseIterable, Identifiable {
    case none
    case star
    case heart
    case moon

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return LT("Нет")
        case .star: return LT("Звезда")
        case .heart: return LT("Сердце")
        case .moon: return LT("Луна")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "none"
        self = CustomPinStyle(rawValue: raw) ?? .none
    }
}

struct CustomPetOutfit: Codable, Equatable {
    var style: CustomOutfitStyle = .none
    var color: String = "#c299e6"
    var accentColor: String = "#f0f3fa"
    var opacity: Double = 0.85
    var pin: CustomPinStyle = .none

    init(
        style: CustomOutfitStyle = .none,
        color: String = "#c299e6",
        accentColor: String = "#f0f3fa",
        opacity: Double = 0.85,
        pin: CustomPinStyle = .none
    ) {
        self.style = style
        self.color = color
        self.accentColor = accentColor
        self.opacity = opacity
        self.pin = pin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(CustomOutfitStyle.self, forKey: .style)) ?? .none
        color = (try? c.decode(String.self, forKey: .color)) ?? "#c299e6"
        accentColor = (try? c.decode(String.self, forKey: .accentColor)) ?? "#f0f3fa"
        opacity = (try? c.decode(Double.self, forKey: .opacity)) ?? 0.85
        pin = (try? c.decode(CustomPinStyle.self, forKey: .pin)) ?? .none
    }
}

enum CustomArmStyle: String, Codable, CaseIterable, Identifiable {
    case classic
    case glow_pods
    case paws

    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return LT("Классика")
        case .glow_pods: return LT("Светящиеся поды")
        case .paws: return LT("Лапки")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "classic"
        self = CustomArmStyle(rawValue: raw) ?? .classic
    }
}

struct CustomPetArms: Codable, Equatable {
    var style: CustomArmStyle = .classic

    init(style: CustomArmStyle = .classic) {
        self.style = style
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(CustomArmStyle.self, forKey: .style)) ?? .classic
    }
}

enum CustomPartShape: String, Codable, CaseIterable, Identifiable {
    case sphere
    case capsule
    case cylinder
    case cone
    case torus
    case box
    case star
    case heart
    case crescent

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sphere: return LT("Сфера")
        case .capsule: return LT("Капсула")
        case .cylinder: return LT("Цилиндр")
        case .cone: return LT("Конус")
        case .torus: return LT("Кольцо")
        case .box: return LT("Куб")
        case .star: return LT("Звезда")
        case .heart: return LT("Сердце")
        case .crescent: return LT("Полумесяц")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "sphere"
        self = CustomPartShape(rawValue: raw) ?? .sphere
    }
}

enum CustomPartAttach: String, Codable, CaseIterable, Identifiable {
    case head
    case body
    case back
    case leftArm
    case rightArm
    case orbit

    var id: String { rawValue }
    var title: String {
        switch self {
        case .head: return LT("Голова")
        case .body: return LT("Корпус")
        case .back: return LT("Спина")
        case .leftArm: return LT("Левая рука")
        case .rightArm: return LT("Правая рука")
        case .orbit: return LT("Орбита")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "body"
        self = CustomPartAttach(rawValue: raw) ?? .body
    }
}

enum CustomPartAnim: String, Codable, CaseIterable, Identifiable {
    case none
    case float
    case sway
    case spin
    case pulse

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return LT("Нет")
        case .float: return LT("Парение")
        case .sway: return LT("Покачивание")
        case .spin: return LT("Вращение")
        case .pulse: return LT("Пульс")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "none"
        self = CustomPartAnim(rawValue: raw) ?? .none
    }
}

struct CustomPetPart: Codable, Equatable {
    var shape: CustomPartShape = .sphere
    var attach: CustomPartAttach = .body
    var pos: [Double] = [0, 0, 0]
    var rot: [Double] = [0, 0, 0]
    var scale: [Double] = [0.2, 0.2, 0.2]
    var color: String = "#ffffff"
    var metalness: Double = 0.2
    var roughness: Double = 0.35
    var opacity: Double = 1.0
    var emissive: Bool = false
    var anim: CustomPartAnim = .none
    var mirror: Bool = false

    static func normalizeAngle(_ r: Double) -> Double {
        abs(r) > 6.3 ? r * .pi / 180.0 : r
    }

    init(
        shape: CustomPartShape = .sphere,
        attach: CustomPartAttach = .body,
        pos: [Double] = [0, 0, 0],
        rot: [Double] = [0, 0, 0],
        scale: [Double] = [0.2, 0.2, 0.2],
        color: String = "#ffffff",
        metalness: Double = 0.2,
        roughness: Double = 0.35,
        opacity: Double = 1.0,
        emissive: Bool = false,
        anim: CustomPartAnim = .none,
        mirror: Bool = false
    ) {
        self.shape = shape
        self.attach = attach
        self.pos = pos
        self.rot = rot
        self.scale = scale
        self.color = color
        self.metalness = metalness
        self.roughness = roughness
        self.opacity = opacity
        self.emissive = emissive
        self.anim = anim
        self.mirror = mirror
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = (try? c.decode(CustomPartShape.self, forKey: .shape)) ?? .sphere
        attach = (try? c.decode(CustomPartAttach.self, forKey: .attach)) ?? .body
        pos = (try? c.decode([Double].self, forKey: .pos)) ?? [0, 0, 0]
        let rawRot = (try? c.decode([Double].self, forKey: .rot)) ?? [0, 0, 0]
        rot = rawRot.map(Self.normalizeAngle)
        scale = (try? c.decode([Double].self, forKey: .scale)) ?? [0.2, 0.2, 0.2]
        color = (try? c.decode(String.self, forKey: .color)) ?? "#ffffff"
        metalness = (try? c.decode(Double.self, forKey: .metalness)) ?? 0.2
        roughness = (try? c.decode(Double.self, forKey: .roughness)) ?? 0.35
        opacity = (try? c.decode(Double.self, forKey: .opacity)) ?? 1.0
        emissive = (try? c.decode(Bool.self, forKey: .emissive)) ?? false
        anim = (try? c.decode(CustomPartAnim.self, forKey: .anim)) ?? .none
        mirror = (try? c.decode(Bool.self, forKey: .mirror)) ?? false
    }
}

struct CustomPetBody: Codable, Equatable {
    var shape: CustomBodyShape = .classic
    var color: String = "#1a1826"
    var trimColor: String = "#ff4fd8"
    var metalness: Double = 0.25
    var roughness: Double = 0.35
    var opacity: Double = 1.0
    var iridescence: Double = 0.0
    var clearcoat: Double = 0.0
    var sheen: Double = 0.0
    var sheenColor: String? = nil

    init(
        shape: CustomBodyShape = .classic,
        color: String = "#1a1826",
        trimColor: String = "#ff4fd8",
        metalness: Double = 0.25,
        roughness: Double = 0.35,
        opacity: Double = 1.0,
        iridescence: Double = 0.0,
        clearcoat: Double = 0.0,
        sheen: Double = 0.0,
        sheenColor: String? = nil
    ) {
        self.shape = shape
        self.color = color
        self.trimColor = trimColor
        self.metalness = metalness
        self.roughness = roughness
        self.opacity = opacity
        self.iridescence = iridescence
        self.clearcoat = clearcoat
        self.sheen = sheen
        self.sheenColor = sheenColor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = (try? c.decode(CustomBodyShape.self, forKey: .shape)) ?? .classic
        color = (try? c.decode(String.self, forKey: .color)) ?? "#1a1826"
        trimColor = (try? c.decode(String.self, forKey: .trimColor)) ?? "#ff4fd8"
        metalness = (try? c.decode(Double.self, forKey: .metalness)) ?? 0.25
        roughness = (try? c.decode(Double.self, forKey: .roughness)) ?? 0.35
        opacity = (try? c.decode(Double.self, forKey: .opacity)) ?? 1.0
        iridescence = (try? c.decode(Double.self, forKey: .iridescence)) ?? 0.0
        clearcoat = (try? c.decode(Double.self, forKey: .clearcoat)) ?? 0.0
        sheen = (try? c.decode(Double.self, forKey: .sheen)) ?? 0.0
        sheenColor = try? c.decodeIfPresent(String.self, forKey: .sheenColor)
    }
}

struct CustomPetEars: Codable, Equatable {
    var style: CustomEarStyle = .cat
    var scale: Double = 1.05
    var innerColor: String? = nil

    init(style: CustomEarStyle = .cat, scale: Double = 1.05, innerColor: String? = nil) {
        self.style = style
        self.scale = scale
        self.innerColor = innerColor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(CustomEarStyle.self, forKey: .style)) ?? .cat
        scale = (try? c.decode(Double.self, forKey: .scale)) ?? 1.05
        innerColor = try? c.decodeIfPresent(String.self, forKey: .innerColor)
    }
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
    var accessories: [CustomAccessoryStyle]? = nil
    var forehead: CustomPetForehead? = nil
    var outfit: CustomPetOutfit? = nil
    var arms: CustomPetArms? = nil
    var parts: [CustomPetPart]? = nil

    init(
        id: String,
        name: String,
        body: CustomPetBody = CustomPetBody(),
        ears: CustomPetEars = CustomPetEars(),
        visor: CustomPetVisor = CustomPetVisor(),
        accessory: CustomAccessoryStyle = .none,
        accessories: [CustomAccessoryStyle]? = nil,
        forehead: CustomPetForehead? = nil,
        outfit: CustomPetOutfit? = nil,
        arms: CustomPetArms? = nil,
        parts: [CustomPetPart]? = nil
    ) {
        self.id = id
        self.name = name
        self.body = body
        self.ears = ears
        self.visor = visor
        self.accessory = accessory
        self.accessories = accessories
        self.forehead = forehead
        self.outfit = outfit
        self.arms = arms
        self.parts = parts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "pet-\(Int(Date().timeIntervalSince1970))"
        name = (try? c.decode(String.self, forKey: .name)) ?? LT("Мой питомец")
        body = (try? c.decode(CustomPetBody.self, forKey: .body)) ?? CustomPetBody()
        ears = (try? c.decode(CustomPetEars.self, forKey: .ears)) ?? CustomPetEars()
        visor = (try? c.decode(CustomPetVisor.self, forKey: .visor)) ?? CustomPetVisor()
        accessory = (try? c.decode(CustomAccessoryStyle.self, forKey: .accessory)) ?? .none
        if let rawAccs = try? c.decodeIfPresent([String].self, forKey: .accessories) {
            accessories = rawAccs.compactMap { CustomAccessoryStyle(rawValue: $0) }
        } else {
            accessories = nil
        }
        forehead = try? c.decodeIfPresent(CustomPetForehead.self, forKey: .forehead)
        outfit = try? c.decodeIfPresent(CustomPetOutfit.self, forKey: .outfit)
        arms = try? c.decodeIfPresent(CustomPetArms.self, forKey: .arms)
        parts = try? c.decodeIfPresent([CustomPetPart].self, forKey: .parts)
    }

    var effectiveAccessories: [CustomAccessoryStyle] {
        var result: [CustomAccessoryStyle] = []
        if accessory != .none {
            result.append(accessory)
        }
        if let extras = accessories {
            for item in extras where item != .none && !result.contains(item) {
                result.append(item)
            }
        }
        return result
    }

    var signature: String {
        let accSig = effectiveAccessories.map(\.rawValue).joined(separator: ",")
        let fhSig = forehead.map { "\($0.style.rawValue):\($0.color):\($0.glow)" } ?? ""
        let outSig = outfit.map { "\($0.style.rawValue):\($0.color):\($0.accentColor):\(Int($0.opacity * 100)):\($0.pin.rawValue)" } ?? ""
        let armSig = arms?.style.rawValue ?? CustomArmStyle.classic.rawValue
        let partsSig = (parts ?? []).map { p in
            "\(p.shape.rawValue):\(p.attach.rawValue):\(p.pos.map { Int($0 * 100) }):\(p.rot.map { Int($0 * 100) }):\(p.scale.map { Int($0 * 100) }):\(p.color):\(Int(p.metalness * 100)):\(Int(p.roughness * 100)):\(Int(p.opacity * 100)):\(p.emissive):\(p.anim.rawValue):\(p.mirror)"
        }.joined(separator: ";")
        return "\(id)|\(body.shape.rawValue)|\(body.color)|\(body.trimColor)|\(Int(body.metalness*100))|\(Int(body.roughness*100))|\(Int(body.opacity*100))|\(Int(body.iridescence*100))|\(Int(body.clearcoat*100))|\(Int(body.sheen*100))|\(body.sheenColor ?? "")|\(ears.style.rawValue)|\(Int(ears.scale*100))|\(ears.innerColor ?? "")|\(visor.eyeColor)|\(visor.eyeGlow)|\(visor.eyeStyle.rawValue)|\(visor.blush)|\(accSig)|\(fhSig)|\(outSig)|\(armSig)|\(partsSig)"
    }

    static var presets: [CustomPetSpec] {
        [
        CustomPetSpec(
            id: "moon-princess",
            name: LT("Лунная принцесса"),
            body: CustomPetBody(
                shape: .pearl,
                color: "#f7f4fc",
                trimColor: "#f0f3fa",
                metalness: 0.04,
                roughness: 0.26,
                opacity: 1.0,
                iridescence: 0.88,
                clearcoat: 0.75,
                sheen: 0.45,
                sheenColor: "#e6d4ff"
            ),
            ears: CustomPetEars(style: .cat, scale: 1.08, innerColor: "#b192cc"),
            visor: CustomPetVisor(eyeColor: "#e6c2ff", eyeGlow: "#b870ff", eyeStyle: .led, blush: true),
            accessory: .none,
            forehead: CustomPetForehead(style: .crescent, color: "#f0f3fa", glow: false),
            outfit: CustomPetOutfit(style: .chiffon_scarf, color: "#c299e6", accentColor: "#f0f3fa", opacity: 0.82, pin: .star),
            arms: CustomPetArms(style: .glow_pods)
        ),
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
            ("#f7f4fc", "#c299e6", "#e6c2ff", "#b870ff")
        ]
        let pal = palettes.randomElement()!
        let names = AppLocalization.isEnglishNow
            ? ["Neo Cat", "Star Bot", "Moon Fox", "Pixel", "Misty", "Sparky", "Cyber Chibi", "Aurora"]
            : ["Нео-кот", "Звёздный бот", "Лунный лис", "Пиксель", "Мисти", "Спарки", "Кибер-чиби", "Аврора"]
        let shape = CustomBodyShape.allCases.randomElement()!
        let isPearl = shape == .pearl
        return CustomPetSpec(
            id: "custom-\(Int.random(in: 1000...9999))",
            name: names.randomElement()!,
            body: CustomPetBody(
                shape: shape,
                color: pal.0,
                trimColor: pal.1,
                metalness: isPearl ? Double.random(in: 0.04...0.14) : Double.random(in: 0.1...0.75),
                roughness: Double.random(in: 0.16...0.55),
                opacity: Int.random(in: 0..<4) == 0 ? Double.random(in: 0.55...0.82) : 1.0,
                iridescence: isPearl ? Double.random(in: 0.65...0.95) : (Int.random(in: 0..<4) == 0 ? Double.random(in: 0.3...0.7) : 0.0),
                clearcoat: isPearl ? Double.random(in: 0.6...0.9) : 0.0,
                sheen: isPearl ? Double.random(in: 0.3...0.55) : 0.0,
                sheenColor: isPearl ? pal.2 : nil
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
            accessory: CustomAccessoryStyle.allCases.randomElement()!,
            forehead: Int.random(in: 0..<3) == 0 ? CustomPetForehead(style: CustomForeheadStyle.allCases.filter { $0 != .none }.randomElement()!, color: pal.1, glow: Bool.random()) : nil,
            outfit: Int.random(in: 0..<3) == 0 ? CustomPetOutfit(style: CustomOutfitStyle.allCases.filter { $0 != .none }.randomElement()!, color: pal.1, accentColor: pal.2, opacity: 0.85, pin: CustomPinStyle.allCases.randomElement()!) : nil,
            arms: CustomPetArms(style: CustomArmStyle.allCases.randomElement()!)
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

    private static func sanitize(_ rawSpec: CustomPetSpec) -> CustomPetSpec {
        var spec = rawSpec
        spec.id = sanitizeId(spec.id.isEmpty ? spec.name : spec.id)
        spec.name = spec.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.name.isEmpty { spec.name = LT("Мой питомец") }
        spec.body.metalness = max(0, min(1, spec.body.metalness))
        spec.body.roughness = max(0.05, min(1, spec.body.roughness))
        spec.body.opacity = max(0.35, min(1, spec.body.opacity))
        spec.body.iridescence = max(0, min(1, spec.body.iridescence))
        spec.body.clearcoat = max(0, min(1, spec.body.clearcoat))
        spec.body.sheen = max(0, min(1, spec.body.sheen))
        spec.ears.scale = max(0.6, min(1.6, spec.ears.scale))

        if var outfit = spec.outfit {
            outfit.opacity = max(0.1, min(1.0, outfit.opacity))
            spec.outfit = outfit
        }

        if let rawParts = spec.parts {
            let clamped: [CustomPetPart] = rawParts.prefix(24).map { p in
                var q = p
                let px = p.pos.count > 0 ? p.pos[0] : 0
                let py = p.pos.count > 1 ? p.pos[1] : 0
                let pz = p.pos.count > 2 ? p.pos[2] : 0
                q.pos = [max(-2, min(2, px)), max(-2, min(2, py)), max(-2, min(2, pz))]

                let rx = CustomPetPart.normalizeAngle(p.rot.count > 0 ? p.rot[0] : 0)
                let ry = CustomPetPart.normalizeAngle(p.rot.count > 1 ? p.rot[1] : 0)
                let rz = CustomPetPart.normalizeAngle(p.rot.count > 2 ? p.rot[2] : 0)
                q.rot = [rx, ry, rz]

                let sx = p.scale.count > 0 ? p.scale[0] : 0.2
                let sy = p.scale.count > 1 ? p.scale[1] : 0.2
                let sz = p.scale.count > 2 ? p.scale[2] : 0.2
                q.scale = [max(0.02, min(2.0, sx)), max(0.02, min(2.0, sy)), max(0.02, min(2.0, sz))]

                q.metalness = max(0, min(1, p.metalness))
                q.roughness = max(0.05, min(1, p.roughness))
                q.opacity = max(0.1, min(1.0, p.opacity))
                return q
            }
            spec.parts = clamped.isEmpty ? nil : clamped
        }
        return spec
    }

    func save(_ rawSpec: CustomPetSpec, activate: Bool = true) {
        let spec = Self.sanitize(rawSpec)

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

    func parseDraftFromJSONString(_ raw: String) -> Result<CustomPetSpec, Error> {
        let cleaned = Self.extractJSONObject(from: raw)
        guard let data = cleaned.data(using: .utf8),
              let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              !rawObj.isEmpty
        else {
            return .failure(NSError(domain: "CustomPetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: LT("Пустой или некорректный текст")]))
        }
        let knownKeys: Set<String> = ["name", "body", "ears", "visor", "accessory", "accessories", "forehead", "outfit", "arms", "parts"]
        guard !knownKeys.isDisjoint(with: rawObj.keys) else {
            return .failure(NSError(domain: "CustomPetStore", code: 2, userInfo: [NSLocalizedDescriptionKey: LT("Некорректный JSON")]))
        }
        do {
            let decoded = try JSONDecoder().decode(CustomPetSpec.self, from: data)
            return .success(Self.sanitize(decoded))
        } catch {
            return .failure(error)
        }
    }

    func importFromJSONString(_ raw: String, activate: Bool = true) -> Result<CustomPetSpec, Error> {
        switch parseDraftFromJSONString(raw) {
        case .success(let spec):
            save(spec, activate: activate)
            return .success(spec)
        case .failure(let error):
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
        Сгенерируй скин питомца для Dots Companion строго в формате JSON (без лишнего текста, только JSON-объект) по схеме v2:
        {
          "id": "latin-slug-id",
          "name": "Красивое название на русском",
          "accessory": "none | halo | crown | tiara | bow | glasses | sprout | wings",
          "accessories": ["tiara", "wings"],
          "body": {
            "shape": "classic | round | tall | chibi | pearl",
            "color": "#RRGGBB",
            "trimColor": "#RRGGBB",
            "metalness": 0.0..1.0,
            "roughness": 0.1..0.9,
            "opacity": 0.45..1.0,
            "iridescence": 0.0..1.0,
            "clearcoat": 0.0..1.0,
            "sheen": 0.0..1.0,
            "sheenColor": "#RRGGBB"
          },
          "ears": {
            "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
            "scale": 0.7..1.5,
            "innerColor": "#RRGGBB"
          },
          "visor": {
            "eyeColor": "#RRGGBB",
            "eyeGlow": "#RRGGBB",
            "eyeStyle": "led | cat | dots | star",
            "blush": true | false
          },
          "forehead": {
            "style": "none | crescent | star | gem | heart",
            "color": "#RRGGBB",
            "glow": true | false
          },
          "outfit": {
            "style": "none | chiffon_scarf | bow_tie | collar | brooch",
            "color": "#RRGGBB",
            "accentColor": "#RRGGBB",
            "opacity": 0.1..1.0,
            "pin": "none | star | heart | moon"
          },
          "arms": {
            "style": "classic | glow_pods | paws"
          },
          "parts": [
            {
              "shape": "sphere | capsule | cylinder | cone | torus | box | star | heart | crescent",
              "attach": "head | body | leftArm | rightArm | back | orbit",
              "pos": [0.0, 0.0, 0.0],
              "rot": [0.0, 0.0, 0.0],
              "scale": [0.2, 0.2, 0.2],
              "color": "#RRGGBB",
              "metalness": 0.2,
              "roughness": 0.35,
              "opacity": 1.0,
              "emissive": false,
              "anim": "none | float | sway | spin | pulse",
              "mirror": false
            }
          ]
        }

        Система координат и якоря для parts:
        - Оси: +X вправо, +Y вверх, +Z вперёд (к зрителю). rot в РАДИАНАХ (0.78 ≈ 45°, 1.57 ≈ 90°, 3.14 ≈ 180°).
        - Габариты тела: X ∈ [-0.85, +0.85], Y ∈ [-0.94, +0.96], Z ∈ [-0.70, +0.70].
        - Якоря (attach):
          • head: макушка (0, ~0.92, 0) — шапки, бантики, рожки, пучки волос (Y: -0.2..+0.4, |X|: 0.35..0.75).
          • body: центр тела (0, 0, 0) — акценты на груди и боках (|X| >= 0.85 по бокам, Y <= -0.25 на груди/животе).
          • back: центр спины (0, 0.06, -0.70) — хвосты, рюкзаки, плащи, крылья (Z <= 0, напр. [0, -0.35, -0.25] для хвоста).
          • leftArm / rightArm: шарниры рук (X ≈ ±0.84) — предметы в руках, браслеты (pos рядом с [0, -0.2, 0.15]).
          • orbit: вращающееся кольцо вокруг (0, 0, 0) — парящие звёзды/луны/сердечки на радиусе 1.05..1.35 (напр. [1.15, 0.25, 0]).
        - НЕ ПЕРЕКРЫВАЙ визор/лицо: избегай деталей в body с Z > 0.55, |X| < 0.56, Y ∈ [-0.15, +0.48].
        - Используй "mirror": true для симметричных пар (серёжки, пучки волос, парные бантики, крылья, рожки) — задавай только сторону +X (или leftArm), движок сам отзеркалит пару.
        - Примеры parts:
          {"shape":"heart","attach":"head","pos":[0.58,-0.14,0.12],"rot":[0,0,0.35],"scale":[0.22,0.22,0.22],"color":"#ff7be5","anim":"sway","mirror":true}
          {"shape":"capsule","attach":"back","pos":[0,-0.35,-0.22],"rot":[0.95,0,0],"scale":[0.22,0.55,0.22],"color":"#c299e6","anim":"sway"}
          {"shape":"star","attach":"orbit","pos":[1.15,0.25,0],"rot":[0,0,0],"scale":[0.24,0.24,0.24],"color":"#ffe08a","emissive":true,"anim":"pulse"}

        Опциональные поля (accessories, forehead, outfit, arms, parts, sheenColor, innerColor) можно опускать, если они не нужны. Максимум 24 элемента в parts.
        Опиши образ питомца ниже:
        """, """
        Generate a pet skin for Dots Companion strictly as a JSON object (no extra text, JSON only) matching schema v2:
        {
          "id": "latin-slug-id",
          "name": "Creative Pet Name",
          "accessory": "none | halo | crown | tiara | bow | glasses | sprout | wings",
          "accessories": ["tiara", "wings"],
          "body": {
            "shape": "classic | round | tall | chibi | pearl",
            "color": "#RRGGBB",
            "trimColor": "#RRGGBB",
            "metalness": 0.0..1.0,
            "roughness": 0.1..0.9,
            "opacity": 0.45..1.0,
            "iridescence": 0.0..1.0,
            "clearcoat": 0.0..1.0,
            "sheen": 0.0..1.0,
            "sheenColor": "#RRGGBB"
          },
          "ears": {
            "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
            "scale": 0.7..1.5,
            "innerColor": "#RRGGBB"
          },
          "visor": {
            "eyeColor": "#RRGGBB",
            "eyeGlow": "#RRGGBB",
            "eyeStyle": "led | cat | dots | star",
            "blush": true | false
          },
          "forehead": {
            "style": "none | crescent | star | gem | heart",
            "color": "#RRGGBB",
            "glow": true | false
          },
          "outfit": {
            "style": "none | chiffon_scarf | bow_tie | collar | brooch",
            "color": "#RRGGBB",
            "accentColor": "#RRGGBB",
            "opacity": 0.1..1.0,
            "pin": "none | star | heart | moon"
          },
          "arms": {
            "style": "classic | glow_pods | paws"
          },
          "parts": [
            {
              "shape": "sphere | capsule | cylinder | cone | torus | box | star | heart | crescent",
              "attach": "head | body | leftArm | rightArm | back | orbit",
              "pos": [0.0, 0.0, 0.0],
              "rot": [0.0, 0.0, 0.0],
              "scale": [0.2, 0.2, 0.2],
              "color": "#RRGGBB",
              "metalness": 0.2,
              "roughness": 0.35,
              "opacity": 1.0,
              "emissive": false,
              "anim": "none | float | sway | spin | pulse",
              "mirror": false
            }
          ]
        }

        Coordinate system & anchors for parts:
        - Axes: +X right, +Y up, +Z front (toward viewer). rot is in RADIANS (0.78 ≈ 45°, 1.57 ≈ 90°, 3.14 ≈ 180°).
        - Body bounds: X ∈ [-0.85, +0.85], Y ∈ [-0.94, +0.96], Z ∈ [-0.70, +0.70].
        - Anchors (attach):
          • head: top of head (0, ~0.92, 0) — hats, ribbons, horns, hair buns (Y: -0.2..+0.4, |X|: 0.35..0.75).
          • body: body center (0, 0, 0) — chest/side accents (|X| >= 0.85 for sides, Y <= -0.25 for chest/belly).
          • back: rear center (0, 0.06, -0.70) — tails, backpacks, capes, wings (Z <= 0, e.g. [0, -0.35, -0.25] for tail).
          • leftArm / rightArm: arm pivots at X ≈ ±0.84 — held items, bracelets (pos near [0, -0.2, 0.15]).
          • orbit: continuously rotating ring around (0, 0, 0) — floating stars/moons/hearts at radius 1.05..1.35 (e.g. [1.15, 0.25, 0]).
        - DO NOT OCCLUDE visor/face zone: avoid placing parts in body space with Z > 0.55, |X| < 0.56, Y ∈ [-0.15, +0.48].
        - Use "mirror": true for symmetrical pairs (earrings, hair buns, twin bows, wings, horns) — define only the +X side (or leftArm) and the engine mirrors the twin automatically.
        - Compact examples:
          {"shape":"heart","attach":"head","pos":[0.58,-0.14,0.12],"rot":[0,0,0.35],"scale":[0.22,0.22,0.22],"color":"#ff7be5","anim":"sway","mirror":true}
          {"shape":"capsule","attach":"back","pos":[0,-0.35,-0.22],"rot":[0.95,0,0],"scale":[0.22,0.55,0.22],"color":"#c299e6","anim":"sway"}
          {"shape":"star","attach":"orbit","pos":[1.15,0.25,0],"rot":[0,0,0],"scale":[0.24,0.24,0.24],"color":"#ffe08a","emissive":true,"anim":"pulse"}

        Optional fields (accessories, forehead, outfit, arms, parts, sheenColor, innerColor) may be omitted when unused. Max 24 items in parts.
        Describe your pet concept below:
        """)
    }
}

extension Notification.Name {
    static let customPetDidChange = Notification.Name("DotsCompanionCustomPetDidChange")
}
