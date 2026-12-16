# Changelog

All notable changes to QuickReminder. Format: [Keep a Changelog](https://keepachangelog.com), versions follow [SemVer](https://semver.org). Release notes on GitHub are generated from the matching section here.

## Unreleased

### Added

- Urgent: the alarm button next to the flag marks a reminder as Urgent, so it rings like an alarm at its due time, on your iPhone too. Without a date it is due in an hour. Uses Apple's private ReminderKit (no public API exists); if a macOS update breaks it, or the list's account doesn't support Urgent, the reminder is still saved and the panel tells you.

### Changed

- “Mark as Urgent” in the date menu sets real Urgent and a date in an hour; it no longer flags the reminder (High priority).

### Fixed

- A date phrase in the title is resolved again when you save (or press Tab): “in 5 minutes” saved ten minutes later is no longer in the past, and “at 3pm” typed at 14:59 and saved at 15:01 moves to tomorrow.
- ⌘↩ during the collapse could save twice (Reduce Motion) or save a dismissed draft; ⌘D could reopen a popover on a closing panel.
- Typing went nowhere for ~1.4 s after saving; the frontmost app now gets the keyboard back immediately.
- The panel now closes when another app or window takes focus (Cmd-Tab, Settings) or on a click in the app's own windows; Show / `quickreminder://show` / Raycast while open re-focus it.
- Popovers no longer hang over the saved pill.
- The list picker (and the Set Date and Location popovers) no longer opens behind the panel.
- Reopening right after a display change mid-collapse used the old screen.
- The hotkey recorder refuses system and editing shortcuts (⌘V, ⌘Q, ⌘Tab…); the menu bar tooltip shows the current shortcut.
- Times with minutes or a leading zero (“v 6:00”, “06:30”) no longer jump to the afternoon; English “at 3:30” and “tomorrow 3:30” still mean 15:30, like “at 3”.
- “zítra 14.30” / “v pondělí 10.15” keep the time, and “zítra 10.12” is 10:12 tomorrow, not 10 Dec.
- “tomorrow morning at 9” / “zítra večer v 8” keep the day.
- Prices, fractions, “24/7”, “Good morning” and “look at 5 houses” no longer become dates.
- “zubař 15.11” reads 15 Nov like the Set Date field, and “odevzdat do 15.12” is 15 December instead of 15:12.
- “školení zítra od 9 do 17” is tomorrow at 9:00, and the title keeps “do 17”; “směna od 6 do 14 v pondělí” is Monday 6:00.
- “do pátku”, “do středy” and the other weekdays after do / od are recognised.
- “v 8 hodin”, “ve 14 h”, “at 3 o'clock” and “at 3 p.m.” no longer leave the unit in the title.
- Limits and floors (“do 20 %”, “do 15.”, “v 3. patře”) are not times.
- Titles keep their closing brackets, quotes and question marks.
- “tonight” late in the evening no longer gives a time in the past.
- “půl třetí ráno” is 2:30.
- “at 3pm in 2 days” keeps the time.
- An out-of-range year no longer hides the date.
- DST: typed and picked times agree (03:30).
- The Set Date time field rejects dates.
- Retyping the same place query no longer sticks at “Searching Apple Maps…”.
- Dimmed place suggestions stay pickable when a late update is dropped.
- ↩ on a highlighted suggestion no longer also commits the typed text (notch).
- Done, ✓, ⌘↩ and switching to Set Date while a place resolves wait for it instead of keeping the typed text without the location alarm.
- A whitespace-only location no longer shows as set.
- ↓ works on dimmed suggestions while searching, and the highlight survives keystrokes.
- VoiceOver announces an Apple Maps failure again after a recovery.
- Due dates are saved correctly with a non-Gregorian system calendar.
- The save error now clears when you edit the title or date, or after 6 s, so it no longer hides the date chip for good; a save that applied the title's date still shows its error.
- The Reminders permission prompt (first launch, failed save) no longer closes the panel and loses the draft.
- Reduce Motion is respected by the chip, flag and month animations.
- Settings notices Reminders access granted later.
- The pointing-hand cursor no longer sticks when a hovered button disappears.
- A deleted default list no longer leaves the list picker blank.
- The flag button tells VoiceOver whether it is on.
- Marked (IME) text no longer survives a reset of the fields.

### Changed

- A place picked from Apple Maps also writes the 📍 line in Notes, as a fallback for Exchange / CalDAV lists that drop location alarms.
- Dev: `ReminderComposer` holds the composer's suggestion and save logic (unit-tested); the flag → High priority mapping is `RemindersService.applyFlag`; `CompletionFeed` is the testable completer half of `MapsPlaceSearch`; `PlaceSearchField` is shared by both Location styles.

## 0.6.0

- **Places from Apple Maps.** Typing in the Location field (in the notch and in the popover) now suggests places from Apple Maps, up to five, right under the field. Use ↑ / ↓ and ↩, or click one, to pick it. Typing without picking still works as before.
- **Real Reminders locations.** A picked place is saved as the reminder's location in Reminders, with an alert when you arrive there or when you leave (new Arriving / Leaving choice in the Location section, Arriving by default), like Reminders' own “When arriving / When leaving”. It no longer adds a 📍 line to Notes. Text you typed without picking a place is still kept in Notes as 📍 …. A due date keeps its own time alert next to the location alert. No location permission or account needed.
- The in-notch Location section is taller now: it keeps room for the suggestions, so the panel does not jump while you type.
- With a suggestion highlighted, Esc goes back to the field first; the next Esc closes Location. The highlight stays on the same place when Apple Maps refines the list. Suggestions still shown from your previous typing can be picked while new ones load. Reopening Location doesn't search again until you edit the text. VoiceOver says the result count once per change and reports when Apple Maps is unavailable.
- Dev: `ReminderLocation` (text + picked `PickedPlace` + `LocationProximity`) replaces the plain location string; `LocationSavePlan` decides note line vs `EKStructuredLocation` (100 m radius, `.enter` / `.leave` proximity alarm) and `RemindersService.fill` writes notes and both alarms behind `ReminderAlarmTarget`; `PlaceSearchModel` (250 ms debounce, ≥ 2 characters, stale results and picks dropped, ↑/↓ highlight kept across refinements, Esc clears it first via `SectionHandoff.handleEscape`, VoiceOver announcements; `SuggestionTable` keeps the shown rows resolvable) runs on `PlaceSearchService` (`MapsPlaceSearch`: `MKLocalSearchCompleter` + `MKLocalSearch`); `LocationMetrics` reserves 5 × 34 pt rows (262 pt section, 523 pt panel at 100 %); MapKit and CoreLocation are linked; E2E `schedule_notch_location` / `schedule_notch_section_switch` follow the taller section.

## 0.5.3

- **Location in the notch.** In notch style the location button no longer opens a glass popover: the panel grows a Location section below the bottom bar, with the same motion as Set Date (Clear · Cancel · Done, ↩ = Done, Esc / Cancel keep the old location, ✓ applies an edit and saves). One section is open at a time; the location and calendar buttons (and `⌘D`) switch between them, and switching keeps what you typed: an edited location or date is applied before the other section opens (a typed date that is not one beeps and stays). The popover style keeps the popover. The location is trimmed the same way in both styles.
- **Set Date in the notch keeps the panel as it is.** Opening it (calendar button, `⌘D`, the date chip) no longer redraws the panel: the header, title, notes and the bottom bar with ✓ stay where they are, and the panel only grows downward with Set Date added below the bottom bar. The calendar button closes it again. ✓ while it is open saves the reminder with the date you edited there (an untouched Set Date leaves the date as it was; a typed date or time that is not one beeps and nothing is saved). ⌘↩ keeps meaning Set while it is open, even with the ✓ now on screen. Esc closes an open list or location popover first. On short screens only the Set Date part scrolls, keeping the field, time row or picked day in view.
- Opening and closing Set Date in the notch no longer blinks or shifts the panel: the window keeps one size from open to close (sized for Set Date's calendar when the panel opens), so only the black shape grows. Clicks, scrolls and hovers beside or below the black shape reach the app there, as before.
- Typing right after opening the panel no longer goes to the app behind it now and then: the panel becomes the key window before its transparent part starts passing the mouse through, so keystrokes always reach the panel.
- Dev: `NotchSection` (none / `schedule(controls|calendar)` / `location`) is the one open-section state (`NotchMachine.sectionChanged`, `NotchState.section`); `NotchLayout` appends the section to the full plain content (`scheduleContentHeight = contentHeight + section + 20`; `.controls` 519 pt, `.calendar` 751 pt at 100 % with a 39 pt band); the open canvas is sized once per open (`NotchLayout.openCanvasSize`, 648 × 775 pt at 100 % in notch style) and the `growCanvasForSchedule` / `fitCanvasToPanel` effects are gone; `ignoresMouseEvents` follows the pointer while open (`NotchLayout.passesMouseThrough`) and is re-checked after relayouts, menus / popovers and mouse-ups, never flipped mid-press (`NotchLayout.shouldIgnoreMouse`, `canvasPoint`); the click-to-cancel band is the header, title and notes (`NotchLayout.clickCancelsSection`); ✓ is decided by `ScheduleDraft.prepareSave` / `LocationDraft.saveDecision`, a switch by `prepareSwitch` / `textToKeepOnSwitch`; Location is 347 pt tall at 100 % (`LocationMetrics`). E2E: a disposable TextEdit key catcher (on by default, `--no-catcher`) takes stray clicks and keystrokes and counts any leak as a failure; new scenarios `schedule_notch_pill_toggles`, `schedule_notch_location`, `schedule_notch_section_switch`; `assert_save_button_present` looks for the ✓ itself.

## 0.5.2

- In notch style, the calendar button in the bottom bar opens Set Date in the notch directly; it used to open the old native preset menu first (Custom… led to the notch). The popover style keeps the menu.

## 0.5.1

- Labels on the list colour (Set, the selected time chip, the picked day) are white again on blue, purple and red lists, as on macOS's own buttons; only light colours (orange, green, yellow, light blue), where white falls under 3:1, get a dark label. 0.5.0 required 4.5:1 and turned blue lists black.

## 0.5.0

- Raycast: opening QuickReminder from Raycast (or Spotlight, Finder, the Dock) opens the panel, whether the app is running or not; it used to do nothing while running. Launch at login stays silent. `Scripts/raycast/quick-reminder.sh` adds a “Quick Reminder” Raycast Script Command.
- The pill icons (date, location, flag) are smaller: 18 pt instead of 22 pt, in the same 38 pt hit targets.
- **Set Date in the notch.** New setting Settings → Set Date → Date picker style: *In notch* (default) or *Popover*. In notch, `⌘D`, Custom… or the date chip grow the black panel itself instead of opening a popover: the bottom bar gives way to the Set Date controls restyled for black (type field with live preview, six presets on `⌘1`…`⌘6`, day + typed time with 9/12/15/19 chips, Clear · Cancel · Set), and `⌘K` or the day button grows it further for a month grid (arrow keys move the day). ↩ / ⌘↩ set the date, also from the title or notes; ↩ in the time field just applies the time. Esc steps back: calendar first, then the section, then the panel. A click on the header, title or notes cancels like a click outside the popover. On short screens or at large text sizes the panel stops above the Dock and the controls scroll. Reduce Motion: a plain height change and fades.
- Set Date labels read as one format in every locale: day and time are composed instead of joined by the language's “at” (English UI with a Czech region read “24. 10. 2026 at 9:00” and “Sat 09:00” next to chips saying “9:00”). The preview reads “Saturday 24. 10. 9:00”, presets and Set “Sat 9:00”, “1. 11. 9:00”; calendar-menu details follow (“Nov 1 9:00 AM”).
- When two presets land on the same time (Tomorrow and This Weekend on a Friday) only one card is highlighted: the one you picked, otherwise the first.
- The Set button and the selected time chip / day stay readable on light list colours: their label turns dark when white would fall below 4.5:1 (orange, yellow, the default blue, purple).
- Dev: one Set Date model for both styles (`ScheduleDraft`); the panel height model covers the grown states and the screen clamp (`NotchLayout.openSize(notchBandHeight:schedule:maxHeight:)`, `ScheduleMetrics`) and the state machine a schedule event, all unit-tested. `Scripts/e2e.sh --picker-style popover|notch` (default `notch`, passed to the test instance in the argument domain); new In-notch scenarios `schedule_notch_expand`, `schedule_notch_return_sets`, `schedule_notch_click_cancels`, `schedule_notch_time_return`.

## 0.4.0

- **No more analog clock.** Remind Me Later… opened a graphical picker whose time had to be set by dragging clock hands. It is replaced by a Set Date popover (`⌘D`, Custom… in the calendar menu, or a click on the date chip): type a date (“zítra 14:00”, “fri 2pm”, “14”, “1430”, “+2h”), pick one of six presets (`⌘1`…`⌘6`, one click), or set the day and type the time (9/12/15/19 chips, a date-only calendar behind `⌘K`). Nothing changes until Set; Esc or a click outside cancels and leaves the panel open. The title's live date suggestion is prefilled.
- The calendar menu shows what each row resolves to (“This Weekend  so 9:00”) and gains This Evening, This Weekend and Next Week; rows keep their positions (labels adapt, e.g. “Tomorrow Evening” after 18:30).
- **Behaviour change:** a day-only date for today after 9:00 (“today”, “dnes”) now lands on the next :00 or :30 at least 15 minutes ahead instead of the next full hour. Tab, typing and presets share this rule (`ScheduleDefaults`).
- Dev: `QR_NOW=2026-10-23T10:00` pins the app's clock for screenshots and E2E; four new E2E scenarios (`date_menu_preset`, `schedule_popover_typed`, `schedule_popover_preset_shortcut`, `schedule_popover_esc`).
- Set Date review fixes: preset details and the Set button show the date from a week out (“Nov 1 at 9:00 AM”; Next Month on a Saturday read “Sun 9:00”, like Tomorrow); the title's date phrase is stripped whenever a date opened from it is set, also after editing the text, using the controls or a preset (it used to stay in the title); `15.11` / `24.12` / `1.12` are dates, not 15:11 or “Not a date”; VoiceOver announces the typed preview and names the calendar and time chips; closing the calendar with `⌘K` returns focus to the field; 12/24-hour changes apply without a relaunch; the invalid hint suggests an English example in English (“tomorrow 2pm”) and the placeholder fits the field.
- Esc while a popover (list picker, Set Date, location) is open now closes just the popover; it used to close the whole panel, because the non-activating panel stays the key window and received the Esc.

## 0.3.0

- Settings… now opens a window (it silently did nothing: the SwiftUI `Settings` scene has no responder in an accessory app driven by AppKit); the app is a plain `NSApplication` entry point and the settings form lives in its own window.
- New setting: Launch at login (`SMAppService`, with the System Settings approval hint).
- Quit in the status-bar menu was greyed out (its target could not perform `terminate:`); fixed.

## 0.2.0

- The open panel is exactly as tall as its content: the ✓ button now sits 20 pt from the bottom edge, the same as from the right edge (the stack used to overflow an undersized 214 pt frame and was centred-and-clipped by 13 pt at both ends). `NotchLayout.contentHeight` sums the vertical rhythm and is pinned by a unit test.
- `NOTICE.md`: trademark notice and acknowledgements of the notch projects whose published geometry the silhouette follows (DynamicNotchKit, NotchDrop, boring.notch); README and SPEC say “inspired by” the iOS overlay instead of “recreates 1:1”; `reference/` ignores images so no third-party screenshot can be committed again.
- The panel takes the selected reminder list's colour (header, ✓, chips, caret, saved badge).
- Hover feedback follows macOS HIG: a soft highlight behind controls instead of scaling; the date menu is a native popup from a plain button, so the pill row no longer shifts on hover.
- Pill icons (calendar, location, flag) are optically the same size: rendered through AppKit's symbol configuration instead of SwiftUI's symbol image, which drew the badge symbol much smaller.
- The panel respects the system text size (Accessibility → Display → Text size): fonts, controls and the panel height scale with it.
- Panel state machine extracted into a pure `NotchMachine` reducer with exhaustive sequence tests; unit tests moved to Swift Testing (`swift test`, SwiftPM `QuickReminderCore` target).
- Hovering the notch swells the closed silhouette with a small spring and taps the trackpad; click and hover now come from the always-on notch window instead of global mouse monitoring.
- E2E: local end-to-end smoke suite (`Scripts/e2e.sh`) drives the real built app with `osascript` keystrokes and a CGEvent click helper, asserting on screenshot pixels — hotkey/click/Esc open-close, EN/CZ suggestion chips, hover swell vs. quick crossing, outside/margin click to close, reopen-during-close, and a guarded save choreography check. See `docs/testing.md`.

## 0.1.0

First public build.

- Quick-reminder panel that grows out of the MacBook notch (boring.notch-style silhouette, spring choreography, Reduce Motion fallback); virtual notch pill on displays without one.
- Layout and colours matched 1:1 to the iOS 26 quick-reminder overlay: list picker, title and notes, date / location / flag pill, save button.
- Natural-language dates in the title, English and Czech (“tomorrow at 2pm”, “zítra ve 14:00”, “v pátek”, “12. března”, “in 2 hours”, “za 30 minut”) with a suggestion chip, Tab/click to apply, auto-apply on save.
- “Saved” choreography: the panel collapses to a wide notch pill, the checkmark flies in and ticks, the notch returns.
- Global hotkey (⇧⌘R, configurable, Carbon, no Accessibility permission), click on the notch, menu-bar item, `quickreminder://show|hide|toggle` URL scheme (rate-limited, ignored during Secure Event Input).
- Saves to Apple Reminders via EventKit; inline error when access is missing.
- Signed with Developer ID, hardened runtime, notarized. Intentionally unsandboxed (see SPEC §5).
