import Foundation
import Testing

@testable import QuickReminderCore

// Review findings, Europe/Prague, `now` = Wednesday 2026-11-25 10:00 unless a case says otherwise.

/// `text` → `expected` ("yyyy-MM-dd HH:mm" in Prague), `stripped` = the title `removingMatch`
/// leaves (nil = don't care). `hour`/`minute` move `now` within 25 Nov.
struct PragueCase: Sendable, CustomTestStringConvertible {
    let text: String
    let expected: String
    let stripped: String?
    let hour: Int
    let minute: Int

    init(_ text: String, _ expected: String, stripped: String? = nil, at hour: Int = 10, _ minute: Int = 0) {
        self.text = text
        self.expected = expected
        self.stripped = stripped
        self.hour = hour
        self.minute = minute
    }

    var testDescription: String { "\"\(text)\" at \(hour):\(minute)" }
}

private func reviewNow(_ hour: Int = 10, _ minute: Int = 0) -> Date { prague(2026, 11, 25, hour, minute) }

private func verifyPrague(_ c: PragueCase, now: Date? = nil) {
    let now = now ?? reviewNow(c.hour, c.minute)
    let suggestion = NaturalDateParser.parse(c.text, now: now, calendar: pragueCalendar)
    let got = suggestion.map { pragueString($0.date) } ?? "nil"
    #expect(got == c.expected, "\"\(c.text)\" → \(c.expected) (got \(got), matched \"\(suggestion?.matchedText ?? "")\")")
    if let stripped = c.stripped, let suggestion {
        let rest = NaturalDateParser.removingMatch(from: c.text, suggestion: suggestion)
        #expect(rest == stripped, "\"\(c.text)\" strips to \"\(stripped)\" (got \"\(rest)\")")
    }
}

struct NaturalDateParserReviewTests {

    /// Explicit minutes or a leading zero is a literal 24-hour time; only a bare hour is read as
    /// PM. An evening day part still moves a clock time without am/pm into the evening.
    @Test(arguments: [
        PragueCase("budík v 6:00", "2026-11-26 06:00", stripped: "budík"),
        PragueCase("06:30", "2026-11-26 06:30", stripped: ""),
        PragueCase("at 05:15", "2026-11-26 05:15"),
        PragueCase("v 05", "2026-11-26 05:00"),
        PragueCase("ve 3", "2026-11-25 15:00", stripped: ""),
        PragueCase("call at 5", "2026-11-25 17:00", stripped: "call"),
        PragueCase("tonight at 6:30", "2026-11-25 18:30", stripped: ""),
        PragueCase("tonight at 8:30", "2026-11-25 20:30", stripped: ""),
    ])
    func explicitMinutesAreLiteral(_ c: PragueCase) { verifyPrague(c) }

    /// English "at H:MM" without am/pm reads hours 1–6 as PM, like "at 3": "at 3" and "at 3:30"
    /// must not land 12 hours apart. Czech "v 6:00" and leading zeros stay literal.
    @Test(arguments: [
        PragueCase("pick up kids at 3:30", "2026-11-25 15:30", stripped: "pick up kids"),
        PragueCase("at 5:15", "2026-11-25 17:15", stripped: ""),
        PragueCase("call Bob tomorrow at 6:45", "2026-11-26 18:45", stripped: "call Bob"),
        PragueCase("at 9:30", "2026-11-26 09:30", stripped: ""),
        PragueCase("tomorrow morning at 5:30", "2026-11-26 05:30", stripped: ""),
        PragueCase("v 3:30", "2026-11-26 03:30", stripped: ""),
    ])
    func englishAtWithMinutesReadsLikeABareHour(_ c: PragueCase) { verifyPrague(c) }

    /// Dotted minutes right after a day phrase are a time ("zítra 14.30"), and a D.10–D.12 right
    /// after a day is that time too, not a second date. Elsewhere ("Refund 12.50 tomorrow",
    /// "14.30 zítra") they still need a preposition.
    @Test(arguments: [
        PragueCase("Zubař zítra 14.30", "2026-11-26 14:30", stripped: "Zubař"),
        PragueCase("zítra 9.30 zubař", "2026-11-26 09:30", stripped: "zubař"),
        PragueCase("schůzka v pondělí 10.15", "2026-11-30 10:15", stripped: "schůzka"),
        PragueCase("zítra 10.12", "2026-11-26 10:12", stripped: ""),
        PragueCase("14.30 zítra", "2026-11-26 00:00", stripped: "14.30"),
        PragueCase("Refund 12.50 to Anna tomorrow", "2026-11-26 00:00", stripped: "Refund 12.50 to Anna"),
    ])
    func dottedTimeNextToADay(_ c: PragueCase) { verifyPrague(c) }

