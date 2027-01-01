import Foundation

enum CustomPetRandomizer {
    private struct Palette {
        let body: String
        let trim: String
        let eye: String
        let glow: String
        let accent: String
        let isDark: Bool
    }

    private enum Archetype: CaseIterable {
        case celestial
        case cyber
        case plush
        case magic
        case retro
        case nature
        case imp
        case glass
    }

    private static let palettes: [Palette] = [
        // Dark / Cyber / Space
        Palette(body: "#151828", trim: "#5ef2d6", eye: "#9efae6", glow: "#2de0c2", accent: "#a8ffe8", isDark: true),
        Palette(body: "#1b1429", trim: "#c77dff", eye: "#e5c2ff", glow: "#9d4edd", accent: "#ff99e5", isDark: true),
        Palette(body: "#141a24", trim: "#ffb703", eye: "#ffe082", glow: "#fb8500", accent: "#fff1c1", isDark: true),
        Palette(body: "#191c22", trim: "#ff4d94", eye: "#ff8cc6", glow: "#ff1f7a", accent: "#ffd1e6", isDark: true),
        Palette(body: "#101c1a", trim: "#6bff95", eye: "#c4ffd4", glow: "#2ee66b", accent: "#98ffba", isDark: true),
        Palette(body: "#121a2e", trim: "#4cc9f0", eye: "#a8ecff", glow: "#00b4d8", accent: "#d9f7ff", isDark: true),
        Palette(body: "#22131c", trim: "#ff5c77", eye: "#ffa6b6", glow: "#e63956", accent: "#ffd6dd", isDark: true),
        Palette(body: "#16161d", trim: "#e6c07b", eye: "#fff0c4", glow: "#d4a24c", accent: "#f8e4b5", isDark: true),
        Palette(body: "#132226", trim: "#38e8ff", eye: "#bdf7ff", glow: "#00c8e6", accent: "#ff7be5", isDark: true),
        // Light / Pastel / Pearl / Cozy
        Palette(body: "#f7eef5", trim: "#ff7597", eye: "#ff5c8a", glow: "#ff336d", accent: "#ffc2d4", isDark: false),
        Palette(body: "#ebf3ec", trim: "#4ec986", eye: "#2fb872", glow: "#1fa660", accent: "#b8f2cf", isDark: false),
        Palette(body: "#f4f0fc", trim: "#b388eb", eye: "#9b6bff", glow: "#7c4dff", accent: "#e2d4ff", isDark: false),
        Palette(body: "#fdf3ea", trim: "#ff926b", eye: "#ff7043", glow: "#ff5226", accent: "#ffd4c2", isDark: false),
        Palette(body: "#eef6fc", trim: "#56b4ff", eye: "#3399ff", glow: "#1a7fff", accent: "#bfe3ff", isDark: false),
        Palette(body: "#faf6e8", trim: "#f5b841", eye: "#e6991e", glow: "#d98200", accent: "#ffe8a3", isDark: false),
        Palette(body: "#f7f4f9", trim: "#e091b3", eye: "#cc6b99", glow: "#b84d80", accent: "#d4b8ff", isDark: false),
        Palette(body: "#eef8f8", trim: "#45d3c9", eye: "#20bfb4", glow: "#0fa399", accent: "#c4f7f2", isDark: false),
        Palette(body: "#2b2438", trim: "#f4a8d4", eye: "#ffd1eb", glow: "#e879b9", accent: "#c8b6ff", isDark: true)
    ]

    private static var lastArchetypeIndex: Int?
    private static var lastPaletteIndex: Int?

