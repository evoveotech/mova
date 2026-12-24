import SwiftUI
import UserNotifications
import StrandDesign

// MARK: - Alarms, iPhone
//
// Two different things live here: the strap's own wake alarm (blue, morning) and the wind-down reminder
// (violet, evening), which never wakes anyone. `SmartAlarmView` keeps the state, the arming and the one
// resolver for the next alarm. This page only draws them.

struct AlarmWeekday: Identifiable {
    /// Calendar weekday number, 1 = Sunday.
    let id: Int
    let name: String
    let short: String
    let initial: String
}

/// What the strap does when the alarm is switched on.
enum AlarmStrap {
    case whoop4
    /// The strap-buzz toggle is off: the time is saved and nothing is armed.
    case notArmed
    case experimental
}

/// The page's one clock. Every readout of the next alarm resolves from this `now`, so the countdown, the
/// date beside it and the lines further down roll over together. Only small leaf views observe it.
@MainActor
final class AlarmClock: ObservableObject {
    @Published private(set) var now = Date()

    func refresh() { now = Date() }

    /// Ticks as each wall-clock minute turns, for as long as the page is on screen.
    func run() async {
        while !Task.isCancelled {
            refresh()
            let intoMinute = now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
            try? await Task.sleep(for: .seconds(60.05 - intoMinute))
        }
    }
}

struct AlarmsPage: View {
    // Strap alarm
    @Binding var alarmOn: Bool
    let alarmMinutes: Int
    let alarmTime: Binding<Date>
    let alarmDays: Set<Int>
    let toggleDay: (Int) -> Void
    let weekdays: [AlarmWeekday]
    let strap: AlarmStrap
    /// The strap keeps reporting back a different time than it was sent.
    let refusing: Bool
    /// The next moment the strap alarm will really fire, or nil when nothing will.
    let nextAlarm: (Date) -> Date?
    let checkStrap: () -> Void

    // Evening reminder
    @Binding var windDownOn: Bool
    let wakeMinutes: Int
    let wakeTime: Binding<Date>
    @Binding var perDayOn: Bool
    let overrides: [Int: Int]
    let dayTime: (Int) -> Binding<Date>
    let setDay: (Int, Int?) -> Void

    @Binding var notificationsDenied: Bool
    let openNotificationSettings: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = AlarmClock()
    @State private var editing: AlarmEdit?
    @State private var notificationsOff = false

