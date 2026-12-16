import Foundation
import Testing

@testable import QuickReminderCore

/// The save error clears when the user edits the title or the date, not when the failing save
/// itself wrote them (an auto-applied suggestion changes both in the same update).
struct SaveErrorNoticeTests {
    private let due = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func survivesTheValuesTheFailingSaveWrote() {
        let notice = SaveErrorNotice(message: "No access", title: "call mom", dueDate: due)
        #expect(notice.survives(title: "call mom", dueDate: due))
    }

    @Test func clearsOnTitleEdit() {
        let notice = SaveErrorNotice(message: "No access", title: "call mom", dueDate: due)
        #expect(!notice.survives(title: "call mom!", dueDate: due))
    }

    @Test func clearsOnDateEdit() {
        let notice = SaveErrorNotice(message: "No access", title: "call mom", dueDate: due)
        #expect(!notice.survives(title: "call mom", dueDate: nil))
        #expect(!notice.survives(title: "call mom", dueDate: due.addingTimeInterval(60)))
    }
}
