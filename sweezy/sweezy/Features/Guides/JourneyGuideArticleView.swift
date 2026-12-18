import SwiftUI

struct JourneyGuideArticleView: View {
    let guide: Guide

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var scrollOffset: CGFloat = 0
    @State private var didSpendEnoughTime = false
    @State private var didMarkRead = false
    @State private var selectedTerm: GlossaryTerm?
    @State private var showGlossary = false

    private var country: ResidenceCountry {
        appContainer.userProfile?.country ?? ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland
    }

    /// German terms explained in the glossary, in reading order.
    private var articleTerms: [GlossaryTerm] {
        GlossaryCatalog.terms(inMarkdown: [guide.summary ?? "", guide.bodyMarkdown].joined(separator: "\n"), country: country)
    }

    private var sourceURL: URL? {
        guard let source = guide.source else { return nil }
        return URL(string: source)
    }

    private var freshness: ContentFreshness { guide.freshness() }

    private var isOfficialSource: Bool {
        guard let host = sourceURL?.host()?.lowercased() else { return false }
        return host == "ch.ch" || host.hasSuffix(".ch.ch") ||
            host == "admin.ch" || host.hasSuffix(".admin.ch") ||
            host.hasSuffix(".zh.ch") || host.hasSuffix(".be.ch") ||
            host.hasSuffix(".ge.ch") || host.hasSuffix(".vd.ch")
    }

    private var relatedChecklist: Checklist? {
        if let raw = guide.relatedChecklistId, let id = UUID(uuidString: raw),
           let checklist = appContainer.contentService.getChecklist(by: id) {
            return checklist
        }

        let mapping: ChecklistCategory?
        switch guide.category {
        case .housing: mapping = .housing
        case .healthcare: mapping = .healthcare
        case .insurance: mapping = .insurance
        case .work: mapping = .work
        case .finance, .banking: mapping = .finance
        case .education: mapping = .education
        case .legal, .documents: mapping = .legal
        case .integration: mapping = .integration
        default: mapping = nil
        }
        return appContainer.contentService.getChecklistsForLocale(appContainer.currentLocale.identifier).first { $0.category == mapping }
    }

