import Foundation

/// What fans:control understands from the typed text, and how it shows a fan.
public enum Fans {
    public enum Target: Equatable, Sendable {
        case automatic
        case maximum
        case rpm(Double)
        /// 0–100 of each fan's range, from its minimum to its maximum.
        case percent(Double)
        /// A named percentage of the range, e.g. low at 20%.
        case level(Level)
    }

    public struct Level: Equatable, Sendable {
        /// "low", "medium" or "high": the name of its command (fans:low) and setting.
        public let name: String
        public let percent: Double
        public init(name: String, percent: Double) { self.name = name; self.percent = percent }
        public static let names = ["low", "medium", "high"]
        /// What may be typed for it besides its name.
        var aliases: [String] { name == "medium" ? ["med", "mid"] : name == "high" ? ["hi"] : [] }
    }

    /// The default levels: low 20%, medium 50%, high 80%.
    public static let defaultLevels = [Level(name: "low", percent: 20), Level(name: "medium", percent: 50),
                                       Level(name: "high", percent: 80)]

    /// "3000", "3,000 rpm", "60%", "low", "medium", "high", "max", "auto"; nil for anything else.
    public static func parse(_ text: String, levels: [Level] = defaultLevels) -> Target? {
        var t = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if let level = levels.first(where: { $0.name == t || $0.aliases.contains(t) }) { return .level(level) }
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
        case .level(let l): return rpm(.percent(l.percent), minimum: minimum, maximum: maximum)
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
        case .level(let l): return "Set \(subject) to \(l.name) (\(Int(l.percent))%)"
        }
    }

    /// A fan's row label: "2,400 rpm · auto", or with a manual target "3,000 rpm · manual, 3,000 rpm".
    public static func label(actual: Double, target: Double, manual: Bool) -> String {
        manual ? "\(speed(actual)) · manual, \(speed(target))" : "\(speed(actual)) · auto"
    }
}
