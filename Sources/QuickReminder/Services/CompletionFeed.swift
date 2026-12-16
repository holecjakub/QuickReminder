import Foundation

/// What the place search needs of `MKLocalSearchCompleter` (a fake in the tests). Like the
/// completer, setting `queryFragment` to the value it already has starts nothing.
protocol CompletionSource: AnyObject {
    associatedtype Completion
    var queryFragment: String { get set }
    /// The current completions, best first.
    var completions: [(title: String, subtitle: String, handle: Completion)] { get }
    func cancel()
}

/// The completer half of `MapsPlaceSearch`: sends queries, turns the completer's results into rows
/// (`SuggestionTable`) and reports them, tagged with their query, through `onUpdate`.
@MainActor
final class CompletionFeed<Source: CompletionSource> {
    let source: Source
    /// See `PlaceSearchService.onUpdate`: true = the model took the rows (they are on screen now).
    var onUpdate: ((PlaceSearchUpdate) -> Bool)?
    private var table = SuggestionTable<Source.Completion>()

    init(source: Source) {
        self.source = source
    }

    /// The rows on screen stay pickable until the model takes newer ones (`publishResults`).
    func search(_ query: String) {
        if source.queryFragment == query {
            // The completer does not run again for an unchanged fragment and would never call
            // back: report what it has for this query.
            publishResults()
        } else {
            source.queryFragment = query
        }
    }

    /// Stops the completer and forgets its fragment, so the next query, even the same text, starts
    /// a fresh search (`search` only republishes a fragment that is still live).
    func cancel() {
        source.cancel()
        source.queryFragment = ""
    }

    func publishResults() {
        let rows = table.publish(source.completions.prefix(PlaceSearchModel.maxRows).map {
            (title: $0.title, subtitle: $0.subtitle, handle: $0.handle)
        })
        let accepted = onUpdate?(.results(query: source.queryFragment, rows)) ?? false
        table.settle(rows, accepted: accepted)
    }

    /// The completer failed: "nothing found" is an empty result, anything else a failure.
    func publishFailure(nothingFound: Bool) {
        let query = source.queryFragment
        _ = onUpdate?(nothingFound ? .results(query: query, []) : .failed(query: query))
    }

    func handle(for suggestion: PlaceSuggestion) -> Source.Completion? {
        table.handle(for: suggestion)
    }
}
