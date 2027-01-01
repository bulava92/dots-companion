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
            if ["ой", "ах", "ого", "ух", "вау", "ох", "ничего", "обалдеть"].contains(word) {
                reading = .surprise
            } else if matches("хаха", "ахах", "хехе", "хихи", "ржу", "смешн", "шутк", "шучу", "прикол", "весел", "угар") {
                reading = .laugh
            } else if matches("хватит", "прекрат", "надоел", "бесит", "злюсь", "злая", "сержус", "дурак", "достал", "нельзя", "строг") {
                reading = .stern
            } else if matches("конечн", "серьёзн", "серьезн", "неужел", "подкол", "дразн", "ну да", "ага", "правд", "ладно") {
                reading = .tease
            } else if matches("думаю", "интересн", "пожалуй", "почему", "зачем", "странн", "любопыт", "кстати", "подожд", "знаешь", "слушай") {
                reading = .curious
            } else if matches("груст", "страш", "больно", "тревож", "ужас", "плох", "боюсь", "жаль", "жалко", "сложн", "устал",
                              "сожал", "прости", "извини", "пережива", "расстраива") {
                reading = negated ? .comfort : .concern
            } else if negated && matches("нрав", "рад", "хочу", "люблю", "смож") {
                reading = .concern
            } else if negated {
                reading = nil
            } else if matches("привет", "здравствуй") || (word == "пока" && words.count == 1) {
                reading = .greeting
            } else if matches("улыбни", "улыбнит", "давай", "представь", "посмотри", "смотри") {
                reading = .invitation
            } else if matches("спасибо", "благодар", "обнима", "люблю", "скуча", "соскучи", "нежно", "тепл") {
                reading = .gratitude
            } else if matches("улыб", "смею", "радую", "красив", "прекрасн", "замечательн", "отличн", "идеальн", "классн", "супер", "крут",
                              "восхит", "обожа", "чудесн", "нрав", "восторг", "великолеп", "потрясающ", "здорово", "чисто") {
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
                                  partSpans: [Range<Int>], clocks: [[Float]], level: [Float], peak: Float) {
        guard !spans.isEmpty else { return }
        let phrases = parts.map(Phrase.init)
        let aligned = phrases.count == spans.count
        // Always blink on actual breaths, and weave natural short eye glances on
        // phrase pauses so the eyes stay alive across long sentences.
        var lastGlance = -45
        for i in spans.indices.dropFirst() {
            let start = spans[i].lowerBound, end = spans[i - 1].upperBound
            let gap = start - end
            if gap >= 11 && (!aligned || phrases[i - 1].boundary || gap >= 18) {
                let onset = end + (gap - 10) / 2
                for j in onset..<(onset + 3) { track[j].blinkCue = 1 }
            }
            let tone = aligned ? phrases[i].tone : .plain
            guard gap >= 8, start - lastGlance >= 32,
                  tone != .greeting, tone != .comfort, tone != .gratitude else { continue }
            lastGlance = start
            let side: Float = (track[start].head.y >= 0 ? 1 : -1) * (i % 2 == 0 ? 1 : -1)
            let look = max(end - 2, start - 22)
            for j in look..<min(track.count, start + 6) {
                let weight = ramp(Float(j - look), 0, 4) * (1 - ramp(Float(j - start), -4, 4))
                track[j].expression.z = side * 0.036 * weight
                track[j].expression.w = (tone == .surprise || tone == .curious ? -0.015 : 0.014) * weight
            }
        }
        guard !phrases.isEmpty else { return }

        // When the voice merges clauses or inserts extra pauses, apportion
        // only voiced frames. Never place a stressed word in a silent gap.
        let hasPartSpans = partSpans.count == phrases.count && partSpans.allSatisfy { !$0.isEmpty }
        let voiced = hasPartSpans ? [] : spans.flatMap { Array($0) }
        let total = phrases.reduce(0) { $0 + $1.count }
        var letter = 0
        var lastSide: Float = -1
        for (i, phrase) in phrases.enumerated() {
            defer { letter += phrase.count }
            let clock = clocks[i]
            let validSpan = hasPartSpans && !partSpans[i].isEmpty ? partSpans[i] : nil
            func frame(_ k: Int) -> Int {
                if let validSpan {
                    if clock.count > k { return Int(clock[k]) }
                    return validSpan.lowerBound + k * validSpan.count / phrase.count
                }
                return voiced[min(voiced.count - 1, (letter + k) * voiced.count / total)]
            }
            let end = validSpan?.upperBound ?? (frame(phrase.count - 1) + 1)
            let start = max(0, min(end - 1, frame(0)))
            let lo = max(0, min(end - 1, frame(phrase.focus.lowerBound)))
            let limit = validSpan != nil ? frame(phrase.focus.upperBound) : frame(phrase.focus.upperBound - 1) + 1
            let hi = max(lo + 1, min(end, limit))
            func prominence(_ j: Int) -> Float { level[j] * (0.35 + track[j].open) }
            guard let beat = (lo..<hi).max(by: { prominence($0) < prominence($1) }) else { continue }
            let next = !phrase.boundary && i + 1 < phrases.count ? phrases[i + 1].tone : .plain
            let delighted = phrase.tone == .surprise && next == .praise
            let worried = phrase.tone == .surprise && next == .concern
            let question = phrase.stop == "?"
            let emphasis = phrase.strength * (0.82 + 0.22 * min(1, level[beat] / peak))
            // Alternate posture side across consecutive clauses so long sentences flow naturally.
            let side: Float = -lastSide
            lastSide = side
            var warmth: Float = 0
            var brow: Float = 0
            var browAsym: Float = 0
            var turn: Float = 0
            var tilt: Float = 0
            var nod: Float = 0
            var gazeX: Float = 0
            var gazeY: Float = 0
            switch phrase.tone {
            case .greeting:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.82, 0.58, 0.20 * side, 0.36 * side, 0.38 * side, 0.52)
            case .invitation:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.60, 0.50, 0.48 * side, 0.46 * side, -0.58 * side, -0.24)
            case .gratitude:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.72, 0.22, 0.16 * side, 0.34 * side, -0.40 * side, 0.52)
            case .praise:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.86, 0.48, 0.26 * side, 0.42 * side, 0.48 * side, 0.38)
            case .concern:
                (warmth, brow, browAsym, turn, tilt, nod) = (-0.68, -0.44, -0.24 * side, -0.44 * side, -0.48 * side, 0.42)
                (gazeX, gazeY) = (0.022 * side, 0.012)
            case .comfort:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.34, 0.30, 0.14 * side, 0.28 * side, -0.44 * side, 0.30)
            case .laugh:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.94, 0.56, 0.24 * side, 0.44 * side, 0.56 * side, -0.36)
            case .tease:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.58, 0.68, 0.84 * side, -0.52 * side, -0.68 * side, 0.22)
                (gazeX, gazeY) = (0.026 * side, -0.008)
            case .stern:
                (warmth, brow, browAsym, turn, tilt, nod) = (-0.84, -0.92, -0.28 * side, -0.34 * side, -0.20 * side, 0.58)
            case .curious:
                (warmth, brow, browAsym, turn, tilt, nod) = (0.28, 0.68, 0.76 * side, 0.54 * side, -0.74 * side, -0.26)
                (gazeX, gazeY) = (-0.024 * side, -0.010)
            case .surprise:
                warmth = delighted ? 0.52 : (worried ? -0.44 : 0.08)
                brow = worried ? 0.54 : 1.08
                browAsym = 0.22 * side
                turn = -0.32 * side
                tilt = -0.36 * side
                nod = -0.66
            case .plain:
                // Give plain conversational clauses subtle posture life so long speech never freezes.
                warmth = 0.14
                brow = 0.18
                browAsym = 0.24 * side
                turn = 0.32 * side
                tilt = 0.28 * side
                nod = 0.24
            }
            if question {
                brow = max(0.68, brow)
                browAsym = abs(browAsym) < 0.45 ? 0.72 * side : browAsym
                warmth *= 0.72
                tilt = tilt == 0 ? -0.64 * side : tilt - 0.28 * side
                turn += 0.28 * side
            } else if phrase.stop == "!" {
                brow = max(0.42, brow)
                warmth *= 1.12
                nod += 0.18
            }
            let apex = question ? end - 4 : beat
            let onset = phrase.tone == .praise && phrase.strength > 1 ? start : lo
            let release = (delighted || worried) ? end + 36 : end + 18
            for j in max(0, onset - 12)..<min(track.count, release) {
                let phase = Float(j - apex)
                let lift = ramp(phase, -13, -3) * (1 - ramp(phase, 0, 19))
                let settle = 1 - ramp(Float(j - end), -4, Float(release - end))
                let hold = ramp(Float(j - onset), -10, 10) * settle
                let stress = Float(j - beat)
                let swell = 0.62 + 0.38 * ramp(stress, -12, 4) - 0.22 * ramp(stress, 9, 40)
                let smile = max(-0.95, min(0.95, warmth * emphasis)) * hold * swell
                if abs(smile) > abs(track[j].expression.x) { track[j].expression.x = smile }
                let b = max(-1.05, min(1.18, brow * emphasis * (0.42 * hold + 0.68 * lift)))
                if abs(b) > abs(track[j].expression.y) { track[j].expression.y = b }
                let asym = max(-1.0, min(1.0, browAsym * emphasis * hold * swell))
                if abs(asym) > abs(track[j].browAsym) { track[j].browAsym = asym }
                if gazeX != 0 && abs(track[j].expression.z) < abs(gazeX * lift) {
                    track[j].expression.z = gazeX * lift
                    track[j].expression.w = gazeY * lift
                }
                track[j].head.x += nod * lift
                track[j].head.y += turn * hold * 0.78
                track[j].head.z += tilt * hold
            }
        }
    }

    /// Infer an in-speech facial mood from the spoken line's tone and punctuation.
    static func speechReaction(for text: String) -> LivePortraitReaction {
        let lower = text.lowercased()
        let clauses = lower.split { ",.!?;:\n".contains($0) }.map(Phrase.init).filter { $0.count > 0 }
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
