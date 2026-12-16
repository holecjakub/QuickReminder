import Foundation
import Testing

@testable import QuickReminderCore

// Second deep review (16 Dec 2026): od / do, hour units, words after a bare hour, English minutes.
// Europe/Prague, `now` = Wednesday 2026-11-25 10:00.

private func titleNow() -> Date { prague(2026, 11, 25, 10, 0) }

private func verifyTitle(_ c: PragueCase) {
    let suggestion = NaturalDateParser.parse(c.text, now: titleNow(), calendar: pragueCalendar)
    let got = suggestion.map { pragueString($0.date) } ?? "nil"
    #expect(got == c.expected, "\"\(c.text)\" → \(c.expected) (got \(got), matched \"\(suggestion?.matchedText ?? "")\")")
    if let stripped = c.stripped, let suggestion {
        let rest = NaturalDateParser.removingMatch(from: c.text, suggestion: suggestion)
        #expect(rest == stripped, "\"\(c.text)\" strips to \"\(stripped)\" (got \"\(rest)\")")
    }
}

struct NaturalDateParserTitleTests {

    /// A range is due at its start; its end stays in the title.
    @Test(arguments: [
        PragueCase("školení zítra od 9 do 17", "2026-11-26 09:00", stripped: "školení do 17"),
        PragueCase("schůzka v pátek od 14 do 16", "2026-11-27 14:00", stripped: "schůzka do 16"),
        PragueCase("školení od 8:00 do 9:30", "2026-11-26 08:00", stripped: "školení do 9:30"),
        PragueCase("školení od 14 do 16 hodin", "2026-11-25 14:00", stripped: "školení do 16 hodin"),
        PragueCase("školení zítra od 9:00 do 17:00", "2026-11-26 09:00", stripped: "školení do 17:00"),
    ])
    func rangesStartAtTheirStart(_ c: PragueCase) { verifyTitle(c) }

    /// Limits, ordinals, amounts and numbered ranges are not times.
    @Test(arguments: [
        "zaplatit nájem do 15.",
        "faktury do 5. ledna 2026",
        "faktury od 1.10.2025",
        "přečíst do 5. kapitoly",
        "zvýšit úvazek do 20 %",
        "zvýšit úvazek do 20%",
        "snížit sazbu do 2,5 %",
        "nákup do 20 €",
        "byt v 3. patře",
        "hodnocení od 1 do 10",
        "hračka od 3 do 6 let",
        "hotovo do 2 hodin",
        "dovolená od 5-7 dnů",
        "sraz kolem 5 lidí",
        "look at 5 houses",
        "look at 5-6 houses",
        "byt v 3 patře",
    ])
    func limitsAndAmountsAreNotTimes(_ text: String) {
        let suggestion = NaturalDateParser.parse(text, now: titleNow(), calendar: pragueCalendar)
        #expect(suggestion == nil, "\"\(text)\" should not match (got \"\(suggestion?.matchedText ?? "")\")")
    }

    @Test(arguments: [
        PragueCase("zavolat do 5", "2026-11-25 17:00", stripped: "zavolat"),
        PragueCase("hotovo v pátek do 16", "2026-11-27 16:00", stripped: "hotovo"),
        PragueCase("odevzdat do 14:30", "2026-11-25 14:30", stripped: "odevzdat"),
        PragueCase("odevzdat do 14.30", "2026-11-25 14:30", stripped: "odevzdat"),
        PragueCase("faktury do 5. ledna", "2027-01-05 00:00", stripped: "faktury"),
    ])
    func doStillIntroducesATime(_ c: PragueCase) { verifyTitle(c) }

    /// "do 15.12" is a deadline date; right after a day it is still that day's time.
    @Test(arguments: [
        PragueCase("odevzdat do 15.12", "2026-12-15 00:00", stripped: "odevzdat"),
        PragueCase("dovolená od 24.12", "2026-12-24 00:00", stripped: "dovolená"),
        PragueCase("zítra do 10.12", "2026-11-26 10:12", stripped: ""),
        PragueCase("sraz v 15.12", "2026-11-25 15:12", stripped: "sraz"),
    ])
    func dayMonthAfterOdDoIsADate(_ c: PragueCase) { verifyTitle(c) }

