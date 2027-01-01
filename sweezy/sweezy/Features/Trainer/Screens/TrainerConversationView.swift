import SwiftUI

/// The conversation on its own screen, so that nothing else can be tapped by accident.
/// The partner sits on the stage at the top, the messages lie on a sheet in front, the black panel is below.
struct TrainerConversationView: View {
    @StateObject private var conversation: TrainerConversation
    @StateObject private var care = TrainerStageCare()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appContainer: AppContainer
    @State private var translated: Set<UUID> = []
    @State private var practising: Practice?
    @State private var practicePhase = SpeakPractice.Phase.ready
    @State private var asksToLeave = false
    @State private var showsPlus = false
    @State private var tasks: TrainerTaskSession?
    @State private var pick: TrainerWordPick?
    @AppStorage("trainer.word.known") private var knowsWords = false

    // The stage
    private let stageSet: TrainerSet
    private let isFirstInScene: Bool
    @State private var actor: TrainerActor
    @State private var chime = TrainerChime()
    @State private var screen = Screen()
    @State private var panelHeight: CGFloat = 180
    @State private var stageSize = TrainerStageSize.full
    @State private var hasScrolledUp = false
    @State private var isAtEnd = true
    @State private var lit: Int
    @State private var swells = false
    @State private var isBusy = false
    @State private var spark: Spark?
    @State private var answerFrame = CGRect.zero
    @State private var freshAnswer: UUID?
    @State private var flight: Flight?
    @State private var circle: CGRect?

    private struct Practice: Identifiable {
        let id = UUID()
        let sentence: String
    }

    private struct Screen: Equatable {
        var size = CGSize.zero
        var top: CGFloat = 0
        var bottom: CGFloat = 0
    }

    private struct Spark: Identifiable {
        let id = UUID()
        let from: CGPoint
        let to: CGPoint
        let answers: Int
        let cue: TrainerAnswerCue
    }

    private struct Flight {
        let from: CGRect
        let turn: Double
    }

    init(conversation: TrainerConversation) {
        _conversation = StateObject(wrappedValue: conversation)
        let topic = conversation.topic
        stageSet = TrainerSet(scene: topic.scene, gender: conversation.speaker.gender(language: topic.language, country: conversation.country))
        let isFirst = conversation.isFirstInScene
        isFirstInScene = isFirst
        var isStill = false
        #if DEBUG
        isStill = TrainerScript.requested != nil && TrainerScript.requested?.mode != .long
        #endif
        _actor = State(initialValue: TrainerActor(scene: topic.scene, language: topic.language, pace: Double(SpeechPace.level(topic.level).factor),
                                                  isFirstInScene: isFirst, isStill: isStill))
        _lit = State(initialValue: conversation.answersDone)
    }

