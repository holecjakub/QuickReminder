import SwiftUI

/// The Location field's actions, shared by the in-notch section and the popover: ↩ picks the
/// highlighted suggestion, otherwise commits; picking writes the place (or the kept title) into
/// the location; a commit while a pick resolves waits for it (`PlaceSearchModel.commitWhenSettled`).
@MainActor
struct PlaceFieldActions {
    let search: PlaceSearchModel
    let location: Binding<ReminderLocation>
    /// Done: write the location / close.
    let commit: @MainActor () -> Void
    /// After a pick settled (the notch section puts the focus back in the field).
    var afterPick: @MainActor () -> Void = {}

    /// ↩ in the field.
    func submit() {
        if let suggestion = search.highlightedSuggestion { pick(suggestion) } else { done() }
    }

    /// Done / ⌘↩: commits now, or once a pick in flight is written.
    func done() {
        search.commitWhenSettled(commit)
    }

    /// Resolves the row with Apple Maps, then writes the place; a failed resolve keeps the row's
    /// title as free text; a stale pick writes nothing.
    func pick(_ suggestion: PlaceSuggestion) {
        let location = location
        Task { @MainActor in
            await search.pick(suggestion) { location.wrappedValue.apply($0) }
            afterPick()
        }
    }

    /// While a row is highlighted or a pick resolves, ↩ belongs to the field (pick only): a
    /// default-action button must give the key up, or ↩ would also commit the typed text.
    var returnPicks: Bool {
        search.highlightedSuggestion != nil || search.phase == .resolving
    }
}

extension ReminderLocation {
    /// Writes a pick's outcome into the field: the place, or the title kept as free text.
    mutating func apply(_ outcome: PlaceSearchModel.PickOutcome) {
        switch outcome {
        case .place(let place): pick(place)
        case .unresolved(let title): text = title
        }
    }

    /// The field's VoiceOver value.
    var fieldAccessibilityValue: String {
        place.map { "\($0.name), picked from Apple Maps" } ?? text
    }
}

extension View {
    /// The Location field's keys and search lifecycle, in both styles: ↑ / ↓ move through the
    /// suggestions, ↩ picks the highlighted one or commits, the search follows the text, starts
    /// quiet when the field opens and stops when it closes.
    func placeSearchField(_ actions: PlaceFieldActions) -> some View {
        let search = actions.search
        let location = actions.location
        return self
            // ↩ on a highlighted row picks it and is consumed here; otherwise it falls to `onSubmit`.
            .onKeyPress(.return) {
                guard search.highlightedSuggestion != nil else { return .ignored }
                actions.submit()
                return .handled
            }
            .onSubmit(actions.submit)
            .onKeyPress(.downArrow) { search.moveHighlight(by: 1) ? .handled : .ignored }
            .onKeyPress(.upArrow) { search.moveHighlight(by: -1) ? .handled : .ignored }
            .accessibilityValue(location.wrappedValue.fieldAccessibilityValue)
            .onChange(of: location.wrappedValue.text) { _, text in
                search.textChanged(text, pickedName: location.wrappedValue.place?.name)
            }
            // Nothing is sent to Apple Maps until the text is edited.
            .onAppear { search.show(location.wrappedValue.text, pickedName: location.wrappedValue.place?.name) }
            .onDisappear { search.cancel() }
    }
}
