import SwiftUI

/// Form for a service of the business: a name and a price are enough, the rest has an answer already.
struct BusinessServiceEditor: View {
    @ObservedObject var model: BusinessProViewModel
    @ObservedObject var growth: BusinessGrowthModel
    let listings: [ServiceListing]
    /// Set when a service that is there already is changed.
    let editing: BusinessServiceItem?

    private let start: BusinessServiceDraft
    @State private var draft: BusinessServiceDraft
    @FocusState private var focused: BusinessServiceField?

    /// Without a sum there is no field to go to.
    private enum Part: Hashable { case price }

    init(model: BusinessProViewModel, growth: BusinessGrowthModel, listings: [ServiceListing], editing: BusinessServiceItem? = nil) {
        self.model = model
        self.growth = growth
        self.listings = listings
        self.editing = editing
        // Most services take place the way the business said it works.
        let usual = model.profile?.deliveryModes.lazy.compactMap(BusinessServiceDraft.Place.init).first
        start = editing.map(BusinessServiceDraft.init) ?? BusinessServiceDraft(place: usual ?? .onsite)
        _draft = State(initialValue: start)
    }

    private var category: BusinessCategory { BusinessCategory(rawValue: editing?.category ?? model.profile?.category ?? "") ?? .other }
    private var currency: String { editing?.currency ?? model.currency }
    /// Listings that can lead a customer to this service.
    private var linkable: [ServiceListing] {
        guard editing == nil else { return [] }
        let taken = Set(model.services.compactMap(\.listingID))
        return listings.filter { $0.listingType == .service && $0.status == .approved && !taken.contains($0.id) }
    }

    private var steps: [BusinessFormStep<BusinessServiceField>] {
        var steps: [BusinessFormStep<BusinessServiceField>] = [
            .init(field: .title, name: "posting.part.title".localized, isDone: !draft.missing.contains(.title)),
            .init(field: .price, name: "business.service.next.price".localized, isDone: !draft.missing.contains(.price))
        ]
        if draft.pricing == .range {
            steps.append(.init(field: .upperPrice, name: "business.service.next.upper_price".localized, isDone: !draft.missing.contains(.upperPrice)))
        }
        return steps
    }

    var body: some View {
        BusinessForm(
            title: (editing == nil ? "business.service.title" : "business.service.edit").localized,
            identifier: "business.service",
            steps: steps,
            submit: (editing == nil ? "business.service.submit" : "common.save").localized,
            done: (editing == nil ? "business.form.added" : "business.form.saved").localized,
            isChanged: draft != start,
            isIdle: editing != nil && draft == start,
            onTicket: .title,
            planNote: editing == nil ? BusinessPlanNote("business.service.full", used: model.services.count, limit: growth.plan?.limits.services) : nil,
            growth: growth,
            focused: $focused,
            save: save
        ) { form in
            BusinessServiceTicket(
                draft: $draft,
                shop: model.profile?.displayName ?? "",
                category: category,
                currency: currency,
                isOpen: form.isSaved,
                focus: $focused,
                onTitleSubmit: form.next,
                onStubTap: { if draft.pricing == .agreed { form.show(Part.price) } else { focused = .price } }
            )
        } sections: { _ in
            PostingSection("business.service.price".localized, done: draft.isDone(.price)) { priceRows }
                .id(Part.price)

            PostingSection("business.service.length".localized, done: true) {
                BusinessLengthRows(minutes: $draft.minutes, identifier: "business.service")
            }

            PostingSection("business.service.place".localized, done: true, boxed: false) {
                HStack(spacing: 8) {
                    ForEach(BusinessServiceDraft.Place.allCases, id: \.self) { place in
                        PostingTile(title: place.title, icon: place.icon, swatch: place.swatch, isOn: draft.place == place) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { draft.place = place }
                        }
                        .accessibilityIdentifier("business.service.place.\(place.rawValue)")
                    }
                }
            }

            PostingSection("business.service.about".localized, done: !draft.about.trimmed.isEmpty, optional: true) {
                PostingAboutEditor(
                    prompt: "business.service.about.prompt".localized,
                    text: $draft.about,
                    shortest: 0,
                    // A longer text from before is not cut off by the first letter that is typed.
                    limit: max(BusinessServiceDraft.Limit.about, start.about.count),
                    focused: $focused,
                    field: .about,
                    identifier: "business.service.about"
                )
            }

            if !linkable.isEmpty {
                PostingSection("business.service.listing".localized, done: draft.listingID != nil, optional: true) { listingRow }
            }
        }
    }

    @ViewBuilder private var priceRows: some View {
        PostingSegmentTrack {
            ForEach(BusinessServiceDraft.Pricing.allCases, id: \.self) { pricing in
                PostingSegment(pricing.title, icon: nil, selected: draft.pricing == pricing) {
                    draft.pricing = pricing
                    if pricing == .agreed { focused = nil }
                }
                .accessibilityIdentifier("business.service.price.\(pricing)")
            }
        }
        .padding(10)

        if draft.pricing != .agreed {
            PostingDivider()
            HStack(spacing: 0) {
                BusinessAmountField(
                    text: $draft.amount, label: draft.pricing == .range ? "business.service.price.from".localized : nil,
                    currency: currency, field: .price, focused: $focused, identifier: "business.service.price"
                )
                if draft.pricing == .range {
                    Rectangle().fill(JourneyVisual.softBorder).frame(width: 1, height: 58)
                    BusinessAmountField(
                        text: $draft.upperAmount, label: "business.service.price.to".localized,
                        currency: currency, field: .upperPrice, focused: $focused, identifier: "business.service.upperPrice"
                    )
                }
            }
            if draft.isUpsideDown {
                BusinessFormNote(text: "business.service.price.upside_down".localized, isWarning: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("business.service.price.hint")
            }
        }
    }

    private var listingRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessMenuRow(
                icon: "link",
                title: linkable.first { $0.id == draft.listingID }?.title ?? "business.service.listing.none".localized,
                identifier: "business.service.listing"
            ) {
                Picker("business.service.listing".localized, selection: $draft.listingID) {
                    Text("business.service.listing.none".localized).tag(String?.none)
                    ForEach(linkable) { Text($0.title).tag(Optional($0.id)) }
                }
            }
            PostingDivider()
            BusinessFormNote(text: "business.service.listing.note".localized).padding(14)
        }
    }

    private func save() async -> String? {
        await model.problem {
            if let editing { return await model.updateService(id: editing.id, draft.changes) }
            return await model.addService(draft.payload(category: category.rawValue, currency: currency))
        }
    }
}
