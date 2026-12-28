// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

extension Calculator {
    static func percentage(_ text: String, locale: Locale) -> String? {
        let pattern = /([+-]?(?:\d+\.?\d*|\.\d+))\s*(is what|as)?\s*%\s*of\s+([+-]?(?:\d+\.?\d*|\.\d+))/
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        if match.2 != nil {
            return arithmetic("\(match.1) / \(match.3) * 100", locale: locale).map { $0 + "%" }
        }
        return arithmetic("\(match.1)% * \(match.3)", locale: locale)
    }

    private static func unit(_ name: Substring) -> Dimension? {
        switch name {
        case "m", "meter", "meters", "metre", "metres": UnitLength.meters
        case "km", "kilometer", "kilometers", "kilometre", "kilometres": UnitLength.kilometers
        case "cm", "centimeter", "centimeters", "centimetre", "centimetres": UnitLength.centimeters
        case "mm", "millimeter", "millimeters", "millimetre", "millimetres": UnitLength.millimeters
        case "in", "inch", "inches": UnitLength.inches
        case "ft", "foot", "feet": UnitLength.feet
        case "yd", "yard", "yards": UnitLength.yards
        case "mi", "mile", "miles": UnitLength.miles
        case "kg", "kilogram", "kilograms": UnitMass.kilograms
        case "g", "gram", "grams": UnitMass.grams
        case "mg", "milligram", "milligrams": UnitMass.milligrams
        case "lb", "lbs", "pound", "pounds": UnitMass.pounds
        case "oz", "ounce", "ounces": UnitMass.ounces
        case "l", "liter", "liters", "litre", "litres": UnitVolume.liters
        case "ml", "milliliter", "milliliters", "millilitre", "millilitres": UnitVolume.milliliters
        case "gal", "gallon", "gallons": UnitVolume.gallons
        case "c", "°c", "celsius": UnitTemperature.celsius
        case "f", "°f", "fahrenheit": UnitTemperature.fahrenheit
        case "k", "kelvin": UnitTemperature.kelvin
        case "s", "sec", "second", "seconds": UnitDuration.seconds
        case "min", "mins", "minute", "minutes": UnitDuration.minutes
        case "h", "hr", "hour", "hours": UnitDuration.hours
        case "mph": UnitSpeed.milesPerHour
        case "km/h", "kph": UnitSpeed.kilometersPerHour
        case "m/s": UnitSpeed.metersPerSecond
        case "kb": UnitInformationStorage.kilobytes
        case "mb": UnitInformationStorage.megabytes
        case "gb": UnitInformationStorage.gigabytes
        case "tb": UnitInformationStorage.terabytes
        case "mib": UnitInformationStorage.mebibytes
        case "gib": UnitInformationStorage.gibibytes
        default: nil
        }
    }

    static func conversion(_ text: String, locale: Locale) -> String? {
        guard let match = text.wholeMatch(of: /([+-]?(?:\d+\.?\d*|\.\d+))\s*([a-z°\/]+)\s+(?:to|in)\s+([a-z°\/]+)/),
            let value = Double(match.1), let source = unit(match.2), let target = unit(match.3),
            type(of: source) == type(of: target)
        else { return nil }
        var result = Measurement(value: value, unit: source).converted(to: target).value
        guard result.isFinite else { return nil }
        // The Fahrenheit conversion goes through Kelvin, leaving a tiny
        // residual when converting the freezing point of water to Celsius.
        if source is UnitTemperature, source != target, abs(result) < 1e-10 { result = 0 }
        let style = FloatingPointFormatStyle<Double>.number.locale(locale)
            .grouping(.never).precision(.significantDigits(1...10))
        let number = result.formatted(style)
        let answer = number.count > 24 ? result.formatted(style.notation(.scientific)) : number
        return "\(answer) \(target.symbol)"
    }

    /// Resolve "today" locally, then do date-only arithmetic without clock changes.
    static func dateResult(_ text: String, now: Date = .now, timeZone: TimeZone = .current) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func parse(_ input: Substring) -> Date? {
            if input == "today" {
                var local = calendar
                local.timeZone = timeZone
                return calendar.date(from: local.dateComponents([.year, .month, .day], from: now))
            }
            let parts = input.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, parts[0] > 0 else { return nil }
            let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
            guard components.isValidDate(in: calendar) else { return nil }
            return calendar.date(from: components)
        }
        if let m = text.wholeMatch(of: /(today|\d{4}-\d\d-\d\d)\s*-\s*(today|\d{4}-\d\d-\d\d)/),
            let end = parse(m.1), let start = parse(m.2),
            let days = calendar.dateComponents([.day], from: start, to: end).day
        {
            return "\(days) \(abs(days) == 1 ? "day" : "days")"
        }
        guard let m = text.wholeMatch(of: /(today|\d{4}-\d\d-\d\d)\s*([+-])\s*(\d{1,5})\s*(day|week|month|year)s?/),
            let start = parse(m.1), let amount = Int(m.3)
        else { return nil }
        let component: Calendar.Component =
            switch m.4 {
            case "week": .weekOfYear
            case "month": .month
            case "year": .year
            default: .day
            }
        guard let end = calendar.date(byAdding: component, value: m.2 == "+" ? amount : -amount, to: start)
        else { return nil }
        let date = calendar.dateComponents([.era, .year, .month, .day], from: end)
        guard date.era == 1, let year = date.year, year <= 9999, let month = date.month, let day = date.day else {
            return nil
        }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
