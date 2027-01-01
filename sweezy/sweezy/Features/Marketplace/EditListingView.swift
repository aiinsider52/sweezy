import SwiftUI

/// The form a listing was created with, opened again on what the author may still change.
struct EditListingView: View {
    let listing: ServiceListing
    var onSaved: ((ServiceListing) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionManager: SessionManager

    private let original: ListingDraft
    @State private var draft: ListingDraft
    @State private var isSaving = false
    @State private var asksToDiscard = false
    @State private var showRegions = false
    @State private var errorMessage: String?
    @FocusState private var focused: Field?

    private enum Field: Hashable {
        case title, about, price
    }

    private enum Part: Hashable {
        case poster, price
    }

    init(listing: ServiceListing, onSaved: ((ServiceListing) -> Void)? = nil) {
        self.listing = listing
        self.onSaved = onSaved
        original = ListingDraft(listing: listing)
        _draft = State(initialValue: original)
    }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: listing.countryCode) ?? .switzerland }

    var body: some View {
        let changed = draft.changedParts(from: original)
        NavigationStack {
            ScrollViewReader { page in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        PostingHeader("marketplace.edit_title".localized, closeLabel: "common.close".localized, onClose: { close(changed) }) {
                            PostedUndoButton(isShown: !changed.isEmpty, identifier: "listings.edit") {
                                focused = nil
                                draft = original
                            }
                        }
                        if listing.status == .rejected {
                            PostedRejectionCard(
                                title: "marketplace.edit.rejected".localized,
                                reason: listing.rejectionReason,
                                hint: "marketplace.edit.rejected_hint".localized
                            )
                        }
                        poster(page).id(Part.poster)
                        PostingSection("marketplace.field.photos".localized, done: changed.contains(.photos), boxed: false) {
                            ListingPhotosRow(photos: $draft.photos)
                        }
                        PostingSection(
                            (draft.isItem ? "marketplace.field.item_description" : "marketplace.field.description").localized,
                            done: changed.contains(.about)
                        ) {
                            PostingAboutEditor(
                                prompt: (draft.isItem ? "marketplace.field.item_description_placeholder" : "marketplace.field.description_placeholder").localized,
                                text: $draft.about,
                                shortest: ListingDraft.shortestAbout,
                                limit: ListingDraft.Limit.about,
                                focused: $focused,
                                field: .about,
                                identifier: "listings.edit.about"
                            )
                        }
                        PostingSection(
                            "marketplace.field.price".localized,
                            done: changed.contains(.price) || changed.contains(.condition),
                            optional: !draft.isItem
                        ) {
                            price
                        }
                        .id(Part.price)
                        whereAndContact(changed)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .animation(.easeOut(duration: 0.2), value: changed)
                    .disabled(isSaving)
                }
                .scrollDismissesKeyboard(.interactively)
                .clearsTheClock()
                .safeAreaInset(edge: .bottom, spacing: PostingBarBackground.fade) { bottomBar(page, changed: changed) }
                .revealsField($focused, on: page, title: .title, poster: Part.poster)
            }
            .background(JourneyPageBackground(isCalm: true))
            .toolbar(.hidden, for: .navigationBar)
            .interactiveDismissDisabled(!changed.isEmpty || isSaving)
            .sheet(isPresented: $showRegions) { CantonPickerSheet(selectedCanton: $draft.region, country: country) }
            .asksToDiscard($asksToDiscard) { dismiss() }
            .alert("marketplace.error_title".localized, isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func poster(_ page: ScrollViewProxy) -> some View {
        PostingTicket(
            title: $draft.title,
            prompt: "marketplace.create.preview_title".localized,
            limit: ListingDraft.Limit.title,
            category: listing.categoryDisplayName,
            place: "",
            status: listing.status,
            focus: $focused,
            field: .title,
            identifier: "listings.edit",
            onTitleSubmit: { focused = nil },
            onStubTap: { showPrice(on: page) }
        ) {
            ListingCover(listing: listing, photo: draft.photos.first)
        } stub: {
            ListingTicketStub(
                price: draft.priceTag,
                isPriced: draft.isPriced,
                notes: draft.priceNotes,
                country: country,
                region: draft.region
            )
        }
        .journeyEntrance()
    }

    @ViewBuilder private var price: some View {
        if draft.isItem {
            ItemPriceRows(
                currency: draft.currency,
                isFree: $draft.isFree,
                amount: $draft.amountText,
                negotiable: $draft.negotiable,
                condition: $draft.condition,
                focused: $focused,
                field: .price
            )
        } else {
            ServicePriceRow(text: $draft.priceInfo, focused: $focused, field: .price)
        }
    }

    private func whereAndContact(_ changed: [ListingDraft.Part]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PostingSection("marketplace.create.where_contact".localized, done: changed.contains(.region)) {
                PostingRegionRow(icon: "mappin.and.ellipse", country: country, code: draft.region) {
                    focused = nil
                    showRegions = true
                }
                .accessibilityIdentifier("listings.edit.region")
                PostingDivider()
                PostedLockedRow(icon: listing.categoryIcon, text: listing.categoryDisplayName, detail: "marketplace.field.category".localized)
                PostingDivider()
                if let contact = listing.contactValue?.nilIfBlank {
                    PostedLockedRow(icon: listing.contactType.icon, text: contact, detail: listing.contactType.displayName)
                    PostingDivider()
                }
                PostedLockedRow(icon: "person.fill", text: listing.authorName, detail: "marketplace.edit.author".localized)
            }
            Text("marketplace.edit.locked".localized)
                .font(.system(size: 12))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Bottom bar

    private func bottomBar(_ page: ScrollViewProxy, changed: [ListingDraft.Part]) -> some View {
        let problem = draft.problem(from: original)
        return PostedSaveBar(
            changed: changed.map(\.title),
            problem: problem?.title,
            isRejected: listing.status == .rejected,
            isSaving: isSaving,
            identifier: "listings.edit"
        ) {
            if let problem {
                goTo(problem, on: page)
            } else {
                focused = nil
                Task { await save() }
            }
        }
    }

    private func goTo(_ part: ListingDraft.Part, on page: ScrollViewProxy) {
        let field: Field = part == .title ? .title : (part == .about ? .about : .price)
        if focused == field {
            withAnimation(.easeOut(duration: 0.25)) {
                page.scrollTo(field == .title ? AnyHashable(Part.poster) : AnyHashable(field), anchor: .center)
            }
        }
        focused = field
    }

    private func showPrice(on page: ScrollViewProxy) {
        focused = nil
        withAnimation(.easeInOut(duration: 0.35)) { page.scrollTo(Part.price, anchor: .center) }
    }

    // MARK: - Closing and saving

    private func close(_ changed: [ListingDraft.Part]) {
        focused = nil
        if changed.isEmpty { dismiss() } else { asksToDiscard = true }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            try await ListingPhoto.upload($draft.photos)
            let updated = try await APIClient.updateListing(id: listing.id, payload: draft.update(from: original))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved?(updated)
            dismiss()
        } catch {
            if (error as NSError).code == 401 {
                sessionManager.signOut()
                errorMessage = "auth.session_expired".localized
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private extension ListingDraft.Part {
    /// As it reads after "Changed:" and "Next:".
    var title: String {
        switch self {
        case .photos: return "marketplace.edit.part.photos".localized
        case .title: return "posting.part.title".localized
        case .about: return "posting.part.about".localized
        case .price: return "marketplace.edit.part.price".localized
        case .condition: return "marketplace.edit.part.condition".localized
        case .region: return "marketplace.edit.part.region".localized
        }
    }
}
