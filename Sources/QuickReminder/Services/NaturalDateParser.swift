import Foundation

/// A date/time phrase recognised inside a piece of free text, together with the
/// absolute date it resolves to and the exact range it occupied in the original string.
struct DateSuggestion: Equatable, Sendable {
    /// The resolved absolute date/time.
    let date: Date
    /// `false` when only a day was recognised — the caller applies the shared default
    /// (`ScheduleDefaults.resolveDayOnly`, 9:00) in that case.
    let hasTime: Bool
    /// Range of the phrase inside the ORIGINAL text.
    let matchedRange: Range<String.Index>
    /// The phrase exactly as the user typed it, e.g. "tomorrow at 2pm", "zítra ve 14:00".
    let matchedText: String
}

/// Reminders-style natural language date parser for English and Czech.
///
/// Design notes / documented simplifications:
///
/// * Matching is case-insensitive and diacritics-insensitive, so "zitra" == "zítra".
///   The text is folded into a parallel string with an identical UTF-16 length, the
///   regular expressions run over that, and ranges are mapped back by UTF-16 offset.
/// * **"next X" == "X"**: both `friday` and `next friday` resolve to the next occurrence
///   *strictly after* today. The same holds for Czech `pátek` / `příští pátek`. This keeps
///   the behaviour predictable; the "the friday after the coming one" reading is not implemented.
/// * **Missing a date beats corrupting a title.** Forms that are also ordinary words or
///   numbers only count with context:
///   - **Bare numbers are never times.** `at 2` needs `at` / `v` / `ve` / `od` / `do` / `kolem`,
///     or am/pm, or a `:` minute separator, or a day-part suffix ("v 8 ráno"). So "buy 2 apples",
///     "iPhone 17" and "call 5 people" produce no match.
///   - A **bare hour after a preposition** ("at 5", "ve 3") must end the text or a clause, start
///     the title, carry a unit ("v 8 hodin", "at 3 o'clock"), come before a joining word ("at 5
///     with Anna", "v 7 u kina") or sit next to another date phrase; "look at 5 houses" and
///     "byt v 3 patře" do not match. A number that belongs to something else ("do 20 %", "v 3.
///     patře", "do 2,5") is never an hour.
///   - **od / do** mostly introduce limits: a bare hour counts only at the end ("do 5") or next to
///     a day, "do 15." is the 15th and no time, and "do 15.12" is 15 December. "od 9 do 17" is due
///     at its start when a day, minutes or "hodin" mark it as a time range; "do 17" stays in the title.
///     "od 20 do 24.12." is a date range (24 Dec), see `timeRanges`.
///   - **Dotted minutes** ("12.30") need a time preposition, am/pm or a day right before them:
///     "v 12.30" and "zítra 14.30" are times, "Refund 12.50" (also before "tomorrow") is not.
///     A bare `D.MM` whose second part is 10…12 is a Czech day.month, like the Set Date field
///     ("zubař 15.11" → 15 Nov, "v 15.11" → 15:11), except right after a day ("zítra 10.12"
///     → 10:12 that day).
///   - A **colon** pair is always a time ("15:30", and so "ratio 16:10" too).
///   - English **day-part words** ("morning", "evening", "night") need a day ("tomorrow
///     morning") or "in the" / "this" / "at night"; "Good morning email" stays a title. Czech
///     day parts ("ráno", "večer") stand on their own.
///   - **Slash dates** must end the text or a clause, follow a date preposition ("on 3/12") or
///     sit next to another date phrase; "Buy 1/2 kg flour" and "24/7" are never dates.
/// * **Hours**: explicit minutes ("v 6:00", "v 12.30") or a leading zero ("v 05", "at 05:15")
///   are literal 24-hour times. A bare hour without am/pm or a day part is ambiguous: 1…6 are
///   read as PM ("at 3" → 15:00, "v půl třetí" → 14:30), 7…12 literally ("at 9" → 09:00).
///   English H:MM follows the bare-hour rule ("at 3:30", "tomorrow 3:30" → 15:30), so it agrees
///   with "at 3"; text with no language signal ("6:00", "vlak 5:30") is literal. An adjacent
///   day part re-reads any clock time without am/pm or a leading zero: evening / afternoon /
///   tonight move it to the PM ("tonight at 8" → 20:00, "tonight at 6:30" → 18:30), morning keeps
///   it AM ("tomorrow morning at 5" → 05:00, "půl třetí ráno" → 02:30). Hour 12 is left alone
///   even next to an evening word — "v 12 večer" stays 12:00, because both readings (noon,
///   midnight) are guesses and noon is the safer one.
/// * **Slash dates** (`3/12`) are read as month/day for English text and day/month when the
///   text carries Czech signals (Czech diacritics or a Czech word). Dotted dates (`3.12.`)
///   are always day/month.
/// * **Invalid calendar dates never roll over.** "31. února" / "30.2." produce no match at all
///   instead of silently becoming March. "29.2." with no year walks forward to the next leap
///   year (2028). A written-out year must be a `20xx` within ±10 years of `now`; a spaced year
///   outside that window is left in the title and the day and month resolve on their own
///   ("12 March 2099 units" → 12 March, "2099 units" stays). A year glued into a dotted date
///   ("12.3.2040") makes the whole date invalid.
/// * **Missing year** → the first valid occurrence from this year up to +8 years that is not
///   in the past.
/// * **Past times**: a time without a day that already lies in the past today rolls over to
///   tomorrow. A named day keeps the day the user said ("today at 8" in the evening stays
///   today). A bare "tonight" after 20:00 is the next :00 / :30 at least 15 minutes ahead
///   (`ScheduleDefaults.nextSlot`).
/// * **DST**: a time that does not exist on a spring-forward day shifts by the gap (02:30 →
///   03:30), through `ScheduleDefaults.at`, exactly like the Set Date controls.
/// * Day-sized relative offsets ("in 3 days", "za týden") return the start of that day with
///   `hasTime == false`; hour/minute offsets keep the exact time. A day-sized offset merges
///   with an adjacent time on either side ("in 2 days at 3pm", "at 3pm in 2 days").
/// * Only the RIGHT-MOST phrase is returned, so "Call mom tomorrow 2pm" strips the tail.
///   One phrase is a run of directly ADJACENT pieces, at most one each of a day, a day part and
///   a clock time ("tomorrow morning at 9", "zítra večer v 8"), so in "tomorrow buy milk
///   at 2pm" the 2pm is resolved on its own (today/tomorrow by clock) and "tomorrow" stays in
///   the title. Keeping the merge strictly adjacent is what makes the stripped title predictable.
enum NaturalDateParser {

    // MARK: - Public API

