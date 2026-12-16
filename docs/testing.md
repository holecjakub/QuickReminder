# Testing

Three layers, from fastest/narrowest to slowest/widest.

## 1. Unit tests — `swift test`

State-machine and pure-logic coverage: `NotchMachineTests`, `NotchStateTests`,
`NotchShapeTests`, `NaturalDateParserTests`, `SuggestionDateFormatterTests`,
`HotkeyShortcutTests`, `ScheduleDefaultsTests`, `DatePresetsTests`,
`ScheduleInputTests`, `ScheduleCommitTests`, `ScheduleOpeningTests`, `PresetDetailTests`, `PopUpMenuTests`,
`NotchMachineScheduleTests`, `MonthGridTests`, `SetDateStyleTests`, `TextRowSubmitTests`,
`ScheduleDraftTests`, `AccentContrastTests`, `ReminderLocationTests`, `LocationDraftTests`,
`LocationSavePlanTests`, `ReminderFillTests`, `BuildNotesTests`, `PlaceSearchModelTests`, `SuggestionTableTests`,
`CompletionFeedTests`, `NaturalDateParserReviewTests`, `NaturalDateParserTitleTests`, `SectionHandoffTests`, `HotkeyReservedShortcutTests`,
`ListSelectionTests`, `TextInputTests`, `ReminderComposerTests`, `ReminderFlagTests`, `SaveErrorNoticeTests`, `UrgentAlarmTests`, `PanelPopoverLevelTests` (see `Tests/QuickReminderCoreTests/`).
The exhaustive `NotchMachine` walk covers section changes and focus loss (23 events,
23 reachable shapes). `ReminderComposerTests` pin what a save writes (auto-applied
suggestion, dismissed phrase, day-only rule, phrase re-resolved at the moment of
Tab / save); `CompletionFeedTests` run `MapsPlaceSearch`'s completer half against a fake
completer.
Apple Maps and EventKit stay behind small protocols (`PlaceSearchService`,
`ReminderAlarmTarget`, `ReminderPriorityTarget`, `CompletionSource`), so the place search and the save mapping run against fakes:
no network, no event store, no reminders created.
The scheduling tests pin `now` and inject a Europe/Prague calendar (real DST
days) and cs_CZ / en_US locales. These run
headless, no app window, no Accessibility permission, and are what CI runs on
every push/PR via `swift test --parallel` (`.github/workflows/ci.yml`).

Run locally:

```
swift test
```

or `Scripts/test.sh`, a thin wrapper that runs `swift test` from the repo root and
passes flags through (`Scripts/test.sh --filter NaturalDateParserTests`):

```
Scripts/test.sh
```

This is the layer to extend when adding logic to the notch state machine, the
natural-language date parser, or anything else that does not need a live
window or real input events.

## 2. E2E smoke suite — `Scripts/e2e.sh`

Drives the actual built app on this Mac: real `osascript` keystrokes for the
hotkey/typing/Esc, a small CGEvent helper (`Scripts/click.swift`, compiled on
demand into `build/tools/click`) for notch clicks and hover moves, and
`screencapture` + Pillow pixel checks (`Scripts/e2e/pixels.py`) to assert on
what actually rendered — panel open/closed, the blue suggestion chip, the
hover swell, the save choreography, and so on.

```
Scripts/e2e.sh                # build, run every scenario, restore the app
Scripts/e2e.sh --no-build      # reuse the existing build/QuickReminder.app
Scripts/e2e.sh --only NAME     # run a single scenario
Scripts/e2e.sh --keep          # leave the test instance running afterwards
Scripts/e2e.sh --with-save     # also run save_choreography (creates a REAL
                                # reminder in your Reminders app — off by
                                # default, run deliberately)
Scripts/e2e.sh --no-catcher    # run without the TextEdit key catcher (below)
Scripts/e2e.sh --picker-style popover   # Set Date style for the test instance
                                # (-datePickerStyle in the argument domain,
                                # nothing persisted); default notch, always
                                # passed, so a style chosen in Settings
                                # never leaks into a run
```

Output is `PASS name` / `FAIL name (reason)` / `SKIP name (reason)` per
scenario plus a summary; the exit code is the failure count. Every step's
screenshot and a per-scenario log land under `build/e2e/<timestamp>/`, so a
`FAIL` can be diagnosed after the fact without rerunning.