    /// Day + day part + clock time is one phrase; the day part disambiguates the hour.
    @Test(arguments: [
        PragueCase("tomorrow morning at 9", "2026-11-26 09:00", stripped: "", at: 8),
        PragueCase("call Bob tomorrow morning at 9", "2026-11-26 09:00", stripped: "call Bob", at: 8),
        PragueCase("tomorrow morning at 5", "2026-11-26 05:00", stripped: ""),
        PragueCase("zítra večer v 8", "2026-11-26 20:00", stripped: ""),
        PragueCase("zítra odpoledne ve 3", "2026-11-26 15:00", stripped: ""),
        PragueCase("zítra ráno v 7", "2026-11-26 07:00", stripped: ""),
        PragueCase("at 9 tomorrow morning", "2026-11-26 09:00", stripped: ""),
        PragueCase("this evening at 8", "2026-11-25 20:00", stripped: ""),
        PragueCase("večer v 8", "2026-11-25 20:00", stripped: ""),
    ])
    func dayPartAndTimeMerge(_ c: PragueCase) { verifyPrague(c) }

    /// Missing a date beats corrupting a title.
    @Test(arguments: [
        "Refund 12.50 to Anna",
        "Room 3.14 booking",
        "Buy 1/2 kg flour",
        "24/7 podpora zavolat",
        "podpora 24/7",
        "Good morning email",
        "Buy evening dress",
        "night shift report",
        "look at 5 houses",
        "byt v 3 patře",
        "Update to iOS 26.1",
    ])
    func ordinaryWordsAreNotDates(_ text: String) {
        let suggestion = NaturalDateParser.parse(text, now: reviewNow(), calendar: pragueCalendar)
        #expect(suggestion == nil, "\"\(text)\" should not match (got \"\(suggestion?.matchedText ?? "")\")")
    }

    /// A colon pair is always a time, even "16:10" in "ratio 16:10 monitor": a bare "15:30" must
    /// work, and the two cannot be told apart. Pinned so the choice is deliberate.
    @Test func colonPairIsAlwaysATime() {
        verifyPrague(PragueCase("ratio 16:10 monitor", "2026-11-25 16:10", stripped: "ratio monitor"))
    }

    @Test(arguments: [
        PragueCase("v 12.30", "2026-11-25 12:30", stripped: ""),
        PragueCase("ve 14.30", "2026-11-25 14:30", stripped: ""),
        PragueCase("at 9:30", "2026-11-26 09:30", stripped: ""),
        PragueCase("15:30", "2026-11-25 15:30", stripped: ""),
        PragueCase("tonight", "2026-11-25 20:00", stripped: ""),
        PragueCase("in the morning", "2026-11-26 09:00", stripped: ""),
        PragueCase("this evening", "2026-11-25 19:00", stripped: ""),
        PragueCase("zítra ráno", "2026-11-26 09:00", stripped: ""),
        PragueCase("večer zavolat mámě", "2026-11-25 19:00", stripped: "zavolat mámě"),
        PragueCase("at 5pm", "2026-11-25 17:00", stripped: ""),
        PragueCase("dentist 3/12", "2027-03-12 00:00", stripped: "dentist"),
        PragueCase("dentist 3/12 at 5pm", "2027-03-12 17:00", stripped: "dentist"),
        PragueCase("on 3/12 buy milk", "2027-03-12 00:00", stripped: "buy milk"),
        PragueCase("tomorrow night", "2026-11-26 20:00", stripped: ""),
        PragueCase("look at 5 houses tomorrow", "2026-11-26 00:00", stripped: "look at 5 houses"),
        PragueCase("Buy evening dress tomorrow", "2026-11-26 00:00", stripped: "Buy evening dress"),
    ])
    func realPhrasesStillWork(_ c: PragueCase) { verifyPrague(c) }

    /// A bare D.M reads like the Set Date field: day.month when the second part is 10–12;
    /// after a time preposition it is a time.
    @Test(arguments: [
        PragueCase("zubař 1.12", "2026-12-01 00:00", stripped: "zubař"),
        PragueCase("zubař 15.11", "2027-11-15 00:00", stripped: "zubař"),
        PragueCase("zubař v 15.11", "2026-11-25 15:11", stripped: "zubař"),
        PragueCase("kolem 15.11", "2026-11-25 15:11", stripped: ""),
    ])
    func bareDayMonthMatchesTheField(_ c: PragueCase) { verifyPrague(c) }