    /// Finds the LAST (right-most) date/time phrase in `text`. Returns nil if none.
    /// Only the right-most phrase matters, and the parser runs on every keystroke on the main
    /// thread, so pathological pastes are cut off instead of stalling the UI.
    static let maxLengthUTF16 = 1_000

    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> DateSuggestion? {
        guard text.utf16.count <= maxLengthUTF16 else { return nil }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let normalized = normalize(text)
        let czech = looksCzech(original: text, normalized: normalized)

        let offsets = offsetCandidates(normalized, now: now, calendar: calendar)
        let foundDays = dayCandidates(normalized, now: now, calendar: calendar, czech: czech)
            .filter { !overlaps($0.range, offsets) }
        // "od 9 do 17": settled before days and times compete for its two ends.
        let numeric = matches(numericTimeRegex, normalized)
        let (ranges, dateRangeStarts) = timeRanges(numeric, days: foundDays, in: normalized)
        let allDays = foundDays.filter { day in !ranges.contains { $0.covers(day.range) } }
        // "zítra 10.12": right after a day, a bare D.10–D.12 is that day's time, not a second date.
        var days = allDays.filter { candidate in
            !(candidate.isBareDayMonth && allDays.contains { other in
                !other.isBareDayMonth && adjacent(other.range, candidate.range, in: normalized)
            })
        }
        var times = timeCandidates(normalized, original: text, czech: czech, numeric: numeric, ranges: ranges)
            .filter { !overlaps($0.range, offsets) && !overlaps($0.range, days) && !dateRangeStarts.contains($0.range) }
        // "od 14:00 do 16:00 v pátek": the day after the range is due at the range's start. The
        // range itself stays in the title, as its end could not be kept otherwise.
        for range in ranges {
            guard let start = times.firstIndex(where: { $0.range == range.start.range }),
                  case let .clock(time) = times[start].payload,
                  !days.contains(where: { adjacent($0.range, range.start.range, in: normalized) }),
                  let next = days.firstIndex(where: { adjacent(range.end.range, $0.range, in: normalized) }),
                  case var .day(info) = days[next].payload else { continue }
            info.rangeStart = time
            days[next].payload = .day(info)
            times.remove(at: start)
        }

        let all = (offsets + days + times).sorted { $0.range.location < $1.range.location }
        // A phrase made only of pieces that need context and lack it ("look at 5 houses",
        // "Good morning", "1/2 kg") is an ordinary title word, not a date.
        let phrases = clustered(all, in: normalized).filter { phrase in
            phrase.contains { !$0.needsAnchor || $0.anchored }
        }
        guard let phrase = phrases.last, let first = phrase.first, let last = phrase.last else { return nil }
        let (date, hasTime) = resolve(phrase, now: now, calendar: calendar)

        guard let swiftRange = Range(union(first.range, last.range), in: text) else { return nil }
        return DateSuggestion(date: date,
                              hasTime: hasTime,
                              matchedRange: swiftRange,
                              matchedText: String(text[swiftRange]))
    }

