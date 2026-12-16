import Foundation

/// The composer's date-suggestion and save orchestration, kept out of `QuickReminderView` so it
/// can be tested: what the title's date phrase proposes while typing, what Tab (or a click on the
/// suggestion) applies, and what a save hands to `RemindersService.save`.
///
/// Pure: `now` and `calendar` come in, nothing is read from the environment.
enum ReminderComposer {
    // MARK: Suggestion while typing

    struct SuggestionState: Equatable {
        /// The phrase to propose (nil: none, a date is already set, or the phrase was dismissed).
        let suggestion: DateSuggestion?
        /// The ⓧ'd phrase, kept while the title still has some phrase; forgotten once it has none.
        let dismissedText: String?
    }

    /// The suggestion for `title`. A date that is set hides it; the dismissed phrase stays
    /// suppressed while it is the phrase.
    static func suggestion(for title: String, dueDate: Date?, dismissedText: String?,
                           now: Date, calendar: Calendar = .current) -> SuggestionState {
        guard dueDate == nil else { return SuggestionState(suggestion: nil, dismissedText: dismissedText) }
        let parsed = NaturalDateParser.parse(title, now: wholeSeconds(now), calendar: calendar)
        if let parsed, parsed.matchedText == dismissedText {
            return SuggestionState(suggestion: nil, dismissedText: dismissedText)
        }
        return SuggestionState(suggestion: parsed, dismissedText: parsed == nil ? nil : dismissedText)
    }

    // MARK: Applying a suggestion (Tab, the chip, save)

    struct Applied: Equatable {
        let dueDate: Date
        /// The title without the phrase (unchanged when stripping would empty it).
        let title: String
    }

    /// Applies `suggestion` to `title`: its date (a day-only phrase through
    /// `ScheduleDefaults.resolveDayOnly`) and the title without the phrase.
    ///
    /// The suggestion was resolved at the last keystroke; the phrase is resolved again against
    /// `now`, so "in 5 minutes" counts from the save and "at 3pm" typed at 14:59 and saved at 15:01
    /// rolls to tomorrow (as `ScheduleDraft.set` does for Set Date). The stored suggestion is the
    /// fallback when the title no longer yields the same phrase.
    static func apply(_ stored: DateSuggestion, to title: String,
                      now: Date, calendar: Calendar = .current) -> Applied {
        let fresh = NaturalDateParser.parse(title, now: wholeSeconds(now), calendar: calendar)
        let suggestion = fresh.flatMap { $0.matchedText == stored.matchedText ? $0 : nil } ?? stored
        let date = suggestion.hasTime
            ? suggestion.date
            : ScheduleDefaults.resolveDayOnly(suggestion.date, now: now, calendar: calendar)
        return Applied(dueDate: date, title: stripping(suggestion, from: title))
    }

    /// The title without the suggestion's phrase, unless that would leave it empty (an empty title
    /// cannot be saved, so the phrase stays).
    static func stripping(_ suggestion: DateSuggestion, from title: String) -> String {
        let stripped = NaturalDateParser.removingMatch(from: title, suggestion: suggestion)
        return stripped.trimmingCharacters(in: .whitespaces).isEmpty ? title : stripped
    }

    // MARK: Save

    /// The composer's state at the moment of saving.
    struct Draft {
        var title: String
        var notes: String
        var dueDate: Date?
        /// The live (un-dismissed) suggestion, if any.
        var suggestion: DateSuggestion?
        var location: ReminderLocation
        var flagged: Bool
        /// Reminders' Urgent (rings like an alarm, `UrgentAlarm`).
        var urgent: Bool = false
        /// The stored list id; empty = the default list.
        var selectedListId: String
    }

    /// What `RemindersService.save` receives.
    struct SaveRequest: Equatable {
        let title: String
        let notes: String
        let calendarID: String?
        let dueDate: Date?
        let flagged: Bool
        let urgent: Bool
        let location: ReminderLocation?
    }

