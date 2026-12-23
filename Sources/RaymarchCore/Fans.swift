import Foundation

/// What fans:control understands from the typed text, and how it shows a fan.
public enum Fans {
    public enum Target: Equatable, Sendable {
        case automatic
        case maximum
        case rpm(Double)
        /// 0–100 of each fan's range, from its minimum to its maximum.
        case percent(Double)
    }

    /// "3000", "3,000 rpm", "60%", "max", "auto"; nil for anything else.
    public static func parse(_ text: String) -> Target? {
        var t = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if ["auto", "automatic", "default", "system"].contains(t) { return .automatic }
        if ["max", "maximum", "full", "100%"].contains(t) { return .maximum }
        if t.hasSuffix("%") {
            t.removeLast()
            guard let p = Double(t.trimmingCharacters(in: .whitespaces)), p.isFinite, (0...100).contains(p) else { return nil }
            return p == 100 ? .maximum : .percent(p)
        }
        if t.hasSuffix("rpm") { t.removeLast(3) }
        t = t.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let rpm = Double(t), rpm.isFinite, rpm >= 0, rpm <= 20_000 else { return nil }
        return .rpm(rpm)
    }

    /// The speed a fan with this range runs at for the target; nil for automatic.
    public static func rpm(_ target: Target, minimum: Double, maximum: Double) -> Double? {
        let hi = max(minimum, maximum)
        switch target {
        case .automatic: return nil
        case .maximum: return hi
        case .rpm(let r): return min(max(r, minimum), hi)
        case .percent(let p): return (minimum + (hi - minimum) * p / 100).rounded()
        }
    }

    /// The speed in the panel's words, e.g. "3,000 rpm".
    public static func speed(_ rpm: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = Locale(identifier: "en_US")
        return "\(f.string(from: NSNumber(value: rpm.rounded())) ?? "\(Int(rpm))") rpm"
    }

    /// The row title for a target: "Set fans to 3,000 rpm", "Set fans to 60%".
    public static func title(_ target: Target, fans: Int) -> String {
        let subject = fans == 1 ? "the fan" : "fans"
        switch target {
        case .automatic: return "Let macOS run \(subject)"
        case .maximum: return "Run \(subject) at full speed"
        case .rpm(let r): return "Set \(subject) to \(speed(r))"
        case .percent(let p): return "Set \(subject) to \(Int(p))%"
        }
    }

    /// A fan's row label: "2,400 rpm · auto", or with a manual target "3,000 rpm · manual, 3,000 rpm".
    public static func label(actual: Double, target: Double, manual: Bool) -> String {
        manual ? "\(speed(actual)) · manual, \(speed(target))" : "\(speed(actual)) · auto"
    }
}