    var body: some View {
        GeometryReader { viewport in
            let viewportWidth = max(1, viewport.size.width)
            let contentWidth = min(720, max(1, viewportWidth - 40))
            let horizontalInset = max(20, (viewportWidth - contentWidth) / 2)

            ZStack(alignment: .top) {
                overscrollBackdrop
                    .frame(width: viewportWidth)
                    .clipped()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        hero(width: viewportWidth, horizontalInset: horizontalInset, contentWidth: contentWidth)

                        VStack(alignment: .leading, spacing: 22) {
                            officialSourceCard

                            if let summary = guide.summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                summaryCard(summary)
                            }

                            if !articleTerms.isEmpty {
                                GlossaryChips(
                                    terms: Array(articleTerms.prefix(12)),
                                    onSelect: { selectedTerm = $0 },
                                    onShowAll: { showGlossary = true }
                                )
                            }

                            JourneyArticleMarkdown(markdown: guide.bodyMarkdown, title: guide.title, country: country)

                            if !guide.links.isEmpty {
                                usefulLinks
                            }

                            if let relatedChecklist {
                                nextStepCard(relatedChecklist)
                            }

                            if let topic = guide.category.businessTopic {
                                BusinessHelpersCard(topic: topic)
                            }

                            contentScopeNotice
                        }
                        .frame(width: contentWidth, alignment: .leading)
                        .padding(.horizontal, horizontalInset)
                        .padding(.top, 20)
                        .padding(.bottom, 72)
                        .background(JourneyVisual.pageBackground)
                    }
                    .frame(width: viewportWidth)
                    .background(
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: JourneyArticleOffsetKey.self,
                                value: -geometry.frame(in: .named("journeyArticleScroll")).minY
                            )
                        }
                    )
                }
                .environment(\.openURL, OpenURLAction { url in
                    if let term = GlossaryCatalog.term(for: url) {
                        selectedTerm = term
                        appContainer.analytics.track("glossary_term_opened", properties: ["term": term.id, "guide_id": guide.id])
                        return .handled
                    }
                    return .systemAction
                })
                .coordinateSpace(name: "journeyArticleScroll")
                .onPreferenceChange(JourneyArticleOffsetKey.self) { scrollOffset = max(0, $0) }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)

                readingProgress
                stickyHeader
            }
            .statusBarScrim()
            .frame(width: viewportWidth)
        }
        .accessibilityIdentifier("guide.article.screen")
        .sheet(item: $selectedTerm) { term in
            GlossaryTermSheet(term: term, country: country)
        }
        .sheet(isPresented: $showGlossary) {
            NavigationStack {
                GlossaryView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("common.done".localized) { showGlossary = false }
                        }
                    }
            }
            .environmentObject(appContainer)
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveSwipeBackEnabled()
        .onAppear {
            NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: true)
        }
        .onDisappear {
            NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: false)
        }
        .task(id: guide.id) {
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            didSpendEnoughTime = true
            markReadIfEligible()
        }
        .onChange(of: scrollOffset) { _, _ in
            markReadIfEligible()
        }
    }

    /// Illustration that matches the guide's topic; falls back to the civic-square scene.
    private var heroSceneAsset: String {
        switch guide.category {
        case .housing: return "story-housing"
        case .documents, .legal: return "story-documents"
        case .work, .finance, .banking: return "story-jobs"
        case .education, .integration: return "story-language"
        case .transport, .lifestyle: return CityArtwork.name("map")
        default: return CityArtwork.name("directory")
        }
    }

    private var overscrollBackdrop: some View {
        JourneyVisual.pageBackground.ignoresSafeArea()
    }

    private var stickyHeader: some View {
        HStack {
            Button { dismiss() } label: {
                stickyControlLabel(icon: "chevron.left", tint: JourneyVisual.primaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("common.back".localized)

            Spacer()

            ShareLink(item: shareText) {
                stickyControlLabel(icon: "square.and.arrow.up", tint: JourneyVisual.lime)
            }
            .accessibilityLabel("common.share".localized)
        }
        .padding(.horizontal, 18)
        .padding(.top, 9)
    }

    private func stickyControlLabel(icon: String, tint: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(tint)
            .frame(width: 48, height: 48)
            .background(Theme.Colors.card)
            .background(.ultraThinMaterial.opacity(0.72))
            .clipShape(Circle())
            .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
    }

    private func hero(width: CGFloat, horizontalInset: CGFloat, contentWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Room for the floating back/share controls, then the topic scene.
            Spacer().frame(height: 64)
            FocusedSceneImage(name: heroSceneAsset, focusY: 0.28)
                .frame(width: contentWidth, height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(JourneyVisual.softBorder, lineWidth: 1)
                )
                .padding(.horizontal, horizontalInset)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    EditorialKicker(text: kickerText)
                    if guide.isNew, case .verified = freshness {
                        Text("NEW")
                            .font(.system(size: 10, weight: .black))
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(JourneyVisual.lime, in: Capsule())
                    }
                }

                Text(guide.title)
                    .font(.system(size: 28, weight: .heavy, design: .default))
                    .tracking(-0.4)
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineSpacing(1)
                    .lineLimit(4)
                    .minimumScaleFactor(0.78)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: contentWidth, alignment: .leading)

                HStack(spacing: 16) {
                    Label("guides.reading_time".localized(with: guide.estimatedReadingTime), systemImage: "clock")
                    if case .verified(let verifiedAt) = freshness {
                        Label(verifiedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.current.locale)), systemImage: "checkmark.seal.fill")
                    }
                    Spacer(minLength: 0)
                    // Listen to the article instead of reading it: title, summary and body as plain sentences.
                    ReadAloudButton(text: ([guide.title, guide.summary ?? ""] + AskSweezyService.plainSentences(from: guide.bodyMarkdown)).filter { !$0.isEmpty }.joined(separator: ". "))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(maxWidth: contentWidth, alignment: .leading)
            }
            .padding(.horizontal, horizontalInset)
            .padding(.bottom, 18)
        }
        .frame(width: width)
        .clipped()
    }

    /// "ДОКУМЕНТИ · ZÜRICH": topic plus the regions the guide covers.
    private var kickerText: String {
        guard !guide.cantonCodes.isEmpty, guide.cantonCodes.count <= 2 else { return guide.category.localizedName }
        return ([guide.category.localizedName] + guide.cantonCodes.sorted()).joined(separator: " · ")
    }

    /// Source, check date and region in one quiet row; it opens the official page.
    @ViewBuilder
    private var officialSourceCard: some View {
        let row = HStack(spacing: 12) {
            Image(systemName: sourceURL == nil ? "exclamationmark.shield.fill" : (isOfficialSource ? "checkmark.seal.fill" : "link"))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(sourceURL == nil ? .orange : JourneyVisual.accentStrong)

            VStack(alignment: .leading, spacing: 2) {
                Text(sourceURL == nil ? "journey.guide.source_pending".localized : (guide.sourceTitle ?? sourceURL?.host() ?? "journey.guide.official_portal".localized))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(1)
                Text(sourceMetaLine)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(freshnessIsWarning ? .orange : JourneyVisual.secondaryText)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            if sourceURL != nil {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))

        if let sourceURL {
            Link(destination: sourceURL) { row }
        } else {
            row
        }
    }

    private var freshnessIsWarning: Bool {
        if case .verified = freshness { return false }
        return true
    }

    /// "Checked 15 July 2026 · all cantons", or the freshness warning.
    private var sourceMetaLine: String {
        let status: String
        switch freshness {
        case .verified(let date):
            status = "journey.guide.verified".localized(with: date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.current.locale)))
        case .expired:
            status = "journey.guide.scope.expired".localized
        case .unverified:
            status = "journey.guide.scope.unverified".localized
        }
        let region = guide.cantonCodes.isEmpty ? "journey.guide.scope.all_cantons_short".localized : guide.cantonCodes.sorted().joined(separator: ", ")
        return [status, region].joined(separator: " · ")
    }

    /// The legal note sits after the article as a footnote instead of in front of it.
    private var contentScopeNotice: some View {
        Text("journey.guide.scope.disclaimer".localized)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(JourneyVisual.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }

    private func summaryCard(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("journey.guide.summary".localized.uppercased())
                .font(.system(size: 12, weight: .black))
                .tracking(0.7)
                .foregroundColor(JourneyVisual.primaryText)

            Text(summary)
                .font(.system(size: 16, weight: .medium, design: .default))
                .foregroundColor(JourneyVisual.primaryText)
                .lineSpacing(4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var usefulLinks: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("journey.guide.useful_links".localized)
                .font(.system(size: 21, weight: .bold, design: .default))
                .foregroundColor(JourneyVisual.primaryText)

            ForEach(guide.links) { link in
                if let url = URL(string: link.url) {
                    Link(destination: url) {
                        HStack(spacing: 11) {
                            Image(systemName: "link")
                                .foregroundColor(Theme.Colors.textPrimary)
                            Text(link.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(JourneyVisual.primaryText)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .foregroundColor(JourneyVisual.secondaryText)
                        }
                        .padding(13)
                        .background(Theme.Colors.card)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    }
                }
            }
        }
    }

    private func nextStepCard(_ checklist: Checklist) -> some View {
        NavigationLink(destination: ChecklistDetailView(checklist: checklist)) {
            HStack(spacing: 13) {
                Image(systemName: "checklist.checked")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 48, height: 48)
                    .background(JourneyVisual.lime)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("journey.guide.take_action".localized)
                        .font(.system(size: 9, weight: .black))
                        .foregroundColor(Theme.Colors.textPrimary)
                    Text(checklist.title)
                        .font(.system(size: 15, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                }

                Spacer()
                Image(systemName: "arrow.right")
                    .foregroundColor(JourneyVisual.primaryText)
            }
            .padding(14)
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.lime.opacity(0.42), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var readingProgress: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(JourneyVisual.lime)
                .frame(width: geometry.size.width * min(1, scrollOffset / 1_400), height: 3)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: scrollOffset)
        }
        .frame(height: 3)
    }

    private var shareText: String {
        [guide.title, guide.summary, webURL ?? guide.source].compactMap { $0 }.joined(separator: "\n\n")
    }

    /// Public page of this guide on sweezy.world; opens back in the app through universal links.
    private var webURL: String? {
        appContainer.contentService.guideSlug(for: guide.id).map { "\(DeepLinkService.webBaseURL)/uk/guide/\($0)" }
    }

    private func markReadIfEligible() {
        guard didSpendEnoughTime, scrollOffset > 260, !didMarkRead else { return }
        didMarkRead = true
        guard !appContainer.userStats.isGuideRead(id: guide.id) else { return }
        appContainer.userStats.markGuideRead(id: guide.id)
        AppReviewManager.recordGuideRead()
        appContainer.analytics.track(
            "guide_read",
            properties: ["guide_id": guide.id, "category": guide.category.rawValue]
        )
    }
}

