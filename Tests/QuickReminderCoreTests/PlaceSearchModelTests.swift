import Foundation
import Testing

@testable import QuickReminderCore

/// Stands in for Apple Maps: records queries, reports what the test pushes, and resolves either at
/// once or when the test lets it. Like the real service, only the rows the model took (the rows on
/// screen) resolve; every result gets fresh ids.
@MainActor
final class FakePlaceSearch: PlaceSearchService {
    var onUpdate: ((PlaceSearchUpdate) -> Bool)?
    var searched: [String] = []
    var cancels = 0
    var resolveResult: Result<PickedPlace, Error> = .success(slavia)
    /// When set, `resolve` waits for the test to resume it.
    var holdResolve = false
    var pendingResolve: CheckedContinuation<PickedPlace, Error>?
    /// Ids of the rows the model last took.
    private(set) var resolvable: Set<Int> = []
    private var nextID = 0

    struct Failure: Error {}
    struct UnknownSuggestion: Error {}

    func search(_ query: String) { searched.append(query) }
    func cancel() { cancels += 1 }

    func resolve(_ suggestion: PlaceSuggestion) async throws -> PickedPlace {
        guard resolvable.contains(suggestion.id) else { throw UnknownSuggestion() }
        if holdResolve {
            return try await withCheckedThrowingContinuation { pendingResolve = $0 }
        }
        return try resolveResult.get()
    }

    func send(_ query: String, _ titles: [String]) {
        let rows = titles.map { title in
            nextID += 1
            return PlaceSuggestion(id: nextID, title: title, subtitle: "Praha")
        }
        deliver(.results(query: query, rows))
    }

    /// Reports an update; rows the model takes become the resolvable ones.
    func deliver(_ update: PlaceSearchUpdate) {
        let accepted = onUpdate?(update) ?? false
        if accepted, case .results(_, let rows) = update { resolvable = Set(rows.map(\.id)) }
    }
}

@MainActor
struct PlaceSearchModelTests {
    let fake = FakePlaceSearch()
    let spoken = SpokenLog()

    @MainActor final class SpokenLog { var lines: [String] = [] }

    func makeModel() -> PlaceSearchModel {
        let fake = fake, spoken = spoken
        return PlaceSearchModel(makeService: { fake }, debounce: .zero, sleep: { _ in },
                                announce: { spoken.lines.append($0) })
    }

    /// Types `text` and lets the debounce run.
    func type(_ text: String, into model: PlaceSearchModel, picked: String? = nil) async {
        model.textChanged(text, pickedName: picked)
        await model.debounceTask?.value
    }

    // MARK: Typing / debounce

    @Test func shortQueriesDoNotSearch() async {
        let model = makeModel()
        await type("C", into: model)
        #expect(model.phase == .idle)
        #expect(fake.searched.isEmpty)
        #expect(PlaceSearchModel.statusText(phase: model.phase, query: model.query, hasRows: false) == "Search Apple Maps, or type any place.")
    }

    /// Keystrokes inside the debounce collapse into one query: only the last one is sent.
    @Test func debounceSendsOnlyTheLastQuery() async {
        let model = makeModel()
        model.textChanged("Ca", pickedName: nil)
        model.textChanged("Caf", pickedName: nil)
        model.textChanged("Café ", pickedName: nil)
        #expect(model.phase == .searching)
        await model.debounceTask?.value
        #expect(fake.searched == ["Café"], "trimmed, once")
    }