    /// Returns `text` with the matched phrase removed and whitespace collapsed.
    ///
    /// Only the single word directly BEFORE the removed range is dropped, and only when it is a
    /// preposition left dangling by the removal ("Review this by friday" → "Review this",
    /// "odevzdat do 5. prosince" → "odevzdat"). Words that carry meaning in a title — "this",
    /// "the", "next", "in" — are always kept, so "check in tomorrow" stays "check in".
    /// Only punctuation attached to the phrase goes with it: a separator right after it
    /// ("ve 14.30.", "tomorrow, buy milk", "tomorrow!"), one leading into it when it ends the
    /// title ("Buy milk, tomorrow" → "Buy milk"), and brackets or quotes wrapped around exactly
    /// the phrase ("Call Bob (tomorrow)"). The rest of the title keeps its punctuation:
    /// "Call Bob (urgent) tomorrow" → "Call Bob (urgent)", "tomorrow is it done?" → "is it done?".
    static func removingMatch(from text: String, suggestion: DateSuggestion) -> String {
        var head = Substring(text[text.startIndex..<suggestion.matchedRange.lowerBound])
        var tail = Substring(text[suggestion.matchedRange.upperBound...])
        while head.last?.isWhitespace == true { head.removeLast() }
        while tail.first?.isWhitespace == true { tail.removeFirst() }

        // "(tomorrow)": the pair wrapped the phrase alone.
        if let open = head.last, let close = tail.first, closingPair[open] == close {
            head.removeLast()
            tail.removeFirst()
        }
        // "ve 14.30." leaves a lone "." behind; so does "tomorrow, buy milk".
        while let first = tail.first, first.isWhitespace || separatorPunctuation.contains(first) {
            tail.removeFirst()
        }

        var words = head.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if let last = words.last {
            let bare = bareWord(last)
            if bare.isEmpty || danglingPrepositions.contains(normalize(bare)) { words.removeLast() }
        }
        // "Buy milk, tomorrow": the comma only led into the phrase that ended the title.
        if tail.isEmpty, let last = words.last {
            var trimmed = Substring(last)
            while let end = trimmed.last, leadInPunctuation.contains(end) { trimmed.removeLast() }
            if trimmed.isEmpty { words.removeLast() } else { words[words.count - 1] = String(trimmed) }
        }
        words += tail.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        return words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Internal model

    private struct TimeInfo {
        var hour: Int
        var minute: Int
        /// The hour as written when nothing in the phrase pinned it down (no am/pm, no day-part
        /// suffix, no leading zero), so an adjacent day part may re-read it: "tonight at 8" →
        /// 20:00, "tomorrow morning at 5" → 05:00. nil = `hour` is final.
        var flexibleHour: Int?
    }

    private struct DayInfo {
        var startOfDay: Date
        /// "tonight" carries its own time (20:00).
        var impliedTime: TimeInfo?
        /// The start of a time range right before the day ("od 14 do 16 v pátek").
        var rangeStart: TimeInfo?
    }

    /// "od 9 do 17": due at `start`; `end` is no time of its own and stays in the title.
    private struct TimeRange {
        let start: NSTextCheckingResult
        let end: NSTextCheckingResult
        func covers(_ range: NSRange) -> Bool {
            NSIntersectionRange(start.range, range).length > 0 || NSIntersectionRange(end.range, range).length > 0
        }
    }

    private struct Candidate {
        enum Payload {
            case day(DayInfo)
            /// A clock time: "at 9", "14:30", "půl třetí", "noon".
            case clock(TimeInfo)
            /// A day part: "morning", "večer", "in the evening". Gives its own time, or the
            /// context for an adjacent clock time.
            case dayPart(TimeInfo)
            case offset(Date, Bool)
        }
        var range: NSRange
        var payload: Payload
        /// Also an ordinary word or number ("at 5", "morning", "1/2"): only a date when
        /// `anchored` or next to a piece that does not need an anchor.
        var needsAnchor = false
        var anchored = false
        /// Dotted minutes with nothing in front ("14.30"): a time only right after a day or day
        /// part ("zítra 14.30"); anywhere else ("Refund 12.50") it is dropped.
        var needsPrecedingDay = false
        /// A bare "15.11" day.month, which yields to the time reading right after a day.
        var isBareDayMonth = false

        /// The slot a piece fills in a phrase; a phrase holds at most one of each.
        var slot: Int {
            switch payload {
            case .day: return 0
            case let .offset(_, hasTime): return hasTime ? 3 : 0
            case .dayPart: return 1
            case .clock: return 2
            }
        }
    }

    /// Groups the sorted candidates into phrases: runs of adjacent pieces, at most one per slot.
    /// An exact hour/minute offset ("in 2 hours") never merges.
    private static func clustered(_ candidates: [Candidate], in normalized: String) -> [[Candidate]] {
        var phrases: [[Candidate]] = []
        for candidate in candidates {
            if var phrase = phrases.last, let previous = phrase.last,
               adjacent(previous.range, candidate.range, in: normalized),
               candidate.slot != 3, !phrase.contains(where: { $0.slot == 3 || $0.slot == candidate.slot }),
               !candidate.needsPrecedingDay || previous.slot <= 1 {
                phrase.append(candidate)
                phrases[phrases.count - 1] = phrase
            } else if !candidate.needsPrecedingDay {
                phrases.append([candidate])
            }
        }
        return phrases
    }

    /// The date a phrase stands for, and whether it carries a time.
    private static func resolve(_ phrase: [Candidate], now: Date, calendar: Calendar) -> (Date, Bool) {
        var day: DayInfo?
        var part: TimeInfo?
        var clock: TimeInfo?
        for piece in phrase {
            switch piece.payload {
            case let .offset(date, true):
                return (date, true)
            case let .offset(date, false):
                day = DayInfo(startOfDay: calendar.startOfDay(for: date), impliedTime: nil)
            case let .day(info):
                day = info
            case let .dayPart(time):
                part = time
            case let .clock(time):
                clock = time
            }
        }

        if let clock = clock ?? day?.rangeStart {
            let time = reading(clock, in: part ?? day?.impliedTime)
            if let day { return (apply(time, to: day.startOfDay, calendar: calendar), true) }
            return (timeOnly(time, now: now, calendar: calendar), true)
        }
        if let part {
            if let day { return (apply(part, to: day.startOfDay, calendar: calendar), true) }
            return (timeOnly(part, now: now, calendar: calendar), true)
        }
        guard let day else { return (now, false) }   // unreachable: a phrase has a piece
        if let implied = day.impliedTime {
            // "tonight" once 20:00 has passed: the next slot, never a time in the past.
            let date = apply(implied, to: day.startOfDay, calendar: calendar)
            return (date > now ? date : ScheduleDefaults.nextSlot(after: now, calendar: calendar), true)
        }
        return (day.startOfDay, false)
    }

    /// A clock time read in the light of an adjacent day part (see the type doc).
    private static func reading(_ time: TimeInfo, in context: TimeInfo?) -> TimeInfo {
        guard let written = time.flexibleHour, let context else { return time }
        var time = time
        if context.hour > 12 {
            time.hour = written < 12 ? written + 12 : written
        } else if (1...11).contains(context.hour) {
            time.hour = written
        }
        return time
    }

    // MARK: - Normalisation

    /// Lowercases and strips diacritics while guaranteeing the UTF-16 length is preserved,
    /// so ranges found in the normalised string are valid in the original one.
    private static func normalize(_ text: String) -> String {
        // Fast path: fold the whole string at once; fall back to per-character folding only when
        // some character would change its UTF-16 length (the range mapping depends on it).
        // Equal totals only prove 1:1 alignment when nothing can shrink (e.g. a decomposed
        // accent, 2 → 1) while something else grows (ß → ss): so require one UTF-16 unit per
        // Character before trusting the whole-string fold.
        if text.utf16.count == text.count {
            let whole = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if whole.utf16.count == text.utf16.count { return whole }
        }
        var out = String()
        out.reserveCapacity(text.count)
        for character in text {
            let source = String(character)
            let folded = source.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            out += folded.utf16.count == source.utf16.count ? folded : source.lowercased()
        }
        return out
    }

    private static let danglingPunctuation: Set<Character> = [
        ",", ".", ";", ":", "!", "?", "-", "–", "—", "(", ")", "[", "]", "{", "}", "\"", "'"
    ]

    /// Punctuation directly after a removed phrase that belonged to it ("tomorrow, …", "14.30.").
    private static let separatorPunctuation: Set<Character> = [",", ".", ";", ":", "!", "?", "-", "–", "—"]

    /// Punctuation that only led into a phrase that ended the title ("Buy milk, tomorrow").
    private static let leadInPunctuation: Set<Character> = [",", ";", ":", "-", "–", "—"]

    /// Brackets and quotes that may wrap exactly the phrase ("Call Bob (tomorrow)").
    private static let closingPair: [Character: Character] = [
        "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "„": "“", "“": "”"
    ]

    /// Words that make a following slash date a date ("on 3/12", "do 3/12").
    private static let datePrepositions: Set<String> = [
        "on", "by", "until", "till", "due", "for", "do", "na", "od", "k", "ke"
    ]

    /// Words that are meaningless on their own once the date phrase after them is gone.
    /// Deliberately NO determiners or adverbs ("the", "this", "next", "in", "tento", "příští"):
    /// those are ordinary title words and removing them mangled titles like "check in tomorrow".
    private static let danglingPrepositions: Set<String> = [
        "at", "on", "by", "for", "until", "till",
        "v", "ve", "o", "do", "na", "za", "od"
    ]

    private static func bareWord(_ word: String) -> String {
        var slice = Substring(word)
        while let first = slice.first, danglingPunctuation.contains(first) { slice.removeFirst() }
        while let last = slice.last, danglingPunctuation.contains(last) { slice.removeLast() }
        return String(slice)
    }


    private static let czechHintWords: Set<String> = [
        "zitra", "zejtra", "dnes", "dneska", "pozitri", "vcera",
        "tyden", "tydne", "tydnu", "tydny", "mesic", "mesice",
        "hodina", "hodinu", "hodiny", "hodin", "minuta", "minutu", "minuty", "minut",
        "rano", "vecer", "vecera", "odpoledne", "dopoledne", "poledne", "pulnoc", "pulnoci", "pul",
        "pondeli", "pondelek", "utery", "streda", "stredu", "ctvrtek", "patek",
        "sobota", "sobotu", "nedele", "nedeli", "vikend", "vikendu",
        "pristi", "tento", "tuto", "ve", "za", "schuzka", "zubar", "lekar", "koupit", "zavolat", "napsat",
        "poslat", "odeslat", "volat", "zaplatit", "objednat", "vyzvednout", "udelat", "odevzdat", "dokoncit",
        "vlak", "sraz", "porada", "obed", "oslava", "kino", "trenink"
    ]

    private static let czechDiacritics = Set("áčďéěíňóřšťúůýžÁČĎÉĚÍŇÓŘŠŤÚŮÝŽ")

    private static func looksCzech(original: String, normalized: String) -> Bool {
        if original.contains(where: { czechDiacritics.contains($0) }) { return true }
        let words = normalized.split(whereSeparator: { !$0.isLetter })
        return words.contains { czechHintWords.contains(String($0)) }
    }

    /// English words that mark a title without Czech signals as English, so "tomorrow 3:30" reads
    /// like "at 3". Words that are also Czech ("on", "to", "do", "a") are left out; English words common in
    /// Czech titles ("email") are outvoted by any Czech word (`czechHintWords`): a title with no
    /// signal keeps the literal time ("vlak 5:30").
    private static let englishHintWords: Set<String> = Set([
        "today", "tonight", "tomorrow", "tmrw", "tmr", "next", "this", "weekend", "week", "month",
        "morning", "afternoon", "evening", "night",
        "at", "by", "the", "with", "for", "and", "from", "until", "till", "about", "my", "of",
        "call", "meet", "meeting", "buy", "pick", "pickup", "send", "email", "finish", "pay", "book", "check",
        "bring", "drop", "return", "submit", "visit", "walk", "clean", "remind", "ask", "order",
        "dentist", "doctor", "haircut", "breakfast", "lunch", "dinner", "coffee", "school", "class",
        "appointment", "interview", "practice", "workout", "game", "flight", "train", "kids", "report"
    ]).union(["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"])

    private static func looksEnglish(_ normalized: String) -> Bool {
        normalized.split { !$0.isLetter }.contains { englishHintWords.contains(String($0)) }
    }

    // MARK: - Regex helpers

    private static func makeRegex(_ pattern: String) -> NSRegularExpression {
        // Patterns are compile-time constants; a failure here is a programming error.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: [])
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> [NSTextCheckingResult] {
        let full = NSRange(location: 0, length: text.utf16.count)
        return regex.matches(in: text, options: [], range: full)
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let range = match.range(at: index)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
        return String(text[swiftRange])
    }

    private static func overlaps(_ range: NSRange, _ others: [Candidate]) -> Bool {
        others.contains { NSIntersectionRange($0.range, range).length > 0 }
    }

    private static func dedupe(_ items: [Candidate]) -> [Candidate] {
        let sorted = items.sorted { lhs, rhs in
            if lhs.range.location != rhs.range.location { return lhs.range.location < rhs.range.location }
            return lhs.range.length > rhs.range.length
        }
        var result: [Candidate] = []
        for candidate in sorted {
            if result.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) { continue }
            result.append(candidate)
        }
        return result
    }

    private static func union(_ lhs: NSRange, _ rhs: NSRange) -> NSRange {
        let location = min(lhs.location, rhs.location)
        let end = max(lhs.location + lhs.length, rhs.location + rhs.length)
        return NSRange(location: location, length: end - location)
    }

    /// True when only whitespace / a comma separates the two ranges.
    private static func adjacent(_ lhs: NSRange, _ rhs: NSRange, in normalized: String) -> Bool {
        let start = lhs.location + lhs.length
        let length = rhs.location - start
        guard length >= 0, length <= 3 else { return false }
        let gapRange = NSRange(location: start, length: length)
        guard let swiftRange = Range(gapRange, in: normalized) else { return false }
        return normalized[swiftRange].allSatisfy { $0.isWhitespace || $0 == "," }
    }

    // MARK: - Word lists

    private static let boundaryBefore = "(?<![\\p{L}])"
    private static let boundaryAfter = "(?![\\p{L}])"

    private static let weekdayNumbers: [String: Int] = [
        "sunday": 1, "sun": 1, "nedele": 1, "nedeli": 1,
        "monday": 2, "mon": 2, "pondeli": 2, "pondelek": 2, "pondelka": 2,
        "tuesday": 3, "tues": 3, "tue": 3, "utery": 3, "uterek": 3, "uterka": 3,
        "wednesday": 4, "weds": 4, "wed": 4, "streda": 4, "stredu": 4, "stredy": 4,
        "thursday": 5, "thurs": 5, "thur": 5, "thu": 5, "ctvrtek": 5, "ctvrtka": 5,
        "friday": 6, "fri": 6, "patek": 6, "patku": 6,
        "saturday": 7, "sat": 7, "sobota": 7, "sobotu": 7, "soboty": 7
    ]

    private static let monthNumbers: [String: Int] = [
        "january": 1, "jan": 1, "ledna": 1, "leden": 1,
        "february": 2, "feb": 2, "unora": 2, "unor": 2,
        "march": 3, "mar": 3, "brezna": 3, "brezen": 3,
        "april": 4, "apr": 4, "dubna": 4, "duben": 4,
        "may": 5, "kvetna": 5, "kveten": 5,
        "june": 6, "jun": 6, "cervna": 6, "cerven": 6,
        "july": 7, "jul": 7, "cervence": 7, "cervenec": 7,
        "august": 8, "aug": 8, "srpna": 8, "srpen": 8,
        "september": 9, "sept": 9, "sep": 9, "zari": 9,
        "october": 10, "oct": 10, "rijna": 10, "rijen": 10,
        "november": 11, "nov": 11, "listopadu": 11, "listopad": 11,
        "december": 12, "dec": 12, "prosince": 12, "prosinec": 12
    ]

    /// Ordered longest-first so the alternation prefers the full word. Full names may stand
    /// alone; three/four-letter abbreviations ("sat", "sun", "mon", "wed" are ordinary words)
    /// only count after a prefix such as "on" / "next".
    private static let weekdayFullAlternation = weekdayNumbers.keys.filter { $0.count > 4 }.sorted { $0.count > $1.count }.joined(separator: "|")
    private static let weekdayAbbrevAlternation = weekdayNumbers.keys.filter { $0.count <= 4 }.sorted { $0.count > $1.count }.joined(separator: "|")
    private static let monthAlternation = monthNumbers.keys.sorted { $0.count > $1.count }.joined(separator: "|")

    private static let czechHalfOrdinals: [String: Int] = [
        "jedne": 1, "druhe": 2, "treti": 3, "ctvrte": 4, "pate": 5, "seste": 6,
        "sedme": 7, "osme": 8, "devate": 9, "desate": 10, "jedenacte": 11, "dvanacte": 12
    ]

    private static let dayPartTimes: [String: TimeInfo] = [
        "rano": TimeInfo(hour: DayPart.morningHour, minute: 0),
        "dopoledne": TimeInfo(hour: 10, minute: 0),
        "poledne": TimeInfo(hour: 12, minute: 0),
        "odpoledne": TimeInfo(hour: DayPart.afternoonHour, minute: 0),
        "vecer": TimeInfo(hour: DayPart.eveningHour, minute: 0),
        "vecera": TimeInfo(hour: DayPart.eveningHour, minute: 0),
        "pulnoc": TimeInfo(hour: 0, minute: 0),
        "pulnoci": TimeInfo(hour: 0, minute: 0),
        "noon": TimeInfo(hour: 12, minute: 0),
        "midnight": TimeInfo(hour: 0, minute: 0),
        "morning": TimeInfo(hour: DayPart.morningHour, minute: 0),
        "afternoon": TimeInfo(hour: DayPart.afternoonHour, minute: 0),
        "evening": TimeInfo(hour: DayPart.eveningHour, minute: 0),
        "night": TimeInfo(hour: DayPart.nightHour, minute: 0)
    ]

    // MARK: - Compiled patterns

    private static let relativeDayRegex = makeRegex(
        boundaryBefore
        + "(?:(?:next|pristi)\\s+(?:weekend|week|tyden|month|mesic)"
        + "|day\\s+after\\s+tomorrow"
        + "|pozitri"
        + "|tomorrow|tmrw|tmr|zitra|zejtra"
        + "|tonight"
        + "|today|dneska|dnes"
        + "|(?:this\\s+|tento\\s+|toto\\s+|o\\s+)?(?:weekend|vikendu|vikend))"
        + boundaryAfter
    )

    private static let weekdayRegex = makeRegex(
        boundaryBefore
        + "(?:"
        + "(?:(?:on|next|this|upcoming|v|ve|pristi|tento|tuto)\\s+)?(" + weekdayFullAlternation + ")"
        + "|(?:on|next|this|upcoming|v|ve|pristi|tento|tuto)\\s+(" + weekdayAbbrevAlternation + ")"
        + ")"
        + boundaryAfter
    )

    /// "od pondělí do pátku": 1 = the end.
    private static let weekdayRangeRegex = makeRegex(
        boundaryBefore + "od\\s+(?:" + weekdayFullAlternation + ")\\s+do\\s+(" + weekdayFullAlternation + ")" + boundaryAfter
    )

    /// A written-out year is only accepted in this century; `resolveDate` narrows it further
    /// to ±10 years of `now`, so stray numbers ("12 March 1000 items") never become years.
    private static let yearPattern = "20\\d{2}"

    /// "12.3.", "12. 3.", "12.3.2026"
    private static let dottedDateRegex = makeRegex(
        "(?<![\\p{L}\\d.])(\\d{1,2})\\.\\s?(\\d{1,2})\\.(?:\\s?(" + yearPattern + "))?(?![\\d])"
    )

    /// "15.11", "1.12" with no trailing dot: 1 = a time preposition (then it is a time, not a
    /// date), 2 = day, 3 = the two-digit second part.
    private static let bareDayMonthRegex = makeRegex(
        "(?<![\\p{L}\\d.])(?:(at|v|ve|od|do|kolem)\\s+)?(\\d{1,2})\\.(\\d{2})(?!\\d|\\.\\d)"
    )

    /// `D.MM` without a trailing dot reads as a Czech day.month when the second part is 10…12
    /// and the first a day ("15.11", "24.12", "1.12"); anything else ("14.30", "8.05") is not a
    /// date. Shared with the Set Date field (`ScheduleInput`) so the title and the field agree.
    static func isBareDayMonth(day: Int, secondPart: Substring) -> Bool {
        guard secondPart.count == 2, let month = Int(secondPart) else { return false }
        return (1...31).contains(day) && (10...12).contains(month)
    }

    /// "3/12", "3/12/2026"
    private static let slashDateRegex = makeRegex(
        "(?<![\\p{L}\\d/])(\\d{1,2})/(\\d{1,2})(?:/(" + yearPattern + "))?(?![\\d/])"
    )

    /// "12 March", "12. března", "12 March 2027"
    private static let dayMonthRegex = makeRegex(
        "(?<![\\p{L}\\d])(\\d{1,2})\\.?\\s+(" + monthAlternation + ")" + boundaryAfter
        + "(?:\\s+(" + yearPattern + ")(?!\\d))?"
    )

    /// "March 12", "Mar 12th", "March 12, 2027"
    private static let monthDayRegex = makeRegex(
        boundaryBefore + "(" + monthAlternation + ")\\s+(\\d{1,2})(?:st|nd|rd|th)?(?![\\p{L}\\d])"
        + "(?:,?\\s+(" + yearPattern + ")(?!\\d))?"
    )

    /// Groups 1–2 and 6: day parts that stand alone; 3–5: fixed clock times; 7: an English
    /// day-part word that is also an ordinary word, a date only next to a day.
    private static let timeWordRegex = makeRegex(
        boundaryBefore
        + "(?:(?:in\\s+the|this)\\s+(morning|afternoon|evening)"
        + "|at\\s+(night)"
        + "|(?:at\\s+)?(noon|midnight)"
        + "|(?:v\\s+)?(poledne)"
        + "|(?:o\\s+)?(pulnoci|pulnoc)"
        + "|(rano|dopoledne|odpoledne|vecera|vecer)"
        + "|(morning|afternoon|evening|night))"
        + boundaryAfter
    )

    /// The day-part suffix shared by the numeric and half-hour time patterns ("ve 2 odpoledne",
    /// "půl třetí odpoledne", "at 3 in the afternoon").
    private static let dayPartSuffixPattern =
        "(rano|dopoledne|odpoledne|vecera|vecer|morning|afternoon|evening|night"
        + "|in\\s+the\\s+morning|in\\s+the\\s+afternoon|in\\s+the\\s+evening)" + boundaryAfter

    /// "v půl třetí", "půl třetí odpoledne" → 14:30
    private static let halfHourRegex = makeRegex(
        boundaryBefore + "(?:v\\s+)?pul\\s+(" + czechHalfOrdinals.keys.sorted { $0.count > $1.count }.joined(separator: "|") + ")" + boundaryAfter
        + "(?:\\s+" + dayPartSuffixPattern + ")?"
    )

    /// 1: at/v/ve/od/do/kolem  2: hour  3: minutes after ':'  4: minutes after '.'  5: am/pm
    /// 6: an hour unit ("hodin", "h", "o'clock")  7: day-part suffix
    ///
    /// The minute lookahead `(?!\d|\.\d)` tolerates a sentence-final period ("ve 14.30.") while
    /// still refusing the middle of a dotted date ("12.30.2026").
    private static let numericTimeRegex = makeRegex(
        "(?<![\\p{L}\\d])(?:(at|v|ve|od|do|kolem)\\s+)?(\\d{1,2})(?::(\\d{2})|\\.(\\d{2})(?!\\d|\\.\\d))?(?!\\d)"
        + "(?:\\s*(am|pm|a\\.m\\.?|p\\.m\\.?)(?![\\p{L}]))?"
        + "(?:\\s*(hodin[auye]?|hod\\.?|h|o['’]clock)(?![\\p{L}\\d]))?"
        + "(?:\\s+" + dayPartSuffixPattern + ")?"
    )

    private static let englishOffsetRegex = makeRegex(
        boundaryBefore + "in\\s+(?:(\\d{1,3})|an|a)\\s+(hours|hour|hrs|hr|minutes|minute|mins|min|days|day|weeks|week|months|month)" + boundaryAfter
    )

    private static let czechOffsetRegex = makeRegex(
        boundaryBefore + "za\\s+(?:(\\d{1,3})\\s+)?(hodinu|hodiny|hodin|minutu|minuty|minut|dny|dni|dnu|den|tydny|tydnu|tyden|mesice|mesicu|mesic)" + boundaryAfter
    )

    // MARK: - Day candidates

    private static func dayCandidates(_ text: String, now: Date, calendar: Calendar, czech: Bool) -> [Candidate] {
        var found: [Candidate] = []

        for match in matches(relativeDayRegex, text) {
            guard let phrase = group(match, 0, in: text) else { continue }
            if let info = relativeDay(phrase, now: now, calendar: calendar) {
                found.append(Candidate(range: match.range, payload: .day(info)))
            }
        }

        // "od pondělí do pátku" starts on Monday; this week's Friday would lie before it. The end
        // stays in the title.
        let weekdayRangeEnds = matches(weekdayRangeRegex, text).map { $0.range(at: 1) }
        for match in matches(weekdayRegex, text) {
            guard !weekdayRangeEnds.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { continue }
            guard let name = group(match, 1, in: text) ?? group(match, 2, in: text),
                  let weekday = weekdayNumbers[name] else { continue }
            let start = nextWeekday(weekday, after: now, calendar: calendar)
            found.append(Candidate(range: match.range, payload: .day(DayInfo(startOfDay: start, impliedTime: nil))))
        }

        for match in matches(dottedDateRegex, text) {
            guard let day = group(match, 1, in: text).flatMap(Int.init),
                  let month = group(match, 2, in: text).flatMap(Int.init) else { continue }
            let year = group(match, 3, in: text).flatMap(Int.init)
            if let date = resolveDate(day: day, month: month, year: year, now: now, calendar: calendar) {
                found.append(Candidate(range: match.range, payload: .day(DayInfo(startOfDay: date, impliedTime: nil))))
            }
        }

        for match in matches(bareDayMonthRegex, text) {
            // After a time preposition "v 15.11" is 15:11 (`timeCandidates`).
            // "do 15.12" / "od 24.12" is a deadline or a start date.
            let prefix = group(match, 1, in: text)
            guard prefix == nil || prefix == "do" || prefix == "od",
                  !isAmount(match.range, in: text),
                  // "do 15.12. 2027": the dotted date above has the dot and the year too.
                  !overlaps(match.range, found),
                  let day = group(match, 2, in: text).flatMap(Int.init),
                  let second = group(match, 3, in: text),
                  isBareDayMonth(day: day, secondPart: Substring(second)),
                  let month = Int(second),
                  let date = resolveDate(day: day, month: month, year: nil, now: now, calendar: calendar) else { continue }
            found.append(Candidate(range: match.range, payload: .day(DayInfo(startOfDay: date, impliedTime: nil)),
                                   isBareDayMonth: true))
        }

        for match in matches(slashDateRegex, text) {
            guard let first = group(match, 1, in: text).flatMap(Int.init),
                  let second = group(match, 2, in: text).flatMap(Int.init),
                  !(first == 24 && second == 7) else { continue }   // "24/7" is never a date
            let year = group(match, 3, in: text).flatMap(Int.init)
            let day = czech ? first : second
            let month = czech ? second : first
            if let date = resolveDate(day: day, month: month, year: year, now: now, calendar: calendar) {
                // "1/2 kg" is a fraction: a slash date needs a clause end, a date preposition
                // or an adjacent date phrase.
                let anchored = endsClause(match.range, in: text) || followsDatePreposition(match.range, in: text)
                found.append(Candidate(range: match.range, payload: .day(DayInfo(startOfDay: date, impliedTime: nil)),
                                       needsAnchor: true, anchored: anchored))
            }
        }

        for match in matches(dayMonthRegex, text) {
            guard let day = group(match, 1, in: text).flatMap(Int.init),
                  let name = group(match, 2, in: text), let month = monthNumbers[name] else { continue }
            if let candidate = spacedDate(match, day: day, month: month, in: text, now: now, calendar: calendar) {
                found.append(candidate)
            }
        }

        for match in matches(monthDayRegex, text) {
            guard let name = group(match, 1, in: text), let month = monthNumbers[name],
                  let day = group(match, 2, in: text).flatMap(Int.init) else { continue }
            if let candidate = spacedDate(match, day: day, month: month, in: text, now: now, calendar: calendar) {
                found.append(candidate)
            }
        }

        return dedupe(found)
    }

    /// "12 March 2027" / "March 12, 2027" (year in group 3). A written-out year outside the
    /// window is not part of the phrase: "12 March 2099 units" is 12 March, "2099 units" stays.
    private static func spacedDate(_ match: NSTextCheckingResult, day: Int, month: Int, in text: String,
                                   now: Date, calendar: Calendar) -> Candidate? {
        let year = group(match, 3, in: text).flatMap(Int.init)
        if let date = resolveDate(day: day, month: month, year: year, now: now, calendar: calendar) {
            return Candidate(range: match.range, payload: .day(DayInfo(startOfDay: date, impliedTime: nil)))
        }
        guard let year, !yearInWindow(year, now: now, calendar: calendar),
              let date = resolveDate(day: day, month: month, year: nil, now: now, calendar: calendar) else { return nil }
        // Cut the phrase before the year and the ", " / " " that led to it.
        let units = Array(text.utf16)
        var end = match.range(at: 3).location
        while end > match.range.location, [0x20, 0x2C, 0x09, 0xA0].contains(units[end - 1]) { end -= 1 }
        return Candidate(range: NSRange(location: match.range.location, length: end - match.range.location),
                         payload: .day(DayInfo(startOfDay: date, impliedTime: nil)))
    }

    /// Only whitespace, then the end of the text or punctuation, follows `range`.
    private static func endsClause(_ range: NSRange, in text: String) -> Bool {
        let end = range.location + range.length
        guard let rest = Range(NSRange(location: end, length: text.utf16.count - end), in: text) else { return false }
        guard let next = text[rest].first(where: { !$0.isWhitespace }) else { return true }
        return !next.isLetter && !next.isNumber
    }

    /// A currency, percent or other symbol, or a unit of money / measure, follows: "20 %", "5.10 Kč".
    private static func isAmount(_ range: NSRange, in text: String) -> Bool {
        let after = following(range, in: text)
        // Only touching the number: "at 5 #family", "v 8 + dort" and "at 5 / Anna" are times.
        if let mark = after.first, mark.isMathSymbol || "*/#".contains(mark) { return true }
        let rest = after.drop { $0.isWhitespace }
        guard let next = rest.first else { return false }
        if next.isCurrencySymbol || "%‰°".contains(next) { return true }
        return amountUnits.contains(String(rest.prefix { $0.isLetter }))
    }

    private static let amountUnits: Set<String> = ["kc", "czk", "eur", "euro", "usd", "gbp", "kg", "g", "km", "m", "cm", "mm", "l", "ml"]

    private static func following(_ range: NSRange, in text: String) -> Substring {
        let end = range.location + range.length
        guard let rest = Range(NSRange(location: end, length: text.utf16.count - end), in: text) else { return "" }
        return text[rest]
    }

    /// The number of a bare hour ("v 8", "do 5") belongs to something else: an amount ("do 20 %"),
    /// a decimal or a date ("do 2,5", "od 1.10.2025"), an ordinal ("v 3. patře"), a numeric range
    /// ("at 5-6 people"). Never a time then, not even next to a day.
    private static func isPartOfAnotherNumber(_ range: NSRange, in original: String, normalized: String) -> Bool {
        if isAmount(range, in: normalized) { return true }
        let rest = following(range, in: original)
        guard let mark = rest.first else { return false }
        let after = rest.dropFirst()
        switch mark {
        case ",", "-", "–", "—", ":": return after.first?.isNumber == true
        case ".": return after.first?.isNumber == true || after.drop { $0.isWhitespace }.first?.isLowercase == true
        default: return false
        }
    }

    /// Words that continue a title after a time ("at 5 with Anna", "v 7 u kina").
    private static let joiningWords: Set<String> = [
        "with", "in", "on", "for", "at", "about", "near", "before", "after", "from", "to", "and", "or",
        "by", "that", "then", "because", "via", "if", "until", "till",
        "s", "se", "u", "na", "v", "ve", "k", "ke", "pred", "po", "kvuli", "z", "ze", "do", "od", "a", "i",
        "nebo", "pro", "za", "o", "ohledne", "pres", "pod", "nad", "bez"
    ]

    /// Whether a bare hour after `prefix` is a time by itself. "look at 5 houses" and "byt v 3
    /// patře" are not: it needs an hour unit, the end of the text or clause, the start of the title
    /// or a joining word after it. "do" / "od" mostly introduce limits, so they only take the end
    /// ("do 5"; "do 15." is the 15th, "do 2 hodin" within two hours).
    private static func bareHourStandsAlone(_ range: NSRange, prefix: String?, hasUnit: Bool, in text: String) -> Bool {
        if prefix == "do" || prefix == "od" {
            if hasUnit { return prefix == "od" }
            return endsClause(range, in: text) && following(range, in: text).first != "."
        }
        if hasUnit || endsClause(range, in: text) { return true }
        let rest = following(range, in: text)
        guard rest.first?.isWhitespace == true else { return false }
        if prefix != "kolem", let head = Range(NSRange(location: 0, length: range.location), in: text),
           text[head].allSatisfy(\.isWhitespace) { return true }
        return joiningWords.contains(String(rest.drop { $0.isWhitespace }.prefix { $0.isLetter }))
    }

    /// The word right before `range` is a date preposition ("on 3/12").
    private static func followsDatePreposition(_ range: NSRange, in text: String) -> Bool {
        guard let head = Range(NSRange(location: 0, length: range.location), in: text),
              let word = text[head].split(whereSeparator: { $0.isWhitespace }).last else { return false }
        return datePrepositions.contains(bareWord(String(word)))
    }

    private static func relativeDay(_ phrase: String, now: Date, calendar: Calendar) -> DayInfo? {
        let today = calendar.startOfDay(for: now)
        func shifted(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }

        if phrase.contains("month") || phrase.contains("mesic") {
            var components = calendar.dateComponents([.year, .month], from: today)
            components.day = 1
            guard let firstOfThisMonth = calendar.date(from: components),
                  let firstOfNextMonth = calendar.date(byAdding: .month, value: 1, to: firstOfThisMonth) else { return nil }
            return DayInfo(startOfDay: firstOfNextMonth, impliedTime: nil)
        }
        if phrase.contains("weekend") || phrase.contains("vikend") {
            return DayInfo(startOfDay: nextWeekday(7, after: now, calendar: calendar), impliedTime: nil)
        }
        if phrase.contains("week") || phrase.contains("tyden") {
            return DayInfo(startOfDay: nextWeekday(2, after: now, calendar: calendar), impliedTime: nil)
        }
        if phrase.contains("day after tomorrow") || phrase.contains("pozitri") {
            return DayInfo(startOfDay: shifted(2), impliedTime: nil)
        }
        if phrase.contains("tomorrow") || phrase.contains("tmrw") || phrase.contains("tmr")
            || phrase.contains("zitra") || phrase.contains("zejtra") {
            return DayInfo(startOfDay: shifted(1), impliedTime: nil)
        }
        if phrase.contains("tonight") {
            return DayInfo(startOfDay: today, impliedTime: TimeInfo(hour: DayPart.nightHour, minute: 0))
        }
        if phrase.contains("today") || phrase.contains("dnes") {
            return DayInfo(startOfDay: today, impliedTime: nil)
        }
        return nil
    }

    /// Shared with the presets (`DatePreset.nextWeekday`) so "next week" and Next Week agree.
    private static func nextWeekday(_ weekday: Int, after now: Date, calendar: Calendar) -> Date {
        DatePreset.nextWeekday(weekday, after: now, calendar: calendar)
    }

    /// How far ahead a day/month with no year may look for a valid occurrence — enough to reach
    /// the next leap day from any starting year ("29.2." → 2028-02-29).
    private static let yearSearchSpan = 8
    /// How far a written-out year may sit from today before it is treated as a stray number.
    private static let yearWindow = 10

    private static func yearInWindow(_ year: Int, now: Date, calendar: Calendar) -> Bool {
        abs(year - calendar.component(.year, from: now)) <= yearWindow
    }

    /// Resolves a day/month(/year) triple, or nil when the combination is not a real date.
    /// The components are round-tripped through the calendar so "31. února" is rejected rather
    /// than silently rolled over into March.
    private static func resolveDate(day: Int, month: Int, year: Int?, now: Date, calendar: Calendar) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        let today = calendar.startOfDay(for: now)
        let thisYear = calendar.component(.year, from: today)

        func exactDate(in year: Int) -> Date? {
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            guard let date = calendar.date(from: components) else { return nil }
            let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
            guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else { return nil }
            return calendar.startOfDay(for: date)
        }

        if let year {
            guard yearInWindow(year, now: now, calendar: calendar), let date = exactDate(in: year), date >= today else { return nil }
            return date
        }

        for offset in 0...yearSearchSpan {
            if let candidate = exactDate(in: thisYear + offset), candidate >= today { return candidate }
        }
        return nil
    }