private struct JourneyGuideHeroImage: View {
    let guide: Guide

    var body: some View {
        Group {
            if let path = guide.heroImage, let url = URL(string: path), url.scheme != nil {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        fallback
                    }
                }
            } else if let name = guide.heroImage, UIImage(named: name) != nil {
                Image(name).resizable().scaledToFill()
            } else {
                fallback
            }
        }
    }

    private var fallback: some View {
        Image(fallbackName)
            .resizable()
            .scaledToFill()
    }

    private var fallbackName: String { guide.coverAsset }
}

private struct JourneyArticleMarkdown: View {
    let markdown: String
    var title: String = ""
    var country: ResidenceCountry = .switzerland

    /// Body lines, without a leading "# Title" that only repeats the guide title above.
    private var lines: [String] {
        var lines = markdown.components(separatedBy: .newlines)
        if let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let line = lines[first].trimmingCharacters(in: .whitespaces)
            let heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#"), heading.caseInsensitiveCompare(title.trimmingCharacters(in: .whitespaces)) == .orderedSame {
                lines.remove(at: first)
            }
        }
        return lines
    }

    private enum Block {
        case blank
        case heading(String, CGFloat)
        case callout(String)
        case bullet(String)
        case rule
        case paragraph(String)
        case table(header: [String], rows: [[String]])
    }

    /// Lines grouped into blocks; consecutive "| a | b |" lines become one table.
    private var blocks: [Block] {
        var result: [Block] = []
        var tableLines: [String] = []

        func flushTable() {
            guard !tableLines.isEmpty else { return }
            let parsed = tableLines.map(Self.cells)
            tableLines.removeAll()
            let isSeparator: ([String]) -> Bool = { cells in
                !cells.isEmpty && cells.allSatisfy { cell in
                    !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" }
                }
            }
            let content = parsed.filter { !isSeparator($0) }
            guard let header = content.first else { return }
            let rows = Array(content.dropFirst()).filter { $0.contains { !$0.isEmpty } }
            if rows.isEmpty {
                result.append(.paragraph(header.joined(separator: " · ")))
            } else {
                result.append(.table(header: header, rows: rows))
            }
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") {
                tableLines.append(line)
                continue
            }
            flushTable()
            if line.isEmpty {
                result.append(.blank)
            } else if line.hasPrefix("### ") {
                result.append(.heading(String(line.dropFirst(4)), 19))
            } else if line.hasPrefix("## ") {
                result.append(.heading(String(line.dropFirst(3)), 24))
            } else if line.hasPrefix("# ") {
                result.append(.heading(String(line.dropFirst(2)), 29))
            } else if line.hasPrefix("> ") {
                result.append(.callout(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                result.append(.bullet(String(line.dropFirst(2))))
            } else if line.count >= 3, line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) {
                result.append(.rule)
            } else {
                result.append(.paragraph(line))
            }
        }
        flushTable()
        return result
    }

    private static func cells(_ line: String) -> [String] {
        var body = Substring(line)
        if body.hasPrefix("|") { body = body.dropFirst() }
        if body.hasSuffix("|") { body = body.dropLast() }
        return body.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .blank:
                    Color.clear.frame(height: 2)
                case let .heading(text, size):
                    heading(text, size: size)
                case let .callout(text):
                    callout(text)
                case let .bullet(text):
                    bullet(text)
                case .rule:
                    Rectangle()
                        .fill(JourneyVisual.hairline)
                        .frame(height: 1)
                        .padding(.vertical, 6)
                case let .paragraph(text):
                    paragraph(text)
                case let .table(header, rows):
                    table(header: header, rows: rows)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Markdown tables don't fit a phone; each row becomes a small card: the first cell as its
    /// title, the other cells under their column names.
    private func table(header: [String], rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                VStack(alignment: .leading, spacing: 8) {
                    if let first = row.first {
                        Text(attributed(first))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(row.dropFirst().enumerated()), id: \.offset) { column, value in
                        if !value.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                if column + 1 < header.count, !header[column + 1].isEmpty {
                                    Text(header[column + 1].uppercased())
                                        .font(.system(size: 11, weight: .bold))
                                        .tracking(0.5)
                                        .foregroundColor(JourneyVisual.secondaryText)
                                        .lineLimit(2)
                                        .frame(width: 92, alignment: .leading)
                                }
                                Text(attributed(value))
                                    .font(.system(size: 15))
                                    .foregroundColor(JourneyVisual.primaryText.opacity(0.88))
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)

                if index < rows.count - 1 {
                    Rectangle()
                        .fill(JourneyVisual.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 16)
                }
            }
        }
        .background(JourneyVisual.softSurface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func heading(_ text: String, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.system(size: size, weight: .heavy, design: .default))
                .tracking(-0.3)
                .foregroundColor(JourneyVisual.primaryText)
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 10)
    }

    private func paragraph(_ text: String) -> some View {
        Text(attributed(text))
            .font(.system(size: 17, weight: .regular, design: .default))
            .foregroundColor(JourneyVisual.primaryText.opacity(0.88))
            .lineSpacing(7)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(JourneyVisual.primaryText)
                .frame(width: 5, height: 5)
                .padding(.top, 9)
            paragraph(text)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func callout(_ text: String) -> some View {
        Text(attributed(text))
            .font(.system(size: 15, weight: .semibold, design: .default))
            .foregroundColor(JourneyVisual.secondaryText)
            .lineSpacing(5)
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JourneyVisual.lime.opacity(0.09))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(JourneyVisual.lime)
                    .frame(width: 4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func attributed(_ value: String) -> AttributedString {
        var result = (try? AttributedString(markdown: value)) ?? AttributedString(value)
        GlossaryCatalog.annotate(&result, country: country, underline: JourneyVisual.accentStrong)
        return result
    }
}

private struct JourneyArticleOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
