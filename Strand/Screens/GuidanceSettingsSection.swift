import SwiftUI
import UserNotifications
import StrandDesign
import StrandAnalytics
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Kotlin twin of `ui/GuidanceSettingsSection.kt` (spec 030). The "Phone guidance" card
/// (Daily guidance opt-in toggle + status line + settings action + public-preview
/// footnote) and the "Quiet hours" card (Fixed / Follow sleep schedule pick, live
/// `EffectiveQuietHours` preview, fixed-hours editor). Mounted atop
/// `NotificationSettingsView` (macOS — twin of `NotificationsSettingsScreen`) and the
/// Neo Automations "Alerts" tab (iOS). The GoalProgress toggle stays Android-only
/// (OOS-01).
struct GuidanceSettingsSection: View {
    @EnvironmentObject private var behavior: BehaviorStore

    private var settings: GuidanceNotificationSettings { DailyGuidanceAlerts.settings }

    @State private var optedIn = false
    @State private var mode: QuietHoursMode = .followSleepSchedule
    @State private var fixed: FixedQuietHours?
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var requestedPermission = false
    @State private var editing = false
    @State private var startMinutes = 22 * 60 + 30
    @State private var endMinutes = 6 * 60 + 45
    /// Re-derives the quiet-hours preview once a minute (Kotlin re-reads on its
    /// boundary-delay loop and ON_RESUME; a 60s tick + the appear/active refresh covers it).
    @State private var clock = Date()
    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        card {
            Text("Phone guidance")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
            toggleRow
            footnote
        }
        card {
            Text("Quiet hours for phone guidance")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
            Picker("", selection: $mode) {
                Text("Fixed hours").tag(QuietHoursMode.fixed)
                Text("Follow sleep schedule").tag(QuietHoursMode.followSleepSchedule)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("Quiet hours for phone guidance")
            .onChangeCompat(of: mode) { value in
                settings.mode = value
                DailyGuidanceAlerts.recheck()
            }
            preview
            if editing {
                editor
            } else {
                Button(fixed == nil ? String(localized: "Set Fixed hours")
                                    : String(localized: "Edit saved Fixed hours")) {
                    startMinutes = fixed?.start ?? 22 * 60 + 30
                    endMinutes = fixed?.end ?? 6 * 60 + 45
                    editing = true
                }
                .buttonStyle(MovaButtonStyle(.secondary))
            }
        }
        .task {
            reload()
            await refreshStatus()
        }
        .onReceive(ticker) { clock = $0 }
        .onChangeCompat(of: clock) { _ in /* re-render for the preview */ }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshStatus() }
        }
        #else
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshStatus() }
        }
        #endif
    }

    // MARK: - "On this phone" card (Kotlin `GuidanceCategorySettings`, DailyGuidance only)

    private var toggleRow: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily guidance")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("When today’s imported WHOOP data supports a recommendation.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { optedIn }, set: { setOptedIn($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(StrandPalette.accent)
                    .accessibilityLabel("Daily guidance")
            }
            .frame(minHeight: 42)

            if optedIn {
                if status == .notDetermined || status == .denied {
                    Text(status == .notDetermined
                         ? String(localized: "Notification permission is off.")
                         : String(localized: "MOVA notifications are off in Settings."))
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Button(status == .notDetermined
                           ? String(localized: "Allow notifications")
                           : String(localized: "Settings for Daily guidance")) {
                        if status == .notDetermined { requestPermission() } else { openSystemSettings() }
                    }
                    .buttonStyle(MovaButtonStyle(.secondary))
                }
            }
        }
    }

    private var footnote: some View {
        Text("Lock-screen preview: \(String(localized: "MOVA update")).")
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textSecondary)
    }

    // MARK: - Quiet-hours preview (Kotlin `EffectiveQuietHoursPreview`)

    private var effective: EffectiveQuietHours {
        settings.quietHours(sleep: DailyGuidanceAlerts.plannedSleepSchedule())
            .resolve(now: Int(clock.timeIntervalSince1970), in: TimeZone.current.identifier)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let interval = effective.interval {
                if effective.source == .planned {
                    Text("Planned bedtime \(datedTime(at: interval.start)) → wake time \(datedTime(at: interval.end))")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                } else {
                    Text("\(datedTime(at: interval.start)) → \(datedTime(at: interval.end))")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
            }
            if let status = statusText {
                Text(status)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }

    private var statusText: String? {
        switch effective.source {
        case .fixedFallback:
            return String(localized: "Using saved Fixed hours because a sleep schedule is unavailable.")
        case .plannedWithFixedFallback:
            return String(localized: "The sleep schedule and saved Fixed hours overlap in this window.")
        case .paused:
            return mode == .fixed
                ? String(localized: "Alerts are paused until you save Fixed hours.")
                : String(localized: "Alerts are paused. Set Fixed hours or configure a wake schedule in Alarms.")
        case .fixed, .planned:
            return nil
        }
    }

    /// Kotlin `datedTime` — the locale's short date + time in the device zone.
    private func datedTime(at seconds: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(seconds))
            .formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Fixed-hours editor (Kotlin `FixedHoursEditor` + `FixedHourPicker`)

    private var editor: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            minutePicker(String(localized: "Start"), minutes: $startMinutes)
            minutePicker(String(localized: "End"), minutes: $endMinutes)
            if startMinutes == endMinutes {
                Text("Choose different start and end times.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            Button(String(localized: "Save Fixed hours")) {
                guard startMinutes != endMinutes else { return }
                let value = FixedQuietHours(start: startMinutes, end: endMinutes)
                settings.fixedHours = value
                fixed = value
                editing = false
                DailyGuidanceAlerts.recheck()
            }
            .buttonStyle(MovaButtonStyle(.secondary))
            .disabled(startMinutes == endMinutes)
            if fixed != nil {
                Button(String(localized: "Remove saved Fixed hours")) {
                    settings.fixedHours = nil
                    fixed = nil
                    editing = false
                    DailyGuidanceAlerts.recheck()
                }
                .buttonStyle(MovaButtonStyle(.tertiary))
            }
            Button(String(localized: "Cancel")) { editing = false }
                .buttonStyle(MovaButtonStyle(.tertiary))
        }
    }

    private func minutePicker(_ label: String, minutes: Binding<Int>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(StrandFont.body)
                .foregroundStyle(StrandPalette.textPrimary)
            DatePicker("", selection: Binding(
                get: { Self.date(fromMinutes: minutes.wrappedValue) },
                set: { minutes.wrappedValue = Self.minutes(from: $0) }),
                displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
                .accessibilityLabel(label)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 42)
    }

    private static func date(fromMinutes m: Int) -> Date {
        Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
    }

    private static func minutes(from d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    // MARK: - Store actions (Kotlin `onToggle` / `requestPermission`)

    private func reload() {
        optedIn = settings.optedInAt(.dailyGuidance) != nil
        mode = settings.mode
        fixed = settings.fixedHours
        requestedPermission = settings.requestedPermission
    }

    private func setOptedIn(_ on: Bool) {
        // Kotlin captures the opt-in baseline from `RecommendationSnapshot.read()` —
        // nights already on record when the user enables never retro-notify.
        let baseline: Set<String> = on
            ? GuidanceNotificationSettings.baselineTokens(
                nights: RecommendationSnapshot.read().map { ($0.sourceId, $0.startedAt) })
            : []
        settings.setOptedIn(.dailyGuidance, enabled: on,
                            nowMs: Int64(Date().timeIntervalSince1970 * 1000),
                            dailyBaseline: baseline)
        if on { DailyGuidanceAlerts.recheck() } else { DailyGuidanceAlerts.cancel() }
        optedIn = on
        if on && status == .notDetermined { requestPermission() }
    }

    private func requestPermission() {
        settings.requestedPermission = true
        requestedPermission = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in
                await refreshStatus()
                DailyGuidanceAlerts.recheck()
            }
        }
    }

    @MainActor
    private func refreshStatus() async {
        _ = await DailyGuidanceAlerts.refreshAuthorization()
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openSystemSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    // MARK: - Card chrome (platform idiom)

    @ViewBuilder
    private func card<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: MovaMetrics.space3) { content() }
            .neoBlock()
        #else
        StrandCard(padding: 20, tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) { content() }
        }
        #endif
    }
}