    static func generate() -> CustomPetSpec {
        let allArchetypes = Archetype.allCases
        var archIdx = Int.random(in: 0..<allArchetypes.count)
        if archIdx == lastArchetypeIndex {
            archIdx = (archIdx + Int.random(in: 1..<allArchetypes.count)) % allArchetypes.count
        }
        lastArchetypeIndex = archIdx
        let archetype = allArchetypes[archIdx]

        let preferDark: Bool? = {
            switch archetype {
            case .cyber, .imp: return true
            case .plush, .nature, .glass: return false
            case .celestial, .magic, .retro: return nil
            }
        }()
        let palIdx = pickPaletteIndex(preferDark: preferDark)
        lastPaletteIndex = palIdx
        let pal = palettes[palIdx]

        let shape = pickShape(for: archetype)
        let body = buildBody(for: archetype, shape: shape, pal: pal)
        let ears = buildEars(for: archetype, pal: pal)
        let visor = buildVisor(for: archetype, pal: pal)
        let arms = buildArms(for: archetype)
        let accessories = buildAccessories(for: archetype, ears: ears.style)
        let primaryAccessory = accessories.first ?? .none
        let extraAccessories = accessories.count > 1 ? Array(accessories.dropFirst()) : nil
        let forehead = buildForehead(for: archetype, pal: pal)
        let outfit = buildOutfit(for: archetype, pal: pal)
        let parts = buildParts(
            for: archetype,
            pal: pal,
            ears: ears.style,
            accessories: accessories
        )

        return CustomPetSpec(
            id: "custom-\(Int.random(in: 1000...9999))",
            name: generateName(for: archetype),
            body: body,
            ears: ears,
            visor: visor,
            accessory: primaryAccessory,
            accessories: extraAccessories,
            forehead: forehead,
            outfit: outfit,
            arms: arms,
            parts: parts.isEmpty ? nil : parts
        )
    }

    private static func pickPaletteIndex(preferDark: Bool?) -> Int {
        let candidates: [Int]
        if let preferDark {
            let filtered = palettes.indices.filter { palettes[$0].isDark == preferDark && $0 != lastPaletteIndex }
            candidates = filtered.isEmpty ? Array(palettes.indices) : filtered
        } else {
            let filtered = palettes.indices.filter { $0 != lastPaletteIndex }
            candidates = filtered.isEmpty ? Array(palettes.indices) : filtered
        }
        return candidates.randomElement() ?? 0
    }

    private static func pickShape(for archetype: Archetype) -> CustomBodyShape {
        switch archetype {
        case .celestial: return [.pearl, .classic, .round].randomElement()!
        case .cyber: return [.classic, .tall].randomElement()!
        case .plush: return [.chibi, .round, .classic].randomElement()!
        case .magic: return [.pearl, .chibi, .classic].randomElement()!
        case .retro: return [.classic, .tall, .chibi].randomElement()!
        case .nature: return [.chibi, .round].randomElement()!
        case .imp: return [.classic, .chibi, .tall].randomElement()!
        case .glass: return [.pearl, .round, .chibi].randomElement()!
        }
    }

