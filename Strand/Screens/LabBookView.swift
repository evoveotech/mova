import SwiftUI
import Foundation
import UniformTypeIdentifiers
import StrandDesign
import StrandImport
import StrandAnalytics
import WhoopStore

// MARK: - Lab Book (Health Records pillar — v5)
//
// "Your own logbook." MOVA gives you a private place to KEEP the numbers you already
// get from your doctor or pharmacy — bloods, blood pressure, body measurements — and
// SEE them next to your wearable signals, entirely on this device. MOVA never tests
// you, never reads a result for you, and never tells you what a number means medically.
// (Spec: docs/superpowers/specs/2026-06-19-v5-health-records-design.md.)
//
// This screen is SELF-CONTAINED: it takes the repo via the environment (the same one
// every other screen binds to) and reads/writes markers through `repo.storeHandle()` —
// the on-device WhoopStore, where the LabMarkerStore extension lives (v17 `labMarker`
// table). Raw readings are stored under the strap device id (`repo.deviceId`); every
// write also projects a daily series under the `lab-book` source so Compare/Explore/
// Coach see markers unchanged. The "Compare with a signal" surface reuses the same
// Pearson idiom + restrained copy as CompareView's pairCard.
//
// NON-CLINICAL (load-bearing, spec §"Non-clinical / legal framing"): no word here
// asserts a clinical judgement — never "abnormal/high/low/normal" as MOVA's own
// statement; any reference range shown is EXACTLY what the user typed from their own
// report; correlation copy says "association, not a medical finding". The full
// disclaimer shows on the screen and (Wave 3) links to the consolidated About & Legal.

struct LabBookView: View {
    @EnvironmentObject var repo: Repository
    // spec 036 FR-14: no `@EnvironmentObject var live` — the import path only ever CALLS
    // `live.append(log:)` inside an async action; subscribing the page rebuilt it per strap packet.
    // `LabBookLiveRefBinder` (a zero-size leaf) hands the weak box the real instance instead.
    private let importLogRef = LabBookLiveRef()

    /// All readings, grouped + ordered for display. Loaded off the store on appear/refresh.
    @State private var markers: [LabMarkerRow] = []
    @State private var loaded = false

    /// The marker whose detail sheet is open (nil = none).
    @State private var detailKey: String?
    /// Whether the add/edit editor sheet is open.
    @State private var showingEditor = false
    /// Whether the first-use disclaimer sheet is open.
    @State private var showingDisclaimer = false

    // Markers CSV import (LabMarkerCsvImport, Phase 2).
    @State private var showingCsvImporter = false   // macOS .fileImporter presentation
    @State private var csvImporting = false
    @State private var csvSummary: String?
    @State private var csvFailed = false

