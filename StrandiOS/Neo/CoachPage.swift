import SwiftUI
import StrandDesign

/// Coach on the iPhone. It is shown as a tab, whose navigation bar is hidden, and as a sheet, whose bar is
/// not, so every control sits on the page itself.
struct CoachPage: View {
    @EnvironmentObject private var coach: AICoachEngine
    @EnvironmentObject private var repo: Repository

    private static let draftKey = "coach.composerDraft"
    @State private var draft = UserDefaults.standard.string(forKey: "coach.composerDraft") ?? ""
    @State private var showSettings = false
    @State private var confirmsClear = false
    @State private var editsKey = false
    @State private var savedReplies: Set<UUID> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScreenScaffold(title: nil, topBackground: liquidScaffoldSky()) {
                VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                    header
                    if coach.isConfigured { conversation } else { CoachSetup(draft: $draft) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChangeCompat(of: coach.messages.count) { _ in scrollToEnd(proxy) }
            .onChangeCompat(of: coach.sending) { sending in
                scrollToEnd(proxy)
                if !sending, !coach.messages.isEmpty { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
        }
        .sheet(isPresented: $showSettings) {
            CoachSettingsView().environmentObject(coach).environmentObject(repo)
        }
        .asksForPrivateServers(coach, active: !showSettings)
        .confirmationDialog("Clear conversation?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { coach.clearConversation() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the saved conversation from this device. Coach history is your own notes, not medical advice.")
        }
        // One task, in this order: each step only acts on an empty conversation, so a saved chat or a brief
        // already written overnight stops a new one being requested. The stored brief is only taken when there
        // is room to show it, because taking it clears it.
        .task {
            await coach.loadPersistedMessagesIfNeeded()
            coach.retireStaleConversationIfNeeded()
            if coach.messages.isEmpty, let stored = CoachBriefScheduler.consumeStoredBrief() {
                coach.surfaceScheduledBrief(stored)
            }
            CoachBriefScheduler.activateIfEnabled { await coach.generateBrief() }
            await coach.startBriefIfNeeded()
        }
        // A question handed over by the launcher on Today. Cleared before sending, so it cannot go twice.
        .task(id: coach.pendingPrompt) {
            guard let prompt = coach.pendingPrompt, !prompt.isEmpty else { return }
            coach.pendingPrompt = nil
            guard coach.isConfigured else { return }
            await coach.send(prompt)
        }
        .onChangeCompat(of: draft) { UserDefaults.standard.set($0, forKey: Self.draftKey) }
        .onChangeCompat(of: coach.dataConsent) { _ in Task { await coach.startBriefIfNeeded() } }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(coach.isConfigured ? "Ask about your own numbers" : "Not connected yet")
                    .font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
                Text("Coach").font(NeoStyle.screenTitle).foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if coach.isConfigured {
                NeoIconButton(symbol: "slider.horizontal.3", label: "Coach settings") { showSettings = true }
                connectionMenu
            }
        }
        .padding(.horizontal, MovaMetrics.space1)
    }

