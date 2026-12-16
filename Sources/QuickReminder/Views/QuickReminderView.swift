import SwiftUI

/// Root of the quick-reminder UI, laid out 1:1 with the iOS 26 overlay
/// (header → input → bottom bar), sitting below the notch band.
@MainActor
struct QuickReminderView: View {
    /// Height of the notch / menu-bar band the content must stay below.
    let notchBandHeight: CGFloat
    /// Geometry namespace shared with the saved badge (the ✓ flies into the notch on save).
    let saveNamespace: Namespace.ID
    /// True from the moment of saving until the window is ordered out: the save button has
    /// handed its geometry to the saved badge and must stay out of the hierarchy.
    let saveButtonYielded: Bool
    @ObservedObject private var remindersService = RemindersService.shared
    @AppStorage("selectedListId") private var selectedListId: String = ""
    @AppStorage(SetDateStyle.defaultsKey) private var pickerStyle: SetDateStyle = .defaultStyle
    @EnvironmentObject private var notch: NotchState

    @State private var title: String = ""
    @State private var notes: String = ""
    @State private var dueDate: Date? = nil
    @State private var flagged: Bool = false
    @State private var urgent: Bool = false
    /// The reminder is saved and ReminderKit is turning Urgent on (`UrgentAlarm`); the panel
    /// collapses once that is done. Meanwhile the panel takes no edits and no second save: they
    /// would be lost with the draft.
    @State private var urgentInFlight: Bool = false
    /// Bumped on every show: a late Urgent result only acts on the panel that started its save.
    @State private var panelSession: Int = 0
    /// Urgent failed after that panel closed: said on the next open.
    @State private var pendingUrgentFailure: UrgentAlarm.Failure? = nil
    @State private var location = ReminderLocation()
    @State private var showListPicker: Bool = false
    @State private var showLocationField: Bool = false
    /// The Set Date popover (Popover style only). The in-notch sections have no flags of their own:
    /// they are shown from `notch.section`, the panel's single source of truth.
    @State private var showSchedulePopover: Bool = false
    @State private var saveError: SaveErrorNotice? = nil
    @State private var suggestion: DateSuggestion? = nil
    @State private var dismissedSuggestionText: String? = nil
    /// The preset that wrote `dueDate`, if one did: Set Date highlights it rather than every preset
    /// landing on the same minute (`DatePreset.highlighted`).
    @State private var presetPick: PresetPick? = nil
    /// Lets the open in-notch section keep its edit when the panel switches to the other one.
    @State private var handoff = SectionHandoff()