    var body: some View {
        page
        .background(LabBookLiveRefBinder(ref: importLogRef))
        .task(id: repo.refreshSeq) { await load() }
        .sheet(isPresented: $showingEditor) {
            MarkerEditorView { drafts in
                await save(drafts)
            }
        }
        .sheet(item: detailBinding) { key in
            MarkerDetailView(markerKey: key.id,
                             readings: readings(for: key.id),
                             onDelete: { id in await delete(id) })
        }
        .sheet(isPresented: $showingDisclaimer) {
            LabBookDisclaimerView()
        }
        // macOS picker for the markers CSV; iOS goes through DocumentPicker (see
        // presentCsvImporter) for the iCloud download-on-pick behaviour (#179).
        .fileImporter(isPresented: $showingCsvImporter,
                      allowedContentTypes: [.commaSeparatedText, .plainText],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { importMarkersCsv(url: url) }
            case .failure(let error):
                NSLog("Import: markers CSV picker failed - \(error.localizedDescription)")
            }
        }
    }

    #if os(iOS)
    private var neoPage: some View {
        ScreenScaffold(title: "Lab Book", onRefresh: { await load() }, lazy: true, trailing: {
            NeoIconButton(symbol: "info.circle", label: "What Lab Book is (and isn't)") { showingDisclaimer = true }
        }) {
            LazyVStack(alignment: .leading, spacing: MovaMetrics.space3) {
                neoTop
                if !loaded {
                    ComingSoon(what: "Reading your logbook…", symbol: "books.vertical")
                } else if markers.isEmpty {
                    neoEmpty
                } else {
                    ForEach(orderedCategories.filter { !Self.wordCategories.contains($0) && $0 != .other }, id: \.self) { neoCategory($0) }
                    neoWordTiles
                    if orderedCategories.contains(.other) { neoCategory(.other) }
                }
                neoImport
                neoDisclaimer
            }
        }
    }

    /// Imaging and notes are usually words, so they sit as tiles instead of rows with a graph.
    private static let wordCategories: [LabMarkerCategory] = [.imaging, .appointmentNote]

    private var neoTop: some View {
        let keys = Set(markers.map(\.markerKey)).count
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            if loaded {
                HStack(alignment: .top, spacing: 26) {
                    LabBookCount(count: keys, words: keys == 1 ? String(localized: "marker tracked")
                                                               : String(localized: "markers tracked"))
                    LabBookCount(count: markers.count, words: markers.count == 1 ? String(localized: "reading")
                                                                                 : String(localized: "readings"))
                }
                .padding(.horizontal, MovaMetrics.space1)
            }
            Button("Add a reading") { showingEditor = true }
                .buttonStyle(SettingsButtonStyle())
                .accessibilityLabel("Add a marker reading")
            HStack(alignment: .top, spacing: MovaMetrics.space3) {
                Image(systemName: "lock").font(NeoStyle.button).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityHidden(true)
                HealthWords(String(localized: "All stays on \(Platform.deviceNounPhrase). Nothing is sent anywhere.") + " "
                            + settingsText("It's a notebook, not a lab. MOVA lines up the numbers you enter. It doesn't test, read, or judge them. Not medical advice."))
            }
            .padding(.horizontal, 10)
            .accessibilityElement(children: .combine)
        }
    }

    private var neoEmpty: some View {
        HStack(alignment: .top, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Keep your own numbers here").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                HealthWords(healthText(String(localized: "Type in a blood-pressure reading or a cholesterol value from your last appointment. It stays on \(Platform.deviceNounPhrase), and over time you'll see how it lines up with your sleep, heart rate and recovery.")),
                            font: NeoStyle.body)
            }
            NeoEmptyMark()
        }
        .neoBlock(.oxygen)
    }

    private func neoCategory(_ category: LabMarkerCategory) -> some View {
        let keys = markerKeys(in: category), hue = LabBookLook.hue(category)
        return VStack(alignment: .leading, spacing: MovaMetrics.space1) {
            HealthEnds(alignment: .firstTextBaseline) {
                Text(category.displayName).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            } trailing: {
                Text(keys.count == 1 ? "1 marker" : "\(keys.count) markers").font(NeoStyle.label)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            ForEach(keys, id: \.self) { key in
                let series = readings(for: key), latest = series.last
                Button { detailKey = key } label: {
                    LabBookRow(name: displayName(for: key), when: latest.map { LabBookFormat.day($0.takenAt) } ?? "",
                               values: series.compactMap(\.value),
                               value: latest?.value.map { LabBookFormat.value($0, key: key) },
                               unit: latest?.unit ?? "", words: latest?.valueText, hue: hue)
                }
                .buttonStyle(SettingsPressStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenRow(key, series))
                .accessibilityAddTraits(.isButton)
            }
        }
        .neoBlock(hue)
    }

    private func spokenRow(_ key: String, _ series: [LabMarkerRow]) -> String {
        String(localized: "\(displayName(for: key)), latest \(latestLabel(series.last, key: key)), \(series.count) readings")
    }

    @ViewBuilder private var neoWordTiles: some View {
        let found = orderedCategories.filter { Self.wordCategories.contains($0) }
            .flatMap { category in markerKeys(in: category).map { (category: category, key: $0) } }
        if !found.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: MovaMetrics.space3, alignment: .top)],
                      spacing: MovaMetrics.space3) {
                ForEach(found, id: \.key) { item in
                    let series = readings(for: item.key)
                    Button { detailKey = item.key } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.category.displayName).font(NeoStyle.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                            Text(displayName(for: item.key)).font(NeoStyle.name)
                            Text(healthText(latestLabel(series.last, key: item.key))).font(NeoStyle.body)
                            if let latest = series.last {
                                Text(LabBookFormat.day(latest.takenAt)).font(NeoStyle.caption)
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                        .neoBlock(radius: NeoStyle.cardRadius, padding: 14)
                    }
                    .buttonStyle(LiquidPressStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spokenRow(item.key, series))
                    .accessibilityAddTraits(.isButton)
                }
            }
        }
    }

    private var neoImport: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HealthEnds(alignment: .center) {
                Text("Import readings").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            } trailing: {
                Button { presentCsvImporter() } label: {
                    HStack(spacing: MovaMetrics.space2) {
                        if csvImporting { ProgressView() }
                        Text(csvImporting ? "Importing…" : "Choose CSV")
                    }
                }
                .buttonStyle(SettingsButtonStyle(tone: .grey, wide: false))
                .disabled(csvImporting)
                .accessibilityLabel("Choose a markers CSV file to import")
            }
            HealthWords(String(localized: "Bring in a markers CSV (date, marker, value, unit). Names that match the catalog fold onto your existing markers; anything else comes in as a custom marker. Rows that can't be read are skipped and counted, never guessed. Everything you import stays on \(Platform.deviceNounPhrase)."))
            if let csvSummary {
                HStack(spacing: 10) {
                    NeoSpot(csvFailed ? "exclamationmark" : "checkmark", hue: csvFailed ? .effort : .charge, size: 32)
                    HealthWords(LabBookLook.plain(csvSummary), font: NeoStyle.bodyStrong, color: StrandPalette.textPrimary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .neoBlock()
    }

    private var neoDisclaimer: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space1) {
            HealthWords(settingsText("Lab Book is a private notebook, not a medical service. MOVA stores and lines up the numbers you enter. It doesn't test, read, diagnose, or advise. Your records never leave \(Platform.deviceNounPhrase); there's no account or cloud, so it isn't \"HIPAA-covered.\" Always rely on your doctor or pharmacist to interpret results."))
            Button { showingDisclaimer = true } label: { HealthGo(String(localized: "Read the full note")) }
                .buttonStyle(SettingsPressStyle())
                .accessibilityLabel("Read the full Lab Book note")
        }
        .neoBlock(.warm)
    }
    #endif

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoPage } else { classicPage }
        #else
        classicPage
        #endif
    }

    private var classicPage: some View {
        ScreenScaffold(
            title: "Lab Book",
            subtitle: "Your bloods, BP and body numbers. Kept private, on \(Platform.deviceNounPhrase).",
            onRefresh: { await load() },
            // PERF: the LazyVStack path builds off-screen category sections and their sparklines on demand.
            lazy: true,
            topBackground: liquidScaffoldSky()
        ) {
            VStack(alignment: .leading, spacing: MovaMetrics.sectionGap) {
                headerCard
                importCard
                if !loaded {
                    ComingSoon(what: "Reading your logbook…", symbol: "books.vertical")
                } else if markers.isEmpty {
                    emptyState
                } else {
                    ForEach(orderedCategories, id: \.self) { category in
                        categorySection(category)
                    }
                }
                disclaimerNote
            }
        }
    }

    // MARK: - Header (count + scope + actions)

    private var headerCard: some View {
        MovaCard(tint: StrandPalette.metricCyan) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(StrandPalette.metricCyan)
                        .frame(width: 30, height: 30)
                        .background(StrandPalette.metricCyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(countLine).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text("Stays on \(Platform.deviceNounPhrase) unless you sign in to sync. Nothing is sent anywhere without your account.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        showingDisclaimer = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("What Lab Book is (and isn't)")
                }
                Text("It's a notebook, not a lab. MOVA lines up the numbers you enter. It doesn't test, read, or judge them. Not medical advice.")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showingEditor = true
                } label: {
                    Label("Add a reading", systemImage: "plus")
                }
                .buttonStyle(.movaPrimary)
                .accessibilityLabel("Add a marker reading")
            }
        }
    }

    /// Whole-phrase variants per count so translators see complete phrases (never stitched plurals).
    private var countLine: String {
        let keys = Set(markers.map(\.markerKey)).count
        switch (keys == 1, markers.count == 1) {
        case (true, true):   return String(localized: "1 marker tracked · 1 reading")
        case (true, false):  return String(localized: "1 marker tracked · \(markers.count) readings")
        case (false, true):  return String(localized: "\(keys) markers tracked · 1 reading")
        case (false, false): return String(localized: "\(keys) markers tracked · \(markers.count) readings")
        }
    }

    // MARK: - Import entry (the Phase-2 markers CSV importer, LabMarkerCsvImport)
    //
    // The cross-platform floor is manual entry (above). The bulk markers CSV import is the
    // Phase-2 engine (LabMarkerCsvImport, spec §"Phasing"): (date, marker, value, unit) rows
    // with tolerant headers, catalog + custom marker mapping, and skip-and-count on anything
    // unreadable. The picker follows the Data Sources idiom (DocumentPicker on iOS,
    // .fileImporter on macOS).

    private var importCard: some View {
        MovaCard(padding: 18, tint: StrandPalette.metricAmber) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(StrandPalette.metricAmber)
                        .frame(width: 30, height: 30)
                        .background(StrandPalette.metricAmber.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Import readings").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                }
                Text("Bring in a markers CSV (date, marker, value, unit). Names that match the catalog fold onto your existing markers; anything else comes in as a custom marker. Rows that can't be read are skipped and counted, never guessed. Everything you import stays on \(Platform.deviceNounPhrase) unless you sign in to sync.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        presentCsvImporter()
                    } label: {
                        Label(csvImporting ? "Importing…" : "Choose CSV…", systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(.movaPrimary)
                    .disabled(csvImporting)
                    .accessibilityLabel("Choose a markers CSV file to import")
                    if csvImporting { ProgressView().controlSize(.small) }
                }
                if let s = csvSummary {
                    Text(s).font(StrandFont.subhead)
                        .foregroundStyle(csvFailed ? StrandPalette.statusWarning : StrandPalette.statusPositive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func presentCsvImporter() {
        #if os(iOS)
        // iOS: UIDocumentPickerViewController with asCopy:true (DocumentPicker) so an
        // undownloaded iCloud file is fetched and handed over readable (#179).
        Task {
            guard let url = await DocumentPicker.importFile([.commaSeparatedText, .plainText]) else { return } // cancelled
            importMarkersCsv(url: url)
        }
        #else
        showingCsvImporter = true
        #endif
    }

    /// Parse a markers CSV (LabMarkerCsvImport) and upsert the readings into the Lab Book
    /// under this device id with the `lab-csv` provenance tag; the daily `lab-book`
    /// projection rides the store's upsert, then a refresh lets Compare/Explore/Coach see
    /// the new markers.
    private func importMarkersCsv(url: URL) {
        csvImporting = true
        csvSummary = nil
        csvFailed = false
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                // A WHOOP biomarker export (its own header signature) routes to the vendor parser —
                // packed units, US 2-digit dates, a Status column carried into note; any other file
                // takes the generic (date,marker,value,unit) path.
                let isWhoop = WhoopBiomarkerExportParser.matches(data: data)
                let result = isWhoop ? WhoopBiomarkerExportParser.parse(data: data)
                                     : LabMarkerCsvImport.parse(data: data)
                let sourceId = isWhoop ? WhoopBiomarkerExportParser.sourceId : LabMarkerCsvImport.sourceId
                guard !result.fileTooLarge else {
                    csvSummary = String(localized: "That file is too large for a markers CSV import.")
                    csvFailed = true
                    csvImporting = false
                    return
                }
                guard result.importedReadings > 0 else {
                    csvSummary = String(localized: "No usable rows found. Check the file has date, marker and value columns.")
                    csvFailed = true
                    logImport("Lab Book CSV: no usable rows (\(result.skippedRows) skipped)")
                    csvImporting = false
                    return
                }
                guard let store = await repo.storeHandle() else {
                    csvSummary = String(localized: "Couldn't open the local store.")
                    csvFailed = true
                    csvImporting = false
                    return
                }
                let rows = result.rows.map { r -> LabMarkerRow in
                    // Local noon of the row's literal day: deterministic, so re-importing
                    // the same file updates in place (natural key
                    // deviceId+markerKey+takenAt+source) instead of duplicating.
                    let epoch = LabBookFormat.noonEpoch(r.day)
                    return LabMarkerRow(
                        id: "\(r.markerKey)-\(epoch)-\(UUID().uuidString.prefix(8))",
                        deviceId: repo.deviceId,
                        markerKey: r.markerKey,
                        category: r.category.rawValue,
                        day: r.day,
                        takenAt: epoch,
                        value: r.value,
                        valueText: nil,
                        unit: r.unit,
                        source: sourceId,
                        note: r.note,
                        referenceText: nil
                    )
                }
                try await store.upsertLabMarkers(rows)
                await repo.refresh()   // re-resolves the lab-book projection into Compare/Explore/Coach
                await load()
                var msg = String(localized: "Imported \(result.importedReadings) readings (\(result.distinctMarkers) markers)")
                if let a = result.earliestDay, let b = result.latestDay, a != b { msg += " · \(a)-\(b)" }
                if result.skippedRows > 0 {
                    // Whole-phrase variants per count; the separator stays outside the localized key.
                    msg += " · " + (result.skippedRows == 1
                                    ? String(localized: "1 row skipped")
                                    : String(localized: "\(result.skippedRows) rows skipped"))
                }
                // A vendor export's not-measured markers ("--" / "No Data Available") are absent by
                // design, not malformed — reported apart so a clean import doesn't look broken.
                if result.notMeasured > 0 {
                    msg += " · " + (result.notMeasured == 1
                                    ? String(localized: "1 not measured")
                                    : String(localized: "\(result.notMeasured) not measured"))
                }
                csvSummary = msg
                csvFailed = false
                logImport("Lab Book CSV: \(result.importedReadings) readings, \(result.distinctMarkers) markers, \(result.skippedRows) rejected")
            } catch {
                csvSummary = String(localized: "Import failed: \(error.localizedDescription)")
                csvFailed = true
                logImport("Lab Book CSV failed: \(error.localizedDescription)")
            }
            csvImporting = false
        }
    }

    /// One privacy-safe line into the SAME exported strap log the other importers use
    /// (issue #421 parity): COUNTS only, never a file name, a path, or any health value.
    /// Same shape as DataSourcesView.logImport.
    private func logImport(_ line: String) {
        importLogRef.live?.append(log: "[\(AppModel.logTimeFormatter.string(from: Date()))] Import \(line)")
    }

    // MARK: - Empty state (honest)

    private var emptyState: some View {
        MovaCard {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "square.and.pencil")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.metricCyan)
                    .accessibilityHidden(true)
                Text("Keep your own numbers here")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("Type in a blood-pressure reading or a cholesterol value from your last appointment. It stays on \(Platform.deviceNounPhrase) unless you sign in to sync, and over time you'll see how it lines up with your sleep, heart rate and recovery.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Category sections

    /// Categories present in the data, in the spec's display order.
    private var orderedCategories: [LabMarkerCategory] {
        let present = Set(markers.compactMap { LabMarkerCategory(rawValue: $0.category) })
        return LabBookView.categoryOrder.filter { present.contains($0) }
    }

    private static let categoryOrder: [LabMarkerCategory] = [
        .bloodPanel, .bloodPressure, .bodyMeasurement, .imaging, .appointmentNote, .other,
    ]

    @ViewBuilder
    private func categorySection(_ category: LabMarkerCategory) -> some View {
        let keys = markerKeys(in: category)
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader(LocalizedStringKey(category.displayName),
                          overline: keys.count == 1 ? "1 marker" : "\(keys.count) markers")
            ForEach(keys, id: \.self) { key in
                markerRow(key)
            }
        }
    }

    /// Distinct marker keys in a category, alphabetised by display name.
    private func markerKeys(in category: LabMarkerCategory) -> [String] {
        let keys = Set(markers.filter { $0.category == category.rawValue }.map(\.markerKey))
        return keys.sorted { displayName(for: $0) < displayName(for: $1) }
    }

    /// One marker as a tappable card: name, latest reading + unit, a tiny sparkline, last-taken date.
    private func markerRow(_ key: String) -> some View {
        let series = readings(for: key)
        let numeric = series.compactMap { $0.value }
        let latest = series.last
        return Button {
            detailKey = key
        } label: {
            MovaCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayName(for: key))
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                        Text(lastTakenCaption(latest))
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    Spacer(minLength: 8)
                    if numeric.count > 1 {
                        Sparkline(values: numeric, gradient: Gradient(colors: [StrandPalette.metricCyan.opacity(0.5), StrandPalette.metricCyan]),
                                  showsHover: false)
                            .frame(width: 64, height: 28)
                            .accessibilityHidden(true)
                    }
                    Text(latestLabel(latest, key: key))
                        .font(StrandFont.number(18))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        // Liquid press language: the settle-inward LiquidPressStyle the Today / batch-1 rows use, so
        // opening a marker's detail feels physical (replaces the flat .plain style).
        .buttonStyle(LiquidPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayName(for: key)), latest \(latestLabel(latest, key: key)), \(series.count) readings")
    }

    // MARK: - Disclaimer (always visible footnote + link)

    private var disclaimerNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Lab Book is a private notebook, not a medical service. MOVA stores and lines up the numbers you enter. It doesn't test, read, diagnose, or advise. Your records stay on \(Platform.deviceNounPhrase) unless you sign in to sync. MOVA isn't a healthcare provider, so it isn't \"HIPAA-covered.\" Always rely on your doctor or pharmacist to interpret results.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Read the full note") { showingDisclaimer = true }
                .buttonStyle(.plain)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.accent)
                .accessibilityLabel("Read the full Lab Book note")
        }
    }

    // MARK: - Data helpers

    /// Marker definition lookup → display name (catalog, else the key humanised).
    private func displayName(for key: String) -> String {
        if let def = MarkerCatalog.definition(for: key) { return def.displayName }
        return LabBookView.humanise(key)
    }

    static func humanise(_ key: String) -> String {
        key.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Readings for one marker, oldest-first (the store already returns them sorted by takenAt).
    private func readings(for key: String) -> [LabMarkerRow] {
        markers.filter { $0.markerKey == key }
    }

    private func latestLabel(_ row: LabMarkerRow?, key: String) -> String {
        guard let row else { return "—" }
        if let v = row.value { return "\(LabBookFormat.value(v, key: key)) \(row.unit)" }
        return row.valueText ?? "—"
    }

    private func lastTakenCaption(_ row: LabMarkerRow?) -> String {
        guard let row else { return String(localized: "no readings yet") }
        return String(localized: "last taken \(LabBookFormat.day(row.takenAt))")
    }

    private var detailBinding: Binding<MarkerKeyID?> {
        Binding(
            get: { detailKey.map(MarkerKeyID.init) },
            set: { detailKey = $0?.id }
        )
    }

    // MARK: - Load / save / delete (through the shared on-device store)

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        // Read by category so we cover them all; markers are stored under the strap device id.
        var all: [LabMarkerRow] = []
        for category in LabMarkerCategory.allCases {
            let rows = (try? await store.labMarkers(deviceId: repo.deviceId, category: category.rawValue)) ?? []
            all.append(contentsOf: rows)
        }
        markers = all.sorted { $0.takenAt < $1.takenAt }
        loaded = true
    }

    private func save(_ drafts: [LabMarkerRow]) async {
        guard !drafts.isEmpty, let store = await repo.storeHandle() else { return }
        try? await store.upsertLabMarkers(drafts)
        await repo.refresh()   // re-resolves the lab-book projection into Compare/Explore/Coach
        await load()
    }

    private func delete(_ id: String) async {
        guard let store = await repo.storeHandle() else { return }
        _ = try? await store.deleteLabMarker(id: id)
        await repo.refresh()
        await load()
    }
}

