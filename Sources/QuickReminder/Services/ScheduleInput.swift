import Foundation

/// Reads the Set Date popover's type field: the whole input must be one date/time phrase.
///
/// On top of `NaturalDateParser` it accepts a few picker-only shorthands that would be wrong in a
/// reminder title ("buy 2 apples" must stay a title, so the title parser never sees these):
/// a bare hour `14` / `3`, `930` / `1430`, `14:30` / `14.30`, offsets `+90m` / `+2h` / `+3d`,
/// and a leading weekday abbreviation ("fri 2pm").
///
/// Hours follow the parser: only a bare hour is ambiguous (`3` → 15:00, 1…6 read as PM). Explicit
/// minutes or a leading zero is a literal 24-hour time: `06`, `0600`, `6:00`, `05:30`, `530`,
/// `2.30` are all in the morning.
///
/// `D.MM` is ambiguous in Czech: "15.11" is a date, "14.30" a time. A dotted pair whose second
/// part is 10…12 (and first part a day, 1…31) is read as day.month ("15.11", "24.12", "1.12"),
/// the same rule the title parser uses (`NaturalDateParser.isBareDayMonth`); anything else,
/// including a zero-padded "8.05", stays a time. `14:30` with a colon is always a time; "12:10"
/// types what "12.10" (12 Oct) no longer means.
///
/// Known rejection: anything that is not entirely a date, including "tomorrow please" — the field
/// would otherwise silently drop words the user may have meant.
enum ScheduleInput {
    enum Result: Equatable {
        case empty
        case date(Date)
        case invalid
    }

    static func resolve(_ text: String, now: Date, calendar: Calendar = .current) -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        let phrase: String
        if isDottedDayMonth(trimmed) {
            phrase = trimmed + "."   // the parser's Czech date form is "15.11."
        } else {
            if let shorthand = shorthand(trimmed, now: now, calendar: calendar) { return shorthand }
            phrase = withWeekdayPrefix(trimmed)
        }
        guard let suggestion = NaturalDateParser.parse(phrase, now: now, calendar: calendar) else { return .invalid }
        let leftover = NaturalDateParser.removingMatch(from: phrase, suggestion: suggestion)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard leftover.isEmpty else { return .invalid }

        // A time-only phrase already past today was rolled to tomorrow by the parser.
        if suggestion.hasTime { return .date(suggestion.date) }
        return .date(ScheduleDefaults.resolveDayOnly(suggestion.date, now: now, calendar: calendar))
    }

    /// The Set Date time field: a time and nothing else (`14`, `1430`, `14:30`, `14.30`, `2pm`,
    /// `2:30 pm`), today or tomorrow when already past; the caller keeps only its clock. A date
    /// phrase ("tomorrow", "fri", "+2h") is `.invalid` rather than its day's 9:00. A dotted pair
    /// is a time here even when it could be a day.month ("15.11" → 15:11): the field holds times.
    static func resolveTime(_ text: String, now: Date, calendar: Calendar = .current) -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        if let clock = clockShorthand(trimmed, now: now, calendar: calendar) { return clock }
        if let match = trimmed.wholeMatch(of: /(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)/.ignoresCase()),
           let written = Int(match.1), (1...12).contains(written) {
            let minute = match.2.flatMap { Int($0) } ?? 0
            let afternoon = match.3.lowercased() == "pm"
            let hour = written % 12 + (afternoon ? 12 : 0)
            return time(hour: hour, minute: minute, literal: true, now: now, calendar: calendar)
        }
        return .invalid
    }

    // MARK: - Picker-only shorthands

    /// nil = not a shorthand (let the parser try); `.invalid` = shaped like one but out of range
    /// ("2500", "25:00"), which the parser must not reinterpret either.
    private static func shorthand(_ text: String, now: Date, calendar: Calendar) -> Result? {
        if let clock = clockShorthand(text, now: now, calendar: calendar) { return clock }

        if let match = text.wholeMatch(of: /\+(\d{1,3})\s*(m|min|h|d)/.ignoresCase()), let amount = Int(match.1) {
            switch match.2.lowercased() {
            case "d":
                let day = calendar.date(byAdding: .day, value: amount, to: now) ?? now
                return .date(ScheduleDefaults.resolveDayOnly(calendar.startOfDay(for: day), now: now, calendar: calendar))
            case "h":
                return .date(now.addingTimeInterval(TimeInterval(amount) * 3600))
            default:
                return .date(now.addingTimeInterval(TimeInterval(amount) * 60))
            }
        }
        return nil
    }

    /// `14`, `06`, `930`, `1430`, `14:30`, `14.30`. Only a bare one- or two-digit hour without
    /// a leading zero gets the PM reading.
    private static func clockShorthand(_ text: String, now: Date, calendar: Calendar) -> Result? {
        if text.allSatisfy(\.isASCIIDigit) {
            switch text.count {
            case 1...2:
                let literal = text.count == 2 && text.hasPrefix("0")
                return time(hour: Int(text), minute: 0, literal: literal, now: now, calendar: calendar)
            case 3...4:
                let hour = Int(text.dropLast(2)), minute = Int(text.suffix(2))
                return time(hour: hour, minute: minute, literal: true, now: now, calendar: calendar)
            default:
                return nil
            }
        }

        if let match = text.wholeMatch(of: /(\d{1,2})[:.](\d{2})/) {
            return time(hour: Int(match.1), minute: Int(match.2), literal: true, now: now, calendar: calendar)
        }
        return nil
    }

    /// "15.11" / "1.12": a dot, a day 1…31 and a month 10…12 (see the type comment).
    private static func isDottedDayMonth(_ text: String) -> Bool {
        guard let match = text.wholeMatch(of: /(\d{1,2})\.(\d{2})/), let day = Int(match.1) else { return false }
        return NaturalDateParser.isBareDayMonth(day: day, secondPart: match.2)
    }

    /// The title parser only takes "fri" / "sat" after "on" / "next" ("sat", "sun", "wed" are
    /// ordinary words in a title). Here the whole input is a date, so a leading abbreviation is
    /// read as "on fri": "fri 2pm" works.
    private static func withWeekdayPrefix(_ text: String) -> String {
        guard let first = text.split(separator: " ", maxSplits: 1).first,
              weekdayAbbreviations.contains(first.lowercased()) else { return text }
        return "on " + text
    }

    private static let weekdayAbbreviations: Set<String> = [
        "mon", "tue", "tues", "wed", "weds", "thu", "thur", "thurs", "fri", "sat", "sun"
    ]

    /// Hour/minute today, or tomorrow when already past (the parser's time-only rule). `literal`
    /// = explicit minutes or a leading zero: no PM reading of 1…6.
    private static func time(hour: Int?, minute: Int?, literal: Bool, now: Date, calendar: Calendar) -> Result {
        guard let hour, let minute, (0...23).contains(hour), (0...59).contains(minute) else { return .invalid }
        let resolvedHour = literal ? hour : NaturalDateParser.disambiguate(hour)
        let today = calendar.startOfDay(for: now)
        let candidate = ScheduleDefaults.at(hour: resolvedHour, minute: minute, on: today, calendar: calendar)
        if candidate > now { return .date(candidate) }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return .date(ScheduleDefaults.at(hour: resolvedHour, minute: minute, on: tomorrow, calendar: calendar))
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