    // MARK: - Time candidates

    /// "od X do Y" pairs that are hours rather than dates ("dovolená od 20 do 24.12.") or any other
    /// range. A day next to the pair or minutes at its start make a date-like end a time too
    /// ("výuka od 8.15 do 9.10", "zítra od 9 do 12.10"). `dateStarts`: the "od X" of the pairs that
    /// are dates, so X is no hour of the end's day.
    private static func timeRanges(_ numeric: [NSTextCheckingResult], days: [Candidate],
                                   in text: String) -> (times: [TimeRange], dateStarts: [NSRange]) {
        func readsAsDate(_ match: NSTextCheckingResult) -> Bool {
            days.contains { NSIntersectionRange($0.range, match.range).length > 0 }
        }
        var times: [TimeRange] = []
        var dateStarts: [NSRange] = []
        for index in numeric.indices.dropLast() {
            let start = numeric[index], end = numeric[index + 1]
            guard group(start, 1, in: text) == "od", group(end, 1, in: text) == "do",
                  adjacent(start.range, end.range, in: text) else { continue }
            let range = TimeRange(start: start, end: end)
            let hasDay = days.contains { day in
                !range.covers(day.range)
                    && (adjacent(day.range, start.range, in: text) || adjacent(end.range, day.range, in: text))
            }
            let startHasMinutes = (group(start, 3, in: text) ?? group(start, 4, in: text)) != nil && !readsAsDate(start)
            if hasDay || startHasMinutes || !readsAsDate(end) { times.append(range) } else { dateStarts.append(start.range) }
        }
        return (times, dateStarts)
    }