    struct SavePlan: Equatable {
        /// The title after applying the suggestion (the view shows it, also when saving fails).
        let title: String
        /// The due date after applying the suggestion.
        let dueDate: Date?
        /// True when the suggestion was applied (the view drops it).
        let appliedSuggestion: Bool
        /// nil: nothing to save (empty title).
        let request: SaveRequest?
    }

    /// The due date Urgent gets when nothing else gives one (Urgent rings at the due time, so it
    /// needs one): the "In 1 Hour" preset, shared by the alarm toggle (at save) and the menu's
    /// "Mark as Urgent".
    static func urgentDueDate(now: Date, calendar: Calendar = .current) -> Date {
        DatePreset.date(for: .inOneHour, now: now, calendar: calendar)
    }

    /// Like iOS Reminders, an un-dismissed date phrase is applied automatically on save; the title is
    /// trimmed, an empty one saves nothing; an empty list id is the default list; a whitespace-only
    /// location is no location. Urgent without any date (set or from the title) is due in
    /// `urgentDueDate`.
    static func planSave(_ draft: Draft, now: Date, calendar: Calendar = .current) -> SavePlan {
        var title = draft.title
        var dueDate = draft.dueDate
        var applied = false
        if dueDate == nil, let suggestion = draft.suggestion {
            let result = apply(suggestion, to: title, now: now, calendar: calendar)
            title = result.title
            dueDate = result.dueDate
            applied = true
        }
        if draft.urgent, dueDate == nil {
            dueDate = urgentDueDate(now: now, calendar: calendar)
        }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let request = trimmed.isEmpty ? nil : SaveRequest(
            title: trimmed,
            notes: draft.notes,
            calendarID: draft.selectedListId.isEmpty ? nil : draft.selectedListId,
            dueDate: dueDate,
            flagged: draft.flagged,
            urgent: draft.urgent,
            location: draft.location.isEmpty ? nil : draft.location
        )
        return SavePlan(title: title, dueDate: dueDate, appliedSuggestion: applied, request: request)
    }

    // MARK: After saving an Urgent reminder

    /// What the panel does once ReminderKit has answered for a reminder EventKit already saved.
    enum UrgentOutcome: Equatable {
        /// Urgent is on: collapse as after any save.
        case collapse
        /// Urgent failed and this panel session is still open: clear the draft (it is saved, ✓
        /// must not save it twice) and say Urgent didn't turn on.
        case clearDraftAndShowFailure
        /// Urgent failed after the panel closed or reopened: say so on the next open, never on a
        /// newer draft.
        case showFailureOnNextOpen
        /// Urgent is on, but the panel closed or reopened meanwhile: nothing to collapse.
        case nothing
    }

    /// `sameSession`: the panel that started the save is still the one on screen (not closed,
    /// not closed and reopened).
    static func urgentOutcome(failure: UrgentAlarm.Failure?, sameSession: Bool) -> UrgentOutcome {
        switch (failure, sameSession) {
        case (nil, true): .collapse
        case (nil, false): .nothing
        case (_?, true): .clearDraftAndShowFailure
        case (_?, false): .showFailureOnNextOpen
        }
    }

    static func urgentFailedMessage(_ failure: UrgentAlarm.Failure) -> String {
        switch failure {
        case .unavailable, .notFound, .saveFailed: "Saved, but Urgent didn't turn on. Set it in Reminders."
        case .unsupportedList: "Saved, but this list doesn't support Urgent."
        // ReminderKit may still finish, so this does not claim it failed.
        case .timedOut: "Saved, but Urgent may be off. Check it in Reminders."
        }
    }

    /// The parser's `now` at whole seconds (sub-second precision only makes equal titles differ).
    private static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down))
    }
}

/// The inline save-error message and the title / date it was shown for. A failing save may
/// write both itself (an auto-applied suggestion), so "the user edited" means: they differ from
/// what the save left behind, not merely that they changed.
struct SaveErrorNotice: Equatable {
    let message: String
    let title: String
    let dueDate: Date?
    /// Stays until the user edits (no 6 s timeout): it asks for a follow-up in Reminders.
    var sticky: Bool = false

    func survives(title: String, dueDate: Date?) -> Bool {
        title == self.title && dueDate == self.dueDate
    }
}
