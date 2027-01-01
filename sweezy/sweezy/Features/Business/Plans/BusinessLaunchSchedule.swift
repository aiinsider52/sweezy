import SwiftUI

/// The launch price of one plan: what happens today, when the lower price is charged and when the normal one begins.
/// Both prices are equally large and stand together. Nothing is crossed out and nothing counts down.
struct BusinessLaunchSchedule: View {
    let price: BusinessLaunchPrice
    let period: BusinessPlanPeriod
    let normalPrice: String
    let ink: BusinessCardInk
    var now = Date()
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Step: Identifiable {
        let id: Int
        let date: String
        let text: String
        var amount = ""
    }

    private var steps: [Step] {
        let dates = BusinessPlanDates(now: now, trialDays: price.trialDays, period: period)
        let from = { (date: Date) in "business.launch.from".localized(with: BusinessPlanDates.day(date, now: now)) }
        return [
            Step(id: 0, date: "business.launch.today".localized, text: "paywall.trial.days_free".localized(with: "\(price.trialDays)"), amount: "\(price.trialDays)"),
            Step(id: 1, date: from(dates.paidFrom), text: "business.launch.first_\(period.rawValue)".localized(with: price.displayPrice), amount: price.displayPrice),
            Step(id: 2, date: from(dates.regularFrom), text: "business.launch.then_\(period.rawValue)".localized(with: normalPrice), amount: normalPrice)
        ]
    }

    /// Day and month stay on one line, except in the largest sizes where they would not fit.
    private var lastDay: String {
        let day = BusinessPlanDates.lastDay(before: price.endsAt)
        guard !typeSize.isAccessibilitySize, let space = day.firstIndex(of: " ") else { return day }
        return day.replacingCharacters(in: space...space, with: "\u{00A0}")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("business.launch.title".localized(with: lastDay))
                .planFont(17, .heavy)
                .foregroundStyle(ink.text)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                .accessibilityIdentifier("business.launch.title")
            VStack(alignment: .leading, spacing: 0) { ForEach(steps) { row($0) } }
            Text("business.launch.percent_\(period.rawValue)".localized(with: "\(price.percent)"))
                .planFont(15, .medium)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func row(_ step: Step) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Circle()
                .fill(step.id == 0 ? JourneyVisual.lime : .clear)
                .overlay(Circle().strokeBorder(step.id == 0 ? JourneyVisual.lime : ink.secondary, lineWidth: 3))
                .frame(width: 16, height: 16)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.date).planFont(15, .bold).foregroundStyle(ink.secondary)
                BusinessPriceSentence(text: step.text, price: step.amount, ink: ink)
            }
            .padding(.bottom, step.id == 2 ? 0 : 14)
        }
        .background(alignment: .topLeading) {
            // The line that joins one point with the next.
            if step.id < 2 {
                Rectangle().fill(ink.line).frame(width: 3).padding(.top, 21).padding(.bottom, 1).offset(x: 6.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(step.date): \(step.text)")
        .accessibilityIdentifier("business.launch.step.\(step.id)")
    }
}
