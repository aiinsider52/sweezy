import SwiftUI

/// The vacancy next to the CV: a number, one word about it and what to do next. The same card stands in the vacancy
/// and, shorter, in the application.
struct JobFitCard: View {
    @ObservedObject var store: JobsStore
    let job: APIClient.JobItem
    /// Opens the CV at the step where something is missing.
    let openCV: (CVStep) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsAll = false
    @State private var shownScore = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let fit = store.fit(for: job) {
                head(fit)
                JobFitRows(store: store, rows: showsAll ? fit.rows : Array(fit.rows.prefix(5)), openCV: openCV)
                if fit.rows.count > 5, !showsAll {
                    Button { withAnimation(JobsMotion.spring) { showsAll = true } } label: {
                        HStack(spacing: 7) {
                            Text("jobs.fit.show_all".localized)
                            Image(systemName: "chevron.down").jobsFont(12, .black, relativeTo: .subheadline)
                        }
                        .jobsFont(16, .heavy, relativeTo: .subheadline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jobs.fit.show_all")
                }
                Text("jobs.fit.note".localized)
                    .jobsFont(13, .medium, relativeTo: .footnote)
                    .foregroundColor(PaperworkStyle.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                noCV
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .festiveSnow(cornerRadius: 32)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jobs.fit")
    }

    // MARK: The number

    private func head(_ fit: JobFit) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text("jobs.fit.title".localized)
                    .jobsFont(15, .bold, relativeTo: .subheadline)
                    .foregroundColor(PaperworkStyle.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let score = fit.score, let verdict = fit.verdict {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(verbatim: "\(shownScore)")
                            .font(.system(size: typeSize.isAccessibilitySize ? 74 : 60, weight: .black).monospacedDigit())
                            .tracking(-2)
                            .contentTransition(.numericText(value: Double(shownScore)))
                        Text(verbatim: "%").font(.system(size: 30, weight: .black))
                    }
                    .foregroundColor(.white)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(score) %")
                    bar(score, verdict)
                    Text(verdict.title)
                        .jobsFont(20, .heavy, relativeTo: .headline)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if fit.judged > 0 {
                        Text("jobs.card.fit.count".localized(with: fit.found, fit.judged))
                            .jobsFont(24, .black, relativeTo: .title2)
                            .foregroundColor(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("jobs.fit.unknown".localized)
                        .jobsFont(16, .semibold)
                        .foregroundColor(fit.judged > 0 ? PaperworkStyle.inkSecondary : .white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize { mascot(fit.verdict?.pose ?? .guide) }
        }
        .task(id: fit.score) {
            let score = fit.score ?? 0
            guard !reduceMotion else { return shownScore = score }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) { shownScore = score }
        }
    }

    private func bar(_ score: Int, _ verdict: JobFit.Verdict) -> some View {
        Capsule()
            .fill(PaperworkStyle.inkRaised)
            .frame(height: 10)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(verdict == .good ? JourneyVisual.lime : verdict == .worthTrying ? Color(red: 0.98, green: 0.80, blue: 0.40) : Color.white.opacity(0.6))
                        .frame(width: max(10, proxy.size.width * CGFloat(shownScore) / 100))
                }
            }
            .padding(.bottom, 4)
            .accessibilityHidden(true)
    }

    private func mascot(_ pose: SweezyCompanionPose) -> some View {
        PaperworkMascot(pose: pose, size: 104)
            .background { Circle().fill(JourneyVisual.lime).frame(width: 94, height: 94) }
            .offset(x: 4, y: -34)
            .padding(.bottom, -34)
            .paperworkPops(after: 0.15)
    }

    private var noCV: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("jobs.fit.title".localized)
                        .jobsFont(22, .black, relativeTo: .title2)
                        .foregroundColor(.white)
                        .accessibilityAddTraits(.isHeader)
                    Text("jobs.fit.no_cv".localized).jobsFont(16, .medium).foregroundColor(PaperworkStyle.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize { mascot(.documents) }
            }
            Button { openCV(.person) } label: { JobMainLabel(title: "jobs.fit.create_cv".localized, isLime: true) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("jobs.fit.create_cv")
        }
    }
}

/// What the vacancy asks for, line by line, with one tap to put into the CV what is really there.
struct JobFitRows: View {
    @ObservedObject var store: JobsStore
    let rows: [JobFit.Row]
    let openCV: (CVStep) -> Void
    @State private var asked: JobFit.Row?

