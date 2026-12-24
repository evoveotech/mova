#if os(iOS)
import SwiftUI
import StrandDesign

/// #155 — the opt-in surface for the Apple-Health-free export. Sideloaded installs (free 7-day
/// signing) can't carry the HealthKit entitlement, so HealthKitBridge never runs for them; this
/// toggle instead has MOVA rewrite Documents/mova_sync.txt on every background transition, and the
/// user's Siri Shortcut reads the file and logs the rows into Apple Health. Default OFF.
struct ShortcutExportSettingsView: View {
    @AppStorage(ShortcutHealthExport.enabledKey) private var enabled = false
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue

    @ViewBuilder var body: some View {
        if NeoDesign.enabled { neoBody } else { classicBody }
    }

    private var neoBody: some View {
        DataPage(title: "Shortcuts export") {
            hero
            NeoSectionTitle("How it travels")
            ShortcutExportJourney()
            NeoSectionTitle("What is in the file", note: settingsText("Every 15 minutes"))
            file
            VStack(alignment: .leading, spacing: MovaMetrics.space1) {
                Text("Set up the Shortcut").font(NeoStyle.cardTitle).accessibilityAddTraits(.isHeader)
                Text("The setup guide and the pre-built Shortcut live in the project wiki on GitHub.")
                    .font(NeoStyle.bodyStrong)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .dataSolid(.rest)
            SettingsNote(settingsText("Read straight from your strap. Off by default. No HealthKit entitlement needed."))
        }
    }

    private var hero: some View {
        let character = NeoCharacter.resolve(characterRaw)
        return VStack(spacing: 0) {
            CharacterScene(character: character, pose: .named(.steady, for: character), mood: .steady,
                           height: 176, characterWidth: 190)
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export for Shortcuts").font(NeoStyle.sectionTitle)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Strap data into Apple Health without HealthKit. For sideloaded installs.")
                        .font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch).tint(NeoHue.charge.strong)
            .padding(.horizontal, NeoStyle.blockPadding)
            .padding(.vertical, MovaMetrics.space4)
        }
        .background(StrandPalette.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
    }

    /// Made-up figures in the file's real layout, drawn from the same writer the export uses.
    private static let example: [ShortcutHealthExport.Window] = {
        let morning = Calendar.current.date(bySettingHour: 8, minute: 15, second: 0, of: Date()) ?? Date()
        let start = Int(morning.timeIntervalSince1970)
        return [.init(start: start, hr: 62, hrvMs: 58.4, steps: 112),
                .init(start: start + 900, hr: 71, hrvMs: 51, steps: 640),
                .init(start: start + 1800, hr: 96, hrvMs: 33.2, steps: 1480)]
    }()

    private var file: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space4) {
            Text("An example, not your data").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            DataTable(heads: [settingsText("Heart"), settingsText("HRV"), settingsText("Steps")],
                      lines: Self.example.map { window in
                .init(name: AppClock.hourMinute(unix: window.start),
                      cells: ["\(window.hr ?? 0)", String(format: "%.1f", window.hrvMs ?? 0), "\(window.steps ?? 0)"])
            })
            VStack(alignment: .leading, spacing: 2) {
                Text("One line looks like this").font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: ShortcutHealthExport.line(Self.example[0], timeZone: .current))
                    .font(.system(.footnote, design: .monospaced, weight: .semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 14).padding(.vertical, MovaMetrics.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NeoStyle.track, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            DataHead(symbol: "folder", hue: .warm, title: ShortcutHealthExport.fileName,
                     note: settingsText("In Files: On My iPhone, MOVA"))
        }
        .neoBlock()
    }

    private var classicBody: some View {
        ScreenScaffold(title: "Shortcuts Export",
                       subtitle: "Strap data into Apple Health without HealthKit, for sideloaded installs.") {
            exportCard
        }
    }

    private var exportCard: some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.up.on.square.fill")
                        .foregroundStyle(StrandPalette.accent)
                        .accessibilityHidden(true)
                    Text("Shortcuts file export")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                Toggle(isOn: $enabled) {
                    Text("Export for Shortcuts (Apple Health)")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                }
                .toggleStyle(.switch)
                .tint(StrandPalette.accent)
                Text("When this is on, MOVA rewrites a plain-text file (On My iPhone › MOVA › mova_sync.txt) each time you leave the app: one line per 15 minutes of heart rate, HRV and steps, read straight from your strap. Pair it with the Siri Shortcut that reads the file and logs everything into Apple Health (no HealthKit entitlement needed), so it works on sideloaded installs. The setup guide and the pre-built Shortcut live in the project wiki on GitHub.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif

/// Strap, file, Shortcut, Apple Health: each step a stair further in.
private struct ShortcutExportJourney: View {
    @Environment(\.dynamicTypeSize) private var textSize

    private struct Step: Identifiable {
        let id: Int
        let symbol: String, hue: NeoHue, title: LocalizedStringKey, note: LocalizedStringKey
    }

    private let steps = [
        Step(id: 0, symbol: "applewatch", hue: .charge, title: "Your strap", note: "Heart rate, HRV and steps"),
        Step(id: 1, symbol: "doc.text", hue: .warm, title: "A plain text file", note: "Rewritten each time you leave the app"),
        Step(id: 2, symbol: "wand.and.stars", hue: .rest, title: "Your Siri Shortcut", note: "Reads the file"),
        Step(id: 3, symbol: "heart", hue: .heart, title: "Apple Health", note: "Everything is logged")]

    var body: some View {
        let stair: CGFloat = textSize.isAccessibilitySize ? 0 : 34
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                HStack(spacing: MovaMetrics.space3) {
                    NeoSpot(step.symbol, hue: step.hue, size: 44)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.title).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        Text(step.note).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .neoBlock(step.hue, radius: NeoStyle.readingRadius, padding: 14)
                .accessibilityElement(children: .combine)
                .padding(.leading, CGFloat(step.id) * stair)
                .padding(.trailing, CGFloat(3 - step.id) * stair)
                if step.id < 3 {
                    Rectangle().fill(step.hue.mid).frame(width: 14, height: 18)
                        .padding(.leading, CGFloat(step.id) * stair + 118)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