    private var connectionMenu: some View {
        Menu {
            if coach.provider.usesKey {
                Button { editsKey.toggle() } label: { Label("Update key", systemImage: "key") }
            }
            Button { confirmsClear = true } label: { Label("Clear conversation", systemImage: "trash") }
                .disabled(coach.messages.isEmpty)
            // `isConfigured` is not published: clearing the messages is what brings the setup page back.
            Button(role: .destructive) { coach.disconnect() } label: {
                if coach.provider.usesKey { Label("Disconnect", systemImage: "powerplug") } else {
                    Label("Use another provider", systemImage: "arrow.left.arrow.right")
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .movaGlassIconDisc { Circle().fill(StrandPalette.surfaceRaised) }
                .contentShape(Circle())
        }
        .accessibilityLabel("Connection")
    }

    // MARK: Conversation

    @ViewBuilder private var conversation: some View {
        CoachHero()
        HStack(spacing: MovaMetrics.space2) {
            Circle().fill(NeoHue.charge.strong).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(coach.copy.connection).font(NeoStyle.label).foregroundStyle(StrandPalette.textSecondary)
        }
        .padding(.horizontal, MovaMetrics.space1)

        let answered = coach.messages.last?.role == .assistant && !coach.sending
        if !coach.messages.isEmpty {
            LazyVStack(alignment: .leading, spacing: MovaMetrics.space3) {
                // The reply being written starts out empty, and has nothing to show until its first words.
                ForEach(coach.messages.filter { !$0.text.isEmpty }) { message in
                    CoachTurn(message: message, showsActions: answered && message.id == coach.messages.last?.id,
                              saved: savedReplies.contains(message.id)) { saveToJournal(message) }
                        .equatable()
                        .id(message.id)
                }
            }
        }
        if coach.sending { thinking.id("typing") }
        problems

        if coach.messages.isEmpty, !coach.sending {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask your first question").font(NeoStyle.cardTitle)
                        .foregroundStyle(StrandPalette.textPrimary).accessibilityAddTraits(.isHeader)
                    SettingsBody(coach.copy.firstQuestion)
                }
                CoachChips(prompts: coach.suggestions, pick: send)
            }
            .neoBlock(.charge)
        } else {
            NeoSectionTitle("Ask next")
            CoachChips(prompts: answered ? followUps : coach.suggestions, pick: send).disabled(coach.sending)
        }

        CoachComposer(draft: $draft, sending: coach.sending) { send(draft) }
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let tokens = coach.estimatedTokens(forDraft: draft) {
            HStack(spacing: MovaMetrics.space1) {
                Text("About \(tokens) tokens")
                if tokens > 8000 { Text("· may exceed small context windows") }
            }
            .font(NeoStyle.caption).foregroundStyle(StrandPalette.textSecondary)
            .padding(.horizontal, MovaMetrics.space2)
        }
        CoachPrivacyNote(text: coach.copy.privacy)
    }

    private var followUps: [String] {
        AICoachEngine.followUpSuggestions
            + coach.suggestions.filter { !AICoachEngine.followUpSuggestions.contains($0) }
    }