    @Test func aTrailingSpaceDoesNotAskAgain() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["Café Slavia", "Café Louvre"])
        model.moveHighlight(by: 1)
        await type("Café ", into: model)
        #expect(fake.searched == ["Café"])
        #expect(model.highlighted == 0, "the highlight survives")
    }

    @Test func resultsAreCappedAndAnnounced() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["1", "2", "3", "4", "5", "6", "7"])
        #expect(model.phase == .results)
        #expect(model.suggestions.map(\.title) == ["1", "2", "3", "4", "5"])
        #expect(spoken.lines.last == "5 places found. Down arrow to choose.")
        #expect(PlaceSearchModel.statusText(phase: model.phase, query: model.query, hasRows: true) == nil)
    }

    /// Results for an older query arrive late: dropped, the rows on screen stay.
    @Test func staleResultsAreIgnored() async {
        let model = makeModel()
        await type("Caf", into: model)
        fake.send("Caf", ["Café Louvre"])
        await type("Café S", into: model)
        fake.send("Caf", ["Old", "Older"])
        #expect(model.phase == .searching)
        #expect(model.suggestions.map(\.title) == ["Café Louvre"], "previous rows stay (dimmed) while searching")
        #expect(PlaceSearchModel.statusText(phase: model.phase, query: model.query, hasRows: true) == nil, "no jump to a status line")
        fake.send("Café S", ["Café Slavia"])
        #expect(model.suggestions.map(\.title) == ["Café Slavia"])
    }

    /// Apple Maps refines the same query (fresh ids): the highlight stays on the row the user saw,
    /// and nothing is re-announced while the count is the same.
    @Test func refinementKeepsTheHighlightAndStaysQuiet() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["A", "B", "C"])
        model.moveHighlight(by: 1)
        model.moveHighlight(by: 1)
        #expect(model.highlightedSuggestion?.title == "B")
        let spokenBefore = spoken.lines.count
        fake.send("Café", ["B", "A", "C"])
        #expect(model.highlighted == 0)
        #expect(model.highlightedSuggestion?.title == "B", "↩ still picks the row that was highlighted")
        #expect(spoken.lines.count == spokenBefore, "same query, same count: quiet")
        // The highlighted row is gone: the highlight goes; a new count is spoken, without the hint.
        fake.send("Café", ["A", "C"])
        #expect(model.highlighted == nil)
        #expect(spoken.lines.last == "2 places found.")
    }

    /// The first Esc with a row highlighted only returns to the field (combobox style).
    @Test func escapeClearsTheHighlightFirst() async {
        let model = makeModel()
        #expect(!model.clearHighlight(), "nothing highlighted: the Esc closes as usual")
        await type("Café", into: model)
        fake.send("Café", ["A", "B"])
        model.moveHighlight(by: 1)
        #expect(model.clearHighlight())
        #expect(model.highlighted == nil)
        #expect(spoken.lines.last == "Location field")
        #expect(!model.clearHighlight())
    }

    @Test func aFailureIsAnnouncedOncePerQuery() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.deliver(.failed(query: "Café"))
        fake.deliver(.failed(query: "Café"))
        #expect(spoken.lines.filter { $0 == PlaceSearchModel.failedAnnouncement }.count == 1)
        await type("Café S", into: model)
        fake.deliver(.failed(query: "Café S"))
        #expect(spoken.lines.filter { $0 == PlaceSearchModel.failedAnnouncement }.count == 2)
    }

    /// A failure after a recovery is spoken again (the earlier failure was answered by results).
    @Test func aFailureIsAnnouncedAgainAfterARecovery() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.deliver(.failed(query: "Café"))
        fake.send("Café", ["A"])
        fake.deliver(.failed(query: "Café"))
        #expect(spoken.lines.filter { $0 == PlaceSearchModel.failedAnnouncement }.count == 2)
    }

    /// Reopening the field starts the announcements afresh.
    @Test func reopeningResetsTheAnnouncements() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.deliver(.failed(query: "Café"))
        model.cancel()
        model.show("Café", pickedName: nil)
        await type("Café ", into: model)
        await type("Café", into: model)
        fake.deliver(.failed(query: "Café"))
        #expect(spoken.lines.filter { $0 == PlaceSearchModel.failedAnnouncement }.count == 2)
    }

    /// Nothing that arrives after the field closed is applied or spoken.
    @Test func lateUpdatesAfterCancelAreIgnored() async {
        let model = makeModel()
        await type("Café", into: model)
        model.cancel()
        #expect(model.query == "")
        let spokenBefore = spoken.lines.count
        fake.deliver(.failed(query: "Café"))
        fake.send("Café", ["A"])
        fake.send("", [])
        #expect(model.phase == .idle)
        #expect(model.suggestions.isEmpty)
        #expect(spoken.lines.count == spokenBefore)
    }

    /// The pause before Apple Maps is asked is 250 ms.
    @Test func theDebounceIs250ms() async {
        let fake = fake
        let slept = SleepLog()
        let model = PlaceSearchModel(makeService: { fake }, sleep: { await slept.record($0) }, announce: { _ in })
        await type("Café", into: model)
        #expect(await slept.durations == [.milliseconds(250)])
        #expect(fake.searched == ["Café"])
    }

    actor SleepLog {
        var durations: [Duration] = []
        func record(_ d: Duration) { durations.append(d) }
    }

    @Test func emptyAndFailedStates() async {
        let model = makeModel()
        await type("zzzz", into: model)
        fake.send("zzzz", [])
        #expect(model.phase == .empty)
        #expect(spoken.lines.last == "No places found")
        #expect(PlaceSearchModel.statusText(phase: .empty, query: "zzzz", hasRows: false) == "No places found. Done keeps “zzzz” as a note.")
        await type("zzzzy", into: model)
        fake.deliver(.failed(query: "zzzzy"))
        #expect(model.phase == .failed)
        #expect(model.suggestions.isEmpty)
        #expect(PlaceSearchModel.statusText(phase: .failed, query: "zzzzy", hasRows: false) != nil)
    }

    @Test func clearingTheFieldStopsTheSearch() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["Café Slavia"])
        await type("", into: model)
        #expect(model.phase == .idle)
        #expect(model.suggestions.isEmpty)
        #expect(fake.cancels >= 1)
    }

    /// Closing the section mid-debounce: the pending query is cancelled and never sent, and the
    /// list falls back to the hint.
    @Test func cancelDropsAPendingQuery() async {
        let fake = fake
        // Cancellation-aware: only a cancelled debounce ends early.
        let model = PlaceSearchModel(makeService: { fake }, debounce: .zero,
                                     sleep: { _ in try await Task.sleep(for: .seconds(60)) }, announce: { _ in })
        model.textChanged("Café", pickedName: nil)
        let pending = try? #require(model.debounceTask)
        #expect(model.phase == .searching)
        model.cancel()
        #expect(pending?.isCancelled == true, "the debounce is cancelled")
        #expect(model.phase == .idle)
        #expect(model.debounceTask == nil)
        if pending?.isCancelled == true { await pending?.value }   // never waits out the 60 s
        #expect(fake.searched.isEmpty)
    }

    /// Reopening the field shows what is there without asking Apple Maps; the first edit searches.
    @Test func openingDoesNotSearch() async {
        let model = makeModel()
        model.show("Office", pickedName: nil)
        await model.debounceTask?.value
        #expect(model.phase == .idle)
        #expect(fake.searched.isEmpty)
        model.show("Café Slavia", pickedName: "Café Slavia")
        #expect(model.phase == .picked)
        await type("Office 2", into: model)
        #expect(fake.searched == ["Office 2"])
    }

    // MARK: Keyboard

    @Test func arrowsMoveTheHighlight() async {
        let model = makeModel()
        #expect(!model.moveHighlight(by: 1), "no rows: the field keeps ↓")
        await type("Café", into: model)
        fake.send("Café", ["A", "B", "C"])
        #expect(!model.moveHighlight(by: -1), "↑ from the field is the field's")
        #expect(model.moveHighlight(by: 1))
        #expect(model.highlighted == 0)
        #expect(model.highlightedSuggestion?.title == "A")
        #expect(spoken.lines.last == "A, Praha, 1 of 3")
        model.moveHighlight(by: 1)
        model.moveHighlight(by: 1)
        model.moveHighlight(by: 1)
        #expect(model.highlighted == 2, "no wrap at the end")
        model.moveHighlight(by: -1)
        model.moveHighlight(by: -1)
        model.moveHighlight(by: -1)
        #expect(model.highlighted == nil, "↑ from the first row returns to the field")
        #expect(model.highlightedSuggestion == nil, "↩ is Done again")
    }

    /// A keystroke keeps the highlight while its row is still shown (dimmed); the new results drop
    /// it only when that row is gone.
    @Test func aKeystrokeKeepsTheHighlightUntilTheRowIsGone() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["A", "B"])
        model.moveHighlight(by: 1)
        await type("Café S", into: model)
        #expect(model.phase == .searching)
        #expect(model.highlightedSuggestion?.title == "A", "↩ still picks the dimmed row")
        fake.send("Café S", ["C"])
        #expect(model.highlighted == nil)
    }

    /// ↓ enters the earlier rows while a newer query runs (they are shown and pickable).
    @Test func arrowsWorkOnDimmedRowsWhileSearching() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["A", "B"])
        await type("Café S", into: model)
        #expect(model.phase == .searching)
        #expect(model.moveHighlight(by: 1))
        #expect(model.highlightedSuggestion?.title == "A")
        #expect(model.moveHighlight(by: 1))
        #expect(model.highlightedSuggestion?.title == "B")
    }

    /// Clearing the field (no rows any more) drops the highlight.
    @Test func stoppingTheSearchDropsTheHighlight() async {
        let model = makeModel()
        await type("Café", into: model)
        fake.send("Café", ["A", "B"])
        model.moveHighlight(by: 1)
        await type("C", into: model)
        #expect(model.highlighted == nil)
        #expect(!model.moveHighlight(by: 1))
    }

    // MARK: Picking

    @Test func pickingResolvesThePlace() async {
        let model = makeModel()
        await type("slav", into: model)
        fake.send("slav", ["Café Slavia"])
        let outcome = await model.pick(model.suggestions[0])
        #expect(outcome == .place(slavia))
        #expect(model.phase == .picked)
        #expect(model.suggestions.isEmpty)
        #expect(spoken.lines.last == "Picked Café Slavia")
        // The pick writes the name into the field: no new search.
        await type("Café Slavia", into: model, picked: "Café Slavia")
        #expect(model.phase == .picked)
        #expect(fake.searched == ["slav"])
        // Typing over it searches again.
        await type("Café Slavia 2", into: model, picked: nil)
        #expect(model.phase == .searching)
        #expect(fake.searched == ["slav", "Café Slavia 2"])
    }

    @Test func aFailedPickKeepsTheTitleAsText() async {
        fake.resolveResult = .failure(FakePlaceSearch.Failure())
        let model = makeModel()
        await type("slav", into: model)
        fake.send("slav", ["Café Slavia"])
        let outcome = await model.pick(model.suggestions[0])
        #expect(outcome == .unresolved("Café Slavia"))
        #expect(model.phase == .unresolved)
        await type("Café Slavia", into: model)
        #expect(model.phase == .unresolved, "the kept title is not a new query")
        #expect(fake.searched == ["slav"])
        #expect(PlaceSearchModel.statusText(phase: .unresolved, query: "", hasRows: false) != nil)
    }

    /// The user typed while the pick was resolving: the answer is dropped.
    @Test func aStalePickWritesNothing() async {
        fake.holdResolve = true
        let model = makeModel()
        await type("slav", into: model)
        fake.send("slav", ["Café Slavia"])
        let suggestion = model.suggestions[0]
        let pick = Task { await model.pick(suggestion) }
        while fake.pendingResolve == nil { await Task.yield() }
        #expect(model.phase == .resolving)
        #expect(model.resolvingID == suggestion.id)
        await type("Louvre", into: model)
        fake.pendingResolve?.resume(returning: slavia)
        #expect(await pick.value == nil)
        #expect(model.phase == .searching)
    }

    /// A row still on screen (dimmed) while a newer query runs can be picked.
    @Test func aDimmedRowCanBePicked() async {
        let model = makeModel()
        await type("Caf", into: model)
        fake.send("Caf", ["Café Slavia"])
        await type("Café S", into: model)
        #expect(model.phase == .searching)
        #expect(fake.searched == ["Caf", "Café S"])
        let outcome = await model.pick(model.suggestions[0])
        #expect(outcome == .place(slavia))
        #expect(model.phase == .picked)
        // The newer query's late results do not reopen the list.
        fake.send("Café S", ["Café Savoy"])
        #expect(model.phase == .picked)
        #expect(model.suggestions.isEmpty)
    }

    /// A late update the model drops (an older query) does not make the dimmed rows unpickable.
    @Test func aDimmedRowSurvivesADroppedUpdate() async {
        let model = makeModel()
        await type("Caf", into: model)
        fake.send("Caf", ["Café Slavia"])
        await type("Café S", into: model)
        fake.send("Caf", ["Café Louvre"])
        #expect(model.suggestions.map(\.title) == ["Café Slavia"], "the stale update is dropped")
        #expect(await model.pick(model.suggestions[0]) == .place(slavia))
    }

    /// One pick at a time: a second one while the first is resolving is refused.
    @Test func aSecondPickWhileResolvingReturnsNil() async {
        fake.holdResolve = true
        let model = makeModel()
        await type("slav", into: model)
        fake.send("slav", ["Café Slavia", "Slavia Praha"])
        let first = model.suggestions[0], second = model.suggestions[1]
        let pick = Task { await model.pick(first) }
        while fake.pendingResolve == nil { await Task.yield() }
        #expect(await model.pick(second) == nil)
        #expect(model.resolvingID == first.id)
        fake.pendingResolve?.resume(returning: slavia)
        #expect(await pick.value == .place(slavia))
    }

    /// Done / ✓ while a pick resolves wait for it: the place is written first, then the commit runs.
    @Test func aCommitWaitsForThePickInFlight() async {
        fake.holdResolve = true
        let model = makeModel()
        await type("slav", into: model)
        fake.send("slav", ["Café Slavia"])
        let log = SpokenLog()
        let pick = Task { await model.pick(model.suggestions[0]) { log.lines.append("apply \($0 == .place(slavia))") } }
        while fake.pendingResolve == nil { await Task.yield() }
        model.commitWhenSettled { log.lines.append("commit") }
        #expect(log.lines.isEmpty, "no commit of the typed text while resolving")
        fake.pendingResolve?.resume(returning: slavia)
        _ = await pick.value
        #expect(log.lines == ["apply true", "commit"])
    }

    /// Nothing resolving: the commit runs at once. Closed meanwhile: the waiting commit is dropped.
    @Test func aWaitingCommitIsDroppedWhenTheFieldCloses() async {
        let model = makeModel()
        let commits = SpokenLog()
        model.commitWhenSettled { commits.lines.append("commit") }
        #expect(commits.lines.count == 1)
        fake.holdResolve = true
        await type("slav", into: model)
        fake.send("slav", ["Café Slavia"])
        let pick = Task { await model.pick(model.suggestions[0]) }
        while fake.pendingResolve == nil { await Task.yield() }
        model.commitWhenSettled { commits.lines.append("commit") }
        model.cancel()
        fake.pendingResolve?.resume(returning: slavia)
        #expect(await pick.value == nil)
        #expect(commits.lines.count == 1)
    }

    @Test func onlyCurrentRowsCanBePicked() async {
        let model = makeModel()
        let stranger = PlaceSuggestion(id: 99, title: "X", subtitle: "")
        #expect(await model.pick(stranger) == nil)
    }

    @Test func rowLabels() {
        #expect(PlaceSearchModel.rowLabel(PlaceSuggestion(id: 1, title: "Letná", subtitle: "")) == "Letná")
        #expect(PlaceSearchModel.rowLabel(PlaceSuggestion(id: 1, title: "Letná", subtitle: "Praha 7")) == "Letná, Praha 7")
        #expect(PlaceSearchModel.resultsAnnouncement(count: 1) == "1 place found. Down arrow to choose.")
        #expect(PlaceSearchModel.statusText(phase: .failed, query: "x", hasRows: false) == PlaceSearchModel.failedAnnouncement)
        #expect(PlaceSearchModel.highlightAnnouncement(PlaceSuggestion(id: 1, title: "Letná", subtitle: ""), position: 1, of: 2) == "Letná, 1 of 2")
    }
}

