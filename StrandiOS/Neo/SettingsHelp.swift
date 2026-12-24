import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - A sheet with a title and a close button

struct SettingsSheet<Content: View, Footer: View>: View {
    let title: String
    let note: String
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(NeoStyle.headline).foregroundStyle(StrandPalette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Text(note).font(NeoStyle.body).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Spacer(minLength: MovaMetrics.space3)
                    NeoIconButton(symbol: "xmark", label: "Close", action: onClose)
                }
                content()
            }
            .padding(.horizontal, MovaMetrics.screenHPadding)
            .padding(.vertical, MovaMetrics.space6)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .safeAreaInset(edge: .bottom) {
            footer()
                .padding(.horizontal, MovaMetrics.screenHPadding)
                .padding(.vertical, MovaMetrics.space2)
                .background(StrandPalette.surfaceBase)
        }
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

// MARK: - Steps estimate

/// `StepsCalibrationSheet` loads the days and works out the wording; this lays it out.
struct SettingsStepsPage: View {
    let is5MG: Bool
    /// The strap has been checked and holds no motion, with what to say about it.
    let noMotion: (lead: String, action: String)?
    let comparison: [StepsComparisonRow]
    let sampleMotion: Double?
    let sliderMax: Double
    @Binding var draftManual: Double
    let onClose: () -> Void
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        SettingsSheet(title: settingsText("Calibrate your steps"),
                      note: is5MG ? settingsText("WHOOP 5.0 / MG · motion → steps") : settingsText("WHOOP 4.0 · motion → steps"),
                      onClose: onClose) {
            if let noMotion {
                SettingsWarning(title: settingsText("No motion synced yet"),
                                text: (noMotion.lead + "\n\n" + noMotion.action).neoNamed,
                                symbol: "antenna.radiowaves.left.and.right.slash")
            }
            fit
            adjust
            NeoSectionTitle("Estimated vs your phone")
            accuracy
            NeoSectionTitle("How this works")
            VStack(alignment: .leading, spacing: 10) {
                Text(is5MG
                     ? settingsText("MOVA estimates your steps from your WHOOP's stored motion, calibrated to your phone's step count. It's an estimate, not a hardware step counter; normal WHOOP 5/MG history sync supplies the motion data.")
                     : settingsText("MOVA estimates your steps from your WHOOP's motion, calibrated to your phone's step count. It's an estimate, not a step counter. A WHOOP 4.0 doesn't transmit steps."))
                    .font(NeoStyle.body).foregroundStyle(StrandPalette.textPrimary)
                SettingsBody(settingsText("On the days your phone also counted steps, MOVA learns how much your motion maps to steps, then applies that to the strap-only days. The more matching days it has, the more it trusts the estimate."))
            }
            .fixedSize(horizontal: false, vertical: true)
            .neoBlock()
        } footer: {
            Button("Done", action: onClose).buttonStyle(SettingsButtonStyle())
        }
        .movaSheetPresentation(largeFirst: true)
    }

    // MARK: The fit in use

    private var fit: some View {
        let manual = profile.stepsManualCoefficient > 0
        return VStack(alignment: .leading, spacing: 6) {
            Text("Current calibration").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            if manual || profile.stepsCalibrationCoefficient > 0 {
                NeoNumber(String(format: "%.1f", manual ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient),
                            unit: settingsText("steps per motion unit"), font: NeoStyle.heroNumber)
                if manual {
                    line(settingsText("Source"), settingsText("Manual (you set this by hand)"))
                } else {
                    line(settingsText("Fitted from"), profile.stepsCalibrationSampleDays == 1
                         ? settingsText("1 day your phone also counted")
                         : settingsText("\(profile.stepsCalibrationSampleDays) days your phone also counted"))
                    NeoCompareBar(profile.stepsCalibrationConfidence, color: NeoHue.effort.strong, track: NeoStyle.trackOnHue)
                    line(settingsText("Confidence"), "\(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) · \(Int((profile.stepsCalibrationConfidence * 100).rounded()))%")
                }
            } else {
                Text("Not calibrated yet").font(NeoStyle.tileNumber).foregroundStyle(StrandPalette.textPrimary)
                // Without strap motion, more phone days would not help, so the countdown would point at the wrong half.
                if noMotion == nil {
                    Text(StepsEstimateEngine.CalibrationStatus
                        .needsMoreDays(have: profile.stepsCalibrationSampleDays, need: StepsEstimateEngine.minCalibrationDays)
                        .headline.neoNamed)
                        .font(NeoStyle.cardTitle).foregroundStyle(StrandPalette.textPrimary)
                    SettingsBody(settingsText("These are the days where your phone also counted steps, so MOVA can learn how your motion maps to steps. Or set the coefficient manually below."))
                }
            }
        }
        .neoBlock(.effort, radius: NeoStyle.heroRadius)
    }

    // MARK: By hand

    private var adjust: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Adjust manually").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            NeoNumber(draftManual > 0 ? String(format: "%.1f", draftManual) : settingsText("Auto"),
                        unit: draftManual > 0 ? settingsText("steps / motion unit") : settingsText("fit from your phone"))
            Slider(value: $draftManual, in: 0...sliderMax, step: 0.5) {
                Text("Manual steps coefficient")
            } minimumValueLabel: {
                Text("Auto").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            } maximumValueLabel: {
                Text("High").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
            } onEditingChanged: { editing in
                // Saved on release. A tiny drag snaps back to 0, so auto stays reachable.
                if !editing { profile.stepsManualCoefficient = draftManual < 0.5 ? 0 : draftManual }
            }
            .tint(NeoHue.effort.strong)
            .accessibilityValue(draftManual > 0
                                ? "\(String(format: "%.1f", draftManual)) steps per motion unit" : "Automatic")
            if let typical {
                line(settingsText("A typical recent day"), typical)
            }
            if draftManual > 0 {
                SettingsBody(settingsText("Takes effect on the next analytics pass (after the next sync)."))
            }
            SettingsBody(settingsText("Override the automatic fit with your own steps-per-motion value. Useful if your phone has no step history to learn from, or the estimate runs consistently high or low. Set it back to auto by dragging to the far left."))
        }
        .neoBlock()
    }

    private var typical: String? {
        let coefficient = draftManual > 0 ? draftManual : profile.stepsCalibrationCoefficient
        guard let sampleMotion, coefficient > 0 else { return nil }
        let steps = StepsCalibrationSheet.grouped(Int((sampleMotion * coefficient).rounded()))
        return draftManual > 0 ? settingsText("≈ \(steps) steps at this setting") : settingsText("≈ \(steps) steps (auto)")
    }

    // MARK: How close it runs

    private var accuracy: some View {
        let most = Double(comparison.map { max($0.estimated, $0.actual) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 14) {
            if comparison.isEmpty {
                SettingsBody(settingsText("No days yet where both MOVA and your phone counted steps. Once your phone logs a few days alongside the strap, they'll appear here so you can see how close the estimate is."))
            } else {
                NeoKey([.init(settingsText("Estimate"), NeoHue.effort.strong), .init(settingsText("Phone"), NeoHue.plain.mid)])
                ForEach(comparison) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        line(StepsCalibrationSheet.shortDay(row.day), String(format: "%+.0f%%", row.errorPct))
                        bar(row.estimated, of: most, color: NeoHue.effort.strong)
                        bar(row.actual, of: most, color: NeoHue.plain.mid)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(StepsCalibrationSheet.shortDay(row.day)): estimated \(row.estimated) steps, phone \(row.actual) steps, \(Int(row.errorPct.rounded())) percent difference")
                }
                SettingsBody(settingsText("These days are excluded from the estimate (your phone's real count is shown instead). They're here only so you can judge the estimate's accuracy."))
            }
        }
        .neoBlock()
    }

    private func bar(_ steps: Int, of most: Double, color: Color) -> some View {
        HStack(spacing: MovaMetrics.space2) {
            NeoCompareBar(Double(steps) / most, color: color, height: 14)
            Text(StepsCalibrationSheet.grouped(steps)).font(NeoStyle.label).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(minWidth: 56, alignment: .trailing)
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: MovaMetrics.space3)
            Text(value).font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Storage

/// `StorageView` measures and cleans; this lays it out.
struct SettingsStoragePage: View {
    let report: AppModel.StorageReport?
    let loading: Bool
    let cleaning: Bool
    let lastCleaned: String?
    let cleanUp: () -> Void

    var body: some View {
        SettingsPage(settingsText("Storage")) {
            if let report {
                footprint(report)
                cleaner(report)
            } else if loading {
                HStack(spacing: MovaMetrics.space2) {
                    ProgressView()
                    Text("Measuring…").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                }
                .neoBlock(.charge)
            } else {
                SettingsWarning(title: settingsText("Storage unavailable"),
                                text: settingsText("Couldn't read the local store right now. Try again in a moment."),
                                symbol: "internaldrive")
            }
            NeoSectionTitle("Why does this grow?")
            SettingsBody(settingsText("When you import an Apple Health or WHOOP export, iOS hands MOVA a private copy of the file. MOVA reads it, saves your data into the health database, then deletes the copy. Older builds didn't delete every copy. This screen reclaims any that were left behind."))
                .neoBlock()
        }
    }

    private func footprint(_ r: AppModel.StorageReport) -> some View {
        let parts: [(name: String, bytes: Int64?, hue: NeoHue)] = [
            (settingsText("Health database"), r.db, .charge),
            (settingsText("Leftover import copies"), r.inbox, .effort),
            (settingsText("Import temp files"), r.importTemp, .warm)]
        let most = Double(max(1, parts.compactMap(\.bytes).max() ?? 1))
        return VStack(alignment: .leading, spacing: 14) {
            Text("On-device footprint").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
            ForEach(parts, id: \.name) { part in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(part.name).font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
                        Spacer(minLength: MovaMetrics.space2)
                        Text(part.bytes.map(StorageView.format) ?? "–").font(NeoStyle.rowNumber)
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    NeoCompareBar(Double(part.bytes ?? 0) / most, color: part.hue.strong, track: NeoStyle.trackOnHue)
                    if part.hue != .charge, (part.bytes ?? 0) > 0 {
                        Text("Reclaimable").font(NeoStyle.label).foregroundStyle(StrandPalette.textPrimary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .neoBlock(.charge, radius: NeoStyle.heroRadius)
    }

    private func cleaner(_ r: AppModel.StorageReport) -> some View {
        let reclaimable = r.inbox + r.importTemp
        return VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            SettingsWords(title: settingsText("Clean up"), note: reclaimable > 0
                          ? settingsText("There's about \(StorageView.format(reclaimable)) of leftover import scratch space to reclaim. This never removes your imported data.")
                          : settingsText("Nothing to reclaim right now. MOVA already cleans up import scratch space automatically."))
            if let lastCleaned {
                Text(lastCleaned).font(NeoStyle.label).foregroundStyle(NeoHue.charge.strong)
            }
            Button(action: cleanUp) {
                HStack(spacing: MovaMetrics.space2) {
                    if cleaning { ProgressView().controlSize(.small).tint(StrandPalette.surfaceRaised) }
                    Text(cleaning ? "Cleaning up…" : "Clean up now")
                }
            }
            .buttonStyle(SettingsButtonStyle())
            .disabled(cleaning || reclaimable == 0)
            .accessibilityLabel("Clean up leftover import files")
        }
        .neoBlock()
    }
}
