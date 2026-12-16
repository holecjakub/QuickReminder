import Foundation
import ObjectiveC
import os

/// Reminders' **Urgent** state: the reminder rings like an alarm (on the iPhone too, through
/// iCloud) instead of showing a plain notification.
///
/// No public API sets it. EventKit has no urgent property (macOS 27.2 SDK), and AppleScript
/// has none either. Shortcuts' Add / Update Reminder actions have an `isUrgent` parameter, but an
/// app can only reach them through a shortcut the user installs first. So this goes through the
/// private ReminderKit framework, the way Reminders itself does:
/// `REMReminder.urgentAlarmContext.isUrgentStateEnabledForCurrentUser` on a `REMSaveRequest`.
/// Checked 9 Dec 2026 on macOS 27.2.1: the iPhone rang as an alarm.
///
/// A macOS update can remove or rename any of this. Every class and selector is checked before
/// use, so a missing one reports `.unavailable` instead of crashing, and the reminder itself is
/// already saved through EventKit by then (`RemindersService.save`).
enum UrgentAlarm {
    enum Failure: Error, Equatable {
        /// ReminderKit or one of the classes / selectors used is missing (a macOS update).
        case unavailable(String)
        /// ReminderKit does not see the reminder (yet): the EventKit save may still be syncing.
        case notFound(String)
        /// ReminderKit refused the change.
        case saveFailed(String)
        /// The reminder's list is in an account without Urgent: ReminderKit has no urgent context
        /// for it (nothing is broken, and no retry helps).
        case unsupportedList
        /// No answer within `timeLimit`. ReminderKit may still turn Urgent on afterwards.
        case timedOut
    }

    /// How long the panel waits for ReminderKit (normally well under a second).
    static let timeLimit: Duration = .milliseconds(2500)

    /// `enable` off the main actor, given up on after `limit` (`.timedOut`): the XPC call cannot be
    /// cancelled, so it finishes on its own, and its late result only goes to `late` (for the log).
    /// It runs on a dispatch queue: a hung call must not hold a thread of the concurrency pool.
    static func enableInTime(
        limit: Duration = timeLimit,
        enable: @escaping @Sendable () -> Failure?,
        late: @escaping @Sendable (Failure?) -> Void = { _ in }
    ) async -> Failure? {
        await withCheckedContinuation { continuation in
            let answered = OSAllocatedUnfairLock(initialState: false)
            /// True for the first caller only: the continuation resumes once.
            let claim: @Sendable () -> Bool = {
                answered.withLock { done in
                    defer { done = true }
                    return !done
                }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let failure = enable()
                if claim() { continuation.resume(returning: failure) } else { late(failure) }
            }
            Task.detached {
                try? await Task.sleep(for: limit)
                if claim() { continuation.resume(returning: .timedOut) }
            }
        }
    }

    /// Turns Urgent on for the reminder with `reminderID` (`EKReminder.calendarItemIdentifier`),
    /// trying `attempts` times while ReminderKit has not seen the fresh EventKit save yet
    /// (`.notFound`); `pause` runs between tries. Any other failure ends it at once.
    /// Returns nil on success, else the last failure.
    ///
    /// Blocking (`set` is a synchronous XPC round trip): call it off the main actor.
    nonisolated static func enable(
        reminderID: String,
        attempts: Int = 5,
        set: (String) -> Failure? = ReminderKitBridge.enableUrgent,
        pause: () -> Void = { Thread.sleep(forTimeInterval: 0.15) }
    ) -> Failure? {
        var failure: Failure?
        for attempt in 0..<max(attempts, 1) {
            if attempt > 0 { pause() }
            failure = set(reminderID)
            guard case .notFound = failure else { return failure }
        }
        return failure
    }
}

/// The ReminderKit calls behind `UrgentAlarm`, through the Objective-C runtime (the framework is
/// private, so nothing links against it).
enum ReminderKitBridge {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/ReminderKit.framework/ReminderKit"

    private typealias FetchIMP = @convention(c) (AnyObject, Selector, AnyObject, AutoreleasingUnsafeMutablePointer<NSError?>?) -> AnyObject?
    private typealias SaveIMP = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool

    nonisolated static func enableUrgent(reminderID: String) -> UrgentAlarm.Failure? {
        autoreleasepool { enableUrgentUnpooled(reminderID: reminderID) }
    }

    private nonisolated static func enableUrgentUnpooled(reminderID: String) -> UrgentAlarm.Failure? {
        // Not a UUID can never be found: a broken id mapping, final (not retried as `.notFound`).
        guard let uuid = UUID(uuidString: reminderID) else { return .unavailable("reminder id is not a UUID") }
        guard dlopen(frameworkPath, RTLD_NOW) != nil else { return .unavailable("ReminderKit") }

        let objectIDWithUUID = NSSelectorFromString("objectIDWithUUID:")
        let fetch = NSSelectorFromString("fetchReminderWithObjectID:error:")
        let initWithStore = NSSelectorFromString("initWithStore:")
        let updateReminder = NSSelectorFromString("updateReminder:")
        let saveSync = NSSelectorFromString("saveSynchronouslyWithError:")

        guard let reminderClass = NSClassFromString("REMReminder") as? NSObject.Type,
              reminderClass.responds(to: objectIDWithUUID) else { return .unavailable("REMReminder.objectIDWithUUID:") }
        guard let storeClass = NSClassFromString("REMStore") as? NSObject.Type,
              storeClass.instancesRespond(to: fetch) else { return .unavailable("REMStore.fetchReminderWithObjectID:error:") }
        guard let requestClass = NSClassFromString("REMSaveRequest") as? NSObject.Type,
              requestClass.instancesRespond(to: initWithStore),
              requestClass.instancesRespond(to: updateReminder),
              requestClass.instancesRespond(to: saveSync) else { return .unavailable("REMSaveRequest") }

        guard let objectID = reminderClass.perform(objectIDWithUUID, with: uuid as NSUUID)?.takeUnretainedValue() else {
            return .unavailable("objectIDWithUUID: returned nil")
        }
        let store = storeClass.init()

        var error: NSError?
        let fetchIMP = unsafeBitCast(store.method(for: fetch), to: FetchIMP.self)
        guard let reminder = fetchIMP(store, fetch, objectID, &error) else {
            return .notFound(error.map { "\($0.domain) \($0.code)" } ?? reminderID)
        }

        // alloc's +1 is consumed by -initWithStore:, whose own +1 the request takes over.
        guard let allocated = requestClass.perform(NSSelectorFromString("alloc")),
              let initialized = (allocated.takeUnretainedValue() as AnyObject).perform(initWithStore, with: store) else {
            return .unavailable("REMSaveRequest init")
        }
        guard let request = initialized.takeRetainedValue() as? NSObject else { return .unavailable("REMSaveRequest init") }

        // KVC on a missing key raises an Objective-C exception Swift cannot catch: check the getter
        // and the setter before touching either.
        let contextKey = "urgentAlarmContext"
        guard let change = request.perform(updateReminder, with: reminder)?.takeUnretainedValue() as? NSObject,
              change.responds(to: NSSelectorFromString(contextKey)) else { return .unavailable(contextKey) }
        // The getter exists but answers nil when the account has no Urgent (`supportsUrgentAlarm`).
        guard let value = change.value(forKey: contextKey) else { return .unsupportedList }
        guard let context = value as? NSObject,
              context.responds(to: NSSelectorFromString("setIsUrgentStateEnabledForCurrentUser:")) else {
            return .unavailable(contextKey)
        }
        context.setValue(true, forKey: "isUrgentStateEnabledForCurrentUser")

        let saveIMP = unsafeBitCast(request.method(for: saveSync), to: SaveIMP.self)
        // The store stays alive until the save is done, whether or not the request retains it.
        let saved = withExtendedLifetime(store) { saveIMP(request, saveSync, &error) }
        guard saved else {
            return .saveFailed(error.map { "\($0.domain) \($0.code): \($0.localizedDescription)" } ?? "unknown")
        }
        return nil
    }
}
