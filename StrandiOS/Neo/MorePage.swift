import SwiftUI
import StrandDesign

// MARK: - MOVA More
//
// The index of every screen without a tab of its own, as coloured tiles. The tiles push `MoreDestination`
// values, so a second tap on the More tab can still pop them.

struct MorePage: View {
    let openSettings: () -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @AppStorage("mova.coachEnabled") private var coachEnabled = true
    /// Which sections are open, under the key the list always used, so a saved choice carries over.
    /// Until the wearer closes one, all of them are open: tiles are small enough to show everything.
    @AppStorage(MoreSectionPrefs.storageKey) private var openCSV = MoreSectionPrefs.encode(Set(Section.allCases.map(\.rawValue)))

    var body: some View {
        ScreenScaffold(title: nil, onRefresh: { await repo.refresh() }, topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                header
                pinned
                ForEach(Section.allCases, id: \.self) { section($0) }
                MoreCharacterCard()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: MovaMetrics.space3) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Everything else").font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                Text("More").font(NeoStyle.screenTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            NeoIconButton(symbol: "gearshape", label: "Settings", action: openSettings)
        }
        .padding(.horizontal, MovaMetrics.space1)
    }

    private func section(_ section: Section) -> some View {
        let open = MoreSectionPrefs.decode(openCSV)
        let isOpen = open.contains(section.rawValue)
        return VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    openCSV = MoreSectionPrefs.encode(isOpen ? open.subtracting([section.rawValue])
                                                      : open.union([section.rawValue]))
                }
            } label: {
                HStack {
                    Text(section.title).font(NeoStyle.sectionTitle).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: MovaMetrics.space2)
                    Image(systemName: "chevron.down").font(NeoStyle.label)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                }
                .padding(.horizontal, MovaMetrics.space1)
                .frame(minHeight: NeoStyle.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(section.title))
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
            .accessibilityHint(isOpen ? Text("Double tap to collapse") : Text("Double tap to expand"))

            if isOpen { MoreTileGrid(tiles: tiles(section)) { router.openCoach() } }
        }
    }

    /// Pinned above the tile sections — the two places a new user most needs to get back
    /// to: where data comes in, and the optional account. `AccountEntryCard` is the same
    /// card the classic (non-Neo) More index already pinned; the Neo redesign dropped it
    /// and left sign-in only inside Settings.
    private var pinned: some View {
        VStack(spacing: MovaMetrics.space3) {
            AccountEntryCard(repo: repo)
            NavigationLink(value: MoreDestination.dataSources) {
                MovaCard(padding: 0) {
                    HStack(spacing: 14) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(StrandPalette.accent)
                            .frame(width: 26, alignment: .center)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connections")
                                .font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Text("Bands and health apps that feed MOVA")
                                .font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Double tap to open data sources")
        }
    }

    // MARK: What is in each section

    /// The raw values are the saved names, shared with Android. They are never shown.
    private enum Section: String, CaseIterable {
        case body = "Body", insights = "Insights", data = "Data", app = "App"

        var title: LocalizedStringKey {
            switch self {
            case .body:     return "Body"
            case .insights: return "Insights"
            case .data:     return "Your data"
            case .app:      return "App"
            }
        }
    }

    private func tiles(_ section: Section) -> [MoreTile] {
        switch section {
        case .body:
            return [
                MoreTile(.live, String(localized: "Live"), "heart", .heart),
                MoreTile(.workouts, String(localized: "Workouts"), "figure.run", .effort),
                MoreTile(.goals, String(localized: "Goals"), "target", .effort),
                MoreTile(.liftLog, String(localized: "Lift Log"), "dumbbell", .effort),
                MoreTile(.health, String(localized: "Health"), "cross", .heart),
                // What the wearer ate, logical day by logical day (spec 032 / F5-A).
                MoreTile(.food, String(localized: "Food"), "fork.knife", .warm),
                MoreTile(.stress, String(localized: "Stress"), "bolt", .warm),
                MoreTile(.breathe, String(localized: "Breathe"), "wind", .rest),
                MoreTile(.intervals, String(localized: "Intervals"), "timer", .effort),
                // Experimental, and asks for its own consent first.
                MoreTile(.rhythm, String(localized: "Rhythm"), "waveform.path.ecg", .heart),
                MoreTile(.labBook, String(localized: "Lab Book"), "text.book.closed", .oxygen),
            ]
        case .insights:
            var out = [
                MoreTile(.insightsHub, String(localized: "What Moves You"), "wand.and.stars", .charge),
                MoreTile(.intelligence, String(localized: "Intelligence"), "brain", .charge),
                MoreTile(.insights, String(localized: "Insights"), "lightbulb", .warm),
                MoreTile(.explore, String(localized: "Explore"), "square.grid.2x2", .charge),
                MoreTile(.compare, String(localized: "Compare"), "rectangle.split.2x1", .charge),
                // The old Community tab, folded into the index with the five-area bar.
                MoreTile(.community, String(localized: "Community"), "person.3", .plain),
            ]
            if coachEnabled { out.append(MoreTile(.coach, String(localized: "Coach"), "bubble.left", .rest)) }
            return out
        case .data:
            return [
                MoreTile(.fusedRecord, String(localized: "Your Data, Fused"), "square.stack.3d.up"),
                MoreTile(.appleHealth, String(localized: "Apple Health"), "heart"),
                MoreTile(.miBand, String(localized: "Mi Band"), "figure.walk"),
                MoreTile(.dataSources, String(localized: "Data Sources"), "externaldrive"),
                MoreTile(.backupSync, String(localized: "Backup & Sync"), "icloud"),
                MoreTile(.shortcutsExport, String(localized: "Shortcuts Export"), "square.and.arrow.up"),
            ]
        case .app:
            // Notifications is left out on purpose: that screen picks Mac apps and is not in the iPhone app.
            return [
                MoreTile(.alarms, String(localized: "Alarms"), "alarm"),
                MoreTile(.automations, String(localized: "Automations"), "wand.and.stars"),
                MoreTile(.siriShortcuts, String(localized: "Siri & Shortcuts"), "mic"),
                MoreTile(.powerSaving, String(localized: "Power saving"), "battery.25"),
                // A labeled entry, not just the header gear — findable by title, matching
                // the classic More's "Settings" row.
                MoreTile(.settings, String(localized: "Settings"), "gearshape"),
            ]
        }
    }
}

// MARK: - Tiles

private struct MoreTile: Identifiable {
    let route: MoreDestination
    let name: String
    let symbol: String
    let hue: NeoHue
    var id: MoreDestination { route }

    init(_ route: MoreDestination, _ name: String, _ symbol: String, _ hue: NeoHue = .plain) {
        self.route = route
        self.name = name
        self.symbol = symbol
        self.hue = hue
    }
}

/// Three across, two when the text is larger, then plain rows at the accessibility sizes.
private struct MoreTileGrid: View {
    let tiles: [MoreTile]
    let openCoach: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let across = textSize.isAccessibilitySize ? 1 : textSize >= .xxLarge ? 2 : 3
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MovaMetrics.rowSpacing), count: across),
                  spacing: MovaMetrics.rowSpacing) {
            ForEach(tiles) { tile in
                // Coach has a tab of its own, so its tile goes there instead of opening a second copy here.
                if tile.route == .coach {
                    Button(action: openCoach) { MoreTileFace(tile: tile, wide: across == 1) }
                        .buttonStyle(LiquidPressStyle())
                } else {
                    NavigationLink(value: tile.route) { MoreTileFace(tile: tile, wide: across == 1) }
                        .buttonStyle(LiquidPressStyle())
                }
            }
        }
    }
}

