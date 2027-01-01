import Foundation

enum LyricParser {
    static func parse(raw: String) -> [LyricLine] {
        if let content = extractLyricContent(from: raw) {
            let lines = parseQrcLines(content)
            if !lines.isEmpty { return lines }
        }
        return parseLrc(raw)
    }

    static func extractLyricContent(from xml: String) -> String? {
        guard xml.contains("LyricContent=") else { return nil }
        guard let regex = try? NSRegularExpression(pattern: "LyricContent=\"([\\s\\S]*?)\"", options: []) else { return nil }
        let nsRange = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        guard let match = regex.firstMatch(in: xml, options: [], range: nsRange),
              let range = Range(match.range(at: 1), in: xml) else { return nil }
        return xmlUnescape(String(xml[range]))
    }

    private static func xmlUnescape(_ s: String) -> String {
        var out = s
        // Numeric entities first
        if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9A-Fa-f]+);") {
            let matches = regex.matches(in: out, range: NSRange(out.startIndex..<out.endIndex, in: out)).reversed()
            for m in matches {
                if let r = Range(m.range, in: out), let nr = Range(m.range(at: 1), in: out) {
                    let token = String(out[nr])
                    let value: UInt32?
                    if token.hasPrefix("x") || token.hasPrefix("X") {
                        value = UInt32(token.dropFirst(), radix: 16)
                    } else {
                        value = UInt32(token, radix: 10)
                    }
                    if let v = value, let scalar = UnicodeScalar(v) {
                        out.replaceSubrange(r, with: String(Character(scalar)))
                    }
                }
            }
        }
        out = out.replacingOccurrences(of: "&quot;", with: "\"")
        out = out.replacingOccurrences(of: "&apos;", with: "'")
        out = out.replacingOccurrences(of: "&lt;", with: "<")
        out = out.replacingOccurrences(of: "&gt;", with: ">")
        out = out.replacingOccurrences(of: "&amp;", with: "&")
        return out
    }

    private static func parseQrcLines(_ content: String) -> [LyricLine] {
        guard let headerRegex = try? NSRegularExpression(pattern: "^\\s*\\[(\\d+),(\\d+)\\](.*)$"),
              let markerRegex = try? NSRegularExpression(pattern: "\\((\\d+),(\\d+)(?:,[^)]*)?\\)") else {
            return []
        }

        var result: [LyricLine] = []
        let rows = content.components(separatedBy: .newlines)
        for row in rows {
            let nsRange = NSRange(row.startIndex..<row.endIndex, in: row)
            guard let headerMatch = headerRegex.firstMatch(in: row, range: nsRange),
                  let startRange = Range(headerMatch.range(at: 1), in: row),
                  let durRange = Range(headerMatch.range(at: 2), in: row),
                  let bodyRange = Range(headerMatch.range(at: 3), in: row),
                  let lineStartMs = Double(String(row[startRange])),
                  let lineDurMs = Double(String(row[durRange])) else {
                continue
            }
            let body = String(row[bodyRange])
            let bNsRange = NSRange(body.startIndex..<body.endIndex, in: body)
            let markers = markerRegex.matches(in: body, range: bNsRange)
            guard !markers.isEmpty else { continue }

            var words: [LyricWord] = []
            for (i, m) in markers.enumerated() {
                guard let wsRange = Range(m.range(at: 1), in: body),
                      let wdRange = Range(m.range(at: 2), in: body),
                      let markerRange = Range(m.range, in: body),
                      let wOffsetMs = Double(String(body[wsRange])),
                      let wDurMs = Double(String(body[wdRange])) else { continue }

                // In QQ QRC format the text precedes its `(start,dur)` marker: `字(start,dur)`.
                let textStart: String.Index = i == 0
                    ? body.startIndex
                    : (Range(markers[i - 1].range, in: body)?.upperBound ?? body.startIndex)
                let textEnd = markerRange.lowerBound
                let rawText = textStart <= textEnd ? String(body[textStart..<textEnd]) : ""
                let cleanText = rawText.replacingOccurrences(of: "\u{00a0}", with: " ")
                guard !cleanText.isEmpty else { continue }

                // QRC word timestamps are absolute ms; fall back to relative if clearly line-relative.
                let absMs: Double
                if lineStartMs > 0, wOffsetMs < lineStartMs - 1000 {
                    absMs = lineStartMs + wOffsetMs
                } else {
                    absMs = wOffsetMs
                }
                words.append(LyricWord(text: cleanText, start: absMs / 1000.0, duration: wDurMs / 1000.0))
            }

            guard !words.isEmpty else { continue }
            let startSec = (words.first?.start ?? (lineStartMs / 1000.0))
            result.append(LyricLine(start: startSec, duration: lineDurMs / 1000.0, words: words))
        }
        return result.sorted { $0.start < $1.start }
    }

    private static func parseLrc(_ raw: String) -> [LyricLine] {
        guard let regex = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:\\.(\\d{1,3}))?\\]") else { return [] }
        var entries: [(TimeInterval, String)] = []
        for row in raw.components(separatedBy: .newlines) {
            let nsRange = NSRange(row.startIndex..<row.endIndex, in: row)
            let matches = regex.matches(in: row, range: nsRange)
            guard !matches.isEmpty else { continue }
            var text = row
            for m in matches.reversed() {
                if let r = Range(m.range, in: text) { text.removeSubrange(r) }
            }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            for m in matches {
                guard let minR = Range(m.range(at: 1), in: row),
                      let secR = Range(m.range(at: 2), in: row) else { continue }
                let mins = Double(String(row[minR])) ?? 0
                let secs = Double(String(row[secR])) ?? 0
                var frac = 0.0
                if let fracR = Range(m.range(at: 3), in: row) {
                    let digits = String(row[fracR])
                    frac = (Double(digits) ?? 0) / pow(10.0, Double(digits.count))
                }
                entries.append((mins * 60 + secs + frac, clean))
            }
        }
        entries.sort { $0.0 < $1.0 }
        var lines: [LyricLine] = []
        for i in 0..<entries.count {
            let dur = i + 1 < entries.count ? max(1.0, entries[i + 1].0 - entries[i].0) : 4.0
            let words = splitEvenWords(text: entries[i].1, start: entries[i].0, duration: min(dur * 0.85, 6.0))
            lines.append(LyricLine(start: entries[i].0, duration: dur, words: words))
        }
        return lines
    }

    private static func splitEvenWords(text: String, start: TimeInterval, duration: TimeInterval) -> [LyricWord] {
        // Group ASCII runs into words, CJK characters individually.
        var chunks: [String] = []
        var currentAscii = ""
        for ch in text {
            if ch.isASCII && !ch.isWhitespace {
                currentAscii.append(ch)
            } else {
                if !currentAscii.isEmpty { chunks.append(currentAscii); currentAscii = "" }
                if !ch.isWhitespace { chunks.append(String(ch)) }
            }
        }
        if !currentAscii.isEmpty { chunks.append(currentAscii) }
        guard !chunks.isEmpty else { return [LyricWord(text: text, start: start, duration: duration)] }
        let each = duration / Double(chunks.count)
        return chunks.enumerated().map { idx, c in
            LyricWord(text: c, start: start + Double(idx) * each, duration: each)
        }
    }
}
