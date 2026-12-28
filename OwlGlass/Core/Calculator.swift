// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A number on its own is still a search, as are
/// incomplete expressions and names that happen to start with digits.
struct Calculator {
    private static let precision = 38
    private var input: Substring
    private var calculated = false
    private var values: [Operand] = []
    private var operations: [Operation] = []

    // Keep a fraction until its parts no longer fit. Rounding a repeating
    // decimal first would leave a spurious remainder in 1/3*3-1.
    private struct Operand {
        var numerator: Decimal
        var denominator: Decimal = 1

        var value: Decimal? {
            denominator == 1 ? numerator : product(numerator, denominator, dividing: true)
        }

        func multiplied(by other: Self, dividing: Bool = false) -> Self? {
            let top = dividing ? other.denominator : other.numerator
            let bottom = dividing ? other.numerator : other.denominator
            if let n = exactProduct(numerator, top), let d = exactProduct(denominator, bottom) {
                let fraction = Self(numerator: n, denominator: d)
                if fraction.value != nil { return fraction }
            }
            guard let a = value, let b = other.value, let result = product(a, b, dividing: dividing)
            else { return nil }
            return Self(numerator: result)
        }

        func adding(_ other: Self, final: Bool) -> Self? {
            let left: Decimal
            let right: Decimal
            let divisor: Decimal
            if denominator == other.denominator {
                (left, right, divisor) = (numerator, other.numerator, denominator)
            } else if let x = exactProduct(numerator, other.denominator),
                let y = exactProduct(other.numerator, denominator),
                let common = exactProduct(denominator, other.denominator)
            {
                (left, right, divisor) = (x, y, common)
            } else {
                guard let x = value, let y = other.value else { return nil }
                (left, right, divisor) = (x, y, 1)
            }
            let sum = left + right
            // Further subtraction could give a false zero if precision loss
            // completely erased one operand, as in 1e100+1-1e100.
            if !final && left != 0 && right != 0 && (sum == left || sum == right) { return nil }
            return Self(numerator: sum, denominator: divisor)
        }

        func raised(to exponent: Int) -> Self? {
            if exponent == 0 { return Self(numerator: 1) }
            if exponent < 0 {
                guard let reciprocal = Self(numerator: 1).multiplied(by: self, dividing: true) else { return nil }
                return reciprocal.raised(to: -exponent)
            }
            if exponent == 1 { return self }
            guard let half = raised(to: exponent / 2) else { return nil }
            if exponent.isMultiple(of: 2) { return half.multiplied(by: half) }
            guard let other = half.multiplied(by: self) else { return nil }
            return half.multiplied(by: other)
        }
    }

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
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.hasPrefix("today") || text.contains(where: \.isNumber) else { return nil }
        text = text.replacingOccurrences(of: "−", with: "-")
        if locale.decimalSeparator == "," { text = text.replacingOccurrences(of: ",", with: ".") }
        if text.hasPrefix("today") || text.prefixMatch(of: /\d{4}-\d\d-\d\d/) != nil {
            return dateResult(text)
        }
        if text.contains("to") || text.contains("in") {
            return conversion(text, locale: locale)
        }
        if text.contains("%"), text.contains("of") {
            return percentage(text, locale: locale)
        }
        return arithmetic(text, locale: locale)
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
            if take("+-") == "-" { operations.append(.negate) }
            if take("(") != nil {
                operations.append(.group)
                continue
            }
            guard let number = number() else { return nil }
            values.append(Operand(numerator: number))

            // A percent can follow a number or a complete parenthesized group.
            while true {
                if take("%") != nil {
                    values.append(Operand(numerator: 100))
                    operations.append(.divide)
                    guard applyLast() else { return nil }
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
            case "-": next = .subtract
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
        return values.count == 1 ? values.first?.value : nil
    }

    private mutating func applyLast() -> Bool {
        guard let op = operations.popLast(), var rhs = values.popLast() else { return false }
        if op == .negate || op == .subtract { rhs.numerator.negate() }
        if op == .negate {
            values.append(rhs)
            return true
        }
        guard let lhs = values.popLast() else { return false }
        let result: Operand?
        switch op {
        case .add, .subtract: result = lhs.adding(rhs, final: input.isEmpty && operations.isEmpty)
        case .multiply, .divide: result = lhs.multiplied(by: rhs, dividing: op == .divide)
        case .power:
            guard let power = rhs.value, let exponent = Int(power.description), (-128...128).contains(exponent)
            else { return false }
            result = lhs.raised(to: exponent)
        case .group, .negate: return false
        }
        guard let result, result.value?.isFinite == true else { return false }
        values.append(result)
        calculated = true
        return true
    }

    private mutating func number() -> Decimal? {
        guard let number = input.prefixMatch(of: /(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]{1,3})?/),
            let decimal = Decimal(string: String(number.output)), decimal.isFinite
        else { return nil }
        // Decimal(string:) silently truncates over-precision literals.
        if number.output.utf8.count > Self.precision {
            let digits = number.output.prefix { $0 != "e" && $0 != "E" }.filter(\.isNumber)
            guard digits.trimmingCharacters(in: CharacterSet(charactersIn: "0")).utf8.count <= Self.precision else {
                return nil
            }
        }
        input = input[number.range.upperBound...]
        return decimal
    }

    // Decimal multiplication (including pow) can wrap a negative exponent
    // into a positive one without reporting an error. Work on the unsigned
    // digits first, then apply the exponent with a checked operation.
    private static func product(_ lhs: Decimal, _ rhs: Decimal, dividing: Bool) -> Decimal? {
        guard !dividing || rhs != 0 else { return nil }
        if lhs == 0 || rhs == 0 { return 0 }
        // Give long divisors enough fractional places without exceeding
        // the numerator's precision when Decimal aligns the operands.
        let scale = dividing ? max(0, precision - lhs.significand.description.utf8.count) : 0
        let shift = lhs.exponent + (dividing ? -rhs.exponent - scale : rhs.exponent)
        var digits =
            dividing
            ? Decimal(sign: .plus, exponent: scale, significand: lhs.significand) / rhs.significand
            : lhs.significand * rhs.significand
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

    // An intermediate numerator or denominator must not round on its own.
    private static func exactProduct(_ a: Decimal, _ b: Decimal) -> Decimal? {
        if a == 1 { return b }
        if b == 1 { return a }
        var x = a
        var y = b
        var result = Decimal()
        guard (-128...127).contains(x.exponent + y.exponent),
            NSDecimalMultiply(&result, &x, &y, .plain) == .noError
        else { return nil }
        return result
    }
}