Scenarios: `hotkey_open_close`, `type_suggestion_tab`, `czech_suggestion`,
`click_notch_opens`, `hover_swell`, `quick_crossing_no_swell`,
`click_outside_closes`, `margin_click_closes`, `reopen_during_close`,
`date_menu_preset` (popover style only: calendar menu → This Weekend by keyboard → accent chip),
`schedule_popover_typed` (⌘D → `zítra 14:00` → ↩ → accent chip),
`schedule_popover_preset_shortcut` (⌘D → ⌘3 → Tomorrow chip),
`schedule_popover_esc` (Esc closes only the popover, the panel stays open; a
second Esc closes it) — these three are style-agnostic and exercise whichever
Set Date style the instance runs (`--picker-style`) —,
`schedule_notch_expand` (In notch only: ⌘D grows the black panel below its
normal edge, ⌘K grows it further and back, Esc with the calendar open closes
only the calendar, the next Esc settles the blob back with the panel still
open and the keyboard in the title), `schedule_notch_return_sets` (⌘↩ Sets
with an empty title; then Shift-Tab towards the text rows until a typed letter
visibly lands in the notes row — only then is ↩ pressed, so the step fails if
the text-row routing breaks; it SKIPs when the notes row is not reached or the
letter lands in the title, which stays empty so nothing can be saved; the
routing itself is unit-tested in `TextRowSubmitTests`),
`schedule_notch_click_cancels` (a click inside the section keeps it; a click
on the title row cancels, no date chip), `schedule_notch_time_return` (↩ in
the time field applies the time and keeps the section open; ⌘↩ then Sets),
`schedule_notch_pill_toggles` (the calendar button opens Set Date below the
bar, which stays with its ✓, and a second click closes it without a date),
`schedule_notch_location` (the location button grows the Location section
below the bar — with room reserved for the Apple Maps suggestions, but short of
the Set Date calendar — the ✓ stays, Esc closes only the section),
`schedule_notch_section_switch` (⌘D → Set Date, the location button switches
to Location, ⌘D switches back; Esc, Esc — the two are about as tall now, so
this checks the panel stays grown and open, not which section shows) — the seven In-notch
scenarios SKIP with `--picker-style popover`; the section is
appended below the plain panel, so `schedule_notch_expand` also checks that
the ✓ is still there —, and (only with `--with-save`) `save_choreography`.

**Pinned clock:** `QR_NOW=2026-10-23T10:00` (local time, or any ISO 8601
timestamp) shifts the app's clock, read once at launch like `QR_TEXT_SCALE`;
time keeps running from there. The E2E runner passes it through to the test
instance, so date labels in screenshots (menu details, presets, chips) are
deterministic: `QR_NOW=2026-10-23T10:00 Scripts/e2e.sh`.

**Requirements to run this at all:**
- macOS, with the terminal that launches it granted Accessibility access
  (`System Settings > Privacy & Security > Accessibility`) — `osascript`
  keystrokes need it. The script probes this up front and exits 2 with a
  hint if it's missing.
- The built-in display's exact geometry is baked into the coordinates (this
  machine: 1800×1169 pt, notch centred at x≈901, open panel at x 601–1201 /
  y 0–240). If `system_profiler SPDisplaysDataType` shows no built-in Retina
  display, the hover/click-on-notch scenarios (`click_notch_opens`,
  `hover_swell`, `quick_crossing_no_swell`) are reported `SKIP` rather than
  failing outright; the rest still run against the virtual notch pill.
- Pixel thresholds (a fully open panel measures ~459k dark px in the capture
  region; closed, even hover-swollen, measures ~35k–45k) were calibrated by
  hand against this machine's Retina (2×) backing scale factor — see
  `Scripts/e2e/pixels.py` and the `DARK_OPEN_MIN`/`DARK_CLOSED_MAX` constants
  in `Scripts/e2e/lib.sh` if you need to retune them for a different display.

**Timing that turned out to matter** (see inline comments in
`Scripts/e2e.sh` for the specifics):
- A click on the closed notch needs the pointer to sit there for a while
  (~0.8s) before the click, not just a quick move-then-click — the SwiftUI
  tap gesture on the notch silhouette can miss if it lands mid hover-swell
  animation. The suite retries the click once before failing on this.
