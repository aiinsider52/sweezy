import SwiftUI

/// The owner plays the customer and sees what the receptionist would answer. Nothing here reaches anyone.
struct AIReceptionistTestView: View {
    @ObservedObject var model: BusinessProViewModel
    /// The answers come from what is saved, not from what is being typed.
    var hasUnsavedChanges = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lines: [Line] = []
    @State private var text = ""
    @State private var isWaiting = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    private struct Line: Identifiable {
        let id = UUID()
        let text: String
        /// Set when the receptionist said it.
        var draft: AIReceptionistDraft?
    }

    private static let longest = 1000
    private var questions: [String] { (1...3).map { "business.ai.chat.question.\($0)".localized } }

    var body: some View {
        VStack(spacing: 0) {
            PostingHeader("business.ai.chat.title".localized, closeLabel: "common.close".localized, onClose: { dismiss() }) { EmptyView() }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
            ScrollViewReader { page in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if lines.isEmpty { empty }
                        ForEach(lines) { bubble($0).id($0.id) }
                        if isWaiting { waiting }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: lines.count) { withAnimation(.easeOut(duration: 0.25)) { page.scrollTo("end", anchor: .bottom) } }
                .onChange(of: isTyping) { withAnimation(.easeOut(duration: 0.25)) { page.scrollTo("end", anchor: .bottom) } }
            }
            composer
        }
        // The page behind already has a garland.
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.ai.chat")
    }

    private var empty: some View {
        VStack(spacing: 14) {
            SweezyCompanionPicture(pose: .people).frame(height: 190).businessRise()
            Text("business.ai.chat.empty".localized)
                .font(Editorial.display(26))
                .tracking(-0.5)
                .multilineTextAlignment(.center)
                .foregroundColor(JourneyVisual.primaryText)
                .businessRise(1)
            BusinessFormNote(text: (hasUnsavedChanges ? "business.ai.chat.unsaved" : "business.ai.chat.note").localized, isWarning: hasUnsavedChanges)
                .multilineTextAlignment(.center)
                .businessRise(2)
            VStack(spacing: 8) {
                ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                    BusinessChip(title: question, isOn: false) { ask(question) }
                        .accessibilityIdentifier("business.ai.chat.question.\(index)")
                }
            }
            .padding(.top, 4)
            .businessRise(3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }

    @ViewBuilder private func bubble(_ line: Line) -> some View {
        let isMine = line.draft == nil
        VStack(alignment: isMine ? .trailing : .leading, spacing: 6) {
            Text(line.text)
                .font(.system(size: 17))
                .foregroundColor(isMine ? .black : JourneyVisual.primaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(isMine ? JourneyVisual.lime : JourneyVisual.softSurface, in: shape(isMine: isMine))
                .accessibilityIdentifier(isMine ? "business.ai.chat.mine" : "business.ai.chat.answer")
            if let draft = line.draft {
                if draft.shouldHandoff {
                    sign("business.ai.chat.handoff", icon: "hand.raised.fill", color: Theme.Colors.warning)
                } else if !draft.generatedByAI {
                    sign("business.ai.chat.template", icon: "text.bubble", color: JourneyVisual.secondaryText)
                }
            }
        }
        .padding(isMine ? .leading : .trailing, 52)
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .businessPop(delay: 0)
    }

    private func sign(_ key: String, icon: String, color: Color) -> some View {
        Label(key.localized, systemImage: icon)
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(color)
            .padding(.leading, 6)
    }

    private func shape(isMine: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: isMine ? 20 : 7, bottomTrailingRadius: isMine ? 7 : 20, topTrailingRadius: 20, style: .continuous)
    }

    private var waiting: some View {
        HStack(spacing: 6) {
            ForEach(0..<3) { index in
                Circle().fill(JourneyVisual.secondaryText).frame(width: 7, height: 7)
                    .phaseAnimator(reduceMotion ? [0.6] : [0.25, 1]) { dot, opacity in dot.opacity(opacity) } animation: { _ in
                        .easeInOut(duration: 0.45).delay(Double(index) * 0.14)
                    }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(JourneyVisual.softSurface, in: shape(isMine: false))
        .accessibilityLabel("business.ai.chat.waiting".localized)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem { BusinessFormNote(text: problem, isWarning: true).accessibilityIdentifier("business.ai.chat.problem") }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("business.ai.chat.prompt".localized, text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($isTyping)
                    .font(.system(size: 17))
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
                    .accessibilityIdentifier("business.ai.chat.field")
                    .onChange(of: text) { _, value in if value.count > Self.longest { text = String(value.prefix(Self.longest)) } }
                let canSend = !text.trimmed.isEmpty && !isWaiting
                Button { ask(text) } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 20, weight: .black))
                        .foregroundColor(canSend ? .black : JourneyVisual.secondaryText)
                        .frame(width: 52, height: 52)
                        .background(canSend ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .medium))
                .disabled(!canSend)
                .accessibilityLabel("bm.lead.send".localized)
                .accessibilityIdentifier("business.ai.chat.send")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(JourneyVisual.pageBackground)
        .overlay(alignment: .top) { BusinessHairline() }
    }

    private func ask(_ question: String) {
        guard !question.trimmed.isEmpty, !isWaiting else { return }
        text = ""
        problem = nil
        lines.append(Line(text: question.trimmed))
        isWaiting = true
        // The whole conversation goes along, so "and on Friday?" is understood. The server takes twenty messages.
        let messages = lines.suffix(20).map { AIReceptionistDraftPayload.Message(role: $0.draft == nil ? "customer" : "business", content: String($0.text.prefix(3000))) }
        Task {
            defer { isWaiting = false }
            do {
                let answer = try await BusinessProAPI.draftReply(.init(
                    conversationID: nil, customerName: "business.reply.example.client".localized, customerLanguage: nil, messages: messages
                ))
                lines.append(Line(text: answer.reply, draft: answer))
            } catch {
                // The question goes back into the field, ready to be sent again.
                lines.removeLast()
                text = question
                problem = error.localizedDescription
            }
        }
    }
}