/// The service's id → completion table: the rows on screen stay resolvable until the model takes
/// newer rows (a dimmed row keeps working while the next query runs, and through updates the model
/// drops).
struct SuggestionTableTests {
    @Test func rowsStayResolvableUntilTheModelTakesNewRows() {
        var table = SuggestionTable<String>()
        let first = table.publish([(title: "Café Slavia", subtitle: "Praha", handle: "slavia")])
        table.settle(first, accepted: true)
        #expect(first.map(\.title) == ["Café Slavia"])
        #expect(table.handle(for: first[0]) == "slavia")
        // An update the model dropped (stale query, a pick resolving): the screen's rows stay.
        let dropped = table.publish([(title: "Café Louvre", subtitle: "Praha", handle: "louvre")])
        table.settle(dropped, accepted: false)
        #expect(table.handle(for: first[0]) == "slavia")
        #expect(table.handle(for: dropped[0]) == nil)
        let second = table.publish([(title: "Café Savoy", subtitle: "Praha", handle: "savoy"),
                                    (title: "Café Louvre", subtitle: "Praha", handle: "louvre")])
        #expect(table.handle(for: first[0]) == "slavia", "still on screen until the model takes the new rows")
        table.settle(second, accepted: true)
        #expect(table.handle(for: first[0]) == nil, "pruned once the model took newer rows")
        #expect(second.map { table.handle(for: $0) } == ["savoy", "louvre"])
        #expect(Set(second.map(\.id)).isDisjoint(with: first.map(\.id)), "fresh ids every time")
    }
}

