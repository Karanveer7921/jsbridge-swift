import Foundation

/// ISO-8601 date-times as the Kotlin host reads and writes them, with millisecond precision (like JavaScript).
///
/// Input grammar: `YYYY-MM-DDTHH:MM[:SS[.f]](Z|±HH:MM)` with 1–9 fraction digits; `T` and `Z` are
/// case-insensitive; seconds are optional. Like Java's parser, a leap second `:60` reads as `:59`, `24:00:00`
/// means the start of the next day, and offsets go up to ±18:00. Fraction digits below a millisecond are
/// truncated. Output: UTC with `Z`, and exactly 0 or 3 fraction digits.
enum ISO8601 {
    static func parse(_ text: String) -> Date? {
        guard let millis = parseMillis(text) else { return nil }
        return Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    /// Milliseconds since 1970-01-01T00:00:00Z, or `nil` if `text` does not match the grammar.
    static func parseMillis(_ text: String) -> Int64? {
        let b = Array(text.utf8)
        var i = 0

        func digits(_ count: Int) -> Int? {
            guard b.count - i >= count else { return nil }
            var value = 0
            for _ in 0..<count {
                guard b[i].isASCIIDigit else { return nil }
                value = value * 10 + Int(b[i] - UInt8(ascii: "0"))
                i += 1
            }
            return value
        }
        func literal(_ c: Character) -> Bool {
            guard i < b.count, let ascii = c.asciiValue, b[i] == ascii else { return false }
            i += 1
            return true
        }

        guard let year = digits(4), literal("-"), let month = digits(2), literal("-"), let day = digits(2) else {
            return nil
        }
        guard i < b.count, b[i] == UInt8(ascii: "T") || b[i] == UInt8(ascii: "t") else { return nil }
        i += 1
        guard let hour = digits(2), literal(":"), let minute = digits(2) else { return nil }
        var second = 0
        var millis = 0
        var fractionIsZero = true
        if literal(":") {
            guard let s = digits(2) else { return nil }
            second = s
            if literal(".") {
                var count = 0
                while i < b.count, b[i].isASCIIDigit {
                    let digit = Int(b[i] - UInt8(ascii: "0"))
                    if count < 3 { millis = millis * 10 + digit }
                    if digit != 0 { fractionIsZero = false }
                    count += 1
                    i += 1
                }
                guard (1...9).contains(count) else { return nil }
                var scaled = count
                while scaled < 3 {
                    millis *= 10
                    scaled += 1
                }
            }
        }

        var offsetSeconds = 0
        guard i < b.count else { return nil }
        if b[i] == UInt8(ascii: "Z") || b[i] == UInt8(ascii: "z") {
            i += 1
        } else if b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") {
            let sign = b[i] == UInt8(ascii: "-") ? -1 : 1
            i += 1
            guard let oh = digits(2), literal(":"), let om = digits(2), om <= 59 else { return nil }
            let total = oh * 3600 + om * 60
            guard total <= 18 * 3600 else { return nil }
            offsetSeconds = sign * total
        } else {
            return nil
        }
        guard i == b.count else { return nil }

        guard (1...12).contains(month), day >= 1, day <= daysInMonth(year: year, month: month) else { return nil }
        guard minute <= 59, second <= 60 else { return nil }
        var dayOffset = 0
        var hours = hour
        if hour == 24 {
            guard minute == 0, second == 0, fractionIsZero else { return nil }
            hours = 0
            dayOffset = 1
        } else if hour > 23 {
            return nil
        }
        if second == 60 { second = 59 }

        let days = Int64(daysFromCivil(year: year, month: month, day: day) + dayOffset)
        let seconds = days * 86_400 + Int64(hours * 3600 + minute * 60 + second - offsetSeconds)
        return seconds * 1000 + Int64(millis)
    }

    static func format(_ date: Date) -> String {
        format(millis: epochMillis(date))
    }

    /// Whole milliseconds since the epoch, rounded down (sub-millisecond digits are dropped).
    static func epochMillis(_ date: Date) -> Int64 {
        let exact = date.timeIntervalSince1970 * 1000
        let nearest = exact.rounded()
        // Doubles cannot hold most millisecond values exactly; treat tiny representation errors as exact.
        let millis = abs(exact - nearest) < 1e-3 ? nearest : exact.rounded(.down)
        guard millis.isFinite, millis >= -JavaNumberFormat.twoTo63, millis < JavaNumberFormat.twoTo63 else {
            return 0
        }
        return Int64(millis)
    }

    static func format(millis: Int64) -> String {
        var days = millis / 86_400_000
        var rest = millis % 86_400_000
        if rest < 0 {
            rest += 86_400_000
            days -= 1
        }
        let (year, month, day) = civilFromDays(Int(days))
        let ms = Int(rest % 1000)
        let totalSeconds = Int(rest / 1000)
        var out = yearString(year) + "-" + pad(month, 2) + "-" + pad(day, 2) + "T"
        out += pad(totalSeconds / 3600, 2) + ":" + pad(totalSeconds / 60 % 60, 2) + ":" + pad(totalSeconds % 60, 2)
        if ms != 0 { out += "." + pad(ms, 3) }
        return out + "Z"
    }

    private static func yearString(_ year: Int) -> String {
        if year > 9999 { return "+" + String(year) }
        if year < 0 { return "-" + pad(-year, 4) }
        return pad(year, 4)
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let s = String(value)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: return isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's algorithm).
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civilFromDays(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        let year = yoe + era * 400 + (month <= 2 ? 1 : 0)
        return (year, month, day)
    }
}
