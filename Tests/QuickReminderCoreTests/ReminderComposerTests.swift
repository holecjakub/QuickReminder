import EventKit
import Foundation
import Testing

@testable import QuickReminderCore

/// The composer's suggestion and save orchestration (`ReminderComposer`): what the title's date
/// phrase becomes on Tab and on save, and what reaches `RemindersService.save`.
/// Wed 21 Oct 2026, Europe/Prague.
struct ReminderComposerTests {
    let calendar = pragueCalendar
    let now = prague(2026, 10, 21, 10, 0)

    private func suggestion(_ title: String, at time: Date? = nil) throws -> DateSuggestion {
        try #require(NaturalDateParser.parse(title, now: time ?? now, calendar: calendar))
    }

    private func draft(_ title: String, suggestion: DateSuggestion? = nil, dueDate: Date? = nil,
                       notes: String = "", location: ReminderLocation = ReminderLocation(),
                       flagged: Bool = false, urgent: Bool = false,
                       selectedListId: String = "") -> ReminderComposer.Draft {
        ReminderComposer.Draft(title: title, notes: notes, dueDate: dueDate, suggestion: suggestion,
                               location: location, flagged: flagged, urgent: urgent, selectedListId: selectedListId)
    }

    // MARK: Suggestion while typing

    @Test func typingProposesThePhrase() {
        let state = ReminderComposer.suggestion(for: "Call mom tomorrow at 2pm", dueDate: nil,
                                                dismissedText: nil, now: now, calendar: calendar)
        #expect(state.suggestion?.matchedText == "tomorrow at 2pm")
        #expect(state.dismissedText == nil)
    }

    @Test func aSetDateHidesTheSuggestion() {
        let state = ReminderComposer.suggestion(for: "Call mom tomorrow", dueDate: now,
                                                dismissedText: nil, now: now, calendar: calendar)
        #expect(state.suggestion == nil)
    }

    /// The ⓧ'd phrase stays suppressed while it is still the phrase; the dismissal survives.
    @Test func aDismissedPhraseStaysSuppressed() {
        let state = ReminderComposer.suggestion(for: "Call mom tomorrow", dueDate: nil,
                                                dismissedText: "tomorrow", now: now, calendar: calendar)
        #expect(state.suggestion == nil)
        #expect(state.dismissedText == "tomorrow")
    }

    /// A different phrase is offered again; text without any phrase forgets the dismissal.
    @Test func anotherPhraseIsOfferedAndNoPhraseForgetsTheDismissal() {
        let other = ReminderComposer.suggestion(for: "Call mom friday", dueDate: nil,
                                                dismissedText: "tomorrow", now: now, calendar: calendar)
        #expect(other.suggestion?.matchedText == "friday")
        #expect(other.dismissedText == "tomorrow")
        let none = ReminderComposer.suggestion(for: "Call mom", dueDate: nil,
                                               dismissedText: "tomorrow", now: now, calendar: calendar)
        #expect(none.suggestion == nil)
        #expect(none.dismissedText == nil)
    }

    // MARK: Tab

    @Test func tabAppliesATimedPhraseAndStripsIt() throws {
        let s = try suggestion("Call mom tomorrow at 2pm")
        let applied = ReminderComposer.apply(s, to: "Call mom tomorrow at 2pm", now: now, calendar: calendar)
        #expect(applied.dueDate == prague(2026, 10, 22, 14, 0))
        #expect(applied.title == "Call mom")
    }

    /// Day-only phrases use the shared rule: 9:00, or the next :00/:30 slot for today after 9:00.
    @Test func tabResolvesADayOnlyPhrase() throws {
        let tomorrow = ReminderComposer.apply(try suggestion("Pay rent tomorrow"), to: "Pay rent tomorrow",
                                              now: now, calendar: calendar)
        #expect(tomorrow.dueDate == prague(2026, 10, 22, 9, 0))
        let today = ReminderComposer.apply(try suggestion("Pay rent today"), to: "Pay rent today",
                                           now: now, calendar: calendar)
        #expect(today.dueDate == ScheduleDefaults.resolveDayOnly(prague(2026, 10, 21), now: now, calendar: calendar))
        #expect(today.dueDate > now)
    }

    /// A title that is only the phrase keeps it: an empty title cannot be saved.
    @Test func aTitleThatIsOnlyThePhraseIsKept() throws {
        let applied = ReminderComposer.apply(try suggestion("tomorrow at 2pm"), to: "tomorrow at 2pm",
                                             now: now, calendar: calendar)
        #expect(applied.title == "tomorrow at 2pm")
        #expect(applied.dueDate == prague(2026, 10, 22, 14, 0))
    }

