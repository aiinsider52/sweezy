import SwiftUI

/// The service as a ticket: the owner's own shop at night, which wakes up while the form is filled in.
struct BusinessServiceTicket: View {
    @Binding var draft: BusinessServiceDraft
    let shop: String
    let category: BusinessCategory
    let currency: String
    let isOpen: Bool
    var focus: FocusState<BusinessServiceField?>.Binding
    let onTitleSubmit: () -> Void
    let onStubTap: () -> Void

    var body: some View {
        PostingTicket(
            title: $draft.title,
            prompt: "business.service.title.prompt".localized,
            limit: BusinessServiceDraft.Limit.title,
            category: category.title,
            place: draft.place.title,
            placeIcon: draft.place.icon,
            isFixed: isOpen,
            focus: focus,
            field: .title,
            identifier: "business.service",
            onTitleSubmit: onTitleSubmit,
            onStubTap: onStubTap
        ) {
            BusinessServiceCover(
                shop: shop, category: category,
                lights: BusinessShopLights(sign: true, windows: draft.isDone(.title), garland: garland),
                isOpen: isOpen
            )
        } stub: {
            BusinessServiceStub(draft: draft, currency: currency)
        }
    }

    private var garland: Int { 1 + BusinessServiceDraft.Step.allCases.filter(draft.isDone).count }
}

private struct BusinessServiceCover: View {
    let shop: String
    let category: BusinessCategory
    let lights: BusinessShopLights
    let isOpen: Bool

    var body: some View {
        BusinessCoverNight(ground: 0.545) { poster in
            let width = min(poster.width * 0.76, 320)
            BusinessShop(name: shop, category: category, lights: lights, door: isOpen ? .open : .plain, width: width)
                .offset(x: -8, y: 10)
        }
    }
}

/// The price in large letters, how long and where, and a clock that turns with the length.
private struct BusinessServiceStub: View {
    let draft: BusinessServiceDraft
    let currency: String

    private var price: String {
        if draft.pricing == .agreed { return "business.service.stub.agreed".localized }
        guard let cents = draft.cents else { return "business.service.stub.price".localized }
        return BusinessText.price(cents, upTo: draft.isUpsideDown ? nil : draft.upperCents, currency: currency)
    }

    var body: some View {
        BusinessStub(headline: price, isAnswered: draft.cents != nil, line: BusinessText.duration(draft.minutes)) {
            BusinessClock(minutes: draft.minutes)
        }
    }
}
