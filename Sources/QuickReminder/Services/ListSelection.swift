import Foundation

/// The saved default list (`selectedListId`) can outlive the list itself. A stale id is repaired
/// to "" (the system default list) so the pickers and the accent do not point at nothing.
enum ListSelection {
    /// `saved` if it is "" or still among `existing`; "" otherwise. An empty `existing` means the
    /// lists are not loaded (no access yet), so the saved id is kept.
    static func repaired(saved: String, existing: [String]) -> String {
        guard !saved.isEmpty, !existing.isEmpty else { return saved }
        return existing.contains(saved) ? saved : ""
    }
}
