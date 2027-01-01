import Foundation

enum LyricHighlightState: Equatable {
    case sung
    case active(Double)
    case upcoming
}

struct LyricWord: Identifiable, Equatable {
    let id: UUID
    let text: String
    let start: TimeInterval
    let duration: TimeInterval

    init(text: String, start: TimeInterval, duration: TimeInterval) {
        self.id = UUID()
        self.text = text
        self.start = start
        self.duration = duration
    }

    var end: TimeInterval { start + max(duration, 0.05) }

    var progress: (TimeInterval) -> Double {
        return { t in
            if t < self.start { return 0 }
            if t >= self.end { return 1 }
            return (t - self.start) / max(0.05, self.duration)
        }
    }

    func state(at time: TimeInterval) -> LyricHighlightState {
        let p = progress(time)
        if p >= 1 { return .sung }
        if p > 0 { return .active(p) }
        return .upcoming
    }
}

struct LyricLine: Identifiable, Equatable {
    let id: UUID
    let start: TimeInterval
    let duration: TimeInterval
    let words: [LyricWord]

    init(start: TimeInterval, duration: TimeInterval, words: [LyricWord]) {
        self.id = UUID()
        self.start = start
        self.duration = duration
        self.words = words
    }

    var end: TimeInterval { start + max(duration, 0.5) }

    var plainText: String {
        words.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