private struct MoreTileFace: View {
    let tile: MoreTile
    let wide: Bool
    @ScaledMetric(relativeTo: .subheadline) private var tall: CGFloat = 96

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NeoStyle.cardRadius, style: .continuous)
        let layout = wide ? AnyLayout(HStackLayout(spacing: MovaMetrics.space3))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
        layout {
            Image(systemName: tile.symbol).font(.system(size: 21, weight: .semibold))
                .foregroundStyle(tile.hue.strong)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            if !wide { Spacer(minLength: 0) }
            // A single word shrinks a little rather than breaking in the middle.
            Text(tile.name).font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(wide ? nil : tile.name.contains(" ") ? 2 : 1)
                .minimumScaleFactor(wide ? 1 : 0.7)
        }
        .padding(.horizontal, MovaMetrics.space3)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: wide ? NeoStyle.minHitTarget : tall, alignment: .leading)
        .background(tile.hue == .plain ? NeoStyle.track : tile.hue.pale, in: shape)
        .contentShape(shape)
    }
}

// MARK: - Character

private struct MoreCharacterCard: View {
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var picking = false

    var body: some View {
        let character = NeoCharacter.resolve(characterRaw)
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: MovaMetrics.space2))
            : AnyLayout(HStackLayout(spacing: 14))
        layout {
            CharacterView(character, mood: .ready).frame(width: 116)
            VStack(alignment: .leading, spacing: 0) {
                Text("Your companion").font(NeoStyle.body).foregroundStyle(NeoStyle.onSceneSoft)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(character.displayName).font(NeoStyle.number).foregroundStyle(NeoStyle.onScene)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button { picking = true } label: {
                // Fixed colours: the scene behind it is the same in light and dark.
                Text("Change companion").font(NeoStyle.button).foregroundStyle(Color.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: NeoStyle.minHitTarget)
                    .background(NeoStyle.onScene, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(LiquidPressStyle())
            .fixedSize()
            .accessibilityLabel("Change companion")
        }
        .padding(.vertical, 6)
        .padding(.leading, 10)
        .padding(.trailing, 18)
        .background(NeoStyle.scene(.ready).sky,
                    in: RoundedRectangle(cornerRadius: NeoStyle.blockRadius, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { picking = true }
        .sheet(isPresented: $picking) { CharacterPicker(current: character) }
    }
}
