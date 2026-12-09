import AppKit
import SwiftUI

/// Bottom row: outlined pill with date / location / flag / urgent on the left, round ✓ save button on the right.
struct BottomBar: View {
    @Binding var dueDate: Date?
    @Binding var flagged: Bool
    /// Reminders' Urgent: rings like an alarm (`UrgentAlarm`).
    @Binding var urgent: Bool
    @Binding var location: ReminderLocation
    let canSave: Bool
    let onSave: () -> Void

    @Binding var showLocationField: Bool
    /// The Set Date popover (only ever true in the Popover style).
    @Binding var showSchedulePopover: Bool
    /// Custom…: opens Set Date in the current style (popover, or the notch grows).
    let onOpenSetDate: () -> Void
    /// The calendar button in notch style: opens Set Date below the bar, or closes it again.
    let onToggleSetDate: () -> Void
    /// The in-notch Set Date section is open: the calendar button shows as active, and ⌘↩ belongs
    /// to Set (the ✓ keeps its click).
    let setDateOpen: Bool
    /// The in-notch Location section is open (location button active, ⌘↩ belongs to Done).
    let locationOpen: Bool
    /// The location button in notch style: opens Location below the bar, or closes it again.
    let onToggleLocation: () -> Void
    /// Lets the location popover's field take the first Esc while a suggestion is highlighted.
    let handoff: SectionHandoff
    /// Which preset wrote the date (menu presets and the popover record it).
    @Binding var presetPick: PresetPick?
    /// The title's live, undismissed date phrase: prefilled into the Set Date popover.
    let suggestionText: String?
    /// Strips that phrase from the title once the popover commits it.
    let onConsumeSuggestion: () -> Void
    let saveNamespace: Namespace.ID
    let saveButtonYielded: Bool
    @Environment(\.listAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let iconSize: CGFloat = 18
    private let hitSize: CGFloat = 38

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            pillView
            Spacer(minLength: 16)
            saveButton
        }
    }

    // MARK: Pill

    private var pillView: some View {
        HStack(spacing: 17) {
            dateMenu
            locationButton
            flagButton
            urgentButton
        }
        .padding(.horizontal, Theme.s(11))
        .frame(height: Theme.s(44))
        .background(
            Capsule()
                .fill(Theme.pillFill)
                .overlay(Capsule().strokeBorder(Theme.pillStroke, lineWidth: 1))
        )
    }

    /// Pill glyphs are rendered through AppKit's symbol configuration rather than SwiftUI's
    /// `Image(systemName:)`: at one point size AppKit draws the three symbols optically balanced
    /// (measured at 22 pt: calendar.badge.clock 25.5 × 21.5, location 21 × 20, flag 20.5 × 20.5; drawn at 18 pt),
    /// whereas the SwiftUI symbol image draws the badge symbol markedly smaller. Template images
    /// take the foreground style, so active colours keep working.
    /// Only the badge symbol needs the AppKit path; `flag` / `location` stay SwiftUI symbols so
    /// `.contentTransition(.symbolEffect(.replace))` keeps animating their fill toggle.
    @ViewBuilder
    private func icon(_ name: String, active: Bool, activeColor: Color? = nil) -> some View {
        Group {
            if name.contains(".badge.") {
                Image(nsImage: Self.symbolImage(name, pointSize: Theme.s(iconSize)))
                    .renderingMode(.template)
            } else {
                Image(systemName: name)
                    .font(.system(size: Theme.s(iconSize), weight: .regular))
                    .symbolRenderingMode(.monochrome)
            }
        }
        .foregroundStyle(active ? (activeColor ?? accent) : .white)
        .frame(width: Theme.s(hitSize), height: Theme.s(hitSize))
        .contentShape(Rectangle())
    }

    /// Cached per name + size: a fresh NSImage per body would re-rasterise on every render
    /// (~160 µs each), and a stable object lets `Image(nsImage:)` skip the redraw entirely.
    @MainActor private static var symbolCache: [String: NSImage] = [:]

    @MainActor private static func symbolImage(_ name: String, pointSize: CGFloat) -> NSImage {
        let key = "\(name)@\(pointSize)"
        if let cached = symbolCache[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        symbolCache[key] = image
        return image
    }

    @State private var dateMenuPresenter = PopUpMenu()
    @AppStorage(SetDateStyle.defaultsKey) private var pickerStyle: SetDateStyle = .defaultStyle

    /// Rows keep fixed positions (labels adapt, nothing hides), each showing the time it resolves
    /// to, computed when the menu opens.
    private var dateMenu: some View {
        Button {
            // In notch: the button grows the panel straight into Set Date (its presets replace the
            // menu's); the native preset menu stays the popover style's entry point.
            if pickerStyle == .notch { onToggleSetDate(); return }
            let now = AppClock.now
            let presets: [PopUpMenu.Item] = [DatePreset.inOneHour, .evening, .tomorrow, .weekend, .nextWeek].map { preset in
                let date = DatePreset.date(for: preset, now: now)
                return .action(DatePreset.menuTitle(for: preset, now: now),
                               systemImage: DatePreset.systemImage(for: preset),
                               detail: Self.dateFormatter.presetDetail(date, now: now)) {
                    let date = DatePreset.date(for: preset, now: AppClock.now)
                    dueDate = date
                    presetPick = PresetPick(preset: preset, date: date)
                    consumeLiveSuggestion()
                }
            }
            dateMenuPresenter.show([
                .action("None", systemImage: "calendar.badge.minus") { dueDate = nil },
                .separator,
                .action("Mark as Urgent", systemImage: "alarm") {
                    // Urgent plus the "In 1 Hour" preset's date (the toggle's default too).
                    let date = ReminderComposer.urgentDueDate(now: AppClock.now)
                    urgent = true
                    dueDate = date
                    presetPick = PresetPick(preset: .inOneHour, date: date)
                    consumeLiveSuggestion()
                },
            ] + presets + [
                .separator,
                .action("Custom…", systemImage: "calendar.badge.clock", keyEquivalentHint: "d") { onOpenSetDate() },
            ], belowPanelAt: NSEvent.mouseLocation.x - 12)
        } label: {
            icon("calendar.badge.clock", active: dueDate != nil || setDateOpen)
                // Open state of its own, also when a date already tints the icon.
                .background(Circle().fill(accent.opacity(setDateOpen ? 0.22 : 0)).padding(Theme.s(3)))
                .animation(HoverMotion.highlightAnimation, value: setDateOpen)
        }
        .buttonStyle(HoverHighlightButtonStyle())
        .accessibilityLabel("Set date and time")
        .accessibilityValue(setDateOpen ? "Set Date shown" : "")
        .accessibilityAddTraits(pickerStyle == .notch ? .isToggle : [])
        .accessibilityHint(pickerStyle == .notch ? (setDateOpen ? "Hides Set Date" : "Shows Set Date below") : "")
        .popover(isPresented: $showSchedulePopover, arrowEdge: .bottom) {
            SchedulePopover(
                selectedDate: $dueDate,
                isPresented: $showSchedulePopover,
                presetPick: $presetPick,
                accent: accent,
                initialText: dueDate == nil ? suggestionText : nil,
                onConsumeSuggestion: onConsumeSuggestion
            )
            .ownedByPanel()
        }
    }

    private static let dateFormatter = SuggestionDateFormatter()

    /// A menu date replaces whatever the title's live phrase said, so the phrase goes (same rule
    /// as the Set Date popover, `ScheduleCommit.consumesSuggestion`).
    private func consumeLiveSuggestion() {
        if ScheduleCommit.consumesSuggestion(initialText: suggestionText, action: .preset) { onConsumeSuggestion() }
    }

    private var locationButton: some View {
        Button {
            // In notch: the panel grows into Location (like the calendar button and Set Date);
            // the glass popover stays the popover style's.
            if pickerStyle == .notch { onToggleLocation() } else { showLocationField = true }
        } label: {
            icon(location.isEmpty ? "location" : "location.fill", active: !location.isEmpty || locationOpen)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .background(Circle().fill(accent.opacity(locationOpen ? 0.22 : 0)).padding(Theme.s(3)))
                .animation(HoverMotion.highlightAnimation, value: locationOpen)
        }
        .buttonStyle(HoverHighlightButtonStyle())
        // The label names the location, the value carries only the open state (like the calendar
        // toggle's).
        .accessibilityLabel(locationLabel)
        .accessibilityValue(locationOpen ? "Location shown" : "")
        .accessibilityAddTraits(pickerStyle == .notch ? .isToggle : [])
        .accessibilityHint(pickerStyle == .notch ? (locationOpen ? "Hides Location" : "Shows Location below") : "")
        .popover(isPresented: $showLocationField, arrowEdge: .bottom) {
            LocationPopover(location: $location, isPresented: $showLocationField, accent: accent, handoff: handoff)
                .ownedByPanel()
        }
    }

    private var flagButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7)) { flagged.toggle() }
        } label: {
            icon(flagged ? "flag.fill" : "flag", active: flagged, activeColor: Theme.flagOrange)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonStyle(HoverHighlightButtonStyle())
        .accessibilityLabel("Toggle flag")
        .accessibilityValue(flagged ? "Flagged" : "Not flagged")
        .accessibilityAddTraits(.isToggle)
    }

    /// Urgent rings at the due time; without a date the save makes it due in an hour
    /// (`ReminderComposer.planSave`).
    private var urgentButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7)) { urgent.toggle() }
        } label: {
            icon(urgent ? "alarm.fill" : "alarm", active: urgent, activeColor: Theme.urgentRed)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonStyle(HoverHighlightButtonStyle())
        .accessibilityLabel("Toggle urgent")
        .accessibilityValue(urgent ? "Urgent" : "Not urgent")
        .accessibilityHint("Rings like an alarm; no date means in 1 hour")
        .accessibilityAddTraits(.isToggle)
    }

    // MARK: Save

    private var saveButton: some View {
        Group {
            if saveButtonYielded {
                // The badge in NotchContainerView owns the geometry now; keep the slot.
                Color.clear.frame(width: Theme.s(48), height: Theme.s(48))
            } else {
                Button(action: handleSave) {
                    ZStack {
                        Circle()
                            .fill(canSave ? accent : Theme.grayCircleDisabled)
                        Image(systemName: "checkmark")
                            .font(.system(size: Theme.s(22), weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: Theme.s(48), height: Theme.s(48))
                    .contentShape(Circle())
                }
                .buttonStyle(HoverButtonStyle())
                .matchedGeometryEffect(id: "save", in: saveNamespace)
                .disabled(!canSave)
                .animation(.easeInOut(duration: 0.18), value: canSave)
                .accessibilityLabel("Save reminder")
                .keyboardShortcut(setDateOpen || locationOpen ? nil : KeyboardShortcut(.return, modifiers: .command))
                // While a section is open ✓ means more than save; say so (ScheduleDraft.prepareSave,
                // LocationDraft.saveDecision).
                .help(saveHelp)
                .accessibilityHint(setDateOpen || locationOpen ? saveHelp : "")
            }
        }
    }

    /// "Add location", "Location, Office", "Location, Café Slavia, when arriving" (a picked place).
    private var locationLabel: String {
        location.spokenName.map { "Location, \($0)" } ?? "Add location"
    }

    private var saveHelp: String {
        if setDateOpen { return "Applies the date in Set Date, then saves" }
        if locationOpen { return "Applies the location, then saves" }
        return "Save reminder"
    }

    private func handleSave() {
        guard canSave else { return }
        onSave()
    }
}