/// Stands in for `MKLocalSearchCompleter`: it starts a search only when the fragment changes value.
final class FakeCompleter: CompletionSource {
    var queryFragment = "" {
        didSet { if queryFragment != oldValue, !queryFragment.isEmpty { runs.append(queryFragment) } }
    }
    /// Fragments a search ran for.
    var runs: [String] = []
    var cancels = 0
    var completions: [(title: String, subtitle: String, handle: String)] = []
    func cancel() { cancels += 1 }
}

/// `MapsPlaceSearch`'s completer half (`CompletionFeed`), against the fake completer.
@MainActor
struct CompletionFeedTests {
    let completer = FakeCompleter()
    let feed: CompletionFeed<FakeCompleter>
    let log = Log()

    @MainActor final class Log {
        var updates: [PlaceSearchUpdate] = []
        var accept = true
    }

    init() {
        feed = CompletionFeed(source: completer)
        let log = log
        feed.onUpdate = { update in
            log.updates.append(update)
            return log.accept
        }
    }

    /// Retyping the query after the field closed (cancel) searches again instead of sticking at
    /// "Searching Apple Maps…".
    @Test func theSameQueryAfterACancelSearchesAgain() {
        feed.search("Café")
        completer.completions = [(title: "Café Slavia", subtitle: "Praha", handle: "slavia")]
        feed.publishResults()
        feed.cancel()
        feed.search("Café")
        #expect(completer.runs == ["Café", "Café"])
    }