// MARK: - Identifiable wrapper so a String marker key can drive `.sheet(item:)`

private struct MarkerKeyID: Identifiable { let id: String }

// MARK: - Category display names + ordering

extension LabMarkerCategory {
    /// Human label for the Lab Book grouping header. Organisational only — never a clinical panel name.
    var displayName: String {
        switch self {
        case .bloodPanel:      return String(localized: "Blood panel")
        case .bloodPressure:   return String(localized: "Blood pressure")
        case .bodyMeasurement: return String(localized: "Body")
        case .imaging:         return String(localized: "Imaging")
        case .appointmentNote: return String(localized: "Notes")
        case .other:           return String(localized: "Custom")
        }
    }
}

// MARK: - Shared formatting (decimals from the catalog; UTC day labels)

enum LabBookFormat {
    /// Format a numeric value with the marker's catalog decimals. A custom (non-catalog) marker has no
    /// declared precision, so it is shown at its own precision via `plain` rather than a fixed 1 decimal,
    /// which rounded plateletcrit 0.27 to "0.3" and urine specific gravity 1.020 to "1.0".
    static func value(_ v: Double, key: String) -> String {
        guard v.isFinite else { return "—" }
        guard let decimals = MarkerCatalog.definition(for: key)?.decimals else { return plain(v) }
        return decimals == 0 ? String(Int(v.rounded())) : String(format: "%.\(decimals)f", v)
    }

