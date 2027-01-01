import Foundation
import simd

/// Raw values are offsets into the optional consonant frames of a portrait pack.
enum LivePortraitConsonant: Int, CaseIterable {
    case bilabial, labiodental, sibilant, postalveolar, dental, affricate
}

struct LivePortraitCharTiming: Sendable {
    let character: Character
    let startSec: Double
    let endSec: Double
}

/// Continuous position between the rounded (-1), open (0) and wide (+1)
/// strips in a portrait pack. All tracks use the player's clock.
struct LivePortraitVoicePose {
    var open: Float = 0
    var shape: Float = 0
    var head = SIMD3<Float>.zero
    var contacts = SIMD8<Float>.zero
    // Slower jaw support and anticipatory corner tension, independent of lip seal.
    var support = SIMD2<Float>.zero
    // Lower-lip curl and lateral pull are not synchronous with tooth contact.
    var lipTension = SIMD2<Float>.zero
    // Signed warmth, brow lift and binocular gaze in units of the interocular span.
    var expression = SIMD4<Float>.zero
    // Signed eyebrow asymmetry per clause (+ raises one brow playfully/curiously).
    var browAsym: Float = 0
    var blinkCue: Float = 0

    static func sample(_ track: [Self], at time: Double) -> Self {
        let frame = max(0, time * 60)
        guard frame < Double(track.count) else { return Self() }
        let i = Int(frame), t = Float(frame - Double(i))
        let a = track[i], b = track[min(i + 1, track.count - 1)]
        return Self(open: a.open + (b.open - a.open) * t, shape: a.shape + (b.shape - a.shape) * t,
                    head: a.head + (b.head - a.head) * t,
                    contacts: a.contacts + (b.contacts - a.contacts) * t,
                    support: a.support + (b.support - a.support) * t,
                    lipTension: a.lipTension + (b.lipTension - a.lipTension) * t,
                    expression: a.expression + (b.expression - a.expression) * t,
                    browAsym: a.browAsym + (b.browAsym - a.browAsym) * t,
                    blinkCue: a.blinkCue + (b.blinkCue - a.blinkCue) * t)
    }

    var sealPressure: Float { Self.ramp(contacts[0], 0.37, 0.74) }

    func contacts(sealCorrection: Float, count: Int) -> SIMD8<Float> {
        guard count > 0 else { return .zero }
        var weights = contacts
        if count == 3 {
            // Original packs have a single teeth-parted pose.
            weights[2] += weights[3] + weights[4] + weights[5]
            weights[3] = 0
            weights[4] = 0
            weights[5] = 0
        }
        if sealCorrection > 0 && weights[0] > 0 {
            let seal = Self.ramp(weights[0], 0.04, 0.41) * (1 - Self.ramp(open, 0, 0.32))
            weights[0] += max(0, 1 - weights.sum()) * seal * sealCorrection
        }
        return weights
    }