    private static func timeCandidates(_ text: String, original: String, czech: Bool,
                                       numeric: [NSTextCheckingResult], ranges: [TimeRange]) -> [Candidate] {
        var found: [Candidate] = []
        let english = !czech && looksEnglish(text)

        for match in numeric where !ranges.contains(where: { $0.end.range == match.range }) {
            let rangeEnd = ranges.first { $0.start.range == match.range }?.end
            let prefix = group(match, 1, in: text)
            guard let hourText = group(match, 2, in: text), var hour = Int(hourText) else { continue }
            let minuteText = group(match, 3, in: text) ?? group(match, 4, in: text)
            let meridiem = group(match, 5, in: text)?.replacingOccurrences(of: ".", with: "")
            let hasUnit = group(match, 6, in: text) != nil
            let suffix = group(match, 7, in: text)

            // A bare number is never a time.
            guard prefix != nil || meridiem != nil || minuteText != nil || suffix != nil else { continue }
            // A number with a unit and no preposition is a duration ("běhat 2 hodiny ráno"), except
            // the spoken "8 hodin ráno".
            if hasUnit, prefix == nil, minuteText == nil, meridiem == nil {
                guard suffix != nil, hour >= 7, group(match, 6, in: text) == "hodin" else { continue }
            }
            // "do 12.50 Kč", "do 2.50 %"
            if group(match, 4, in: text) != nil, isAmount(match.range, in: text) { continue }
            // "Refund 12.50": dotted minutes need a preposition, am/pm, a unit ("19.30 hod."), a day-part suffix or a
            // day right before them ("zítra 14.30", see `clustered`).
            let needsPrecedingDay = group(match, 4, in: text) != nil && prefix == nil && meridiem == nil && suffix == nil && !hasUnit
            let minute = minuteText.flatMap(Int.init) ?? 0
            guard minute < 60, hour <= 23 else { continue }

            // Explicit minutes or a leading zero ("6:00", "v 05") is a literal 24-hour time.
            let leadingZero = hourText.count == 2 && hourText.hasPrefix("0")
            var flexibleHour: Int?
            if let meridiem {
                guard hour >= 1, hour <= 12 else { continue }
                if meridiem == "pm" { hour = hour == 12 ? 12 : hour + 12 }
                if meridiem == "am" { hour = hour == 12 ? 0 : hour }
            } else if let suffix {
                hour = shifted(hour, by: suffix)
            } else if !leadingZero {
                flexibleHour = hour
                // English "at 3:30" / "tomorrow 3:30" reads like "at 3" (15:30); Czech "v 6:00" and
                // text with no language to go by ("6:00") are literal.
                if minuteText == nil || prefix == "at" || (prefix == nil && english) { hour = disambiguate(hour) }
            }
            // "od 8 do 11 večer": the end's day part covers the start too, unless that would put the
            // start after the end ("od 9 do 5 odpoledne").
            if let written = flexibleHour, let rangeEnd, let endSuffix = group(rangeEnd, 7, in: text),
               let endHour = group(rangeEnd, 2, in: text).flatMap(Int.init) {
                let sameHalf = shifted(written, by: endSuffix)
                if sameHalf < shifted(endHour, by: endSuffix) { hour = sameHalf }
            }
            // "směna od 6 do 14": the end is past noon, so the start cannot be 18:00.
            if let written = flexibleHour, let rangeEnd, group(rangeEnd, 7, in: text) == nil,
               let endHour = group(rangeEnd, 2, in: text).flatMap(Int.init), endHour >= 12, hour >= endHour, written < endHour {
                hour = written
            }
            guard hour <= 23 else { continue }
            // "at 5" alone is also "look at 5 houses": it needs a clause end or a neighbour.
            let bareHour = minuteText == nil && meridiem == nil && suffix == nil
            if bareHour, isPartOfAnotherNumber(match.range, in: original, normalized: text) { continue }
            let anchored: Bool
            if let end = rangeEnd {
                // "od 1 do 10" alone is any range: it needs minutes, a unit or a day part at its
                // end, or a day.
                if isPartOfAnotherNumber(end.range, in: original, normalized: text) { continue }
                anchored = (3...7).contains { end.range(at: $0).location != NSNotFound }
            } else {
                anchored = bareHour && bareHourStandsAlone(match.range, prefix: prefix, hasUnit: hasUnit, in: text)
            }
            found.append(Candidate(range: match.range,
                                   payload: .clock(TimeInfo(hour: hour, minute: minute, flexibleHour: flexibleHour)),
                                   needsAnchor: bareHour,
                                   anchored: anchored,
                                   needsPrecedingDay: needsPrecedingDay))
        }

        for match in matches(halfHourRegex, text) {
            guard let name = group(match, 1, in: text), let ordinal = czechHalfOrdinals[name] else { continue }
            // "půl jedné" is half past twelve, otherwise "půl N" is half past N-1.
            let time: TimeInfo
            if ordinal == 1 {
                time = TimeInfo(hour: 12, minute: 30)
            } else if let suffix = group(match, 2, in: text) {
                // The suffix reads the hour as written: "půl třetí ráno" → 2:30.
                time = TimeInfo(hour: shifted(ordinal - 1, by: suffix), minute: 30)
            } else {
                time = TimeInfo(hour: disambiguate(ordinal - 1), minute: 30, flexibleHour: ordinal - 1)
            }
            found.append(Candidate(range: match.range, payload: .clock(time)))
        }

        for match in matches(timeWordRegex, text) {
            guard let index = (1..<match.numberOfRanges).first(where: { match.range(at: $0).location != NSNotFound }),
                  let key = group(match, index, in: text), let time = dayPartTimes[key],
                  // "od 5 do 8 večer": the day part belongs to the range's end.
                  !ranges.contains(where: { NSIntersectionRange($0.end.range, match.range).length > 0 }) else { continue }
            switch index {
            case 3, 4, 5:
                found.append(Candidate(range: match.range, payload: .clock(time)))
            case 7:
                // "Good morning", "evening dress": an English day part needs a day next to it.
                found.append(Candidate(range: match.range, payload: .dayPart(time), needsAnchor: true))
            default:
                found.append(Candidate(range: match.range, payload: .dayPart(time)))
            }
        }

        return dedupe(found)
    }

