import Foundation
import Testing

@testable import QuickReminderCore

/// Leaving Location (or saving with its popover open) while a pick resolves waits for the place,
/// so the typed fragment is never kept in its stead.
@MainActor
struct SectionHandoffTests {
    @MainActor final class Log { var lines: [String] = [] }

    @Test func nothingRegisteredProceedsAtOnce() {
        let handoff = SectionHandoff(), log = Log()
        handoff.commitForSwitch { log.lines.append("switch") }
        handoff.whenSettled { log.lines.append("save") }
        #expect(log.lines == ["switch", "save"])
    }

    @Test func aSectionCanRefuseTheSwitch() {
        let handoff = SectionHandoff(), log = Log(), owner = UUID()
        handoff.register(owner) { _ in log.lines.append("beep") }
        handoff.commitForSwitch { log.lines.append("switch") }
        #expect(log.lines == ["beep"])
        handoff.unregister(owner)
        handoff.commitForSwitch { log.lines.append("switch") }
        #expect(log.lines == ["beep", "switch"])
    }

    @Test func switchAndSaveWaitForAPickInFlight() async {
        for route in ["switch", "save"] {
            let fake = FakePlaceSearch(), handoff = SectionHandoff(), log = Log(), owner = UUID()
            fake.holdResolve = true
            let model = PlaceSearchModel(makeService: { fake }, debounce: .zero, sleep: { _ in }, announce: { _ in })
            var location = ReminderLocation(text: "slav")
            model.textChanged("slav", pickedName: nil)
            await model.debounceTask?.value
            fake.send("slav", ["Café Slavia"])
            handoff.register(owner) { proceed in model.commitWhenSettled(proceed) }
            handoff.registerSettle(owner) { model.commitWhenSettled($0) }

            let pick = Task {
                await model.pick(model.suggestions[0]) { if case .place(let place) = $0 { location.pick(place) } }
            }
            while fake.pendingResolve == nil { await Task.yield() }
            let record: @MainActor () -> Void = { log.lines.append(location.place?.name ?? "typed \(location.text)") }
            if route == "switch" { handoff.commitForSwitch(then: record) } else { handoff.whenSettled(record) }
            #expect(log.lines.isEmpty, "\(route) must not run while the place loads")
            fake.pendingResolve?.resume(returning: slavia)
            _ = await pick.value
            #expect(log.lines == ["Café Slavia"])
        }
    }

    /// ⌘↩ then Done while a place loads still saves; Done then ⌘↩ saves too.
    @Test func aWaitingSaveIsNotReplacedByDone() async {
        for saveFirst in [true, false] {
            let fake = FakePlaceSearch(), log = Log()
            fake.holdResolve = true
            let model = PlaceSearchModel(makeService: { fake }, debounce: .zero, sleep: { _ in }, announce: { _ in })
            model.textChanged("slav", pickedName: nil)
            await model.debounceTask?.value
            fake.send("slav", ["Café Slavia"])
            let pick = Task { await model.pick(model.suggestions[0]) }
            while fake.pendingResolve == nil { await Task.yield() }
            if saveFirst { model.commitWhenSettled(isSave: true) { log.lines.append("save") } }
            model.commitWhenSettled { log.lines.append("done") }
            if !saveFirst { model.commitWhenSettled(isSave: true) { log.lines.append("save") } }
            fake.pendingResolve?.resume(returning: slavia)
            _ = await pick.value
            #expect(log.lines == ["save"])
        }
    }
}