    var body: some View {
        ScreenScaffold(title: "Alarms") {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                hero
                if alarmOn && refusing { refusedWarning }
                NeoSectionTitle("Morning")
                alarmCard
                if alarmOn && strap == .whoop4 { AlarmStrapCheck(check: checkStrap) }
                buzzWarning
                NeoSectionTitle("Evening")
                evening
                if windDownOn && perDayOn { perDayCard }
                if notificationsOff && (alarmOn || windDownOn || notificationsDenied) { notificationsRow }
            }
        }
        .task {
            await readNotificationPermission()
            await clock.run()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            clock.refresh()
            Task { await readNotificationPermission() }
        }
        .onChange(of: notificationsDenied) { _, denied in if denied { notificationsOff = true } }
        .sheet(item: $editing) { edit in sheet(for: edit) }
        .alert("Notifications are off", isPresented: $notificationsDenied) {
            Button("Open Settings", action: openNotificationSettings)
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Turn on notifications for MOVA in Settings to get your wind-down reminder.")
        }
    }

    private func readNotificationPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notificationsOff = status == .denied
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 0) {
            AlarmHeroScene()
            VStack(alignment: .leading, spacing: 14) {
                AlarmCountdown(clock: clock, next: nextAlarm, idle: idleLine)
                AlarmNight(windDown: windDownOn ? WindDownNudge.nudgeMinuteOfDay() : nil, wake: wakeMinutes)
                Text(windDownOn
                     ? "A calm nudge \(WindDownNudge.sleepNeedMinutes / 60)h \(WindDownNudge.leadMinutes)m before your usual wake time."
                     : "Turn on the wind-down reminder below to land at your usual wake time rested.")
                    .font(NeoStyle.caption)
                    .foregroundStyle(NeoStyle.onNightSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NeoStyle.blockPadding)
            .padding(.top, 6)
            .padding(.bottom, NeoStyle.blockPadding)
        }
        .background(NeoStyle.scene(.asleep).hill)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }

    /// Said in place of the countdown when no strap alarm is coming.
    private var idleLine: LocalizedStringKey {
        if !alarmOn { return "No strap alarm set" }
        if refusing { return "Your strap isn't accepting the alarm" }
        return "Your strap alarm is not armed"
    }

    // MARK: Morning

    private var alarmCard: some View {
        let time = AutomationClock.parts(alarmMinutes)
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            Toggle(isOn: $alarmOn) { AutomationText(title: "Wake me with a strap buzz") }
                .toggleStyle(AutomationSwitchStyle())
            if alarmOn {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom) {
                        NeoNumber(time.time, unit: time.half, font: NeoStyle.heroNumber).fixedSize()
                        Spacer(minLength: MovaMetrics.space2)
                        changeTime
                    }
                    VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                        NeoNumber(time.time, unit: time.half, font: NeoStyle.heroNumber)
                        changeTime
                    }
                }
                .accessibilityElement(children: .contain)
                if !overrides.isEmpty {
                    AlarmNextLine(clock: clock, next: nextAlarm,
                                  text: { "Some days have a time of their own, set under the evening reminder below. Next buzz \($0)." },
                                  otherwise: "Some days have a time of their own, set under the evening reminder below.")
                }
                AlarmDayPicker(days: weekdays, selected: alarmDays, toggle: toggleDay)
                armedNote
            } else {
                Text("Arms the strap to buzz at your wake time, even if MOVA is closed. Sends the exact alarm command the official app sends, confirmed buzzing on a real WHOOP 4.0 (community wire capture and on-device test).")
                    .modifier(AlarmNoteStyle())
                Text("Keep a backup alarm for anything you truly can't miss.")
                    .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            }
        }
        .neoBlock(alarmOn ? .charge : .plain, radius: NeoStyle.heroRadius)
    }

    private var changeTime: some View {
        Button("Change time") { editing = .alarm }
            .buttonStyle(NeoButtonStyle(filled: false))
            .accessibilityLabel("Change strap alarm time")
    }

    /// What is true of the strap right now. Each version ends on keeping a backup.
    @ViewBuilder private var armedNote: some View {
        switch strap {
        case .notArmed:
            AlarmStateNote(symbol: "exclamationmark.triangle.fill", title: "Strap alarm not armed",
                           message: "Your wake time is saved, but the strap is not armed, so it won't buzz. Keep a backup alarm.")
        case .experimental:
            AlarmStateNote(symbol: "flask.fill", title: "WHOOP 5/MG, armed",
                           message: "Armed on the strap with an experimental 5/MG command. Strap-driven wakes have been reported on 5.0 and MG, but are not guaranteed. Keep a backup alarm for anything you cannot miss.")
        case .whoop4:
            if !refusing {
                Text("Armed on the strap itself, so it can buzz at your wake time even if your phone is asleep or MOVA is closed. Sends the exact alarm command the official app sends, confirmed buzzing on a real WHOOP 4.0 (community wire capture and on-device test).")
                    .modifier(AlarmNoteStyle())
            }
            Text("Keep a backup alarm for anything you truly can't miss.")
                .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var refusedWarning: some View {
        AutomationWarning(symbol: "exclamationmark.triangle.fill", title: "Your strap isn't accepting the alarm",
                          message: "The strap keeps reporting a different time than MOVA sends, so its firmware alarm won't fire at your wake time. This is usually a strap whose clock or alarm has reset. Reset the strap in the official WHOOP app (or fully charge it and reconnect), and keep your phone's Clock alarm as your wake until it takes.")
    }

    private var buzzWarning: some View {
        AutomationWarning(symbol: "alarm", title: "The strap alarm is a silent buzz, not a sound",
                          message: "The wake alarm above buzzes your wrist from the strap's own firmware. It can't sound a loud alarm. We also schedule a backup notification at your wake time, but MOVA can't sound a guaranteed wake on this device (that needs a critical-alert permission this build doesn't have), so Focus or silent mode can still mute it. Keep your phone's built-in Clock alarm as your real backup. Phone-based smart wake (light-sleep detection) is available on the Android app.")
    }

    // MARK: Evening

    private var evening: some View {
        AutomationGroup {
            AutomationSwitchRow(title: "Remind me to wind down",
                                note: "A calm evening reminder, timed from your wake time and usual sleep need. It's a suggestion, not an alarm.",
                                hue: .rest, isOn: $windDownOn)
            if windDownOn {
                AutomationRow(hue: .rest) {
                    VStack(alignment: .leading, spacing: 2) {
                        AutomationText(title: "Your usual wake time",
                                       note: "This time does not wake you. It only decides when the evening reminder fires, around \(AutomationClock.text(WindDownNudge.nudgeMinuteOfDay())).")
                        AlarmNextLine(clock: clock, next: nextAlarm,
                                      text: { "Your strap alarm is what wakes you, next on \($0)." })
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { editing = .usualWake } label: {
                        HStack(spacing: 6) {
                            Text(AutomationClock.text(wakeMinutes))
                            Image(systemName: "chevron.down").font(NeoStyle.noteStrong)
                        }
                    }
                    .buttonStyle(NeoButtonStyle(filled: false))
                    .fixedSize()
                    .accessibilityLabel("Your usual wake time")
                    .accessibilityValue(AutomationClock.text(wakeMinutes))
                }
                AutomationSwitchRow(title: "Different wake time per day",
                                    note: "Set a wake time for specific days (a lie-in at the weekend, say). These times move your strap alarm AND the evening reminder on those days.",
                                    hue: .rest, isOn: $perDayOn)
            }
        }
    }

    private var perDayCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            AlarmWeekStrip(days: weekdays, overrides: overrides, shared: sharedDayTime) { editing = .day($0) }
            Text("Tap a day to give it a time of its own.").modifier(AlarmNoteStyle())
            let own = weekdays.filter { overrides[$0.id] != nil }
            if !own.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: MovaMetrics.space2)],
                          spacing: MovaMetrics.space2) {
                    ForEach(own) { day in
                        Button { setDay(day.id, nil) } label: {
                            Text("Reset \(day.name)").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NeoButtonStyle(filled: false))
                        .accessibilityLabel("Clear \(day.name) override, use the default wake time")
                    }
                }
            }
            Text(untouchedDays).modifier(AlarmNoteStyle())
        }
        .neoBlock(.rest, padding: 14)
    }

    /// The one time an untouched day has, or nil when the alarm and the reminder fall back to different
    /// times: a single number would then be wrong for one of them.
    private var sharedDayTime: Int? {
        alarmOn && alarmMinutes != wakeMinutes ? nil : wakeMinutes
    }

    private var untouchedDays: LocalizedStringKey {
        guard alarmOn else { return "Days you leave alone use the usual wake time above." }
        return "Days you leave alone keep your strap alarm at \(AutomationClock.text(alarmMinutes)), and time the reminder from \(AutomationClock.text(wakeMinutes))."
    }

    private var notificationsRow: some View {
        AutomationGroup {
            AutomationRow {
                AutomationText(title: "Notifications are off",
                               note: "Turn on notifications for MOVA in Settings to get your wind-down reminder and the backup notification at your alarm time.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Open", action: openNotificationSettings)
                    .buttonStyle(NeoButtonStyle())
                    .accessibilityLabel("Open notification settings")
            }
        }
    }

    // MARK: Editing

    @ViewBuilder private func sheet(for edit: AlarmEdit) -> some View {
        switch edit {
        case .alarm:
            AlarmTimeSheet(title: Text("Strap alarm"),
                           note: "Your strap buzzes at this time on the days you picked, unless a day has a time of its own.",
                           time: alarmTime)
        case .usualWake:
            AlarmTimeSheet(title: Text("Your usual wake time"),
                           note: "This time does not wake you. It only decides when the evening reminder fires.",
                           time: wakeTime)
        case .day(let id):
            let name = weekdays.first { $0.id == id }?.name ?? ""
            if overrides[id] != nil {
                AlarmTimeSheet(title: Text(verbatim: name),
                               note: "This time moves your strap alarm AND the evening reminder on this day.",
                               time: dayTime(id), extra: "Reset this day", extraAction: { setDay(id, nil) })
            } else {
                AlarmTimeSheet(title: Text(verbatim: name),
                               note: "No time of its own yet. Turn the wheel to set one. It moves your strap alarm AND the evening reminder on this day.",
                               time: dayTime(id), extra: "Use \(AutomationClock.text(wakeMinutes))",
                               extraAction: { setDay(id, wakeMinutes) })
            }
        }
    }
}