    var body: some View {
        ZStack {
            if conversation.summaryState == .none { talk.transition(.opacity) } else {
                TrainerSummaryView(conversation: conversation, gift: conversation.earnsGift ? stageSet : nil, isGiftHere: flight == nil,
                                   giftPlace: { circle = $0 }) { dismiss() }
                    .transition(reduceMotion || conversation.earnsGift ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            if let flight {
                TrainerGiftFlight(set: stageSet, lit: lit, from: flight.from, turn: flight.turn, to: circle, landed: land).ignoresSafeArea()
                    .transition(.identity)
            }
        }
        .animation(reduceMotion ? nil : conversation.earnsGift ? .easeInOut(duration: 0.35) : .spring(response: 0.5, dampingFraction: 0.86),
                   value: conversation.summaryState == .none)
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .onAppear { conversation.open() }
        .onDisappear {
            conversation.close()
            chime.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            conversation.pause()
            chime.stop()
        }
        // The phone must not go dark while somebody is thinking about an answer.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .fullScreenCover(isPresented: $showsPlus) { SubscriptionView(source: .trainer) }
        .background { Color.clear.fullScreenCover(item: $tasks) { TrainerTasksView(session: $0) } }
        .background {
            Color.clear.sheet(item: $pick) { pick in
                TrainerWordCard(pick: pick, canPlay: conversation.hasVoice) { conversation.read($0) }
                    .presentationDetents([.height(390), .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: The page

    private var talk: some View {
        ZStack(alignment: .top) {
            stage.ignoresSafeArea()
            sheet.padding(.top, max(layout.height - screen.top - (layout.size == .strip ? 0 : TrainerStageLayout.overlap), 0))
            buttons.ignoresSafeArea()
            if let spark {
                TrainerSpark(from: spark.from, to: spark.to) { light(spark.answers, spark.cue) }.id(spark.id).ignoresSafeArea()
            }
        }
        .background {
            // The keyboard must not count as the edge of the screen.
            GeometryReader { page in
                let now = Screen(size: CGSize(width: page.size.width, height: page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom),
                                 top: page.safeAreaInsets.top, bottom: page.safeAreaInsets.bottom)
                Color.clear.onChange(of: now, initial: true) { _, now in screen = now }
            }
            .ignoresSafeArea(.keyboard)
        }
        .modifier(StageEvents(conversation: conversation, actor: actor, mood: mood, isBusy: $isBusy))
        .onChange(of: input, initial: true) { old, new in
            let size = TrainerStageLayout.size(new, now: stageSize)
            guard size != stageSize else { return }
            // The first size is simply there.
            withAnimation(reduceMotion || old.screen == .zero || old == new ? nil : .spring(response: 0.42, dampingFraction: 0.88)) { stageSize = size }
        }
        .onChange(of: motion, initial: true) { _, motion in actor.motion = motion }
        .onChange(of: conversation.notice, initial: true) { _, notice in actor.allowsSmile = notice == .none }
        .onChange(of: conversation.answersDone) { old, new in if new > old { answered(new) } }
        .onChange(of: conversation.speakingID) { _, id in if id != nil { chime.fade() } }
        .onChange(of: isMicrophoneOpen) { _, isOpen in if isOpen { chime.stop() } }
        .onChange(of: mood) { _, mood in if mood == .done { offerGift() } }
        .confirmationDialog("trainer.leave.title".trainer, isPresented: $asksToLeave, titleVisibility: .visible) {
            Button("trainer.leave.summary".trainer, action: finish)
            Button("trainer.leave.exit".trainer, role: .destructive) { dismiss() }
            Button("trainer.leave.stay".trainer, role: .cancel) {}
        } message: {
            Text("trainer.leave.text".trainer)
        }
    }

    // MARK: The stage

    private var isMicrophoneOpen: Bool { conversation.phase == .listening || (practising != nil && practicePhase == .listening) }
    private var motion: TrainerStageMotion { care.motion(reducesMotion: reduceMotion) }

    private var mood: TrainerStageMood {
        .of(phase: conversation.phase, isSpeaking: conversation.speakingID != nil, isInBeat: conversation.isInBeat, isHolding: conversation.heldID != nil,
            isDone: conversation.saved.isDone, isMicrophoneOpen: isMicrophoneOpen, isPractising: practising != nil, hasAnswers: conversation.answersDone > 0)
    }

    private var input: TrainerStageInput {
        TrainerStageInput(
            screen: screen.size, safeTop: screen.top, safeBottom: screen.bottom, panel: panelHeight, phase: conversation.phase, hasArt: stageSet.art != nil,
            headX: stageSet.art.map { $0.rig.head.x + $0.rig.head.width / 2 } ?? 0.5,
            isLargeText: textSize.isAccessibilitySize, answersByKeyboard: conversation.answersByKeyboard,
            hasCorrection: conversation.saved.answers.last.map { $0.correction != nil && !$0.isFlagged } ?? false,
            hasNotice: conversation.notice != .none, isPractising: practising != nil, hasScrolledUp: hasScrolledUp
        )
    }

    private var layout: TrainerStageLayout { TrainerStageLayout(input, size: stageSize) }

    private var stage: some View {
        let isRunning: Bool = motion.runs(isActive: scenePhase == .active, isCovered: showsPlus || tasks != nil || pick != nil, mood: mood,
                                          isSpeaking: conversation.speakingID != nil, isBusy: isBusy)
        let isOffered: Bool = mood == .done && conversation.saved.isDone && conversation.earnsGift
        let skip: (() -> Void)? = conversation.heldID == nil ? nil : { conversation.skipBeat() }
        return TrainerStage(
            set: stageSet, layout: layout, safeTop: screen.top, actor: actor, isRunning: isRunning, steams: isRunning && motion == .full && !actor.isStill,
            mood: mood, isFirstInScene: isFirstInScene,
            title: title, answersDone: conversation.answersDone, lit: lit, swells: swells, isOffered: isOffered, showsGift: flight == nil,
            showsFace: showsFace, skip: skip
        )
        .frame(maxHeight: CGFloat.infinity, alignment: Alignment.top)
    }

    /// The largest texts need the whole line.
    private var showsFace: Bool { textSize < DynamicTypeSize.accessibility3 }

    private var buttons: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            TrainerRoundButton(icon: "xmark", label: "common.close".localized) {
                if conversation.answersDone == 0 { dismiss() } else {
                    conversation.pause()
                    asksToLeave = true
                }
            }
            .accessibilityIdentifier("trainer.close")
            .place(layout.close)
            TrainerRoundButton(icon: conversation.isVoiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                               label: (conversation.isVoiceOn ? "trainer.talk.voice_on" : "trainer.talk.voice_off").trainer) {
                conversation.toggleVoice()
                if !conversation.isVoiceOn { chime.stop() }
            }
            .opacity(conversation.hasVoice ? 1 : 0.35)
            .disabled(!conversation.hasVoice)
            .accessibilityIdentifier("trainer.voice")
            .place(layout.voice)
        }
    }

    // MARK: An answer has been checked

    private func answered(_ answers: Int) {
        guard let answer = conversation.saved.answers.last else { return }
        freshAnswer = answer.id
        let cue = TrainerAnswerCue.of(hasCorrection: answer.correction != nil, hasNotice: conversation.notice != .none, motion: motion,
                                      isVoiceOn: conversation.isVoiceOn, isVoiceOverOn: UIAccessibility.isVoiceOverRunning, isMicrophoneOpen: isMicrophoneOpen)
        guard cue.flies, answerFrame != .zero else { return light(answers, cue) }
        let gift = layout.gift
        spark = Spark(from: CGPoint(x: answerFrame.maxX - 24, y: max(answerFrame.midY, layout.height)), to: CGPoint(x: gift.midX, y: gift.midY), answers: answers, cue: cue)
    }

    private func light(_ answers: Int, _ cue: TrainerAnswerCue) {
        spark = nil
        lit = max(lit, answers)
        // Somebody may have opened the microphone while the spark was in the air.
        guard !isMicrophoneOpen else { return }
        if let note = cue.note { chime.play(answers - 1, volume: note) }
        if let tap = cue.tap { chime.tap(tap) }
        guard cue.flies else { return }
        swells = true
        Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            swells = false
        }
    }

    /// The goodbye is over: the last segments light up, one after the other.
    private func offerGift() {
        guard conversation.saved.isDone, conversation.earnsGift, lit < SavedConversation.answersTotal else { return }
        Task {
            while lit < SavedConversation.answersTotal, conversation.summaryState == .none {
                lit += 1
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
    }

    /// From five answers on the object goes along.
    private func finish() {
        guard flight == nil else { return }
        let from = layout.gift, turn = mood == .done && conversation.saved.isDone && conversation.earnsGift ? 8.0 : 0
        guard conversation.earnsGift else { return conversation.finish() }
        if conversation.isVoiceOn, !UIAccessibility.isVoiceOverRunning, conversation.notice == .none {
            chime.playTune(conversation.saved.answers.map { $0.correction == nil ? 0.55 : 0.3 })
        }
        if motion != .still, stageSize != .strip || showsFace {
            // It leaves the desk before the page changes. A page on its way out would keep a second one.
            flight = Flight(from: from, turn: turn)
            Task {
                try? await Task.sleep(nanoseconds: 35_000_000)
                conversation.finish()
            }
        } else {
            conversation.finish()
        }
    }

    private func land() {
        flight = nil
        chime.tap(0.6)
    }

    // MARK: The sheet

    private var sheet: some View {
        VStack(spacing: 0) {
            if conversation.notice != .none { notice.padding(.horizontal, 16).padding(.top, 14).frame(maxWidth: 640) }
            messages
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TrainerSheetShape(radius: corner).fill(JourneyVisual.pageBackground).ignoresSafeArea(edges: .bottom) }
        .clipShape(TrainerSheetShape(radius: corner))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            panel.onGeometryChange(for: CGFloat.self, of: \.size.height) { panelHeight = $0.rounded() }
        }
    }

    private var corner: CGFloat { layout.size == .strip ? 0 : 28 }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if layout.size != .strip {
                        Text(title).trainerFont(14, .heavy).foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                    }
                    if !conversation.hasVoice { voiceMissing }
                    ForEach(conversation.messages.filter { $0.id != conversation.heldID }) { message in
                        bubble(message).id(message.id)
                    }
                    if conversation.phase == .sending { TrainerThinkingDots().id("thinking") }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 12)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: Bool.self) { page in
                let end = page.contentSize.height + page.contentInsets.bottom
                return min(end - page.visibleRect.maxY, end - page.contentOffset.y - page.containerSize.height) <= 24
            } action: { _, isAtEnd in
                self.isAtEnd = isAtEnd
                if isAtEnd { hasScrolledUp = false }
            }
            .onScrollPhaseChange { old, new in
                // The stage changes only when the finger has let go and the page has come to rest.
                if new == .idle, old == .interacting || old == .decelerating { hasScrolledUp = !isAtEnd }
            }
            .onChange(of: conversation.heldID) { _, _ in follow(proxy) }
            .onChange(of: conversation.messages.count) { _, _ in follow(proxy) }
            .onChange(of: conversation.phase) { _, phase in
                if phase == .sending { hasScrolledUp = false }
                follow(proxy)
            }
            .onChange(of: panelHeight) { _, _ in follow(proxy) }
            .onChange(of: stageSize) { _, _ in follow(proxy) }
            // A notice above the list grows step by step and takes room from it.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in follow(proxy) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in follow(proxy) }
        }
    }

    /// First the correction, from its beginning. The next question comes into view when it is there.
    private func follow(_ proxy: ScrollViewProxy) {
        guard !hasScrolledUp else { return }
        // One moment later the new bubble has its height.
        Task {
            try? await Task.sleep(nanoseconds: 60_000_000)
            let isReading = conversation.heldID != nil || (!conversation.isVoiceOn && conversation.phase == .ready)
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.9)) {
                if isReading, let answer = conversation.saved.answers.last, answer.correction != nil {
                    proxy.scrollTo(Self.fixID(answer), anchor: .top)
                } else {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
        }
    }

    private static func fixID(_ message: TrainerMessage) -> String { "fix-\(message.id)" }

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
        let isSpoken = conversation.speakingID == message.id
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if isSpoken { SpokenBubbleText(text: message.text, voice: conversation.voice) } else if hasTwoLanguages { TrainerTapText(text: message.text) { look(at: $0, in: message) } }
                    else { Text(message.text) }
                }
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
            // It points at the partner who is saying it.
            .overlay(alignment: .topLeading) {
                if isSpoken { TrainerBubbleTail().fill(JourneyVisual.lime).frame(width: 20, height: 9).offset(x: 26, y: -8).transition(.opacity) }
            }
            .overlay { if isSpoken { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(JourneyVisual.lime, lineWidth: 2) } }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("trainer.talk.partner".trainer + ": " + message.text + (translated.contains(message.id) ? ". " + message.translation : ""))
            .accessibilityIdentifier("trainer.partner")
            .padding(.trailing, 24)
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
            if hasTwoLanguages, !knowsWords, message.id == conversation.messages.first?.id {
                Label("trainer.word.hint".trainer, systemImage: "hand.tap.fill")
                    .trainerFont(13, .semibold, most: 1.6)
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                // The spark starts here.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    if message.id == conversation.messages.last(where: { $0.role == .learner })?.id { answerFrame = frame }
                }
            if message.isAnswered {
                TrainerCorrectionCard(message: message, canRepeat: conversation.phase != .sending, canPlay: conversation.hasVoice,
                                      isFresh: freshAnswer == message.id, play: { conversation.read($0) },
                                      practise: practise, flag: { conversation.flag(message) })
                    .id(Self.fixID(message))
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
                doneTitle: "trainer.leave.stay".trainer, onPhase: { practicePhase = $0 }
            ) { _ in
                self.practising = nil
                practicePhase = .ready
                // The microphone belongs to the conversation again.
                conversation.connect()
            }
            .id(practising.id)
        } else {
            TrainerTalkPanel(conversation: conversation, finish: finish, openTasks: openTasks) { showsPlus = true }
        }
    }

    /// In the German app a German word has no other meaning to show.
    private var hasTwoLanguages: Bool { conversation.topic.language != AppLanguage.current.rawValue }

    private func look(at word: String, in message: TrainerMessage) {
        guard conversation.phase != .sending, !isMicrophoneOpen else { return }
        conversation.pause()
        knowsWords = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        pick = TrainerWordPick(word: word, sentence: message.text, sentenceMeaning: message.translation, language: conversation.topic.language)
        if conversation.isVoiceOn, !UIAccessibility.isVoiceOverRunning { conversation.read(word) }
    }

    private func practise(_ sentence: String) {
        conversation.pause()
        practicePhase = .ready
        practising = Practice(sentence: sentence)
    }

    private func openTasks() {
        tasks = .round(scene: conversation.topic.scene, level: conversation.topic.level, canListen: !conversation.listenerState.needsTyping, store: .shared)
    }
}