    /// Only punctuation attached to the removed phrase goes.
    @Test(arguments: [
        PragueCase("Call Bob (urgent) tomorrow", "2026-11-26 00:00", stripped: "Call Bob (urgent)"),
        PragueCase("tomorrow is it done?", "2026-11-26 00:00", stripped: "is it done?"),
        PragueCase("Buy \"milk\" tomorrow", "2026-11-26 00:00", stripped: "Buy \"milk\""),
        PragueCase("Call Bob (tomorrow)", "2026-11-26 00:00", stripped: "Call Bob"),
        PragueCase("tomorrow (urgent)", "2026-11-26 00:00", stripped: "(urgent)"),
        PragueCase("Buy milk, tomorrow", "2026-11-26 00:00", stripped: "Buy milk"),
        PragueCase("Buy milk tomorrow!", "2026-11-26 00:00", stripped: "Buy milk"),
    ])
    func removingMatchKeepsTitlePunctuation(_ c: PragueCase) { verifyPrague(c) }

    /// Past times: a bare time rolls to tomorrow, an explicit "today" / "tonight at" keeps the day
    /// the user named, a bare "tonight" after 20:00 is the next :00/:30 at least 15 min ahead.
    @Test(arguments: [
        PragueCase("call mom tonight", "2026-11-25 22:00", stripped: "call mom", at: 21, 30),
        PragueCase("tonight", "2026-11-26 00:30", at: 23, 50),
        PragueCase("at 8", "2026-11-26 08:00", at: 21, 30),
        PragueCase("today at 8", "2026-11-25 08:00", at: 21, 30),
        PragueCase("tonight at 8", "2026-11-25 20:00", at: 21, 30),
        PragueCase("at 10", "2026-11-26 10:00"),
    ])
    func pastTimes(_ c: PragueCase) { verifyPrague(c) }

    /// "půl třetí ráno" is 2:30 in the morning.
    @Test(arguments: [
        PragueCase("půl třetí ráno", "2026-11-26 02:30", stripped: ""),
        PragueCase("v půl třetí", "2026-11-25 14:30", stripped: ""),
        PragueCase("půl třetí odpoledne", "2026-11-25 14:30", stripped: ""),
    ])
    func halfHourHonoursRano(_ c: PragueCase) { verifyPrague(c) }

    /// A time before an offset merges with it, like one after it.
    @Test(arguments: [
        PragueCase("at 3pm in 2 days", "2026-11-27 15:00", stripped: ""),
        PragueCase("call at 3pm in 2 days", "2026-11-27 15:00", stripped: "call"),
    ])
    func timeBeforeOffset(_ c: PragueCase) { verifyPrague(c) }

    /// A written-out year outside the window falls back to the plain day and month.
    @Test(arguments: [
        PragueCase("12 March 2099 units", "2027-03-12 00:00", stripped: "2099 units"),
        PragueCase("March 12 2099", "2027-03-12 00:00", stripped: "2099"),
    ])
    func outOfWindowYearFallsBack(_ c: PragueCase) { verifyPrague(c) }

    @Test(arguments: [
        PragueCase("zítra", "2027-01-01 00:00"),
        PragueCase("next month", "2027-01-01 00:00"),
        PragueCase("3.1.", "2027-01-03 00:00"),
    ])
    func yearRollover(_ c: PragueCase) { verifyPrague(c, now: prague(2026, 12, 31, 10, 0)) }

    /// SPEC: This Weekend becomes Next Weekend (the following Saturday) on Sat/Sun; Next Week is
    /// the next Monday. Typed phrases agree with the presets.
    @Test(arguments: [28, 29])
    func weekendAndNextWeekOnTheWeekend(day: Int) {
        let now = prague(2026, 11, day, 11, 0)
        verifyPrague(PragueCase("this weekend", "2026-12-05 00:00"), now: now)
        verifyPrague(PragueCase("weekend", "2026-12-05 00:00"), now: now)
        verifyPrague(PragueCase("next week", "2026-11-30 00:00"), now: now)
    }

    /// Offsets are elapsed time across the October fall-back (25 Oct 2026, 03:00 → 02:00).
    @Test func offsetsAcrossFallBack() throws {
        let now = prague(2026, 10, 25, 1, 30)
        let hours = try #require(NaturalDateParser.parse("in 2 hours", now: now, calendar: pragueCalendar))
        #expect(hours.date == now.addingTimeInterval(2 * 3600))
        let days = try #require(NaturalDateParser.parse("za 3 dny", now: now, calendar: pragueCalendar))
        #expect(pragueString(days.date) == "2026-10-28 00:00")
        #expect(!days.hasTime)
    }

    /// The parser and the Set Date controls share one spring-forward policy.
    @Test func springForwardAgreesWithScheduleDefaults() throws {
        let suggestion = try #require(NaturalDateParser.parse("28.3.2027 v 2:30 ráno", now: reviewNow(), calendar: pragueCalendar))
        let controls = ScheduleDefaults.at(hour: 2, minute: 30, on: prague(2027, 3, 28), calendar: pragueCalendar)
        #expect(suggestion.date == controls)
        #expect(pragueString(suggestion.date) == "2027-03-28 03:30")
    }
}
