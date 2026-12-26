import SwiftUI

/// Stands in for buying while the App Store has nothing to sell. Tells "not on sale yet" apart from "no answer",
/// and asks again when told to.
struct BusinessStoreNote: View {
    enum Subject { case plans, boost }

    @ObservedObject var store: BusinessStoreManager
    let subject: Subject
    @State private var isStillEmpty = false

    private var isEmpty: Bool {
        subject == .plans
            ? BusinessStoreManager.ProductID.plans.allSatisfy(store.isUnavailable)
            : store.isUnavailable(BusinessStoreManager.ProductID.boost)
    }

    private var title: String {
        if subject == .boost { return "business.boost.not_on_sale".localized }
        return (store.loadFailed ? "business.plans.unavailable" : "business.plans.not_on_sale").localized
    }

    private var text: String? {
        if store.loadFailed { return "business.store.no_answer".localized }
        return subject == .plans ? "business.plans.not_on_sale.text".localized : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                if subject == .plans || !store.loadFailed {
                    Text(title).planFont(19, .black).foregroundStyle(JourneyVisual.primaryText).accessibilityIdentifier("business.store.title")
                }
                if let text { Text(text).planFont(16).foregroundStyle(JourneyVisual.secondaryText) }
            }
            .fixedSize(horizontal: false, vertical: true)
            BusinessPlanButton(title: "common.retry".localized, icon: "arrow.clockwise", look: .quiet, isBusy: store.isLoading) {
                Task {
                    await store.load(force: true)
                    isStillEmpty = isEmpty
                }
            }
            .accessibilityIdentifier("business.store.retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("App Store", isPresented: $isStillEmpty) {
            Button("common.ok".localized, role: .cancel) {}
        } message: { Text(store.loadFailed ? "business.store.no_answer".localized : title) }
    }
}
