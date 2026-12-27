import Foundation

public enum LRCParser {
    public static func parse(_ text: String) -> [LyricLine] {
        // Bound hostile/corrupt input before regex work or allocations.
        let bounded = String(text.prefix(1_000_000))
        let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,6}):([0-5]?\d)(?:[\.:](\d{1,3}))?\]"#)
        let offsetPattern = try! NSRegularExpression(pattern: #"\[offset\s*:\s*([+-]?\d+)\]"#, options: .caseInsensitive)
        let full = bounded as NSString
        let offsetMatch = offsetPattern.matches(in: bounded, range: NSRange(location: 0, length: full.length)).last
        // LRC convention: a positive offset makes lyrics appear sooner.
        let offset = offsetMatch.flatMap { Double(full.substring(with: $0.range(at: 1))) }.map { $0 / 1000 } ?? 0
        var result: [(line: LyricLine, order: Int)] = []
        for raw in bounded.components(separatedBy: .newlines) {
            let source = raw as NSString
            let matches = stamp.matches(in: raw, range: NSRange(location: 0, length: source.length))
            guard let last = matches.last else { continue }
            let lyric = source.substring(from: NSMaxRange(last.range))
                // Enhanced LRC marks single words with <mm:ss.xx>.
                .replacingOccurrences(of: #"<\d{1,6}:[0-5]?\d(?:[\.:]\d{1,3})?>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for match in matches {
                guard let minutes = Double(source.substring(with: match.range(at: 1))),
                      let seconds = Double(source.substring(with: match.range(at: 2))) else { continue }
                let fractionRange = match.range(at: 3)
                let fraction = fractionRange.location == NSNotFound ? 0 : (Double("0." + source.substring(with: fractionRange)) ?? 0)
                let time = max(0, minutes * 60 + seconds + fraction - offset)
                guard time.isFinite, time <= 604_800, result.count < 20_000 else { continue }
                result.append((LyricLine(time: time, text: lyric), result.count))
            }
        }
        result.sort { $0.line.time == $1.line.time ? $0.order < $1.order : $0.line.time < $1.line.time }
        // Equal timestamps: combine nonempty translations deterministically; preserve a blank interval.
        var merged: [LyricLine] = []
        var textsAtTimestamp: Set<String> = []
        for value in result {
            if let last = merged.last, last.time == value.line.time {
                if !value.line.text.isEmpty, textsAtTimestamp.insert(value.line.text).inserted {
                    merged[merged.count - 1].text = last.text.isEmpty ? value.line.text : last.text + " / " + value.line.text
                }
            } else { merged.append(value.line); textsAtTimestamp = [value.line.text] }
        }
        return merged
    }
    public static func index(in lines: [LyricLine], at position: Double) -> Int? {
        guard position.isFinite, !lines.isEmpty, position >= lines[0].time else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let mid = low + (high - low) / 2
            if lines[mid].time <= position { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}
