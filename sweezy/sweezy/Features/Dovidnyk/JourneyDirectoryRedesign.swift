import SwiftUI

/// One guide in the library list: cover, title, one quiet meta line, and a plan chip when the guide has steps.
struct JourneyGuideCompactRow: View {
    let guide: Guide
    let imageName: String
    var hasPlan = false
    var isRead = false

    var body: some View {
        HStack(spacing: 14) {
            Color.clear
                .frame(width: 66, height: 66)
                .overlay { JourneyRemoteImage(url: guide.coverURL, fallbackAsset: imageName, size: .thumbnail) }
                .cropped(to: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if isRead {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .black))
                            .foregroundColor(.black)
                            .frame(width: 22, height: 22)
                            .background(JourneyVisual.lime, in: Circle())
                            .overlay(Circle().stroke(Theme.Colors.card, lineWidth: 2))
                            .offset(x: 5, y: 5)
                            .accessibilityLabel("Прочитано".localized)
                    }
                }

            VStack(alignment: .leading, spacing: 5) {
                Text(guide.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    if guide.source != nil {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(JourneyVisual.accentStrong)
                    }
                    Text(metaLine)
                        .lineLimit(1)
                    if hasPlan {
                        Label("journey.directory.plan_chip".localized, systemImage: "checklist.checked")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(JourneyVisual.lime, in: Capsule())
                            .fixedSize()
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(JourneyVisual.secondaryText.opacity(0.6))
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var metaLine: String {
        [guide.category.localizedName, "journey.directory.reading_time_minutes".localized(with: guide.estimatedReadingTime)]
            .joined(separator: " · ")
    }
}
