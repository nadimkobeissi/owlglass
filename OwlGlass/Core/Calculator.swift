// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A number on its own is still a search, as are
/// incomplete expressions and names that happen to start with digits.
struct Calculator {
    private var input: Substring
    private var calculated = false
    private var values: [Decimal] = []
    private var operations: [Operation] = []

    private enum Operation {
        case group, add, subtract, multiply, divide, negate, power

        var precedence: Int {
            switch self {
            case .group: 0
            case .add, .subtract: 1
            case .multiply, .divide: 2
            case .negate: 3
            case .power: 4
            }
        }
    }

    static func result(for query: String, locale: Locale = .current) -> String? {
        // Bound the work and storage per keystroke.
        guard query.utf8.count <= 256 else { return nil }
        let normalized = locale.decimalSeparator == "," ? query.replacingOccurrences(of: ",", with: ".") : query
        let phrase = normalized.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if phrase.hasPrefix("today") || phrase.prefixMatch(of: /\d{4}-\d\d-\d\d/) != nil {
            return dateResult(phrase)
        }
        if phrase.contains(" to ") || phrase.contains(" in ") {
            return conversion(phrase, locale: locale)
        }
        if phrase.contains("%"), phrase.contains("of") {
            return percentage(phrase, locale: locale)
        }
        return arithmetic(normalized, locale: locale)
    }

    static func arithmetic(_ text: String, locale: Locale) -> String? {
        var parser = Calculator(input: text[...])
        guard let value = parser.evaluate(), parser.calculated else { return nil }
        // Preserve exact answers that fit, even when the integer part alone
        // uses 16 digits. Round repeating fractions to a readable precision.
        let digits = value.description.count <= 30 ? 30 : 16
        let format = Decimal.FormatStyle(locale: locale).grouping(.never).precision(.significantDigits(1...digits))
        let result = value.formatted(format)
        // Keep the entire answer visible even for very large or small powers.
        return result.count > 30 ? value.formatted(format.notation(.scientific)) : result
    }

    private mutating func take(_ choices: String) -> Character? {
        input = input.drop(while: \.isWhitespace)
        guard let first = input.first, choices.contains(first) else { return nil }
        return input.removeFirst()
    }

    // Use explicit stacks so deeply nested input takes no extra call stack.
    // Negation binds less tightly than exponentiation, including in 2^-3^2.
    private mutating func evaluate() -> Decimal? {
        while true {
            if let sign = take("+-−"), sign != "+" { operations.append(.negate) }
            if take("(") != nil {
                operations.append(.group)
                continue
            }
            guard let number = number() else { return nil }
            values.append(number)

            // A percent can follow a number or a complete parenthesized group.
            while true {
                if take("%") != nil {
                    guard let value = values.popLast(), let percent = Self.product(value, 100, dividing: true)
                    else { return nil }
                    values.append(percent)
                    calculated = true
                }
                guard take(")") != nil else { break }
                while operations.last != .group {
                    guard applyLast() else { return nil }
                }
                operations.removeLast()
            }
            if input.isEmpty { break }

            let next: Operation
            switch input.removeFirst() {
            case "+": next = .add
            case "-", "−": next = .subtract
            case "*", "×": next = .multiply
            case "/", "÷": next = .divide
            case "^": next = .power
            default: return nil
            }
            // Powers associate right to left. All other binary operators
            // finish any preceding operation of equal or higher precedence.
            while next != .power, let previous = operations.last, previous.precedence >= next.precedence {
                guard applyLast() else { return nil }
            }
            operations.append(next)
        }
        while !operations.isEmpty {
            guard applyLast() else { return nil }
        }
        return values.count == 1 ? values.first : nil
    }

    private mutating func applyLast() -> Bool {
        guard let op = operations.popLast(), let rhs = values.popLast() else { return false }
        if op == .negate {
            values.append(-rhs)
            return true
        }
        guard let lhs = values.popLast() else { return false }
        let result: Decimal?
        switch op {
        case .add, .subtract:
            let term = op == .add ? rhs : -rhs
            let total = lhs + term
            // Further subtraction could give a false zero if precision loss
            // completely erased one operand, as in 1e100+1-1e100.
            if term != 0 && lhs != 0 && (total == lhs || total == term)
                && (!input.isEmpty || !operations.isEmpty)
            {
                return false
            }
            result = total
        case .multiply, .divide:
            result = Self.product(lhs, rhs, dividing: op == .divide)
        case .power:
            guard let exponent = Int(rhs.description), (-128...128).contains(exponent) else { return false }
            result = Self.power(lhs, exponent)
        case .group, .negate: return false
        }
        guard let result, result.isFinite else { return false }
        values.append(result)
        calculated = true
        return true
    }

    private mutating func number() -> Decimal? {
        guard let number = input.prefixMatch(of: /(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]{1,3})?/),
            let decimal = Decimal(string: String(number.output)), decimal.isFinite
        else { return nil }
        // Decimal(string:) silently truncates over-precision literals.
        if number.output.utf8.count > 38 {
            let digits = number.output.prefix { $0 != "e" && $0 != "E" }.filter(\.isNumber)
            guard digits.trimmingCharacters(in: CharacterSet(charactersIn: "0")).utf8.count <= 38 else { return nil }
        }
        input = input[number.range.upperBound...]
        return decimal
    }

    // Decimal multiplication (including pow) can wrap a negative exponent
    // into a positive one without reporting an error. Work on the unsigned
    // digits first, then apply the exponent with a checked operation.
    private static func product(_ lhs: Decimal, _ rhs: Decimal, dividing: Bool = false) -> Decimal? {
        guard !dividing || rhs != 0 else { return nil }
        if lhs == 0 || rhs == 0 { return 0 }
        let shift = lhs.exponent + (dividing ? -rhs.exponent : rhs.exponent)
        var digits = dividing ? lhs.significand / rhs.significand : lhs.significand * rhs.significand
        let discarded = -128 - (digits.exponent + shift)
        if discarded > 0 {
            guard discarded < digits.significand.description.utf8.count else { return nil }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &digits, 128 + shift, .plain)
            digits = rounded
        }
        var result = Decimal()
        guard digits != 0, NSDecimalMultiplyByPowerOf10(&result, &digits, Int16(shift), .plain) == .noError
        else { return nil }
        return lhs.sign == rhs.sign ? result : -result
    }

    private static func power(_ base: Decimal, _ exponent: Int) -> Decimal? {
        if exponent == 0 { return 1 }
        if exponent < 0 {
            guard let reciprocal = product(1, base, dividing: true) else { return nil }
            return power(reciprocal, -exponent)
        }
        if exponent == 1 { return base }
        guard let half = power(base, exponent / 2) else { return nil }
        if exponent.isMultiple(of: 2) { return product(half, half) }
        guard let other = product(half, base) else { return nil }
        return product(half, other)
    }
}
