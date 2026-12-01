import Foundation

/// Compares version strings using Sparkle's standard version ordering rules (e.g. `1.0 == 1.0.0`, `2.0b1 < 2.0`,
/// `2.10 > 2.2`).
public enum BundleVersionOrder {
    public static func isNewer(_ version: String, than other: String) -> Bool {
        compare(version, other) == .orderedDescending
    }

    public static func compare(_ first: String, _ second: String) -> ComparisonResult {
        var left = parts(of: first)
        var right = parts(of: second)
        alignNumbers(&left, &right)
        for (a, b) in zip(left, right) {
            let result = compare(a, b)
            if result != .orderedSame { return result }
        }
        guard left.count != right.count else { return .orderedSame }
        let firstIsLonger = left.count > right.count
        let next = firstIsLonger ? left[right.count] : right[left.count]
        let longerIsLater = next.word == nil
        return firstIsLonger == longerIsLater ? .orderedDescending : .orderedAscending
    }

    enum Part: Equatable {
        case number(String)
        case word(String)
        case period
        case separator

        var word: String? {
            if case .word(let text) = self { return text }
            return nil
        }

        var isNumber: Bool {
            if case .number = self { return true }
            return false
        }
    }

    static func parts(of version: String) -> [Part] {
        var scalars = Array(version.unicodeScalars)
        if let dash = scalars.indices.dropFirst().first(where: { scalars[$0] == "-" }) {
            scalars.removeSubrange(dash...)
        }
        var parts: [Part] = []
        var run = ""
        var runIsNumber = false
        func finishRun() {
            guard !run.isEmpty else { return }
            parts.append(runIsNumber ? .number(String(run.drop { $0 == "0" })) : .word(run))
            run = ""
        }
        for scalar in scalars {
            if scalar == "." || separators.contains(scalar) {
                finishRun()
                parts.append(scalar == "." ? .period : .separator)
                continue
            }
            let isDigit = ("0"..."9").contains(scalar)
            if !run.isEmpty && isDigit != runIsNumber { finishRun() }
            runIsNumber = isDigit
            run.unicodeScalars.append(scalar)
        }
        finishRun()
        return parts
    }

    private static let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

    static func alignNumbers(_ left: inout [Part], _ right: inout [Part]) {
        func stretch(_ parts: [Part]) -> (end: Int, numbers: Int) {
            let end = parts.firstIndex { $0 != .period && !$0.isNumber } ?? parts.count
            return (end, parts[..<end].filter(\.isNumber).count)
        }
        func pad(_ parts: inout [Part], from current: (end: Int, numbers: Int), to numbers: Int) {
            var padding: [Part] = []
            for index in 0..<(numbers - current.numbers) {
                let needsPeriod = index > 0 || (current.end > 0 && parts[current.end - 1] != .period)
                if needsPeriod { padding.append(.period) }
                padding.append(.number(""))
            }
            parts.insert(contentsOf: padding, at: current.end)
        }
        let a = stretch(left)
        let b = stretch(right)
        if a.numbers < b.numbers {
            pad(&left, from: a, to: b.numbers)
        } else if b.numbers < a.numbers {
            pad(&right, from: b, to: a.numbers)
        }
    }

    static func compare(_ a: Part, _ b: Part) -> ComparisonResult {
        switch (a, b) {
        case (.number(let x), .number(let y)):
            if x.count != y.count { return x.count < y.count ? .orderedAscending : .orderedDescending }
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case (.word(let x), .word(let y)):
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case (.word, _):
            return .orderedAscending
        case (_, .word):
            return .orderedDescending
        case (.number, _):
            return .orderedDescending
        case (_, .number):
            return .orderedAscending
        default:
            return .orderedSame
        }
    }
}
