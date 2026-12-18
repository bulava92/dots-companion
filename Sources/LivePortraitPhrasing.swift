import Foundation

/// A reading of a clause, computed once alongside the audio. The focus is a
/// range of letters in the same coordinate system used for lip articulation.
private struct Phrase {
    enum Tone { case plain, greeting, invitation, praise, gratitude, surprise, concern, comfort, laugh, tease, stern, curious }
    var tone: Tone = .plain
    var strength: Float = 1
    var focus: Range<Int>
    let stop: Character?
    let count: Int
    var boundary: Bool { stop.map { ".!?…\n".contains($0) } ?? false }

    init(_ part: Substring) {
        stop = part.endIndex < part.base.endIndex ? part.base[part.endIndex] : nil
        let words = part.split { !$0.isLetter }
        count = words.reduce(0) { $0 + $1.count }
        focus = 0..<count
        var offset = 0
        var negated = false
        var scale: Float = 1
        for word in words {
            let start = offset
            offset += word.count
            func matches(_ stems: String...) -> Bool { stems.contains { word.hasPrefix($0) } }
            switch word {
            case "не", "нет", "ни": negated = true; continue
            case "очень", "так", "как", "какие", "какая", "какой", "какое", "безумно", "просто":
                scale = 1.16
                continue
            case "немного", "слегка", "чуть": scale = 0.67; continue
            case "но", "зато", "однако", "а": negated = false; scale = 1; continue
            default: break
            }
            let reading: Tone?
            if ["ой", "ах", "ого", "ух", "вау", "ох"].contains(word) {
                reading = .surprise
            } else if matches("хаха", "ахах", "хехе", "хихи", "ржу", "смешн", "шутк", "шучу", "прикол", "весел") {
                reading = .laugh
            } else if matches("хватит", "прекрат", "надоел", "бесит", "злюсь", "злая", "сержус", "дурак", "достал", "нельзя", "строг") {
                reading = .stern
            } else if matches("конечн", "серьёзн", "серьезн", "неужел", "подкол", "дразн", "ну да", "ага") {
                reading = .tease
            } else if matches("думаю", "интересн", "пожалуй", "почему", "зачем", "странн", "любопыт", "кстати") {
                reading = .curious
            } else if matches("груст", "страш", "больно", "тревож", "ужас", "плох", "боюсь", "жаль",
                              "сожал", "прости", "извини", "пережива", "расстраива") {
                reading = negated ? .comfort : .concern
            } else if negated && matches("нрав", "рад", "хочу", "люблю") {
                reading = .concern
            } else if negated {
                reading = nil
            } else if matches("привет", "здравствуй") || (word == "пока" && words.count == 1) {
                reading = .greeting
            } else if matches("улыбни", "улыбнит", "давай", "представь", "посмотри") {
                reading = .invitation
            } else if matches("спасибо", "благодар", "обнима", "люблю", "скуча", "соскучи") {
                reading = .gratitude
            } else if matches("улыб", "смею", "радую", "красив", "прекрасн", "замечательн", "отличн",
                              "восхит", "обожа", "чудесн", "нрав", "восторг", "великолеп", "потрясающ", "здорово") {
                reading = .praise
            } else {
                reading = nil
            }
            if let reading {
                tone = reading
                focus = start..<offset
                strength = scale
            }
            negated = false
            scale = 1
        }
        if stop == "?" && tone == .plain { focus = (count - (words.last?.count ?? 0))..<count }
    }
}