    /// The same fragment sent again without a cancel (typed away and back inside the debounce):
    /// the completer will not call back, so its current results are reported again.
    @Test func theSameQueryWithoutACancelRepublishes() {
        feed.search("Café")
        completer.completions = [(title: "Café Slavia", subtitle: "Praha", handle: "slavia")]
        feed.publishResults()
        let before = log.updates.count
        feed.search("Café")
        #expect(log.updates.count == before + 1)
        guard case .results(let q, let rows)? = log.updates.last else { Issue.record("expected results"); return }
        #expect(q == "Café" && rows.map(\.title) == ["Café Slavia"])
    }

    /// Results the model drops (another query is on screen) leave the shown rows resolvable.
    @Test func droppedResultsKeepTheShownRowsResolvable() {
        feed.search("Caf")
        completer.completions = [(title: "Café Slavia", subtitle: "Praha", handle: "slavia")]
        feed.publishResults()
        guard case .results(_, let shown)? = log.updates.last else { Issue.record("expected results"); return }
        feed.search("Café S")
        log.accept = false
        completer.completions = [(title: "Café Savoy", subtitle: "Praha", handle: "savoy")]
        feed.publishResults()
        #expect(feed.handle(for: shown[0]) == "slavia")
        log.accept = true
        feed.publishResults()
        #expect(feed.handle(for: shown[0]) == nil)
    }

    @Test func failuresAreTaggedWithTheFragment() {
        feed.search("zzzz")
        feed.publishFailure(nothingFound: true)
        feed.publishFailure(nothingFound: false)
        #expect(log.updates == [.results(query: "zzzz", []), .failed(query: "zzzz")])
    }
}