    // MARK: Save

    /// Like iOS Reminders: an un-dismissed phrase is applied automatically on save.
    @Test func saveAutoAppliesTheSuggestion() throws {
        let title = "Call mom tomorrow at 2pm"
        let plan = ReminderComposer.planSave(draft(title, suggestion: try suggestion(title)), now: now, calendar: calendar)
        let request = try #require(plan.request)
        #expect(request.title == "Call mom")
        #expect(request.dueDate == prague(2026, 10, 22, 14, 0))
        #expect(plan.title == "Call mom")
        #expect(plan.dueDate == prague(2026, 10, 22, 14, 0))
    }

    @Test func saveResolvesADayOnlyPhrase() throws {
        let title = "Pay rent friday"
        let plan = ReminderComposer.planSave(draft(title, suggestion: try suggestion(title)), now: now, calendar: calendar)
        #expect(plan.request?.dueDate == prague(2026, 10, 23, 9, 0))
        #expect(plan.request?.title == "Pay rent")
    }

    /// A dismissed phrase (no live suggestion) stays in the title and sets no date.
    @Test func saveKeepsADismissedPhrase() throws {
        let plan = ReminderComposer.planSave(draft("Call mom tomorrow"), now: now, calendar: calendar)
        #expect(plan.request?.title == "Call mom tomorrow")
        #expect(plan.request?.dueDate == nil)
    }

    /// A date that is already set wins over the phrase, which stays in the title.
    @Test func aSetDateWinsOverThePhrase() throws {
        let title = "Call mom tomorrow"
        let set = prague(2026, 10, 30, 8, 0)
        let plan = ReminderComposer.planSave(draft(title, suggestion: try suggestion(title), dueDate: set),
                                             now: now, calendar: calendar)
        #expect(plan.request?.dueDate == set)
        #expect(plan.request?.title == title)
    }

    @Test func saveTrimsTheTitleAndRefusesAnEmptyOne() {
        #expect(ReminderComposer.planSave(draft("  Buy milk  "), now: now, calendar: calendar).request?.title == "Buy milk")
        #expect(ReminderComposer.planSave(draft("   "), now: now, calendar: calendar).request == nil)
    }

    @Test func saveMapsListFlagNotesAndLocation() throws {
        let office = ReminderLocation(text: "Office")
        let plan = ReminderComposer.planSave(
            draft("Buy milk", notes: "2 l", location: office, flagged: true, selectedListId: "LIST"),
            now: now, calendar: calendar)
        let request = try #require(plan.request)
        #expect(request.calendarID == "LIST")
        #expect(request.flagged)
        #expect(request.notes == "2 l")
        #expect(request.location == office)
    }

    /// No stored list id = the default list (nil); a whitespace-only location is no location.
    @Test func emptyListIdAndBlankLocationAreNil() throws {
        let plan = ReminderComposer.planSave(draft("Buy milk", location: ReminderLocation(text: "  ")),
                                             now: now, calendar: calendar)
        let request = try #require(plan.request)
        #expect(request.calendarID == nil)
        #expect(request.location == nil)
        #expect(!request.flagged)
    }

    // MARK: Urgent

    /// Urgent rings at the due time: without any date it gets the "In 1 Hour" preset's date.
    @Test func urgentWithoutADateIsDueInAnHour() throws {
        let saveTime = prague(2026, 10, 21, 10, 0).addingTimeInterval(42)
        let plan = ReminderComposer.planSave(draft("Call Bob", urgent: true), now: saveTime, calendar: calendar)
        let request = try #require(plan.request)
        #expect(request.urgent)
        #expect(request.dueDate == saveTime.addingTimeInterval(60 * 60))
        #expect(request.dueDate == DatePreset.date(for: .inOneHour, now: saveTime, calendar: calendar))
        #expect(plan.dueDate == request.dueDate)
        #expect(!plan.appliedSuggestion)
    }

