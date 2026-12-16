import Testing

@testable import QuickReminderCore

struct ListSelectionTests {
    @Test func keepsAnExistingList() {
        #expect(ListSelection.repaired(saved: "b", existing: ["a", "b"]) == "b")
    }

    @Test func staleIdFallsBackToDefault() {
        #expect(ListSelection.repaired(saved: "gone", existing: ["a", "b"]) == "")
    }

    @Test func emptyStaysDefault() {
        #expect(ListSelection.repaired(saved: "", existing: ["a"]) == "")
    }

    @Test func noCalendarsLoadedYetKeepsTheSavedId() {
        // Before access / the first load there is nothing to compare with: do not wipe the choice.
        #expect(ListSelection.repaired(saved: "a", existing: []) == "a")
    }
}
