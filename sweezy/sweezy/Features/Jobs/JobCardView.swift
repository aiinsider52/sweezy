import SwiftUI

/// One vacancy in the list. The picture of the profession tells the cards apart at first sight, the ring tells whether to open it.
struct JobCardView: View {
    let job: APIClient.JobItem
    let occupation: JobCatalog.Occupation?
    /// Nil without a CV.
    let fit: JobFit?
    /// The status of the application, nil when the vacancy is not in "Mine".
    let status: String?
    let open: () -> Void
    let save: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL

    private var isBadge: Bool { job.attribution?.style == "badge" }
    private var isSaved: Bool { ["saved", "prepared"].contains(status ?? "") }
    /// Sent already. There is nothing to bookmark any more.
    private var isSent: Bool { ["applied", "interview", "offer"].contains(status ?? "") }
    private var saveTitle: String { (isSaved ? "jobs.mine.remove" : "jobs.card.save").localized }

    private struct Tag { let text: String; var icon: String?; var isLime = false }

    var body: some View {
        Button(action: open) { content }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
            .overlay(alignment: .topTrailing) { bookmark }
            .overlay(alignment: .bottomTrailing) {
                if isBadge { JobSourceLabel(job: job).padding(.trailing, 18).padding(.bottom, 6) }
            }
            .contextMenu {
                if !isSent { Button(action: save) { Label(saveTitle, systemImage: isSaved ? "bookmark.slash" : "bookmark") } }
                if let page = job.webPage {
                    ShareLink(item: page) { Label("jobs.card.share".localized, systemImage: "square.and.arrow.up") }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
            .accessibilityActions {
                if !isSent { Button(saveTitle, action: save) }
                if isBadge, let link = job.attribution.flatMap({ URL.webPage($0.url) }) {
                    Button("jobs.detail.source".localized(with: JobText.source(job))) { openURL(link) }
                }
            }
            .accessibilityIdentifier("jobs.card.\(job.id)")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                JobIcon(occupation: occupation, size: 46)
                HStack(spacing: 5) {
                    Text(job.company?.trimmed ?? "")
                        .jobsFont(15, .semibold, relativeTo: .subheadline)
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if job.is_verified == true {
                        Image(systemName: "checkmark.seal.fill").jobsFont(14, .bold, relativeTo: .subheadline).foregroundColor(JourneyVisual.accentStrong)
                    }
                }
                Spacer(minLength: 40)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(job.title)
                    .jobsFont(20, .heavy, relativeTo: .headline)
                    .tracking(-0.4)
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                let place = JobText.place(job)
                if !place.isEmpty {
                    Text(place)
                        .jobsFont(15, .medium, relativeTo: .subheadline)
                        .foregroundColor(JourneyVisual.secondaryText)
                }
            }
            if let pay = JobText.pay(job) {
                Text(pay)
                    .jobsFont(17, .heavy, relativeTo: .headline, digits: true)
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let tags = tags
            if !tags.isEmpty {
                FlowLayout(spacing: 7) {
                    ForEach(tags, id: \.text) { JobTag(text: $0.text, icon: $0.icon, isLime: $0.isLime) }
                }
            }
            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    fitLine
                    Spacer(minLength: 6)
                    source
                }
                VStack(alignment: .leading, spacing: 6) {
                    fitLine
                    source
                }
            }
            .frame(minHeight: 28)
        }
        .multilineTextAlignment(.leading)
        .jobsCard()
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var tags: [Tag] {
        var list: [Tag] = []
        if job.canApplyInApp { list.append(Tag(text: "jobs.card.in_app".localized, icon: "paperplane.fill", isLime: true)) }
        if let german = JobText.german(job) { list.append(Tag(text: german)) }
        if job.no_experience_required == true { list.append(Tag(text: "jobs.filter.no_experience".localized)) }
        if job.workplace_type == "remote" { list.append(Tag(text: "jobs.filter.remote".localized, icon: "house.fill")) }
        return list
    }

    private var fitLine: some View {
        HStack(spacing: 9) {
            if let fit, let verdict = fit.verdict {
                JobRing(score: fit.score, color: verdict.color)
            } else {
                Image(systemName: fit == nil ? "doc.text.magnifyingglass" : "checklist")
                    .jobsFont(16, .bold, relativeTo: .subheadline)
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            Text(JobText.fit(fit) ?? "jobs.card.details".localized)
                .jobsFont(15, .bold, relativeTo: .subheadline, digits: true)
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The badge is drawn above the card, because a link inside a button cannot be tapped. Here it only keeps its place.
    private var source: some View {
        HStack(spacing: 4) {
            Text([job.is_promoted == true ? "jobs.card.promoted".localized : nil, JobText.posted(job)].compactMap { $0 }.map { $0 + " ·" }.joined(separator: " "))
                .jobsFont(13, .medium, relativeTo: .footnote)
                .foregroundColor(JourneyVisual.secondaryText)
            JobSourceLabel(job: job).opacity(isBadge ? 0 : 1).frame(maxHeight: isBadge ? 24 : nil)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var bookmark: some View {
        if isSent {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color.black, JourneyVisual.lime)
                .frame(width: 52, height: 52)
                .padding(.top, 14)
                .padding(.trailing, 10)
                .allowsHitTesting(false)
        } else {
            Button(action: save) {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(isSaved ? JourneyVisual.accentStrong : JourneyVisual.primaryText)
                    .symbolEffect(.bounce, value: isSaved)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
            .padding(.trailing, 10)
            .sensoryFeedback(.impact(weight: .light), trigger: isSaved)
        }
    }

    private var spoken: String {
        let german = JobText.german(job)
        let status: String? = isSent ? "jobs.status.applied".localized : isSaved ? "jobs.card.saved".localized : nil
        let parts: [String?] = [
            status, job.title, job.company?.trimmed, JobText.place(job), JobText.pay(job), german,
            job.no_experience_required == true ? "jobs.filter.no_experience".localized : nil,
            job.canApplyInApp ? "jobs.card.in_app".localized : nil,
            JobText.fit(fit), job.is_promoted == true ? "jobs.card.promoted".localized : nil,
            JobText.posted(job), "jobs.detail.source".localized(with: JobText.source(job))
        ]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// The shape of a card while the list loads.
struct JobCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SkeletonBlock(height: 46, cornerRadius: 15).frame(width: 46)
                SkeletonBlock(height: 14, cornerRadius: 7).frame(width: 130)
                Spacer()
            }
            SkeletonBlock(height: 20, cornerRadius: 8, widthFraction: 0.8)
            SkeletonBlock(height: 14, cornerRadius: 7, widthFraction: 0.5)
            HStack(spacing: 8) {
                SkeletonBlock(height: 30, cornerRadius: 15).frame(width: 104)
                SkeletonBlock(height: 30, cornerRadius: 15).frame(width: 88)
            }
            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
            SkeletonBlock(height: 16, cornerRadius: 8, widthFraction: 0.55)
        }
        .jobsCard()
        .accessibilityHidden(true)
    }
}