    private static func buildBody(for archetype: Archetype, shape: CustomBodyShape, pal: Palette) -> CustomPetBody {
        switch archetype {
        case .celestial:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.14...0.36),
                roughness: Double.random(in: 0.16...0.28),
                opacity: Int.random(in: 0..<3) == 0 ? Double.random(in: 0.78...0.9) : 1.0,
                iridescence: Double.random(in: 0.55...0.9),
                clearcoat: Double.random(in: 0.55...0.85),
                sheen: Double.random(in: 0.2...0.45),
                sheenColor: pal.accent
            )
        case .cyber:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.52...0.82),
                roughness: Double.random(in: 0.14...0.28),
                opacity: 1.0,
                iridescence: Int.random(in: 0..<3) == 0 ? Double.random(in: 0.25...0.55) : 0.0,
                clearcoat: Double.random(in: 0.4...0.75),
                sheen: 0.0,
                sheenColor: nil
            )
        case .plush:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.02...0.1),
                roughness: Double.random(in: 0.44...0.64),
                opacity: 1.0,
                iridescence: 0.0,
                clearcoat: 0.0,
                sheen: Double.random(in: 0.42...0.72),
                sheenColor: pal.accent
            )
        case .magic:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.1...0.3),
                roughness: Double.random(in: 0.14...0.28),
                opacity: Int.random(in: 0..<2) == 0 ? Double.random(in: 0.72...0.88) : 1.0,
                iridescence: Double.random(in: 0.6...0.95),
                clearcoat: Double.random(in: 0.5...0.85),
                sheen: Double.random(in: 0.25...0.5),
                sheenColor: pal.accent
            )
        case .retro:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.25...0.55),
                roughness: Double.random(in: 0.18...0.34),
                opacity: 1.0,
                iridescence: 0.0,
                clearcoat: Double.random(in: 0.45...0.75),
                sheen: 0.0,
                sheenColor: nil
            )
        case .nature:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.03...0.12),
                roughness: Double.random(in: 0.36...0.54),
                opacity: 1.0,
                iridescence: Int.random(in: 0..<3) == 0 ? Double.random(in: 0.2...0.4) : 0.0,
                clearcoat: Double.random(in: 0.15...0.35),
                sheen: Double.random(in: 0.25...0.5),
                sheenColor: pal.accent
            )
        case .imp:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.38...0.72),
                roughness: Double.random(in: 0.14...0.3),
                opacity: 1.0,
                iridescence: Int.random(in: 0..<2) == 0 ? Double.random(in: 0.35...0.65) : 0.0,
                clearcoat: Double.random(in: 0.45...0.8),
                sheen: 0.0,
                sheenColor: nil
            )
        case .glass:
            return CustomPetBody(
                shape: shape,
                color: pal.body,
                trimColor: pal.trim,
                metalness: Double.random(in: 0.04...0.16),
                roughness: Double.random(in: 0.1...0.2),
                opacity: Double.random(in: 0.62...0.82),
                iridescence: Double.random(in: 0.72...0.98),
                clearcoat: Double.random(in: 0.75...0.98),
                sheen: Double.random(in: 0.35...0.6),
                sheenColor: pal.accent
            )
        }
    }

    private static func buildEars(for archetype: Archetype, pal: Palette) -> CustomPetEars {
        let style: CustomEarStyle
        switch archetype {
        case .celestial: style = [.cat, .fox, .bunny, .classic].randomElement()!
        case .cyber: style = [.headphones, .antenna, .cat, .fox].randomElement()!
        case .plush: style = [.cat, .bunny, .fox, .bear].randomElement()!
        case .magic: style = [.fox, .cat, .bunny].randomElement()!
        case .retro: style = [.antenna, .headphones, .classic].randomElement()!
        case .nature: style = [.bear, .bunny, .classic, .cat].randomElement()!
        case .imp: style = [.horns, .cat, .fox].randomElement()!
        case .glass: style = [.bunny, .cat, .classic, .none].randomElement()!
        }
        let scale: Double = style == .headphones
            ? Double.random(in: 0.96...1.08)
            : Double.random(in: 0.94...1.22)
        let inner: String? = [.cat, .bunny, .fox, .bear].contains(style) ? pal.accent : nil
        return CustomPetEars(style: style, scale: scale, innerColor: inner)
    }

    private static func buildVisor(for archetype: Archetype, pal: Palette) -> CustomPetVisor {
        let eyeStyle: CustomEyeStyle
        let blush: Bool
        switch archetype {
        case .celestial, .magic, .glass:
            eyeStyle = [.star, .led, .dots].randomElement()!
            blush = Int.random(in: 0..<3) != 0
        case .cyber, .retro:
            eyeStyle = [.led, .dots].randomElement()!
            blush = Int.random(in: 0..<4) == 0
        case .plush, .nature:
            eyeStyle = [.dots, .cat, .star].randomElement()!
            blush = true
        case .imp:
            eyeStyle = [.cat, .led, .star].randomElement()!
            blush = Int.random(in: 0..<3) == 0
        }
        return CustomPetVisor(eyeColor: pal.eye, eyeGlow: pal.glow, eyeStyle: eyeStyle, blush: blush)
    }

    private static func buildArms(for archetype: Archetype) -> CustomPetArms {
        switch archetype {
        case .cyber, .celestial, .magic, .glass:
            return CustomPetArms(style: Int.random(in: 0..<3) != 0 ? .glow_pods : .classic)
        case .plush, .nature:
            return CustomPetArms(style: Int.random(in: 0..<3) != 0 ? .paws : .classic)
        case .retro:
            return CustomPetArms(style: [.classic, .glow_pods].randomElement()!)
        case .imp:
            return CustomPetArms(style: [.paws, .glow_pods, .classic].randomElement()!)
        }
    }

    private static func buildAccessories(for archetype: Archetype, ears: CustomEarStyle) -> [CustomAccessoryStyle] {
        var result: [CustomAccessoryStyle] = []
        let primary: CustomAccessoryStyle
        switch archetype {
        case .celestial: primary = [.halo, .tiara, .wings, .none].randomElement()!
        case .cyber: primary = [.glasses, .none, .none].randomElement()!
        case .plush: primary = [.bow, .crown, .none].randomElement()!
        case .magic: primary = [.tiara, .crown, .wings, .halo].randomElement()!
        case .retro: primary = [.glasses, .none].randomElement()!
        case .nature: primary = [.sprout, .bow, .none].randomElement()!
        case .imp: primary = [.wings, .crown, .none].randomElement()!
        case .glass: primary = [.halo, .wings, .tiara, .none].randomElement()!
        }
        if primary != .none {
            result.append(primary)
        }
        // Optional non-clashing second accessory (wings or glasses)
        if result.count == 1 && Int.random(in: 0..<3) == 0 {
            if primary != .wings && [.celestial, .magic, .glass].contains(archetype) {
                result.append(.wings)
            } else if primary != .glasses && [.retro, .plush].contains(archetype) && ears != .headphones {
                result.append(.glasses)
            }
        }
        return result
    }

    private static func buildForehead(for archetype: Archetype, pal: Palette) -> CustomPetForehead? {
        let chance: Int
        let pool: [CustomForeheadStyle]
        switch archetype {
        case .celestial: chance = 75; pool = [.crescent, .star]
        case .magic: chance = 70; pool = [.gem, .star, .crescent]
        case .glass: chance = 60; pool = [.gem, .heart, .star]
        case .plush: chance = 45; pool = [.heart, .star]
        case .imp: chance = 50; pool = [.gem, .crescent]
        case .nature: chance = 35; pool = [.heart, .gem]
        case .cyber, .retro: chance = 25; pool = [.gem, .star]
        }
        guard Int.random(in: 0..<100) < chance else { return nil }
        return CustomPetForehead(
            style: pool.randomElement()!,
            color: Bool.random() ? pal.trim : pal.accent,
            glow: [.celestial, .magic, .cyber, .glass].contains(archetype) || Bool.random()
        )
    }

    private static func buildOutfit(for archetype: Archetype, pal: Palette) -> CustomPetOutfit? {
        let chance: Int
        let pool: [CustomOutfitStyle]
        switch archetype {
        case .plush: chance = 70; pool = [.chiffon_scarf, .bow_tie, .collar]
        case .magic, .celestial: chance = 60; pool = [.chiffon_scarf, .brooch, .collar]
        case .glass: chance = 55; pool = [.chiffon_scarf, .brooch]
        case .imp: chance = 55; pool = [.collar, .brooch, .bow_tie]
        case .nature: chance = 50; pool = [.chiffon_scarf, .collar]
        case .retro: chance = 40; pool = [.bow_tie, .collar]
        case .cyber: chance = 25; pool = [.collar, .brooch]
        }
        guard Int.random(in: 0..<100) < chance else { return nil }
        let style = pool.randomElement()!
        let pin: CustomPinStyle = [.star, .heart, .moon, .none].randomElement()!
        return CustomPetOutfit(
            style: style,
            color: pal.trim,
            accentColor: pal.accent,
            opacity: style == .chiffon_scarf ? Double.random(in: 0.68...0.88) : 0.94,
            pin: pin
        )
    }

    private static func buildParts(
        for archetype: Archetype,
        pal: Palette,
        ears: CustomEarStyle,
        accessories: [CustomAccessoryStyle]
    ) -> [CustomPetPart] {
        let hasHeadAcc = accessories.contains { [.crown, .tiara, .halo, .sprout, .bow].contains($0) }
        let hasWingsAcc = accessories.contains(.wings)
        var parts: [CustomPetPart] = []

        switch archetype {
        case .celestial:
            if Bool.random() {
                parts.append(contentsOf: saturnRingParts(pal: pal))
            } else {
                parts.append(contentsOf: orbitSparklesParts(pal: pal, shape: Bool.random() ? .star : .crescent))
            }
            if !hasHeadAcc && Int.random(in: 0..<2) == 0 {
                parts.append(floatingCrownGemPart(pal: pal, shape: .crescent))
            }

        case .cyber:
            if !hasWingsAcc {
                parts.append(contentsOf: Bool.random() ? cyberJetpackParts(pal: pal) : crystalWingFinParts(pal: pal))
            } else {
                parts.append(contentsOf: shoulderOrbsParts(pal: pal, shape: .sphere))
            }
            if Int.random(in: 0..<2) == 0 {
                parts.append(contentsOf: saturnRingParts(pal: pal))
            }

        case .plush:
            if !hasWingsAcc {
                parts.append(contentsOf: plushTailParts(pal: pal, fluffyBall: ears == .bunny || ears == .bear))
            }
            if Int.random(in: 0..<2) == 0 {
                parts.append(contentsOf: orbitSparklesParts(pal: pal, shape: .heart))
            }

        case .magic:
            if !hasWingsAcc && Bool.random() {
                parts.append(contentsOf: crystalWingFinParts(pal: pal))
            }
            parts.append(contentsOf: orbitSparklesParts(pal: pal, shape: [.star, .crescent, .heart].randomElement()!))
            if !hasHeadAcc && Bool.random() {
                parts.append(floatingCrownGemPart(pal: pal, shape: .star))
            }

        case .retro:
            if !hasWingsAcc {
                parts.append(contentsOf: miniBackpackParts(pal: pal))
            }
            if !hasHeadAcc && ears != .antenna && Bool.random() {
                parts.append(contentsOf: antennaBulbParts(pal: pal))
            } else if Int.random(in: 0..<2) == 0 {
                parts.append(contentsOf: shoulderOrbsParts(pal: pal, shape: .box))
            }

        case .nature:
            parts.append(contentsOf: orbitSparklesParts(pal: pal, shape: .sphere))
            if !hasWingsAcc && Bool.random() {
                parts.append(contentsOf: plushTailParts(pal: pal, fluffyBall: true))
            }

        case .imp:
            if !hasWingsAcc {
                parts.append(contentsOf: impWingAndTailParts(pal: pal))
            } else {
                parts.append(contentsOf: plushTailParts(pal: pal, fluffyBall: false))
            }
            if Int.random(in: 0..<2) == 0 {
                parts.append(contentsOf: shoulderOrbsParts(pal: pal, shape: .star))
            }

        case .glass:
            if Bool.random() {
                parts.append(contentsOf: saturnRingParts(pal: pal))
            }
            parts.append(contentsOf: orbitSparklesParts(pal: pal, shape: Bool.random() ? .star : .heart))
        }

        return Array(parts.prefix(8))
    }

    // MARK: - Curated v2 3D Part Modules (visor-safe coordinates)

    private static func saturnRingParts(pal: Palette) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: .torus,
                attach: .orbit,
                pos: [0, 0.08, 0],
                rot: [0.34, 0, 0.26],
                scale: [1.18, 1.18, 0.24],
                color: pal.trim,
                metalness: 0.3,
                roughness: 0.2,
                opacity: 0.72,
                emissive: true,
                anim: .spin,
                mirror: false
            )
        ]
    }

    private static func orbitSparklesParts(pal: Palette, shape: CustomPartShape) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: shape,
                attach: .orbit,
                pos: [1.08, 0.28, 0.0],
                rot: [0, 0, 0.12],
                scale: [0.16, 0.16, 0.16],
                color: pal.eye,
                metalness: 0.15,
                roughness: 0.2,
                opacity: 0.92,
                emissive: true,
                anim: .float,
                mirror: false
            ),
            CustomPetPart(
                shape: .sphere,
                attach: .orbit,
                pos: [-1.04, -0.14, 0.18],
                rot: [0, 0, 0],
                scale: [0.11, 0.11, 0.11],
                color: pal.accent,
                metalness: 0.1,
                roughness: 0.2,
                opacity: 0.88,
                emissive: true,
                anim: .pulse,
                mirror: false
            )
        ]
    }

    private static func plushTailParts(pal: Palette, fluffyBall: Bool) -> [CustomPetPart] {
        if fluffyBall {
            return [
                CustomPetPart(
                    shape: .sphere,
                    attach: .back,
                    pos: [0, -0.34, -0.14],
                    rot: [0, 0, 0],
                    scale: [0.28, 0.28, 0.28],
                    color: pal.accent,
                    metalness: 0.04,
                    roughness: 0.58,
                    opacity: 1.0,
                    emissive: false,
                    anim: .sway,
                    mirror: false
                )
            ]
        }
        return [
            CustomPetPart(
                shape: .capsule,
                attach: .back,
                pos: [0, -0.28, -0.2],
                rot: [0.78, 0, 0.22],
                scale: [0.16, 0.48, 0.16],
                color: pal.body,
                metalness: 0.08,
                roughness: 0.45,
                opacity: 1.0,
                emissive: false,
                anim: .sway,
                mirror: false
            ),
            CustomPetPart(
                shape: .sphere,
                attach: .back,
                pos: [0.06, -0.06, -0.4],
                rot: [0, 0, 0],
                scale: [0.17, 0.17, 0.17],
                color: pal.trim,
                metalness: 0.12,
                roughness: 0.35,
                opacity: 1.0,
                emissive: false,
                anim: .sway,
                mirror: false
            )
        ]
    }

    private static func cyberJetpackParts(pal: Palette) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: .capsule,
                attach: .back,
                pos: [0.23, -0.04, -0.12],
                rot: [0.12, 0, 0.08],
                scale: [0.18, 0.42, 0.18],
                color: pal.body,
                metalness: 0.72,
                roughness: 0.22,
                opacity: 1.0,
                emissive: false,
                anim: .none,
                mirror: true
            ),
            CustomPetPart(
                shape: .cone,
                attach: .back,
                pos: [0.25, -0.34, -0.15],
                rot: [3.14, 0, 0.08],
                scale: [0.13, 0.24, 0.13],
                color: pal.eye,
                metalness: 0.1,
                roughness: 0.2,
                opacity: 0.88,
                emissive: true,
                anim: .pulse,
                mirror: true
            )
        ]
    }

    private static func crystalWingFinParts(pal: Palette) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: .capsule,
                attach: .back,
                pos: [0.46, 0.18, -0.12],
                rot: [0.16, -0.28, -0.58],
                scale: [0.12, 0.56, 0.07],
                color: pal.trim,
                metalness: 0.2,
                roughness: 0.16,
                opacity: 0.82,
                emissive: true,
                anim: .sway,
                mirror: true
            ),
            CustomPetPart(
                shape: .capsule,
                attach: .back,
                pos: [0.38, -0.12, -0.14],
                rot: [0.14, -0.22, -0.95],
                scale: [0.1, 0.4, 0.06],
                color: pal.accent,
                metalness: 0.18,
                roughness: 0.18,
                opacity: 0.78,
                emissive: true,
                anim: .sway,
                mirror: true
            )
        ]
    }

    private static func miniBackpackParts(pal: Palette) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: .box,
                attach: .back,
                pos: [0, -0.08, -0.14],
                rot: [0.06, 0, 0],
                scale: [0.56, 0.52, 0.24],
                color: pal.trim,
                metalness: 0.25,
                roughness: 0.36,
                opacity: 1.0,
                emissive: false,
                anim: .none,
                mirror: false
            ),
            CustomPetPart(
                shape: .box,
                attach: .back,
                pos: [0, 0.04, -0.27],
                rot: [0.06, 0, 0],
                scale: [0.34, 0.12, 0.06],
                color: pal.eye,
                metalness: 0.15,
                roughness: 0.2,
                opacity: 0.95,
                emissive: true,
                anim: .pulse,
                mirror: false
            )
        ]
    }

    private static func impWingAndTailParts(pal: Palette) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: .cone,
                attach: .back,
                pos: [0.46, 0.16, -0.12],
                rot: [0.15, -0.25, -0.78],
                scale: [0.22, 0.56, 0.08],
                color: pal.trim,
                metalness: 0.42,
                roughness: 0.24,
                opacity: 0.96,
                emissive: false,
                anim: .sway,
                mirror: true
            ),
            CustomPetPart(
                shape: .capsule,
                attach: .back,
                pos: [0, -0.34, -0.22],
                rot: [0.92, 0, 0.16],
                scale: [0.09, 0.44, 0.09],
                color: pal.body,
                metalness: 0.4,
                roughness: 0.26,
                opacity: 1.0,
                emissive: false,
                anim: .sway,
                mirror: false
            ),
            CustomPetPart(
                shape: .heart,
                attach: .back,
                pos: [0.08, -0.12, -0.44],
                rot: [0.25, 0, 0.15],
                scale: [0.16, 0.16, 0.1],
                color: pal.trim,
                metalness: 0.2,
                roughness: 0.2,
                opacity: 0.95,
                emissive: true,
                anim: .pulse,
                mirror: false
            )
        ]
    }

    private static func floatingCrownGemPart(pal: Palette, shape: CustomPartShape) -> CustomPetPart {
        CustomPetPart(
            shape: shape,
            attach: .head,
            pos: [0, 0.34, -0.04],
            rot: [0, 0, 0],
            scale: [0.22, 0.22, 0.14],
            color: pal.eye,
            metalness: 0.2,
            roughness: 0.16,
            opacity: 0.92,
            emissive: true,
            anim: .float,
            mirror: false
        )
    }

    private static func shoulderOrbsParts(pal: Palette, shape: CustomPartShape) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: shape,
                attach: .body,
                pos: [1.04, 0.48, -0.1],
                rot: [0.2, 0.3, 0.1],
                scale: [0.14, 0.14, 0.14],
                color: pal.eye,
                metalness: 0.2,
                roughness: 0.18,
                opacity: 0.9,
                emissive: true,
                anim: .float,
                mirror: true
            )
        ]
    }

    private static func antennaBulbParts(pal: Palette) -> [CustomPetPart] {
        [
            CustomPetPart(
                shape: .cylinder,
                attach: .head,
                pos: [0, 0.16, -0.06],
                rot: [0, 0, 0],
                scale: [0.04, 0.28, 0.04],
                color: pal.trim,
                metalness: 0.65,
                roughness: 0.22,
                opacity: 1.0,
                emissive: false,
                anim: .none,
                mirror: false
            ),
            CustomPetPart(
                shape: .sphere,
                attach: .head,
                pos: [0, 0.32, -0.06],
                rot: [0, 0, 0],
                scale: [0.12, 0.12, 0.12],
                color: pal.eye,
                metalness: 0.1,
                roughness: 0.16,
                opacity: 0.95,
                emissive: true,
                anim: .pulse,
                mirror: false
            )
        ]
    }

    private static func generateName(for archetype: Archetype) -> String {
        let isEn = AppLocalization.isEnglishNow
        let prefixes: [String]
        let nouns: [String]
        switch archetype {
        case .celestial:
            prefixes = isEn ? ["Lunar", "Astral", "Nova", "Solar", "Orbit", "Starlight"]
                            : ["Лунный", "Звёздный", "Астрал", "Нова", "Космо", "Небесный"]
            nouns = isEn ? ["Pixie", "Fox", "Spirit", "Spark", "Sprite", "Dream"]
                         : ["Пикси", "Лис", "Лучик", "Дух", "Огонёк", "Кот"]
        case .cyber:
            prefixes = isEn ? ["Neon", "Cyber", "Pulse", "Chrome", "Volt", "Synth"]
                            : ["Неон", "Кибер", "Вольт", "Хром", "Пульс", "Синт"]
            nouns = isEn ? ["Bot", "Unit", "Cat", "Vex", "Byte", "Runner"]
                         : ["Бот", "Байт", "Кот", "Дрон", "Спарк", "Пиксель"]
        case .plush:
            prefixes = isEn ? ["Mochi", "Sakura", "Velvet", "Peach", "Berry", "Cloud"]
                            : ["Моти", "Сакура", "Зефир", "Персик", "Облачко", "Плюш"]
            nouns = isEn ? ["Bunny", "Kitty", "Bear", "Puff", "Fox", "Chibi"]
                         : ["Зайка", "Котик", "Мишка", "Лисёнок", "Пушик", "Чиби"]
        case .magic:
            prefixes = isEn ? ["Crystal", "Mystic", "Prism", "Aether", "Velvet", "Opal"]
                            : ["Кристал", "Мистик", "Призма", "Эфир", "Опал", "Магик"]
            nouns = isEn ? ["Fae", "Wisp", "Fox", "Muse", "Charm", "Pixie"]
                         : ["Фея", "Пикси", "Лис", "Искра", "Светляк", "Талисман"]
        case .retro:
            prefixes = isEn ? ["Pixel", "Arcade", "Turbo", "Bit", "Lo-Fi", "Hyper"]
                            : ["Пиксель", "Аркад", "Турбо", "Ретро", "8-Бит", "Гипер"]
            nouns = isEn ? ["Buddy", "Bot", "Droid", "Chip", "Cube", "Kid"]
                         : ["Бот", "Дроид", "Чип", "Дружок", "Кубик", "Гик"]
        case .nature:
            prefixes = isEn ? ["Matcha", "Mint", "Moss", "Dew", "Clover", "Meadow"]
                            : ["Матча", "Мятный", "Клевер", "Росинка", "Эко", "Лесной"]
            nouns = isEn ? ["Sprout", "Bear", "Bunny", "Leaf", "Bean", "Sprite"]
                         : ["Росток", "Мишка", "Зайка", "Листик", "Светляк", "Пикси"]
        case .imp:
            prefixes = isEn ? ["Shadow", "Ruby", "Vortex", "Ember", "Obsidian", "Velvet"]
                            : ["Теневой", "Рубин", "Искра", "Обсидиан", "Рок", "Ночной"]
            nouns = isEn ? ["Imp", "Neko", "Fang", "Spark", "Rebel", "Fox"]
                         : ["Чертёнок", "Кот", "Лис", "Панк", "Бунтарь", "Бесёнок"]
        case .glass:
            prefixes = isEn ? ["Pearl", "Frost", "Aurora", "Halo", "Quartz", "Mist"]
                            : ["Жемчуг", "Аврора", "Кварц", "Хрусталь", "Иней", "Дымка"]
            nouns = isEn ? ["Angel", "Drop", "Pixie", "Glow", "Cloud", "Muse"]
                         : ["Ангел", "Пикси", "Блик", "Лучик", "Капля", "Мечта"]
        }
        return "\(prefixes.randomElement()!) \(nouns.randomElement()!)"
    }
}
