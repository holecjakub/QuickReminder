import Foundation
import Observation
import SwiftUI

/// One Apple Maps completion row: "Café Slavia" / "Smetanovo nábřeží 2, Praha".
struct PlaceSuggestion: Identifiable, Equatable, Sendable {
    /// Assigned by the service; resolves back to its completion.
    let id: Int
    let title: String
    let subtitle: String
}

/// The service's id → completion table. A new query does not empty it: the rows on screen stay
/// (dimmed) and pickable until the model takes newer rows; results the model drops (an older query,
/// a pick resolving) leave them as they are.
struct SuggestionTable<Handle> {
    private var handles: [Int: Handle] = [:]
    /// The rows the model last took: the ones on screen.
    private var shownIDs: Set<Int> = []
    private var nextID = 0

    /// Rows (fresh ids) for new results, resolvable next to the shown ones until `settle`.
    mutating func publish(_ entries: [(title: String, subtitle: String, handle: Handle)]) -> [PlaceSuggestion] {
        entries.map { entry in
            nextID += 1
            handles[nextID] = entry.handle
            return PlaceSuggestion(id: nextID, title: entry.title, subtitle: entry.subtitle)
        }
    }

    /// The model took `rows` (they replace the shown ones) or dropped them (the shown ones stay);
    /// every other handle goes.
    mutating func settle(_ rows: [PlaceSuggestion], accepted: Bool) {
        if accepted { shownIDs = Set(rows.map(\.id)) }
        handles = handles.filter { shownIDs.contains($0.key) }
    }

    func handle(for suggestion: PlaceSuggestion) -> Handle? { handles[suggestion.id] }
}

/// What the search service reports for a query.
enum PlaceSearchUpdate: Equatable, Sendable {
    case results(query: String, [PlaceSuggestion])
    case failed(query: String)
}

/// The Apple Maps calls behind the Location field (`MapsPlaceSearch`; fakes in the tests).
/// Completions arrive through `onUpdate`, tagged with the query they belong to; it returns true
/// when the model took the rows (they are on screen now and must stay resolvable).
@MainActor
protocol PlaceSearchService: AnyObject {
    var onUpdate: ((PlaceSearchUpdate) -> Bool)? { get set }
    /// Starts (or replaces) the completion search for `query`.
    func search(_ query: String)
    /// Stops the completion search; nothing more is reported for the old query.
    func cancel()
    /// Turns a completion into a place with coordinates (`MKLocalSearch`).
    func resolve(_ suggestion: PlaceSuggestion) async throws -> PickedPlace
}

/// The Location field's place search, shared by both styles: debounced Apple Maps completions,
/// stale results dropped, a highlighted row for ↑ / ↓ / ↩, and picking (resolving a completion).
///
/// Typing without picking stays free text: ↩ with no row highlighted is Done.
@MainActor
@Observable
final class PlaceSearchModel {
    enum Phase: Equatable {
        /// Fewer than `minQueryLength` characters: the hint shows.
        case idle
        /// A query is pending or running; the previous rows stay (dimmed) so nothing jumps.
        case searching
        case results
        /// Apple Maps found nothing for the query.
        case empty
        /// Apple Maps could not be reached / answered with an error.
        case failed
        /// A row was picked and its coordinates are loading.
        case resolving
        /// The field holds a picked place.
        case picked
        /// The picked row could not be resolved; its title stays as free text.
        case unresolved
    }

    /// Rows shown at most; the in-notch list reserves room for exactly this many.
    nonisolated static let maxRows = 5
    /// Shorter queries are not sent (single letters return noise).
    nonisolated static let minQueryLength = 2
    /// Pause after the last keystroke before Apple Maps is asked.
    nonisolated static let debounce: Duration = .milliseconds(250)