    /// The toggle (at save) and the menu's "Mark as Urgent" share one default.
    @Test func urgentDueDateIsTheInOneHourPreset() {
        #expect(ReminderComposer.urgentDueDate(now: now, calendar: calendar)
                == DatePreset.date(for: .inOneHour, now: now, calendar: calendar))
    }

    /// After ReminderKit answers: collapse only the panel that saved; a failure is never shown on a
    /// newer draft, it waits for the next open.
    @Test func urgentOutcome() {
        let failed = UrgentAlarm.Failure.unavailable("REMStore")
        #expect(ReminderComposer.urgentOutcome(failure: nil, sameSession: true) == .collapse)
        #expect(ReminderComposer.urgentOutcome(failure: nil, sameSession: false) == .nothing)
        #expect(ReminderComposer.urgentOutcome(failure: failed, sameSession: true) == .clearDraftAndShowFailure)
        #expect(ReminderComposer.urgentOutcome(failure: failed, sameSession: false) == .showFailureOnNextOpen)
    }

    /// The texts SPEC promises: an account without Urgent and a missing answer are not "didn't turn on".
    @Test func urgentFailedMessage() {
        for failure in [UrgentAlarm.Failure.unavailable("x"), .notFound("x"), .saveFailed("x")] {
            #expect(ReminderComposer.urgentFailedMessage(failure) == "Saved, but Urgent didn't turn on. Set it in Reminders.")
        }
        #expect(ReminderComposer.urgentFailedMessage(.unsupportedList) == "Saved, but this list doesn't support Urgent.")
        #expect(ReminderComposer.urgentFailedMessage(.timedOut) == "Saved, but Urgent may be off. Check it in Reminders.")
    }

    /// A set date and a date phrase in the title both win over the one-hour default.
    @Test func urgentKeepsASetDateAndTheTitlesPhrase() throws {
        let set = prague(2026, 10, 23, 18, 30)
        let withDate = ReminderComposer.planSave(draft("Call Bob", dueDate: set, urgent: true), now: now, calendar: calendar)
        #expect(withDate.request?.dueDate == set)

        let title = "Call Bob tomorrow at 2pm"
        let withPhrase = ReminderComposer.planSave(draft(title, suggestion: try suggestion(title), urgent: true),
                                                   now: now, calendar: calendar)
        #expect(withPhrase.request?.dueDate == prague(2026, 10, 22, 14, 0))
        #expect(withPhrase.request?.title == "Call Bob")
    }

    /// Not urgent: no date is invented, and the request says so.
    @Test func notUrgentInventsNoDate() throws {
        let request = try #require(ReminderComposer.planSave(draft("Call Bob"), now: now, calendar: calendar).request)
        #expect(!request.urgent)
        #expect(request.dueDate == nil)
    }

    // MARK: Re-resolving against the moment of saving

    /// "in 5 minutes" typed at 10:00 and saved at 10:10 is 10:15, not 10:05 (in the past).
    @Test func aRelativePhraseCountsFromTheSave() throws {
        let title = "Stretch in 5 minutes"
        let typed = try suggestion(title, at: now)
        let saveTime = prague(2026, 10, 21, 10, 10)
        let plan = ReminderComposer.planSave(draft(title, suggestion: typed), now: saveTime, calendar: calendar)
        #expect(plan.request?.dueDate == prague(2026, 10, 21, 10, 15))
        #expect(plan.request?.title == "Stretch")
    }

    /// "at 3pm" typed at 14:59 and saved at 15:01 is tomorrow's 15:00, not a time in the past.
    @Test func aClockTimePassedBeforeTheSaveRollsOver() throws {
        let title = "Call Bob at 3pm"
        let typed = try suggestion(title, at: prague(2026, 10, 21, 14, 59))
        #expect(typed.date == prague(2026, 10, 21, 15, 0))
        let plan = ReminderComposer.planSave(draft(title, suggestion: typed),
                                             now: prague(2026, 10, 21, 15, 1), calendar: calendar)
        #expect(plan.request?.dueDate == prague(2026, 10, 22, 15, 0))
    }

    /// Tab re-resolves the same way.
    @Test func tabCountsFromTheMomentOfTab() throws {
        let title = "Stretch in 5 minutes"
        let typed = try suggestion(title, at: now)
        let applied = ReminderComposer.apply(typed, to: title, now: prague(2026, 10, 21, 10, 10), calendar: calendar)
        #expect(applied.dueDate == prague(2026, 10, 21, 10, 15))
    }
}

/// The ⚑ flag is saved as High priority (`RemindersService.applyFlag`).
struct ReminderFlagTests {
    final class FakeReminder: ReminderPriorityTarget {
        var priority = 0
    }

    @Test func flaggedIsHighPriority() {
        let reminder = FakeReminder()
        RemindersService.applyFlag(to: reminder, flagged: true)
        #expect(reminder.priority == Int(EKReminderPriority.high.rawValue))
    }

    @Test func unflaggedKeepsNoPriority() {
        let reminder = FakeReminder()
        RemindersService.applyFlag(to: reminder, flagged: false)
        #expect(reminder.priority == Int(EKReminderPriority.none.rawValue))
    }
}