    static func ramp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
        let t = min(1, max(0, (x - lo) / (hi - lo)))
        return t * t * (3 - 2 * t)
    }

    private struct VisemePart {
        let text: Substring
        let chars: [Character]
        /// Maps each original letter boundary `0...origCount` to `0...chars.count`.
        /// Empty when the clause has no Latin letters (identity mapping).
        let origToViseme: [Int]
    }

    private struct AlignedSegment {
        let partIndex: Int
        let visemeOffset: Int
        let text: Substring
        let chars: [Character]
        let span: Range<Int>
    }

    /// Expand times (`15:30`), decimals (`3.5`), percentages (`25%`) and integers
    /// into spoken words before clause splitting so digits neither vanish from the
    /// character budget nor split clauses at `:` / `.` / `,`.
    private static func expandNumbers(_ text: String) -> String {
        guard text.contains(where: { $0.isASCII && $0.isNumber }) else { return text }
        var cyr = 0, lat = 0
        for s in text.unicodeScalars {
            if (0x0400...0x052F).contains(s.value) { cyr += 1 }
            else if (0x0041...0x005A).contains(s.value) || (0x0061...0x007A).contains(s.value) { lat += 1 }
        }
        let isRussian = cyr >= lat
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: isRussian ? "ru_RU" : "en_US")
        let zeroWord = formatter.string(from: 0) ?? (isRussian ? "ноль" : "zero")
        let percentWord = isRussian ? "процентов" : "percent"

        func spell(_ digits: String) -> String {
            if digits.count <= 12, let value = Int64(digits),
               let words = formatter.string(from: NSNumber(value: value)) {
                return words
            }
            return digits.compactMap { ch -> String? in
                guard let d = ch.wholeNumberValue else { return nil }
                return formatter.string(from: NSNumber(value: d))
            }.joined(separator: " ")
        }

        let chars = Array(text)
        var out = ""
        out.reserveCapacity(text.count + 32)
        var i = 0
        func appendSpoken(_ phrase: String, nextIndex: Int) {
            if out.last?.isLetter == true { out.append(" ") }
            out.append(phrase)
            if nextIndex < chars.count && chars[nextIndex].isLetter { out.append(" ") }
        }

        while i < chars.count {
            guard chars[i].isASCII && chars[i].isNumber else {
                out.append(chars[i])
                i += 1
                continue
            }
            var j = i
            while j < chars.count && chars[j].isASCII && chars[j].isNumber { j += 1 }
            let num = String(chars[i..<j])

            if num.count <= 2, i == 0 || chars[i - 1] != ":",
               j + 2 < chars.count, chars[j] == ":",
               chars[j + 1].isASCII && chars[j + 1].isNumber,
               chars[j + 2].isASCII && chars[j + 2].isNumber,
               j + 3 == chars.count || !(chars[j + 3].isASCII && chars[j + 3].isNumber) {
                let minStr = String(chars[(j + 1)...(j + 2)])
                let spoken: String
                if minStr == "00" {
                    spoken = isRussian ? "\(spell(num)) \(zeroWord) \(zeroWord)" : "\(spell(num)) hundred"
                } else if minStr.first == "0" {
                    spoken = "\(spell(num)) \(isRussian ? zeroWord : "oh") \(spell(String(minStr.last!)))"
                } else {
                    spoken = "\(spell(num)) \(spell(minStr))"
                }
                appendSpoken(spoken, nextIndex: j + 3)
                i = j + 3
                continue
            }

            if j + 1 < chars.count, chars[j] == "." || chars[j] == ",",
               chars[j + 1].isASCII && chars[j + 1].isNumber {
                var k = j + 1
                while k < chars.count && chars[k].isASCII && chars[k].isNumber { k += 1 }
                let frac = String(chars[(j + 1)..<k])
                var spoken = "\(spell(num)) \(isRussian ? "и" : "point") \(spell(frac))"
                if k < chars.count && chars[k] == "%" {
                    spoken += " \(percentWord)"
                    k += 1
                }
                appendSpoken(spoken, nextIndex: k)
                i = k
                continue
            }

            if j < chars.count && chars[j] == "%" {
                appendSpoken("\(spell(num)) \(percentWord)", nextIndex: j + 1)
                i = j + 1
                continue
            }

            appendSpoken(spell(num), nextIndex: j)
            i = j
        }
        return out
    }

    /// Map Latin letters and common English digraphs onto the Cyrillic articulatory
    /// alphabet used by the lip-shape rules, keeping pure-Cyrillic clauses allocation-free.
    private static func transcribeVisemes(_ part: Substring) -> VisemePart {
        let hasLatin = part.unicodeScalars.contains { $0.value >= 0x61 && $0.value <= 0x7A }
        guard hasLatin else {
            return VisemePart(text: part, chars: Array(part.filter(\.isLetter)), origToViseme: [])
        }
        let enVowels: Set<Character> = ["a", "e", "i", "o", "u", "y"]
        var mappedWords: [String] = []
        var allChars: [Character] = []
        var map: [Int] = []

        for word in part.split(whereSeparator: { !$0.isLetter }) {
            let w = Array(word)
            let wordHasLatin = word.unicodeScalars.contains { $0.value >= 0x61 && $0.value <= 0x7A }
            if !wordHasLatin {
                for ch in w {
                    map.append(allChars.count)
                    allChars.append(ch)
                }
                mappedWords.append(String(word))
                continue
            }
            let vowelCount = w.filter { enVowels.contains($0) }.count
            var vWord: [Character] = []
            vWord.reserveCapacity(w.count)
            var k = 0
            while k < w.count {
                let c = w[k]
                let next: Character? = k + 1 < w.count ? w[k + 1] : nil
                let next2: Character? = k + 2 < w.count ? w[k + 2] : nil
                let base = allChars.count + vWord.count

                if c == "t" && next == "c" && next2 == "h" {
                    map.append(contentsOf: [base, base, base])
                    vWord.append("ч")
                    k += 3
                    continue
                }
                if let next {
                    let digraph: [Character]?
                    switch (c, next) {
                    case ("s", "h"): digraph = ["ш"]
                    case ("c", "h"): digraph = ["ч"]
                    case ("z", "h"): digraph = ["ж"]
                    case ("p", "h"): digraph = ["ф"]
                    case ("t", "h"): digraph = ["д"]
                    case ("w", "h"): digraph = ["у"]
                    case ("c", "k"): digraph = ["к"]
                    case ("n", "g"): digraph = ["н"]
                    case ("t", "s"): digraph = ["ц"]
                    case ("o", "o"): digraph = ["у"]
                    case ("e", "e"), ("e", "a"): digraph = ["и"]
                    case ("o", "u"), ("o", "w"), ("o", "a"), ("a", "w"), ("a", "u"), ("o", "i"), ("o", "y"):
                        digraph = ["о"]
                    case ("a", "i"), ("a", "y"): digraph = ["е"]
                    case ("q", "u"): digraph = ["к", "у"]
                    default: digraph = nil
                    }
                    if let digraph {
                        map.append(base)
                        map.append(digraph.count > 1 ? base + 1 : base)
                        vWord.append(contentsOf: digraph)
                        k += 2
                        continue
                    }
                }
                // Silent trailing "e" (e.g. "make", "phone"), but keep it in "the"/"she".
                if c == "e", next == nil, w.count > 2, vowelCount > 1, !enVowels.contains(w[k - 1]) {
                    map.append(base)
                    k += 1
                    continue
                }
                map.append(base)
                switch c {
                case "a": vWord.append("а")
                case "e": vWord.append("е")
                case "i": vWord.append("и")
                case "o": vWord.append("о")
                case "u": vWord.append("у")
                case "y": vWord.append(k == 0 && next.map { enVowels.contains($0) } == true ? "й" : "и")
                case "m": vWord.append("м")
                case "p": vWord.append("п")
                case "b": vWord.append("б")
                case "v": vWord.append("в")
                case "f": vWord.append("ф")
                case "w": vWord.append("у")
                case "s": vWord.append("с")
                case "z": vWord.append("з")
                case "c": vWord.append(next == "e" || next == "i" || next == "y" ? "с" : "к")
                case "j": vWord.append("ж")
                case "g": vWord.append(next == "e" || next == "i" || next == "y" ? "ж" : "к")
                case "t": vWord.append("т")
                case "d": vWord.append("д")
                case "n": vWord.append("н")
                case "l": vWord.append("л")
                case "r": vWord.append("р")
                case "x": vWord.append(contentsOf: ["к", "с"])
                case "k", "q", "h": vWord.append("к")
                default: vWord.append(c)
                }
                k += 1
            }
            if vWord.isEmpty { vWord.append("е") }
            allChars.append(contentsOf: vWord)
            mappedWords.append(String(vWord))
        }
        map.append(allChars.count)
        let joined = mappedWords.joined(separator: " ")
        return VisemePart(text: joined[...], chars: allChars, origToViseme: map)
    }

    /// Monotonic segment DP matching text clauses to voiced spans with 1:N and N:1
    /// merges, so an extra breath pause or a skipped comma never discards consonants.
    private static func alignParts(_ visemes: [VisemePart], parts: [Substring], spans: [Range<Int>],
                                   level: [Float]) -> (segments: [AlignedSegment], partSpans: [Range<Int>]) {
        let m = visemes.count, k = spans.count
        guard m > 0, k > 0 else { return ([], []) }

        var cPref = [Int](repeating: 0, count: m + 1)
        for i in 0..<m { cPref[i + 1] = cPref[i] + max(1, visemes[i].chars.count) }
        var fPref = [Int](repeating: 0, count: k + 1)
        for j in 0..<k { fPref[j + 1] = fPref[j] + spans[j].count }
        let framesPerChar = Float(max(1, fPref[k])) / Float(max(1, cPref[m]))
        let stops: [Character?] = parts.map { $0.endIndex < $0.base.endIndex ? $0.base[$0.endIndex] : nil }

        let cols = k + 1
        var dp = [Float](repeating: .infinity, count: (m + 1) * cols)
        var prevI = [Int](repeating: -1, count: (m + 1) * cols)
        var prevJ = [Int](repeating: -1, count: (m + 1) * cols)
        dp[0] = 0

        let maxPartMerge = max(10, m - k + 2)
        let maxSpanMerge = max(10, k - m + 2)
        func durationCost(_ chars: Int, _ frames: Int) -> Float {
            let ratio = Float(frames) / max(1, Float(chars) * framesPerChar)
            let d = abs(log(max(0.15, min(6.0, ratio))))
            return d * d * 2.5 + d * 0.35
        }

        for i in 0..<m {
            for j in 0..<k {
                let base = dp[i * cols + j]
                guard base.isFinite else { continue }
                let sLimit = min(maxSpanMerge, k - j)
                var gapPen: Float = 0
                for s in 1...sLimit {
                    if s > 1 {
                        let gap = spans[j + s - 1].lowerBound - spans[j + s - 2].upperBound
                        gapPen += 0.16 + 0.016 * Float(gap)
                    }
                    let cand = base + durationCost(cPref[i + 1] - cPref[i], fPref[j + s] - fPref[j]) + gapPen
                    let idx = (i + 1) * cols + (j + s)
                    if cand < dp[idx] {
                        dp[idx] = cand
                        prevI[idx] = i
                        prevJ[idx] = j
                    }
                }
                let pLimit = min(maxPartMerge, m - i)
                if pLimit >= 2 {
                    var stopPen: Float = 0
                    for p in 2...pLimit {
                        let major = stops[i + p - 2].map { ".!?…\n".contains($0) } ?? false
                        stopPen += major ? 0.55 : 0.22
                        let cand = base + durationCost(cPref[i + p] - cPref[i], fPref[j + 1] - fPref[j]) + stopPen
                        let idx = (i + p) * cols + (j + 1)
                        if cand < dp[idx] {
                            dp[idx] = cand
                            prevI[idx] = i
                            prevJ[idx] = j
                        }
                    }
                }
            }
        }

        var blocks: [(Range<Int>, Range<Int>)] = []
        var ci = m, cj = k
        while ci > 0 && cj > 0 {
            let idx = ci * cols + cj
            let pi = prevI[idx], pj = prevJ[idx]
            guard pi >= 0, pj >= 0 else { break }
            blocks.append((pi..<ci, pj..<cj))
            ci = pi
            cj = pj
        }
        blocks.reverse()

        var segments: [AlignedSegment] = []
        var partSpans = [Range<Int>](repeating: 0..<0, count: m)
        for (pRange, sRange) in blocks {
            if pRange.count == 1 && sRange.count == 1 {
                let p = pRange.lowerBound, s = sRange.lowerBound
                partSpans[p] = spans[s]
                segments.append(AlignedSegment(partIndex: p, visemeOffset: 0,
                                               text: visemes[p].text, chars: visemes[p].chars, span: spans[s]))
            } else if pRange.count == 1 {
                let p = pRange.lowerBound
                let vp = visemes[p]
                let slice = Array(spans[sRange])
                partSpans[p] = slice.first!.lowerBound..<slice.last!.upperBound
                let totalDur = max(1, slice.reduce(0) { $0 + $1.count })
                let words = vp.text.split(whereSeparator: { !$0.isLetter })
                if words.count >= slice.count {
                    var wordCursor = 0, charCursor = 0, durSoFar = 0
                    for (si, sp) in slice.enumerated() {
                        durSoFar += sp.count
                        let remaining = slice.count - si - 1
                        let targetChars = si == slice.count - 1
                            ? vp.chars.count
                            : Int((Float(durSoFar) / Float(totalDur) * Float(vp.chars.count)).rounded())
                        let startWord = wordCursor
                        let startChar = charCursor
                        var acc = charCursor + words[wordCursor].count
                        wordCursor += 1
                        while wordCursor < words.count - remaining &&
                              abs(acc + words[wordCursor].count - targetChars) <= abs(acc - targetChars) {
                            acc += words[wordCursor].count
                            wordCursor += 1
                        }
                        charCursor = acc
                        let subText = words[startWord].startIndex..<words[wordCursor - 1].endIndex
                        segments.append(AlignedSegment(
                            partIndex: p,
                            visemeOffset: startChar,
                            text: vp.text[subText],
                            chars: Array(vp.chars[startChar..<charCursor]),
                            span: sp
                        ))
                    }
                } else if vp.chars.count >= slice.count {
                    var charCursor = 0, durSoFar = 0
                    for (si, sp) in slice.enumerated() {
                        durSoFar += sp.count
                        let remaining = slice.count - si - 1
                        let endChar = si == slice.count - 1
                            ? vp.chars.count
                            : min(vp.chars.count - remaining,
                                  max(charCursor + 1, Int((Float(durSoFar) / Float(totalDur) * Float(vp.chars.count)).rounded())))
                        let sub = Array(vp.chars[charCursor..<endChar])
                        segments.append(AlignedSegment(
                            partIndex: p,
                            visemeOffset: charCursor,
                            text: String(sub)[...],
                            chars: sub,
                            span: sp
                        ))
                        charCursor = endChar
                    }
                } else if let longest = slice.max(by: { $0.count < $1.count }) {
                    segments.append(AlignedSegment(partIndex: p, visemeOffset: 0,
                                                   text: vp.text, chars: vp.chars, span: longest))
                }
            } else {
                let sp = spans[sRange.lowerBound]
                let totalW = max(1, pRange.reduce(0) { $0 + max(1, visemes[$1].chars.count) })
                var frameCursor = sp.lowerBound, wSoFar = 0
                for (pi, p) in pRange.enumerated() {
                    wSoFar += max(1, visemes[p].chars.count)
                    let remaining = pRange.count - pi - 1
                    let endFrame: Int
                    if pi == pRange.count - 1 {
                        endFrame = sp.upperBound
                    } else {
                        let expected = sp.lowerBound + Int((Float(wSoFar) / Float(totalW) * Float(sp.count)).rounded())
                        let lo = max(frameCursor + 1, expected - 4)
                        let hi = min(sp.upperBound - remaining, expected + 4)
                        if lo <= hi {
                            endFrame = (lo...hi).min(by: { level[$0] < level[$1] }) ?? expected
                        } else {
                            endFrame = min(sp.upperBound, max(frameCursor + 1, expected))
                        }
                    }
                    let subSpan = frameCursor..<max(frameCursor, endFrame)
                    partSpans[p] = subSpan
                    segments.append(AlignedSegment(partIndex: p, visemeOffset: 0,
                                                   text: visemes[p].text, chars: visemes[p].chars, span: subSpan))
                    frameCursor = min(sp.upperBound, max(frameCursor, endFrame))
                }
            }
        }
        return (segments, partSpans)
    }

    /// Locate short pauses inside a continuous phrase, then align the noisy
    /// consonants within each word. Interpolate only between acoustic anchors.
    private static func letterClock(_ part: Substring, span: Range<Int>, chars: [Character],
                                    level: [Float], peak: Float, brightness: [Float]) -> [Float] {
        let step = Float(span.count) / Float(chars.count)
        var times = (0...chars.count).map { Float(span.lowerBound) + Float($0) * step }
        var anchors = [0]
        var previous = span.lowerBound
        var letter = 0
        for word in part.split(whereSeparator: { !$0.isLetter }).dropLast() {
            letter += word.count
            let expected = Int(times[letter])
            let reach = min(7, max(2, Int(1.4 * step)))
            let lo = max(previous + 1, expected - reach)
            let hi = min(span.upperBound - 2, expected + reach)
            guard lo <= hi else { continue }
            func cost(_ i: Int) -> Float {
                level[i] / peak + 0.014 * Float(abs(i - expected))
            }
            guard let dip = (lo...hi).min(by: { cost($0) < cost($1) }),
                  level[dip] < peak * 0.085 else { continue }
            previous = dip + 1
            times[letter] = Float(previous)
            anchors.append(letter)
        }
        anchors.append(chars.count)
        func interpolate(_ start: Int, _ end: Int) {
            guard end > start + 1 else { return }
            let stride = (times[end] - times[start]) / Float(end - start)
            for k in (start + 1)..<end { times[k] = times[start] + Float(k - start) * stride }
        }
        for (start, end) in zip(anchors, anchors.dropFirst()) {
            interpolate(start, end)
            var left = start
            for k in start..<end where "сзцшжщч".contains(chars[k]) {
                let expected = Int((times[k] + times[k + 1]) * 0.5)
                let reach = min(9, max(4, Int(1.7 * step)))
                let lo = max(Int(times[left]), expected - reach)
                let hi = min(Int(times[end]) - 1, expected + reach)
                guard lo < hi else { continue }
                func hiss(_ j: Int) -> Bool { brightness[j] > 1 && level[j] > peak * 0.055 }
                guard let center = (lo...hi).filter(hiss).min(by: { abs($0 - expected) < abs($1 - expected) }) else { continue }
                var a = center, b = center
                while a > lo && hiss(a - 1) { a -= 1 }
                while b < hi && hiss(b + 1) { b += 1 }
                guard b > a, k == left || Float(a) > times[left],
                      k + 1 == end || Float(b + 1) < times[end] else { continue }
                if k > left { times[k] = Float(a) }
                if k + 1 < end { times[k + 1] = Float(b + 1) }
                interpolate(left, k)
                left = k + 1
                interpolate(left, end)
            }
        }
        return times
    }

    /// Use the short-term spectrum to tell a voiced nasal closure from a
    /// vowel of the same loudness. A high-frequency fricative needs a small
    /// gap even when its volume is well below the surrounding syllables.
    static func analyze(_ pcm: UnsafeBufferPointer<Float>, rate: Double, text: String,
                        charTimings: [LivePortraitCharTiming]? = nil) -> [Self] {
        guard !pcm.isEmpty, rate > 0 else { return [] }
        let hop = rate / 60, radius = max(1, Int(rate * 0.013))
        let n = Int(ceil(Double(pcm.count) / hop))
        var level = [Float](repeating: 0, count: n)
        var brightness = level, treble = level
        for i in 0..<n {
            let center = Int(Double(i) * hop)
            let lo = max(0, center - radius), hi = min(pcm.count, center + radius)
            var power: Float = 0, high: Float = 0, air: Float = 0
            var last = pcm[lo], diff: Float = 0
            for j in lo..<hi {
                let v = pcm[j], d = v - last
                power += v * v
                high += d * d
                if j > lo + 1 { air += (d - diff) * (d - diff) }
                last = v
                diff = d
            }
            level[i] = sqrt(power / Float(hi - lo))
            brightness[i] = sqrt(high / max(1e-9, power)) * Float(rate / 16000)
            treble[i] = sqrt(air / max(1e-9, high)) * Float(rate / 16000)
        }
        let voiced = level.filter { $0 > 0.003 }.sorted()
        guard !voiced.isEmpty else { return [Self](repeating: Self(), count: n) }
        let peak = max(0.012, voiced[voiced.count * 9 / 10])
        var poses = [Self](repeating: Self(), count: n)
        for i in 0..<n {
            let loud = level[i] / peak
            let bright = brightness[i]
            let voice = ramp(loud, 0.035, 0.24)
            let vowel = ramp(bright, 0.098, 0.215)
            let hiss = ramp(bright, 0.46, 1.1)
            let wide = ramp(treble[i], 0.52, 1.18)
            let jaw = (0.26 + 0.49 * ramp(loud, 0.06, 0.94)) * (0.30 + 0.70 * vowel)
            poses[i].open = voice * jaw * (1 - hiss) + 0.26 * hiss * ramp(loud, 0.035, 0.14)
            poses[i].shape = wide - (1 - wide) * (1 - ramp(bright, 0.155, 0.278))
        }
        let delimiters = ",.!?;:…\n"
        let expanded: String
        var partLetterTimings: [[LivePortraitCharTiming]]? = nil
        if let timings = charTimings, !timings.isEmpty {
            // ElevenLabs normalized_alignment already expands numbers into words.
            var buf = ""
            buf.reserveCapacity(timings.count)
            var grouped: [[LivePortraitCharTiming]] = []
            var current: [LivePortraitCharTiming] = []
            for t in timings {
                for ch in String(t.character).lowercased() {
                    buf.append(ch)
                    if delimiters.contains(ch) {
                        if !current.isEmpty {
                            grouped.append(current)
                            current.removeAll(keepingCapacity: true)
                        }
                    } else if ch.isLetter {
                        current.append(t)
                    }
                }
            }
            if !current.isEmpty { grouped.append(current) }
            expanded = buf
            partLetterTimings = grouped
        } else {
            // Expand digits into words before splitting so times/decimals do not break clauses,
            // then align clauses to voiced spans via segment DP instead of all-or-nothing equality.
            expanded = expandNumbers(text.lowercased())
        }
        let parts = expanded.split { delimiters.contains($0) }.filter { $0.contains(where: \.isLetter) }
        let visemes = parts.map(transcribeVisemes)
        var spans: [Range<Int>] = []
        for i in 0..<n where level[i] > peak * 0.065 {
            if let last = spans.last, i - last.upperBound < 7 {
                spans[spans.count - 1] = last.lowerBound..<(i + 1)
            } else { spans.append(i..<(i + 1)) }
        }
        var seal = [Float](repeating: 0, count: n)
        // The mouth starts forming a consonant just before its acoustic landmark.
        // Keep its contour independent of the amplitude-driven vowel track.
        func gesture(_ sound: LivePortraitConsonant, at center: Int, radius: Int, strength: Float) {
            let index = sound.rawValue
            // In a pause the lips have time to prepare a stop. Keep its release
            // on the audio clock and leave short voiced transitions intact.
            let prepare = sound == .bilabial && center >= 6 && level[center - 4] < peak * 0.065
            let approach = prepare ? radius + 2 : radius
            for j in max(0, center - approach)...min(n - 1, center + radius) {
                let envelope = 1 - ramp(Float(abs(j - center)), 0, Float(j < center ? approach : radius))
                poses[j].contacts[index] = max(poses[j].contacts[index], strength * envelope)
            }
        }
        var fricatives = [LivePortraitConsonant](repeating: .sibilant, count: n)
        var clocks = [[Float]](repeating: [], count: parts.count)
        let vowels = "аеёиоуыэюя"
        let partHasVowel = visemes.map { $0.chars.contains { vowels.contains($0) } }
        let segments: [AlignedSegment]
        let partSpans: [Range<Int>]
        let segmentTimes: [[Float]]?
        if let grouped = partLetterTimings, grouped.count == parts.count {
            let maxFrame = Float(n)
            func toFrame(_ sec: Double) -> Float {
                sec.isFinite ? min(maxFrame, max(0, Float(sec * 60.0))) : 0
            }
            var timedSegments: [AlignedSegment] = []
            var timedSpans = [Range<Int>](repeating: 0..<0, count: parts.count)
            var timedClocks: [[Float]] = []
            for i in parts.indices {
                let vp = visemes[i]
                let vCount = vp.chars.count
                let origCount = parts[i].filter(\.isLetter).count
                let lt = grouped[i]
                guard origCount > 0, vCount > 0, !lt.isEmpty else { continue }
                var origTimes = [Float](repeating: 0, count: origCount + 1)
                for k in 0..<origCount {
                    let src = lt.count == origCount ? k : min(lt.count - 1, k * lt.count / origCount)
                    origTimes[k] = toFrame(lt[src].startSec)
                }
                origTimes[origCount] = toFrame(lt[lt.count - 1].endSec)
                for k in 0..<origCount {
                    origTimes[k + 1] = max(origTimes[k], origTimes[k + 1])
                }
                let vTimes: [Float]
                if vp.origToViseme.isEmpty {
                    vTimes = origTimes
                } else {
                    var mapped = [Float](repeating: -1, count: vCount + 1)
                    let map = vp.origToViseme
                    for k in 0...min(origCount, map.count - 1) {
                        let vi = min(vCount, map[k])
                        if mapped[vi] < 0 { mapped[vi] = origTimes[k] }
                    }
                    if mapped[0] < 0 { mapped[0] = origTimes[0] }
                    mapped[vCount] = origTimes[origCount]
                    var left = 0
                    for vi in 1...vCount where mapped[vi] >= 0 {
                        if vi > left + 1 {
                            let stepT = (mapped[vi] - mapped[left]) / Float(vi - left)
                            for m in (left + 1)..<vi { mapped[m] = mapped[left] + Float(m - left) * stepT }
                        }
                        left = vi
                    }
                    for vi in 0..<vCount { mapped[vi + 1] = max(mapped[vi], mapped[vi + 1]) }
                    vTimes = mapped
                }
                if partHasVowel[i] { clocks[i] = origTimes }
                let loFrame = max(0, min(n, Int(vTimes[0])))
                let hiFrame = max(loFrame, min(n, Int(vTimes[vCount].rounded(.up))))
                let span = loFrame..<hiFrame
                timedSpans[i] = span
                timedSegments.append(AlignedSegment(partIndex: i, visemeOffset: 0, text: vp.text, chars: vp.chars, span: span))
                timedClocks.append(vTimes)
            }
            segments = timedSegments
            partSpans = timedSpans
            segmentTimes = timedClocks
        } else {
            (segments, partSpans) = alignParts(visemes, parts: parts, spans: spans, level: level)
            segmentTimes = nil
        }
        var visemeClocks = segmentTimes == nil
            ? visemes.map { [Float](repeating: -1, count: $0.chars.count + 1) }
            : []
        for (segIdx, seg) in segments.enumerated() {
            let part = seg.text
            let span = seg.span
            let chars = seg.chars
            guard !chars.isEmpty, !span.isEmpty, partHasVowel[seg.partIndex] else { continue }
            let step = Float(span.count) / Float(chars.count)
            let times: [Float]
            if let precomputed = segmentTimes {
                times = precomputed[segIdx]
            } else {
                times = letterClock(part, span: span, chars: chars, level: level, peak: peak, brightness: brightness)
                for tIdx in 0...chars.count {
                    let dst = seg.visemeOffset + tIdx
                    if dst < visemeClocks[seg.partIndex].count {
                        visemeClocks[seg.partIndex][dst] = times[tIdx]
                    }
                }
            }
                var k = 0
                for i in span {
                    while k + 1 < chars.count && Float(i) >= times[k + 1] { k += 1 }
                    let progress = (Float(i) - times[k]) / max(0.001, times[k + 1] - times[k])
                    // Carry a rounded vowel into the next consonant. Anticipating
                    // the next vowel too early shortens the У in УЛЫ.
                    let next = min(chars.count - 1, k + 1)
                    let round = "оуёю"
                    let followsRound = k > 0 && round.contains(chars[k - 1])
                    var letter = chars[k]
                    if !vowels.contains(letter) && letter != "й" {
                        if followsRound && !"мпб".contains(letter) && progress < 0.52 {
                            letter = chars[k - 1]
                        } else if vowels.contains(chars[next]) {
                            letter = chars[next]
                        }
                    }
                    let energy = ramp(level[i] / peak, 0.06, 0.68)
                    if round.contains(letter) {
                        poses[i].shape = -1
                        if "ую".contains(letter) {
                            poses[i].open = max(0.44 * energy, min(0.49, poses[i].open))
                        } else {
                            poses[i].open = max(poses[i].open, 0.61 * energy)
                        }
                    } else if letter == "й" {
                        // A glide releases the rounding while the jaw closes.
                        poses[i].shape = 0.72
                        poses[i].open = min(poses[i].open, 0.31 * energy)
                    } else if "иеыэ".contains(letter) {
                        // И spreads the corners. Ы releases them, while Е and Э
                        // use progressively more jaw and less lateral tension.
                        let spread: Float
                        switch letter {
                        case "и": spread = 0.81
                        case "ы": spread = 0.26
                        case "э": spread = 0.38
                        default: spread = 0.56
                        }
                        poses[i].shape = spread
                        let lift = ramp(level[i] / peak, 0.08, 0.74)
                        let cap = (0.66 - 0.15 * spread) * (0.52 + 0.48 * energy)
                        // With less spread the renderer moves from the wide
                        // strip to the deeper open strip. Keep the same jaw
                        // excursion as the corners relax on Ы and Э.
                        let depth = 1 - 0.15 * (1 - ramp(spread, 0, 0.8))
                        poses[i].open = depth * min(cap, max(poses[i].open, 0.44 * lift))
                    } else if "ая".contains(letter) {
                        poses[i].shape *= 0.12
                    }
                }
                for k in chars.indices {
                    let c = chars[k]
                    let estimate = times[k] + 0.36 * (times[k + 1] - times[k])
                    let guess = min(span.upperBound - 1, Int(estimate))
                    let reach = min(6, max(2, Int(max(step, times[k + 1] - times[k]) * 0.9)))
                    let lo = max(span.lowerBound, guess - reach)
                    let hi = min(span.upperBound - 1, guess + reach)
                    if "цшжщч".contains(c) {
                        let sound: LivePortraitConsonant = c == "ц" ? .affricate : .postalveolar
                        let start = max(span.lowerBound, Int(times[k]))
                        let end = min(span.upperBound, Int(times[k + 1].rounded(.up)))
                        for j in start..<end { fricatives[j] = sound }
                        // Form the constriction before the noise, including
                        // weak consonants which never cross the hiss threshold.
                        let target = sound == .affricate ? start : guess
                        gesture(sound, at: max(0, target - 1), radius: 4, strength: 0.64)
                        continue
                    }
                    if "вф".contains(c) {
                        // Find a voiced dip or the release of a preceding hiss.
                        let release = Int(times[k]) - 1
                        if k > 0, "сзцшжщч".contains(chars[k - 1]), release >= span.lowerBound,
                           brightness[release] > 1 {
                            gesture(.labiodental, at: release, radius: 4, strength: 0.92)
                            continue
                        }
                        // Between vowels the lower lip is already curling in
                        // before contact. Keep its peak on the local voiced dip.
                        let betweenVowels = c == "в" && k > 0 && k + 1 < chars.count
                            && vowels.contains(chars[k - 1]) && vowels.contains(chars[k + 1])
                        let candidates = (lo...hi).filter { level[$0] > peak * 0.09 && brightness[$0] < 0.9 }
                        let penalty: Float = betweenVowels ? 0.022 : 0.055
                        func dip(_ j: Int) -> Float {
                            level[j] / peak + penalty * Float(abs(j - guess))
                        }
                        if let j = candidates.min(by: { dip($0) < dip($1) }) {
                            // Only widen the gesture if the recording has a
                            // trough between two voiced flanks, not at a pause.
                            if betweenVowels, j > lo, j < hi,
                               level[lo..<j].max()! > 1.15 * level[j],
                               level[(j + 1)...hi].max()! > 1.15 * level[j] {
                                gesture(.labiodental, at: j, radius: min(6, reach + 2), strength: 0.78)
                            } else {
                                gesture(.labiodental, at: max(0, j - 1), radius: 4, strength: 0.90)
                            }
                        }
                        continue
                    }
                    if "тд".contains(c), k > 0, k == chars.count - 1 {
                        // A quiet final release can fall below the voiced span.
                        // Keep the lips parted through it without a second opening.
                        let end = span.upperBound
                        let limit = min(n, end + 7)
                        if let burst = (end..<limit).first(where: {
                            brightness[$0] > 1 && level[$0] > peak * 0.018
                        }), level[end..<burst].allSatisfy({ $0 < peak * 0.065 }) {
                            gesture(.dental, at: max(0, burst - 2), radius: 4, strength: 0.48)
                            let start = max(span.lowerBound, end - 4)
                            let finish = min(n, burst + 7)
                            for j in start..<finish {
                                let gap = 1 - ramp(Float(j - start), 0, Float(finish - start))
                                poses[j].open = max(poses[j].open, 0.32 * gap)
                            }
                        }
                        continue
                    }
                    if "тднл".contains(c) {
                        // The tongue stops the airflow, not the lips. Preserve
                        // rounding on the way into О/У and on sonorants.
                        let sonorant = "нл".contains(c)
                        var target = guess
                        if !sonorant {
                            // A voiced Д can have no silent gap. Prefer the
                            // local dip just before the next vowel attacks.
                            let stop = min(hi, guess + 1)
                            func cost(_ j: Int) -> Float {
                                level[j] / peak + 0.045 * Float(abs(j - guess))
                            }
                            if let dip = (lo...stop).min(by: { cost($0) < cost($1) }) { target = dip }
                        }
                        let round = k + 1 < chars.count && "оуёю".contains(chars[k + 1])
                        let strength: Float = sonorant ? 0.34 : (round ? 0.48 : 0.71)
                        gesture(.dental, at: max(0, target - 1), radius: 4, strength: strength)
                        continue
                    }
                    guard "мпб".contains(c) else { continue }
                    if k == 0 && span.lowerBound > 2 {
                        // The stop has already released at voice onset. Looking
                        // for a second seal here can suppress the following Р or Л.
                        gesture(.bilabial, at: span.lowerBound - 2, radius: 4, strength: 0.72)
                        if c == "п" {
                            for j in (span.lowerBound - 3)..<span.lowerBound { seal[j] = 1 }
                            continue
                        }
                    }
                    func cost(_ j: Int) -> Float {
                        min(brightness[j], level[j] / peak) + 0.005 * Float(abs(j - guess))
                    }
                    guard let contact = (lo...hi).min(by: { cost($0) < cost($1) }),
                          cost(contact) < 0.15 else { continue }
                    gesture(.bilabial, at: max(0, contact - 1), radius: 4, strength: c == "м" ? 0.55 : 0.82)
                    for j in max(lo, contact - 4)...min(hi, contact + 4) {
                        let near = 1 - ramp(Float(abs(j - contact)), 1, 2.6)
                        let quiet = 1 - ramp(min(brightness[j], level[j] / peak), 0.12, 0.19)
                        seal[j] = max(seal[j], max(near, quiet * (j < guess + 3 ? 1 : 0)))
                        poses[j].open *= 1 - seal[j]
                    }
                }
        }
        if segmentTimes == nil {
            for i in visemes.indices where partHasVowel[i] {
                let vc = visemeClocks[i]
                guard !vc.isEmpty, vc.allSatisfy({ $0 >= 0 }) else { continue }
                if visemes[i].origToViseme.isEmpty {
                    clocks[i] = vc
                } else {
                    clocks[i] = visemes[i].origToViseme.map { vc[min($0, vc.count - 1)] }
                }
            }
        }

        // A sustained hiss is one gesture. Repeating a full-strength pose
        // for every noisy frame pins the lips until the next vowel.
        func isHiss(_ i: Int) -> Bool {
            brightness[i] > 0.85 && level[i] > peak * 0.055
        }
        var cursor = 0
        while cursor < n {
            guard isHiss(cursor) else { cursor += 1; continue }
            let start = cursor
            while cursor < n && isHiss(cursor) { cursor += 1 }
            let count = cursor - start
            guard count >= 2 else { continue }
            // Short bursts (e.g. Ц before В) keep their acoustic timing.
            // On a longer С, keep the tooth gap but let the corners and
            // lower lip approach the following vowel or relax into silence.
            let sustained = ramp(Float(count), 3, 6)
            let before = max(0, start - 1), after = min(n - 1, cursor + 1)
            let lead = start > 0 ? ramp(level[before] / peak, 0.08, 0.38) : 0
            let follow = cursor < n ? ramp(level[after] / peak, 0.08, 0.38) : 0
            let from = poses[before].shape * lead
            let to = poses[after].shape * follow
            for i in start..<cursor {
                let phase = Float(i - start) / Float(count - 1)
                let attack = ramp(phase, 0, 0.36)
                let release = ramp(phase, 0.32, 1)
                let pressure = 1 - sustained * (0.23 * (1 - attack) + 0.56 * release)
                let energy = ramp(level[i] / peak, 0.055, 0.17)
                let strength = ramp(brightness[i], 0.85, 1.85) * energy
                let sound = fricatives[i]
                let hiss = 0.85 * strength * pressure
                if sound == .affricate {
                    let spread = ramp(phase, 0.05, 0.82)
                    gesture(.affricate, at: max(0, i - 1), radius: 3, strength: hiss * (1 - spread))
                    gesture(.sibilant, at: max(0, i - 1), radius: 3, strength: hiss * spread)
                } else {
                    gesture(sound, at: max(0, i - 1), radius: 3, strength: hiss)
                }
                let contour = from + (to - from) * ramp(phase, 0, 1)
                let gap = 0.28 + 0.10 * (1 - attack) + (0.17 * follow - 0.07) * release
                poses[i].shape += (contour - poses[i].shape) * sustained
                poses[i].open += (gap - poses[i].open) * (sustained * energy)
            }
        }

        // Separate time scales for lip contact, vowel shaping and the neck.
        // Look one frame ahead because the lips begin moving before voicing.
        var track = poses
        for i in 0..<n {
            var jaw: Float = 0, shape: Float = 0, weight: Float = 0
            var contour: Float = 0
            for j in max(0, i - 4)...min(n - 1, i + 6) {
                let distance = abs(i + 1 - j)
                let w = Float(6 - distance) * poses[j].open
                shape += w * poses[j].shape
                contour += w * abs(poses[j].shape)
                weight += w
                if distance < 4 { jaw += Float(4 - distance) * poses[j].open / 16 }
            }
            let central = poses[min(n - 1, i + 1)].open
            track[i].open = min(jaw, central + 0.09) * ramp(jaw, 0.018, 0.105)
            track[i].open *= 1 - seal[min(n - 1, i + 1)]
            let total = max(0.01, weight)
            track[i].shape = shape / total
            // Normalise overlapping contacts so the portrait weights stay convex.
            let contact = poses[i].contacts
            track[i].contacts = contact / max(1, contact.sum())
            // Opposite lip shapes cancel on the signed axis. Passing through
            // zero must not turn a rounded-to-spread glide into an open А.
            let crossing = (contour - abs(shape)) / total
            let excess = max(0, track[i].open - 0.28)
            track[i].open -= excess * 0.78 * ramp(crossing, 0.08, 0.78)
        }

        // The jaw carries through short dental and fricative clusters, even
        // when airflow stops. Approach the contact aperture before the lips
        // change shape so the teeth stay aligned during the crossfade.
        let contacts = track.map(\.contacts)
        for i in track.indices {
            var pressure = SIMD8<Float>.zero
            var gap: Float = 0
            for j in max(0, i - 4)...min(n - 1, i + 4) {
                let distance = abs(j - i)
                let c = contacts[j]
                if distance <= 2 {
                    let weight: Float = distance == 0 ? 8 : (distance == 1 ? 4 : 1)
                    pressure += c * (weight / 18)
                }
                let front = 0.27 * c[1] + 0.38 * c[2]
                let aperture = front + 0.34 * c[3] + 0.28 * c[4] + 0.24 * c[5]
                gap = max(gap, aperture * (1 - ramp(Float(distance), 0, 5)))
            }
            // A broad dental pose blended over an open rounded vowel
            // duplicates the corners. Release it as the jaw drops.
            pressure[LivePortraitConsonant.dental.rawValue] *= 1 - ramp(track[i].open, 0.27, 0.51)
            track[i].contacts = pressure
            if pressure[0] == 0 && seal[min(n - 1, i + 1)] == 0 {
                // The incisor gap narrows before a hiss. Let the jaw start
                // closing while the vowel is still audible.
                let upcoming = contacts[min(n - 1, i + 3)]
                let hiss = upcoming[2] + upcoming[3] + upcoming[5]
                let excess = max(0, track[i].open - 0.41)
                track[i].open = max(track[i].open - 0.65 * hiss * excess, gap)
            }
        }

        // The whole recording is available. Smooth both sides of a fast
        // transition symmetrically, keeping the exact frames of lip contact.
        func smoothJaw(_ indices: Range<Int>, maxLift: Float) {
            let jaw = track.map(\.open)
            for i in indices where jaw[i] > 0 {
                let near = jaw[max(0, i - 1)] + jaw[min(n - 1, i + 1)]
                let far = jaw[max(0, i - 2)] + jaw[min(n - 1, i + 2)]
                let smooth = (6 * jaw[i] + 4 * near + far) / 16
                track[i].open = min(smooth, jaw[i] + maxLift)
            }
        }
        smoothJaw(track.indices, maxLift: 0.045)
        // Ease into and out of brief closures on the audio clock. Limit
        // neighbouring frames instead of moving the point of lip contact.
        // Accelerate away from a seal and decelerate into the next one.
        // A fixed speed limit alone turns short vowels into triangular pulses.
        func limit(_ neighbour: Float) -> Float {
            neighbour + 0.11 + 0.04 * ramp(neighbour, 0, 0.18)
        }
        for i in track.indices.dropFirst() {
            track[i].open = min(track[i].open, limit(track[i - 1].open))
        }
        for i in track.indices.dropLast().reversed() {
            track[i].open = min(track[i].open, limit(track[i + 1].open))
        }
        // Round the corners introduced by the speed limit without lifting
        // closed lips or changing the start and end of the recording.
        smoothJaw(track.indices.dropFirst().dropLast(), maxLift: 0.025)
        coarticulate(&track)
        // The chin trails the lips by one frame. The corners anticipate a
        // vowel through a consonant, even while the lips themselves touch.
        for i in track.indices {
            var chin: Float = 0, corners: Float = 0
            for j in max(0, i - 7)...min(n - 1, i + 7) {
                let pose = track[j]
                let tension = pose.shape * ramp(pose.open, 0, 0.34)
                corners += tension * Float(7 - min(7, abs(j - i - 1))) / 49
                chin += pose.open * Float(7 - min(7, abs(j - i + 1))) / 49
            }
            track[i].support = SIMD2(chin, corners)
        }
        animateHead(&track, spans: spans, level: level, peak: peak, pcm: pcm, rate: rate)
        animateExpression(&track, spans: spans, parts: parts, partSpans: partSpans, clocks: clocks, level: level, peak: peak)
        return track
    }

    /// Ease rapid consonant changes on the recorded timeline, without
    /// delaying playback. Preserve the original bilabial seal and its timing.
    private static func coarticulate(_ track: inout [Self]) {
        let input = track
        for i in input.indices {
            var blended = SIMD8<Float>.zero
            var curl: Float = 0, tension: Float = 0
            var travel: Float = 0, closure: Float = 0
            for offset in -3...3 {
                let pose = input[min(input.count - 1, max(0, i + offset))]
                let c = pose.contacts
                // Smooth after the dental release gate, which can otherwise
                // drop most of a consonant in a single 60 Hz frame.
                let w = Float(4 - abs(offset)) / 16
                blended += c * w
                // Near closure the baked smoothstep moves the lip roughly
                // quadratically. Average visible travel, not the slice index.
                let jawWeight = Float(3 - abs(offset)) / 9
                travel += jawWeight * pose.open * pose.open * (1 - c[0])
                closure = max(closure, c[0])
                // Prepare the curl towards В/Ф before contact. Corners
                // linger on the spread of С/Ц while the lower lip turns in.
                let lead = Float(max(0, 3 - abs(offset - 1))) / 9
                let trail = Float(max(0, 3 - abs(offset + 1))) / 9
                curl += lead * c[1]
                tension += trail * (c[2] + 0.72 * c[5] - 0.75 * c[3] - 0.62 * c[1])
            }
            let current = input[i]
            let seal = current.contacts[0]
            var weights = current.contacts + (blended - current.contacts) * 0.58
            weights[0] = 0
            // Never introduce teeth into a closed М/Б/П from its neighbours.
            let release = ramp(current.open, 0, 0.16)
            let existing = current.contacts.sum() - seal
            let allowance = 1 - ramp(closure, 0.08, 0.45) * (1 - release)
            let budget = min(1 - seal, max(existing, allowance))
            if weights.sum() > budget { weights *= budget / weights.sum() }
            weights[0] = seal
            track[i].contacts = weights
            track[i].lipTension = SIMD2(curl, tension) * (1 - seal)

            // Undo the seal contribution only where a vowel is visible.
            // Bound the inverse near a stop and leave closed frames untouched.
            // Carry the release through a short vowel between two stops.
            let left = input[max(0, i - 5)].contacts[0]
            let right = input[min(input.count - 1, i + 5)].contacts[0]
            let nearby = ramp(max(closure, 0.75 * max(left, right)), 0.04, 0.50)
            let visible = ramp(current.open, 0.08, 0.23)
            let target = sqrt(travel / max(0.35, 1 - seal))
            // Give a held seal time to settle. A neighbouring vowel
            // should not pry it back open just before or after contact.
            let held = input[max(0, i - 3)].open == 0 || input[min(input.count - 1, i + 3)].open == 0
            let change = min(held ? 0 : 0.06, max(-0.08, target - current.open))
            track[i].open += change * (0.70 * nearby * visible)
        }
    }

    /// Estimate the fundamental period on occasional voiced windows. A relative
    /// pitch contour is enough here, so average down to about 5 kHz first.
    private static func pitch(_ pcm: UnsafeBufferPointer<Float>, rate: Double, frame: Int) -> Float? {
        let step = max(1, Int((rate / 5500).rounded()))
        let hz = rate / Double(step)
        let mid = Int(Double(frame) * rate / 60)
        let radius = Int(rate * 0.020)
        let first = max(0, mid - radius), end = min(pcm.count, mid + radius)
        let count = (end - first) / step
        let shortest = max(1, Int(hz / 390))
        let longest = min(count / 2, Int(hz / 78))
        guard longest > shortest else { return nil }
        var wave = [Float](repeating: 0, count: count)
        for j in wave.indices {
            let start = first + j * step
            for k in start..<(start + step) { wave[j] += pcm[k] }
        }
        let mean = wave.reduce(0, +) / Float(count)
        for j in wave.indices { wave[j] -= mean }
        var best: Float = 0.48
        var period = 0
        for lag in shortest...longest {
            var cross: Float = 0, energy: Float = 0
            for j in lag..<count {
                let a = wave[j], b = wave[j - lag]
                cross += a * b
                energy += a * a + b * b
            }
            // Prefer the shortest strong period over its multiples.
            let score = 2 * cross / max(1e-8, energy) - Float(lag) * 0.002
            if score > best { best = score; period = lag }
        }
        return period == 0 ? nil : Float(hz) / Float(period)
    }

    /// Let the head hold a turn across several syllables. The stressed vowel
    /// supplies a short nod, while the intonation controls the longer tilt.
    private static func animateHead(_ track: inout [Self], spans: [Range<Int>], level: [Float],
                                    peak: Float, pcm: UnsafeBufferPointer<Float>, rate: Double) {
        var pitches = [Float](repeating: 0, count: track.count)
        for i in stride(from: 0, to: track.count, by: 4) where level[i] > peak * 0.22 {
            pitches[i] = pitch(pcm, rate: rate, frame: i) ?? 0
        }
        let voiced = pitches.filter { $0 > 0 }.sorted()
        guard !voiced.isEmpty else { return }
        let reference = voiced[voiced.count / 2]
        func prominence(_ i: Int) -> Float {
            min(1.15, level[i] / peak) * (0.32 + track[i].open)
        }
        var previousBeat: Int?
        var previousPitch: Float?
        var posture = [SIMD2<Float>](repeating: .zero, count: track.count)
        for span in spans {
            var start = span.lowerBound
            while start < span.upperBound {
                var end = span.upperBound
                if end - start > 70 {
                    // Split continuous speech at a local valley between vowels.
                    end = ((start + 37)...(start + 55)).min { prominence($0) < prominence($1) }!
                }
                let group = start..<end
                start = end
                let notes = pitches[group].filter { $0 > 0 }
                guard notes.count >= 2, let beat = group.max(by: { prominence($0) < prominence($1) }) else { continue }
                let strength = ramp(prominence(beat), 0.20, 1.04)
                let half = notes.count / 2
                let early = notes.prefix(half).reduce(0, +) / Float(half)
                let late = notes.suffix(half).reduce(0, +) / Float(half)
                let inflection = tanh(3 * log2(late / early))
                let register = tanh(3 * log2((early + late) / (2 * reference)))
                // A pitch reset after a pause changes the turn even if both
                // words have falling intonation. Closely spaced accents share
                // one head movement instead of triggering identical nods.
                let spacing = previousBeat.map { Float(beat - $0) } ?? 100
                let reset = tanh(2 * log2(early / (previousPitch ?? early))) * (1 - ramp(spacing, 60, 100))
                let duration = ramp(Float(group.count), 15, 35)
                let emphasis = strength * (0.45 + 0.55 * ramp(spacing, 16, 43))
                previousBeat = beat
                previousPitch = late
                let turn = (0.66 * inflection + 0.72 * register + 0.52 * reset) * strength
                let roll = (0.48 * register + 0.33 * inflection - 0.24 * reset) * strength
                // Turn first, then let the tilt linger across short pauses.
                // Normalise overlapping gestures instead of summing their angles.
                let onset = group.lowerBound - 12
                let rise = min(24, 11 + Float(group.count) * 0.3)
                for j in max(0, onset)...min(track.count - 1, end + 29) {
                    let t = Float(j - onset)
                    let tail = Float(j - end)
                    let hold = ramp(t, 0, rise) * (1 - ramp(tail, -3, 22))
                    let lean = ramp(t, 4, rise + 6) * (1 - ramp(tail, 0, 29))
                    posture[j] += SIMD2(hold, lean)
                    let phase = Float(j - beat + 4)
                    let dip = ramp(phase, -9 - 3 * duration, 1) * (1 - ramp(phase, 1, 13 + 7 * duration))
                    let lift = ramp(phase, -17, -8) * (1 - ramp(phase, -8, 0))
                    let nod = emphasis * ((0.76 + 0.65 * duration - 0.32 * inflection) * dip - 0.52 * lift)
                            - strength * (0.40 * inflection + 0.76 * reset) * hold
                    track[j].head += SIMD3(nod, turn * hold, roll * lean)
                    // Brows lead an accented vowel and settle behind it.
                    let arch = ramp(phase, -10, -1) * (1 - ramp(phase, 0, 16))
                    let liftBrow = emphasis * (0.16 + 0.22 * max(0, inflection) + 0.19 * max(0, reset))
                    track[j].expression.y = max(track[j].expression.y, arch * liftBrow)
                }
            }
        }
        for i in track.indices {
            track[i].head.y /= max(1, posture[i].x)
            track[i].head.z /= max(1, posture[i].y)
        }
    }
}