    /// hodin / h / o'clock / p.m. make a bare hour after a preposition a time and go with it.
    @Test(arguments: [
        PragueCase("zavolat mámě v 8 hodin", "2026-11-26 08:00", stripped: "zavolat mámě"),
        PragueCase("zavolat v 8 hodin mámě", "2026-11-26 08:00", stripped: "zavolat mámě"),
        PragueCase("schůzka ve 14 h", "2026-11-25 14:00", stripped: "schůzka"),
        PragueCase("schůzka ve 14h s Petrem", "2026-11-25 14:00", stripped: "schůzka s Petrem"),
        PragueCase("schůzka ve 14:30 hod.", "2026-11-25 14:30", stripped: "schůzka"),
        PragueCase("zítra v 8 hodin ráno zubař", "2026-11-26 08:00", stripped: "zubař"),
        PragueCase("call mom at 3 o'clock", "2026-11-25 15:00", stripped: "call mom"),
        PragueCase("call mom at 3 o’clock today", "2026-11-25 15:00", stripped: "call mom"),
        PragueCase("call mom at 3 p.m.", "2026-11-25 15:00", stripped: "call mom"),
        PragueCase("call mom at 9 a.m. about tickets", "2026-11-26 09:00", stripped: "call mom about tickets"),
        PragueCase("běhat 3 hodiny zítra", "2026-11-26 00:00", stripped: "běhat 3 hodiny"),
    ])
    func hourUnits(_ c: PragueCase) { verifyTitle(c) }

    /// A bare hour also counts at the start of the title or before a joining word.
    @Test(arguments: [
        PragueCase("v 8 zavolat mámě", "2026-11-26 08:00", stripped: "zavolat mámě"),
        PragueCase("at 3 call mom", "2026-11-25 15:00", stripped: "call mom"),
        PragueCase("sraz v 7 u kina", "2026-11-26 07:00", stripped: "sraz u kina"),
        PragueCase("oběd ve 12 s Petrem", "2026-11-25 12:00", stripped: "oběd s Petrem"),
        PragueCase("meeting at 5 with Anna", "2026-11-25 17:00", stripped: "meeting with Anna"),
        PragueCase("call at 5, then eat", "2026-11-25 17:00", stripped: "call then eat"),
    ])
    func bareHourBeforeWords(_ c: PragueCase) { verifyTitle(c) }

    /// English H:MM reads 1–6 as PM with or without "at"; Czech and unmarked text stays literal.
    @Test(arguments: [
        PragueCase("Finish report by 5:30", "2026-11-25 17:30", stripped: "Finish report"),
        PragueCase("call Bob tomorrow 3:30", "2026-11-26 15:30", stripped: "call Bob"),
        PragueCase("Friday 2:30 dentist", "2026-11-27 14:30", stripped: "dentist"),
        PragueCase("meeting 3:30", "2026-11-25 15:30", stripped: "meeting"),
        PragueCase("flight tomorrow 05:30", "2026-11-26 05:30", stripped: "flight"),
        PragueCase("tomorrow morning 5:30", "2026-11-26 05:30", stripped: ""),
        PragueCase("vlak zítra 5:30", "2026-11-26 05:30", stripped: "vlak"),
        PragueCase("vlak 5:30", "2026-11-26 05:30", stripped: "vlak"),
        PragueCase("6:00", "2026-11-26 06:00", stripped: ""),
    ])
    func minutesWithoutAt(_ c: PragueCase) { verifyTitle(c) }

    /// A price is not a date.
    @Test(arguments: ["zaplatit 5.10 €", "zaplatit 5.10 Kč", "Pay 5.10 USD"])
    func pricesAreNotDates(_ text: String) {
        #expect(NaturalDateParser.parse(text, now: titleNow(), calendar: pragueCalendar) == nil)
    }

    // Third review (16 Dec 2026).

    /// The dotted date keeps its dot, year and following time after "do" / "od".
    @Test(arguments: [
        PragueCase("odevzdat do 15.12. 2027", "2027-12-15 00:00", stripped: "odevzdat"),
        PragueCase("odevzdat do 15.12.2027", "2027-12-15 00:00", stripped: "odevzdat"),
        PragueCase("odevzdat do 15.12. ve 14:00", "2026-12-15 14:00", stripped: "odevzdat"),
        PragueCase("odevzdat do 15.12. v 10", "2026-12-15 10:00", stripped: "odevzdat"),
        PragueCase("odevzdat do 15.12. ráno", "2026-12-15 09:00", stripped: "odevzdat"),
        PragueCase("odevzdat do 15.12 ve 14:00", "2026-12-15 14:00", stripped: "odevzdat"),
        PragueCase("platí od 1.12. 2027", "2027-12-01 00:00", stripped: "platí"),
    ])
    func dottedDatesAfterOdDo(_ c: PragueCase) { verifyTitle(c) }

