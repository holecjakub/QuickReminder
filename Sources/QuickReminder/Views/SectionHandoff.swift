import Foundation

/// Lets the open in-notch section keep its edit when the panel switches to the other section
/// (Location ↔ Set Date): the section registers `commitBeforeSwitch` while shown; the root view
/// calls it before switching and the section calls back once its edit is kept: Location after a
/// pick in flight is written, Set Date never for a typed text that is not a date (it beeps). A
/// plain reference box, not observed: nothing renders from it.
@MainActor
final class SectionHandoff {
    typealias Action = @MainActor () -> Void
    private(set) var commitBeforeSwitch: ((@escaping Action) -> Void)?
    private var owner: UUID?

    /// The shown section registers on appear. During a switch the new section may appear before
    /// the old one disappears, so only the current owner can unregister.
    func register(_ owner: UUID, _ commit: @escaping (@escaping Action) -> Void) {
        self.owner = owner
        commitBeforeSwitch = commit
    }

    func unregister(_ owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        commitBeforeSwitch = nil
    }

    /// Keeps the open section's edit, then runs `proceed` (at once when nothing is registered).
    func commitForSwitch(then proceed: @escaping Action) {
        if let commitBeforeSwitch { commitBeforeSwitch(proceed) } else { proceed() }
    }

    // MARK: Save with the Location popover open

    /// The Location popover edits the reminder live, so ⌘↩ while a pick resolves has to wait for it.
    private var settleHandler: ((@escaping Action) -> Void)?
    private var settleOwner: UUID?

    func registerSettle(_ owner: UUID, _ handler: @escaping (@escaping Action) -> Void) {
        settleOwner = owner
        settleHandler = handler
    }

    func unregisterSettle(_ owner: UUID) {
        guard settleOwner == owner else { return }
        settleOwner = nil
        settleHandler = nil
    }

    /// Runs `action` once a pick in flight is written; at once when nothing is pending.
    func whenSettled(_ action: @escaping Action) {
        if let settleHandler { settleHandler(action) } else { action() }
    }

    // MARK: Esc

    /// The Location field (section or popover) takes the first Esc while a suggestion row is
    /// highlighted (it clears the highlight, combobox style); true = consumed.
    private var escapeHandler: (() -> Bool)?
    private var escapeOwner: UUID?

    func registerEscape(_ owner: UUID, _ handler: @escaping () -> Bool) {
        escapeOwner = owner
        escapeHandler = handler
    }

    func unregisterEscape(_ owner: UUID) {
        guard escapeOwner == owner else { return }
        escapeOwner = nil
        escapeHandler = nil
    }

    /// Offers an Esc to the registered field first; false = close as usual.
    func handleEscape() -> Bool { escapeHandler?() ?? false }
}
