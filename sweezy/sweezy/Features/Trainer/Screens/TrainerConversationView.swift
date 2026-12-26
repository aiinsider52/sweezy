import SwiftUI

/// The conversation on its own screen, so that nothing else can be tapped by accident.
struct TrainerConversationView: View {
    @StateObject private var conversation: TrainerConversation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appContainer: AppContainer
    @State private var translated: Set<UUID> = []
    @State private var practising: Practice?
    @State private var asksToLeave = false
    @State private var showsPlus = false
    @State private var tasks: TrainerTaskSession?

    private struct Practice: Identifiable {
        let id = UUID()
        let sentence: String
    }

    init(conversation: TrainerConversation) { _conversation = StateObject(wrappedValue: conversation) }

    var body: some View {
        Group {
            if conversation.summaryState == .none { talk } else {
                TrainerSummaryView(conversation: conversation) { dismiss() }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86), value: conversation.summaryState == .none)
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .onAppear { conversation.open() }
        .onDisappear { conversation.close() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { conversation.pause() } }
        // The phone must not go dark while somebody is thinking about an answer.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .fullScreenCover(isPresented: $showsPlus) { SubscriptionView(source: .trainer) }
        .background { Color.clear.fullScreenCover(item: $tasks) { TrainerTasksView(session: $0) } }
    }

    // MARK: Talking

    private var talk: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !conversation.hasVoice { voiceMissing }
                    ForEach(conversation.messages) { message in
                        bubble(message).id(message.id)
                    }
                    if conversation.phase == .sending { TrainerThinkingDots().id("thinking") }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onChange(of: conversation.messages.count) { _, _ in scroll(proxy) }
            .onChange(of: conversation.phase) { _, _ in scroll(proxy) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in scroll(proxy) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .safeAreaInset(edge: .bottom, spacing: 0) { panel }
        .confirmationDialog("trainer.leave.title".trainer, isPresented: $asksToLeave, titleVisibility: .visible) {
            Button("trainer.leave.summary".trainer) { conversation.finish() }
            Button("trainer.leave.exit".trainer, role: .destructive) { dismiss() }
            Button("trainer.leave.stay".trainer, role: .cancel) {}
        } message: {
            Text("trainer.leave.text".trainer)
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        // One moment later the new bubble has its height.
        Task {
            try? await Task.sleep(nanoseconds: 60_000_000)
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.9)) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private var top: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                TrainerRoundButton(icon: "xmark", label: "common.close".localized) {
                    if conversation.answersDone == 0 { dismiss() } else {
                        conversation.pause()
                        asksToLeave = true
                    }
                }
                .accessibilityIdentifier("trainer.close")
                VStack(spacing: 7) {
                    Text(title)
                        .trainerFont(14, .heavy, most: 1.4)
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    TrainerBars(done: conversation.answersDone, total: SavedConversation.answersTotal, current: conversation.answersDone)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue("trainer.talk.progress".trainer(conversation.answersDone, SavedConversation.answersTotal))
                TrainerRoundButton(icon: conversation.isVoiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                                   label: (conversation.isVoiceOn ? "trainer.talk.voice_on" : "trainer.talk.voice_off").trainer, action: conversation.toggleVoice)
                    .opacity(conversation.hasVoice ? 1 : 0.35)
                    .disabled(!conversation.hasVoice)
                    .accessibilityIdentifier("trainer.voice")
            }
            // The keyboard and very large text need the room for the messages.
            if conversation.phase != .typing, !textSize.isAccessibilitySize {
                TrainerStage(scene: conversation.topic.scene, phase: conversation.phase, spokenText: conversation.spokenText, voice: conversation.voice)
            }
            if conversation.notice != .none { notice }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [.init(color: JourneyVisual.pageBackground, location: 0.82), .init(color: JourneyVisual.pageBackground.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        }
    }

    private var title: String { conversation.topic.job?.title ?? conversation.topic.scene.title(country: conversation.country) }

    /// The person spoke about something real. The trainer is no help in an emergency, and says so.
    private var notice: some View {
        let isEmergency = conversation.notice == .emergency
        return HStack(spacing: 10) {
            Image(systemName: isEmergency ? "phone.fill" : "info.circle.fill").font(.system(size: 16, weight: .bold)).accessibilityHidden(true)
            Text((isEmergency ? "trainer.notice.emergency" : "trainer.notice.advice").trainer)
                .trainerFont(14, .semibold, most: 1.7)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isEmergency, let number = URL(string: "tel:112") {
                Link(destination: number) {
                    Text("trainer.notice.call".trainer).trainerFont(14, .heavy, most: 1.5).foregroundColor(.black)
                        .padding(.horizontal, 14).frame(minHeight: 40).background(Color.white, in: Capsule())
                }
            }
            Button(action: conversation.hideNotice) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .black)).frame(width: 36, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("common.close".localized)
        }
        .foregroundColor(isEmergency ? .white : JourneyVisual.primaryText)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(isEmergency ? Color(red: 0.72, green: 0.13, blue: 0.10) : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .paperworkRises()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.notice")
    }

    private var voiceMissing: some View {
        Label("trainer.voice.missing".trainer, systemImage: "speaker.slash.fill")
            .trainerFont(14, .semibold).foregroundColor(JourneyVisual.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Messages

    @ViewBuilder private func bubble(_ message: TrainerMessage) -> some View {
        if message.role == .partner { partner(message) } else { learner(message) }
    }

    private func partner(_ message: TrainerMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Very large text needs the whole width.
            if !textSize.isAccessibilitySize {
                // Only the middle of the picture: at this size its snowy edges would fill the circle.
                FocusedSceneImage(name: conversation.topic.scene.picture, focusY: 0.5)
                    .frame(width: 104, height: 104)
                    .frame(width: 38, height: 38)
                    .clipShape(Circle())
                    .overlay { Circle().strokeBorder(conversation.speakingID == message.id ? JourneyVisual.lime : JourneyVisual.softBorder, lineWidth: conversation.speakingID == message.id ? 3 : 1) }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message.text)
                        .trainerFont(18, .semibold)
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if translated.contains(message.id) {
                        Text(message.translation)
                            .trainerFont(15)
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .trainerCard(Theme.Colors.card, radius: 20)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("trainer.talk.partner".trainer + ": " + message.text + (translated.contains(message.id) ? ". " + message.translation : ""))
                .accessibilityIdentifier("trainer.partner")
                FlowLayout(spacing: 6) {
                    if conversation.hasVoice {
                        chip("speaker.wave.2.fill", "trainer.talk.replay".trainer) { conversation.read(message, onRequest: true) }
                        chip("tortoise.fill", "trainer.talk.slower".trainer) { conversation.read(message, slowly: true, onRequest: true) }
                    }
                    if !message.translation.isEmpty {
                        chip("character.bubble", "trainer.talk.translate".trainer, isOn: translated.contains(message.id)) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if translated.remove(message.id) == nil { translated.insert(message.id) }
                            }
                        }
                        .accessibilityIdentifier("trainer.translate")
                    }
                }
            }
            Spacer(minLength: 24)
        }
        .paperworkRises()
    }