/// Tells the actor what happens in the conversation. The page itself is not drawn again for it.
private struct StageEvents: ViewModifier {
    let conversation: TrainerConversation
    let actor: TrainerActor
    let mood: TrainerStageMood
    @Binding var isBusy: Bool
    @State private var ear = Ear()

    /// Not a value of the view: it changes 20 times a second, and nothing has to be drawn for it.
    @MainActor private final class Ear { var nod = TrainerNod() }

    private var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    func body(content: Content) -> some View {
        content
            .onChange(of: mood, initial: true) { _, mood in
                actor.set(mood, at: now)
                ear.nod.reset()
                react()
            }
            .onReceive(conversation.voice.$word) { word in
                if let word {
                    actor.send(.word(word), at: now)
                } else {
                    actor.send(.silence, at: now)
                }
            }
            .onReceive(conversation.voice.$isDeaf) { if $0 { actor.send(.deafVoice, at: now) } }
            .onReceive(conversation.$live) { live in
                guard mood == .listening else { return }
                ear.nod.hear(text: live.settled + live.open, at: now)
                actor.send(.heard, at: now)
            }
            .onReceive(conversation.meter.$levels) { levels in
                guard mood == .listening, let level = levels.last else { return }
                ear.nod.hear(level: level, at: now)
                if ear.nod.isDue(at: now) { actor.send(.nod, at: now) }
            }
            .onChange(of: conversation.answersDone) { _, _ in
                actor.send(.nod, at: now)
                react()
            }
            .onChange(of: conversation.note) { _, note in
                guard note == .nothingHeard || note == .noisy else { return }
                actor.send(.puzzled, at: now)
                react()
            }
            .task(id: mood) {
                guard mood == .waiting else { return }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                actor.send(.encourage, at: now)
                react()
            }
    }

    /// With Low Power Mode the picture runs only for these two seconds.
    private func react() {
        isBusy = true
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            isBusy = false
        }
    }
}

/// Round at the top. Below it goes on, so that messages can be seen behind the round corners of the panel.
struct TrainerSheetShape: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var rect = rect
        rect.size.height += 60
        return UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous).path(in: rect)
    }
}

private struct TrainerBubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: CGPoint(x: rect.midX - 3, y: rect.maxY - 1))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX + 3, y: rect.maxY - 1))
            path.closeSubpath()
        }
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
            .accessibilityLabel("trainer.talk.thinking".trainer)
    }
}
