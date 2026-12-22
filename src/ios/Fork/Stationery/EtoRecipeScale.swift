import Foundation

/// Rescales the amount an ingredient starts with. Anything it can't read as an
/// amount ("Salt to taste", "5-spice powder", "70% chocolate") is left alone.
enum EtoRecipeScale {
    static func range(for servings: Int) -> ClosedRange<Int> {
        1...min(100, max(12, servings * 4))
    }

    static func scale(_ ingredient: String, by factor: Double) -> String {
        guard factor != 1, let first = amount(in: ingredient[...]) else { return ingredient }
        var rest = first.rest
        var upper: Double?
        var dash = ""
        // "2-3 cloves" and "2 – 3 cloves"
        let gap = rest.drop(while: \.isWhitespace)
        if let mark = gap.first, "-–—".contains(mark) {
            guard let second = amount(in: gap.dropFirst().drop(while: \.isWhitespace)) else { return ingredient }
            upper = second.value
            dash = String(rest[..<second.start])
            rest = second.rest
        }
        // "70%", "350°F" and "1/2-inch" describe the ingredient, not how much of it.
        let next = rest.drop(while: \.isWhitespace).first
        guard next != "%", next != "°", next != "-", next != "/" else { return ingredient }

        let unit = rest.drop(while: \.isWhitespace).prefix(while: \.isLetter).lowercased()
        let measure: Measure = metricUnits.contains(unit) ? .metric : kitchenUnits.contains(unit) ? .kitchen : .count
        var tail = String(rest)
        if measure != .count { tail = scaleEquivalent(tail, by: factor) }
        var result = format(first.value * factor, measure)
        if let upper { result += dash + format(upper * factor, measure) }
        return result + tail
    }

    /// Stands in for the widest this row gets across the dial, so its height
    /// can be reserved. A fraction is about as wide as two digits.
    static func widest(_ ingredient: String, servings: Int) -> String {
        range(for: servings)
            .map { count in
                scale(ingredient, by: Double(count) / Double(servings))
                    .map { fractions[$0] != nil ? "00" : $0.isNumber ? "0" : String($0) }.joined()
            }
            .max { $0.count < $1.count } ?? ingredient
    }

    private static let metricUnits: Set = ["g", "kg", "mg", "ml", "cl", "dl", "l", "gram", "grams", "liter", "liters", "litre", "litres"]
    private static let kitchenUnits: Set = ["cup", "cups", "tbsp", "tsp", "tablespoon", "tablespoons", "teaspoon",
                                           "teaspoons", "oz", "ounce", "ounces", "lb", "lbs", "pound", "pounds",
                                           "stick", "sticks", "pint", "pints", "quart", "quarts"]
    private static let fractions: [Character: Double] = [
        "½": 1 / 2, "⅓": 1 / 3, "⅔": 2 / 3, "¼": 1 / 4, "¾": 3 / 4, "⅛": 1 / 8, "⅜": 3 / 8, "⅝": 5 / 8, "⅞": 7 / 8,
        "⅙": 1 / 6, "⅚": 5 / 6, "⅕": 1 / 5, "⅖": 2 / 5, "⅗": 3 / 5, "⅘": 4 / 5,
    ]

    /// "1 cup (240 ml) milk" gives the same amount twice, so both must move.
    /// "1 (400 g) can" is a package size and never gets here: it has no unit.
    private static func scaleEquivalent(_ text: String, by factor: Double) -> String {
        guard let open = text.firstIndex(of: "("), let close = text[open...].firstIndex(of: ")"),
              text[..<open].filter({ !$0.isWhitespace }).allSatisfy(\.isLetter) else { return text }
        let inside = text[text.index(after: open)..<close]
        guard !inside.lowercased().contains("each"), let value = amount(in: inside) else { return text }
        let unit = value.rest.trimmingCharacters(in: .whitespaces).lowercased()
        guard metricUnits.contains(unit) || kitchenUnits.contains(unit) else { return text }
        return text[...open] + format(value.value * factor, metricUnits.contains(unit) ? .metric : .kitchen) + value.rest + text[close...]
    }

    private static func amount(in text: Substring) -> (value: Double, start: Substring.Index, rest: Substring)? {
        let start = text.startIndex
        if let mark = text.first, let value = fractions[mark] { return (value, start, text.dropFirst()) }
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        // "00 flour" is a grade.
        guard let whole = Double(digits), !(digits.count > 1 && digits.first == "0") else { return nil }
        let rest = text[digits.endIndex...]

        if let mark = rest.first, "/⁄".contains(mark) {
            let lower = rest.dropFirst().prefix { $0.isASCII && $0.isNumber }
            guard let bottom = Double(lower), bottom > 0 else { return nil }
            return (whole / bottom, start, rest[lower.endIndex...])
        }
        if let mark = rest.first, ".,".contains(mark) {
            let decimals = rest.dropFirst().prefix { $0.isASCII && $0.isNumber }
            if !decimals.isEmpty {
                // "1,000 g" is a thousand, "1,5 kg" is one and a half.
                let grouped = mark == "," && decimals.count == 3
                guard let value = Double(grouped ? "\(digits)\(decimals)" : "\(digits).\(decimals)") else { return nil }
                return (value, start, rest[decimals.endIndex...])
            }
        }
        // "1½" and "1 1/2"
        let gap = rest.drop(while: \.isWhitespace)
        if let mark = gap.first, let part = fractions[mark] { return (whole + part, start, gap.dropFirst()) }
        if gap.startIndex > rest.startIndex, let part = amount(in: gap), part.value < 1,
           gap[..<part.rest.startIndex].contains(where: { "/⁄".contains($0) }) {
            return (whole + part.value, start, part.rest)
        }
        return (whole, start, rest)
    }

    private enum Measure { case metric, kitchen, count }

    /// Rounds to something a cook can measure: whole grams, common cup and
    /// spoon fractions, and halves of things you count, such as eggs.
    private static func format(_ value: Double, _ measure: Measure) -> String {
        if measure == .metric {
            let places = value >= 20 ? 0 : value >= 2 ? 1 : 2
            return value.formatted(.number.precision(.fractionLength(0...places)).grouping(.never))
        }
        let counted = measure == .count && value >= 1
        let value = counted ? (value * 2).rounded() / 2 : value
        let whole = value.rounded(.down), part = value - whole
        if part < 0.06, whole > 0 { return String(Int(whole)) }
        if part > 0.94 { return String(Int(whole) + 1) }
        let common = "½⅓⅔¼¾⅛⅜⅝⅞".min { abs(fractions[$0]! - part) < abs(fractions[$1]! - part) }!
        // Under an eighth, a fraction would be too far off.
        if whole == 0, part < 0.1 { return value.formatted(.number.precision(.significantDigits(1))) }
        return (whole > 0 ? String(Int(whole)) : "") + String(common)
    }
}
