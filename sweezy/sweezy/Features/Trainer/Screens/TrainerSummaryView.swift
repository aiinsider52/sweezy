import SwiftUI

/// What the conversation has brought. The numbers and the corrections come from the phone, so there is always something to see.
struct TrainerSummaryView: View {
    @ObservedObject var conversation: TrainerConversation
    /// The object from the desk, for everybody who gave at least five answers.
    var gift: TrainerSet?
    /// It has landed, or it never flew.
    var isGiftHere = true
    var giftPlace: (CGRect) -> Void = { _ in }
    let close: () -> Void
    @ObservedObject private var store = TrainerStore.shared
    @State private var tasks: TrainerTaskSession?
    @State private var confetti = 0
    @State private var showsVoiceHint = false

    private var saved: SavedConversation { conversation.saved }
    private var play: ((String) -> Void)? { conversation.hasVoice ? { conversation.read($0) } : nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                TrainerSummaryHeader(saved: saved, gift: gift, isGiftHere: isGiftHere, giftPlace: giftPlace)
                switch conversation.summaryState {
                case .none, .loading: loading
                case .failed: failed
                case .ready: EmptyView()
                }
                TrainerSummaryBody(saved: saved, play: play, remove: conversation.remove)
                if showsVoiceHint { voiceHint }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        // A place of its own: the page goes away under it and the button never covers a line.
        .safeAreaInset(edge: .top, spacing: 0) {
            TrainerRoundButton(icon: "xmark", label: "common.close".localized, action: close)
                .accessibilityIdentifier("trainer.summary.close")
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    VStack(spacing: 0) {
                        JourneyVisual.pageBackground
                        LinearGradient(colors: [JourneyVisual.pageBackground, JourneyVisual.pageBackground.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 14)
                    }
                    .ignoresSafeArea(edges: .top)
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .overlay { ConfettiBurst(trigger: confetti).ignoresSafeArea() }
        .background { Color.clear.fullScreenCover(item: $tasks) { TrainerTasksView(session: $0) } }
        .onAppear {
            if isGiftHere { celebrate() }
            showsVoiceHint = !store.progress.hasSeenVoiceHint && conversation.speaker.hasOnlyBasicVoice(language: conversation.topic.language)
            if showsVoiceHint { store.markVoiceHintSeen() }
        }
        .onChange(of: isGiftHere) { _, isHere in if isHere { celebrate() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.summary")
    }

    /// The usual confetti belongs to the tabs, which lie under this page.
    private func celebrate() {
        guard saved.isDone, conversation.earnsGift else { return }
        confetti += 1
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private var loading: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text("trainer.summary.loading".trainer).trainerFont(16, .semibold).foregroundColor(JourneyVisual.secondaryText)
        }
        .frame(maxWidth: .infinity, minHeight: 60)
        .accessibilityElement(children: .combine)
    }

    private var failed: some View {
        VStack(spacing: 14) {
            Text("trainer.summary.failed".trainer).trainerFont(16, .semibold).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.center)
            Button(action: conversation.loadSummary) { TrainerButtonLabel(title: "trainer.error.retry".trainer, icon: "arrow.clockwise", look: .plain) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("trainer.summary.retry")
        }
        .padding(18)
        .trainerCard()
    }

    /// Shown once. Nobody has to have a better voice.
    private var voiceHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.system(size: 17, weight: .bold)).foregroundColor(JourneyVisual.primaryText).accessibilityHidden(true)
            Text("trainer.voice.better".trainer).trainerFont(14, .semibold).foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .trainerCard(JourneyVisual.softSurface, radius: 18, border: false)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Button {
                Task {
                    let canListen = await TrainerDesk.canListen(language: "de", country: conversation.country, isOnline: true)
                    tasks = .round(scene: saved.topic.scene, level: saved.topic.level, canListen: canListen, store: store)
                }
            } label: { TrainerButtonLabel(title: (saved.corrections.isEmpty ? "trainer.quota.do_tasks" : "trainer.summary.tasks").trainer) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .disabled(conversation.summaryState == .loading)
                .opacity(conversation.summaryState == .loading ? 0.45 : 1)
                .accessibilityIdentifier("trainer.summary.tasks")
            Button(action: close) {
                Text("trainer.summary.again".trainer).trainerFont(16, .bold, most: 1.5).foregroundColor(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityIdentifier("trainer.summary.again")
        }
        .modifier(TrainerBottomButtons())
    }
}

/// Buttons that stay at the bottom while the page runs out under them.
struct TrainerBottomButtons: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 22)
            .padding(.bottom, 6)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background {
                // The fade ends above the first line, however tall the buttons are.
                VStack(spacing: 0) {
                    LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                    JourneyVisual.pageBackground
                }
                .ignoresSafeArea(edges: .bottom)
            }
    }
}