    /// A number with a unit and no preposition is a duration and stays in the title.
    @Test(arguments: [
        PragueCase("běhat 2 hodiny ráno", "2026-11-26 09:00", stripped: "běhat 2 hodiny"),
        PragueCase("cvičit 2 hodiny večer", "2026-11-25 19:00", stripped: "cvičit 2 hodiny"),
        PragueCase("pracovat 4 hodiny dopoledne", "2026-11-26 10:00", stripped: "pracovat 4 hodiny"),
        PragueCase("study 2 h in the evening", "2026-11-25 19:00", stripped: "study 2 h"),
        PragueCase("zubař 8 hodin ráno", "2026-11-26 08:00", stripped: "zubař"),
        PragueCase("sraz ve 2 hodiny odpoledne", "2026-11-25 14:00", stripped: "sraz"),
    ])
    func durationsAreNotTimes(_ c: PragueCase) { verifyTitle(c) }

    /// Whether the end of "od X do Y" is a time or a date.
    @Test(arguments: [
        PragueCase("dovolená od 20 do 24.12.", "2026-12-24 00:00", stripped: "dovolená od 20"),
        PragueCase("hory od 5 do 12.12", "2026-12-12 00:00", stripped: "hory od 5"),
        PragueCase("dovolená od 1.12. do 5.12.", "2026-12-05 00:00", stripped: "dovolená od 1.12."),
        PragueCase("dovolená od 20 do 24. prosince", "2026-12-24 00:00", stripped: "dovolená od 20"),
        PragueCase("výuka od 8.15 do 9.10", "2026-11-26 08:15", stripped: "výuka do 9.10"),
        PragueCase("výuka od 9.10 do 10.45", "2026-11-26 09:10", stripped: "výuka do 10.45"),
        PragueCase("školení zítra od 9 do 12.10", "2026-11-26 09:00", stripped: "školení do 12.10"),
    ])
    func rangeEndsThatLookLikeDates(_ c: PragueCase) { verifyTitle(c) }

    /// The end's day part is part of the end, and covers a start that still comes before it.
    @Test(arguments: [
        PragueCase("kurz v pátek od 5 do 8 večer", "2026-11-27 17:00", stripped: "kurz do 8 večer"),
        PragueCase("koncert zítra od 8 do 11 večer", "2026-11-26 20:00", stripped: "koncert do 11 večer"),
        PragueCase("směna zítra od 22 do 6 ráno", "2026-11-26 22:00", stripped: "směna do 6 ráno"),
        PragueCase("trénink zítra od 5 do 8 ráno", "2026-11-26 05:00", stripped: "trénink do 8 ráno"),
        PragueCase("práce zítra od 9 do 5 odpoledne", "2026-11-26 09:00", stripped: "práce do 5 odpoledne"),
        PragueCase("oslava zítra od 2 odpoledne do 8 večer", "2026-11-26 14:00", stripped: "oslava do 8 večer"),
    ])
    func rangeEndsWithADayPart(_ c: PragueCase) { verifyTitle(c) }

    /// The day after a range takes the range's start; the range stays in the title.
    @Test(arguments: [
        PragueCase("školení od 14:00 do 16:00 v pátek", "2026-11-27 14:00", stripped: "školení od 14:00 do 16:00"),
        PragueCase("školení od 14 do 16 hodin zítra", "2026-11-26 14:00", stripped: "školení od 14 do 16 hodin"),
        PragueCase("školení od 9 do 17 zítra", "2026-11-26 09:00", stripped: "školení od 9 do 17"),
        PragueCase("směna od 6 do 14 v pondělí", "2026-11-30 06:00", stripped: "směna od 6 do 14"),
        PragueCase("směna zítra od 6 do 14", "2026-11-26 06:00", stripped: "směna do 14"),
        PragueCase("kurz zítra od 5 do 8", "2026-11-26 17:00", stripped: "kurz do 8"),
        PragueCase("hračky od 3 do 6 let zítra", "2026-11-26 00:00", stripped: "hračky od 3 do 6 let"),
    ])
    func aDayAfterARange(_ c: PragueCase) { verifyTitle(c) }

