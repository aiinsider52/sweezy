import NaturalLanguage
import SwiftUI

/// One vacancy: what it is, how it fits, what stands in it and the way to apply.
struct JobDetailView: View {
    private enum Route: Identifiable {
        case signIn, page(URL), chat(ChatConversation), interview, letter(APIClient.JobApplication)
        case cv(CVStep), apply

        var id: String {
            switch self {
            case .signIn: return "signIn"
            case .page(let url): return url.absoluteString
            case .chat(let conversation): return conversation.id
            case .interview: return "interview"
            case .letter(let row): return row.id
            case .cv(let step): return "cv.\(step.rawValue)"
            case .apply: return "apply"
            }
        }
    }

    private enum Reading { case loading, ready, gone, failed }

    @ObservedObject var store: JobsStore
    @State private var job: APIClient.JobItem
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var sessionManager: SessionManager
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reading = Reading.loading
    @State private var sheet: Route?
    @State private var cover: Route?
    @State private var afterSignIn: Route?
    @State private var isTitleGone = false
    @State private var isTextOpen = false
    @State private var translation: String?
    @State private var showsTranslation = false
    @State private var isTranslating = false
    @State private var isOpeningChat = false
    /// Without a network: the vacancy as it was when this phone last saw it.
    @State private var isCopy = false

    init(store: JobsStore, job: APIClient.JobItem) {
        self.store = store
        _job = State(initialValue: job)
    }