    private var thinking: some View {
        HStack(spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space1) {
                ForEach(0..<3, id: \.self) { dot in
                    Circle().fill(dot == 0 ? NeoHue.charge.strong : NeoHue.charge.mid).frame(width: 12, height: 12)
                }
            }
            Text("Coach is thinking…").font(NeoStyle.name).foregroundStyle(StrandPalette.textPrimary)
        }
        .padding(.horizontal, NeoStyle.blockPadding)
        .padding(.vertical, 14)
        .background(NeoHue.charge.pale, in: CoachBubble(tail: .leading))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Coach is thinking")
    }

    @ViewBuilder private var problems: some View {
        if let error = coach.errorText, !error.isEmpty, !coach.keyRejected {
            VStack(alignment: .leading, spacing: MovaMetrics.space3) {
                CoachProblem(text: error)
                if coach.offersPrivateServers {
                    Button("Ask Apple's bigger model") { coach.offerAccepted() }.buttonStyle(SettingsButtonStyle())
                }
            }
            .neoBlock(.effort)
        }
        if coach.keyRejected || editsKey { CoachKeyRepair(open: $editsKey) }
    }

    // MARK: Actions

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !coach.sending else { return }
        draft = ""
        Task { await coach.send(question) }
    }

    /// Filed like any other journal answer, so it shows up in Insights.
    private func saveToJournal(_ message: ChatMessage) {
        savedReplies.insert(message.id)
        Task {
            await repo.saveJournalAnswer(day: Repository.localDayKey(Date()), question: "Coach advice",
                                         answeredYes: true, notes: message.text)
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        // A chat that is only a brief stays at the top, with the character in view.
        guard coach.isConfigured, coach.messages.contains(where: { $0.role == .user }) else { return }
        withAnimation(StrandMotion.fade) {
            if coach.sending { proxy.scrollTo("typing", anchor: .bottom) } else if let last = coach.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

/// Replaces the stored key and keeps the conversation. Opened by a rejection, or by Update key.
private struct CoachKeyRepair: View {
    @Binding var open: Bool
    @EnvironmentObject private var coach: AICoachEngine
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            HStack(spacing: MovaMetrics.space3) {
                NeoSpot(coach.keyRejected ? "exclamationmark.triangle" : "key", hue: .effort, size: 44)
                SettingsWords(title: coach.keyRejected ? String(localized: "The provider turned your key away")
                                                       : String(localized: "Update key"),
                              note: coach.keyRejected
                                ? String(localized: "Paste the corrected key. Your conversation is kept.")
                                : String(localized: "Your conversation is kept."))
            }
            SecureField("Paste your \(coach.provider.displayName) API key", text: $key)
                .coachField(StrandPalette.surfaceRaised)
                .onSubmit(save)
                .accessibilityLabel("API key")
            SettingsButtons {
                Button("Update key", action: save).buttonStyle(SettingsButtonStyle()).disabled(trimmed.isEmpty)
                if !coach.keyRejected {
                    Button("Cancel") { key = ""; open = false }.buttonStyle(SettingsButtonStyle(tone: .white))
                }
            }
        }
        .neoBlock(.effort)
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmed.isEmpty else { return }
        coach.setKey(trimmed)
        guard coach.errorText == nil else { return }
        key = ""
        open = false
    }
}

/// The question bar. It owns the microphone, so live dictation redraws only the bar.
private struct CoachComposer: View {
    @Binding var draft: String
    let sending: Bool
    let send: () -> Void
    @StateObject private var voice = CoachVoiceInput()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space2) {
            HStack(alignment: .bottom, spacing: MovaMetrics.space2) {
                TextField("Ask Coach about your data…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.callout).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1...5)
                    .focused($focused)
                    .onSubmit(submit)
                    .padding(.vertical, 11)
                    .accessibilityLabel("Question")
                microphone
                CoachSendButton(sending: sending, action: submit)
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.leading, NeoStyle.blockPadding)
            .padding([.vertical, .trailing], MovaMetrics.space2)
            .background(StrandPalette.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: NeoStyle.heroRadius, style: .continuous))
            if let status = voice.statusMessage { SettingsNote(status) }
        }
    }

    private func submit() {
        focused = false
        send()
    }

    private var microphone: some View {
        let ready = !sending && (voice.canUseVoice || voice.authorization == .notDetermined)
        return Button(action: toggleVoice) {
            Image(systemName: voice.isRecording ? "stop.fill" : "mic").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(voice.isRecording ? Color.white : StrandPalette.textPrimary)
                .frame(width: NeoStyle.minHitTarget, height: NeoStyle.minHitTarget)
                .background(voice.isRecording ? NeoHue.heart.solid : NeoStyle.track, in: Circle())
                .opacity(ready ? 1 : 0.4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .accessibilityLabel(voice.isRecording ? "Stop voice input" : "Voice input")
        .accessibilityHint(voice.statusMessage ?? String(localized: "Transcribes your question on-device"))
        .task { if voice.authorization == .notDetermined { voice.requestAuthorization { _ in } } }
    }

    private func toggleVoice() {
        if voice.isRecording {
            // The words are already in the field: each partial result puts them there.
            voice.stopTranscribing { _ in }
        } else if voice.authorization == .notDetermined {
            voice.requestAuthorization { if $0 == .authorized { listen() } }
        } else {
            listen()
        }
    }

    /// Speech goes after whatever was already typed.
    private func listen() {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        voice.startTranscribing { draft = typed.isEmpty ? $0 : typed + " " + $0 }
    }
}