    /// A symbol after a space does not make the hour an amount.
    @Test(arguments: [
        PragueCase("call mom at 5 #family", "2026-11-25 17:00", stripped: "call mom #family"),
        PragueCase("meeting at 5 / Anna", "2026-11-25 17:00", stripped: "meeting / Anna"),
        PragueCase("večeře v 8 + dort", "2026-11-26 08:00", stripped: "večeře + dort"),
        PragueCase("narozeniny 15.12 #rodina", "2026-12-15 00:00", stripped: "narozeniny #rodina"),
    ])
    func symbolsAfterASpace(_ c: PragueCase) { verifyTitle(c) }

    @Test(arguments: ["nákup do 12.50 Kč", "snížit sazbu do 2.50 %", "zvýšit do 20+"])
    func dottedAmountsAreNotTimes(_ text: String) {
        #expect(NaturalDateParser.parse(text, now: titleNow(), calendar: pragueCalendar) == nil)
    }

    @Test(arguments: [
        PragueCase("Haircut 2:30", "2026-11-25 14:30", stripped: "Haircut"),
        PragueCase("Coffee Anna 3:30", "2026-11-25 15:30", stripped: "Coffee Anna"),
        PragueCase("School pickup 3:15", "2026-11-25 15:15", stripped: "School pickup"),
        PragueCase("report by 4:30", "2026-11-25 16:30", stripped: "report"),
        PragueCase("Email Bob 3:30", "2026-11-25 15:30", stripped: "Email Bob"),
        PragueCase("poslat email 6:30", "2026-11-26 06:30", stripped: "poslat email"),
    ])
    func englishSignal(_ c: PragueCase) { verifyTitle(c) }

    /// A connecting word after a bare hour carries the title on.
    @Test(arguments: [
        PragueCase("Remind me at 4 to call Bob", "2026-11-25 16:00", stripped: "Remind me to call Bob"),
        PragueCase("Wake me at 7 to go running", "2026-11-26 07:00", stripped: "Wake me to go running"),
        PragueCase("Meet at 5 and bring cake", "2026-11-25 17:00", stripped: "Meet and bring cake"),
        PragueCase("vyzvednout děti ve 4 ze školy", "2026-11-25 16:00", stripped: "vyzvednout děti ze školy"),
        PragueCase("vlak v 18 z Prahy", "2026-11-25 18:00", stripped: "vlak z Prahy"),
        PragueCase("oběd ve 12 pro tým", "2026-11-25 12:00", stripped: "oběd pro tým"),
        PragueCase("schůzka ve 3 o projektu", "2026-11-25 15:00", stripped: "schůzka o projektu"),
    ])
    func connectingWordsAfterABareHour(_ c: PragueCase) { verifyTitle(c) }

    @Test(arguments: [
        PragueCase("koncert 19.30 hod.", "2026-11-25 19:30", stripped: "koncert"),
        PragueCase("začátek 18.00 hod. v aule", "2026-11-25 18:00", stripped: "začátek v aule"),
        PragueCase("porada 9.00 hod", "2026-11-26 09:00", stripped: "porada"),
    ])
    func dottedTimesWithAUnit(_ c: PragueCase) { verifyTitle(c) }

    /// Weekdays after "do" / "od" are in the genitive.
    @Test(arguments: [
        PragueCase("odevzdat do pátku do 12", "2026-11-27 12:00", stripped: "odevzdat"),
        PragueCase("odevzdat do středy do 5", "2026-12-02 17:00", stripped: "odevzdat"),
        PragueCase("odevzdat do čtvrtka do 18:00", "2026-11-26 18:00", stripped: "odevzdat"),
        PragueCase("práce od pondělí do pátku", "2026-11-30 00:00", stripped: "práce do pátku"),
        PragueCase("otevřeno od středy do neděle", "2026-12-02 00:00", stripped: "otevřeno do neděle"),
        PragueCase("hotovo do soboty", "2026-11-28 00:00", stripped: "hotovo"),
    ])
    func genitiveWeekdays(_ c: PragueCase) { verifyTitle(c) }
}