- The app's hover dwell is 90ms (`NotchLayout.hoverDwell`): a crossing needs
  to be faster than that to test "no swell", so `quick_crossing_no_swell`
  chains two bare `click move` calls with no sleep between them rather than
  relying on wall-clock sleeps.
- Every "closed" assertion tolerates the hover-swollen pill too (dark pixel
  count stays well under the open threshold either way), since where the
  mouse happens to be sitting after a previous step isn't always predictable.

**What this cannot do in CI:** GitHub-hosted macOS runners have no physical
notch, no logged-in Aqua session with Accessibility granted for `osascript`,
and no guaranteed screen geometry — so this suite is local-only by design and
is not wired into `ci.yml`. A future XCUITest or snapshot-testing layer would
close that gap by driving the app's accessibility tree directly (works
headless/CI, survives layout coordinate changes, can assert on view
hierarchy/labels instead of raw pixels) rather than emulating a human with
global keystrokes and screenshots; it would be a better fit for exact-text
and VoiceOver assertions, while this suite stays useful for “does it
actually look and animate right on a real notch” checks that a
view-hierarchy-based test can't see.

## 3. Manual screenshot poking — `Scripts/shot.sh`

For ad-hoc visual checks while developing (not a test suite): captures a
region of the built-in display to `build/shots/<name>.png`. See the
`Scripts/e2e/pixels.py` module if you want to script an assertion against
one of these directly.

## Manual: Urgent (after every macOS update)

Urgent goes through the private ReminderKit, which no automated test touches. Type a title,
turn on the alarm icon (no date: the “Urgent · in 1 hour” hint shows), save, then check that
`~/.local/bin/remkit-urgent <reminder id> get` (or Reminders.app) shows it as Urgent, and,
with a due time a few minutes ahead, that the iPhone rings like an alarm. Last checked:
macOS 27.2.1 (9 Dec 2026: the iPhone rang, Urgent set by `remkit-urgent`; 10 Dec 2026: the
panel's own button turned Urgent on, not waited for the ring). A failure shows “Saved, but Urgent
didn't turn on.” (or that the list doesn't support Urgent, or that it may be off) and logs
`QuickReminder: Urgent failed for …` (Console.app).

## E2E: what to know before running it

- **Key catcher (on by default).** Before the first scenario the runner opens a disposable,
  never-saved TextEdit document and places it under and around the panel (bounds 250,60 –
  1100,900), frontmost. Clicks the suite sends outside the panel — which the open panel passes
  through to whatever is below it — and any keystroke that misses the panel land there instead
  of in your apps. At the end the runner reads the document, closes it without saving, and a
  non-empty text is reported as `LEAK: …` and counted as a failure. `--no-catcher` turns it off.

- The runner **kills any running QuickReminder** (including a notarized copy from
  /Applications) and drives a fresh instance of `build/QuickReminder.app` launched with
  `QR_CAPTURE_PARKED=1`; at the end it relaunches whichever bundle was running before.
- It sends **real keystrokes and clicks** system-wide. Nothing is typed unless the panel is
  verified open by two independent pixel checks (large dark region *and* the blue
  "Reminders ▾" header), and the run aborts if the test instance did not start. The suite
  assumes the default `⇧⌘R` hotkey and default list: the dev build shares `UserDefaults`
  with the installed app, so a changed hotkey makes the hotkey scenarios fail (safely).
- `--with-save` creates a real reminder titled "E2E test reminder" in your default list and
  does not delete it.
- Screenshots under `build/e2e/<timestamp>/` cover a 600 × 240 pt strip at the top centre of
  the built-in display and may contain whatever sits there (menu bar, tab titles). The
  folder is gitignored; clear it before attaching logs to a bug report. `screencapture`
  needs Screen Recording permission for your terminal.
- Coordinates are calibrated for a 14" MacBook Pro (1800 × 1169 pt, notch at x ≈ 901);
  other notched Macs need the constants in `Scripts/e2e/lib.sh` adjusted.
- No scenario types into the Location field or picks an Apple Maps place (the suggestions need
  the network and vary); check the place search and a saved location by hand (see SPEC §1).
- The suggestion-chip checks detect the chip by colour saturation, so they FAIL (safely) when the selected list has a grey, brown or very dark colour; pick a coloured list before running.