    private(set) var phase: Phase = .idle
    private(set) var suggestions: [PlaceSuggestion] = []
    /// The row ↩ picks; nil = ↩ is Done with the typed text.
    private(set) var highlighted: Int?
    /// The row being resolved after a pick.
    private(set) var resolvingID: Int?
    /// The trimmed query the shown / pending results belong to.
    private(set) var query: String = ""

    @ObservationIgnored private let makeService: @MainActor () -> PlaceSearchService
    @ObservationIgnored private var service: PlaceSearchService?
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let announce: @MainActor (String) -> Void
    /// Bumped by every text change, pick, reopen and cancel: anything started before is stale.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var debounceTask: Task<Void, Never>?
    /// The title a failed pick left in the field: it is free text now, not a new query.
    @ObservationIgnored private var unresolvedText: String?
    /// What was last announced for results (query, row count): refinements of the same query with
    /// the same count stay quiet.
    @ObservationIgnored private var lastResultsAnnouncement: (query: String, count: Int)?
    /// The query whose failure was announced (once per query until results answer it again).
    @ObservationIgnored private var failureAnnouncedFor: String?
    /// "Down arrow to choose" is said once per field session, then only the count.
    @ObservationIgnored private var toldHowToChoose = false

    /// The service is created on the first query, so building the model (a view's `@State`) costs
    /// nothing until someone types.
    init(makeService: @escaping @MainActor () -> PlaceSearchService = { MapsPlaceSearch() },
         debounce: Duration = PlaceSearchModel.debounce,
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         announce: @escaping @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }) {
        self.makeService = makeService
        self.debounce = debounce
        self.sleep = sleep
        self.announce = announce
    }

    private func ensureService() -> PlaceSearchService {
        if let service { return service }
        let made = makeService()
        made.onUpdate = { [weak self] update in self?.receive(update) ?? false }
        service = made
        return made
    }

    // MARK: Typing

    /// The field as it is when the section / popover opens: a picked place shows as picked, any
    /// other text waits for an edit (reopening never re-sends text to Apple Maps by itself). The
    /// announcements start afresh.
    func show(_ text: String, pickedName: String?) {
        invalidatePending()
        lastResultsAnnouncement = nil
        failureAnnouncedFor = nil
        stopSearching(phase: pickedName != nil && pickedName == text ? .picked : .idle)
    }

    /// The field changed (also when a pick wrote the place's name: `pickedName` is the location's
    /// picked place, if any). The highlight stays while its row is shown (dimmed); results drop it
    /// once that row is gone.
    func textChanged(_ text: String, pickedName: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A trailing space does not ask again (and keeps a pending query).
        if pickedName != text, unresolvedText != text, trimmed.count >= Self.minQueryLength, trimmed == query,
           phase.keepsQuery {
            return
        }
        invalidatePending()
        if let pickedName, pickedName == text {
            stopSearching(phase: .picked)
            return
        }
        if let unresolvedText, unresolvedText == text {
            stopSearching(phase: .unresolved)
            return
        }
        unresolvedText = nil
        guard trimmed.count >= Self.minQueryLength else {
            stopSearching(phase: .idle)
            return
        }
        query = trimmed
        phase = .searching
        let delay = debounce
        let sleep = sleep
        debounceTask = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled, let self, self.query == trimmed, self.phase == .searching else { return }
            self.ensureService().search(trimmed)
        }
    }

    /// Anything started before (a pending query, a pick resolving, a commit waiting for it) is stale.
    private func invalidatePending() {
        generation += 1
        debounceTask?.cancel()
        debounceTask = nil
        resolvingID = nil
        pendingCommit = nil
    }

    private func stopSearching(phase newPhase: Phase) {
        service?.cancel()
        query = ""
        suggestions = []
        setHighlight(nil, announce: false)
        phase = newPhase
    }

    /// The section / popover went away: nothing pending survives it, and nothing that arrives
    /// later (results, a failure) is applied or announced.
    func cancel() {
        invalidatePending()
        service?.cancel()
        query = ""
        setHighlight(nil, announce: false)
        if phase == .searching || phase == .resolving { phase = suggestions.isEmpty ? .idle : .results }
    }

    /// true = the rows were taken (they are on screen now).
    private func receive(_ update: PlaceSearchUpdate) -> Bool {
        // Only the query on screen counts, and not once a pick, a newer query or a close took over.
        guard phase.acceptsResults, !query.isEmpty else { return false }
        switch update {
        case .results(let q, let items):
            guard q == query else { return false }
            let rows = Array(items.prefix(Self.maxRows))
            // Refinements of the same query come with fresh ids: the highlight follows the row the
            // user saw (same label), so ↩ still picks it; it is dropped only when that row is gone.
            let highlightedLabel = highlightedSuggestion.map(Self.rowLabel)
            suggestions = rows
            phase = rows.isEmpty ? .empty : .results
            setHighlight(highlightedLabel.flatMap { label in rows.firstIndex { Self.rowLabel($0) == label } },
                         announce: false)
            // A later failure is news again.
            failureAnnouncedFor = nil
            // Spoken only when the query or the count changed, not for every refinement.
            if lastResultsAnnouncement?.query != q || lastResultsAnnouncement?.count != rows.count {
                lastResultsAnnouncement = (q, rows.count)
                announce(Self.resultsAnnouncement(count: rows.count, withHint: !toldHowToChoose))
                if !rows.isEmpty { toldHowToChoose = true }
            }
            return true
        case .failed(let q):
            guard q == query else { return false }
            suggestions = []
            phase = .failed
            setHighlight(nil, announce: false)
            // Results after the failure are news again.
            lastResultsAnnouncement = nil
            if failureAnnouncedFor != q {
                failureAnnouncedFor = q
                announce(Self.failedAnnouncement)
            }
            return false
        }
    }

    // MARK: Keyboard

    /// ↓ / ↑ in the field: ↓ from the field enters the list, ↑ from the first row returns to the
    /// field; the ends do not wrap. Earlier rows still shown (dimmed) while a newer query runs count.
    /// false = not handled (no rows: the field keeps the key).
    @discardableResult
    func moveHighlight(by delta: Int) -> Bool {
        guard phase.showsRows, !suggestions.isEmpty else { return false }
        let next: Int?
        switch highlighted {
        case nil: next = delta > 0 ? 0 : nil
        case let i?:
            let moved = i + delta
            next = moved < 0 ? nil : min(moved, suggestions.count - 1)
        }
        if next == nil && highlighted == nil { return false }
        setHighlight(next, announce: true)
        return true
    }

    /// Esc with a row highlighted (combobox style): back to the field, the section stays open.
    /// false = nothing was highlighted; the Esc closes the section / popover as usual.
    @discardableResult
    func clearHighlight() -> Bool {
        guard highlighted != nil else { return false }
        setHighlight(nil, announce: true)
        return true
    }

    private func setHighlight(_ index: Int?, announce shouldAnnounce: Bool) {
        guard highlighted != index else { return }
        highlighted = index
        guard shouldAnnounce else { return }
        if let index, suggestions.indices.contains(index) {
            announce(Self.highlightAnnouncement(suggestions[index], position: index + 1, of: suggestions.count))
        } else {
            announce("Location field")
        }
    }

    // MARK: Picking

    enum PickOutcome: Equatable {
        case place(PickedPlace)
        /// Apple Maps could not resolve it: the title is kept as free text.
        case unresolved(String)
    }

    /// The highlighted row (↩), if any.
    var highlightedSuggestion: PlaceSuggestion? {
        highlighted.flatMap { suggestions.indices.contains($0) ? suggestions[$0] : nil }
    }

    /// Done / ✓ wait for a pick in flight, so the typed query is not committed in its place: run
    /// now, or right after the pick is written (`pick(_:apply:)`). A pick that goes stale (typed,
    /// closed) drops the waiting commit. One commit waits: the latest, except that a waiting save
    /// (✓, ⌘↩) is not replaced by a commit that only closes (Done, a switch).
    @ObservationIgnored private var pendingCommit: (@MainActor () -> Void)?
    @ObservationIgnored private var pendingIsSave = false

    func commitWhenSettled(isSave: Bool = false, _ commit: @escaping @MainActor () -> Void) {
        guard phase == .resolving else { return commit() }
        if pendingCommit != nil, pendingIsSave, !isSave { return }
        pendingCommit = commit
        pendingIsSave = isSave
    }

    /// Resolves a row to a place and hands the outcome to `apply` (which writes it into the field),
    /// then runs a commit that waited for it. nil = stale (the user typed, picked again or closed
    /// meanwhile) or not a current row; nothing is applied then.
    @discardableResult
    func pick(_ suggestion: PlaceSuggestion,
              apply: @MainActor (PickOutcome) -> Void = { _ in }) async -> PickOutcome? {
        guard suggestions.contains(suggestion), phase != .resolving else { return nil }
        invalidatePending()
        let token = generation
        phase = .resolving
        resolvingID = suggestion.id
        let outcome: PickOutcome
        do {
            outcome = .place(try await ensureService().resolve(suggestion))
        } catch {
            outcome = .unresolved(suggestion.title)
        }
        guard token == generation else { return nil }
        resolvingID = nil
        switch outcome {
        case .place(let place):
            stopSearching(phase: .picked)
            announce(Self.pickAnnouncement(place))
        case .unresolved(let title):
            unresolvedText = title
            stopSearching(phase: .unresolved)
            announce("Could not load \(title) from Apple Maps. Kept as text.")
        }
        apply(outcome)
        let commit = pendingCommit
        pendingCommit = nil
        commit?()
        return outcome
    }

    // MARK: VoiceOver

    static func resultsAnnouncement(count: Int, withHint: Bool = true) -> String {
        let hint = withHint ? " Down arrow to choose." : ""
        switch count {
        case 0: return "No places found"
        case 1: return "1 place found.\(hint)"
        default: return "\(count) places found.\(hint)"
        }
    }

    static let failedAnnouncement = "Apple Maps is unavailable. Done keeps the text as a note."

    static func highlightAnnouncement(_ s: PlaceSuggestion, position: Int, of count: Int) -> String {
        "\(rowLabel(s)), \(position) of \(count)"
    }

    static func pickAnnouncement(_ place: PickedPlace) -> String {
        "Picked \(place.name)"
    }

    /// The row's spoken label (also the list's rows in the accessibility tree).
    static func rowLabel(_ s: PlaceSuggestion) -> String {
        s.subtitle.isEmpty ? s.title : "\(s.title), \(s.subtitle)"
    }

    // MARK: Status line

    /// The line shown in the list area when there are no rows to show (nil = rows are shown), so
    /// the empty, error and hint states take the same reserved space.
    static func statusText(phase: Phase, query: String, hasRows: Bool) -> String? {
        switch phase {
        case .idle: return "Search Apple Maps, or type any place."
        case .searching: return hasRows ? nil : "Searching Apple Maps…"
        case .results, .resolving, .picked: return nil
        case .empty: return "No places found. Done keeps “\(query)” as a note."
        case .failed: return failedAnnouncement
        case .unresolved: return "Couldn’t load that place. Done keeps the text as a note."
        }
    }
}

extension PlaceSearchModel.Phase {
    /// Phases in which Apple Maps' answers for the current query are taken.
    var acceptsResults: Bool { self == .searching || self == .results || self == .empty || self == .failed }
    /// Phases in which an unchanged (trimmed) query keeps its pending search and rows.
    var keepsQuery: Bool { self == .searching || self == .results || self == .empty }
    /// Phases in which the rows are on screen and ↑ / ↓ / ↩ work on them (dimmed while searching).
    var showsRows: Bool { self == .searching || self == .results }
}