    private func chip(_ icon: String, _ title: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .trainerFont(13, .bold, most: 1.6)
            .foregroundColor(isOn ? .black : JourneyVisual.secondaryText)
            .padding(.horizontal, 11)
            .frame(minHeight: 32)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
    }

    private func learner(_ message: TrainerMessage) -> some View {
        VStack(alignment: .trailing, spacing: 10) {
            Text(message.text)
                .trainerFont(18, .semibold)
                .foregroundColor(.black)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.leading, 48)
                .accessibilityLabel("trainer.talk.you".trainer + ": " + message.text)
                .accessibilityIdentifier("trainer.you")
            if message.isAnswered {
                TrainerCorrectionCard(message: message, canRepeat: conversation.phase != .sending, canPlay: conversation.hasVoice, play: { conversation.read($0) },
                                      practise: practise, flag: { conversation.flag(message) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .paperworkRises()
    }

    // MARK: Below

    @ViewBuilder private var panel: some View {
        if let practising {
            TrainerSpeakPanel(
                practice: SpeakPractice(sentence: practising.sentence, language: conversation.topic.language, level: conversation.topic.level,
                                        country: conversation.country, listener: conversation.listener, speaker: conversation.speaker),
                doneTitle: "trainer.leave.stay".trainer
            ) { _ in
                self.practising = nil
                // The microphone belongs to the conversation again.
                conversation.connect()
            }
            .id(practising.id)
        } else {
            TrainerTalkPanel(conversation: conversation, openTasks: openTasks) { showsPlus = true }
        }
    }

    private func practise(_ sentence: String) {
        conversation.pause()
        practising = Practice(sentence: sentence)
    }

    private func openTasks() {
        tasks = .round(scene: conversation.topic.scene, level: conversation.topic.level, canListen: !conversation.listenerState.needsTyping, store: .shared)
    }
}

private struct TrainerThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 26, weight: .black))
            .foregroundColor(JourneyVisual.secondaryText)
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
            .padding(.horizontal, 18)
            .frame(height: 46)
            .trainerCard(Theme.Colors.card, radius: 20)
            .padding(.leading, 48)
            .accessibilityLabel("trainer.talk.thinking".trainer)
    }
}