    /// Up to 3 decimals with trailing zeros dropped ("0.27", "1.02", "140"), always with a "." separator
    /// whatever the device locale (`String(format:)` without a locale is POSIX). A value that rounds to
    /// zero prints "0", never "-0"; a non-finite value prints "—". Twin: `LabValueFormat.plain` (Android);
    /// both are pinned by the same expected strings in `LabBookFormatTests` / `LabValueFormatTest`.
    static func plain(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        var s = String(format: "%.3f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    /// "12 Jun 2026" for a takenAt epoch-seconds value.
    static func day(_ epoch: Int) -> String {
        dayFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    /// "12 Jun 2026" rendered from a stored `yyyy-MM-dd` day string, LOCATION-INDEPENDENTLY: the day key
    /// is parsed in UTC and reformatted in UTC, so the history date never shifts with the device zone the
    /// way `day(takenAt)` (a local render of a stored instant) can near midnight. Falls back to the raw
    /// string if it doesn't parse.
    static func dayFromKey(_ day: String) -> String {
        guard let date = utcKeyFormatter.date(from: day) else { return day }
        return utcDayFormatter.string(from: date)
    }

    /// "d MMM yyyy" pinned to UTC, paired with `utcKeyFormatter` so `dayFromKey` round-trips a UTC day.
    private static let utcDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    /// The `yyyy-MM-dd` day key the projection uses (LOCAL day of the reading).
    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func dayKey(_ date: Date) -> String { keyFormatter.string(from: date) }

    /// A `yyyy-MM-dd` parser PINNED to UTC, so a day string always maps to the same instant regardless
    /// of the device zone. The local-zone `keyFormatter` above returns nil for a day whose LOCAL midnight
    /// is skipped by a DST transition (e.g. Chile/Cuba, 06 Sep) - which used to collapse `noonEpoch` to
    /// epoch 0 and collide different days on the natural key. UTC never skips midnight.
    private static let utcKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Epoch seconds of UTC noon on a `yyyy-MM-dd` day — the deterministic, LOCATION-INDEPENDENT `takenAt`
    /// for CSV-imported readings, so re-importing the same file (even after travel to another zone) upserts
    /// in place instead of minting a duplicate (natural key deviceId+markerKey+takenAt+source). Pinned to
    /// UTC so a DST-skipped local midnight can never collapse the key to epoch 0. 0 only for a genuinely
    /// unparseable day string. History dates render from the stored `day` string, not this takenAt.
    static func noonEpoch(_ day: String) -> Int {
        guard let midnight = utcKeyFormatter.date(from: day) else { return 0 }
        return Int(midnight.timeIntervalSince1970) + 12 * 3600
    }
}

// MARK: - Marker detail (history + trend + "compare with a signal")

private struct MarkerDetailView: View {
    let markerKey: String
    let readings: [LabMarkerRow]
    let onDelete: (_ id: String) async -> Void

    @EnvironmentObject var repo: Repository
    @Environment(\.dismiss) private var dismiss

    /// The wearable metric chosen to correlate against (nil until the user picks one).
    @State private var signal: MetricDescriptor?
    /// The trailing-window width for the windowed-aggregate pairing.
    @State private var window: LabWindow = .fortnight
    /// The computed correlation result, recomputed when signal/window change.
    @State private var pairs: [WindowedPair] = []
    @State private var correlation: Correlation?
    @State private var computing = false
    #if os(iOS)
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    #endif

    private var displayName: String {
        MarkerCatalog.definition(for: markerKey)?.displayName ?? LabBookView.humanise(markerKey)
    }
    private var unit: String { readings.last?.unit ?? MarkerCatalog.definition(for: markerKey)?.canonicalUnit ?? "" }
    private var numericReadings: [LabMarkerRow] { readings.filter { $0.value != nil } }

    var body: some View {
        page
        #if os(iOS)
        .presentationDragIndicator(.visible)
        #else
        // Fixed frame — a macOS sheet around a ScrollView needs a definite height or its rows
        // collapse to the top and overlap (the "Add a reading" layout bug).
        .frame(width: 520, height: 720)
        #endif
        .background(StrandPalette.surfaceBase)
    }

    #if os(iOS)
    private var neoPage: some View {
        ScreenScaffold(title: LocalizedStringKey(displayName), lazy: true, trailing: {
            NeoIconButton(symbol: "xmark", label: "Close") { dismiss() }
        }) {
            LazyVStack(alignment: .leading, spacing: MovaMetrics.space3) {
                neoTrend
                if !numericReadings.isEmpty { neoCompare }
                neoHistory
                SettingsNote(settingsText("These are your own numbers shown back to you. MOVA doesn't decide whether any value is normal, high or low."))
            }
        }
    }

    private var neoTrend: some View {
        let rows = numericReadings, step = max(1, Int((Double(rows.count) / 5).rounded(.up)))
        let bars = rows.enumerated().map { i, row in
            // Counted back from the newest, so the latest date is always one of those named.
            NeoBar((rows.count - 1 - i) % step == 0 ? LabBookLook.shortDay(row.day) : "", row.value,
                     detail: LabBookFormat.dayFromKey(row.day))
        }
        return VStack(alignment: .leading, spacing: 10) {
            HealthEnds {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Latest").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                    if let latest = readings.last {
                        if let value = latest.value {
                            NeoNumber(LabBookFormat.value(value, key: markerKey), unit: latest.unit, font: NeoStyle.heroNumber)
                        } else {
                            Text(latest.valueText ?? "–").font(NeoStyle.tileNumber)
                                .foregroundStyle(StrandPalette.textPrimary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            } trailing: {
                HealthTag(readings.count == 1 ? String(localized: "1 reading") : String(localized: "\(readings.count) readings"))
            }
            if bars.count > 1 {
                NeoPillars(bars, hue: .oxygen, format: { LabBookFormat.value($0, key: markerKey) })
            }
            HealthWords(LabBookLook.plain(trendSentence), font: NeoStyle.body)
            if let ref = latestReferenceText { HealthWords(String(localized: "From your report: \(ref)")) }
        }
        .neoBlock(.oxygen)
    }

    private var neoCompare: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            NeoSectionTitle("Compare with a signal")
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HealthEnds(alignment: .center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Next to").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        Text(signal?.title ?? String(localized: "No signal yet")).font(NeoStyle.cardTitle)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    .accessibilityElement(children: .combine)
                } trailing: {
                    HStack(spacing: MovaMetrics.space2) {
                        neoSignalMenu
                        if signal != nil {
                            Button { signal = nil } label: {
                                Image(systemName: "xmark").font(NeoStyle.button)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                    .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                                    .background(NeoStyle.track, in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(SettingsPressStyle())
                            .accessibilityLabel("Clear")
                        }
                    }
                }
                LabBookPills(label: "Trailing window", options: LabWindow.allCases.map { ($0, $0.phrase) }, selection: $window)
                if signal == nil {
                    HealthWords(settingsText("Pick a wearable signal (resting HR, HRV, sleep, Charge, weight…) to line it up against this marker. MOVA averages the signal over the \(window.phrase) before each reading."),
                                font: NeoStyle.body)
                } else {
                    neoResult
                }
            }
            .neoBlock()
        }
        .task(id: "\(signal?.id ?? "")|\(window.rawValue)|\(repo.refreshSeq)") { await recompute() }
    }

    private var neoSignalMenu: some View {
        Menu {
            ForEach(LabBookSignals.options) { metric in
                Button { signal = metric } label: {
                    Label(metric.title, systemImage: signal?.id == metric.id ? "checkmark" : metric.icon)
                }
            }
        } label: {
            Text(signal == nil ? "Choose" : "Change").font(NeoStyle.button)
                .foregroundStyle(StrandPalette.surfaceRaised)
                .padding(.horizontal, MovaMetrics.space4)
                .frame(minHeight: NeoStyle.minHitTarget)
                .background(StrandPalette.textPrimary, in: Capsule())
                .contentShape(Capsule())
        }
        .accessibilityLabel("Choose a wearable signal to compare")
    }

    @ViewBuilder private var neoResult: some View {
        let n = pairs.count
        if computing {
            HealthWords(String(localized: "Lining them up…"), font: NeoStyle.body)
        } else {
            if n > 0 { neoPairs }
            if n == 0 {
                HealthWords(String(localized: "No overlap yet between this marker and \(signal?.title.lowercased() ?? String(localized: "that signal")). Log a few more readings (and keep wearing your strap)."),
                            font: NeoStyle.body)
            } else if n < LabBookSignals.floor {
                HealthWords(n == 1
                    ? settingsText("1 reading lines up so far, not enough to read a trend yet (MOVA waits for \(LabBookSignals.floor)).")
                    : settingsText("\(n) readings line up so far, not enough to read a trend yet (MOVA waits for \(LabBookSignals.floor))."),
                            font: NeoStyle.body)
            } else if let c = correlation {
                VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                    HealthEnds(alignment: .center) {
                        Text(LabBookSignals.insightSentence(markerName: displayName, signalName: signal?.title ?? "the signal", r: c.r))
                            .font(NeoStyle.cardTitle)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(LabBookSignals.signedR(c.r)).font(NeoStyle.tileNumber).monospacedDigit().fixedSize()
                            Text("r value").font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    HealthWords(LabBookLook.plain(String(localized: "\(n) readings used · \(LabBookSignals.strengthWord(c.r)) \(LabBookSignals.directionWord(c.r)) association. This is your own data sitting side by side. It's not a medical finding, and it shows association, not cause."))
                        .replacingOccurrences(of: "  ", with: " "))
                }
                .foregroundStyle(StrandPalette.textPrimary)
                .accessibilityElement(children: .combine)
            } else {
                HealthWords(String(localized: "\(n) readings line up, but there isn't enough variation to compute a relationship."),
                            font: NeoStyle.body)
            }
        }
    }

    @ViewBuilder private var neoPairs: some View {
        let shown = Array(pairs.suffix(5)), name = signal?.title ?? ""
        LabBookPairs(pairs: shown, marker: { LabBookFormat.value($0, key: markerKey) }, signal: signalNumber)
        NeoKey([.init(displayName, NeoHue.oxygen.solid),
                  .init(String(localized: "\(name), \(window.phrase) before"), NeoHue.heart.mid)])
        if pairs.count > shown.count {
            HealthWords(String(localized: "The bars show your latest \(shown.count). The comparison uses all \(pairs.count)."))
        }
    }

    /// The signal in the wearer's own units, without the unit so it fits on its bar.
    private func signalNumber(_ value: Double) -> String {
        guard let signal else { return "" }
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        let temperature = UnitPrefs.resolveTemperature(system: system, override: temperatureRaw)
        let text = signal.format(value, system: system, temperature: temperature,
                                 effortScale: UnitPrefs.resolveEffortScale(effortScaleRaw))
        return text.split(separator: " ").first.map(String.init) ?? text
    }

    private var neoHistory: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("History").font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(readings.reversed(), id: \.id) { row in
                HStack(spacing: MovaMetrics.space3) {
                    VStack(alignment: .leading, spacing: 1) {
                        if let value = row.value {
                            NeoNumber(LabBookFormat.value(value, key: markerKey), unit: row.unit, font: NeoStyle.rowNumber)
                        } else {
                            Text(row.valueText ?? "–").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                        }
                        HealthWords([LabBookFormat.dayFromKey(row.day), row.note ?? ""].filter { !$0.isEmpty }.joined(separator: ". "))
                    }
                    .accessibilityElement(children: .combine)
                    Button { Task { await onDelete(row.id) } } label: { HealthBin() }
                        .buttonStyle(SettingsPressStyle())
                        .accessibilityLabel("Delete this reading")
                }
                .padding(.vertical, MovaMetrics.space2)
                if row.id != readings.first?.id { Rectangle().fill(NeoStyle.track).frame(height: 1) }
            }
        }
        .neoBlock()
    }
    #endif

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if NeoDesign.enabled { neoPage } else { classicPage }
        #else
        classicPage
        #endif
    }

    private var classicPage: some View {
        ScreenScaffold(title: LocalizedStringKey(displayName),
                       // Whole-phrase variants per count (never a stitched plural).
                       subtitle: readings.count == 1 ? "1 reading · your own entries"
                                                     : "\(readings.count) readings · your own entries",
                       // PERF: chart + full-history column (a trend Sparkline, the compare card, then a
                       // row-per-reading history list). The LazyVStack path builds the off-screen history
                       // rows on demand — byte-identical layout — so a marker with many readings doesn't
                       // materialise its whole list before the trend chart is on screen.
                       lazy: true) {
            VStack(alignment: .leading, spacing: MovaMetrics.sectionGap) {
                trendSection
                if !numericReadings.isEmpty { compareSection }
                historySection
                Text("These are your own numbers shown back to you. MOVA doesn't decide whether any value is normal, high or low.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Trend (descriptive arithmetic, never interpretation)

    private var trendSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Trend", overline: "your readings over time")
            MovaCard(tint: StrandPalette.metricCyan) {
                VStack(alignment: .leading, spacing: 10) {
                    let nums = numericReadings.compactMap { $0.value }
                    if nums.count > 1 {
                        Sparkline(values: nums,
                                  gradient: Gradient(colors: [StrandPalette.metricCyan.opacity(0.5), StrandPalette.metricCyan]),
                                  valueFormat: { "\(LabBookFormat.value($0, key: markerKey)) \(unit)" })
                            .frame(height: 64)
                    }
                    Text(trendSentence)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let ref = latestReferenceText {
                        HStack(spacing: 6) {
                            SourceBadge("from your report", tint: StrandPalette.textTertiary)
                            Text(ref)
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
            }
        }
    }

    /// "Your last 3 LDL readings: 3.4 → 3.1 → 2.9 mmol/L, trending down." — descriptive only.
    /// Whole-phrase variants per direction so translators never see a stitched trend fragment.
    private var trendSentence: String {
        let nums = numericReadings
        guard let last = nums.last?.value else {
            return readings.last?.valueText.map { String(localized: "Latest entry: \($0).") } ?? String(localized: "No numeric readings yet.")
        }
        guard nums.count >= 2 else {
            return String(localized: "One reading so far: \(LabBookFormat.value(last, key: markerKey)) \(unit). Log a few more to see a trend.")
        }
        let shown = nums.suffix(3).compactMap { $0.value }
        let arrowed = shown.map { LabBookFormat.value($0, key: markerKey) }.joined(separator: " → ")
        let first = shown.first ?? last
        if last > first {
            return String(localized: "Your last \(shown.count) readings: \(arrowed) \(unit), trending up.")
        }
        if last < first {
            return String(localized: "Your last \(shown.count) readings: \(arrowed) \(unit), trending down.")
        }
        return String(localized: "Your last \(shown.count) readings: \(arrowed) \(unit), holding steady.")
    }

    private var latestReferenceText: String? {
        readings.last(where: { ($0.referenceText?.isEmpty == false) })?.referenceText
    }

    // MARK: - Compare with a signal (reuses the Pearson idiom + restrained copy)

    private var compareSection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("Compare with a signal", overline: "side by side · \(window.phrase) before each reading")
            MovaCard {
                VStack(alignment: .leading, spacing: 12) {
                    // Signal picker + window control.
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            signalMenu
                            Spacer()
                            SegmentedPillControl(LabWindow.allCases, selection: $window) { $0.label }
                                .accessibilityLabel("Trailing window")
                        }
                        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                            signalMenu
                            SegmentedPillControl(LabWindow.allCases, selection: $window) { $0.label }
                                .accessibilityLabel("Trailing window")
                        }
                    }

                    if signal == nil {
                        Text("Pick a wearable signal (resting HR, HRV, sleep, Charge, weight…) to line it up against this marker. MOVA averages the signal over the \(window.phrase) before each reading.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        resultBlock
                    }
                }
            }
        }
        .task(id: "\(signal?.id ?? "")|\(window.rawValue)|\(repo.refreshSeq)") {
            await recompute()
        }
    }

    private var signalMenu: some View {
        Menu {
            ForEach(LabBookSignals.options) { metric in
                Button {
                    signal = metric
                } label: {
                    Label(metric.title, systemImage: signal?.id == metric.id ? "checkmark" : metric.icon)
                }
            }
            if signal != nil {
                Divider()
                Button(role: .destructive) { signal = nil } label: { Label("Clear", systemImage: "xmark") }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                Text(signal?.title ?? "Choose a signal")
                    .font(StrandFont.subhead)
            }
            .foregroundStyle(StrandPalette.accent)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Choose a wearable signal to compare")
    }

    @ViewBuilder
    private var resultBlock: some View {
        let n = pairs.count
        if computing {
            Text("Lining them up…").font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary)
        } else if n < LabBookSignals.floor {
            // Below the floor: show the points exist, withhold the conclusion sentence.
            // Whole-phrase variants per count (never a stitched plural).
            Text(n == 0
                 ? "No overlap yet between this marker and \(signal?.title.lowercased() ?? String(localized: "that signal")). Log a few more readings (and keep wearing your strap)."
                 : (n == 1
                    ? "1 reading lines up so far, not enough to read a trend yet (MOVA waits for \(LabBookSignals.floor))."
                    : "\(n) readings line up so far, not enough to read a trend yet (MOVA waits for \(LabBookSignals.floor))."))
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        } else if let c = correlation {
            pairResult(c, n: n)
        } else {
            Text("\(n) readings line up, but there isn't enough variation to compute a relationship.")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One correlation read-out, in the shipped restrained idiom + the mandatory markers clause.
    private func pairResult(_ c: Correlation, n: Int) -> some View {
        let tint = LabBookSignals.correlationColor(c.r)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                // A small liquid vessel posed at the association STRENGTH (|r|, a neutral 0–1 statistical
                // magnitude — never a clinical value), tinted by the relationship's own colour. Matches
                // Compare's pair card. Decorative — the r read-out + sentence carry the meaning.
                LiquidVessel(value: min(abs(c.r), 1), tint: tint, animated: false)
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)
                Text("\(displayName) ↔ \(signal?.title ?? "")")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                TrendChip(text: LabBookSignals.signedR(c.r), color: tint)
                Text("r = \(LabBookSignals.signedR(c.r))")
                    .font(StrandFont.number(18))
                    .foregroundStyle(tint)
            }
            Text(LabBookSignals.insightSentence(markerName: displayName,
                                                 signalName: signal?.title ?? "the signal",
                                                 r: c.r))
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // The association strength as a liquid tube (the horizontal magnitude idiom), reading |r|
            // from no link (0) to a perfect one (1). Decorative and non-clinical.
            LiquidTube(frac: min(abs(c.r), 1), tint: tint, height: 8, animated: false)
                .accessibilityHidden(true)
            // The mandatory clause for markers (spec §"On-device algorithm").
            Text("\(n) readings used · \(LabBookSignals.strengthWord(c.r)) \(LabBookSignals.directionWord(c.r)) association. This is your own data sitting side by side. It's not a medical finding, and it shows association, not cause.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: - History table

    private var historySection: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.gap) {
            SectionHeader("History", overline: "every reading you've entered")
            MovaCard {
                VStack(spacing: 0) {
                    ForEach(Array(readings.reversed().enumerated()), id: \.element.id) { idx, row in
                        historyRow(row)
                        if idx < readings.count - 1 {
                            Divider().overlay(StrandPalette.hairline)
                        }
                    }
                }
            }
        }
    }

    private func historyRow(_ row: LabMarkerRow) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(valueLabel(row))
                    .font(StrandFont.number(16))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(LabBookFormat.dayFromKey(row.day))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                if let note = row.note, !note.isEmpty {
                    Text(note)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button(role: .destructive) {
                Task { await onDelete(row.id) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(StrandPalette.statusCritical)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete this reading")
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func valueLabel(_ row: LabMarkerRow) -> String {
        if let v = row.value { return "\(LabBookFormat.value(v, key: markerKey)) \(row.unit)" }
        return row.valueText ?? "—"
    }

    // MARK: - Correlation compute (windowed-aggregate pairing → Pearson)

    private func recompute() async {
        guard let signal else { pairs = []; correlation = nil; return }
        computing = true
        defer { computing = false }
        // The marker series, read from the projected `lab-book` daily series (numeric only).
        let markerSeries = await repo.series(key: markerKey, source: WhoopStore.labBookSourceId)
        // The wearable series, freshest-wins through the Explore read path.
        let wearable = await repo.exploreSeries(key: signal.key, source: signal.source)
        let built = LabBookProjection.pairMarkerToWearable(marker: markerSeries,
                                                           wearable: wearable,
                                                           windowDays: window.days)
        pairs = built
        correlation = built.count >= LabBookSignals.floor
            ? CorrelationEngine.pearson(LabBookProjection.correlationInput(built))
            : nil
    }
}

// MARK: - Trailing window control (7 / 14 / 30 days)

enum LabWindow: String, CaseIterable, Identifiable {
    case week, fortnight, month
    var id: String { rawValue }
    var label: String {
        switch self {
        case .week:      return String(localized: "7d")
        case .fortnight: return String(localized: "14d")
        case .month:     return String(localized: "30d")
        }
    }
    var days: Int {
        switch self {
        case .week:      return 7
        case .fortnight: return 14
        case .month:     return 30
        }
    }
    var phrase: String {
        switch self {
        case .week:      return String(localized: "7 days")
        case .fortnight: return String(localized: "14 days")
        case .month:     return String(localized: "30 days")
        }
    }
}

// MARK: - Wearable signals offered for correlation + the shared insight language
//
// The pickable wearable metrics + the restrained correlation copy, kept here so the
// Lab Book detail's "Compare with a signal" reads in the exact CompareView idiom
// (strength words, tends-to, association-not-cause) plus the mandatory markers clause.

enum LabBookSignals {
    /// The reading-count floor below which NO conclusion sentence renders (spec default 4).
    static let floor = 4

    /// The wearable metrics offered to pair a marker against. Strap-source keys read through the
    /// Explore freshest-wins path; weight resolves from Apple/Health-Connect/strap as available.
    static let options: [MetricDescriptor] = [
        descriptor("rhr"),
        descriptor("hrv"),
        descriptor("recovery"),
        descriptor("sleep_performance"),
        descriptor("sleep_total_min"),
        descriptor("strain"),
        descriptor("skin_temp"),
        descriptor("steps"),
        descriptor("weight"),
    ].compactMap { $0 }

    private static func descriptor(_ key: String) -> MetricDescriptor? {
        MetricCatalog.all.first { $0.key == key }
    }

    static func signedR(_ r: Double) -> String {
        (r >= 0 ? "+" : "−") + String(format: "%.2f", abs(r))
    }

    static func strengthWord(_ r: Double) -> String {
        switch abs(r) {
        case ..<0.1:  return String(localized: "negligible")
        case ..<0.3:  return String(localized: "weak")
        case ..<0.5:  return String(localized: "moderate")
        case ..<0.7:  return String(localized: "strong")
        default:      return String(localized: "very strong")
        }
    }

    static func directionWord(_ r: Double) -> String {
        if abs(r) < 0.1 { return "" }
        return r >= 0 ? String(localized: "positive") : String(localized: "negative")
    }

    /// "When LDL is higher, HRV tends to be lower." — descriptive, no causal language.
    /// Whole-phrase variants per direction so translators never see a stitched verb fragment.
    static func insightSentence(markerName: String, signalName: String, r: Double) -> String {
        guard abs(r) >= 0.3 else {
            return String(localized: "Over your readings, \(markerName) and \(signalName.lowercased()) move largely independently. No clear relationship.")
        }
        return r < 0
            ? String(localized: "When \(markerName) is higher, \(signalName.lowercased()) tends to be lower.")
            : String(localized: "When \(markerName) is higher, \(signalName.lowercased()) tends to be higher.")
    }

    static func correlationColor(_ r: Double) -> Color {
        let base = r >= 0 ? StrandPalette.statusPositive : StrandPalette.statusCritical
        return base.opacity(0.55 + 0.45 * min(abs(r), 1.0))
    }
}

// MARK: - Import-log LiveState channel (spec 036 FR-14)

/// Weak box so `logImport` can reach `LiveState` without `LabBookView` subscribing — a strap's ~1 Hz
/// publish used to rebuild the whole page for a call that only runs inside the CSV-import action.
private final class LabBookLiveRef { weak var live: LiveState? }

/// Zero-size leaf that owns the `LiveState` subscription and points the box at it.
private struct LabBookLiveRefBinder: View {
    let ref: LabBookLiveRef
    @EnvironmentObject private var live: LiveState
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear { ref.live = live }
    }
}

// MARK: - First-use / linked disclaimer

private struct LabBookDisclaimerView: View {
    @Environment(\.dismiss) private var dismiss

    @ViewBuilder var body: some View {
        #if os(iOS)
        if NeoDesign.enabled {
            neo.presentationDragIndicator(.visible)
        } else {
            classicBody
        }
        #else
        classicBody
        #endif
    }

    private var classicBody: some View {
        ScreenScaffold(title: "About Lab Book", subtitle: "A private notebook, not a medical service.") {
            VStack(alignment: .leading, spacing: MovaMetrics.gap) {
                bullet(String(localized: "MOVA stores and lines up the numbers you enter yourself. It does not test you, read your results, give medical advice, or diagnose anything."))
                bullet(String(localized: "Anything you see here (including any side-by-side trend) is your own information shown back to you. It's an association, never a cause, and never a medical finding."))
                bullet(String(localized: "MOVA never decides whether a value is \"normal,\" \"high,\" or \"low.\" Any reference range shown is exactly what you typed from your own report."))
                bullet(String(localized: "Your records stay on \(Platform.deviceNounPhrase) unless you sign in to sync — then MOVA's backend keeps a synced copy under your account. Because MOVA is an independent app you run yourself (not a healthcare provider), it isn't \"HIPAA-covered,\" and that protection doesn't apply here; the safety comes from the data being yours and local-first."))
                bullet(String(localized: "Always rely on your doctor, pharmacist, or a qualified professional to interpret results and make decisions. If a number worries you, talk to them, not to an app."))
                Button("Got it") { dismiss() }
                    .buttonStyle(.movaPrimary)
                    .padding(.top, 4)
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 560)
        #endif
        .background(StrandPalette.surfaceBase)
    }

    #if os(iOS)
    private var neo: some View {
        let points = [
            String(localized: "MOVA stores and lines up the numbers you enter yourself. It does not test you, read your results, give medical advice, or diagnose anything."),
            String(localized: "Anything you see here (including any side-by-side trend) is your own information shown back to you. It's an association, never a cause, and never a medical finding."),
            String(localized: "MOVA never decides whether a value is \"normal,\" \"high,\" or \"low.\" Any reference range shown is exactly what you typed from your own report."),
            String(localized: "Your records never leave \(Platform.deviceNounPhrase). There's no account, no cloud, no MOVA server. Because MOVA is an independent app you run yourself (not a healthcare provider), it isn't \"HIPAA-covered,\" and that protection doesn't apply here; the safety comes from the data being local-only and yours."),
            String(localized: "Always rely on your doctor, pharmacist, or a qualified professional to interpret results and make decisions. If a number worries you, talk to them, not to an app.")
        ]
        let hues: [NeoHue] = [.warm, .rest, .oxygen, .charge, .heart]
        return ScreenScaffold(title: "About Lab Book", subtitle: "A private notebook, not a medical service.") {
            VStack(alignment: .leading, spacing: MovaMetrics.space2) {
                ForEach(Array(points.enumerated()), id: \.offset) { i, text in
                    HStack(alignment: .firstTextBaseline, spacing: MovaMetrics.space4) {
                        Text("\(i + 1)").font(NeoStyle.blockNumber).accessibilityHidden(true)
                        HealthWords(text.neoNamed, font: NeoStyle.body)
                    }
                    .foregroundStyle(StrandPalette.textPrimary)
                    .neoBlock(hues[i], radius: NeoStyle.readingRadius)
                }
                Button("Got it") { dismiss() }.buttonStyle(SettingsButtonStyle()).padding(.top, MovaMetrics.space1)
            }
        }
    }
    #endif

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(StrandPalette.metricCyan)
                .frame(width: 6, height: 6)
                .padding(.top, 7)
                .accessibilityHidden(true)
            Text(text)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
@MainActor
private func labBookPreviewRepo() -> Repository {
    let repo = Repository(deviceId: "preview")
    repo.loaded = true
    return repo
}

#Preview("Lab Book") {
    LabBookView()
        .environmentObject(labBookPreviewRepo())
        .environmentObject(LiveState())
        .frame(width: 920, height: 860)
        .preferredColorScheme(.dark)
}
#endif