    var body: some View {
        VStack(spacing: 8) {
            ForEach(rows) { row in line(row) }
        }
        .animation(JobsMotion.spring, value: rows)
        .alert("jobs.fit.add.question".localized, isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, presenting: asked) { row in
            Button("common.cancel".localized, role: .cancel) {}
            Button("jobs.fit.add.yes".localized) { put(row) }
        } message: { row in
            Text(question(row))
        }
    }

    private func line(_ row: JobFit.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                symbol(row.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).jobsFont(16, .bold).foregroundColor(.white)
                    if let detail = row.detail {
                        Text(detail).jobsFont(14, .medium, relativeTo: .subheadline).foregroundColor(PaperworkStyle.inkSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([spoken(row.state), row.title, row.detail].compactMap { $0 }.joined(separator: ". "))
            if let fix = row.fix, row.state != .yes { button(row, fix).padding(.leading, 40) }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jobs.fit.row.\(row.id)")
    }

    private func symbol(_ state: JobFit.State) -> some View {
        let (name, color): (String, Color) = switch state {
        case .yes: ("checkmark.circle.fill", JourneyVisual.lime)
        case .almost: ("circle.lefthalf.filled", Color(red: 0.98, green: 0.80, blue: 0.40))
        case .missing: ("circle.dashed", .white)
        case .wish: ("star.circle", PaperworkStyle.inkSecondary)
        case .unknown: ("questionmark.circle", PaperworkStyle.inkSecondary)
        case .fact: ("info.circle", PaperworkStyle.inkSecondary)
        }
        return Image(systemName: name)
            .contentTransition(.symbolEffect(.replace))
            .jobsFont(21, .bold)
            .foregroundColor(color)
            .frame(width: 28)
    }

    private func spoken(_ state: JobFit.State) -> String? {
        switch state {
        case .yes: return "jobs.fit.state.yes".localized
        case .almost: return "jobs.fit.state.almost".localized
        case .missing: return "jobs.fit.state.missing".localized
        case .wish, .unknown, .fact: return nil
        }
    }

    @ViewBuilder
    private func button(_ row: JobFit.Row, _ fix: JobFit.Fix) -> some View {
        switch fix {
        case .setGerman:
            Menu {
                ForEach(CVLanguageLevel.allCases, id: \.self) { level in
                    Button(CVLanguageRow.title(level)) { store.setGerman(level) }
                }
            } label: { label("jobs.fit.german.set".localized, icon: "chevron.down") }
                .accessibilityIdentifier("jobs.fit.german.set")
        case .addSkill:
            Button { asked = row } label: { label("jobs.fit.add".localized, icon: "plus") }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                .accessibilityLabel("jobs.fit.add".localized + ": " + row.title)
                .accessibilityIdentifier("jobs.fit.add.\(row.id)")
        case .addTitle(let uk, let en, let de):
            Button { asked = row } label: { label("jobs.fit.title_fix".localized(with: JobCatalog.label(uk: uk, en: en, de: de)), icon: "plus") }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        case .openCV(let step):
            Button { openCV(step) } label: { label("jobs.fit.open_cv".localized, icon: "arrow.right") }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                .accessibilityLabel("jobs.fit.open_cv".localized + ": " + row.title)
        }
    }

    private func label(_ text: String, icon: String) -> some View {
        HStack(spacing: 7) {
            Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Image(systemName: icon).jobsFont(12, .black, relativeTo: .subheadline)
        }
        .jobsFont(15, .heavy, relativeTo: .subheadline)
        .foregroundColor(.black)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func question(_ row: JobFit.Row) -> String {
        if case .addTitle(let uk, let en, let de) = row.fix { return "jobs.fit.title_fix".localized(with: JobCatalog.label(uk: uk, en: en, de: de)) }
        return "jobs.fit.add.text".localized(with: row.title)
    }

    private func put(_ row: JobFit.Row) {
        switch row.fix {
        case .addSkill(_, let uk, _, let de): store.addSkill(uk: uk, de: de)
        case .addTitle(let uk, _, let de): store.setTitle(uk: uk, de: de)
        default: break
        }
    }
}
