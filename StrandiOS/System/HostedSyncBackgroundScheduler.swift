#if os(iOS)
import BackgroundTasks
import Foundation

/// The backgrounded wake for hosted account sync.
///
/// Its own BGAppRefresh task for the same reason `StaleBatteryBackgroundScheduler` got one: the
/// cadence must not depend on anything strap- or UI-visible. `BGAppRefreshTaskRequest` is an
/// EARLIEST-begin request — iOS picks the real wake time from usage patterns, so this is
/// best-effort, never a promised 30 minutes. When a strap holds the process up via
/// bluetooth-central the in-app timer (`HostedSyncScheduler`) already covers the cadence and a
/// delivered wake lands as a cheap due-check no-op.
@MainActor
enum HostedSyncBackgroundScheduler {
    static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "com.evoveo.mova") + ".hostedsync"

    /// The charging-tier wake: a `BGProcessingTaskRequest` is the deferrable,
    /// long-running kind iOS only delivers on external power + idle — the
    /// overnight drain window (the same lever iCloud Photos uses for "back up
    /// while charging"). `HostedSyncStore.hasExternalPower` tiers the pass, so
    /// a delivered refresh wake on battery stays light and this task is the
    /// guaranteed deep one.
    static let deepTaskIdentifier = (Bundle.main.bundleIdentifier ?? "com.evoveo.mova") + ".hostedsyncdeep"

    /// Half an hour — the same ask as the in-app timer and the Android WorkManager period.
    static let interval: TimeInterval = 30 * 60

    /// Register at launch, before the first scene connects. Both the refresh
    /// task and the processing (charging-tier) task run the same operation —
    /// the pass tiers itself by power state at run time.
    static func register(perform operation: @escaping @MainActor () async -> Void) {
        registerTask(identifier: taskIdentifier, operation: operation)
        registerTask(identifier: deepTaskIdentifier, operation: operation)
    }

    private static func registerTask(identifier: String, operation: @escaping @MainActor () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let completion = TaskCompletionGuard(task: task)
            let worker = Task { @MainActor in
                // Arm the successor FIRST. A refresh request is single-shot, so doing the work
                // before re-arming means one expiry leaves the cadence permanently unscheduled.
                updateSchedule(isConfigured: SyncAuthManager().isConfigured)
                await operation()
                guard !Task.isCancelled else { return }
                completion.finish(success: true)
            }
            task.expirationHandler = {
                worker.cancel()
                completion.finish(success: false)
            }
        }
    }

    /// Arm the request when signed in, drop it when signed out — the dormant state should not
    /// keep asking iOS for wakes it would spend on an immediate no-op.
    static func updateSchedule(isConfigured: Bool) {
        if isConfigured {
            schedule()
            scheduleDeep()
        } else {
            cancel()
        }
    }

    /// Keep exactly one pending request: launch, background transitions and the task's own
    /// re-arm all land here, and each call repairs a request the system discarded.
    static func schedule(now: Date = Date()) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = now.addingTimeInterval(interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// The power-gated sibling of `schedule`: submitted on the same cadence
    /// but only DELIVERED when iOS decides the device is on external power and
    /// idle — that's when the deep pass is allowed to drain the backlog.
    static func scheduleDeep(now: Date = Date()) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: deepTaskIdentifier)
        let request = BGProcessingTaskRequest(identifier: deepTaskIdentifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = now.addingTimeInterval(interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: deepTaskIdentifier)
    }

    /// Its own copy, as every other scheduler here keeps: UIKit treats a double setTaskCompleted
    /// as a programmer error and a never-completed task as grounds for killing the app, so the
    /// normal path and the expiration handler must race to finish with exactly one winner.
    private final class TaskCompletionGuard: @unchecked Sendable {
        private let task: BGTask
        private let lock = NSLock()
        private var finished = false

        init(task: BGTask) { self.task = task }

        func finish(success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            task.setTaskCompleted(success: success)
            task.expirationHandler = nil
        }
    }
}
#endif