private enum AlarmEdit: Identifiable {
    case alarm, usualWake, day(Int)
    var id: Int {
        switch self {
        case .alarm: return 0
        case .usualWake: return -1
        case .day(let day): return day
        }
    }
}

private struct AlarmNoteStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Hero pieces

private struct AlarmHeroScene: View {
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        CharacterScene(character: character, pose: .named(.asleep, for: character), mood: .asleep,
                       height: 176, characterWidth: 186)
    }
}

/// How long until the strap buzzes, with its date and time. Both come from the same clock and resolver.
private struct AlarmCountdown: View {
    @ObservedObject var clock: AlarmClock
    let next: (Date) -> Date?
    let idle: LocalizedStringKey

    var body: some View {
        if let next = next(clock.now) {
            let seconds = next.timeIntervalSince(clock.now)
            VStack(alignment: .leading, spacing: 0) {
                if seconds >= 60 {
                    Text("Alarm in").font(NeoStyle.name).foregroundStyle(NeoStyle.onNightSoft)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .lastTextBaseline) {
                        figure(seconds).fixedSize()
                        Spacer(minLength: MovaMetrics.space2)
                        stamp(next, .trailing).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        figure(seconds)
                        stamp(next, .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spoken(seconds, next)))
        } else {
            Text(idle).font(NeoStyle.headline).foregroundStyle(NeoStyle.onNight)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func figure(_ seconds: TimeInterval) -> some View {
        if seconds >= 60 {
            Text(Self.span(seconds, .abbreviated)).font(NeoStyle.heroNumber).monospacedDigit()
                .foregroundStyle(NeoStyle.onNight).lineLimit(1).minimumScaleFactor(0.5)
        } else {
            Text("Alarm in less than a minute").font(NeoStyle.headline).foregroundStyle(NeoStyle.onNight)
        }
    }

    private func stamp(_ date: Date, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(Self.day(date))
            Text(AppClock.hourMinute(date))
        }
        .font(NeoStyle.label).foregroundStyle(NeoStyle.onNightSoft)
    }

    private func spoken(_ seconds: TimeInterval, _ date: Date) -> String {
        let countdown = seconds >= 60 ? String(localized: "Alarm in \(Self.span(seconds, .full))")
                                      : String(localized: "Alarm in less than a minute")
        return "\(countdown), \(Self.day(date)), \(AppClock.hourMinute(date))"
    }

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppClock.activeLocale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    /// Whole minutes, rounded up, so it always agrees with the clock on the phone: at 9:41 pm a 7:00 am
    /// alarm is 9h 19m away for the whole of that minute.
    private static func span(_ seconds: TimeInterval, _ style: DateComponentsFormatter.UnitsStyle) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = AppClock.activeLocale
        formatter.calendar = calendar
        formatter.unitsStyle = style
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: (seconds / 60).rounded(.up) * 60) ?? "–"
    }
}

