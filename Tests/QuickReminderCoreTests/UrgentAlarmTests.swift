import Foundation
import Testing

@testable import QuickReminderCore

/// `UrgentAlarm.enable`'s retry policy, against a fake ReminderKit setter: ReminderKit may not
/// see a reminder EventKit has just saved, so `.notFound` is retried; anything else is final.
struct UrgentAlarmTests {
    /// Answers with `results` in order (the last one repeats) and counts calls and pauses.
    final class FakeSetter: @unchecked Sendable {
        var results: [UrgentAlarm.Failure?]
        var calls: [String] = []
        var pauses = 0
        init(_ results: [UrgentAlarm.Failure?]) { self.results = results }

        func enable(_ id: String, attempts: Int = 5) -> UrgentAlarm.Failure? {
            UrgentAlarm.enable(reminderID: id, attempts: attempts, set: { id in
                self.calls.append(id)
                return self.results.count > 1 ? self.results.removeFirst() : self.results[0]
            }, pause: { self.pauses += 1 })
        }
    }

    @Test func succeedsAtOnce() {
        let fake = FakeSetter([nil])
        #expect(fake.enable("ID") == nil)
        #expect(fake.calls == ["ID"])
        #expect(fake.pauses == 0)
    }

    /// Not visible yet, then found: retried with a pause before each retry.
    @Test func retriesWhileNotFound() {
        let fake = FakeSetter([.notFound("x"), .notFound("x"), nil])
        #expect(fake.enable("ID") == nil)
        #expect(fake.calls.count == 3)
        #expect(fake.pauses == 2)
    }

    @Test func givesUpAfterTheLastAttempt() {
        let fake = FakeSetter([.notFound("x")])
        #expect(fake.enable("ID", attempts: 3) == .notFound("x"))
        #expect(fake.calls.count == 3)
        #expect(fake.pauses == 2)
    }

    /// A missing API or a refused save will not change on a retry.
    @Test func otherFailuresAreFinal() {
        for failure in [UrgentAlarm.Failure.unavailable("REMStore"), .saveFailed("denied")] {
            let fake = FakeSetter([failure, nil])
            #expect(fake.enable("ID") == failure)
            #expect(fake.calls.count == 1)
        }
    }

    @Test func atLeastOneAttempt() {
        let fake = FakeSetter([nil])
        #expect(fake.enable("ID", attempts: 0) == nil)
        #expect(fake.calls.count == 1)
    }

    /// The real bridge refuses an id that is not a UUID before touching ReminderKit, as a final
    /// failure (never retried as `.notFound`).
    @Test func bridgeRejectsANonUUID() {
        let failure = ReminderKitBridge.enableUrgent(reminderID: "not-a-uuid")
        guard case .unavailable = failure else {
            Issue.record("expected .unavailable, got \(String(describing: failure))")
            return
        }
    }
}
