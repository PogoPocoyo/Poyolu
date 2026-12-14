import Foundation

/// Sums typed into the address bar: + - × ÷ ^ % and brackets, with the
/// answer shown as a suggestion while typing.
public enum Calculator {
    /// The answer, when `text` is a sum (at least one operator between
    /// numbers); nil for anything else, such as a search or an address.
    public static func evaluate(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "=", with: "")
        guard !trimmed.isEmpty, trimmed.count <= 200,
              trimmed.allSatisfy({ "0123456789.,+-*/×÷x^%() ".contains($0) }),
              trimmed.contains(where: \.isNumber) else { return nil }
        var parser = Parser(Array(trimmed.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "x", with: "*")
            .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: ",", with: "")))
        guard let value = parser.expression(), parser.atEnd, parser.operators > 0, value.isFinite else { return nil }
        return value
    }

    /// The answer as it's shown: up to 10 significant digits, no ".0".
    public static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(format: "%.0f", value) }
        let formatter = NumberFormatter()
        formatter.numberStyle = abs(value) >= 1e15 || abs(value) < 1e-6 ? .scientific : .decimal
        formatter.maximumSignificantDigits = 10
        formatter.usesGroupingSeparator = false
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private struct Parser {
        let chars: [Character]
        var index = 0
        var operators = 0

        init(_ chars: [Character]) { self.chars = chars }

        var atEnd: Bool { index == chars.count }
        private var peek: Character? { index < chars.count ? chars[index] : nil }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = peek, op == "+" || op == "-" {
                index += 1
                operators += 1
                guard let rhs = term() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        mutating func term() -> Double? {
            guard var value = unary() else { return nil }
            while let op = peek, op == "*" || op == "/" {
                index += 1
                operators += 1
                guard let rhs = unary() else { return nil }
                value = op == "*" ? value * rhs : value / rhs
            }
            return value
        }

        mutating func power() -> Double? {
            guard let base = postfix() else { return nil }
            if peek == "^" {
                index += 1
                operators += 1
                guard let exponent = unary() else { return nil }
                return pow(base, exponent)
            }
            return base
        }

        mutating func unary() -> Double? {
            if peek == "-" { index += 1; return unary().map { -$0 } }
            if peek == "+" { index += 1; return unary() }
            return power()
        }

        mutating func postfix() -> Double? {
            guard var value = primary() else { return nil }
            while peek == "%" {
                index += 1
                operators += 1
                value /= 100
            }
            return value
        }

        mutating func primary() -> Double? {
            if peek == "(" {
                index += 1
                guard let value = expression(), peek == ")" else { return nil }
                index += 1
                return value
            }
            let start = index
            while let c = peek, c.isNumber || c == "." { index += 1 }
            guard index > start else { return nil }
            return Double(String(chars[start..<index]))
        }
    }
}