    @Environment(\.listAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The date / suggestion spring; none with Reduce Motion (SPEC: no spring / blur / scale).
    private var chipSpring: Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8) }
    /// Chips fade in place with Reduce Motion instead of sliding up.
    private var chipTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom))
    }

    /// Something Esc should close before the panel (popovers, the in-notch section).
    private var anyPopoverShown: Bool { showListPicker || showLocationField || showSchedulePopover || sectionOpen }

    private var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The in-notch Set Date section is shown (the blob has grown for it). Driven by the panel's
    /// schedule state, so the section and the blob change in the same spring transaction.
    private var schedulingInNotch: Bool { notch.section.isSchedule }
    /// The in-notch Location section is shown.
    private var locationInNotch: Bool { notch.section == .location }
    /// Any in-notch section (Set Date or Location) is shown below the bottom bar.
    private var sectionOpen: Bool { notch.section != .none }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The physical notch / menu-bar band. Content starts below it.
            Color.clear.frame(height: notchBandHeight)

            HeaderView(
                remindersService: remindersService,
                selectedListId: $selectedListId,
                showListPicker: $showListPicker,
                isLocked: urgentInFlight,
                onClose: { PanelController.shared.hide() }
            )
            .padding(.top, 8)

            InputView(
                title: $title,
                notes: $notes,
                onSubmit: submitFromTextRow,
                onTab: { applySuggestionIfAny() },
                isLocked: urgentInFlight
            )
            .padding(.top, 10)

            // The plain panel never changes for a section: chip slot and bottom bar stay put.
            regularBottom
                .disabled(urgentInFlight)

            // In notch: Set Date or Location (one at a time) is appended below the bottom bar; the
            // blob grows downward only.
            if schedulingInNotch {
                ScheduleNotchSection(
                    selectedDate: $dueDate,
                    presetPick: $presetPick,
                    accent: accent,
                    initialText: dueDate == nil ? suggestion?.matchedText : nil,
                    onConsumeSuggestion: stripSuggestionPhrase,
                    showsCalendar: notch.section == .calendar,
                    onToggleCalendar: {
                        PanelController.shared.setSection(notch.section == .calendar ? .controls : .calendar)
                    },
                    onClose: { PanelController.shared.setSection(.none) },
                    onSaveReminder: { saveReminder(afterSection: true) },
                    handoff: handoff
                )
                .disabled(urgentInFlight)
                // Takes the rest of the grown panel; only its rows scroll when the screen clamps the
                // height (everything above is the fixed plain panel).
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.bottom, Theme.horizontalPadding)
                // The section's rows stagger in themselves; leaving, it fades quicker than it came
                // while the blob retracts over it.
                .notchSectionTransition()
            } else if locationInNotch {
                LocationNotchSection(
                    location: $location,
                    accent: accent,
                    onClose: { PanelController.shared.setSection(.none) },
                    onSaveReminder: { saveReminder(afterSection: true) },
                    handoff: handoff
                )
                .disabled(urgentInFlight)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.bottom, Theme.horizontalPadding)
                .notchSectionTransition()
            }
        }
        .padding(.horizontal, Theme.horizontalPadding + NotchLayout.openTopRadius)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(setDateShortcut)
        .onReceive(NotificationCenter.default.publisher(for: .panelWillShow)) { _ in
            // Belt and braces next to the locale notification: a 12/24-hour switch while the app
            // ran shows up on the next open at the latest.
            SuggestionDateFormatter.invalidateCache()
            resetState()
            panelSession += 1
            urgentInFlight = false
            if let failure = pendingUrgentFailure {
                pendingUrgentFailure = nil
                showUrgentFailure(failure)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .panelDidHide)) { _ in
            showListPicker = false
            showLocationField = false
            showSchedulePopover = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .panelDismissPopovers)) { _ in
            // One level per Esc: an open list / location popover first (the bottom bar is
            // reachable while Set Date is open), only then Set Date.
            // A highlighted Apple Maps suggestion takes the first Esc (back to the field).
            if (showLocationField || locationInNotch), handoff.handleEscape() { return }
            if showListPicker || showLocationField {
                showListPicker = false
                showLocationField = false
                return
            }
            // In-notch Set Date steps back one level per Esc: calendar → controls → closed.
            if sectionOpen {
                PanelController.shared.setSection(notch.section.afterEscape)
            } else {
                showSchedulePopover = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .panelCancelSection)) { _ in
            if sectionOpen { PanelController.shared.setSection(.none) }
        }
        .onChange(of: anyPopoverShown) { _, shown in
            PanelController.shared.popoverIsOpen = shown
        }
        .onChange(of: showSchedulePopover || sectionOpen) { _, isShown in
            // Hand the keyboard back to the panel's title row once Set Date closes.
            if !isShown { DispatchQueue.main.async { PanelController.shared.restoreKeyFocus() } }
        }
        .animation(chipSpring, value: dueDate != nil)
        .animation(.easeOut(duration: 0.18), value: suggestion?.matchedText)
        .onChange(of: title) { _, newValue in
            clearSaveErrorIfEdited()   // editing again: the error no longer hides the chips
            updateSuggestion(for: newValue)
        }
        .onChange(of: dueDate) { _, newValue in
            clearSaveErrorIfEdited()
            if newValue == nil { updateSuggestion(for: title) }
        }
        // Long enough to read, then the chip slot is free again.
        .task(id: saveError) {
            guard let notice = saveError, !notice.sticky else { return }
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            saveError = nil
        }
    }

    /// Date chip / suggestion / error slot and the bottom bar (always shown, also while the in-notch
    /// Set Date section is open below them).
    private var regularBottom: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Fixed-height slot for the date chip / suggestion / error, so the bottom bar never
            // jumps when one of them appears (iOS keeps this gap empty until a date is set).
            ZStack(alignment: .bottomLeading) {
                Color.clear
                if let saveError {
                    Text(saveError.message)
                        .font(.system(size: Theme.s(12), weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.23))
                        .padding(.leading, Theme.s(21) + 10)
                        .transition(.opacity)
                } else if let date = dueDate {
                    dateChip(date)
                        .transition(chipTransition)
                } else if let suggestion {
                    suggestionChip(suggestion)
                        .transition(chipTransition)
                } else if urgent {
                    urgentDefaultChip
                        .transition(chipTransition)
                }
            }
            .frame(height: Theme.s(26))
            .padding(.bottom, 8)

            BottomBar(
                dueDate: $dueDate,
                flagged: $flagged,
                urgent: $urgent,
                location: $location,
                canSave: canSave && !urgentInFlight,
                onSave: { saveReminder() },
                showLocationField: $showLocationField,
                showSchedulePopover: $showSchedulePopover,
                onOpenSetDate: openSetDate,
                onToggleSetDate: toggleSetDate,
                setDateOpen: schedulingInNotch,
                locationOpen: locationInNotch,
                onToggleLocation: toggleLocation,
                handoff: handoff,
                presetPick: $presetPick,
                suggestionText: suggestion?.matchedText,
                onConsumeSuggestion: stripSuggestionPhrase,
                saveNamespace: saveNamespace,
                saveButtonYielded: saveButtonYielded
            )
            .padding(.bottom, Theme.horizontalPadding)   // same inset below the ✓ as beside it
        }
    }

    // MARK: Natural-language date suggestion (Reminders-style, EN + CZ)

    private func updateSuggestion(for text: String) {
        let state = ReminderComposer.suggestion(for: text, dueDate: dueDate,
                                                dismissedText: dismissedSuggestionText, now: AppClock.now)
        suggestion = state.suggestion
        dismissedSuggestionText = state.dismissedText
    }

    /// Applies the current suggestion (`ReminderComposer.apply`: re-resolved against now, day-only
    /// rule, phrase stripped unless that empties the title).
    @discardableResult
    private func applySuggestionIfAny() -> Bool {
        guard let s = suggestion else { return false }
        let applied = ReminderComposer.apply(s, to: title, now: AppClock.now)
        withAnimation(chipSpring) {
            dueDate = applied.dueDate
            suggestion = nil
        }
        title = applied.title
        return true
    }

    /// Removes the suggestion's phrase from the title (unless that would empty it) and drops the
    /// suggestion. Used by the Set Date popover / section committing the prefilled phrase.
    private func stripSuggestionPhrase() {
        guard let s = suggestion else { return }
        withAnimation(chipSpring) { suggestion = nil }
        title = ReminderComposer.stripping(s, from: title)
    }

    /// ⌘D from the title or notes opens Set Date. An invisible button keeps the shortcut in
    /// SwiftUI's key-equivalent pass (the text view does not bind ⌘D); `.hidden()` would drop it.
    private var setDateShortcut: some View {
        Button("") {
            // Only while the panel takes input: never a section on a closing panel.
            if !saveButtonYielded, !urgentInFlight, PanelController.shared.isAcceptingInput { openSetDate() }
        }
            .keyboardShortcut("d", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func suggestionChip(_ s: DateSuggestion) -> some View {
        HStack(spacing: 8) {
            Button { applySuggestionIfAny() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: Theme.s(12), weight: .medium))
                    Text(Self.suggestionFormatter.string(from: s.date, hasTime: s.hasTime))
                        .font(.system(size: Theme.s(13), weight: .medium))
                    Text("⇥")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.1)))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(accent.opacity(0.14)))
                .contentShape(Capsule())
            }
            .buttonStyle(HoverButtonStyle())
            .accessibilityLabel("Use suggested date")

            Button {
                dismissedSuggestionText = s.matchedText
                withAnimation(.easeOut(duration: 0.15)) { suggestion = nil }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .buttonStyle(HoverButtonStyle())
            .accessibilityLabel("Dismiss suggestion")
        }
        .padding(.leading, Theme.s(21) + 10)
    }

    private static let suggestionFormatter = SuggestionDateFormatter()

    private func dateChip(_ date: Date) -> some View {
        HStack(spacing: 6) {
            // Clicking the date reopens Set Date on it.
            Button { openSetDate() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .font(.system(size: Theme.s(12), weight: .medium))
                    Text(Self.suggestionFormatter.string(from: date, hasTime: true))
                        .font(.system(size: Theme.s(13), weight: .medium))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverButtonStyle())
            .accessibilityLabel("Change date")
            .accessibilityValue(Self.suggestionFormatter.string(from: date, hasTime: true))
            Button { dueDate = nil } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear date")
        }
        .foregroundStyle(accent)
        .padding(.leading, Theme.s(21) + 10)
    }

    /// ⌘D, Custom… and the date chip. In notch: the panel grows (the machine ignores it unless the
    /// panel is open, so nothing can get stuck half-shown); otherwise the popover.
    private func openSetDate() {
        switch pickerStyle {
        // Already open (e.g. on the calendar): ⌘D must not collapse it back to the controls.
        case .notch: if !schedulingInNotch { switchSection(to: .controls) }
        case .popover: showSchedulePopover = true
        }
    }

    /// ↩ in the title or notes: the open in-notch section's commit (Set / Done), otherwise save.
    private func submitFromTextRow() {
        guard !urgentInFlight else { return }   // saved; Urgent is being turned on
        switch ScheduleCommit.textRowSubmit(sectionOpen: sectionOpen, canSave: canSave) {
        case .commitSection: NotificationCenter.default.post(name: .sectionCommitRequested, object: nil)
        case .saveReminder: saveReminder()
        case .none: break
        }
    }

    /// The calendar button in notch style: opens Set Date, or closes it (Cancel) when it is open.
    private func toggleSetDate() {
        if schedulingInNotch { PanelController.shared.setSection(.none) } else { switchSection(to: .controls) }
    }

    /// Opens `target`. When the other section is shown, its edit is kept first (Location: what was
    /// typed; Set Date: an edited date is Set), like ✓ would; an invalid typed date blocks the
    /// switch (the section beeps). Closing a section (Cancel, Esc, its own button) never writes.
    private func switchSection(to target: NotchSection) {
        guard PanelController.shared.isAcceptingInput else { return }
        guard sectionOpen, notch.section != target else {
            PanelController.shared.setSection(target)
            return
        }
        let origin = notch.section
        handoff.commitForSwitch {
            // Location may have waited for a pick: only if it is still the open section.
            guard PanelController.shared.isAcceptingInput, notch.section == origin else { return }
            PanelController.shared.setSection(target)
        }
    }

    /// The location button in notch style: opens Location below the bar (switching over from Set
    /// Date if that is open), or closes it again.
    private func toggleLocation() {
        guard PanelController.shared.isAcceptingInput else { return }
        if locationInNotch { PanelController.shared.setSection(.none) } else { switchSection(to: .location) }
    }

    /// ✓ (and ⌘↩ when no section is open). While an in-notch section is open, ✓ asks it first:
    /// Set Date (`ScheduleDraft.prepareSave`) Sets an edited draft and then saves, saves an
    /// untouched one as it is, and beeps without saving for an invalid one; Location
    /// (`LocationDraft.saveDecision`) applies an edited field, then saves. The section calls back
    /// with `afterSection: true`.
    private func saveReminder(afterSection: Bool = false, settled: Bool = false) {
        guard !saveButtonYielded else { return }   // already saved; the ✓ is flying
        guard !urgentInFlight else { return }      // saved; Urgent is being turned on
        // A key equivalent that still lands on a closing panel (collapse, Reduce Motion) never saves.
        guard PanelController.shared.isAcceptingInput else { return }
        guard afterSection || !sectionOpen else {
            NotificationCenter.default.post(name: .sectionSaveRequested, object: nil)
            return
        }
        // Popover style: a place being loaded is written first (`SectionHandoff.whenSettled`).
        if showLocationField, !settled {
            handoff.whenSettled { saveReminder(afterSection: afterSection, settled: true) }
            return
        }
        // Like iOS Reminders: an un-dismissed date phrase is applied automatically on save
        // (`ReminderComposer.planSave`, re-resolved against the moment of saving).
        let plan = ReminderComposer.planSave(
            ReminderComposer.Draft(title: title, notes: notes, dueDate: dueDate, suggestion: suggestion,
                                   location: location, flagged: flagged, urgent: urgent,
                                   selectedListId: selectedListId),
            now: AppClock.now)
        if plan.appliedSuggestion {
            withAnimation(chipSpring) {
                dueDate = plan.dueDate
                suggestion = nil
            }
            title = plan.title
        }
        guard let request = plan.request else { return }
        do {
            let reminderID = try remindersService.save(
                title: request.title,
                notes: request.notes,
                calendarID: request.calendarID,
                dueDate: request.dueDate,
                flagged: request.flagged,
                location: request.location
            )
            if request.urgent {
                turnOnUrgent(reminderID: reminderID)
            } else {
                PanelController.shared.collapseAfterSave()
            }
        } catch {
            withAnimation(.easeOut(duration: 0.2)) {
                // Recorded with the title / date this save left, so the onChange handlers that its
                // own auto-applied suggestion triggers do not count as an edit.
                saveError = SaveErrorNotice(message: error.localizedDescription,
                                            title: plan.appliedSuggestion ? plan.title : title,
                                            dueDate: plan.appliedSuggestion ? plan.dueDate : dueDate)
            }
            AccessibilityNotification.Announcement(error.localizedDescription).post()
            NSSound.beep()
            if !remindersService.hasAccess {
                Task {
                    await remindersService.requestAccess()
                    PanelController.shared.restoreKeyFocusAfterPrompt()
                }
            }
        }
    }

    /// The reminder is saved; Urgent goes on through ReminderKit off the main actor (a synchronous
    /// XPC round trip, waited for at most `UrgentAlarm.timeLimit`), then the panel collapses as after
    /// any save (`ReminderComposer.urgentOutcome`). If ReminderKit fails (a macOS update can break the
    /// private API), has no Urgent for the list's account or does not answer in time, the reminder stays saved
    /// without Urgent and the user is told: now, with the draft cleared so ✓ cannot save it twice,
    /// or on the next open when the panel closed meanwhile.
    private func turnOnUrgent(reminderID: String) {
        urgentInFlight = true
        // The draft is saved: no popover may stay open on it, or on the empty draft after a failure.
        showListPicker = false
        showLocationField = false
        showSchedulePopover = false
        let session = panelSession
        Task {
            let failure = await UrgentAlarm.enableInTime(
                enable: { UrgentAlarm.enable(reminderID: reminderID) },
                late: { NSLog("QuickReminder: late Urgent result for %@: %@", reminderID, $0.map { String(describing: $0) } ?? "on") }
            )
            if let failure {
                NSLog("QuickReminder: Urgent failed for %@: %@", reminderID, String(describing: failure))
            }
            let sameSession = session == panelSession && PanelController.shared.isAcceptingInput
            if session == panelSession { urgentInFlight = false }
            switch ReminderComposer.urgentOutcome(failure: failure, sameSession: sameSession) {
            case .collapse:
                PanelController.shared.collapseAfterSave()
            case .clearDraftAndShowFailure:
                // An open in-notch section still holds the saved draft's date / place.
                if sectionOpen { PanelController.shared.setSection(.none) }
                resetState()
                if let failure { showUrgentFailure(failure) }
                // Locking may have taken the focus off a control; a turn later the title can have it.
                DispatchQueue.main.async { PanelController.shared.restoreKeyFocus() }
            case .showFailureOnNextOpen:
                pendingUrgentFailure = failure
                NSSound.beep()
            case .nothing:
                break
            }
        }
    }

    /// The Urgent failure notice: stays until the user types, spoken by VoiceOver.
    private func showUrgentFailure(_ failure: UrgentAlarm.Failure) {
        let message = ReminderComposer.urgentFailedMessage(failure)
        withAnimation(.easeOut(duration: 0.2)) {
            saveError = SaveErrorNotice(message: message,
                                        title: title, dueDate: dueDate, sticky: true)
        }
        AccessibilityNotification.Announcement(message).post()
        NSSound.beep()
    }

    /// Urgent with no date yet (none set, no phrase in the title): the save makes it due in an
    /// hour, so say so before saving.
    private var urgentDefaultChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "alarm")
                .font(.system(size: Theme.s(12), weight: .medium))
            Text("Urgent · in 1 hour")
                .font(.system(size: Theme.s(13), weight: .medium))
        }
        .foregroundStyle(Theme.urgentRed.opacity(0.85))
        .padding(.leading, Theme.s(21) + 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Urgent, due in 1 hour when saved")
    }

    private func clearSaveErrorIfEdited() {
        if let saveError, !saveError.survives(title: title, dueDate: dueDate) { self.saveError = nil }
    }

    private func resetState() {
        title = ""
        notes = ""
        dueDate = nil
        flagged = false
        urgent = false
        location = ReminderLocation()
        saveError = nil
        suggestion = nil
        dismissedSuggestionText = nil
        presetPick = nil
        showSchedulePopover = false
    }
}
