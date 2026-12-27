import SwiftUI

/// One task per page, a button at the bottom, and nothing red: a mistake here is only something to repeat.
struct TrainerTasksView: View {
    @StateObject private var session: TrainerTaskSession
    private let track: (String, [String: String]) -> Void
    @State private var listener = TrainerDesk.listener()
    @State private var speaker = TrainerDesk.speaker()
    @State private var chosen: String?
    /// Places of the tiles in `options`, in the order they were tapped. A word can be there twice.
    @State private var placed: [Int] = []
    @Environment(\.colorScheme) private var colorScheme
    @State private var confetti = 0
    @StateObject private var voice = TrainerVoice()
    @State private var chime = TrainerChime()
    @State private var isTalking = false
    @State private var isListening = false
    @State private var sparks = 0
    @State private var height: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tiles

    init(session: TrainerTaskSession, track: @escaping (String, [String: String]) -> Void = { _, _ in }) {
        _session = StateObject(wrappedValue: session)
        self.track = track
    }

    var body: some View {
        Group {
            if session.isDone { done } else if let task = session.task {
                VStack(spacing: 0) {
                    if showsCoach { coach(task) }
                    page(task).id(session.index)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .overlay { ConfettiBurst(trigger: confetti).ignoresSafeArea() }
        .safeAreaInset(edge: .top, spacing: 0) { if !session.isDone { top } }
        .onChange(of: session.isDone) { _, isDone in
            guard isDone else { return }
            confetti += 1
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            track("trainer_tasks_done", ["right": "\(session.right)", "tasks": "\(session.tasks.count)"])
        }
        .background { Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
        .onAppear {
            speaker.onWord = { [voice] word in
                voice.hear(word)
                isTalking = word != nil
            }
        }
        .onDisappear {
            speaker.stop()
            listener.cancel()
            chime.stop()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.tasks")
    }

    /// Small phones and large texts need the room for the task.
    private var showsCoach: Bool { height >= 640 && !textSize.isAccessibilitySize && TrainerCoachCard.art != nil }

    private func coach(_ task: TrainerTask) -> some View {
        let says = session.result.flatMap { result in
            task.language == "de" && result != .possible ? TrainerCoachCard.praise(result == .right ? session.right - 1 : session.index, isRight: result == .right) : nil
        }
        return TrainerCoachCard(voice: voice, mood: isListening ? .listening : isTalking ? .speaking : session.result == .right ? .done : .waiting,
                                says: says, streak: session.streak, sparks: sparks, height: min(172, height * 0.23))
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .frame(maxWidth: 640)
    }

    private var top: some View {
        HStack(spacing: 14) {
            TrainerRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }.accessibilityIdentifier("trainer.tasks.close")
            TrainerBars(done: session.index, total: session.tasks.count, current: session.index)
                .accessibilityHidden(false)
                .accessibilityElement()
                .accessibilityLabel("trainer.task.progress".trainer(session.index + 1, session.tasks.count))
            Button("trainer.task.skip".trainer, action: next)
                .trainerFont(15, .bold, most: 1.4)
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(minWidth: 46, minHeight: 46)
                .contentShape(Rectangle())
                .opacity(session.result == nil ? 1 : 0)
                .disabled(session.result != nil)
                .accessibilityIdentifier("trainer.task.skip")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .top))
    }

    private func page(_ task: TrainerTask) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("trainer.task.\(task.kind.rawValue)".trainer).trainerFont(15, .bold).foregroundColor(JourneyVisual.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                        TrainerLanguageTag(language: task.language)
                    }
                    if task.kind == .speak { Text(task.german).trainerHeading(30).foregroundColor(JourneyVisual.primaryText) }
                    if !task.prompt.isEmpty {
                        if task.kind == .speak {
                            Text(task.prompt).trainerFont(18).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(task.prompt).trainerHeading(26).foregroundColor(JourneyVisual.primaryText)
                        }
                    }
                }
                switch task.kind {
                case .quiz: quiz(task)
                case .gap: gap(task)
                case .order: order(task)
                case .speak: EmptyView()
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 18)
            .padding(.bottom, 24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom(task) }
        .paperworkSlidesIn(0)
    }

    // MARK: The four tasks

    private func quiz(_ task: TrainerTask) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(task.options.enumerated()), id: \.offset) { index, option in
                choice(option, in: task) {
                    Text(option)
                        .trainerFont(18, .bold)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 18)
                }
                .accessibilityIdentifier("trainer.option.\(index)")
            }
        }
    }

    private func gap(_ task: TrainerTask) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            let parts = task.gapParts
            FlowLayout(spacing: 7) {
                words(parts.before)
                HStack(spacing: 0) {
                    let filled = session.result == nil ? nil : task.answer
                    Text(filled ?? task.options.max { $0.count < $1.count } ?? "")
                        .trainerFont(24, .heavy, most: 1.7)
                        .foregroundColor(.clear)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        // The right word flies from its button into the sentence.
                        .overlay {
                            if let filled {
                                Text(filled).trainerFont(24, .heavy, most: 1.7).foregroundColor(.black)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .matchedGeometryEffect(id: "gap", in: tiles, properties: .position)
                            }
                        }
                        .overlay {
                            if filled == nil {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(JourneyVisual.secondaryText.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            }
                        }
                    // A full stop or a comma belongs to the word before it.
                    Text(String(parts.after.prefix { !$0.isWhitespace })).trainerFont(24, .heavy, most: 1.7)
                }
                words(String(parts.after.drop { !$0.isWhitespace }))
            }
            .foregroundColor(JourneyVisual.primaryText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(session.result == nil ? parts.before + " … " + parts.after : task.german)
            FlowLayout(spacing: 10) {
                ForEach(Array(task.options.enumerated()), id: \.offset) { index, option in
                    choice(option, in: task, radius: 26) {
                        Text(option).trainerFont(19, .bold, most: 1.8).padding(.horizontal, 22).padding(.vertical, 13)
                    }
                    .background { if session.result == nil, option == task.answer, !reduceMotion { Color.clear.matchedGeometryEffect(id: "gap", in: tiles, properties: .position) } }
                    .accessibilityIdentifier("trainer.option.\(index)")
                }
            }
        }
    }

    private func words(_ text: String) -> some View {
        ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
            Text(String(word)).trainerFont(24, .heavy, most: 1.7).padding(.vertical, 4)
        }
    }

    private func choice(_ option: String, in task: TrainerTask, radius: CGFloat = 20, @ViewBuilder label: () -> some View) -> some View {
        let isOver = session.result != nil
        let isRight = isOver && option == task.answer
        let isChosen = chosen == option
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button {
            chosen = option
            finish(task.check(option), task)
        } label: {
            label()
                .foregroundColor(isRight ? .black : JourneyVisual.primaryText)
                .background(isRight ? JourneyVisual.lime : Theme.Colors.card, in: shape)
                .background(JourneyVisual.pageBackground, in: shape)
                .overlay { shape.strokeBorder(isRight ? .clear : isChosen ? JourneyVisual.primaryText.opacity(0.55) : JourneyVisual.softBorder, lineWidth: isChosen ? 2 : 1.5) }
                .opacity(isOver && !isRight && !isChosen ? 0.45 : 1)
                .contentShape(shape)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .disabled(isOver)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func order(_ task: TrainerTask) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            FlowLayout(spacing: 8) {
                ForEach(placed, id: \.self) { index in
                    tile(task.options[index], isPlaced: true) { placed.removeAll { $0 == index } }
                        .matchedGeometryEffect(id: index, in: tiles, isSource: !reduceMotion)
                }
                if !placed.isEmpty { Text(task.endMark).trainerFont(24, .heavy, most: 1.6).foregroundColor(JourneyVisual.primaryText).padding(.vertical, 8) }
            }
            .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
            .padding(16)
            .overlay {
                if placed.isEmpty { Text("trainer.task.order.hint".trainer).trainerFont(16, .semibold).foregroundColor(JourneyVisual.secondaryText).padding(20) }
            }
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(session.result == .right ? JourneyVisual.lime.opacity(0.22) : JourneyVisual.softSurface)
            }
            FlowLayout(spacing: 8) {
                ForEach(Array(task.options.enumerated()), id: \.offset) { index, word in
                    if placed.contains(index) {
                        // The empty place stays, so that the other tiles do not jump.
                        tileLabel(word).hidden()
                    } else {
                        tile(word, isPlaced: false) { placed.append(index) }
                            .matchedGeometryEffect(id: index, in: tiles, isSource: !reduceMotion)
                            .accessibilityIdentifier("trainer.tile.\(word)")
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: placed)
    }

    private func tile(_ word: String, isPlaced: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            tileLabel(word)
                .foregroundColor(JourneyVisual.primaryText)
                .trainerCard(Theme.Colors.card, radius: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .disabled(session.result != nil)
    }

    private func tileLabel(_ word: String) -> some View { Text(word).trainerFont(19, .bold, most: 1.8).padding(.horizontal, 15).padding(.vertical, 11) }

    // MARK: Bottom

    @ViewBuilder private func bottom(_ task: TrainerTask) -> some View {
        if task.kind == .speak {
            TrainerSpeakPanel(
                practice: SpeakPractice(sentence: task.german, language: task.language, level: .a1, country: TrainerLauncher.country, listener: listener, speaker: speaker),
                showsSentence: false, doneTitle: "trainer.task.next".trainer, onPhase: { phase in
                    isListening = phase == .listening
                    if case .result(let match) = phase, match.isGood { cheer(session.streak + 1) }
                }
            ) { match in
                isListening = false
                if let match { session.answer(match.isGood ? .right : .wrong) }
                next()
            }
        } else if let result = session.result {
            answer(result, task)
        } else if task.kind == .order {
            Button { finish(task.check(order: placed.map { task.options[$0] }), task) } label: { TrainerButtonLabel(title: "trainer.task.check".trainer) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .disabled(placed.count < task.options.count)
                .opacity(placed.count < task.options.count ? 0.4 : 1)
                .accessibilityIdentifier("trainer.task.check")
                .modifier(TrainerBottomButtons())
        }
    }

    private func answer(_ result: TrainerTask.Result, _ task: TrainerTask) -> some View {
        let isRight = result == .right
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text((isRight ? "trainer.task.right" : result == .possible ? "trainer.task.possible" : "trainer.task.almost").trainer)
                        .trainerFont(isRight ? 20 : 15, isRight ? .heavy : .bold, most: 1.6)
                        .foregroundColor(isRight ? .black : JourneyVisual.secondaryText)
                    Text(task.german)
                        .trainerFont(isRight ? 16 : 20, isRight ? .semibold : .heavy, most: 1.7)
                        .foregroundColor(isRight ? .black : JourneyVisual.primaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("trainer.task.result")
                if speaker.hasVoice(language: task.language) {
                    TrainerSpeakerButton(sentence: task.german) { play(task) }
                        .environment(\.colorScheme, .light)
                        .overlay { if isRight { Circle().strokeBorder(.black, lineWidth: 2).frame(width: 38, height: 38).allowsHitTesting(false) } }
                }
            }
            Button(action: next) { TrainerButtonLabel(title: "trainer.task.next".trainer, look: .black) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("trainer.task.next")
                // The black button on lime stays black in the dark, too.
                .environment(\.colorScheme, isRight ? .light : colorScheme)
        }
        .padding(.horizontal, Editorial.pagePadding)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
                .fill(isRight ? JourneyVisual.lime : JourneyVisual.softSurface)
                .background(JourneyVisual.pageBackground, in: UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous))
                .ignoresSafeArea(edges: .bottom)
        }
        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
    }

    private func finish(_ result: TrainerTask.Result, _ task: TrainerTask) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.84)) { session.answer(result) }
        if result == .right {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            cheer(session.streak)
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        // The right sentence in the ear is half of the exercise.
        if !UIAccessibility.isVoiceOverRunning, !TrainerStore.shared.progress.isVoiceOff {
            Task {
                // First the note, then the voice.
                if result == .right { try? await Task.sleep(for: .milliseconds(420)) }
                if session.task?.id == task.id, session.result != nil { play(task) }
            }
        }
    }

    /// Sparks and a note that climbs with every right answer in a row.
    private func cheer(_ streak: Int) {
        sparks += 1
        guard !UIAccessibility.isVoiceOverRunning, !TrainerStore.shared.progress.isVoiceOff else { return }
        chime.play(min(streak, SavedConversation.answersTotal) - 1, volume: 0.5)
    }

    private func play(_ task: TrainerTask) {
        speaker.stop()
        Task { await speaker.speak(task.german, language: task.language, country: TrainerLauncher.country, pace: .level(.a2)) }
    }

    private func next() {
        speaker.stop()
        chosen = nil
        placed = []
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { session.next() }
    }

    // MARK: The end

    private var done: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 20) {
                    ZStack {
                        Circle().fill(JourneyVisual.lime).frame(width: 190, height: 190).paperworkPops()
                        PaperworkMascot(pose: .celebrate, size: 200).paperworkPops(after: 0.12)
                    }
                    .padding(.top, 72)
                    Text("trainer.task.done.title".trainer).trainerHeading(42).foregroundColor(JourneyVisual.primaryText)
                    if session.counted > 0 {
                        Text("trainer.task.done.text".trainer(session.right, session.counted))
                            .trainerFont(18, .semibold).foregroundColor(JourneyVisual.secondaryText).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    TrainerWeek(days: TrainerStore.shared.week).padding(.top, 14)
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 24)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button { dismiss() } label: { TrainerButtonLabel(title: "common.done".localized) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("trainer.tasks.done")
                .modifier(TrainerBottomButtons())
        }
    }
}
