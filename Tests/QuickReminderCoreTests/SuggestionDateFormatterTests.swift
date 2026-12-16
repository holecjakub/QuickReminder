import Foundation
import Testing

@testable import QuickReminderCore

/// `SuggestionDateFormatter` is main-actor only (wraps a non-Sendable `DateFormatter`).
/// Every case pins the locale and the Europe/Prague calendar and asserts literal strings
/// (no-break spaces compared as plain spaces). The relative day names ("Tomorrow") come from
/// `doesRelativeDateFormatting`, which always measures from the real clock, so those dates are
/// built from today in Prague; everything else uses fixed dates and a pinned `now`.
@MainActor
struct SuggestionDateFormatterTests {
    private let en = SuggestionDateFormatter(locale: Locale(identifier: "en_US"), calendar: pragueCalendar)
    private let cs = SuggestionDateFormatter(locale: Locale(identifier: "cs_CZ"), calendar: pragueCalendar)

    /// Tomorrow at 14:00 in Prague, relative to the real clock.
    private var tomorrowAtTwo: Date {
        let today = pragueCalendar.startOfDay(for: Date())
        let tomorrow = pragueCalendar.date(byAdding: .day, value: 1, to: today)!
        return ScheduleDefaults.at(hour: 14, minute: 0, on: tomorrow, calendar: pragueCalendar)
    }

    @Test func relativeTomorrowWithTime() {
        #expect(plainSpaces(en.string(from: tomorrowAtTwo, hasTime: true)) == "Tomorrow at 2:00 PM")
        #expect(plainSpaces(cs.string(from: tomorrowAtTwo, hasTime: true)) == "Zítra 14:00")
    }

    @Test func relativeTomorrowDateOnly() {
        #expect(en.string(from: tomorrowAtTwo, hasTime: false) == "Tomorrow")
        #expect(cs.string(from: tomorrowAtTwo, hasTime: false) == "Zítra")
    }

    /// A date far from today has no relative name: medium date (+ short time).
    @Test func farDateIsAbsolute() {
        let date = prague(2030, 3, 12, 14, 0)
        #expect(plainSpaces(en.string(from: date, hasTime: true)) == "Mar 12, 2030 at 2:00 PM")
        #expect(en.string(from: date, hasTime: false) == "Mar 12, 2030")
        #expect(plainSpaces(cs.string(from: date, hasTime: false)) == "12. 3. 2030")
    }

    /// The chips' `j:mm`: no leading zero in Czech, AM/PM in en_US.
    @Test func timeFollowsTheLocaleClock() {
        let morning = prague(2026, 11, 25, 9, 5)
        #expect(cs.time(from: morning) == "9:05")
        #expect(plainSpaces(en.time(from: morning)) == "9:05 AM")
        #expect(cs.time(from: prague(2026, 11, 25, 19, 0)) == "19:00")
    }

    /// `presetDetail` with a pinned `now` (Wednesday 25 Nov 2026 10:00): time only today, weekday
    /// within six days, day + month from a week out.
    @Test func presetDetailByDistance() {
        let now = prague(2026, 11, 25, 10, 0)
        #expect(cs.presetDetail(prague(2026, 11, 25, 19, 0), now: now) == "19:00")
        #expect(plainSpaces(cs.presetDetail(prague(2026, 11, 28, 9, 0), now: now)) == "so 9:00")
        #expect(plainSpaces(en.presetDetail(prague(2026, 11, 28, 9, 0), now: now)) == "Sat 9:00 AM")
        #expect(plainSpaces(cs.presetDetail(prague(2026, 12, 2, 9, 0), now: now)) == "2. 12. 9:00")
        #expect(plainSpaces(en.presetDetail(prague(2026, 12, 2, 9, 0), now: now)) == "Dec 2 9:00 AM")
    }
}