    /// Hours 1…6 without am/pm are read as the afternoon; 0 and 7…23 are taken literally.
    /// Internal so the popover's bare-number leniency (`ScheduleInput`) reads hours the same way.
    static func disambiguate(_ hour: Int) -> Int {
        (1...6).contains(hour) ? hour + 12 : hour
    }

    /// Maps a day-part suffix ("odpoledne", "in the evening", "night") onto its table key.
    private static func dayPartKey(_ suffix: String) -> String? {
        for key in ["afternoon", "evening", "morning", "night"] where suffix.contains(key) {
            switch key {
            case "afternoon": return "odpoledne"
            case "evening", "night": return "vecer"
            default: return "rano"
            }
        }
        return dayPartTimes[suffix] != nil ? suffix : nil
    }

    /// "ve 2 odpoledne" → 14. Hour 12 is left alone: see the type doc.
    private static func shifted(_ hour: Int, by suffix: String) -> Int {
        guard let key = dayPartKey(suffix), let part = dayPartTimes[key] else { return hour }
        return (part.hour >= 12 && hour < 12) ? hour + 12 : hour
    }

    /// The Set Date controls' policy (`ScheduleDefaults.at`), so a typed phrase and the controls
    /// agree on DST days: a skipped spring-forward 02:30 shifts by the gap to 03:30, a repeated
    /// autumn time takes its first occurrence.
    private static func apply(_ time: TimeInfo, to day: Date, calendar: Calendar) -> Date {
        ScheduleDefaults.at(hour: time.hour, minute: time.minute, on: day, calendar: calendar)
    }