/// Mascot or the object from the desk, and three numbers.
struct TrainerSummaryHeader: View {
    static let circle: CGFloat = 148
    let saved: SavedConversation
    var gift: TrainerSet?
    var isGiftHere = true
    var giftPlace: (CGRect) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 18) {
            if let gift {
                TrainerGift(set: gift, size: Self.circle, lit: saved.isDone ? SavedConversation.answersTotal : saved.answers.count)
                    .opacity(isGiftHere ? 1 : 0)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { giftPlace($0) }
            } else {
                ZStack {
                    Circle().fill(JourneyVisual.lime).frame(width: Self.circle, height: Self.circle).paperworkPops()
                    PaperworkMascot(pose: .celebrate, size: 156).paperworkPops(after: 0.12)
                }
            }
            Text("trainer.summary.title".trainer).trainerHeading(30).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 10) {
                number(saved.answers.count, "trainer.summary.answers".trainer, order: 0)
                number(saved.cleanAnswers, "trainer.summary.clean".trainer, order: 1)
                number(saved.minutes, "trainer.summary.minutes".trainer, order: 2)
            }
            if let score = saved.summary?.interviewScore {
                HStack(spacing: 16) {
                    JourneyProgressRing(done: score, total: 100, size: 72, lineWidth: 8)
                    Text("trainer.summary.score".trainer).trainerFont(18, .heavy, most: 1.6).foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(18)
                .trainerCard()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("trainer.summary.score".trainer)
                .accessibilityValue("\(score) / 100")
            }
        }
    }

    private func number(_ value: Int, _ title: String, order: Int) -> some View {
        VStack(spacing: 4) {
            PaperworkGrowing(after: 0.25 + Double(order) * 0.1) { PaperworkCounter(value: Double(value) * $0) }
                .trainerFont(34, .black, most: 1.35)
                .foregroundColor(JourneyVisual.primaryText)
            Text(title)
                .trainerFont(13, .semibold, most: 1.5)
                .foregroundColor(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .trainerCard(JourneyVisual.softSurface, radius: 20, border: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
    }
}

/// The text of a summary, or only the corrections if there is none.
struct TrainerSummaryBody: View {
    let saved: SavedConversation
    var play: ((String) -> Void)?
    var remove: ((TrainerWord) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if let summary = saved.summary {
                if !summary.wentWell.isEmpty {
                    section("trainer.summary.well".trainer) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(summary.wentWell, id: \.self) { line in
                                HStack(alignment: .firstTextBaseline, spacing: 11) {
                                    Image(systemName: "checkmark").font(.system(size: 13, weight: .black)).foregroundColor(JourneyVisual.accentText).accessibilityHidden(true)
                                    Text(line).trainerFont(16, .semibold).foregroundColor(JourneyVisual.primaryText).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .trainerCard()
                    }
                }
                if !summary.practise.isEmpty {
                    section("trainer.summary.practise".trainer) {
                        ForEach(summary.practise, id: \.self) { card($0.title, $0.example, $0.why) }
                    }
                }
                if !summary.words.isEmpty {
                    section("trainer.summary.words".trainer) {
                        VStack(spacing: 0) {
                            ForEach(summary.words) { word in
                                TrainerWordRow(word: word, play: play, remove: remove.map { remove in { withAnimation(.easeOut(duration: 0.2)) { remove(word) } } })
                                if word.id != summary.words.last?.id { Divider().overlay(JourneyVisual.softBorder) }
                            }
                        }
                        .padding(.leading, 18)
                        .padding(.trailing, 8)
                        .padding(.vertical, 4)
                        .trainerCard()
                        Text("trainer.summary.words_note".trainer).trainerFont(14).foregroundColor(JourneyVisual.secondaryText)
                    }
                }
                Label("trainer.summary.ai_note".trainer, systemImage: "sparkles").trainerFont(13).foregroundColor(JourneyVisual.secondaryText)
            } else if !saved.corrections.isEmpty {
                section("trainer.summary.practise".trainer) {
                    ForEach(saved.corrections, id: \.self) { card(nil, $0.better, $0.why) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TrainerSectionTitle(text: title)
            content()
        }
        .paperworkRises(1)
    }

    private func card(_ title: String?, _ example: String, _ why: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                if let title { Text(title).trainerFont(13, .heavy).foregroundColor(JourneyVisual.secondaryText) }
                Text(example).trainerFont(18, .heavy).foregroundColor(JourneyVisual.primaryText)
                Text(why).trainerFont(15).foregroundColor(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let play { TrainerSpeakerButton(sentence: example) { play(example) } }
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 16)
        .trainerCard()
    }
}

struct TrainerWordRow: View {
    let word: TrainerWord
    /// When the word comes back.
    var next: String?
    var play: ((String) -> Void)?
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(word.german).trainerFont(17, .heavy).foregroundColor(JourneyVisual.primaryText)
                    TrainerLanguageTag(language: word.language)
                    if word.isLearned {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .black)).foregroundColor(.black)
                            .frame(width: 20, height: 20).background(JourneyVisual.lime, in: Circle())
                            .accessibilityLabel("trainer.words.learned".trainer)
                    }
                }
                if !word.meaning.isEmpty { Text(word.meaning).trainerFont(15).foregroundColor(JourneyVisual.secondaryText) }
                if let next { Text(next).trainerFont(13).foregroundColor(JourneyVisual.secondaryText) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let play { TrainerSpeakerButton(sentence: word.german) { play(word.german) } }
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("trainer.words.delete".trainer + ", " + word.german)
            }
        }
        .padding(.vertical, 11)
    }
}
