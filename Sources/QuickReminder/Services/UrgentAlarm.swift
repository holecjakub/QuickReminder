import Foundation
import ObjectiveC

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
        guard let uuid = UUID(uuidString: reminderID) else { return .notFound("not a UUID: \(reminderID)") }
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
        let request = initialized.takeRetainedValue()

        guard let change = request.perform(updateReminder, with: reminder)?.takeUnretainedValue() as? NSObject,
              let context = change.value(forKey: "urgentAlarmContext") as? NSObject,
              context.responds(to: NSSelectorFromString("setIsUrgentStateEnabledForCurrentUser:")) else {
            return .unavailable("urgentAlarmContext")
        }
        context.setValue(true, forKey: "isUrgentStateEnabledForCurrentUser")

        let saveIMP = unsafeBitCast((request as! NSObject).method(for: saveSync), to: SaveIMP.self)
        guard saveIMP(request, saveSync, &error) else {
            return .saveFailed(error.map { "\($0.domain) \($0.code): \($0.localizedDescription)" } ?? "unknown")
        }
        return nil
    }
}