    private static func timeOnly(_ time: TimeInfo, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let candidate = apply(time, to: today, calendar: calendar)
        if candidate > now { return candidate }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return apply(time, to: tomorrow, calendar: calendar)
    }

    // MARK: - Relative offsets

    private static func offsetCandidates(_ text: String, now: Date, calendar: Calendar) -> [Candidate] {
        var found: [Candidate] = []

        func append(_ match: NSTextCheckingResult, amount: Int, unit: String) {
            guard let candidate = offsetDate(amount: amount, unit: unit, now: now, calendar: calendar) else { return }
            found.append(Candidate(range: match.range, payload: .offset(candidate.0, candidate.1)))
        }

        for match in matches(englishOffsetRegex, text) {
            let amount = group(match, 1, in: text).flatMap(Int.init) ?? 1
            guard let unit = group(match, 2, in: text) else { continue }
            append(match, amount: amount, unit: unit)
        }
        for match in matches(czechOffsetRegex, text) {
            let amount = group(match, 1, in: text).flatMap(Int.init) ?? 1
            guard let unit = group(match, 2, in: text) else { continue }
            append(match, amount: amount, unit: unit)
        }

        return dedupe(found)
    }

    private static func offsetDate(amount: Int, unit: String, now: Date, calendar: Calendar) -> (Date, Bool)? {
        let component: Calendar.Component
        var keepsTime = true
        var value = amount

        switch true {
        case unit.hasPrefix("hod"), unit.hasPrefix("hour"), unit.hasPrefix("hr"):
            component = .hour
        case unit.hasPrefix("min"):
            component = .minute
        case unit.hasPrefix("day"), unit.hasPrefix("den"), unit.hasPrefix("dn"):
            component = .day
            keepsTime = false
        case unit.hasPrefix("week"), unit.hasPrefix("tyd"):
            component = .day
            keepsTime = false
            value = amount * 7
        case unit.hasPrefix("month"), unit.hasPrefix("mesic"):
            component = .month
            keepsTime = false
        default:
            return nil
        }

        guard let shifted = calendar.date(byAdding: component, value: value, to: now) else { return nil }
        return (keepsTime ? shifted : calendar.startOfDay(for: shifted), keepsTime)
    }
}