/// The evening reminder and the usual wake time it is worked out from. The alarm is not on it.
private struct AlarmNight: View {
    let windDown: Int?
    let wake: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(NeoStyle.onNightSoft.opacity(0.22))
                    if let windDown {
                        // An hour of evening before the reminder and an hour of morning after waking.
                        let night = Double((wake - windDown + 1440) % 1440)
                        let edge = geo.size.width * 60 / (night + 120)
                        Capsule().fill(NeoHue.rest.mid)
                            .overlay(alignment: .leading) { dot(NeoHue.rest.solid) }
                            .overlay(alignment: .trailing) { dot(NeoStyle.stageAwake) }
                            .padding(.horizontal, edge)
                    }
                }
            }
            .frame(height: 30)
            HStack(alignment: .top) {
                label("Wind down", windDown.map(AutomationClock.text), .leading)
                Spacer(minLength: MovaMetrics.space2)
                label("Usual wake", AutomationClock.text(wake), .trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 20, height: 20).padding(5)
    }

    private func label(_ title: LocalizedStringKey, _ time: String?, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(title).font(NeoStyle.caption).foregroundStyle(NeoStyle.onNightSoft)
            Text(time ?? "–").font(NeoStyle.name).foregroundStyle(NeoStyle.onNight)
        }
    }
}

// MARK: - Card pieces

/// A sentence naming the next buzz. Shows `otherwise`, or nothing, when no buzz is coming.
private struct AlarmNextLine: View {
    @ObservedObject var clock: AlarmClock
    let next: (Date) -> Date?
    let text: (String) -> LocalizedStringKey
    var otherwise: LocalizedStringKey?

    var body: some View {
        if let line = next(clock.now).map({ text(Self.dayAndTime($0)) }) ?? otherwise {
            Text(line).modifier(AlarmNoteStyle())
        }
    }

    private static func dayAndTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppClock.activeLocale
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        return "\(formatter.string(from: date)) \(AppClock.hourMinute(date))"
    }
}

