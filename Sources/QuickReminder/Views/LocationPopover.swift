import SwiftUI

/// Location in the Popover style: the field edits the reminder's location live (as before), with
/// Apple Maps suggestions below it (↑ / ↓, ↩ or a click picks; ↩ with no row highlighted closes),
/// Arriving / Leaving, and Done (which waits for a pick in flight). The list's room is reserved, so
/// the popover never resizes while typing.
struct LocationPopover: View {
    @Binding var location: ReminderLocation
    @Binding var isPresented: Bool
    let accent: Color
    let handoff: SectionHandoff

    @State private var search = PlaceSearchModel()
    @State private var escapeToken = UUID()
    @FocusState private var fieldFocused: Bool

    private typealias M = NotchLayout.LocationMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Location").font(.headline)
            TextField("Search Apple Maps or enter location", text: $location.text)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .placeSearchField(actions)
                .accessibilityHint("Type to search Apple Maps; down arrow moves to the suggestions. Return picks the highlighted place.")
            PlaceSuggestionList(search: search, location: location, accent: accent, style: .popover,
                                onPick: actions.pick)
                .frame(height: M.listHeight(textScale: NotchLayout.cachedTextScale))
            HStack {
                Picker("Remind me", selection: $location.proximity) {
                    ForEach(LocationProximity.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .opacity(location.place == nil ? 0.8 : 1)
                .accessibilityLabel("Remind me")
                .accessibilityHint(location.place == nil ? ProximityPicker.notApplicableHint : "")
                Spacer()
                Button("Done") { actions.done() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 300)
        .padding(14)
        .onAppear {
            handoff.registerEscape(escapeToken) { search.clearHighlight() }
            handoff.registerSettle(escapeToken) { search.commitWhenSettled(isSave: true, $0) }
            // One runloop later: the popover window is not key yet.
            DispatchQueue.main.async { fieldFocused = true }
        }
        .onDisappear {
            handoff.unregisterEscape(escapeToken)
            handoff.unregisterSettle(escapeToken)
        }
    }

    private var actions: PlaceFieldActions {
        PlaceFieldActions(search: search, location: $location, commit: { isPresented = false })
    }
}