    private var status: String? { store.visibleStatus(of: job) }
    private var isSent: Bool { ["applied", "interview", "offer"].contains(status ?? "") }
    private var isClosed: Bool { ["closed", "filled"].contains(job.status ?? "") }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    head
                    if reading == .gone || isClosed { gone }
                    if isCopy { JobNote(icon: "wifi.slash", text: "jobs.detail.saved_copy".localized).padding(.top, -10) }
                    facts
                    JobFitCard(store: store, job: job) { cover = .cv($0) }.padding(.top, typeSize.isAccessibilitySize ? 0 : 14)
                    if store.resume == nil { asks }
                    about
                    way
                    more
                    source
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 10)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 120 } action: { _, isGone in
                withAnimation(.easeOut(duration: 0.18)) { isTitleGone = isGone }
            }
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .jobNotices(store, isShown: sheet == nil && cover == nil)
        .presentationDragIndicator(.visible)
        .sheet(item: $sheet, onDismiss: { store.reloadResume() }) { content(of: $0) }
        .fullScreenCover(item: $cover, onDismiss: { store.reloadResume() }) { content(of: $0) }
        .onChange(of: sessionManager.isAuthenticated) { _, isSignedIn in
            guard isSignedIn else { return }
            Task { await signedIn() }
        }
        .task { await load() }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 8) {
            JobRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }.accessibilityIdentifier("jobs.detail.close")
            Text(job.title)
                .jobsFont(16, .heavy, relativeTo: .subheadline)
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .opacity(isTitleGone ? 1 : 0)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            if !isSent {
                JobRoundButton(icon: status == nil ? "bookmark" : "bookmark.fill", label: (status == nil ? "jobs.card.save" : "jobs.mine.remove").localized, isOn: status != nil) {
                    if store.isSignedIn { Task { await store.toggleSaved(job) } } else { sheet = .signIn }
                }
                .accessibilityIdentifier("jobs.detail.save")
            }
            if let page = job.webPage {
                ShareLink(item: page) { JobRoundLabel(icon: "square.and.arrow.up") }.accessibilityLabel("jobs.card.share".localized)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                JobIcon(occupation: store.catalog.occupation(job.occupation), size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(job.company?.trimmed ?? "").jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText)
                        if job.is_verified == true {
                            Image(systemName: "checkmark.seal.fill").jobsFont(15, .bold).foregroundColor(JourneyVisual.accentStrong)
                                .accessibilityLabel("jobs.card.verified".localized)
                        }
                    }
                    if let region = JobText.region(job) {
                        Text(region).jobsFont(16, .medium).foregroundColor(JourneyVisual.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Text(job.title).jobsTitle(28)
            if job.is_promoted == true { JobTag(text: "jobs.card.promoted".localized) }
        }
    }

    /// Two different things: known to be closed, or only no longer in our list.
    private var gone: some View {
        JobNote(icon: isClosed ? "lock.fill" : "clock.badge.exclamationmark", text: (isClosed ? "jobs.mine.closed" : "jobs.mine.expired").localized, isWarning: true)
            .padding(.top, -10)
    }

    // MARK: Facts

    private var facts: some View {
        let list: [(String, String, String)] = [
            ("jobs.detail.pay", JobText.pay(job) ?? "jobs.pay.unknown".localized, "banknote"),
            ("jobs.detail.hours", JobText.hours(job) ?? "jobs.pay.unknown".localized, "clock"),
            ("jobs.filter.german", germanFact, "bubble.left.and.text.bubble.right"),
            ("jobs.detail.posted", JobText.posted(job) ?? "jobs.pay.unknown".localized, "calendar")
        ]
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(list, id: \.0) { title, value, icon in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: icon).jobsFont(12, .bold, relativeTo: .footnote)
                        Text(title.localized)
                    }
                    .jobsFont(13, .semibold, relativeTo: .footnote)
                    .foregroundColor(JourneyVisual.secondaryText)
                    Text(value)
                        .jobsFont(17, .heavy, relativeTo: .headline, digits: true)
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 82, maxHeight: .infinity, alignment: .topLeading)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var germanFact: String {
        switch job.german_level {
        case nil: return "jobs.pay.unknown".localized
        case "none": return "jobs.fit.german.none".localized
        case let level?: return (job.german_level_stated == true ? "" : "≈ ") + level.uppercased()
        }
    }

    // MARK: Text

    private var asks: some View {
        Group {
            let list = job.requirements ?? []
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    heading("jobs.detail.asks")
                    FlowLayout(spacing: 8) { ForEach(list, id: \.self) { JobTag(text: $0.name) } }
                }
            }
        }
    }

    private func heading(_ key: String) -> some View {
        Text(key.localized)
            .jobsFont(22, .heavy, relativeTo: .title3)
            .tracking(-0.4)
            .foregroundColor(JourneyVisual.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private var original: String { (job.description?.trimmed.isEmpty == false ? job.description : job.snippet)?.trimmed ?? "" }
    private var isExcerpt: Bool { job.has_full_text == false || (job.has_full_text == nil && job.description?.trimmed.isEmpty != false) }

    @ViewBuilder
    private var about: some View {
        let text = showsTranslation ? translation ?? original : original
        if !text.isEmpty {
            let blocks = JobText.blocks(text)
            let short = Self.beginning(of: blocks)
            VStack(alignment: .leading, spacing: 14) {
                heading("jobs.detail.about")
                if canTranslate { translateButton }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(isTextOpen ? blocks : short) { block in
                        switch block.kind {
                        case .heading:
                            Text(block.text).jobsFont(17, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText).padding(.top, 6)
                        case .item:
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(JourneyVisual.accentStrong).frame(width: 6, height: 6).offset(y: -2)
                                Text(block.text).jobsFont(16).lineSpacing(4).foregroundColor(JourneyVisual.primaryText)
                            }
                            .accessibilityElement(children: .combine)
                        case .paragraph:
                            Text(block.text).jobsFont(16).lineSpacing(4).foregroundColor(JourneyVisual.primaryText)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("jobs.detail.text")
                if short.count < blocks.count, !isTextOpen {
                    Button { withAnimation(JobsMotion.spring) { isTextOpen = true } } label: { JobSecondLabel(title: "jobs.detail.read_on".localized, icon: "chevron.down") }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                        .accessibilityIdentifier("jobs.detail.read_on")
                }
                if isExcerpt {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("jobs.detail.snippet".localized)
                            .jobsFont(15, .medium, relativeTo: .subheadline)
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if let page = job.webPage {
                            Button { sheet = .page(page) } label: {
                                HStack(spacing: 6) {
                                    Text("jobs.detail.open_page".localized)
                                    Image(systemName: "arrow.up.right").jobsFont(12, .black, relativeTo: .subheadline)
                                }
                                .jobsFont(16, .heavy, relativeTo: .subheadline)
                                .foregroundColor(JourneyVisual.accentText)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        } else if reading == .loading {
            VStack(alignment: .leading, spacing: 12) { ForEach([1, 0.94, 0.7], id: \.self) { SkeletonBlock(height: 16, widthFraction: $0) } }.shimmering()
        }
    }

    /// About fourteen lines. The rest opens with a button, so that the way to apply is never far.
    static func beginning(of blocks: [JobText.Block]) -> [JobText.Block] {
        var length = 0
        let count = blocks.prefix { block in
            defer { length += max(block.text.count, 45) }
            return length < 480
        }.count
        // One more line is not worth a button.
        return count >= blocks.count - 1 ? blocks : Array(blocks.prefix(count))
    }

    private var canTranslate: Bool {
        guard !original.isEmpty else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(original.prefix(600)))
        return recognizer.dominantLanguage?.rawValue != AppLanguage.current.rawValue
    }

    private var translateButton: some View {
        Button {
            if translation != nil { return withAnimation(.easeOut(duration: 0.2)) { showsTranslation.toggle() } }
            guard store.isSignedIn else { return sheet = .signIn }
            isTranslating = true
            Task {
                do {
                    translation = try await store.service.translate(job.id, AppLanguage.current.rawValue)
                    withAnimation(.easeOut(duration: 0.2)) { showsTranslation = true }
                } catch { store.say(error) }
                isTranslating = false
            }
        } label: {
            HStack(spacing: 8) {
                if isTranslating { ProgressView().controlSize(.small) } else { Image(systemName: "character.bubble") }
                Text((showsTranslation ? "jobs.detail.original" : "jobs.detail.translate").localized)
            }
            .jobsFont(15, .bold, relativeTo: .subheadline)
            .foregroundColor(JourneyVisual.primaryText)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(JourneyVisual.softSurface, in: Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .disabled(isTranslating)
        .accessibilityIdentifier("jobs.detail.translate")
    }

    // MARK: How to apply

    private var way: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("jobs.detail.how")
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: JobApplyWay(job).icon)
                    .jobsFont(17, .bold)
                    .foregroundColor(.black)
                    .frame(width: 44, height: 44)
                    .background(JourneyVisual.lime, in: Circle())
                Text(JobApplyWay(job).explanation)
                    .jobsFont(16, .semibold)
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var more: some View {
        VStack(spacing: 0) {
            row("jobs.detail.interview", icon: "person.wave.2", id: "jobs.detail.interview") {
                if store.isSignedIn { sheet = .interview } else { sheet = .signIn }
            }
            if job.can_message == true, JobApplyWay(job).canPrepare || isSent {
                row("jobs.detail.message", icon: "bubble.left.and.bubble.right", id: "jobs.detail.chat", isWorking: isOpeningChat, action: openChat)
            }
            if job.webPage != nil {
                row("jobs.detail.open_page", icon: "safari", id: "jobs.detail.page") { if let page = job.webPage { sheet = .page(page) } }
            }
            Menu {
                ForEach(["fraud", "money", "closed", "other"], id: \.self) { reason in
                    Button("jobs.report.\(reason)".localized) { report(reason) }
                }
            } label: { rowLabel("jobs.report.title", icon: "flag", arrow: "chevron.down", isWorking: false) }
                .accessibilityIdentifier("jobs.detail.report")
        }
    }

    private func row(_ title: String, icon: String, id: String, isWorking: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { rowLabel(title, icon: icon, arrow: "chevron.right", isWorking: isWorking) }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityIdentifier(id)
    }

    private func rowLabel(_ title: String, icon: String, arrow: String, isWorking: Bool) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText).frame(width: 30)
            Text(title.localized).jobsFont(17, .semibold).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if isWorking { ProgressView() } else { Image(systemName: arrow).jobsFont(13, .bold).foregroundColor(JourneyVisual.secondaryText) }
        }
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
    }

    @ViewBuilder
    private var source: some View {
        let name = JobText.source(job)
        HStack(spacing: 8) {
            Text("jobs.detail.source".localized(with: job.attribution?.style == "badge" ? "" : name))
                .jobsFont(14, .medium, relativeTo: .footnote)
                .foregroundColor(JourneyVisual.secondaryText)
            if job.attribution?.style == "badge" {
                JobSourceLabel(job: job)
            } else if let link = job.attribution.flatMap({ URL.webPage($0.url) }) {
                Link(destination: link) { Image(systemName: "arrow.up.right").jobsFont(13, .black, relativeTo: .footnote).frame(width: 44, height: 44) }
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityLabel("jobs.detail.source".localized(with: name))
            }
            Spacer(minLength: 0)
        }
        .padding(.top, -14)
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if isSent {
                Text(sentLine)
                    .jobsFont(14, .bold, relativeTo: .footnote)
                    .foregroundColor(JourneyVisual.primaryText)
            } else if job.apply_kind != "in_app" {
                Label("jobs.detail.never_pay".localized, systemImage: "exclamationmark.shield")
                    .jobsFont(14, .semibold, relativeTo: .footnote)
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            HStack(spacing: 10) {
                if isSent, let application = store.application(for: job.id) {
                    JobStatusMenu(store: store, application: application) { JobMainLabel(title: "jobs.detail.change_status".localized, icon: "chevron.up.chevron.down") }
                        .accessibilityIdentifier("jobs.detail.applied")
                } else if !JobApplyWay(job).canPrepare {
                    // Sending inside Sweezy is not switched on yet. Writing to the company is what works today.
                    if job.can_message == true {
                        Button(action: openChat) { JobMainLabel(title: "jobs.detail.message".localized, icon: "bubble.left.fill", isWorking: isOpeningChat) }
                            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                            .disabled(isOpeningChat)
                            .accessibilityIdentifier("jobs.detail.write")
                    }
                } else {
                    Button(action: apply) { JobMainLabel(title: (status == "prepared" ? "jobs.detail.apply_on" : "jobs.detail.apply").localized) }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                        .disabled(isClosed)
                        .opacity(isClosed ? 0.45 : 1)
                        .accessibilityIdentifier("jobs.detail.kit")
                }
                if let page = job.webPage {
                    JobRoundButton(icon: "safari", label: "jobs.detail.open_page".localized, size: 58) { sheet = .page(page) }
                        .accessibilityIdentifier("jobs.detail.open")
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
    }

    private var sentLine: String {
        let application = store.application(for: job.id)
        guard let date = application?.applied_at.flatMap(JobDate.parse) else { return "jobs.status.\(status ?? "applied")".localized }
        return "jobs.detail.applied_on".localized(with: PaperworkDate.dayMonth(date))
    }

    private func apply() {
        guard store.isSignedIn else {
            afterSignIn = .apply
            sheet = .signIn
            return
        }
        cover = .apply
    }

    // MARK: Actions

    private func load() async {
        do {
            job = try await store.service.job(job.id)
            reading = .ready
            isCopy = false
            store.keep(job)
        } catch {
            // The list has most of it already, so the page stays.
            reading = (error as NSError).domain == "API" && (error as NSError).code == 404 ? .gone : .failed
            if let copy = store.storedVacancy(job.id) {
                if job.description?.isEmpty != false { job = copy }
                isCopy = reading == .failed && (error as NSError).domain == NSURLErrorDomain
            }
        }
        await PaperworkMascot.prepare([.documents, .celebrate, .welcome, .guide], size: 104)
    }

    private func signedIn() async {
        store.open(email: lockManager.userEmail, name: lockManager.userName, isSignedIn: true, residence: appContainer.userProfile?.residenceStatusCode)
        sheet = nil
        await store.reloadApplications()
        guard let next = afterSignIn else { return }
        afterSignIn = nil
        // The sheet has to be gone before the next one can come.
        try? await Task.sleep(for: .milliseconds(450))
        if !isSent { cover = next }
    }

    private func openChat() {
        guard store.isSignedIn else { return sheet = .signIn }
        isOpeningChat = true
        Task {
            do { cover = .chat(try await appContainer.chatStore.openJobConversation(for: job.id)) } catch { store.say(error) }
            isOpeningChat = false
        }
    }

    private func report(_ reason: String) {
        guard store.isSignedIn else { return sheet = .signIn }
        Task {
            do {
                try await store.service.report(job.id, reason)
                store.notice = .init(text: "jobs.report.thanks".localized)
            } catch { store.say(error) }
        }
    }

    @ViewBuilder
    private func content(of route: Route) -> some View {
        switch route {
        case .signIn: AuthEntryView(showsCloseButton: true) { sheet = nil }
        case .page(let url): JobSafariView(url: url).ignoresSafeArea()
        case .chat(let conversation): ChatConversationView(conversation: conversation)
        case .interview:
            VacancyInterviewView(vacancy: .init(item: job, cvSummary: store.resume?.personal.summary ?? "", language: CareerAPI.defaultLetterLanguage(for: job)))
        case .letter(let row): MyJobLetterSheet(store: store, application: row)
        case .cv(let step): CVBuilderView(step: step, onClose: { cover = nil })
        case .apply: JobApplyFlow(store: store, job: job)
        }
    }
}