private struct AlarmStateNote: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(NeoHue.warm.strong).accessibilityHidden(true)
            AutomationText(title: title, note: message)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoHue.plain.pale, in: RoundedRectangle(cornerRadius: NeoStyle.tileRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct AlarmDayPicker: View {
    let days: [AlarmWeekday]
    let selected: Set<Int>
    let toggle: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(spacing: 2) {
                ForEach(days) { day in
                    let on = SmartAlarmView.alarmWeekdayIsSelected(day.id, in: selected)
                    Button { toggle(day.id) } label: {
                        Text(day.initial).font(NeoStyle.name)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .foregroundStyle(on ? Color.white : StrandPalette.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: NeoStyle.minHitTarget)
                            .background(on ? NeoHue.charge.solid : NeoStyle.trackOnHue, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text(SmartAlarmView.alarmWeekdaySummary(selected))
                .font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
        }
    }
}

/// The week as seven pillars. A day with its own time stands taller, in solid violet.
private struct AlarmWeekStrip: View {
    let days: [AlarmWeekday]
    let overrides: [Int: Int]
    /// The time every other day shares, or nil when there is no single one to print.
    let shared: Int?
    let edit: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: 4) { ForEach(days) { day in button(day) { row(day) } } }
        } else {
            HStack(alignment: .bottom, spacing: 4) { ForEach(days) { day in button(day) { pillar(day) } } }
        }
    }

    private func button<Face: View>(_ day: AlarmWeekday, @ViewBuilder face: () -> Face) -> some View {
        let own = overrides[day.id]
        return Button { edit(day.id) } label: {
            face()
                .foregroundStyle(own != nil ? Color.white : StrandPalette.textPrimary)
                .background(own != nil ? NeoHue.rest.solid : NeoStyle.trackOnHue,
                            in: RoundedRectangle(cornerRadius: NeoStyle.tileRadius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.name) wake time")
        .accessibilityValue(own.map(AutomationClock.text) ?? String(localized: "no time of its own"))
    }

    private func pillar(_ day: AlarmWeekday) -> some View {
        let own = overrides[day.id]
        let time = (own ?? shared).map(AutomationClock.parts)
        return VStack(spacing: 0) {
            Text(day.short).font(NeoStyle.label)
            Spacer(minLength: MovaMetrics.space1)
            // Untouched days whose alarm and reminder times differ: named in words under the strip.
            Text(time?.time ?? String(localized: "Usual")).font(NeoStyle.name).monospacedDigit()
            if let half = time?.half { Text(half).font(NeoStyle.note) }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.vertical, MovaMetrics.space3)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .frame(height: own != nil ? 108 : 88)
    }

    private func row(_ day: AlarmWeekday) -> some View {
        HStack {
            Text(day.name)
            Spacer(minLength: MovaMetrics.space2)
            Text((overrides[day.id] ?? shared).map(AutomationClock.text) ?? String(localized: "Usual"))
        }
        .font(NeoStyle.name)
        .padding(MovaMetrics.space3)
    }
}

/// Asks the strap what alarm it has stored. The strap's answer goes to the log, not to this row.
private struct AlarmStrapCheck: View {
    @EnvironmentObject private var live: LiveState
    let check: () -> Void
    @State private var asked = false

    var body: some View {
        AutomationGroup {
            Button {
                check()
                asked = true
            } label: {
                AutomationRow {
                    AutomationText(title: "Check what the strap has stored", note: note)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(NeoStyle.name)
                        .foregroundStyle(StrandPalette.textPrimary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var note: LocalizedStringKey {
        if !live.bonded { return "Your strap is not connected, so it can't answer right now." }
        if asked { return "Asked. The answer from the strap appears in your strap log and debug export, with the raw bytes it replied with." }
        return "The answer from the strap appears in your strap log and debug export, with the raw bytes it replied with."
    }
}

/// One wheel. Every turn is saved at once, so closing the sheet any way keeps the time on it.
private struct AlarmTimeSheet: View {
    let title: Text
    let note: LocalizedStringKey
    let time: Binding<Date>
    var extra: LocalizedStringKey?
    var extraAction: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space4) {
                title.font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(note).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                DatePicker(selection: time, displayedComponents: .hourAndMinute) { title }
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, AppClock.formattingLocale)
                    .frame(maxWidth: .infinity)
                if let extra {
                    Button { extraAction(); dismiss() } label: { Text(extra).frame(maxWidth: .infinity) }
                        .buttonStyle(NeoButtonStyle(filled: false))
                }
                Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                    .buttonStyle(NeoButtonStyle())
            }
            .padding(MovaMetrics.space5)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
        .presentationDetents([.height(500), .large])
        .presentationDragIndicator(.visible)
    }
}