extension LivePortraitVoicePose {
    static func animateExpression(_ track: inout [Self], spans: [Range<Int>], parts: [Substring],
                                  clocks: [[Float]], level: [Float], peak: Float) {
        guard !spans.isEmpty else { return }
        let phrases = parts.map(Phrase.init)
        let aligned = phrases.count == spans.count
        // Always blink on actual breaths. Avoid glancing away from someone
        // being greeted or reassured.
        var lastGlance = -60
        for i in spans.indices.dropFirst() {
            let start = spans[i].lowerBound, end = spans[i - 1].upperBound
            let gap = start - end
            if gap >= 11 && (!aligned || phrases[i - 1].boundary || gap >= 19) {
                let onset = end + (gap - 10) / 2
                for j in onset..<(onset + 3) { track[j].blinkCue = 1 }
            }
            let tone = aligned ? phrases[i].tone : .plain
            guard gap >= 10, start - lastGlance >= 45,
                  tone != .greeting, tone != .comfort, tone != .gratitude else { continue }
            lastGlance = start
            let side: Float = track[start].head.y >= 0 ? 1 : -1
            let look = max(end - 3, start - 23)
            for j in look..<min(track.count, start + 5) {
                let weight = ramp(Float(j - look), 0, 4) * (1 - ramp(Float(j - start), -4, 3))
                track[j].expression.z = side * 0.026 * weight
                track[j].expression.w = (tone == .surprise ? -0.010 : 0.012) * weight
            }
        }
        guard !phrases.isEmpty else { return }

        // When the voice merges clauses or inserts extra pauses, apportion
        // only voiced frames. Never place a stressed word in a silent gap.
        let voiced = aligned ? [] : spans.flatMap { Array($0) }
        let total = phrases.reduce(0) { $0 + $1.count }
        var letter = 0
        for (i, phrase) in phrases.enumerated() {
            defer { letter += phrase.count }
            let clock = clocks[i]
            func frame(_ k: Int) -> Int {
                if !aligned { return voiced[min(voiced.count - 1, (letter + k) * voiced.count / total)] }
                if !clock.isEmpty { return Int(clock[k]) }
                return spans[i].lowerBound + k * spans[i].count / phrase.count
            }
            let start = frame(0), end = aligned ? spans[i].upperBound : frame(phrase.count - 1) + 1
            let lo = min(end - 1, frame(phrase.focus.lowerBound))
            let limit = aligned ? frame(phrase.focus.upperBound) : frame(phrase.focus.upperBound - 1) + 1
            let hi = max(lo + 1, min(end, limit))
            func prominence(_ j: Int) -> Float { level[j] * (0.35 + track[j].open) }
            guard let beat = (lo..<hi).max(by: { prominence($0) < prominence($1) }) else { continue }
            let next = !phrase.boundary && i + 1 < phrases.count ? phrases[i + 1].tone : .plain
            let delighted = phrase.tone == .surprise && next == .praise
            let worried = phrase.tone == .surprise && next == .concern
            let question = phrase.stop == "?"
            let emphasis = phrase.strength * (0.8 + 0.2 * min(1, level[beat] / peak))
            var warmth: Float = 0
            var brow: Float = 0
            var tilt: Float = 0
            var nod: Float = 0
            switch phrase.tone {
            case .greeting:   (warmth, brow, tilt, nod) = (0.78, 0.54, 0.23, 0.42)
            case .invitation: (warmth, brow, tilt, nod) = (0.54, 0.43, -0.45, -0.22)
            case .gratitude:  (warmth, brow, tilt, nod) = (0.65, 0.16, -0.24, 0.47)
            case .praise:     (warmth, brow, tilt, nod) = (0.79, 0.39, 0.32, 0.23)
            case .concern:    (warmth, brow, tilt, nod) = (-0.56, -0.18, -0.26, 0.29)
            case .comfort:    (warmth, brow, tilt, nod) = (0.21, 0.25, -0.28, 0.18)
            case .laugh:      (warmth, brow, tilt, nod) = (0.90, 0.48, 0.36, -0.24)
            case .tease:      (warmth, brow, tilt, nod) = (0.52, 0.62, -0.46, 0.15)
            case .stern:      (warmth, brow, tilt, nod) = (-0.78, -0.78, -0.22, 0.34)
            case .curious:    (warmth, brow, tilt, nod) = (0.24, 0.56, -0.52, -0.18)
            case .surprise:
                warmth = delighted ? 0.43 : (worried ? -0.38 : 0)
                brow = worried ? 0.44 : 0.91
                nod = -0.48
            case .plain: break
            }
            if question { brow = max(0.54, brow); warmth *= 0.68; tilt -= 0.24 }
            else if phrase.stop == "!" { brow = max(0.31, brow); warmth *= 1.09 }
            guard warmth != 0 || brow != 0 else { continue }
            let apex = question ? end - 4 : beat
            let onset = phrase.tone == .praise && phrase.strength > 1 ? start : lo
            let release = (delighted || worried) ? end + 36 : end + 17
            for j in max(0, onset - 12)..<min(track.count, release) {
                let phase = Float(j - apex)
                let lift = ramp(phase, -13, -3) * (1 - ramp(phase, 0, 19))
                let settle = 1 - ramp(Float(j - end), -4, Float(release - end))
                let hold = ramp(Float(j - onset), -10, 10) * settle
                let stress = Float(j - beat)
                let swell = 0.61 + 0.39 * ramp(stress, -12, 4) - 0.23 * ramp(stress, 9, 40)
                let smile = min(0.88, warmth * emphasis) * hold * swell
                if abs(smile) > abs(track[j].expression.x) { track[j].expression.x = max(-1, min(1, smile)) }
                let b = max(-1, min(1, brow * emphasis * lift))
                if abs(b) > abs(track[j].expression.y) { track[j].expression.y = b }
                track[j].head.x += nod * lift
                track[j].head.z += tilt * hold
            }
        }
    }

    /// Pick a matching baked reaction to play cleanly right as a spoken line finishes.
    static func endingReaction(for text: String) -> LivePortraitReaction {
        let clauses = text.split { ",.!?;:\n".contains($0) }.map(Phrase.init).filter { $0.count > 0 }
        guard let last = clauses.last else { return .none }
        let chosen = clauses.reversed().first { $0.tone != .plain } ?? last
        switch chosen.tone {
        case .laugh:      return chosen.strength > 1 ? .laugh : .stifledLaugh
        case .tease:      return chosen.stop == "?" ? .skeptical : (chosen.strength > 1 ? .eyeRoll : .smirk)
        case .stern:      return chosen.stop == "!" || chosen.strength > 1 ? .angry : .stern
        case .curious:    return chosen.stop == "?" ? .curious : .thinking
        case .surprise:   return chosen.strength > 1 ? .awe : .surprised
        case .greeting:   return .smile
        case .invitation: return .wink
        case .gratitude:  return .airKiss
        case .praise:     return chosen.strength > 1 ? .flustered : .coySmile
        case .concern:    return chosen.strength > 1 ? .sad : .pout
        case .comfort:    return .dreamy
        case .plain:
            let lower = text.lowercased()
            if lower.contains("нет,") || lower.contains("не надо") || lower.contains("нельзя") || lower.contains("nope") || lower.contains("never") {
                return .shakeHead
            }
            if lower.contains("да,") || lower.contains("конечно") || lower.contains("соглас") || lower.contains("готово") || lower.contains("sure") || lower.contains("yes,") {
                return .nod
            }
            if lower.contains("жаль") || lower.contains("прости") || lower.contains("устал") || lower.contains("sorry") || lower.contains("sigh") {
                return .sigh
            }
            if chosen.stop == "?" { return .curious }
            if chosen.stop == "!" { return .smile }
            return .none
        }
    }
}
