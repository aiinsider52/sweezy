import SwiftUI

/// A small tear-off calendar page: black header with the month, two binder rings,
/// the day in heavy numerals and the weekday underneath.
struct CalendarLeaf: View {
    @Environment(\.locale) private var locale

    let date: Date?
    /// Width of the page; height and type follow from it.
    var width: CGFloat = 56
    /// Lifts the page off a photo with a soft shadow.
    var raised = false
    /// Lime header instead of black, for the one date that matters on a screen.
    var highlighted = false

    private var day: Date { date ?? Date() }
    private var scale: CGFloat { width / 56 }
    private var headerHeight: CGFloat { 18 * scale }

    var body: some View {
        VStack(spacing: 0) {
            Text(monthText)
                .font(.system(size: 10 * scale, weight: .heavy))
                .tracking(0.8)
                .foregroundColor(highlighted ? .black : JourneyVisual.lime)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: headerHeight)
                .background(
                    highlighted ? JourneyVisual.lime : Color.black,
                    in: UnevenRoundedRectangle(topLeadingRadius: 12 * scale, topTrailingRadius: 12 * scale, style: .continuous)
                )

            VStack(spacing: -1 * scale) {
                Text(day.formatted(.dateTime.day().locale(locale)))
                    .font(.system(size: 25 * scale, weight: .black).monospacedDigit())
                    .foregroundColor(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(weekdayText)
                    .font(.system(size: 9 * scale, weight: .bold))
                    .tracking(0.4)
                    .foregroundColor(.black.opacity(0.5))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 2 * scale)
        }
        .frame(width: width, height: width * 1.14)
        // Each part draws its own corners. Clipping the whole page rounded the header and the day apart
        // as soon as the leaf was turned or flipped.
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12 * scale, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                .strokeBorder(Color.black.opacity(raised ? 0 : 0.1), lineWidth: 1)
        )
        .overlay(alignment: .top) { rings }
        .shadow(color: .black.opacity(raised ? 0.18 : 0.06), radius: raised ? 8 : 3, y: raised ? 3 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)))
    }

    /// Two binder rings poking above the page.
    private var rings: some View {
        HStack(spacing: width * 0.36) {
            ring
            ring
        }
        .offset(y: -3 * scale)
    }

    private var ring: some View {
        Capsule()
            .fill(Color.white)
            .frame(width: 4 * scale, height: 9 * scale)
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.55), lineWidth: 1.2 * scale))
    }

    private var monthText: String {
        day.formatted(.dateTime.month(.abbreviated).locale(locale))
            .uppercased()
            .replacingOccurrences(of: ".", with: "")
    }

    private var weekdayText: String {
        day.formatted(.dateTime.weekday(.abbreviated).locale(locale))
            .uppercased()
            .replacingOccurrences(of: ".", with: "")
    }
}

#Preview {
    HStack(spacing: 16) {
        CalendarLeaf(date: Date())
        CalendarLeaf(date: Date(), raised: true)
        CalendarLeaf(date: Date(), width: 64, highlighted: true)
    }
    .padding()
}
